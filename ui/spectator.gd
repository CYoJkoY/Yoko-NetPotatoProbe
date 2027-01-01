extends Reference

const I18n = preload("../translations/catalog.gd")

const TINT := Color("abecffab")
const SPEED := 580.0

var position := Vector2.ZERO
var target = null


static func direction() -> Vector2:
	if not OS.is_window_focused():
		return Vector2.ZERO
	var buttons := Input.get_vector("button_move_left", "button_move_right", "button_move_up", "button_move_down")
	var analog := Input.get_vector("analog_move_left", "analog_move_right", "analog_move_up", "analog_move_down")
	return analog if analog.length_squared() > buttons.length_squared() else buttons


func select(key: int, candidates: Array) -> bool:
	if key == KEY_F and target != null:
		target = null
	elif key in [KEY_Q, KEY_E, KEY_F]:
		if not candidates.empty():
			candidates.sort()
			var index := candidates.find(target)
			if key == KEY_Q:
				index = candidates.size() - 1 if index <= 0 else index - 1
			else:
				index = (index + 1) % candidates.size()
			target = candidates[index]
	else:
		return false
	return true


func move(input: Vector2, delta: float, bounds: Rect2) -> void:
	target = null
	position += input * SPEED * delta
	position.x = clamp(position.x, bounds.position.x, bounds.end.x)
	position.y = clamp(position.y, bounds.position.y, bounds.end.y)


func caption() -> String:
	var mode := I18n.text("NETP_SPECTATE_FREE") if target == null else I18n.text("NETP_SPECTATE_FOLLOW") % target
	return I18n.text("NETP_SPECTATE_KEYS") % mode
