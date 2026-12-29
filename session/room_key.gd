extends Reference

const METADATA := "netpotato_key_v1"


static func generate() -> String:
	var bytes := Crypto.new().generate_random_bytes(16)
	return bytes.hex_encode() if bytes.size() == 16 else ""


static func valid(value) -> bool:
	if not value is String or value.length() != 32:
		return false
	for digit in value:
		if not digit in "0123456789abcdef":
			return false
	return true


static func stamp(secret: String, room: int) -> String:
	return _tag(secret, "netpotato:room:v1:%d" % room)


static func proof(secret: String, room: int, sender: int, recipient: int, challenge: String, accepted: bool) -> String:
	if not valid(challenge):
		return ""
	return _tag(secret, "netpotato:peer:v1:%d:%d:%d:%s:%s" % [room, sender, recipient, challenge, accepted])


static func link_offer_proof(secret: String, room: int, sender: int, recipient: int, nonce: String, preference: String, candidates: Array) -> String:
	if not valid(nonce):
		return ""
	var endpoints := []
	for candidate in candidates:
		endpoints.append([candidate.a, int(candidate.p)])
	return _tag(secret, "netpotato:link:v1:offer:%d:%d:%d:%s:%s:%s" % [room, sender, recipient, nonce, preference, JSON.print(endpoints)])


static func link_frame_proof(secret: String, room: int, sender: int, recipient: int, purpose: String, sender_offer: String, recipient_offer: String) -> String:
	if not valid(sender_offer) or not valid(recipient_offer):
		return ""
	return _tag(secret, "netpotato:link:v1:%s:%d:%d:%d:%s:%s" % [purpose, room, sender, recipient, sender_offer, recipient_offer])


static func matches(expected: String, supplied) -> bool:
	return expected.length() == 64 and supplied is String and supplied.length() == 64 and Crypto.new().constant_time_compare(expected.to_utf8(), supplied.to_utf8())


static func _tag(secret: String, context: String) -> String:
	if not valid(secret):
		return ""
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, secret.to_utf8(), context.to_utf8()).hex_encode()
