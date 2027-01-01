extends PopupPanel

const I18n = preload("../translations/catalog.gd")
const FONT = preload("res://resources/fonts/actual/base/font_22.tres")
const TITLE_FONT = preload("res://resources/fonts/actual/base/font_26.tres")
var session: Node
var profiles: Reference
var list := ItemList.new()
var minutes := SpinBox.new()
var uses := SpinBox.new()
var notice := Label.new()
var peers := []
var choices := VBoxContainer.new()
var friends := VBoxContainer.new()
var code := VBoxContainer.new()
var close_button: Button


func _ready() -> void:
	pause_mode = Node.PAUSE_MODE_PROCESS
	popup_exclusive = true
	add_font_override("font", FONT)
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color("182126")
	panel_style.border_color = Color("56686b")
	panel_style.set_border_width_all(2)
	panel_style.set_corner_radius_all(18)
	panel_style.shadow_color = Color(0, 0, 0, 0.45)
	panel_style.shadow_size = 14
	panel_style.content_margin_left = 6
	panel_style.content_margin_right = 6
	panel_style.content_margin_top = 6
	panel_style.content_margin_bottom = 6
	add_stylebox_override("panel", panel_style)
	var margin := MarginContainer.new()
	for edge in ["left", "top", "right", "bottom"]:
		margin.add_constant_override("margin_" + edge, 26)
	add_child(margin)
	var layout := VBoxContainer.new()
	layout.add_constant_override("separation", 14)
	margin.add_child(layout)
	var heading := Label.new()
	heading.text = I18n.text("NETP_INVITE_OPTIONS")
	heading.add_font_override("font", TITLE_FONT)
	heading.add_color_override("font_color", Color("f5e4b8"))
	heading.align = Label.ALIGN_CENTER
	heading.rect_min_size.y = 42
	layout.add_child(heading)
	layout.add_child(choices)
	_button(choices, "NETP_INVITE_STEAM", "show_friends")
	_button(choices, "NETP_INVITE_CODE", "show_code")
	_button(choices, "NETP_ROTATE_CODE", "revoke_codes")
	layout.add_child(friends)
	list.select_mode = ItemList.SELECT_MULTI
	list.rect_min_size = Vector2(0, 220)
	list.fixed_icon_size = Vector2(40, 40)
	list.max_text_lines = 1
	friends.add_child(list)
	_button(friends, "NETP_INVITE_SEND", "send_friends")
	layout.add_child(code)
	_field("NETP_INVITE_MINUTES", minutes, 1, 1440, 15)
	_field("NETP_INVITE_USES", uses, 1, 7, 1)
	_button(code, "NETP_COPY_CODE", "copy_code")
	notice.autowrap = true
	notice.rect_min_size = Vector2(360, 58)
	notice.add_color_override("font_color", Color("b8c7c8"))
	layout.add_child(notice)
	close_button = _button(layout, "NETP_CLOSE", "close_dialog")
	close_button.focus_mode = Control.FOCUS_ALL
	close_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	friends.hide()
	code.hide()


func open(lobby: Node, people: Reference) -> void:
	session = lobby
	if profiles != null and profiles != people and profiles.is_connected("avatar_ready", self, "on_avatar_ready"):
		profiles.disconnect("avatar_ready", self, "on_avatar_ready")
	profiles = people
	if not profiles.is_connected("avatar_ready", self, "on_avatar_ready"):
		profiles.connect("avatar_ready", self, "on_avatar_ready")
	choices.show()
	friends.hide()
	code.hide()
	notice.text = ""
	get_child(0).rect_size = Vector2(430, 0)
	rect_min_size = Vector2(440, 0)
	popup_centered(Vector2(min(480.0, get_viewport_rect().size.x - 48), 420))


