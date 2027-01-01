extends Reference

const PACKET := "lobby_presence"
const REQUEST := "lobby_ready"
const GRACE_MS := 60000
const SAMPLE_MS := 250

var seats := {}
var owner := 0
var revision := 0
var remote_revision := -1
var next_sample := 0
var dirty := true


func reset() -> void:
	seats.clear()
	owner = 0
	revision = 0
	remote_revision = -1
	next_sample = 0
	dirty = true


func ready(peer_id: int) -> bool:
	return seats.has(peer_id) and seats[peer_id].ready and seats[peer_id].offline_since < 0


func forget(peer_id: int) -> void:
	if seats.has(peer_id):
		seats.erase(peer_id)
		dirty = true


func set_ready(session: Node, peer_id: int, value: bool) -> bool:
	if not session.is_room_owner() or not session.native_launch.empty() or session.checkpoints != null or session.live != null:
		return false
	if peer_id != session.local_player_id() and not peer_id in session.compatible_peers():
		return false
	if not seats.has(peer_id) or seats[peer_id].offline_since >= 0:
		return false
	if seats[peer_id].ready != value:
		seats[peer_id].ready = value
		dirty = true
	return true


func all_ready(session: Node) -> bool:
	for peer_id in session.compatible_peers() + [session.local_player_id()]:
		if not ready(peer_id):
			return false
	for entry in seats.values():
		if entry.offline_since >= 0:
			return false
	return true


func poll(session: Node, now: int) -> void:
	if session.lobby_id <= 0 or now < next_sample:
		return
	next_sample = now + SAMPLE_MS
	var authority: int = session.room_owner_id()
	if owner != authority:
		owner = authority
		remote_revision = -1
		dirty = true
		if seats.has(owner):
			seats[owner].ready = true
	if not session.is_room_owner():
		return
	var present: Array = session.compatible_peers() + [session.local_player_id()]
	for peer_id in present:
		if not seats.has(peer_id) and seats.size() < session.MAX_PLAYERS:
			seats[peer_id] = {"ready": peer_id == owner, "offline_since": -1}
			dirty = true
	for peer_id in seats.keys():
		var entry: Dictionary = seats[peer_id]
		var online: bool = peer_id in present
		if peer_id != session.local_player_id() and session.peer_states.has(peer_id):
			online = online and not session.peer_states[peer_id].probe.timeout
		if online and entry.offline_since >= 0:
			entry.offline_since = -1
			entry.ready = false
			dirty = true
		elif not online and entry.offline_since < 0:
			entry.offline_since = now
			entry.ready = false
			dirty = true
		elif not online and now - entry.offline_since >= GRACE_MS:
			if session._is_lobby_member(peer_id):
				if not session.remove_player(peer_id):
					continue
			forget(peer_id)
	if dirty:
		revision += 1
		var rows := []
		for peer_id in seats:
			var entry: Dictionary = seats[peer_id]
			rows.append({"id": str(peer_id), "ready": entry.ready, "offline": entry.offline_since >= 0})
		var payload := JSON.print({"type": PACKET, "revision": revision, "seats": rows})
		var sent := true
		for peer_id in session.compatible_peers():
			if not session.send_payload(peer_id, payload):
				sent = false
		dirty = not sent


func receive(session: Node, peer_id: int, message: Dictionary, now: int) -> void:
	if not peer_id in session.compatible_peers():
		return
	if message.type == REQUEST:
		if typeof(message.get("ready")) == TYPE_BOOL:
			set_ready(session, peer_id, message.ready)
		return
	if peer_id != session.room_owner_id() or session.is_room_owner():
		return
	var sequence = message.get("revision")
	var rows = message.get("seats")
	if not typeof(sequence) in [TYPE_INT, TYPE_REAL] or sequence != int(sequence) or sequence < 0 or sequence > 2147483647 or not rows is Array or rows.size() > session.MAX_PLAYERS:
		return
	if owner == peer_id and sequence <= remote_revision:
		return
	var result := {}
	for row in rows:
		if not row is Dictionary or not row.get("id") is String or not row.id.is_valid_integer() or str(int(row.id)) != row.id or int(row.id) <= 0 or typeof(row.get("ready")) != TYPE_BOOL or typeof(row.get("offline")) != TYPE_BOOL:
			return
		var identity := int(row.id)
		if result.has(identity):
			return
		var previous: int = seats.get(identity, {}).get("offline_since", now)
		result[identity] = {"ready": row.ready and not row.offline, "offline_since": max(0, previous) if row.offline else -1}
	if not result.has(peer_id) or not result.has(session.local_player_id()):
		return
	owner = peer_id
	remote_revision = int(sequence)
	seats = result
