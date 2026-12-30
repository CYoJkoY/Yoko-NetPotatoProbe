extends Reference

const BYTE_LIMIT := 262144
const TIME_LIMIT_US := 2000
const SAMPLE_LIMIT := 256

var packet_limit := 64
var byte_limit := BYTE_LIMIT
var time_limit_us := TIME_LIMIT_US
var packets := 0
var bytes := 0
var total_packets := 0
var total_bytes := 0
var deferred_ticks := 0
var oversized_ticks := 0
var max_us := 0
var _started := 0
var _samples := []
var _cursor := 0


func _init(limit := 64) -> void:
	packet_limit = limit


func begin(now_us: int = -1) -> void:
	packets = 0
	bytes = 0
	_started = OS.get_ticks_usec() if now_us < 0 else now_us


func allows(next_bytes := 0, now_us: int = -1) -> bool:
	if packets == 0:
		return true
	var clock := OS.get_ticks_usec() if now_us < 0 else now_us
	return packets < packet_limit and bytes + next_bytes <= byte_limit and clock - _started < time_limit_us


func record(size: int) -> void:
	packets += 1
	bytes += size
	total_packets += 1
	total_bytes += size


func finish(backlogged: bool, now_us: int = -1) -> void:
	var elapsed := int(max(0, (OS.get_ticks_usec() if now_us < 0 else now_us) - _started))
	max_us = int(max(max_us, elapsed))
	if backlogged:
		deferred_ticks += 1
	if bytes > byte_limit:
		oversized_ticks += 1
	if _samples.size() < SAMPLE_LIMIT:
		_samples.append(elapsed)
	else:
		_samples[_cursor] = elapsed
	_cursor = (_cursor + 1) % SAMPLE_LIMIT


func snapshot() -> Dictionary:
	var samples := _samples.duplicate()
	samples.sort()
	return {"packets": total_packets, "bytes": total_bytes, "last_packets": packets,
		"last_bytes": bytes, "deferred_ticks": deferred_ticks, "oversized_ticks": oversized_ticks,
		"max_us": max_us, "samples": samples.size(),
		"p95_us": samples[int(ceil(samples.size() * 0.95)) - 1] if not samples.empty() else 0,
		"p99_us": samples[int(ceil(samples.size() * 0.99)) - 1] if not samples.empty() else 0}
