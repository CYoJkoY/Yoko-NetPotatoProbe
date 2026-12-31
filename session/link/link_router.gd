extends Reference

const Endpoint = preload("endpoint.gd")
const DirectSocket = preload("direct_socket.gd")
const DirectLink = preload("direct_link.gd")
const StunClient = preload("stun_client.gd")
const RoomKey = preload("../room_key.gd")

const VERSION := 1
const MODES := ["lan", "steam", "nat"]
const DIRECT_MODES := ["lan", "nat"]
const PREFERENCES := ["auto", "lan", "steam", "nat"]
const HEADER := 19
const TAG_SIZE := 32
const MAX_DIRECT_BYTES := DirectSocket.MAX_DATAGRAM - HEADER - TAG_SIZE
const OFFER_INTERVAL_MS := 3000
const OFFER_ATTEMPTS := 6
const RETRY_MS := 15000
const MAX_CANDIDATES := 8
const MARGIN_MS := 12
const STALE_MS := 8000
const DATA_MARKER := 0x44
const PROBE_MARKER := 0x50
const UNRELIABLE_MARKER := 0x55

var enabled := false
var stun_enabled := true
var include_loopback := false
var socket: Reference
var stun: Reference
var peers := {}
var candidates := []
var default_preference := "auto"
var error := ""
var _signaler: Object
var _secret := ""
var _room := 0
var _local_id := 0
var _opened := false
var _refresh_at := 0
var _stun_at := 0
var _local_id_bytes := PoolByteArray()
var _crypto := Crypto.new()
var _detached := []


func configure(signaler: Object, local_id: int, room: int, secret: String, loopback := false) -> bool:
	if not RoomKey.valid(secret) or local_id <= 0 or room <= 0 or signaler == null:
		return false
	_signaler = signaler
	_local_id = local_id
	_room = room
	_secret = secret
	_local_id_bytes = id_bytes(local_id)
	include_loopback = loopback
	enabled = true
	return true


func open(now: int) -> bool:
	if not enabled:
		return false
	if _opened:
		return true
	socket = DirectSocket.new()
	if not socket.open():
		error = socket.error
		socket = null
		enabled = false
		return false
	_opened = true
	_refresh_at = now
	_stun_at = now
	return true


func close() -> void:
	peers.clear()
	_detached.clear()
	candidates = []
	if stun != null:
		stun.close()
	if socket != null:
		socket.close()
	socket = null
	stun = null
	_opened = false
	_secret = ""
	_local_id_bytes = PoolByteArray()
	_signaler = null


func active() -> bool:
	return _opened


func attach(peer_id: int, now: int) -> void:
	if not _opened or peer_id <= 0 or peers.has(peer_id):
		return
	peers[peer_id] = {"local_offer": RoomKey.generate(), "remote_offer": "", "remote_candidates": [],
		"preference": default_preference, "remote_preference": "auto", "selected": "steam", "fallback": false,
		"challenger": "", "challenger_reply": -1,
		"links": {}, "pending": [], "costs": {"lan": -1, "nat": -1},
		"next_offer": now, "attempts": 0, "sent": 0}


func detach(peer_id: int) -> void:
	peers.erase(peer_id)


func poll(now: int, allowed: Array, steam_probes: Dictionary) -> Array:
	var incoming := []
	poll_into(now, allowed, steam_probes, incoming)
	return incoming


func poll_into(now: int, allowed: Array, steam_probes: Dictionary, incoming: Array) -> void:
	incoming.clear()
	if not _opened:
		return
	if stun_enabled and not allowed.empty() and now >= _stun_at:
		if stun == null:
			stun = StunClient.new()
		stun.begin(socket.socket, now)
		_stun_at = now + 60000
	var frame_count: int = socket.poll_into()
	var frame_index := 0
	while frame_index < frame_count:
		_handle_frame(socket.frame_at(frame_index), now, allowed, incoming)
		frame_index += 1
	if stun != null and not stun.done and stun.poll(now):
		_refresh_at = now
	if now >= _refresh_at:
		_refresh_candidates()
		_refresh_at = now + RETRY_MS
	for peer_id in peers:
		if not peer_id in allowed:
			_detached.append(peer_id)
			continue
		var entry: Dictionary = peers[peer_id]
		_offer(peer_id, entry, now)
		_probe(entry, now)
		if now >= entry.get("next_punch", 0):
			_start_punch(peer_id, entry, now)
		_punch(entry, now)
		_select(peer_id, entry, now, steam_probes)
	if not _detached.empty():
		for peer_id in _detached:
			peers.erase(peer_id)
		_detached.clear()


