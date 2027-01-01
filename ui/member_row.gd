extends MarginContainer

const I18n = preload("../translations/catalog.gd")
const FONT = preload("res://resources/fonts/actual/base/font_22.tres")
const SMALL = preload("res://resources/fonts/actual/base/font_very_smallest_text.tres")
const InvitePortrait = preload("invite_portrait.gd")
const FLOW = preload("assets/seat_flow.shader")
const UNKNOWN_PATH := "res://mods-unpacked/Yoko-NetPotatoProbe/ui/assets/unknown_avatar.svg"
const GREEN := Color("76d14c")
const RED := Color("ee655c")

var peer_id := 0
var pressed_peer := 0
var portrait := TextureRect.new()
var invite := InvitePortrait.new()
var nickname := Label.new()
var role := Label.new()
var latency := preload("latency_indicator.gd").new()
var status := Button.new()
var controls := HBoxContainer.new()
var kick := Button.new()
var block := Button.new()
var card_style: StyleBoxFlat = preload("res://resources/themes/button_styles/button_normal.tres").duplicate()
var hovered := false
var owner_state := false
var border := Color.black
var flow := ColorRect.new()
var unknown: Texture
var empty := true
var _reading := []
var refresh_count := 0


func configure(target: Object, _seat: int) -> void:
	for edge in ["left", "right", "top", "bottom"]:
		add_constant_override("margin_" + edge, 10)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var layout := VBoxContainer.new()
	layout.add_constant_override("separation", 5)
	add_child(layout)
	role.add_font_override("font", SMALL)
	role.clip_text = true
	role.align = Label.ALIGN_CENTER
	role.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_child(role)
	var frame := CenterContainer.new()
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(frame)
	var stack := Control.new()
	stack.rect_min_size = Vector2(80, 80)
	frame.add_child(stack)
	portrait.anchor_right = 1.0
	portrait.anchor_bottom = 1.0
	portrait.expand = true
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stack.add_child(portrait)
	invite.anchor_right = 1.0
	invite.anchor_bottom = 1.0
	stack.add_child(invite)
	invite.connect("pressed", target, "on_invite_pressed")
	var image := Image.new()
	if image.load(UNKNOWN_PATH) == OK:
		var texture := ImageTexture.new()
		texture.create_from_image(image, Texture.FLAG_FILTER)
		unknown = texture
	nickname.add_font_override("font", FONT)
	nickname.align = Label.ALIGN_CENTER
	nickname.clip_text = true
	nickname.rect_min_size.x = 0
	nickname.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nickname.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_child(nickname)
	latency.compact = true
	latency.get_node("Signal").rect_min_size = Vector2(24, 24)
	latency.get_node("Milliseconds").rect_min_size = Vector2(0, 24)
	latency.get_node("Milliseconds").add_font_override("font", SMALL)
	latency.alignment = BoxContainer.ALIGN_CENTER
	latency.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layout.add_child(latency)
	status.add_font_override("font", FONT)
	status.add_stylebox_override("disabled", preload("res://resources/themes/button_styles/button_normal.tres"))
	status.clip_text = true
	status.rect_min_size.y = 32
	status.connect("button_down", self, "capture_peer")
	status.connect("pressed", target, "on_ready_pressed", [self])
	layout.add_child(status)
	layout.add_child(controls)
	for button in [kick, block]:
		button.clip_text = true
		button.rect_min_size.y = 30
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.add_font_override("font", SMALL)
		controls.add_child(button)
		button.connect("button_down", self, "capture_peer")
		button.connect("pressed", target, "on_moderate", [self, button == block])
	connect("mouse_entered", self, "on_hover", [true])
	connect("mouse_exited", self, "on_hover", [false])
	flow.anchor_right = 1.0
	flow.anchor_bottom = 1.0
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var material := ShaderMaterial.new()
	material.shader = FLOW
	flow.material = material
	add_child(flow)
	connect("resized", self, "on_resized")


func show_empty(seat: int, can_invite := false) -> void:
	var reading := [seat, can_invite, TranslationServer.get_locale()]
	if reading == _reading:
		return
	_reading = reading
	refresh_count += 1
	peer_id = 0
	empty = true
	owner_state = false
	nickname.text = I18n.text("NETP_WAIT_JOIN")
	nickname.hint_tooltip = nickname.text
	role.text = I18n.text("NETP_EMPTY_SEAT") % seat
	role.modulate = Color("999999")
	portrait.hide()
	invite.show()
	invite.disabled = not can_invite
	invite.hint_tooltip = I18n.text("NETP_INVITE_OPTIONS")
	latency.hide()
	status.hide()
	controls.hide()
	border = Color.black
	flow.hide()
	update()


