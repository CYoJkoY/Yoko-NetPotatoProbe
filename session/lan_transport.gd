extends Reference

const ReceiveBudget = preload("receive_budget.gd")
var _receive_budget := ReceiveBudget.new()

const RoomKey = preload("room_key.gd")
const Manifest = preload("compatibility_manifest.gd")
const PORT := 27462
const TIMEOUT := 10000
const LIMIT := 262144
const HEADER := 19

var local_id := 0
var owner := 0
var room := 0
var members := []
var blocked := []
var description := ""
var error := ""
var incoming := []
var socket: NetworkedMultiplayerENet
var _links := {}
var _pending := {}
var _key := ""
var _stamp := ""
var _deadline := 0
var _challenge := ""
var _allowed := []
var _steam_room := 0
var _verified := false
var succession := {}
var recovery_offer := {}
var _recovery_members := []
var _recovery_packet := []
var _departing := false
var _queue_peak := 0
var _sent_packets := 0
var _sent_bytes := 0
var _flushed_ticks := 0


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func private_address(address: String) -> bool:
	var parts := address.split(".")
	if parts.size() != 4:
		return false
	for part in parts:
		if not part.is_valid_integer() or str(int(part)) != part or int(part) < 0 or int(part) > 255:
			return false
	return address == "127.0.0.1" or parts[0] == "10" or (parts[0] == "192" and parts[1] == "168") or (parts[0] == "172" and int(parts[1]) in range(16, 32))


static func installation_id() -> int:
	var digest := ("NetPotato:LAN:" + OS.get_unique_id() + ":" + OS.get_environment("USERNAME")).sha256_text()
	return 10000000000000000 + ("0x" + digest.substr(0, 13)).hex_to_int()


static func _id(value) -> int:
	if not value is String or value.length() != 17 or not value.is_valid_integer() or str(int(value)) != value or int(value) <= 0:
		return 0
	return int(value)


func open(address: String, player: int, key: String, manifest: Dictionary, steam_room := 0, allowed := []) -> bool:
	if socket != null or not RoomKey.valid(key) or _id(str(player)) == 0 or (not address.empty() and not private_address(address)):
		return false
	var stamp := Manifest.lobby_stamp(manifest)
	if stamp.empty():
		return false
	var connection := NetworkedMultiplayerENet.new()
	connection.server_relay = false
	connection.connect("peer_connected", self, "on_connected")
	connection.connect("peer_disconnected", self, "on_disconnected")
	connection.connect("connection_failed", self, "on_lost")
	connection.connect("server_disconnected", self, "on_lost")
	var hosting := address.empty()
	var result := connection.create_server(PORT, 7) if hosting else connection.create_client(address, PORT)
	if result != OK:
		return false
	socket = connection
	_stamp = stamp
	local_id = player
	_key = key
	_steam_room = steam_room
	_allowed = allowed.duplicate()
	error = ""
	if hosting:
		owner = player
		room = steam_room if steam_room > 0 else ("0x" + RoomKey.generate().substr(0, 13)).hex_to_int() + 1
		members = [player]
	else:
		_deadline = OS.get_ticks_msec() + TIMEOUT
	return true


func rotate_key(secret: String) -> bool:
	if socket == null or owner != local_id or members != [local_id] or not _pending.empty() or not RoomKey.valid(secret):
		return false
	_key = secret
	return true


func close() -> void:
	if socket != null and socket.get_connection_status() != NetworkedMultiplayerPeer.CONNECTION_DISCONNECTED:
		socket.close_connection(0)
	socket = null
	_key = ""
	_stamp = ""
	_steam_room = 0
	_allowed.clear()
	_challenge = ""
	_deadline = 0
	owner = 0
	room = 0
	description = ""
	error = ""
	_verified = false
	succession = {}
	recovery_offer = {}
	_recovery_members.clear()
	_recovery_packet.clear()
	_departing = false
	members.clear()
	blocked.clear()
	_links.clear()
	_pending.clear()
	incoming.clear()
	_receive_budget = ReceiveBudget.new()
	_queue_peak = 0
	_sent_packets = 0
	_sent_bytes = 0
	_flushed_ticks = 0


