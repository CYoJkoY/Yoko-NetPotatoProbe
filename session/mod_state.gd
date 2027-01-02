extends Reference

const RoomKey = preload("room_key.gd")

const PACKET := "mod_state_v2"
const MAX_BYTES := 8192
const MAX_CHANNELS := 32
const MAX_REVISION := 2147483647
const INTERVAL_MS := 100
const MAX_FLUSH_BYTES := 32768
const MAX_FLUSH_MESSAGES := 8
const MAX_FLUSH_US := 1500

var latest := {}
var delivered := {}
var owner := 0
var next_flush := 0
var token := RoomKey.generate()
var _cursor := 0
var sent_bytes := 0
var sent_messages := 0
var budget_yields := 0


static func valid_channel(channel, version) -> bool:
	return channel is String and channel.length() <= 96 and channel.is_valid_identifier() and typeof(version) in [TYPE_INT, TYPE_REAL] and version >= 1 and version <= 65535 and int(version) == version


static func valid_data(value, depth := 0) -> bool:
	if depth > 12:
		return false
	match typeof(value):
		TYPE_DICTIONARY:
			for key in value:
				if not key is String or not valid_data(value[key], depth + 1):
					return false
		TYPE_ARRAY:
			for item in value:
				if not valid_data(item, depth + 1):
					return false
		TYPE_REAL, TYPE_INT:
			return value >= -9007199254740991 and value <= 9007199254740991
		TYPE_BOOL, TYPE_STRING, TYPE_NIL:
			return true
		_:
			return false
	return true


func reset() -> void:
	latest.clear()
	delivered.clear()
	owner = 0
	next_flush = 0
	token = RoomKey.generate()
	_cursor = 0


func read(channel: String) -> Dictionary:
	var entry: Dictionary = latest.get(channel, {})
	return entry.get("data", {}).duplicate(true) if entry.has("data") else {}


func channels() -> Array:
	return latest.keys()


func _observe_owner(session) -> void:
	var current: int = session.room_owner_id()
	if current == owner:
		return
	owner = current
	delivered.clear()
	if owner != session.local_player_id():
		return
	token = RoomKey.generate()
	for entry in latest.values():
		entry.origin = owner
		entry.token = token
		entry.revision = 1
		entry.erase("wire")


func publish(session, channel: String, data: Dictionary) -> bool:
	if not session.is_room_owner() or not session.local_manifest.get("channels", {}).has(channel) or not valid_data(data):
		return false
	_observe_owner(session)
	if not latest.has(channel) and latest.size() >= MAX_CHANNELS:
		return false
	var encoded := JSON.print(data, "", true)
	if encoded.to_utf8().size() > MAX_BYTES:
		return false
	var previous: Dictionary = latest.get(channel, {})
	if previous.get("encoded") == encoded and previous.get("origin", 0) == owner and previous.get("token", "") == token and int(previous.get("revision", 0)) > 0:
		return true
	var revision := 1
	if previous.get("origin", 0) == owner and previous.get("token", "") == token:
		revision = int(previous.get("revision", 0)) + 1
	if revision > MAX_REVISION:
		return false
	latest[channel] = {"revision": revision, "encoded": encoded, "data": data.duplicate(true), "origin": owner, "token": token}
	return true


func flush(session, now: int) -> void:
	if latest.empty():
		return
	_observe_owner(session)
	if owner != session.local_player_id() or now < next_flush:
		return
	next_flush = now + INTERVAL_MS
	var declared: Dictionary = session.local_manifest.get("channels", {})
	var peers: Array = session.compatible_peers()
	var names := latest.keys()
	var total := peers.size() * names.size()
	var started := OS.get_ticks_usec()
	var scanned := 0
	var attempts := 0
	var byte_count := 0
	while scanned < total:
		if attempts >= MAX_FLUSH_MESSAGES or (scanned > 0 and OS.get_ticks_usec() - started >= MAX_FLUSH_US):
			next_flush = now + 20
			budget_yields += 1
			break
		_cursor %= total
		var pair := _cursor
		_cursor = (_cursor + 1) % total
		scanned += 1
		var peer: int = peers[pair % peers.size()]
		var channel: String = names[int(pair / peers.size())]
		var challenge = session.peer_states[peer].get("remote_challenge")
		if challenge == null or not declared.has(channel):
			continue
		if not delivered.has(peer):
			delivered[peer] = {}
		var entry: Dictionary = latest[channel]
		var receipt: Dictionary = delivered[peer].get(channel, {})
		if receipt.get("revision") == entry.revision and receipt.get("token") == entry.token and receipt.get("challenge") == challenge:
			continue
		if not entry.has("wire"):
			var header := JSON.print({"type": PACKET, "channel": channel, "schema": declared[channel], "revision": entry.revision, "token": entry.token})
			entry.wire = header.substr(0, header.length() - 1) + ',"data":' + entry.encoded + ',"challenge":'
		var payload: String = entry.wire + JSON.print(challenge) + "}"
		var size := payload.to_utf8().size() + str(session.lobby_id).length() + 1
		if byte_count + size > MAX_FLUSH_BYTES:
			_cursor = pair
			next_flush = now + 20
			budget_yields += 1
			break
		attempts += 1
		byte_count += size
		if session.send_payload(peer, payload):
			sent_bytes += size
			sent_messages += 1
			delivered[peer][channel] = {"revision": entry.revision, "token": entry.token, "challenge": challenge}


func stats() -> Dictionary:
	return {"sent_bytes": sent_bytes, "sent_messages": sent_messages, "budget_yields": budget_yields}


func receive(session, peer: int, message: Dictionary) -> void:
	if message.get("type", "") != PACKET or peer != session.room_owner_id() or not peer in session.compatible_peers() or message.get("challenge") != session.peer_states[peer].challenge:
		return
	var channel = message.get("channel")
	var version = message.get("schema")
	if not valid_channel(channel, version) or session.local_manifest.get("channels", {}).get(channel) != version:
		return
	var revision = message.get("revision")
	if not typeof(revision) in [TYPE_INT, TYPE_REAL] or revision < 1 or revision > MAX_REVISION or int(revision) != revision:
		return
	var remote_token = message.get("token", "")
	if not RoomKey.valid(remote_token):
		return
	if owner != peer:
		owner = peer
		delivered.clear()
	var previous: Dictionary = latest.get(channel, {})
	var same_source: bool = previous.get("origin", 0) == peer and previous.get("token", "") == remote_token
	if same_source and revision <= int(previous.get("revision", 0)):
		return
	if not previous.has("data") and latest.size() >= MAX_CHANNELS:
		return
	var data = message.get("data")
	if not data is Dictionary or not valid_data(data):
		return
	var encoded := JSON.print(data, "", true)
	if encoded.to_utf8().size() > MAX_BYTES:
		return
	latest[channel] = {"revision": int(revision), "encoded": encoded, "data": data.duplicate(true), "origin": peer, "token": remote_token}
	session._notify_mod_state(channel, data.duplicate(true))