func send(peer_id: int, bytes: PoolByteArray) -> bool:
	if not _opened or bytes.empty() or bytes.size() > MAX_DIRECT_BYTES or not peers.has(peer_id):
		return false
	var entry: Dictionary = peers[peer_id]
	var mode: String = entry.selected
	if mode == "steam":
		return false
	var link = entry.links.get(mode, null)
	if link == null or not link.ready():
		return false
	var frame := PoolByteArray()
	frame.append(DATA_MARKER)
	frame.append_array(_local_id_bytes)
	frame.append(UNRELIABLE_MARKER)
	frame.append_array(bytes)
	frame.append_array(_crypto.hmac_digest(HashingContext.HASH_SHA256, entry.send_key, frame))
	if not socket.send(link.address, link.port, frame):
		link.fail()
		entry.challenger = ""
		entry.selected = "steam"
		entry.fallback = true
		return false
	entry.sent += 1
	return true


func selected(peer_id: int) -> String:
	if not peers.has(peer_id):
		return "steam"
	return peers[peer_id].selected


func probe_for(peer_id: int):
	if not peers.has(peer_id):
		return null
	var entry: Dictionary = peers[peer_id]
	if entry.selected == "steam":
		return null
	var link = entry.links.get(entry.selected, null)
	return null if link == null or not link.ready() else link.probe


func preference(peer_id: int) -> String:
	if not peers.has(peer_id):
		return default_preference
	return peers[peer_id].preference


func set_preference(peer_id: int, mode: String) -> bool:
	if not mode in PREFERENCES:
		return false
	if peer_id == 0:
		default_preference = mode
		for peer_id_key in peers:
			set_preference(peer_id_key, mode)
		return true
	if not peers.has(peer_id):
		return false
	var entry: Dictionary = peers[peer_id]
	if entry.preference != mode:
		entry.preference = mode
		entry.challenger = ""
		_schedule_offer(entry)
	return true


func status(peer_id: int, steam_probe: Reference, now: int) -> Dictionary:
	var entry: Dictionary = peers.get(peer_id, {})
	var links := []
	for mode in MODES:
		var item := {"mode": mode, "state": "idle", "ready": false, "rtt_ms": -1, "timeout": false, "quality": {}, "cost": -1}
		if mode == "steam":
			item.ready = true
			item.state = "ready"
			if steam_probe != null:
				item.rtt_ms = steam_probe.rtt_ms
				item.timeout = steam_probe.timeout
				item.quality = steam_probe.quality()
				item.cost = steam_probe.route_cost(now)
		else:
			var link = entry.get("links", {}).get(mode, null)
			if link != null:
				item.state = link.state
				item.ready = link.ready()
				item.rtt_ms = link.probe.rtt_ms
				item.timeout = link.probe.timeout
				item.quality = link.probe.quality()
				item.cost = link.probe.route_cost(now)
			else:
				for pending in entry.get("pending", []):
					if pending.kind == mode:
						item.state = pending.state
						break
		links.append(item)
	return {"preference": entry.get("preference", default_preference), "selected": entry.get("selected", "steam"),
		"fallback": entry.get("fallback", false), "attempts": entry.get("attempts", 0),
		"sent": entry.get("sent", 0), "links": links}


