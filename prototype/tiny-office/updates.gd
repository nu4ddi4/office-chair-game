extends RefCounted

const CHALLENGE_PREFIX := "TOUPDATE"
const MAX_AUTH_BYTES := 2048
const MAX_PACKAGE_BYTES := 268435456
const MANIFEST_BYTES := 4096

static func version_parts(value: String) -> Array[int]:
	var parts := value.split(".")
	var numbers: Array[int] = []
	if parts.size() != 3:
		return numbers
	for part in parts:
		if part.is_empty() or part.length() > 6 or not part.is_valid_int() or str(int(part)) != part or int(part) < 0:
			return []
		numbers.append(int(part))
	return numbers

static func newer(candidate: String, current: String) -> bool:
	var a := version_parts(candidate)
	var b := version_parts(current)
	if a.is_empty() or b.is_empty():
		return false
	for i in range(3):
		if a[i] != b[i]:
			return a[i] > b[i]
	return false

static func platform() -> String:
	if Engine.get_architecture_name() != "x86_64":
		return ""
	match OS.get_name():
		"Windows":
			return "windows"
		"Linux":
			return "linux"
	return ""

static func valid_asset(data: Variant, target: String, version: String) -> bool:
	if not data is Dictionary or version_parts(version).is_empty():
		return false
	var filename: Variant = data.get("file")
	var hash: Variant = data.get("sha256")
	var size: Variant = data.get("size")
	if not filename is String or not hash is String or hash.length() != 64:
		return false
	for character in hash:
		if not character in "0123456789abcdef":
			return false
	if (typeof(size) != TYPE_FLOAT and typeof(size) != TYPE_INT) or not is_finite(float(size)):
		return false
	if float(size) < 1 or float(size) > MAX_PACKAGE_BYTES or float(size) != floorf(size):
		return false
	match target:
		"windows":
			return filename == "TinyOffice-Windows.zip"
		"linux":
			return filename in ["tiny-office_%s_amd64.deb" % version, "TinyOffice-Linux.tar.gz"]
	return false

static func valid_base_url(value: String) -> bool:
	if not value.begins_with("https://") or value.length() > 384:
		return false
	if value.substr(8).get_slice("/", 0).is_empty():
		return false
	for character in value:
		if not character in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_~:/":
			return false
	return true

static func read_manifest(path: String, expected_version: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MANIFEST_BYTES:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary or parsed.get("version") != expected_version or not parsed.get("assets") is Dictionary:
		return {}
	var assets: Dictionary = parsed.assets
	for target in assets:
		if not valid_asset(assets[target], target, expected_version):
			return {}
	return assets

static func pack(crypto: Crypto, key: String, context: String, binding: PackedByteArray, fields: Array) -> PackedByteArray:
	var payload := JSON.stringify(fields).to_utf8_buffer()
	var mac := crypto.hmac_digest(HashingContext.HASH_SHA256, key.to_ascii_buffer(), context.to_ascii_buffer() + binding + payload)
	return mac + payload

static func unpack(crypto: Crypto, key: String, context: String, binding: PackedByteArray, data: PackedByteArray, field_count: int) -> Array:
	if data.size() <= 32 or data.size() > MAX_AUTH_BYTES:
		return []
	var payload := data.slice(32)
	var expected := crypto.hmac_digest(HashingContext.HASH_SHA256, key.to_ascii_buffer(), context.to_ascii_buffer() + binding + payload)
	if not crypto.constant_time_compare(expected, data.slice(0, 32)):
		return []
	var fields: Variant = JSON.parse_string(payload.get_string_from_utf8())
	if not fields is Array or fields.size() != field_count:
		return []
	return fields
