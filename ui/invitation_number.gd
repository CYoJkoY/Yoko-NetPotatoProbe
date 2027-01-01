extends HBoxContainer

signal value_changed(value)

const FONT = preload("res://resources/fonts/actual/base/font_22.tres")
const THEME = preload("res://resources/themes/base_theme.tres")

var value: int setget set_value, get_value
var decrease := Button.new()
var increase := Button.new()
var input := LineEdit.new()
var _minimum := 1
var _maximum := 1
var _value := 1


func _init() -> void:
	theme = THEME
	add_constant_override("separation", 4)
	for button in [decrease, increase]:
		button.rect_min_size = Vector2(44, 44)
		button.add_font_override("font", FONT)
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	decrease.text = "−"
	increase.text = "+"
	input.rect_min_size = Vector2(72, 44)
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.align = LineEdit.ALIGN_CENTER
	input.max_length = 8
	input.add_font_override("font", FONT)
	add_child(decrease)
	add_child(input)
	add_child(increase)
	decrease.connect("pressed", self, "change", [-1])
	increase.connect("pressed", self, "change", [1])
	input.connect("text_entered", self, "on_text_entered")
	input.connect("focus_exited", self, "commit")
	input.connect("gui_input", self, "on_input")
	set_value(_value)


func configure(minimum: int, maximum: int, initial: int) -> void:
	_minimum = minimum
	_maximum = max(minimum, maximum)
	set_value(initial)


func get_line_edit() -> LineEdit:
	return input


func get_value() -> int:
	return _value


func set_value(number: int) -> void:
	var bounded: int = int(clamp(number, _minimum, _maximum))
	var changed := bounded != _value
	_value = bounded
	input.text = str(_value)
	decrease.disabled = _value <= _minimum
	increase.disabled = _value >= _maximum
	if changed:
		emit_signal("value_changed", _value)


func commit() -> void:
	var text := input.text.strip_edges()
	set_value(int(text) if text.is_valid_integer() else _value)


func change(amount: int) -> void:
	commit()
	set_value(_value + amount)


func on_text_entered(_text: String) -> void:
	commit()
	input.select_all()


func on_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.scancode in [KEY_UP, KEY_DOWN]:
		change(1 if event.scancode == KEY_UP else -1)
		input.accept_event()
