extends Reference

const INTERVAL_MS := 2000
const TIMEOUT_MS := 6000

var next_at := 0
var pending := -1
var rtt_ms := -1
var timeout := false
var route := "unknown"
var _samples := []


func observe_route(current: String) -> void:
	if route == current:
		return
	route = current
	_samples.clear()
	pending = -1
	rtt_ms = -1
	timeout = false


func due(now: int) -> bool:
	return now >= next_at and (pending < 0 or now - pending >= TIMEOUT_MS)


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func next_ping(now: int) -> String:
	if not due(now):
		return ""
	if pending >= 0:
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


func receive(message: Dictionary, now: int) -> String:
	var stamp = message.get("stamp", null)
	if not stamp is String or stamp.length() > 20 or not stamp.is_valid_integer():
		return ""
	if message.type == "ping":
		return JSON.print({"type": "pong", "stamp": stamp, "remote_ms": now})
	if message.type == "pong" and pending >= 0 and stamp == str(pending) and now >= pending and now - pending < TIMEOUT_MS:
		rtt_ms = now - pending
		var remote = message.get("remote_ms")
		if rtt_ms <= 1000 and valid_stamp(remote):
			_samples.append({"at": now, "rtt": rtt_ms, "offset": int(remote) - pending - int(rtt_ms * 0.5)})
			if _samples.size() > 4:
				_samples.pop_front()
		timeout = false
		pending = -1
	return ""
