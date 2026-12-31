extends Reference

const LinkProbe = preload("../session/link_probe.gd")
const MAX_FRAMES := 6
const INTERVAL_MS := 100
const MAX_DELAY_MS := 350
const MAX_LEAD_MS := 50
const MAX_LEAD_DISTANCE := 32.0

var probe: Reference
var frames := []
var cursor := -1
var _jitter := 0.0
var _arrival := -1
var _weight := 0.0
var _last_playback := -1
var _playhead := -1.0
var _spacing := float(INTERVAL_MS)
var _previous_gap := INTERVAL_MS
var _previous := {}
var _lead := 0
var _lead_weight := 0.0
var compensating := false


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func next_deadline(previous: int, now: int, interval: int) -> int:
	if previous <= 0 or now - previous >= interval:
		return now + interval
	return previous + interval


func accepts(stamp) -> bool:
	return LinkProbe.valid_stamp(stamp) and (frames.empty() or stamp > frames.back().stamp)


func push(stamp: int, now: int, enemies: Dictionary) -> void:
	if not frames.empty():
		var gap: int = stamp - frames.back().stamp
		var variation: int = abs((now - _arrival) - gap)
		var cadence := float(clamp(min(gap, _previous_gap), INTERVAL_MS, 300))
		_spacing = lerp(_spacing, cadence, 0.5 if cadence > _spacing else 0.25)
		_previous_gap = gap
		_jitter = lerp(_jitter, float(min(variation, MAX_DELAY_MS)), 0.25)
	_arrival = now
	frames.append({"stamp": stamp, "offset": stamp - now, "rows": enemies})
	if frames.size() > MAX_FRAMES:
		_previous = frames.pop_front()
		_lead = 0


func playback(now: int) -> int:
	if frames.empty():
		return -1
	var sample: Dictionary = probe.clock_sample(now) if probe != null else {}
	var offset: int = frames.back().offset
	var delay := int(round(_spacing))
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
		if _lead > 0 and _lead_weight == 1.0 and frames.size() > 1:
			elapsed = int(min(elapsed, MAX_LEAD_MS))
		target = clamp(target, _playhead + elapsed * 0.8, _playhead + elapsed * 1.2)
	_last_playback = int(max(now, _last_playback))
	_playhead = clamp(target, frames.front().stamp, frames.back().stamp)
	cursor = int(round(_playhead))
	while frames.size() > 1 and frames[1].stamp <= cursor:
		_previous = frames.pop_front()
		_lead = 0
	compensating = false
	if frames.size() > 1:
		_weight = float(cursor - frames[0].stamp) / float(frames[1].stamp - frames[0].stamp)
		_lead_weight = 1.0 - max(_weight, min(1.0, float(cursor - frames[0].stamp) / INTERVAL_MS))
	elif not _previous.empty():
		var missing := now + offset - delay - cursor
		if missing < 200:
			_lead = int(clamp(missing, _lead, MAX_LEAD_MS))
		_lead_weight = 1.0
		compensating = missing < 200 and _lead < MAX_LEAD_MS
	return cursor


func visual_offset(birth: int) -> Vector2:
	if _lead > 0 and _lead_weight > 0.0 and _previous.rows.has(birth) and frames[0].rows.has(birth):
		var point: Vector2 = frames[0].rows[birth].position
		var elapsed: int = frames[0].stamp - _previous.stamp
		var travel: Vector2 = point - _previous.rows[birth].position
		if elapsed <= 300 and travel.length_squared() <= 256.0 * 256.0:
			return (travel * (float(_lead) / elapsed)).limit_length(MAX_LEAD_DISTANCE) * _lead_weight
	return Vector2.ZERO


func position(birth: int, visual: bool = true) -> Vector2:
	if visual and _lead > 0 and frames.size() == 1 and frames[0].rows.has(birth):
		return frames[0].rows[birth].position + visual_offset(birth)
	if frames.size() > 1 and frames[0].rows.has(birth) and frames[1].rows.has(birth):
		var point: Vector2 = frames[0].rows[birth].position.linear_interpolate(frames[1].rows[birth].position, _weight)
		return point + visual_offset(birth) if visual and _lead > 0 else point
	for frame in frames:
		if frame.rows.has(birth):
			return frame.rows[birth].position
	return Vector2.ZERO
