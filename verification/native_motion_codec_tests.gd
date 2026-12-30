extends SceneTree

const Codec = preload("../run/native_motion_codec.gd")
const Session = preload("../session/private_lobby_session.gd")
const Probe = preload("../session/link_probe.gd")


class CaptureLan:
	var local_id := 100
	var members := [100, 1, 2, 3, 4, 5, 6, 7]
	var blocked := []
	var packets := {}

	func send(peer_id: int, packet: PoolByteArray, _reliable: bool) -> bool:
		packets[peer_id] = packet
		return true

	func _is_lobby_member(peer_id: int) -> bool:
		return peer_id in members

	func _blocked(peer_id: int) -> bool:
		return peer_id in blocked


class Roster:
	var peers := [1, 2, 3, 4, 5, 6, 7]
	var enemy_stream := {"host": 100}


func _sender():
	var sender = Session.new()
	sender.lobby_id = 123
	sender.lan = CaptureLan.new()
	sender.local_manifest = {"version": "test"}
	sender.checkpoints = Roster.new()
	for peer_id in sender.checkpoints.peers:
		sender.peer_states[peer_id] = {"probe": Probe.new()}
	return sender


func _check_fanout(sender, receiver, message: Dictionary) -> bool:
	var poses := {2: {"position": Vector2.ZERO, "seen": 100}, 3: {"position": Vector2(5000, 0), "seen": 100}}
	sender._motion_interest.observe(message.bullets, 0)
	sender._motion_interest.observe(message.bullets, 100)
	sender.peer_states[7].probe._skip = 1
	sender._send_native_motion(message, poses, 100)
	var packets: Dictionary = sender.lan.packets
	if packets.size() != 6 or packets.has(7):
		printerr("fanout count=%d ids=%s" % [packets.size(), packets.keys()])
		return false
	var framed_prefix: PoolByteArray = "123:".to_utf8()
	for peer_id in range(1, 7):
		var expected: Dictionary = message.duplicate()
		if peer_id == 2:
			expected.bullets = [message.bullets[1]]
		elif peer_id == 3:
			expected.bullets = []
		var decoded: Dictionary = receiver._packet_message(100, packets[peer_id])
		if packets[peer_id] != framed_prefix + Codec.encode(expected) or decoded.get("bullets") != expected.bullets or decoded.get("rows") != message.rows:
			printerr("fanout packet peer=%d decoded=%s expected_bullets=%s prefix=%s compatible=%s host=%s first=%d" % [peer_id, decoded, expected.bullets, receiver._room_prefix_text(), receiver.compatible_peers(), receiver.checkpoints.enemy_stream.host, packets[peer_id][0]])
			return false
	var old_packet: PoolByteArray = packets[1]
	sender.lobby_id = 456
	receiver.lobby_id = 456
	packets.clear()
	var next: Dictionary = message.duplicate()
	next.sequence += 1
	next.bullets = []
	sender._send_native_motion(next, {}, 200)
	if not receiver._packet_message(100, old_packet).empty() or packets.size() != 7 or packets[1] != "456:".to_utf8() + Codec.encode(next):
		printerr("fanout room change old=%s count=%d has7=%s peer1=%s" % [receiver._packet_message(100, old_packet), packets.size(), packets.has(7), packets.get(1, PoolByteArray()) == "456:".to_utf8() + Codec.encode(next)])
		return false
	next.rows = [[1, 0.5, 0]]
	sender._send_native_motion(next, {}, 300)
	var fallback_ok: bool = packets[1] == "456:".to_utf8() + JSON.print(next).to_utf8() and receiver._packet_message(100, packets[1]).get("sequence") == next.sequence
	if not fallback_ok:
		printerr("fanout fallback packet=%s decoded=%s" % [packets.get(1, PoolByteArray()), receiver._packet_message(100, packets.get(1, PoolByteArray()))])
	return fallback_ok

func _init() -> void:
	call_deferred("run_tests")