func _button(parent: Control, key: String, handler: String) -> Button:
	var button := Button.new()
	button.text = I18n.text(key)
	button.rect_min_size.y = 48
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_font_override("font", FONT)
	button.add_color_override("font_color", Color("f3f0dd"))
	button.add_color_override("font_color_hover", Color("ffffff"))
	button.add_stylebox_override("normal", _button_style(Color("2b3a3d"), Color(0, 0, 0, 0), 0))
	button.add_stylebox_override("hover", _button_style(Color("3f5c5d"), Color("8ee6b6"), 1))
	button.add_stylebox_override("pressed", _button_style(Color("24443d"), Color("8ee6b6"), 1))
	button.connect("pressed", self, handler)
	parent.add_child(button)
	return button


func _button_style(background: Color, border: Color, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(9)
	style.content_margin_left = 14
	style.content_margin_right = 14
	return style


func close_dialog() -> void:
	hide()
	if close_button != null:
		close_button.release_focus()


func _input(event: InputEvent) -> void:
	if not visible or close_button == null:
		return
	if event is InputEventMouseButton and event.button_index == BUTTON_LEFT and not event.pressed:
		if close_button.get_global_rect().has_point(event.position):
			close_dialog()
			get_tree().set_input_as_handled()
	elif event is InputEventKey and event.scancode == KEY_ESCAPE and event.pressed:
		close_dialog()
		get_tree().set_input_as_handled()


func _field(key: String, spin: SpinBox, low: int, high: int, initial: int) -> void:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = I18n.text(key)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	spin.min_value = low
	spin.max_value = high
	spin.value = initial
	spin.rect_min_size.x = 110
	row.add_child(spin)
	code.add_child(row)


func show_friends() -> void:
	if session.lan != null or not session.steam.has_method("getFriendCount") or not session.steam.has_method("getFriendByIndex") or not session.steam.has_method("inviteUserToGame") or not session.steam.has_method("getFriendRelationship"):
		notice.text = I18n.text("NETP_INVITE_UNAVAILABLE")
		return
	choices.hide()
	code.hide()
	friends.show()
	list.clear()
	peers.clear()
	var count: int = min(512, session.steam.getFriendCount(4))
	for index in range(count):
		var peer: int = session.steam.getFriendByIndex(index, 4)
		if peer <= 0 or session._blocked(peer) or session._is_lobby_member(peer):
			continue
		peers.append(peer)
		list.add_item(profiles.nickname(peer, str(peer)), profiles.avatar(peer))
	notice.text = I18n.text("NETP_INVITE_PICK")


func on_avatar_ready(peer_id: int) -> void:
	var index := peers.find(peer_id)
	if index >= 0 and index < list.get_item_count() and profiles.avatars.has(peer_id):
		list.set_item_icon(index, profiles.avatars[peer_id])


func send_friends() -> void:
	var selected := []
	for index in list.get_selected_items():
		if index < peers.size():
			selected.append(peers[index])
	if selected.empty() or selected.size() > 7:
		notice.text = I18n.text("NETP_INVITE_PICK")
		return
	notice.text = I18n.text("NETP_INVITE_SENT") % session.invite_friends(selected)


func show_code() -> void:
	choices.hide()
	friends.hide()
	code.show()
	for index in [0, 1]:
		code.get_child(index).visible = session.lan == null
	notice.text = I18n.text("NETP_INVITE_LIMITS" if session.lan == null else "NETP_SEND_LAN_CODE")


func copy_code() -> String:
	var value: String = session.create_invitation(int(minutes.value) * 60, int(uses.value)) if session.lan == null else session.invitation_code()
	if value.empty():
		notice.text = I18n.text("NETP_CODE_NOT_READY")
		return ""
	OS.clipboard = value
	notice.text = I18n.text("NETP_CODE_COPIED" if OS.clipboard == value else "NETP_CLIPBOARD_FAILED")
	return value


func revoke_codes() -> void:
	if session.is_room_owner() and session.lan == null:
		session.invitations.clear()
		notice.text = I18n.text("NETP_CODE_ROTATED")
