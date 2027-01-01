extends Container

signal invite_pressed

const PLUS_PATH := "res://mods-unpacked/Yoko-NetPotatoProbe/ui/assets/invite_plus.svg"
const I18n = preload("../translations/catalog.gd")
var invite := Button.new()
var columns := 5
var side := 150.0
var gap := 10.0


func _ready() -> void:
	invite.name = "InviteTile"
	var image := Image.new()
	if image.load(PLUS_PATH) == OK:
		var icon := ImageTexture.new()
		icon.create_from_image(image)
		invite.icon = icon
	invite.expand_icon = true
	invite.hint_tooltip = I18n.text("NETP_INVITE_OPTIONS")
	invite.connect("pressed", self, "_invite")
	add_child(invite)
	connect("sort_children", self, "_arrange")


func _get_minimum_size() -> Vector2:
	return Vector2(0, 2.0 * side + gap)


func resize_seats(width: float) -> void:
	side = clamp(floor((width - 4.0 * gap) / 5.0), 110.0, 200.0)
	minimum_size_changed()
	queue_sort()


func _arrange() -> void:
	var occupied := 0
	for child in get_children():
		if child == invite or not child.visible:
			continue
		var size := Vector2(side, side)
		var point := Vector2.ZERO
		if occupied == 0:
			size.y = side * 2.0 + gap
		else:
			var index := occupied - 1
			point = Vector2((1 + int(index / 2)) * (side + gap), (index % 2) * (side + gap))
		fit_child_in_rect(child, Rect2(point, size))
		occupied += 1
	if invite.visible:
		var index: int = max(0, occupied - 1)
		fit_child_in_rect(invite, Rect2(Vector2((1 + int(index / 2)) * (side + gap), (index % 2) * (side + gap)), Vector2(side, side)))


func _invite() -> void:
	emit_signal("invite_pressed")