func run_tests() -> void:
	create_timer(15.0).connect("timeout", self, "quit", [1])
	get_root().get_node("CursorManager").set_process(false)
	var rows := []
	for index in range(20):
		rows.append([index + 11, index * 13 - 80, index * 9 + 20])
	rows.append(1)
	rows.append([2, 1, -1000000, 1000000, 20, 30, 0, 2])
	var message := {"type": "netpotato_enemies_v8", "anchor": 42, "checkpoint": "a".repeat(64), "sequence": 43, "rows": rows, "bullets": [[1, -1000000, 1000000], [2, 10, -12]], "contacts": [], "drops": [], "consumables": [], "remaining_ms": 74000, "halfway": false, "epoch": "b".repeat(64), "after_event": 2, "host_ms": 1234567, "drop_count": 0, "consumable_count": 0}
	var encoded: PoolByteArray = Codec.encode(message)
	var shared_prefix: PoolByteArray = Codec.encode_prefix(message)
	assert(not shared_prefix.empty() and Codec.append_bullets(shared_prefix, message.bullets) == encoded)
	if encoded.empty():
		printerr("FAIL native motion codec rejected its test frame")
		quit(1)
		return
	assert(encoded.size() > 2 and encoded[0] == Codec.MARKER and encoded[1] == Codec.VERSION)
	var decoded = Codec.decode(encoded)
	if not decoded is Dictionary or decoded.anchor != 42 or decoded.sequence != 43 or decoded.rows != message.rows or decoded.bullets != message.bullets or decoded.checkpoint != message.checkpoint:
		printerr("FAIL native motion codec round trip")
		quit(1)
		return
	for size in range(encoded.size()):
		var truncated := PoolByteArray() if size == 0 else encoded.subarray(0, size - 1)
		assert(Codec.decode(truncated) == null)
	assert(Codec.decode(encoded + PoolByteArray([0])) == null)
	var invalid: Dictionary = message.duplicate(true)
	invalid.contacts = [{"event": 1}]
	assert(Codec.encode(invalid).empty())
	invalid = message.duplicate(true)
	invalid.rows = [[1, INF, 0]]
	assert(Codec.encode(invalid).empty())
	invalid.rows = [2147483648]
	assert(Codec.encode(invalid).empty())
	invalid.rows = [0]
	assert(Codec.encode(invalid).empty())
	invalid.rows = [[1, 0, 0, 0, 20, 30, 0, 2]]
	assert(Codec.encode(invalid).empty())
	invalid.rows = [[1, 2, 0, 0, -1, 30, 0, 2]]
	assert(Codec.encode(invalid).empty())
	invalid.rows = [1]
	invalid.bullets = [[1, 1000001, 0]]
	assert(Codec.encode(invalid).empty())
	var large: Dictionary = message.duplicate(true)
	large.rows.clear()
	large.bullets.clear()
	for index in range(Codec.MAX_ROWS):
		large.rows.append([index + 1, 1, -1000000, 1000000, 20, 30, 0, 2])
		large.bullets.append([index + 1, -1000000, 1000000])
	var large_packet := Codec.encode(large)
	assert(not large_packet.empty() and Codec.decode(large_packet).rows == large.rows and Codec.decode(large_packet).bullets == large.bullets)
	var shared_large_prefix: PoolByteArray = Codec.encode_prefix(large)
	var filtered_bullets: Array = large.bullets.slice(0, 63)
	var filtered_packet: PoolByteArray = Codec.append_bullets(shared_large_prefix, filtered_bullets)
	assert(Codec.decode(filtered_packet).rows == large.rows and Codec.decode(filtered_packet).bullets == filtered_bullets)
	large.bullets.append([513, 0, 0])
	assert(Codec.encode(large).empty())
	large = message.duplicate(true)
	large.debug = "x".repeat(65536)
	assert(Codec.encode(large).empty())
	if Codec.decode(PoolByteArray([Codec.MARKER, Codec.VERSION, 1, 2, 3])) != null or Codec.decode(PoolByteArray([Codec.MARKER, Codec.VERSION + 1, 1])) != null or not Codec.encode({"type": "other", "anchor": 1}).empty():
		printerr("FAIL native motion codec rejection")
		quit(1)
		return
	var json_size: int = JSON.print(message).to_utf8().size()
	if encoded.size() >= json_size:
		printerr("FAIL native motion codec was not smaller than the JSON frame")
		quit(1)
		return
	var session = Session.new()
	session.lobby_id = 123
	var framed: PoolByteArray = "123:".to_utf8() + encoded
	var text: String = session._packet_text(1, framed)
	assert(session._packet_message(1, framed).bullets == message.bullets)
	assert(session._packet_message(1, "124:".to_utf8() + encoded).empty())
	assert(session._packet_message(1, "123:".to_utf8() + encoded.subarray(0, 5)).empty())
	var parsed = JSON.parse(text.substr(4))
	var framed_rows: Array = parsed.result.get("rows", []) if parsed.error == OK else []
	if parsed.error != OK or framed_rows.size() != message.rows.size() or framed_rows[0][0] != message.rows[0][0] or framed_rows[0][1] != message.rows[0][1] or framed_rows[0][2] != message.rows[0][2]:
		printerr("FAIL native motion room framing: err=%d rows=%d expected=%d" % [parsed.error, parsed.result.get("rows", []).size(), message.rows.size()])
		quit(1)
		return
	var sender = _sender()
	session.lobby_id = 123
	session.lan = CaptureLan.new()
	session.local_manifest = {"version": "test"}
	session.peer_states[100] = {"local_accepted_remote": true, "remote_accepted_local": true, "probe": Probe.new()}
	session.checkpoints = Roster.new()
	var delivered := _check_fanout(sender, session, message)
	sender.free()
	session.free()
	if not delivered:
		printerr("FAIL native motion paced fanout to receiver")
		quit(1)
		return
	var binary_times := []
	var json_times := []
	for _index in range(100):
		var start := OS.get_ticks_usec()
		assert(Codec.decode(Codec.encode(message)).rows == message.rows)
		binary_times.append(OS.get_ticks_usec() - start)
		start = OS.get_ticks_usec()
		assert(JSON.parse(JSON.print(message)).error == OK)
		json_times.append(OS.get_ticks_usec() - start)
	binary_times.sort()
	json_times.sort()
	var full_fanout_times := []
	var shared_fanout_times := []
	for _index in range(35):
		var start := OS.get_ticks_usec()
		for _peer in range(7):
			Codec.encode(large)
		full_fanout_times.append(OS.get_ticks_usec() - start)
		start = OS.get_ticks_usec()
		var prefix: PoolByteArray = Codec.encode_prefix(large)
		for _peer in range(7):
			Codec.append_bullets(prefix, large.bullets)
		shared_fanout_times.append(OS.get_ticks_usec() - start)
	full_fanout_times.sort()
	shared_fanout_times.sort()
	print("NetPotatoProbe: PASS native binary v1, shared rows, filtered bullets, truncation and room framing; bytes=%d JSON=%d codec median/p95 us=%d/%d JSON=%d/%d fanout-7 full/shared median us=%d/%d" % [encoded.size(), json_size, binary_times[49], binary_times[94], json_times[49], json_times[94], full_fanout_times[17], shared_fanout_times[17]])
	quit()
