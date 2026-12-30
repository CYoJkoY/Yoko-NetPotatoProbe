extends Reference

const INTERVAL_MS := 2000
const TIMEOUT_MS := 6000
const WINDOW := 12

var next_at := 0
var pending := -1
var rtt_ms := -1
var timeout := false
var route := "unknown"
var _samples := []
var _results := []
var _switching := false
var last_reply := -1
var motion_stride := 1
var _skip := 0
var _recover_after := 0
var _observed := -1
var _failures := 0
var _stats_dirty := true
var _cost_dirty := true
var _misses := 0
var _jitter := -1
var _pairs := 0
var _valid := 0
var _total := 0
var _cost := -1
var stats_builds := 0
var cost_builds := 0


func observe_route(current: String) -> void:
	if route == current:
		return
	_switching = _switching or route != "unknown"
	route = current
	motion_stride = 1
	_skip = 0
	_observed = -1
	_recover_after = 0
	_failures = 0
	_results.clear()
	_stats_dirty = true
	_cost_dirty = true
	last_reply = -1
	_samples.clear()
	pending = -1
	rtt_ms = -1
	timeout = false


func due(now: int) -> bool:
	return now >= next_at and (pending < 0 or now - pending >= TIMEOUT_MS)


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func _record(result: int) -> void:
	_results.append(result)
	if _results.size() > WINDOW:
		_results.pop_front()
	_stats_dirty = true
	_cost_dirty = true


func _refresh_stats() -> void:
	if not _stats_dirty:
		return
	_stats_dirty = false
	_cost_dirty = true
	stats_builds += 1
	var misses := 0
	var variation := 0
	var pairs := 0
	var valid := 0
	var total := 0
	var previous := -1
	for result in _results:
		if result < 0:
			misses += 1
		else:
			total += result
			valid += 1
			if previous >= 0:
				variation += abs(int(result) - previous)
				pairs += 1
		previous = result
	_misses = misses
	_pairs = pairs
	_jitter = int(round(float(variation) / pairs)) if pairs > 0 else -1
	_valid = valid
	_total = total


func quality() -> Dictionary:
	_refresh_stats()
	return {"switching": _switching, "samples": _results.size(), "misses": _misses,
		"jitter": _jitter}


func allow_motion(now: int) -> bool:
	if timeout:
		_slow_down(3, now)
	elif last_reply > _observed:
		_observed = last_reply
		_refresh_stats()
		if _misses >= 2 or _jitter >= 80:
			_slow_down(3, now)
		elif _misses > 0 or _jitter >= 35:
			_slow_down(2, now)
		elif motion_stride > 1 and now >= _recover_after and _jitter >= 0 and _jitter < 20:
			motion_stride -= 1
			_recover_after = now + INTERVAL_MS * 2
	if _skip > 0:
		_skip -= 1
		return false
	_skip = motion_stride - 1
	return true


func _slow_down(stride: int, now: int) -> void:
	motion_stride = int(max(motion_stride, stride))
	_recover_after = now + INTERVAL_MS * 2


func motion_result(sent: bool, now: int) -> void:
	_failures = 0 if sent else _failures + 1
	if _failures >= 2:
		_slow_down(3, now)
		_skip = motion_stride - 1


func route_cost(now: int) -> int:
	if timeout or last_reply < 0 or now < last_reply or now - last_reply > INTERVAL_MS + 1000:
		return -1
	_refresh_stats()
	if _valid < 3:
		return -1
	if _cost_dirty:
		_cost_dirty = false
		cost_builds += 1
		_cost = int(round(float(_total) / _valid)) + int(max(0, _jitter)) + int(1000.0 * _misses / _results.size())
	return _cost


func next_ping(now: int) -> String:
	if not due(now):
		return ""
	if pending >= 0:
		_record(-1)
		timeout = true
		rtt_ms = -1
	next_at = now + INTERVAL_MS
	pending = now
	return JSON.print({"type": "ping", "stamp": str(now)})


func clock_sample(now: int) -> Dictionary:
	var best := {}
	for sample in _samples:
		if now >= sample.at and now - sample.at < TIMEOUT_MS and (best.empty() or sample.rtt <= best.rtt):
			best = sample
	return best


static func valid_stamp(stamp) -> bool:
	return typeof(stamp) in [TYPE_INT, TYPE_REAL] and stamp >= 0 and stamp <= 9007199254740991 and int(stamp) == stamp


func packet_age(stamp: int, now: int) -> int:
	var sample := clock_sample(now)
	return 0 if sample.empty() else int(max(0, now + sample.offset - stamp))


func receive(message: Dictionary, now: int, reply_at: int = -1) -> String:
	var stamp = message.get("stamp", null)
	if not stamp is String or stamp.length() > 20 or not stamp.is_valid_integer():
		return ""
	if message.get("type") == "ping":
		return JSON.print({"type": "pong", "stamp": stamp, "remote_ms": now,
			"remote_receive_ms": now, "remote_send_ms": now if reply_at < 0 else reply_at})
	if message.get("type") != "pong" or pending < 0 or stamp != str(pending) or now < pending or now - pending >= TIMEOUT_MS:
		return ""
	var elapsed := now - pending
	var received = message.get("remote_ms")
	if message.has("remote_receive_ms") or message.has("remote_send_ms"):
		received = message.get("remote_receive_ms")
		var sent = message.get("remote_send_ms")
		if not valid_stamp(received) or not valid_stamp(sent) or sent < received:
			return ""
		elapsed -= int(sent) - int(received)
		if elapsed < 0:
			return ""
	elif message.has("remote_ms") and not valid_stamp(received):
		return ""
	rtt_ms = elapsed
	if received != null and rtt_ms <= 1000:
		var offset := int(received) - pending - int(rtt_ms * 0.5)
		_samples.append({"at": now, "rtt": rtt_ms, "offset": offset})
		if _samples.size() > 4:
			_samples.pop_front()
	_record(rtt_ms)
	last_reply = now
	_switching = false
	timeout = false
	pending = -1
	return ""
