extends Reference

const LinkProbe = preload("../session/link_probe.gd")
const INTERVAL_MS := 50
const DELAY_MS := 100
const MAX_FRAMES := 8
const TELEPORT_SQUARED := 256.0 * 256.0

var probe: Reference
var frames := []
var cursor := -1.0
var _head := 0
var _count := 0


func accepts(stamp) -> bool:
	return LinkProbe.valid_stamp(stamp) and (_count == 0 or stamp > _at(_count - 1).stamp)


func push(stamp: int, now: int, point: Vector2) -> void:
	if not accepts(stamp):
		return
	if _count > 0 and point.distance_squared_to(_at(_count - 1).position) > TELEPORT_SQUARED:
		_head = 0
		_count = 0
		cursor = -1.0
	if frames.empty():
		frames.resize(MAX_FRAMES)
	if _count == MAX_FRAMES:
		_head = (_head + 1) % MAX_FRAMES
		_count -= 1
	frames[(_head + _count) % MAX_FRAMES] = {"stamp": stamp, "offset": stamp - now, "position": point}
	_count += 1


func render(now: int) -> Vector2:
	if _count == 0:
		return Vector2.ZERO
	var newest := _at(_count - 1)
	var sample: Dictionary = probe.clock_sample(now) if probe != null else {}
	var offset: float = newest.offset
	if sample.empty():
		for index in range(_count):
			offset = max(offset, _at(index).offset)
	else:
		offset = sample.offset
	cursor = clamp(max(cursor, now + offset - DELAY_MS), _at(0).stamp, newest.stamp)
	while _count > 1 and _at(1).stamp <= cursor:
		frames[_head] = null
		_head = (_head + 1) % MAX_FRAMES
		_count -= 1
	var first := _at(0)
	if _count == 1:
		return first.position
	var second := _at(1)
	return first.position.linear_interpolate(second.position, float(cursor - first.stamp) / float(second.stamp - first.stamp))


func size() -> int:
	return _count


func _at(index: int) -> Dictionary:
	return frames[(_head + index) % MAX_FRAMES]