func _put(link: int, bytes: PoolByteArray, reliable: bool) -> bool:
	socket.set_target_peer(link)
	socket.set_transfer_mode(NetworkedMultiplayerPeer.TRANSFER_MODE_RELIABLE if reliable else NetworkedMultiplayerPeer.TRANSFER_MODE_UNRELIABLE)
	if socket.put_packet(bytes) != OK:
		return false
	_sent_packets += 1
	_sent_bytes += bytes.size()
	return true


func _control(link: int, fields: Array) -> bool:
	return _put(link, JSON.print(fields).to_utf8(), true)


func offer_succession() -> bool:
	if _departing or _steam_room != 0 or owner != local_id or _links.empty() or not description.empty() or blocked.size() > 512:
		return false
	if members.size() != _links.size() + 1 or not members[1] in _links.values():
		return false
	var successor: int = members[1]
	var nonce := RoomKey.generate()
	if not RoomKey.valid(nonce):
		return false
	var exclusions := []
	for player in blocked:
		exclusions.append(str(player))
	var offer := ["succeed", str(room), str(successor), nonce, exclusions]
	var first: int = _links.keys()[_links.values().find(successor)]
	if not _control(first, offer):
		return false
	_departing = true
	for link in _links:
		if link != first:
			_control(link, offer)
	return true


func _accept_succession(fields: Array) -> void:
	if not _verified or _steam_room != 0 or not succession.empty() or not description.empty() or members.size() < 2:
		return
	if fields.size() != 5 or fields[1] != str(room) or fields[2] != str(members[1]) or not RoomKey.valid(fields[3]):
		return
	if not fields[4] is Array or fields[4].size() > 512:
		return
	var exclusions := []
	for raw in fields[4]:
		var player := _id(raw)
		if player <= 0 or player in members:
			return
		exclusions.append(player)
	var context := "netpotato:succession:%s:%s:%s" % [room, members[1], fields[3]]
	succession = {"owner": members[1], "key": RoomKey._tag(_key, context).substr(0, 32), "blocked": exclusions}


func arm_recovery(roster: Array) -> void:
	if owner != local_id or socket == null:
		return
	var candidates := roster.duplicate()
	candidates.sort()
	if candidates == _recovery_members:
		return
	_recovery_members = candidates
	_publish_recovery()


func _publish_recovery() -> void:
	var roster := []
	for player in _recovery_members:
		if player in members:
			roster.append(str(player))
	if roster.size() < 2 or not str(local_id) in roster or blocked.size() > 512:
		return
	var survivors := roster.duplicate()
	survivors.erase(str(local_id))
	var exclusions := []
	for player in blocked:
		exclusions.append(str(player))
	if _recovery_packet.empty() or _recovery_packet[4] != exclusions or _recovery_packet[5] != roster:
		var nonce := RoomKey.generate()
		if not RoomKey.valid(nonce):
			return
		_recovery_packet = ["reserve", str(room), survivors[0], nonce, exclusions, roster]
	for link in _links:
		if str(_links[link]) in survivors:
			_control(link, _recovery_packet)


func _accept_recovery(fields: Array) -> void:
	if not _verified or _steam_room != 0 or fields.size() != 6 or fields[1] != str(room):
		return
	if not RoomKey.valid(fields[3]) or not fields[4] is Array or fields[4].size() > 512 or not fields[5] is Array or fields[5].size() < 2 or fields[5].size() > 8:
		return
	var roster := []
	for raw in fields[5]:
		var player := _id(raw)
		if player <= 0 or not player in members or player in roster:
			return
		roster.append(player)
	if not local_id in roster or not owner in roster:
		return
	roster.sort()
	var survivors := roster.duplicate()
	survivors.erase(owner)
	var successor := _id(fields[2])
	if successor != survivors[0]:
		return
	var exclusions := []
	for raw in fields[4]:
		var player := _id(raw)
		if player <= 0 or player in members or player in exclusions:
			return
		exclusions.append(player)
	var context := "netpotato:succession:%s:%s:%s" % [room, successor, fields[3]]
	recovery_offer = {"owner": successor, "key": RoomKey._tag(_key, context).substr(0, 32), "blocked": exclusions, "members": roster, "old_room": room}


