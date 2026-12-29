extends HBoxContainer

var ready_state := false
var owner_state := false
var hovered := false
var card_style := preload("res://resources/themes/button_styles/button_normal.tres").duplicate() as StyleBoxFlat

func _ready() -> void:
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	connect("mouse_entered", self, "_on_mouse_entered")
	connect("mouse_exited", self, "_on_mouse_exited")
	update()

func set_presence(is_owner: bool, is_ready: bool) -> void:
	owner_state = is_owner
	ready_state = is_ready
	update()

func _on_mouse_entered() -> void:
	hovered = true
	update()

func _on_mouse_exited() -> void:
	hovered = false
	update()

func _draw() -> void:
	var rect := Rect2(0, 0, rect_size.x, rect_size.y)
	card_style.bg_color = Color("383838") if hovered else Color("262626")
	card_style.border_color = Color.black
	card_style.set_border_width_all(3)
	card_style.set_corner_radius_all(8)
	draw_style_box(card_style, rect)