func receive_signal(peer_id: int, message: Dictionary, now: int) -> void:
	if not _opened or not peers.has(peer_id):
		return
	if message.get("type", "") != "link_offer" or message.get("version", -1) != VERSION:
		return
	var nonce = message.get("nonce", null)
	if not RoomKey.valid(nonce):
		return
	var preference = message.get("preference")
	var list = message.get("candidates", null)
	if not preference in PREFERENCES or not list is Array or list.size() > MAX_CANDIDATES:
		return
	var parsed := []
	for candidate in list:
		if not candidate is Dictionary:
			return
		var address = candidate.get("a", null)
		var port = candidate.get("p", null)
		if not address is String or not Endpoint.usable(address) or not Endpoint.valid_port(port):
			return
		if Endpoint.loopback(address) and not include_loopback:
			return
		parsed.append({"a": address, "p": int(port)})
	var expected := RoomKey.link_offer_proof(_secret, _room, peer_id, _local_id, nonce, preference, list)
	if not RoomKey.matches(expected, message.get("proof", null)):
		return
	var entry: Dictionary = peers[peer_id]
	if entry.remote_preference != preference:
		entry.remote_preference = preference
		entry.challenger = ""
	if entry.remote_offer != nonce:
		entry.challenger = ""
		entry.links.clear()
		entry.pending.clear()
		entry.selected = "steam"
		entry.remote_offer = nonce
		entry.next_punch = now
		_schedule_offer(entry)
		entry.send_key = RoomKey.link_frame_proof(_secret, _room, _local_id, peer_id, "data", entry.local_offer, nonce).to_ascii()
		entry.receive_key = RoomKey.link_frame_proof(_secret, _room, peer_id, _local_id, "data", nonce, entry.local_offer).to_ascii()
	if not _same_candidates(entry.remote_candidates, parsed):
		entry.remote_candidates = parsed
		entry.pending.clear()
		entry.next_punch = now


static func id_bytes(value: int) -> PoolByteArray:
	var text := str(value)
	while text.length() < 17:
		text = "0" + text
	return text.to_ascii()


static func read_id(bytes: PoolByteArray) -> int:
	if bytes.size() < 18:
		return 0
	var value := 0
	for index in range(1, 18):
		var digit := int(bytes[index]) - 48
		if digit < 0 or digit > 9:
			return 0
		value = value * 10 + digit
	return value


static func _same_candidates(previous: Array, current: Array) -> bool:
	if previous.size() != current.size():
		return false
	for index in range(current.size()):
		if previous[index].a != current[index].a or previous[index].p != current[index].p:
			return false
	return true


func _refresh_candidates() -> void:
	var list := []
	if socket == null or not socket.bound:
		candidates = list
		return
	if stun != null and not stun.done and not candidates.empty():
		return
	if stun != null and stun.done:
		for endpoint in stun.endpoints:
			if Endpoint.classify(endpoint.address) == "nat" and Endpoint.valid_port(endpoint.port):
				list.append({"a": endpoint.address, "p": int(endpoint.port)})
	var addresses := ["127.0.0.1"] if include_loopback else Endpoint.local_addresses()
	for address in addresses:
		if Endpoint.private_address(address):
			list.append({"a": address, "p": socket.port})
	if list.size() > MAX_CANDIDATES:
		list.resize(MAX_CANDIDATES)
	if not _same_candidates(candidates, list):
		candidates = list
		for entry in peers.values():
			_schedule_offer(entry)


