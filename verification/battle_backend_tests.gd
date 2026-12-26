extends SceneTree

const Backend = preload("../session/battle_backend.gd")
const Live = preload("../run/live_wave.gd")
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


func practice_trace(worker: Reference) -> bool:
	var wave := Live.new()
	var team := ["76561198000000001", "76561198000000002"]
	assert(wave.accept(Live.descriptor("trace".sha256_text(), 1, team[0], team), team[0], true))
	wave.set_present(team)
	wave.phase = "running"
	var requests: int = worker.submitted
	var bypassed: int = worker.bypassed
	var before := 0
	var after := 0
	var prefix := "109775240000000001:"
	for index in range(COUNT):
		var now := 1000 + index * 100
		var raw := (prefix + wave._message("state", {"frame": wave.frame, "host_ms": now, "applied": {}})).to_utf8()
		var packet := (prefix + wave._state(now)).to_utf8()
		before += raw.size()
		after += packet.size()
		if not wave.keyframe and worker.submit(packet):
			var reply: PoolByteArray = worker.poll()
			while reply.empty() and not worker.failed:
				reply = worker.poll()
			assert(not worker.failed and Backend.unpack(reply) == packet)
		for _tick in range(2):
			wave.rules.advance(wave.frame, wave.run_id, team, {})
	print("NetPotatoProbe: practice 100 frames full=", before, " delta=", after, " worker=", worker.submitted - requests, " small=", worker.bypassed - bypassed)
	assert(after < before and worker.submitted - requests + worker.bypassed - bypassed == 90)
	return true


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
	assert(practice_trace(worker))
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
	var small := raw.subarray(0, Backend.MIN_BYTES - 2)
	var requests := worker.submitted
	var bypass := worker.bypassed
	for index in range(COUNT):
		var packet := raw if index % 4 == 0 else small
		var response := packet
		if worker.submit(packet):
			response = worker.poll()
			while response.empty() and not worker.failed:
				response = worker.poll()
		assert(not worker.failed and Backend.unpack(response) == packet)
	assert(worker.submitted - requests == 25 and worker.bypassed - bypass == 75)
	print("NetPotatoProbe: PASS mixed size workload requests=", worker.submitted - requests, " bypassed=", worker.bypassed - bypass)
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
