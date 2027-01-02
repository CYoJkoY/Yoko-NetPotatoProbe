extends SceneTree

const Delivery = preload("../session/motion_delivery.gd")
const ModState = preload("../session/mod_state.gd")
const Session = preload("../session/private_lobby_session.gd")
const SessionTests = preload("private_lobby_session_tests.gd")
const Codec = preload("../run/native_motion_codec.gd")
const Probe = preload("../session/link_probe.gd")

class Sender:
	const P2P_SEND_UNRELIABLE_NO_DELAY := 1
	var packets := []
	var fail_peer := -1
	var probe := Probe.new()

	func _send_bytes(peer: int, bytes: PoolByteArray, kind: int) -> bool:
		packets.append({"peer": peer, "bytes": bytes, "kind": kind})
		return peer != fail_peer

	func _motion_probe(_peer: int):
		return probe

class StateSession:
	var lobby_id := 123
	var local_manifest := {"channels": {}}
	var peer_states := {}
	var peers := [1, 2, 3, 4, 5, 6, 7]
	var packets := []
	var fail_peer := -1
	var identity := 100
	var owner := 100

	func local_player_id() -> int:
		return identity

	func room_owner_id() -> int:
		return owner

	func is_room_owner() -> bool:
		return owner == identity

	func compatible_peers() -> Array:
		return peers

	func send_payload(peer: int, payload: String) -> bool:
		packets.append({"peer": peer, "payload": payload})
		return peer != fail_peer

class CaptureSession:
	extends Session
	var packets := []
	var backend_opens := 0
	var backend_closes := 0

	func _checkpoint_roster_valid() -> bool:
		return true

	func _open_backend(_epoch: int) -> void:
		backend_opens += 1

	func _close_backend() -> void:
		backend_closes += 1
		_battle_backend = null

	func _send_bytes(peer_id: int, bytes: PoolByteArray, send_type: int) -> bool:
		packets.append({"peer": peer_id, "bytes": bytes, "kind": send_type})
		return true

class Roster:
	var peers := [200]
	var enemy_stream = {"host": 100}
	var player_stream: Reference
	var prepared_wave := "a".repeat(64)

class Stream:
	var host := 100
	var checkpoint := "a".repeat(64)
	var message := {}

	func finishing() -> bool:
		return false

	func expired(_now: int) -> bool:
		return false

	func take_hits() -> Dictionary:
		return {}

	func take_refresh(_now: int) -> Dictionary:
		return {}

	func sample(_now: int) -> Dictionary:
		return message

	func wire_frame(value: Dictionary) -> Dictionary:
		return value

	func epoch() -> String:
		return "b".repeat(64)

class Players:
	var poses := {200: {"position": Vector2.ZERO, "seen": 200}}

	func prune(_now: int) -> void:
		pass

	func sample(_now: int) -> Dictionary:
		return {}

var failures := 0


func _init() -> void:
	call_deferred("run_tests")


func check(condition: bool, label: String) -> void:
	if not condition:
		failures += 1
		printerr("FAIL send scheduling: " + label)


func run_tests() -> void:
	get_root().get_node("CursorManager").set_process(false)
	test_fragments()
	test_limits()
	test_session_delivery()
	test_worker_interest()
	test_mod_budget()
	test_membership_scope()
	if failures == 0:
		print("NetPotatoProbe: PASS motion fragmentation/reordering/expiry, send budgets/fairness, reliable-event isolation, worker-independent interest, membership scope; simulated transport")
	quit(1 if failures else 0)


func test_fragments() -> void:
	var queue := Delivery.new()
	var sender := Sender.new()
	var prefix := "123:".to_utf8()
	var original := ("123:" + "abcd".repeat(5000)).to_utf8()
	check(queue.enqueue(200, original, 0), "enqueue valid large frame")
	for tick in range(20):
		queue.pump(sender, prefix, tick * 20)
		if queue.outgoing.empty():
			break
	check(queue.outgoing.empty() and sender.packets.size() > 1, "complete bounded send")
	var receiver := Delivery.new()
	var result := PoolByteArray()
	sender.packets.invert()
	for packet in sender.packets:
		check(packet.bytes.size() <= Delivery.DATAGRAM_BYTES and packet.kind == 1, "unreliable MTU includes authenticated LAN/NAT overhead")
		var body: PoolByteArray = packet.bytes.subarray(prefix.size(), packet.bytes.size() - 1)
		var received := receiver.receive(100, body, prefix.size(), 100)
		check(receiver.receive(100, body, prefix.size(), 100).empty(), "duplicate suppressed")
		if not received.empty():
			result = received
	check(result == original, "reverse-order byte-identical reassembly")
	check(receiver.incoming.empty(), "completed assembly released")
	var first: PoolByteArray = sender.packets[0].bytes
	var fragment := first.subarray(prefix.size(), first.size() - 1)
	check(receiver.receive(100, fragment, prefix.size(), 101).empty(), "completed frame not replayed")
	receiver.clear()
	receiver.receive(100, fragment, prefix.size(), 100)
	receiver.prune(600)
	check(receiver.incoming.empty() and receiver.expired == 1, "lost-fragment expiry")
	check(receiver.receive(100, fragment, prefix.size(), 610).empty() and receiver.incoming.empty(), "expired serial cannot restart assembly")
	var serial: int = queue._serial
	queue.clear()
	queue.enqueue(200, original, 700)
	check(queue._serial > serial, "wave reset cannot reuse delayed fragment serial")
	queue.enqueue(200, original, 710)
	queue.prune(1300)
	check(queue.outgoing.empty(), "stall discards expired active and replacement together")
	queue.enqueue(200, original, 1400)
	queue.enqueue(200, original, 1850)
	queue.prune(1900)
	check(queue.outgoing.has(200) and queue.outgoing[200].active.born == 1850, "fresh replacement survives expired active frame")
	var malformed := fragment
	malformed[10] = 0
	malformed[11] = 0
	malformed[12] = 0
	malformed[13] = 0
	check(receiver.receive(100, malformed, prefix.size(), 610).empty(), "invalid length rejected")


