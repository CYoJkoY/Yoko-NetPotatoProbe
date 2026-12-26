extends SceneTree

const Backend = preload("../session/battle_backend.gd")
const EnemyStream = preload("../run/native_enemy_stream.gd")
const COUNT := 100


func _init() -> void:
	call_deferred("run")


func frame_bytes() -> PoolByteArray:
	var rows := []
	for entity in range(128):
		rows.append([entity + 1, entity % 5, entity * 3, entity * 7, 20, 30, 0, 2])
	var frame := {"type": EnemyStream.PACKET, "sequence": 2, "rows": rows, "bullets": [], "contacts": [], "drops": [], "consumables": []}
	assert(EnemyStream.replaceable(frame))
	return ("123:" + JSON.print(frame)).to_utf8()


func run() -> void:
	get_root().get_node("CursorManager").set_process(false)
	create_timer(12.0).connect("timeout", self, "quit", [1])
	var worker := Backend.new()
	var raw := frame_bytes()
	assert(Backend.unpack(raw) == raw)
	assert(Backend.unpack("Zbad".to_utf8()).empty())
	assert(not worker.submit(raw))
	worker.start()
	while not worker.ready and not worker.failed:
		worker.poll()
		yield(self, "idle_frame")
	assert(worker.ready)
	var start := OS.get_ticks_usec()
	var local: PoolByteArray
	for _index in range(COUNT):
		local = raw.compress(File.COMPRESSION_GZIP)
	var local_us := OS.get_ticks_usec() - start
	var samples := []
	var packed: PoolByteArray
	for _index in range(COUNT):
		start = OS.get_ticks_usec()
		assert(worker.submit(raw) and not worker.submit(raw))
		packed = worker.poll()
		while packed.empty() and OS.get_ticks_usec() - start < 100000:
			packed = worker.poll()
		samples.append(OS.get_ticks_usec() - start)
		assert(not worker.failed and packed[0] == Backend.MARKER and Backend.unpack(packed) == raw)
	samples.sort()
	print("NetPotatoProbe: benchmark count=", COUNT, " raw_bytes=", raw.size(), " Godot_gzip_bytes=", local.size(), " Godot_mean_us=", float(local_us) / COUNT, " worker_wire_bytes=", packed.size(), " IPC_p50_us=", samples[50], " IPC_p95_us=", samples[94])
	assert(worker.submit(raw))
	worker._socket.disconnect_from_host()
	assert(worker.poll() == raw and worker.failed and not worker.submit(raw))
	assert(worker.poll().empty())
	var stalled := Backend.new()
	stalled.start()
	while not stalled.ready and not stalled.failed:
		stalled.poll()
		yield(self, "idle_frame")
	assert(stalled.submit(raw))
	OS.delay_msec(Backend.RESPONSE_MS + 5)
	assert(stalled.poll() == raw and stalled.failed and stalled.poll().empty())
	stalled.close()
	print("NetPotatoProbe: PASS managed roundtrip, disconnect, timeout and single replay")
	quit(0)