func show_player(member: Dictionary, local: bool, moderator: bool, profiles: Reference, route: String, editable := true) -> void:
	var identity := int(member.id)
	var fallback: String = I18n.text("NETP_LAN_ALIAS") % (identity % 0x1000000)
	var display_name: String = profiles.nickname(identity, fallback) if profiles != null else fallback
	var avatar: Texture = profiles.avatar(identity) if profiles != null else null
	var quality: Dictionary = member.get("quality", {})
	var reading := [identity, member.owner, member.rtt_ms, member.timeout, member.ready, member.get("offline", false), member.get("player_ready", false), quality.get("switching"), quality.get("samples"), quality.get("misses"), quality.get("jitter"), local, moderator, profiles != null, route, editable, display_name, avatar, TranslationServer.get_locale()]
	if reading == _reading:
		return
	_reading = reading
	refresh_count += 1
	peer_id = int(member.id)
	empty = false
	owner_state = member.owner
	nickname.hint_tooltip = display_name
	_fit_nickname()
	portrait.texture = avatar
	if portrait.texture == null:
		portrait.texture = unknown
	portrait.show()
	invite.hide()
	role.text = I18n.text("NETP_OWNER" if member.owner else "NETP_MEMBER")
	if local:
		role.text += " · " + I18n.text("NETP_LOCAL")
	role.modulate = Color("eab651") if member.owner else Color("bdbdbd")
	role.hint_tooltip = role.text
	latency.show()
	latency.target = ""
	latency.set_reading(int(member.rtt_ms), bool(member.timeout), bool(member.ready))
	latency.hint_tooltip = route + "\n" + I18n.text("NETP_MEMBER_RTT")
	latency.set_quality(quality)
	var offline: bool = member.get("offline", false) or member.get("timeout", false)
	var prepared: bool = member.get("player_ready", false) and not offline
	var state_key := "NETP_SEAT_DISCONNECTED" if offline else ("NETP_SEAT_READY" if prepared else ("NETP_SEAT_NOT_READY" if member.ready else "NETP_VERIFYING"))
	status.text = I18n.text(state_key)
	status.hint_tooltip = I18n.text("NETP_SEAT_GRACE") if offline else I18n.text("NETP_TOGGLE_READY" if local else "NETP_FORCE_READY")
	status.disabled = not editable or offline or not member.ready or not (local or moderator) or (not local and prepared)
	if status.disabled and status.has_focus():
		status.release_focus()
	status.show()
	var status_color := RED if offline else (GREEN if prepared else Color.white)
	status.add_color_override("font_color", status_color)
	status.add_color_override("font_color_disabled", status_color)
	controls.visible = moderator and not local
	kick.text = I18n.text("NETP_KICK")
	kick.hint_tooltip = kick.text
	block.text = I18n.text("NETP_BLOCK")
	block.hint_tooltip = block.text
	block.visible = profiles != null
	border = RED if offline else (GREEN if prepared else Color.black)
	flow.visible = offline or prepared
	flow.material.set_shader_param("tint", border)
	update()


func capture_peer() -> void:
	pressed_peer = peer_id


func on_hover(value: bool) -> void:
	hovered = value
	update()


func on_resized() -> void:
	flow.material.set_shader_param("size", rect_size)
	_fit_nickname()


func _fit_nickname() -> void:
	var available := max(0.0, rect_size.x - 32.0)
	var full_name := nickname.hint_tooltip
	if FONT.get_string_size(full_name).x <= available:
		nickname.text = full_name
		return
	for length in range(full_name.length() - 1, 0, -1):
		var candidate := full_name.substr(0, length) + "…"
		if FONT.get_string_size(candidate).x <= available:
			nickname.text = candidate
			return
	nickname.text = "…" if available >= FONT.get_string_size("…").x else ""


func _draw() -> void:
	card_style.bg_color = Color("323232") if hovered else Color("202020")
	card_style.border_color = border
	card_style.set_border_width_all(4)
	card_style.set_corner_radius_all(12)
	draw_style_box(card_style, Rect2(Vector2.ZERO, rect_size))
