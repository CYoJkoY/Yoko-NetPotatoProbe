extends Reference

const PACKET := "netpotato_finish_ack_v1"
const RETRY_MS := 250
const MAX_RETRY_MS := 2000
const MAX_RECEIPTS := 8

var pending := {}
var _receipts := []


static func token(message: Dictionary) -> String:
	return JSON.print(message).sha256_text()


func stage(peers: Array, message: Dictionary, bytes: PoolByteArray, now: int) -> void:
	var identity := token(message)
	for peer_id in peers:
		pending[peer_id] = {"token": identity, "bytes": bytes, "next": now, "interval": RETRY_MS}


func poll(session: Node, now: int) -> void:
	for peer_id in pending.keys():
		var entry: Dictionary = pending[peer_id]
		if now < entry.next:
			continue
		if not session._is_lobby_member(peer_id) or session._blocked(peer_id):
			pending.erase(peer_id)
			continue
		entry.next = now + entry.interval
		entry.interval = int(min(MAX_RETRY_MS, entry.interval * 2))
		session._send_bytes(peer_id, entry.bytes, session.P2P_SEND_RELIABLE)


func acknowledge(peer_id: int, message: Dictionary) -> bool:
	if message.get("type") != PACKET or not pending.has(peer_id) or message.get("token") != pending[peer_id].token:
		return false
	pending.erase(peer_id)
	return true


func recorded(peer_id: int, message: Dictionary) -> bool:
	var identity := token(message)
	for receipt in _receipts:
		if receipt.peer == peer_id and receipt.token == identity:
			return true
	return false


func accept(peer_id: int, message: Dictionary) -> String:
	var identity := token(message)
	var receipt := {"peer": peer_id, "token": identity}
	if not recorded(peer_id, message):
		_receipts.append(receipt)
		if _receipts.size() > MAX_RECEIPTS:
			_receipts.pop_front()
	return JSON.print({"type": PACKET, "token": identity})


func cancel(message: Dictionary) -> void:
	var identity := token(message)
	for peer_id in pending.keys():
		if pending[peer_id].token == identity:
			pending.erase(peer_id)


func clear() -> void:
	pending.clear()
	_receipts.clear()
