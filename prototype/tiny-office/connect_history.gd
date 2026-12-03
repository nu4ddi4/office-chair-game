extends RefCounted

## Recent client connections and one-line paste parsing for the connect screen.
##
## Connections confirmed by a server are kept newest first in a ConfigFile
## under user://client.cfg so the next launch starts with the last room filled
## in. Only the address, port and shared room key are stored.

const DEFAULT_PATH = "user://client.cfg"
const MAX_ENTRIES = 3
const SECTION = "connect"
const KEY_MIN = 16
const KEY_MAX = 64
const KEY_ALPHABET = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_"
const SEPARATORS = ["\r", "\n", "\t", ",", ";", "|"]
const SCHEMES = ["tinyoffice://", "smallbusiness://", "enet://", "udp://"]
const ADDRESS_NAMES = ["address", "addr", "host", "ip", "server"]
const PORT_NAMES = ["port", "udp", "udp_port", "udpport"]
const KEY_NAMES = ["key", "room", "room_key", "roomkey", "password", "pass", "code"]
## File mode 0600 (GDScript has no octal literals): readable and writable by the owner only.
const OWNER_ONLY = 384

var path := DEFAULT_PATH

func _init(file_path: String = DEFAULT_PATH) -> void:
	path = file_path

## Saved connections, most recent first.
func entries() -> Array:
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return []
	var result := []
	var count := int(config.get_value(SECTION, "count", 0))
	for index in range(1, count + 1):
		var address := str(config.get_value(SECTION, "%d_address" % index, "")).strip_edges()
		var port := int(config.get_value(SECTION, "%d_port" % index, 0))
		var key := str(config.get_value(SECTION, "%d_key" % index, ""))
		if address.is_empty() or port < 1 or port > 65535 or key.is_empty():
			continue
		result.append({"address": address, "port": port, "key": key})
		if result.size() == MAX_ENTRIES:
			break
	return result

func latest() -> Dictionary:
	var saved := entries()
	return {} if saved.is_empty() else saved[0]

## Moves a confirmed connection to the front and keeps at most MAX_ENTRIES.
func remember(address: String, port: int, key: String) -> bool:
	var cleaned := address.strip_edges()
	if cleaned.is_empty() or port < 1 or port > 65535 or key.is_empty():
		return false
	var merged := [{"address": cleaned, "port": port, "key": key}]
	for entry in entries():
		if entry["address"] == cleaned and int(entry["port"]) == port and str(entry["key"]) == key:
			continue
		merged.append(entry)
		if merged.size() == MAX_ENTRIES:
			break
	return _write(merged)

## Removes every saved connection and the file itself.
func clear() -> void:
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(absolute)

func _write(saved: Array) -> bool:
	var config := ConfigFile.new()
	config.set_value(SECTION, "version", 1)
	config.set_value(SECTION, "count", saved.size())
	for index in range(saved.size()):
		var entry: Dictionary = saved[index]
		config.set_value(SECTION, "%d_address" % (index + 1), entry["address"])
		config.set_value(SECTION, "%d_port" % (index + 1), int(entry["port"]))
		config.set_value(SECTION, "%d_key" % (index + 1), entry["key"])
	if config.save(path) != OK:
		return false
	# The room key is a secret two workers share, like the server's own configuration, so the
	# file is not left readable by everyone on the machine.
	if OS.get_name() != "Windows":
		FileAccess.set_unix_permissions(ProjectSettings.globalize_path(path), OWNER_ONLY)
	return true

## Reads one pasted block into the fields it recognises.
##
## Accepts "address:port key", "address port key", key=value pairs, several
## lines, tabs, commas and an optional scheme prefix such as "tinyoffice://".
## Returned keys are only the ones that were found: address, port, key.
static func parse(text: String) -> Dictionary:
	var result := {}
	var normalized := text
	for separator in SEPARATORS:
		normalized = normalized.replace(separator, " ")
	for scheme in SCHEMES:
		normalized = normalized.replace(scheme, "")
	for raw in normalized.split(" ", false):
		var token := raw.strip_edges().trim_prefix("\"").trim_suffix("\"")
		if token.is_empty():
			continue
		var pair := token.split("=", true, 1)
		if pair.size() == 2:
			_assign(result, pair[0].to_lower(), pair[1])
			continue
		if is_websocket(token):
			_assign(result, "address", token)
			continue
		if token.begins_with("["):
			var close := token.find("]")
			if close > 0:
				_assign(result, "address", token.substr(1, close - 1))
				var rest := token.substr(close + 1)
				if rest.begins_with(":"):
					_assign(result, "port", rest.substr(1))
				continue
		if token.contains(":"):
			var cut := token.rfind(":")
			var host := token.substr(0, cut)
			var tail := token.substr(cut + 1)
			if not host.is_empty() and tail.is_valid_int():
				_assign(result, "address", host)
				_assign(result, "port", tail)
				continue
		if token.is_valid_int():
			_assign(result, "port", token)
			continue
		if looks_like_key(token) and not result.has("key"):
			_assign(result, "key", token)
			continue
		if not result.has("address"):
			_assign(result, "address", token)
	return result

static func is_complete(parsed: Dictionary) -> bool:
	return parsed.has("address") and parsed.has("key") and (is_websocket(parsed.address) or parsed.has("port"))

static func is_websocket(address: String) -> bool:
	var valid_scheme := address.begins_with("wss://") or address.begins_with("ws://127.0.0.1:") or address.begins_with("ws://[::1]:")
	return valid_scheme and not address.contains("@") and not address.contains("?") and not address.contains("#")

## A 16–64 character room key: letters, digits, hyphens and underscores only.
static func looks_like_key(token: String) -> bool:
	if token.length() < KEY_MIN or token.length() > KEY_MAX:
		return false
	for character in token:
		if not KEY_ALPHABET.contains(character):
			return false
	return true

static func _assign(result: Dictionary, name: String, value: String) -> void:
	var cleaned := value.strip_edges()
	if name in ADDRESS_NAMES:
		if cleaned.is_empty() or result.has("address"):
			return
		result["address"] = cleaned
	elif name in PORT_NAMES:
		if not cleaned.is_valid_int():
			return
		var number := int(cleaned)
		if number < 1 or number > 65535 or result.has("port"):
			return
		result["port"] = number
	elif name in KEY_NAMES:
		if cleaned.is_empty() or result.has("key"):
			return
		result["key"] = cleaned
