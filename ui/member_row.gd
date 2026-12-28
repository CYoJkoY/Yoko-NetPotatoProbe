extends HBoxContainer

var ready_state := false
var owner_state := false
var hovered := false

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
	var fill := Color("302e2d") if not hovered else Color("3a3734")
	var outline := Color("766b5c") if not hovered else Color("b79a61")
	draw_style_box(_card_style(fill, outline, 1), rect)
	var accent := Color("d5a94e") if owner_state else (Color("7ccf8c") if ready_state else Color("8b8175"))
	draw_rect(Rect2(0, 0, 5, rect_size.y), accent)

func _card_style(fill: Color, outline: Color, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = outline
	style.set_border_width_all(width)
	style.set_corner_radius_all(8)
	return style