func test_limits() -> void:
	var queue := Delivery.new()
	var sender := Sender.new()
	var bytes := "x".repeat(100000).to_utf8()
	for peer in range(1, 8):
		check(queue.enqueue(peer, bytes, 0), "seven outbound peers")
	check(not queue.enqueue(8, bytes, 0), "bounded peer count")
	check(not queue.enqueue(1, "x".repeat(262145).to_utf8(), 0), "oversize rejected")
	queue.enqueue(1, "old".repeat(40000).to_utf8(), 1)
	queue.enqueue(1, "new".repeat(40000).to_utf8(), 2)
	check(queue.outgoing[1].latest.bytes.get_string_from_ascii().begins_with("new") and queue.superseded == 1, "latest unsent state coalesced")
	queue.pump(sender, "123:".to_utf8(), 20)
	check(sender.packets.size() <= Delivery.MAX_PACKETS and queue.sent_bytes <= Delivery.MAX_SEND_BYTES, "global packet and byte budget")
	var visited := {}
	for packet in sender.packets:
		visited[packet.peer] = true
	check(visited.size() == 7, "round-robin reaches every peer")
	queue.prune(501)
	check(queue.outgoing.size() == 1 and queue.outgoing[1].active.born == 2, "expired active yields to fresh latest")
	queue.prune(502)
	check(queue.outgoing.empty(), "stalled sender memory bounded by expiry")
	queue.enqueue(1, bytes, 600)
	sender.fail_peer = 1
	queue.pump(sender, "123:".to_utf8(), 600)
	check(queue.outgoing.empty(), "failed send releases queue")


func frame() -> Dictionary:
	var rows := []
	var bullets := []
	for index in range(256):
		rows.append([index + 1, 10, 20])
		bullets.append([index + 1, 30, 40])
	return {"type": "netpotato_enemies_v8", "anchor": 42, "checkpoint": "a".repeat(64), "sequence": 43,
		"rows": rows, "bullets": bullets, "contacts": [], "drops": [], "consumables": [], "remaining_ms": 74000,
		"halfway": false, "epoch": "b".repeat(64), "after_event": 2, "host_ms": 100,
		"drop_count": 0, "consumable_count": 0}


func test_session_delivery() -> void:
	var sender := CaptureSession.new()
	sender.lobby_id = 123
	sender.checkpoints = Roster.new()
	sender.peer_states[200] = {"probe": Probe.new()}
	var message := frame()
	var bytes := sender._room_prefix_bytes()
	bytes.append_array(Codec.encode(message))
	check(bytes.size() > 1200, "integration frame actually exceeds MTU")
	check(sender._broadcast_frame(bytes, true, 0) and sender.packets.empty(), "large motion queued, not reliable")
	for tick in range(20):
		sender._motion_delivery.pump(sender, sender._room_prefix_bytes(), tick * 20)
		if sender._motion_delivery.outgoing.empty():
			break
	var receiver := Session.new()
	var steam := SessionTests.FakeSteam.new()
	steam.local_id = 200
	steam.members = [100, 200]
	receiver.steam = steam
	receiver.lobby_id = 123
	receiver.checkpoints = Roster.new()
	receiver.peer_states[100] = {"probe": Probe.new(), "remote_accepted_local": true, "local_accepted_remote": true}
	var received := {}
	for packet in sender.packets:
		check(packet.kind == Session.P2P_SEND_UNRELIABLE_NO_DELAY, "motion never escalates to reliable")
		var decoded: Dictionary = receiver._packet_message(100, packet.bytes)
		if not decoded.empty():
			received = decoded
	check(received.get("rows") == message.rows and received.get("bullets") == message.bullets, "real session receiver round trip")
	if not sender.packets.empty():
		check(receiver._packet_message(300, sender.packets[0].bytes).empty(), "unverified sender rejected")
		receiver.lobby_id = 456
		check(receiver._packet_message(100, sender.packets[0].bytes).empty(), "wrong room rejected")
	sender.packets.clear()
	check(sender._broadcast_frame(bytes, false, 500), "reliable event frame accepted")
	check(sender.packets.size() == 1 and sender.packets[0].kind == Session.P2P_SEND_RELIABLE, "reliable events not fragmented or dropped")
	sender.packets.clear()
	check(sender._send_motion_bytes(200, "x".repeat(1180).to_utf8(), 600), "direct-overhead boundary accepted")
	check(sender.packets.empty() and sender._motion_delivery.outgoing.has(200), "Steam-sized motion fragments to fit LAN/NAT too")
	sender.free()
	receiver.free()


