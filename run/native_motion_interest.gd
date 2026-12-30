extends Reference

const RADIUS := 1600.0
const RADIUS_SQUARED := RADIUS * RADIUS
const LOOKAHEAD_MS := 350
const POSE_AGE_MS := 250

var _previous := {}
var _limits_squared := {}
var _sampled_at := -1
var considered := 0
var omitted := 0


func observe(bullets: Array, now: int) -> void:
	var points := {}
	_limits_squared.clear()
	for row in bullets:
		var identity: int = int(row[0])
		var point := Vector2(row[1], row[2])
		points[identity] = point
		if _sampled_at >= 0 and now > _sampled_at and _previous.has(identity):
			var margin: float = point.distance_to(_previous[identity]) * LOOKAHEAD_MS / float(now - _sampled_at)
			var limit: float = RADIUS + margin
			_limits_squared[identity] = limit * limit
	_previous = points
	_sampled_at = now


func for_recipient(message: Dictionary, pose: Dictionary, now: int) -> Dictionary:
	if pose.empty() or not pose.get("position") is Vector2 or not pose.get("seen") is int or now < pose.seen or now - pose.seen > POSE_AGE_MS or not message.has("anchor"):
		return message
	if message.bullets.empty():
		return message
	var rows := []
	var position: Vector2 = pose.position
	for row in message.bullets:
		considered += 1
		var identity := int(row[0])
		var limit_squared: float = _limits_squared.get(identity, -1.0)
		if limit_squared < 0.0:
			rows.append(row)
			continue
		if Vector2(row[1], row[2]).distance_squared_to(position) <= limit_squared:
			rows.append(row)
		else:
			omitted += 1
	if rows.size() == message.bullets.size():
		return message
	var result: Dictionary = message.duplicate()
	result.bullets = rows
	return result
