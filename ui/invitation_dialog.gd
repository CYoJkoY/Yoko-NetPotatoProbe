extends PopupPanel

const I18n = preload("../translations/catalog.gd")
const FONT = preload("res://resources/fonts/actual/base/font_22.tres")
const TITLE_FONT = preload("res://resources/fonts/actual/base/font_26.tres")
const HINT_FONT = preload("res://resources/fonts/actual/base/font_very_smallest_text.tres")
const THEME = preload("res://resources/themes/base_theme.tres")
const PANEL = preload("res://resources/themes/panel/panel_style.tres")
const InvitationNumber = preload("invitation_number.gd")
var session: Node
var profiles: Reference
var list := ItemList.new()
var minutes := InvitationNumber.new()
var uses := InvitationNumber.new()
var notice := Label.new()
var peers := []
var choices := VBoxContainer.new()
var friends := VBoxContainer.new()
var code := VBoxContainer.new()
var close_button: Button
var margin := MarginContainer.new()
var layout := VBoxContainer.new()
var body := ScrollContainer.new()
var body_content := VBoxContainer.new()
var heading := Label.new()
var fit_pending := false
var localized_controls := {}


func _ready() -> void:
	pause_mode = Node.PAUSE_MODE_PROCESS
	popup_exclusive = true
	theme = THEME
	add_stylebox_override("panel", PANEL)
	for edge in ["left", "top", "right", "bottom"]:
		margin.add_constant_override("margin_" + edge, 24)
	add_child(margin)
	layout.add_constant_override("separation", 12)
	margin.add_child(layout)
	heading.text = I18n.text("NETP_INVITE_OPTIONS")
	heading.add_font_override("font", TITLE_FONT)
	heading.align = Label.ALIGN_CENTER
	heading.autowrap = true
	heading.rect_min_size.y = 34
	layout.add_child(heading)
	notice.autowrap = true
	notice.add_font_override("font", HINT_FONT)
	notice.add_color_override("font_color", Color("cfcbc0"))
	layout.add_child(notice)
	body.scroll_horizontal_enabled = false
	body.follow_focus = true
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(body)
	body_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_content.add_constant_override("separation", 10)
	body.add_child(body_content)
	body_content.add_child(choices)
	choices.add_constant_override("separation", 10)
	_button(choices, "NETP_INVITE_STEAM", "show_friends")
	_button(choices, "NETP_INVITE_CODE", "show_code")
	_button(choices, "NETP_ROTATE_CODE", "revoke_codes")
	body_content.add_child(friends)
	friends.add_constant_override("separation", 10)
	list.add_font_override("font", FONT)
	list.add_stylebox_override("bg", THEME.get_stylebox("normal", "Button"))
	list.add_stylebox_override("selected", THEME.get_stylebox("hover", "Button"))
	list.add_stylebox_override("selected_focus", THEME.get_stylebox("hover", "Button"))
	list.add_stylebox_override("focus", THEME.get_stylebox("focus", "Button"))
	list.add_color_override("font_color", THEME.get_color("font_color", "Button"))
	list.add_color_override("font_color_selected", THEME.get_color("font_color_hover", "Button"))
	list.select_mode = ItemList.SELECT_MULTI
	list.rect_min_size = Vector2(0, 220)
	list.fixed_icon_size = Vector2(32, 32)
	list.icon_mode = ItemList.ICON_MODE_LEFT
	list.max_columns = 1
	list.max_text_lines = 1
	friends.add_child(list)
	_button(friends, "NETP_INVITE_SEND", "send_friends")
	body_content.add_child(code)
	code.add_constant_override("separation", 10)
	_field("NETP_INVITE_MINUTES", minutes, 1, 1440, 15)
	_field("NETP_INVITE_USES", uses, 1, 7, 1)
	_button(code, "NETP_COPY_CODE", "copy_code")
	close_button = _button(layout, "NETP_CLOSE", "close_dialog")
	close_button.focus_mode = Control.FOCUS_ALL
	close_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	friends.hide()
	code.hide()
	layout.connect("minimum_size_changed", self, "queue_fit")
	body_content.connect("minimum_size_changed", self, "queue_fit")
	get_viewport().connect("size_changed", self, "queue_fit")