func _publish() -> bool:
	var ids := []
	for member in members:
		ids.append(str(member))
	var ok := true
	for link in _links:
		if not _control(link, ["room", ids, description]):
			ok = false
	_publish_recovery()
	return ok


func set_wave(value: String) -> bool:
	if owner != local_id or value.length() > 16384:
		return false
	description = value
	if description.empty():
		_recovery_members.clear()
		_recovery_packet.clear()
	return _publish()


func remove(player: int) -> bool:
	if owner != local_id or not player in _links.values():
		return false
	blocked.append(player)
	var link: int = _links.keys()[_links.values().find(player)]
	socket.disconnect_peer(link, false)
	on_disconnected(link)
	return true


func poll(now: int) -> void:
	if socket == null:
		return
	socket.poll()
	if not error.empty():
		return
	var sent_before := _sent_packets
	_receive_budget.begin()
	for _index in range(64):
		if socket.get_available_packet_count() <= 0 or not error.empty() or incoming.size() >= 64:
			break
		if not _receive_budget.allows():
			break
		var link := socket.get_packet_peer()
		var bytes := socket.get_packet()
		_receive_budget.record(bytes.size())
		if bytes.size() == 0 or bytes.size() > LIMIT + HEADER:
			continue
		if bytes[0] == 68 and bytes.size() > HEADER and (bytes[18] == 82 or bytes[18] == 85) and (link in _links or (link == 1 and _deadline == 0)):
			_receive(link, bytes)
		elif bytes[0] == 91 and bytes.size() <= (20480 if link == 1 else 1024):
			var parsed := JSON.parse(bytes.get_string_from_utf8())
			if parsed.error == OK and parsed.result is Array and not parsed.result.empty():
				_handshake(link, parsed.result)
	if _sent_packets > sent_before:
		socket.poll()
		_flushed_ticks += 1
	_receive_budget.finish(socket != null and socket.get_available_packet_count() > 0)
	if _deadline > 0 and now >= _deadline and error.empty():
		error = "NETP_ERR_LAN_CONNECTION"
	if not _pending.empty():
		for link in _pending.keys():
			if now >= _pending[link].until:
				_pending.erase(link)
				socket.disconnect_peer(link, true)


func receive_stats() -> Dictionary:
	var stats := _receive_budget.snapshot()
	stats["queued"] = incoming.size()
	stats["peak_queued"] = _queue_peak
	stats["sent_bytes"] = _sent_bytes
	stats["sent_packets"] = _sent_packets
	stats["flushed_ticks"] = _flushed_ticks
	return stats


func _deny(link: int) -> void:
	_control(link, ["denied"])
	_pending.erase(link)
	socket.disconnect_peer(link, false)