func test_mod_budget() -> void:
	var session := StateSession.new()
	var state := ModState.new()
	for peer in session.peers:
		session.peer_states[peer] = {"remote_challenge": "c".repeat(64)}
	for index in range(32):
		var channel := "Test_%s" % index
		session.local_manifest.channels[channel] = 1
		check(state.publish(session, channel, {"value": index, "quoted": "\"\\\n", "padding": "x".repeat(7600)}), "publish maximum channel set")
	var reached := {}
	for tick in range(250):
		session.packets.clear()
		state.flush(session, tick * 20)
		var byte_count := 0
		check(session.packets.size() <= ModState.MAX_FLUSH_MESSAGES, "state message budget")
		for packet in session.packets:
			byte_count += packet.payload.to_utf8().size() + 4
			var parsed := JSON.parse(packet.payload)
			check(parsed.error == OK, "cached state serialization valid")
			if parsed.error == OK:
				check(parsed.result.data.quoted == "\"\\\n", "cached JSON escaping preserved")
				reached[str(packet.peer) + parsed.result.channel] = true
		check(byte_count <= ModState.MAX_FLUSH_BYTES, "state byte budget")
	check(reached.size() == 224, "all peers and channels eventually served")
	session.packets.clear()
	state.flush(session, 6000)
	check(session.packets.empty(), "unchanged state not resent")
	check(state.publish(session, "Test_0", {"version": 2}), "state update accepted")
	check(state.publish(session, "Test_0", {"version": 3}), "unsent state superseded")
	session.fail_peer = 1
	for tick in range(20):
		state.flush(session, 6100 + tick * 20)
	check(state.delivered[1].Test_0.revision == 1 and state.delivered[7].Test_0.revision == 3, "failed peer does not starve others or mark delivered")
	session.fail_peer = -1
	state.flush(session, 7000)
	check(state.delivered[1].Test_0.revision == 3, "failed state retried")
	session.peer_states[1].remote_challenge = "d".repeat(64)
	state.flush(session, 7200)
	check(state.delivered[1].Test_0.challenge == "d".repeat(64), "reconnect challenge replays state")
	session.owner = 200
	session.identity = 200
	state.flush(session, 7400)
	check(state.owner == 200 and state.latest.Test_0.revision == 1, "authority change invalidates cached envelopes")


func test_worker_interest() -> void:
	var sender := CaptureSession.new()
	sender.steam = SessionTests.FakeSteam.new()
	sender.lobby_id = 123
	sender.checkpoints = Roster.new()
	var stream := Stream.new()
	stream.message = frame()
	stream.message.rows = []
	stream.message.bullets = [[1, 30, 40], [2, 10000, 10000]]
	sender.checkpoints.enemy_stream = stream
	sender.checkpoints.player_stream = Players.new()
	sender.peer_states[200] = {"probe": Probe.new()}
	sender._managed_requested = true
	sender._battle_backend = Reference.new()
	sender._poll_enemies(100)
	sender._poll_enemies(200)
	check(sender.backend_opens == 0 and sender.backend_closes == 1, "native per-player path closes unused worker")
	check(sender.packets.size() == 2, "native motion still sent with worker requested")
	if sender.packets.size() == 2:
		var bytes: PoolByteArray = sender.packets[1].bytes
		var result = Codec.decode(bytes.subarray(4, bytes.size() - 1))
		check(result is Dictionary and result.bullets == [[1, 30, 40]], "interest filtering retained with worker requested")
	sender.free()


func test_membership_scope() -> void:
	var session := Session.new()
	var steam := SessionTests.FakeSteam.new()
	steam.members = [100, 200]
	session.steam = steam
	session.lobby_id = 123
	session._member_scope = true
	for _index in range(100):
		check(session._is_lobby_member(200), "cached membership correct")
	check(session.membership_builds == 1, "single membership snapshot per pump")
	session._member_scope = false
	steam.members = [100]
	check(not session._is_lobby_member(200), "outside-pump membership fresh")
	session._member_scope = true
	session._member_room = -1
	check(not session._is_lobby_member(200), "next pump observes departure")
	session.free()