func open(lobby: Node, people: Reference) -> void:
	session = lobby
	heading.text = I18n.text("NETP_INVITE_OPTIONS")
	for control in localized_controls:
		control.text = I18n.text(localized_controls[control])
		if control is Button:
			control.hint_tooltip = control.text
	if profiles != null and profiles != people and profiles.is_connected("avatar_ready", self, "on_avatar_ready"):
		profiles.disconnect("avatar_ready", self, "on_avatar_ready")
	profiles = people
	if not profiles.is_connected("avatar_ready", self, "on_avatar_ready"):
		profiles.connect("avatar_ready", self, "on_avatar_ready")
	choices.show()
	friends.hide()
	code.hide()
	notice.text = ""
	popup_centered(Vector2(min(560.0, get_viewport_rect().size.x - 48), 340))
	queue_fit()


func queue_fit() -> void:
	if fit_pending or not visible:
		return
	fit_pending = true
	call_deferred("fit_dialog")


func fit_dialog() -> void:
	fit_pending = false
	if not visible:
		return
	var available := get_viewport_rect().size - Vector2(48, 48)
	var width := min(560.0, available.x)
	var height := min(available.y, max(300.0, margin.get_combined_minimum_size().y + body_content.get_combined_minimum_size().y + 16.0))
	rect_size = Vector2(width, height)
	rect_position = (get_viewport_rect().size - rect_size) / 2.0
	margin.rect_position = Vector2.ZERO
	margin.rect_size = rect_size
	list.fixed_column_width = int(max(1.0, width - 84.0))


func _button(parent: Control, key: String, handler: String) -> Button:
	var button := Button.new()
	button.text = I18n.text(key)
	localized_controls[button] = key
	button.rect_min_size.y = 44
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.hint_tooltip = button.text
	button.add_font_override("font", FONT)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.connect("pressed", self, handler)
	parent.add_child(button)
	return button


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


func _field(key: String, number: HBoxContainer, low: int, high: int, initial: int) -> void:
	var row := HBoxContainer.new()
	var label := Label.new()
	label.text = I18n.text(key)
	localized_controls[label] = key
	label.add_font_override("font", FONT)
	label.autowrap = true
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	number.configure(low, high, initial)
	row.add_child(number)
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
		list.set_item_tooltip(list.get_item_count() - 1, profiles.nickname(peer, str(peer)))
	notice.text = I18n.text("NETP_INVITE_PICK")
	queue_fit()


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
		queue_fit()
		return
	notice.text = I18n.text("NETP_INVITE_SENT") % session.invite_friends(selected)
	queue_fit()


func show_code() -> void:
	choices.hide()
	friends.hide()
	code.show()
	for index in [0, 1]:
		code.get_child(index).visible = session.lan == null
	notice.text = I18n.text("NETP_INVITE_LIMITS" if session.lan == null else "NETP_SEND_LAN_CODE")
	queue_fit()


func copy_code() -> String:
	minutes.commit()
	uses.commit()
	var value: String = session.create_invitation(int(minutes.value) * 60, int(uses.value)) if session.lan == null else session.invitation_code()
	if value.empty():
		notice.text = I18n.text("NETP_CODE_NOT_READY")
		queue_fit()
		return ""
	OS.clipboard = value
	notice.text = I18n.text("NETP_CODE_COPIED" if OS.clipboard == value else "NETP_CLIPBOARD_FAILED")
	queue_fit()
	return value


func revoke_codes() -> void:
	if session.is_room_owner() and session.lan == null:
		session.invitations.clear()
		notice.text = I18n.text("NETP_CODE_ROTATED")
	queue_fit()
