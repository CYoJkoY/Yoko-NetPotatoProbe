extends SceneTree

const Codec = preload("../run/native_motion_codec.gd")
const Session = preload("../session/private_lobby_session.gd")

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
	session.free()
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
