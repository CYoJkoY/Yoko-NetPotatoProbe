extends Reference

const PREFIX := "NP1."
const STEAM := "steam"
const LAN := "lan"
const MAX_LENGTH := 768
const LAN_PORT := 27462
const VALIDITY_SECONDS := 86400


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

static func steam(room: int, owner: int, secret: String) -> String:
	if room <= 0 or not _valid_id(str(owner)) or not _valid_secret(secret):
		return ""
	return _encode({"t": STEAM, "r": str(room), "o": str(owner), "k": secret, "e": OS.get_unix_time() + VALIDITY_SECONDS})


static func local(secret: String, addresses := []) -> String:
	if not _valid_secret(secret):
		return ""
	var candidates := []
	for address in addresses:
		if _valid_address(address) and not address in candidates and candidates.size() < 8:
			candidates.append(address)
	return _encode({"t": LAN, "d": "local-v1", "h": candidates, "k": secret, "e": OS.get_unix_time() + VALIDITY_SECONDS})


static func lan(address: String, secret: String, port: int = LAN_PORT) -> String:
	if not _valid_address(address) or port != LAN_PORT or not _valid_secret(secret):
		return ""
	return _encode({"t": LAN, "a": address, "p": port, "k": secret, "e": OS.get_unix_time() + VALIDITY_SECONDS})


static func decode(value: String, now: int = -1) -> Dictionary:
	if not value is String or value.length() <= PREFIX.length() or value.length() > MAX_LENGTH or not value.begins_with(PREFIX):
		return {}
	var encoded := value.substr(PREFIX.length())
	if encoded.length() % 4 != 0:
		return {}
	for character in encoded:
		if not character in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=":
			return {}
	var raw := Marshalls.base64_to_raw(encoded)
	if raw.empty():
		return {}
	var parsed := JSON.parse(raw.get_string_from_utf8())
	if parsed.error != OK or not parsed.result is Dictionary:
		return {}
	var result: Dictionary = parsed.result
	var current_time := OS.get_unix_time() if now < 0 else now
	var expiry_value = result.get("e")
	if typeof(expiry_value) != TYPE_INT and typeof(expiry_value) != TYPE_REAL:
		return {}
	if int(expiry_value) != expiry_value or int(expiry_value) <= current_time or int(expiry_value) > current_time + VALIDITY_SECONDS:
		return {}
	if not _valid_secret(result.get("k")):
		return {}
	if result.get("t") == STEAM and _valid_id(result.get("o")) and _valid_room(result.get("r")):
		if result.has("x") and result.x != 1:
			return {}
		return {"transport": STEAM, "room": int(result.r), "owner": int(result.o), "secret": result.k, "expires_at": int(result.e), "ticket": result.get("x", 0) == 1}
	if result.get("t") == LAN and result.has("d"):
		if result.d != "local-v1" or result.has("a") or result.has("p"):
			return {}
		var candidates = result.get("h", [])
		if not candidates is Array or candidates.size() > 8:
			return {}
		for address in candidates:
			if not _valid_address(address):
				return {}
		return {"transport": LAN, "address": "", "addresses": candidates, "port": LAN_PORT, "secret": result.k, "expires_at": int(result.e)}
	if result.get("t") == LAN and _valid_address(result.get("a", "")) and result.get("p") == LAN_PORT:
		return {"transport": LAN, "address": result.a, "port": LAN_PORT, "secret": result.k, "expires_at": int(result.e)}
	return {}


static func _encode(fields: Dictionary) -> String:
	return PREFIX + Marshalls.raw_to_base64(JSON.print(fields).to_utf8())


static func _valid_room(value) -> bool:
	if value is String:
		return value.length() <= 19 and value.is_valid_integer() and int(value) > 0 and str(int(value)) == value
	return typeof(value) in [TYPE_INT, TYPE_REAL] and value > 0 and value <= 9007199254740991 and int(value) == value


static func _valid_secret(value) -> bool:
	if not value is String or value.length() != 32:
		return false
	for digit in value:
		if not digit in "0123456789abcdef":
			return false
	return true


static func _valid_id(value) -> bool:
	return value is String and value.length() == 17 and value.is_valid_integer() and str(int(value)) == value and int(value) > 0


static func _valid_address(value) -> bool:
	if not value is String:
		return false
	var parts: PoolStringArray = value.split(".")
	if parts.size() != 4:
		return false
	for part in parts:
		if not part.is_valid_integer() or str(int(part)) != part or int(part) < 0 or int(part) > 255:
			return false
	return value != "127.0.0.1" and (parts[0] == "10" or (parts[0] == "192" and parts[1] == "168") or (parts[0] == "172" and int(parts[1]) in range(16, 32)))