func _handshake(link: int, fields: Array) -> void:
	if _departing:
		return
	if owner == local_id and link in _pending:
		var attempt: Dictionary = _pending[link]
		if fields.size() == 4 and fields[0] == "answer" and not attempt.has("player") and RoomKey.valid(fields[2]):
			var player := _id(fields[1])
			if player <= 0 or player in members or player in blocked or (_steam_room > 0 and not player in _allowed):
				_deny(link)
				return
			if not RoomKey.matches(RoomKey.proof(_key, room, player, owner, attempt.challenge, true), fields[3]):
				_deny(link)
				return
			attempt.player = player
			_control(link, ["proof", RoomKey.proof(_key, room, owner, player, fields[2], true), _stamp])
		elif fields == ["ready", _stamp] and attempt.has("player"):
			if attempt.player in members or attempt.player in blocked:
				_deny(link)
				return
			_pending.erase(link)
			_links[link] = attempt.player
			members.append(attempt.player)
			_publish()
		return
	if link != 1 or owner == local_id:
		return
	if fields[0] == "succeed":
		_accept_succession(fields)
	elif fields[0] == "reserve":
		_accept_recovery(fields)
	elif fields[0] == "hello" and fields.size() == 4 and owner == 0 and RoomKey.valid(fields[3]):
		if not fields[1] is String or not fields[1].is_valid_integer() or int(fields[1]) <= 0 or _id(fields[2]) == 0 or _id(fields[2]) == local_id:
			error = "NETP_ERR_ROOM_IDENTITY"
			return
		room = int(fields[1])
		owner = _id(fields[2])
		if _steam_room > 0 and (room != _steam_room or not owner in _allowed):
			error = "NETP_ERR_ROOM_IDENTITY"
			return
		_challenge = RoomKey.generate()
		_control(1, ["answer", str(local_id), _challenge, RoomKey.proof(_key, room, local_id, owner, fields[3], true)])
	elif fields == ["denied"] and _deadline > 0:
		error = "NETP_ERR_LAN_REJECTED"
	elif fields[0] == "proof" and fields.size() == 3 and not _challenge.empty():
		if not RoomKey.matches(RoomKey.proof(_key, room, owner, local_id, _challenge, true), fields[1]):
			error = "NETP_ERR_KEY"
		elif fields[2] != _stamp:
			error = "NETP_ERR_COMPAT"
		else:
			_challenge = ""
			_verified = true
			_control(1, ["ready", _stamp])
	elif fields[0] == "room" and fields.size() == 3 and owner > 0 and _verified and fields[1] is Array and fields[1].size() <= 8 and fields[2] is String:
		var roster := []
		for raw in fields[1]:
			var member := _id(raw)
			if member <= 0 or member in roster:
				return
			roster.append(member)
		if local_id in roster and owner in roster:
			for member in members:
				if not member in roster:
					_discard_incoming(member)
			members = roster
			description = fields[2]
			_deadline = 0
		elif _deadline == 0:
			error = "NETP_ERR_REMOVED"


func send(player: int, bytes: PoolByteArray, reliable: bool) -> bool:
	if socket == null or not player in members or player == local_id or bytes.size() > LIMIT:
		return false
	if owner != local_id:
		return _frame(1, player, bytes, reliable)
	for link in _links:
		if _links[link] == player:
			return _frame(link, local_id, bytes, reliable)
	return false


func _frame(link: int, player: int, bytes: PoolByteArray, reliable: bool) -> bool:
	var frame := ("D" + str(player) + ("R" if reliable else "U")).to_utf8()
	frame.append_array(bytes)
	return _put(link, frame, reliable)


func _receive(link: int, frame: PoolByteArray) -> void:
	var player := _id(frame.subarray(1, 17).get_string_from_utf8())
	if not player in members:
		return
	var data := frame.subarray(HEADER, frame.size() - 1)
	if owner == local_id:
		var sender: int = _links[link]
		if player != local_id:
			if _steam_room == 0 and player != sender:
				for target in _links:
					if _links[target] == player:
						_frame(target, sender, data, frame[18] == 82)
			return
		player = sender
	if player != local_id:
		incoming.append({"sender": player, "data": data, "received_at": OS.get_ticks_msec()})
		if incoming.size() > _queue_peak:
			_queue_peak = incoming.size()


func _discard_incoming(player: int) -> void:
	var index := incoming.size()
	while index > 0:
		index -= 1
		if incoming[index].sender == player:
			incoming.remove(index)


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func on_connected(link: int) -> void:
	if owner != local_id or link == 1:
		return
	var address := socket.get_peer_address(link).replace("::ffff:", "")
	if not private_address(address):
		socket.disconnect_peer(link, true)
		return
	var challenge := RoomKey.generate()
	_pending[link] = {"challenge": challenge, "until": OS.get_ticks_msec() + TIMEOUT}
	_control(link, ["hello", str(room), str(owner), challenge])


func on_disconnected(link: int) -> void:
	_pending.erase(link)
	if link in _links:
		_discard_incoming(_links[link])
		members.erase(_links[link])
		_links.erase(link)
		_publish()


func on_lost() -> void:
	if error.empty():
			error = "NETP_ERR_LAN_DISCONNECTED"