func _handle_frame(frame: Dictionary, now: int, allowed: Array, incoming: Array) -> void:
	var data: PoolByteArray = frame.data
	if data.size() < 2:
		return
	if stun != null and StunClient.looks_like_response(data):
		stun.receive(data, frame.address, frame.port)
		return
	if data[0] == DATA_MARKER or data[0] == PROBE_MARKER:
		if data.size() <= HEADER + TAG_SIZE or data[18] != UNRELIABLE_MARKER:
			return
		var sender := read_id(data)
		if not sender in allowed or not peers.has(sender):
			return
		var link = _link_at(frame.address, int(frame.port), sender)
		if link == null or not link.ready():
			return
		var end := data.size() - TAG_SIZE
		var expected := _crypto.hmac_digest(HashingContext.HASH_SHA256, peers[sender].receive_key, data.subarray(0, end - 1))
		if not _crypto.constant_time_compare(expected, data.subarray(end, data.size() - 1)):
			return
		var payload := data.subarray(HEADER, end - 1)
		if data[0] == DATA_MARKER:
			incoming.append({"peer_id": sender, "data": payload, "probe": link.probe})
		elif payload.size() <= 1024:
			var parsed_probe := JSON.parse(payload.get_string_from_utf8())
			if parsed_probe.error != OK or not parsed_probe.result is Dictionary:
				return
			var probe_message: Dictionary = parsed_probe.result
			if probe_message.get("type", "") != "ping" and probe_message.get("type", "") != "pong":
				return
			var reply: String = link.probe.receive(probe_message, now, now)
			if not reply.empty():
				_send_probe(link, reply)
		return
	if data.size() > 1024 or data[0] != 123:
		return
	var parsed := JSON.parse(data.get_string_from_utf8())
	if parsed.error != OK or not parsed.result is Dictionary:
		return
	var message: Dictionary = parsed.result
	var type = message.get("type", "")
	if type != "link_syn" and type != "link_ack":
		return
	var claimed = message.get("sender")
	if not claimed is String or claimed.length() > 17 or not claimed.is_valid_integer():
		return
	var sender_id := int(claimed)
	if not sender_id in allowed or not peers.has(sender_id):
		return
	var entry: Dictionary = peers[sender_id]
	if entry.remote_offer.empty():
		return
	var target = _link_at(frame.address, int(frame.port), sender_id)
	var reflexive: bool = target == null
	if target == null:
		if type == "link_ack" or not Endpoint.usable(frame.address) or not Endpoint.valid_port(frame.port):
			return
		if entry.pending.size() >= MAX_CANDIDATES + 1 or (Endpoint.loopback(frame.address) and not include_loopback):
			return
		var kind := Endpoint.classify(frame.address)
		if kind.empty():
			return
		target = DirectLink.new()
		target.configure(sender_id, frame.address, int(frame.port), kind, now)
	if type == "link_syn":
		var ack: String = target.accept_syn(message, _secret, _room, _local_id, entry.local_offer, entry.remote_offer)
		if ack.empty():
			return
		if reflexive:
			entry.pending.append(target)
		_send_control(target, ack)
	elif not target.accept_ack(message, _secret, _room, _local_id, entry.local_offer, entry.remote_offer):
		return
	if target.ready() and entry.links.get(target.kind) != target:
		target.probe.next_at = now + 2 * DirectLink.PUNCH_INTERVAL_MS
		_promote(entry, target)


static func _schedule_offer(entry: Dictionary) -> void:
	entry.next_offer = 0
	entry.attempts = 0


func _offer(peer_id: int, entry: Dictionary, now: int) -> void:
	if now < int(entry.next_offer):
		return
	if entry.links.size() == 2:
		entry.attempts = 0
		entry.next_offer = now + RETRY_MS
	else:
		entry.attempts = int(entry.attempts) + 1
		entry.next_offer = now + OFFER_INTERVAL_MS
		if entry.attempts >= OFFER_ATTEMPTS:
			entry.attempts = 0
			entry.next_offer += RETRY_MS
	var payload := JSON.print({"type": "link_offer", "version": VERSION, "nonce": entry.local_offer,
		"preference": entry.preference,
		"proof": RoomKey.link_offer_proof(_secret, _room, _local_id, peer_id, entry.local_offer, entry.preference, candidates),
		"candidates": candidates})
	_signaler.call("_link_signal", peer_id, payload)


func _start_punch(peer_id: int, entry: Dictionary, now: int) -> void:
	entry.next_punch = now + RETRY_MS
	if entry.remote_offer.empty():
		return
	for candidate in entry.remote_candidates:
		if entry.pending.size() >= MAX_CANDIDATES:
			return
		var kind := Endpoint.classify(candidate.a)
		if kind.empty() or entry.links.has(kind):
			continue
		if _link_at(candidate.a, candidate.p, peer_id) != null:
			continue
		var link := DirectLink.new()
		link.configure(peer_id, candidate.a, candidate.p, kind, now)
		entry.pending.append(link)


func _punch(entry: Dictionary, now: int) -> void:
	if entry.pending.empty():
		return
	var index := 0
	while index < entry.pending.size():
		var link = entry.pending[index]
		if link.expired(now):
			link.fail()
			entry.pending.remove(index)
			continue
		if link.due(now):
			_send_control(link, link.syn_frame(_secret, _room, _local_id, entry.local_offer, entry.remote_offer, now))
		index += 1


