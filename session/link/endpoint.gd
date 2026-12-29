extends Reference


static func valid_ipv4(address) -> bool:
	if not address is String:
		return false
	var parts: PoolStringArray = address.split(".")
	if parts.size() != 4:
		return false
	for part in parts:
		if not part.is_valid_integer() or str(int(part)) != part or int(part) < 0 or int(part) > 255:
			return false
	return true


static func loopback(address: String) -> bool:
	return valid_ipv4(address) and address.begins_with("127.")


static func private_address(address: String) -> bool:
	if not valid_ipv4(address):
		return false
	var parts: PoolStringArray = address.split(".")
	if address.begins_with("127.") or parts[0] == "10":
		return true
	if parts[0] == "192" and parts[1] == "168":
		return true
	if parts[0] == "172" and int(parts[1]) >= 16 and int(parts[1]) <= 31:
		return true
	return parts[0] == "169" and parts[1] == "254"


static func usable(address) -> bool:
	if not valid_ipv4(address):
		return false
	var parts: PoolStringArray = address.split(".")
	var first := int(parts[0])
	if first == 0 or first >= 224:
		return false
	return address != "255.255.255.255"


static func classify(address: String) -> String:
	if not usable(address):
		return ""
	return "lan" if private_address(address) else "nat"


static func valid_port(port) -> bool:
	if not (typeof(port) in [TYPE_INT, TYPE_REAL]):
		return false
	return int(port) == port and int(port) >= 1024 and int(port) <= 65535


static func local_addresses(include_loopback := false) -> Array:
	var result := []
	for address in IP.get_local_addresses():
		if not address is String or not usable(address):
			continue
		if loopback(address) and not include_loopback:
			continue
		if not result.has(address):
			result.append(address)
	result.sort()
	return result
