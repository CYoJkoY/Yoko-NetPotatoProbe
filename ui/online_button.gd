extends "res://ui/menus/global/my_menu_button.gd"

var _netp_entry: Node
var _netp_open_pending := false


func netp_setup(entry: Node, available: bool) -> void:
	_netp_entry = entry
	align = Button.ALIGN_LEFT
	if not _netp_entry.is_connected("netp_session_changed", self, "netp_set_available"):
		_netp_entry.connect("netp_session_changed", self, "netp_set_available")
	netp_set_available(available)
	netp_update_label()
	connect("pressed", self, "netp_open_private_lobby")


func netp_set_available(available: bool) -> void:
	if available:
		activate()
	else:
		disable()
	netp_update_label()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		netp_update_label()


func netp_update_label() -> void:
	var chinese := TranslationServer.get_locale().begins_with("zh")
	text = "在线联机" if chinese else "Online Co-op"
	if active:
		hint_tooltip = "打开私人 Steam 房间或局域网房间" if chinese else "Open a private Steam or LAN room"
	else:
		hint_tooltip = "联机功能暂不可用。" if chinese else "Online networking is unavailable."


func netp_open_private_lobby() -> void:
	if disabled or not is_visible_in_tree() or not is_instance_valid(_netp_entry) or _netp_open_pending:
		return
	_netp_open_pending = true
	call_deferred("netp_finish_open_private_lobby")


func netp_finish_open_private_lobby() -> void:
	_netp_open_pending = false
	if not is_visible_in_tree() or not is_instance_valid(_netp_entry):
		return
	var scene := get_tree().current_scene
	if scene == null or not scene.is_a_parent_of(self) or get_viewport().gui_has_modal_stack():
		return
	var panel: PopupPanel = _netp_entry.netp_open_lobby(scene)
	if panel != null:
		panel.connect("popup_hide", self, "netp_restore_focus", [], CONNECT_DEFERRED)
		panel.connect("tree_exited", self, "netp_restore_focus", [], CONNECT_DEFERRED)


func netp_restore_focus() -> void:
	if is_visible_in_tree() and not get_viewport().gui_has_modal_stack() and get_focus_owner() == null:
		grab_focus()
