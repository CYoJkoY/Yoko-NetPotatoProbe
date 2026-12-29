extends Reference

const RADIUS := 1600.0
const LOOKAHEAD_MS := 350
const POSE_AGE_MS := 250

var _previous := {}
var _margins := {}
var _sampled_at := -1
var considered := 0
var omitted := 0


func observe(bullets: Array, now: int) -> void:
	var points := {}
	_margins.clear()
	for row in bullets:
		var point := Vector2(row[1], row[2])
		points[int(row[0])] = point
		if _sampled_at >= 0 and now > _sampled_at and _previous.has(int(row[0])):
			_margins[int(row[0])] = point.distance_to(_previous[int(row[0])]) * LOOKAHEAD_MS / float(now - _sampled_at)
	_previous = points
	_sampled_at = now


func for_recipient(message: Dictionary, pose: Dictionary, now: int) -> Dictionary:
	if pose.empty() or not pose.get("position") is Vector2 or not pose.get("seen") is int or now < pose.seen or now - pose.seen > POSE_AGE_MS or not message.has("anchor"):
		return message
	var rows := []
	for row in message.bullets:
		considered += 1
		var identity := int(row[0])
		var point := Vector2(row[1], row[2])
		var has_margin: bool = _margins.has(identity)
		var limit: float = RADIUS
		if has_margin:
			limit += _margins[identity]
		if not has_margin or point.distance_squared_to(pose.position) <= limit * limit:
			rows.append(row)
		else:
			omitted += 1
	if rows.size() == message.bullets.size():
		return message
	var result: Dictionary = message.duplicate()
	result.bullets = rows
	return result
