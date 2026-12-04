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

const RELEASE_API := "https://api.github.com/repos/nu4ddi4/small-business/releases?per_page=20"
const RELEASE_TAG := "SmallBusiness-v"
const RELEASE_DOWNLOAD := "https://github.com/nu4ddi4/small-business/releases/download/"

static func release_offer(releases: Variant, target: String, current: String) -> Dictionary:
	if not releases is Array:
		return {}
	var offer := {}
	for release in releases:
		if not release is Dictionary or release.get("draft") != false:
			continue
		var tag: String = str(release.get("tag_name", ""))
		if not tag.begins_with(RELEASE_TAG) or not release.get("assets") is Array:
			continue
		var version := tag.trim_prefix(RELEASE_TAG)
		if not newer(version, str(offer.get("version", current))):
			continue
		var best := {}
		for candidate in release.assets:
			if not candidate is Dictionary or candidate.get("state") != "uploaded":
				continue
			var digest := str(candidate.get("digest", ""))
			if not digest.begins_with("sha256:"):
				continue
			var asset := {"file": candidate.get("name"), "size": candidate.get("size"), "sha256": digest.trim_prefix("sha256:")}
			if not valid_asset(asset, target, version):
				continue
			asset["url"] = RELEASE_DOWNLOAD + tag + "/" + asset.file
			if best.is_empty() or asset.file.ends_with(".deb"):
				best = asset
		if not best.is_empty():
			offer = {"version": version, "asset": best}
	return offer

static func release_redirect(headers: PackedStringArray) -> String:
	for header in headers:
		var split := header.split(":", true, 1)
		if split.size() != 2 or split[0].to_lower() != "location":
			continue
		var url := split[1].strip_edges()
		if url.begins_with("https://release-assets.githubusercontent.com/") and not url.contains("\\"):
			return url
	return ""
