extends Container

signal invite_pressed

const I18n = preload("../translations/catalog.gd")
var invite := preload("invite_portrait.gd").new()
var columns := 4
var side := 150.0
var height := 288.0
var gap := 10.0


func _ready() -> void:
	invite.name = "InviteTile"
	invite.hide()
	invite.hint_tooltip = I18n.text("NETP_INVITE_OPTIONS")
	invite.connect("pressed", self, "_invite")
	add_child(invite)
	connect("sort_children", self, "_arrange")


func _get_minimum_size() -> Vector2:
	return Vector2(0, 2.0 * height + gap)


func resize_seats(width: float) -> void:
	side = max(120.0, floor((width - 3.0 * gap) / 4.0))
	height = clamp(side * 1.32, 288.0, 320.0)
	minimum_size_changed()
	queue_sort()


func _arrange() -> void:
	var occupied := 0
	for child in get_children():
		if child == invite or not child.visible:
			continue
		var point := Vector2((occupied % columns) * (side + gap), int(occupied / columns) * (height + gap))
		fit_child_in_rect(child, Rect2(point, Vector2(side, height)))
		occupied += 1


func _invite() -> void:
	emit_signal("invite_pressed")
