extends MarginContainer

const I18n = preload("../translations/catalog.gd")

const FONT = preload("res://resources/fonts/actual/base/font_22.tres")
const TITLE = preload("res://resources/fonts/actual/base/font_26.tres")
const SMALL = preload("res://resources/fonts/actual/base/font_very_smallest_text.tres")

var peer_id := 0
var pressed_peer := 0
var portrait := TextureRect.new()
var nickname := Label.new()
var role := Label.new()
var latency := preload("latency_indicator.gd").new()
var controls := HBoxContainer.new()
var kick := Button.new()
var block := Button.new()
var owner_state := false
var hovered := false
var card_style := preload("res://resources/themes/button_styles/button_normal.tres").duplicate() as StyleBoxFlat

func _ready() -> void:
	connect("mouse_entered", self, "_on_mouse_entered")
	connect("mouse_exited", self, "_on_mouse_exited")
	update()

func configure(panel: Control, index: int) -> void:
	name = "Seat%d" % index
	size_flags_horizontal = SIZE_EXPAND_FILL
	rect_min_size = Vector2.ZERO
	for edge in ["left", "right", "top", "bottom"]:
		add_constant_override("margin_" + edge, 4)
	var stack := VBoxContainer.new()
	stack.add_constant_override("separation", 2)
	add_child(stack)
	var header := VBoxContainer.new()
	header.add_constant_override("separation", 0)
	stack.add_child(header)
	portrait.expand = true
	portrait.rect_min_size = Vector2(24, 24)
	portrait.size_flags_horizontal = SIZE_SHRINK_CENTER
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	header.add_child(portrait)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = SIZE_EXPAND_FILL
	header.add_child(info)
	nickname.clip_text = true
	nickname.add_font_override("font", FONT)
	nickname.align = Label.ALIGN_CENTER
	info.add_child(nickname)
	role.clip_text = true
	role.add_font_override("font", FONT)
	info.add_child(role)
	stack.add_child(latency)
	latency.size_flags_horizontal = SIZE_SHRINK_CENTER
	latency.get_node("Signal").rect_min_size = Vector2(24, 24)
	latency.get_node("Milliseconds").rect_min_size = Vector2(0, 24)
	latency.get_node("Milliseconds").add_font_override("font", SMALL)
	stack.add_child(controls)
	for button in [kick, block]:
		button.text = "×" if button == kick else "⊘"
		button.size_flags_horizontal = SIZE_EXPAND_FILL
		button.add_font_override("font", SMALL)
		controls.add_child(button)
		button.connect("button_down", self, "capture_peer")
		button.connect("pressed", panel, "on_moderate", [self, button == block])
	kick.hint_tooltip = I18n.text("NETP_KICK_TIP")
	block.hint_tooltip = I18n.text("NETP_BLOCK_TIP")
	show_empty(index)


func capture_peer() -> void:
	pressed_peer = peer_id


func show_empty(index: int) -> void:
	pressed_peer = 0
	peer_id = 0
	owner_state = false
	portrait.hide()
	portrait.texture = null
	nickname.text = I18n.text("NETP_EMPTY_SEAT") % index
	nickname.modulate = Color("aaaaaa")
	role.text = I18n.text("NETP_WAIT_JOIN")
	role.modulate = Color("999999")
	hint_tooltip = ""
	latency.hide()
	controls.hide()
	update()


func show_player(member: Dictionary, local: bool, manage: bool, profiles: Reference, status: String) -> void:
	kick.text = "×"
	block.text = "⊘"
	kick.hint_tooltip = I18n.text("NETP_KICK_TIP")
	block.hint_tooltip = I18n.text("NETP_BLOCK_TIP")
	if peer_id != member.id or not manage:
		pressed_peer = 0
	peer_id = member.id
	owner_state = member.owner
	role.visible = owner_state
	var fallback := I18n.text("NETP_PLAYER") % peer_id
	nickname.text = profiles.nickname(peer_id, fallback) if profiles != null else fallback
	nickname.modulate = Color.white
	portrait.texture = profiles.avatar(peer_id) if profiles != null else null
	portrait.visible = portrait.texture != null
	role.text = I18n.text("NETP_OWNER" if owner_state else "NETP_MEMBER") + (I18n.text("NETP_YOU") if local else "") + " · " + status
	role.modulate = Color("ffd168") if owner_state else Color("a1e9bc")
	hint_tooltip = "%s · %s\n%s" % [nickname.text, peer_id, role.text]
	latency.show()
	latency.set_reading(member.rtt_ms, member.timeout, member.ready)
	latency.set_quality(member.quality)
	latency.hint_tooltip = I18n.text("NETP_LOCAL_RTT" if local else "NETP_MEMBER_RTT") + latency.hint_tooltip
	controls.visible = manage and not local and not owner_state
	block.visible = profiles != null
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
	card_style.border_color = Color("eab651") if owner_state else Color.black
	card_style.set_border_width_all(3)
	card_style.set_corner_radius_all(8)
	draw_style_box(card_style, rect)
