extends Reference

const LinkProbe = preload("../session/link_probe.gd")
const MAX_FRAMES := 6
const INTERVAL_MS := 100
const MAX_DELAY_MS := 250

var probe: Reference
var frames := []
var cursor := -1
var _jitter := 0.0
var _arrival := -1
var _weight := 0.0
var _last_playback := -1
var _playhead := -1.0


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func next_deadline(previous: int, now: int, interval: int) -> int:
	if previous <= 0 or now - previous >= interval:
		return now + interval
	return previous + interval


func accepts(stamp) -> bool:
	return LinkProbe.valid_stamp(stamp) and (frames.empty() or stamp > frames.back().stamp)


func push(stamp: int, now: int, enemies: Dictionary) -> void:
	if not frames.empty():
		var variation: int = abs((now - _arrival) - (stamp - frames.back().stamp))
		_jitter = lerp(_jitter, float(min(variation, MAX_DELAY_MS)), 0.25)
	_arrival = now
	frames.append({"stamp": stamp, "offset": stamp - now, "rows": enemies})
	if frames.size() > MAX_FRAMES:
		frames.pop_front()


func playback(now: int) -> int:
	if frames.empty():
		return -1
	var sample: Dictionary = probe.clock_sample(now) if probe != null else {}
	var offset: int = frames.back().offset
	var delay := INTERVAL_MS
	if sample.empty():
		for frame in frames:
			offset = int(max(offset, frame.offset))
	else:
		offset = sample.offset
		delay += int(sample.rtt * 0.5)
	delay = int(min(MAX_DELAY_MS, delay + _jitter * 2.0))
	var target := float(now + offset - delay)
	if _last_playback >= 0:
		var elapsed := int(max(0, now - _last_playback))
		target = clamp(target, _playhead + elapsed * 0.8, _playhead + elapsed * 1.2)
	_last_playback = int(max(now, _last_playback))
	_playhead = clamp(target, frames.front().stamp, frames.back().stamp)
	cursor = int(round(_playhead))
	while frames.size() > 1 and frames[1].stamp <= cursor:
		frames.pop_front()
	if frames.size() > 1:
		_weight = float(cursor - frames[0].stamp) / float(frames[1].stamp - frames[0].stamp)
	return cursor


func position(birth: int) -> Vector2:
	if frames.size() > 1 and frames[0].rows.has(birth) and frames[1].rows.has(birth):
		return frames[0].rows[birth].position.linear_interpolate(frames[1].rows[birth].position, _weight)
	for frame in frames:
		if frame.rows.has(birth):
			return frame.rows[birth].position
	return Vector2.ZERO
