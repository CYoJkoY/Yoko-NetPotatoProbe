extends Button

const PLUS_PATH := "res://mods-unpacked/Yoko-NetPotatoProbe/ui/assets/invite_plus.svg"
const I18n = preload("../translations/catalog.gd")
var plus := TextureRect.new()
var spin := Tween.new()


func _ready() -> void:
	rect_min_size = Vector2(72, 72)
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var image := Image.new()
	if image.load(PLUS_PATH) == OK:
		var texture := ImageTexture.new()
		texture.create_from_image(image, Texture.FLAG_FILTER)
		plus.texture = texture
	plus.expand = true
	plus.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	plus.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(plus)
	add_child(spin)
	connect("resized", self, "_layout")
	connect("mouse_entered", self, "_hover", [true])
	connect("mouse_exited", self, "_hover", [false])
	connect("focus_entered", self, "_hover", [true])
	connect("focus_exited", self, "_hover", [false])
	_layout()


func _layout() -> void:
	var side: float = min(32.0, min(rect_size.x, rect_size.y) * 0.4)
	plus.rect_size = Vector2.ONE * side
	plus.rect_position = (rect_size - plus.rect_size) * 0.5
	plus.rect_pivot_offset = plus.rect_size * 0.5


func _hover(active: bool) -> void:
	spin.remove_all()
	spin.interpolate_property(plus, "rect_rotation", plus.rect_rotation, 90.0 if active and not disabled else 0.0, 0.28, Tween.TRANS_CUBIC, Tween.EASE_OUT)
	spin.start()
