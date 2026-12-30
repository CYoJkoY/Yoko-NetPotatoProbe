extends MainLoop

const Backend = preload("../session/battle_backend.gd")


func _initialize() -> void:
	if run():
		print("NetPotatoProbe: PASS measured worker savings, size-bucket cooldown, latency threshold and superseded response; in-memory policy fixture")


func _idle(_delta: float) -> bool:
	return true


func response(worker: Reference, raw: PoolByteArray, compressed: PoolByteArray, elapsed_us := 1, discard := false) -> PoolByteArray:
	worker._original = raw
	worker._incoming = PoolByteArray([0, 0, 0, 0]) + compressed
	worker._submitted_us = OS.get_ticks_usec() - elapsed_us
	worker._discard_pending = discard
	worker._deadline = OS.get_ticks_msec() + Backend.RESPONSE_MS
	return worker._complete_response(compressed.size())


func run() -> bool:
	var raw := "snapshot ".repeat(400).to_utf8()
	var zipped := raw.compress(File.COMPRESSION_GZIP)
	var worker := Backend.new()
	assert(response(worker, raw, zipped).size() < raw.size())
	assert(worker._cooldowns.empty() and worker.stats().saved_bytes > 0)
	var saved: int = worker.stats().saved_bytes
	assert(response(worker, raw, PoolByteArray()) == raw)
	assert(not worker.submit(raw) and worker.bypassed == 1)
	assert(worker._cooldowns.has(worker._bucket(raw.size())))
	worker._cooldowns.clear()
	assert(Backend.unpack(response(worker, raw, zipped, Backend.LATENCY_BUDGET_US + 1)) == raw)
	assert(not worker.submit(raw) and worker.bypassed == 2)
	assert(worker.stats().max_ipc_us >= Backend.LATENCY_BUDGET_US)
	worker._cooldowns.clear()
	assert(response(worker, raw, zipped, 1, true).empty())
	assert(worker.stats().superseded == 1 and worker.stats().saved_bytes == saved * 2)
	assert(worker._original.empty() and worker._incoming.empty() and worker._deadline == 0 and not worker.failed)
	worker._original = raw
	worker._discard_pending = true
	assert(worker._fallback().empty() and worker.failed)
	var bad_saving := Backend.new()
	var nearly_raw := PoolByteArray()
	nearly_raw.resize(raw.size() - 16)
	assert(response(bad_saving, raw, nearly_raw) == raw and bad_saving.stats().saved_bytes == 0)
	assert(bad_saving._cooldowns.has(bad_saving._bucket(raw.size())))
	bad_saving.close()
	assert(worker._bucket(320) != worker._bucket(4096) and worker._bucket(4096) != worker._bucket(20000))
	return true