func _probe(entry: Dictionary, now: int) -> void:
	if entry.links.empty():
		return
	for kind in DIRECT_MODES:
		var link = entry.links.get(kind, null)
		if link == null:
			continue
		if not link.ready() or (link.probe.timeout and (link.probe.last_reply < 0 or now - link.probe.last_reply > STALE_MS)):
			entry.links.erase(kind)
			entry.next_punch = now
			entry.challenger = ""
			_schedule_offer(entry)
			continue
		if link.probe.due(now):
			var text: String = link.probe.next_ping(now)
			if not text.empty():
				_send_probe(link, text)


func _select(peer_id: int, entry: Dictionary, now: int, steam_probes: Dictionary) -> void:
	var steam_probe = steam_probes.get(peer_id, null)
	var steam_cost: int = steam_probe.route_cost(now) if steam_probe != null else -1
	for kind in DIRECT_MODES:
		var link = entry.links.get(kind, null)
		entry.costs[kind] = link.probe.route_cost(now) if link != null and link.ready() else -1
	var preference: String = entry.preference
	if preference == "auto":
		preference = entry.remote_preference
	elif entry.remote_preference != "auto" and entry.remote_preference != preference:
		entry.selected = "steam"
		entry.fallback = true
		return
	if preference == "steam":
		entry.selected = "steam"
		entry.fallback = false
		return
	if preference == "lan" or preference == "nat":
		if int(entry.costs.get(preference, -1)) >= 0:
			entry.selected = preference
			entry.fallback = false
		else:
			entry.selected = "steam"
			entry.fallback = true
		return
	var candidate := "steam"
	var candidate_cost := steam_cost
	var direct_available := false
	for kind in DIRECT_MODES:
		var cost := int(entry.costs.get(kind, -1))
		if cost < 0:
			continue
		direct_available = true
		if candidate_cost < 0 or cost < candidate_cost:
			candidate = kind
			candidate_cost = cost
	entry.fallback = not direct_available and (entry.selected != "steam" or entry.fallback)
	if candidate_cost < 0:
		entry.challenger = ""
		entry.selected = "steam"
		return
	var current: String = entry.selected
	var current_cost: int = steam_cost if current == "steam" else int(entry.costs.get(current, -1))
	if current_cost < 0:
		entry.challenger = ""
		entry.selected = candidate
		entry.fallback = current != "steam" and candidate == "steam"
		return
	if candidate == current or candidate_cost + MARGIN_MS > current_cost:
		entry.challenger = ""
		return
	var candidate_probe = steam_probe if candidate == "steam" else entry.links[candidate].probe
	if entry.challenger != candidate:
		entry.challenger = candidate
		entry.challenger_reply = candidate_probe.last_reply
	elif candidate_probe.last_reply > entry.challenger_reply:
		entry.selected = candidate
		entry.challenger = ""
		entry.fallback = false


func _promote(entry: Dictionary, link) -> void:
	entry.pending.erase(link)
	if not entry.links.has(link.kind) or not entry.links[link.kind].ready():
		entry.links[link.kind] = link
	var keep := []
	for other in entry.pending:
		if other.kind != link.kind:
			keep.append(other)
	entry.pending = keep


func _link_at(address: String, port: int, only_peer := 0):
	for peer_id in peers:
		if only_peer != 0 and peer_id != only_peer:
			continue
		var entry: Dictionary = peers[peer_id]
		for kind in entry.links:
			var link = entry.links[kind]
			if link.address == address and link.port == port:
				return link
		for link in entry.pending:
			if link.address == address and link.port == port:
				return link
	return null


func _send_control(link, text: String) -> bool:
	if socket == null:
		return false
	return socket.send(link.address, link.port, text.to_utf8())


func _send_probe(link, text: String) -> bool:
	if socket == null or not peers.has(link.peer_id) or not link.ready():
		return false
	var entry: Dictionary = peers[link.peer_id]
	if not entry.has("send_key"):
		return false
	var frame := PoolByteArray([PROBE_MARKER])
	frame.append_array(_local_id_bytes)
	frame.append(UNRELIABLE_MARKER)
	frame.append_array(text.to_utf8())
	frame.append_array(_crypto.hmac_digest(HashingContext.HASH_SHA256, entry.send_key, frame))
	return socket.send(link.address, link.port, frame)
