extends PopupPanel

const I18n = preload("../translations/catalog.gd")

const LatencyIndicator = preload("latency_indicator.gd")
const MemberRow = preload("member_row.gd")
const InvitationCode = preload("../session/invitation_code.gd")
const MEMBER_FONT = preload("res://resources/fonts/actual/base/font_26.tres")
var profiles := preload("steam_profiles.gd").new()
var invitation_dialog := preload("invitation_dialog.gd").new()
const DOCK_SCALE := 0.08
const COLLAPSE_TIME := 0.23
const POWER_OFF_TIME := 0.32

const PHASES := {
	"idle": "NETP_PHASE_IDLE",
	"waiting": "NETP_PHASE_WAITING",
	"creating": "NETP_PHASE_CREATING",
	"discovering": "NETP_PHASE_DISCOVERING",
	"checking": "NETP_PHASE_CHECKING",
	"joining": "NETP_PHASE_JOINING",
	"cancelling": "NETP_PHASE_CANCELLING",
}

var session: Node
var sessions := []
var scan: Reference
var scan_error := ""
var refresh_after := 0
var active_wave: Reference
var in_arena := false
var last_report := ""
var native_folder := "user://Yoko-NetPotatoProbe/native-dev"
var native_pending := false
var native_hidden := false
var native_return_pending := false
var copied_digest := ""
var clipboard_api = OS
var _exiting := false
var _disconnecting := false
var _layout_reading := []
var layout_updates := 0
var layout_checks := 0
var _layout_pending := false
const ROUTE_NAMES := {"auto": "NETP_ROUTE_AUTO", "lan": "NETP_ROUTE_LAN", "steam": "NETP_ROUTE_STEAM", "nat": "NETP_ROUTE_PUNCH"}


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _input(_event: InputEvent) -> void:
	if _exiting:
		get_tree().set_input_as_handled()


func _process(_delta: float) -> void:
	if _exiting:
		return
	if native_pending or native_hidden:
		_poll_native_resume()
		return
	if $Dock/Return.visible and session.lobby_id == 0 and not session.reconnecting_lan():
		$Dock/Return.hide()
		queue_free()
		return
	if visible and session != null and OS.get_ticks_msec() >= refresh_after:
		refresh()
	if visible and in_arena:
		$Frame/Body/Layout/Phase.text = $Frame/Body/Layout/Arena.hud(OS.get_ticks_msec())


func _ready() -> void:
	set_process_input(false)
	_style_dock()
	$Dock/Return/Latency.compact = true
	$Dock/Return/Latency.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var viewport := get_viewport()
	if not viewport.is_connected("size_changed", self, "on_viewport_size_changed"):
		viewport.connect("size_changed", self, "on_viewport_size_changed")
	for path in ["Frame/Header", "Frame/Footer", "Frame/Body/Layout"]:
		get_node(path).connect("minimum_size_changed", self, "request_layout")
	request_layout()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_inside_tree() and session != null:
		call_deferred("refresh_language")


func refresh_language() -> void:
	var mode := $Frame/Body/Layout/Mode
	for index in range(sessions.size()):
		mode.set_item_text(index, I18n.text("NETP_MODE_LAN" if sessions[index].lan != null else "NETP_MODE_STEAM"))
	var choice := $Frame/Body/Layout/RouteChoice
	for index in range(choice.get_item_count()):
		var route: String = session.LinkRouter.PREFERENCES[index]
		choice.set_item_text(index, I18n.text("NETP_BATTLE_ROUTE") % I18n.text(ROUTE_NAMES[route]))
	refresh()
	if $BlockList.visible:
		_refresh_block_list()


func _exit_tree() -> void:
	_clear_copied_invitation()
	if is_instance_valid(session) and session.initialized:
		session.leave_room()
	var progress = get_node_or_null("/root/ProgressData")
	if progress != null and progress.has_method("netp_cancel_isolation"):
		progress.netp_cancel_isolation()


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func bind_session(lobby: Node, manifest_scan: Reference = null, lan_lobby: Node = null, owner: Node = null, manifest_error := "") -> void:
	if invitation_dialog.get_parent() == null:
		add_child(invitation_dialog)
		$Frame/Body/Layout/Members.connect("invite_pressed", self, "on_invite_pressed")
	session = lobby
	sessions = [lobby]
	if lobby.lan == null:
		profiles.bind(lobby.steam)
		profiles.connect("avatar_ready", self, "on_avatar_ready", [], CONNECT_DEFERRED)
	var mode := $Frame/Body/Layout/Mode
	mode.clear()
	mode.add_item(I18n.text("NETP_MODE_LAN" if lobby.lan != null else "NETP_MODE_STEAM"))
	if is_instance_valid(lan_lobby) and lan_lobby != lobby and lan_lobby.initialized:
		sessions.append(lan_lobby)
		mode.add_item(I18n.text("NETP_MODE_LAN"))
	mode.select(0)
	var choice := $Frame/Body/Layout/RouteChoice
	choice.clear()
	for route in session.LinkRouter.PREFERENCES:
		choice.add_item(I18n.text("NETP_BATTLE_ROUTE") % I18n.text(ROUTE_NAMES[route]))
	if not choice.is_connected("item_selected", self, "on_route_selected"):
		choice.connect("item_selected", self, "on_route_selected")
	scan = manifest_scan
	scan_error = manifest_error
	if scan != null and is_instance_valid(owner):
		owner.connect("netp_manifest_ready", self, "on_startup_manifest_ready", [], CONNECT_ONESHOT)
	session.connect("session_error", self, "on_session_error")
	session.connect("peer_compatibility_changed", self, "on_peer_compatibility_changed")
	for candidate in sessions:
		candidate.connect("native_run_requested", self, "on_native_run_requested", [candidate])
	$Frame/Body/Layout/HostLatency.bind_session(session)
	refresh()
	if not session.native_launch.empty() and session.native_launch.get("action") != "cancel":
		call_deferred("on_native_run_requested", session)


func refresh() -> void:
	if _exiting or not is_instance_valid(session):
		return
	refresh_after = OS.get_ticks_msec() + 500
	var state: Dictionary = session.room_status()
	$Frame/Footer/Leave.visible = state.phase == "lobby"
	$Frame/Footer/Close.disabled = native_pending
	$Frame/Footer/Close.text = I18n.text("NETP_COLLAPSE" if state.phase == "lobby" else ("NETP_CLOSE" if state.phase == "idle" else "NETP_CANCEL_CLOSE"))
	$Frame/Body/Layout/HostLatency.refresh_host()
	if Engine.has_singleton("Steam"):
		var report: String = session.diagnostic_status(state)
		if report != last_report:
			print("NetPotatoProbe: ", report)
			last_report = report
	var layout := $Frame/Body/Layout
	var idle: bool = state.phase == "idle" and scan == null and scan_error.empty()
	var choice := $Frame/Body/Layout/RouteChoice
	choice.visible = state.phase == "lobby" and session.lan == null and not in_arena
	choice.select(session.LinkRouter.PREFERENCES.find(session.link_preference()))
	$Frame/Body/Layout/Mode.disabled = not idle or sessions.size() < 2
	$Frame/Body/Layout/Mode.visible = idle and sessions.size() > 1 and not in_arena
	if active_wave != session.live:
		active_wave = session.live
		_show_arena(active_wave != null)
	$Frame/Header/Heading.text = I18n.text("NETP_COOP" if in_arena else "NETP_PRIVATE_ROOM")
	$Frame/Header/Intro.text = I18n.text("NETP_ARENA_INTRO" if in_arena else "NETP_ROOM_INTRO")
	layout.get_node("RoomSection").visible = not in_arena
	layout.get_node("PlayersSection").visible = not in_arena
	layout.get_node("InviteSection").visible = not in_arena and idle
	layout.get_node("RoomActionsSection").visible = not in_arena and (idle or state.owner or active_wave != null or session.lan == null)
	for section in ["Room", "Players", "Invite", "RoomActions"]:
		layout.get_node(section + "Divider").visible = layout.get_node(section + "Section").visible
	layout.get_node("Members").visible = not in_arena and state.phase == "lobby"
	layout.get_node("MemberNotice").visible = not in_arena and not layout.get_node("MemberNotice").text.empty()
	layout.get_node("Notice").visible = not in_arena and not layout.get_node("Notice").text.empty()
	layout.get_node("Actions/Practice").visible = active_wave != null or (state.owner and not state.members.empty())
	layout.get_node("Actions/Practice").disabled = not state.owner or not session.native_launch.empty() or not session.can_open_checkpoints() or not session.can_start_lobby()
	layout.get_node("Actions/Practice").hint_tooltip = I18n.text("NETP_WAIT_READY") if not session.can_start_lobby() else ""
	layout.get_node("Actions/Resume").visible = false
	layout.get_node("Actions/Resume").disabled = session.is_resuming()
	layout.get_node("Native").visible = _can_open_native()
	layout.get_node("Native/Reduced").visible = session.RosterRecovery.eligible(session.native_source, session.compatible_peers())
	layout.get_node("Actions/Practice").text = I18n.text("NETP_START" if session.native_launch.empty() else "NETP_WAIT_SELECTION")
	var identity_text: String = I18n.text("NETP_ID_LAN" if session.lan != null else "NETP_ID_STEAM") % state.local_id
	layout.get_node("Identity").text = identity_text
	layout.get_node("Actions/Create").visible = idle
	layout.get_node("Actions/JoinInvitation").visible = idle
	layout.get_node("Actions/JoinInvitation").text = I18n.text("NETP_JOIN_CLIPBOARD" if layout.get_node("InvitationCode").text.empty() else "NETP_JOIN_CODE")
	layout.get_node("InvitationCode").visible = idle
	layout.get_node("InvitationCode").placeholder_text = I18n.text("NETP_CODE_PLACEHOLDER")
	layout.get_node("OwnerKey/CopyInvitation").disabled = session.lan == null and session.invitation_code().empty()
	layout.get_node("Actions/Blocked").visible = not in_arena and session.lan == null
	layout.get_node("Actions/Create").text = I18n.text("NETP_CREATE_LAN" if session.lan != null else "NETP_CREATE")
	layout.get_node("OwnerKey").hide()
	layout.get_node("OwnerKey/Rotate").disabled = not state.owner or not session.can_rotate_invitation()
	if in_arena:
		var save_status: String = I18n.resolve(session.recovery.notice) if session.recovery != null else ""
		if active_wave.team != active_wave.present:
			save_status = I18n.text("NETP_SAVE_PAUSED")
		layout.get_node("Identity").text = I18n.text("NETP_HOST_EPOCH") % [active_wave.host, active_wave.epoch, save_status if not save_status.empty() else I18n.text("NETP_AUTO_FIRE")]
		layout.get_node("Phase").text = layout.get_node("Arena").hud(OS.get_ticks_msec())
		return
	if scan != null or not scan_error.empty():
		layout.get_node("Phase").text = I18n.text("NETP_MANIFEST_PROGRESS") % [scan.index, scan.manifest.mods.size()] if scan != null else I18n.resolve(scan_error)
		set_member_notice("")
		return
	if state.phase != "lobby":
		layout.get_node("Phase").text = I18n.text(PHASES[state.phase])
		if session.reconnecting_lan():
			layout.get_node("Phase").text = I18n.text("NETP_LAN_RECONNECT")
			set_member_notice(I18n.text("NETP_LAN_RECHECK"))
		elif session.lan != null:
			layout.get_node("Phase").text = I18n.text("NETP_LAN_JOINING" if state.phase == "joining" else PHASES[state.phase])
			set_member_notice(I18n.text("NETP_LAN_HELP"))
		else:
			set_member_notice(I18n.text("NETP_MIXED_HELP"))
		return
	var rows := layout.get_node("Members")
	layout.get_node("MemberNotice").text = ""
	layout.get_node("MemberNotice").hide()
	while rows.get_child_count() < session.MAX_PLAYERS + 1:
		var seat := MemberRow.new()
		rows.add_child(seat)
		seat.configure(self, rows.get_child_count() - 1)
	rows.move_child(rows.invite, rows.get_child_count() - 1)
	for seat in rows.get_children():
		if seat != rows.invite:
			seat.show()
	var source: Reference = profiles if session.lan == null else null
	var local_seat := 0 if state.owner else 1
	var editable: bool = session.native_launch.empty() and session.checkpoints == null and session.live == null
	rows.get_child(local_seat).show_player({"id": state.local_id, "owner": state.owner, "ready": true, "player_ready": session.lobby_presence.ready(state.local_id), "rtt_ms": 0, "quality": {}, "timeout": false}, true, false, source, I18n.text("NETP_LOCAL"), editable)
	if not state.owner:
		rows.get_child(0).show_empty(1)
	var index := local_seat + 1
	for member in state.members:
		var result: String = I18n.text(LatencyIndicator.ROUTES[member.route] if member.ready else "NETP_VERIFYING")
		if member.ready and session.lan == null:
			if member.fallback or not session.link_error.empty():
				result += " · " + I18n.text("NETP_FALLBACK_STEAM")
		if member.ready and member.timeout:
			result += " · " + I18n.text("NETP_RETRY_TIMEOUT")
		elif member.ready and member.rtt_ms < 0:
			result += " · " + I18n.text("NETP_SWITCH_PROBE" if member.quality.switching else "NETP_PROBING")
		var position := 0 if member.owner else index
		if position >= session.MAX_PLAYERS:
			continue
		var row := rows.get_child(position)
		row.show_player(member, false, state.owner, source, result, editable)
		if member.ready and source != null:
			row.latency.hint_tooltip += "\n" + route_readings(member.links)
		if not member.owner:
			index += 1
	for remaining in range(index, session.MAX_PLAYERS):
		rows.get_child(remaining).show_empty(remaining + 1, state.owner and editable)
	rows.invite.hide()
	rows.queue_sort()
	var local_role := I18n.text("NETP_OWNER" if state.owner else "NETP_MEMBER")
	layout.get_node("PlayersSection").text = I18n.text("NETP_SEATS_COUNT") % [1 + state.members.size(), session.MAX_PLAYERS]
	layout.get_node("Phase").text = I18n.text("NETP_ROOM_ROLE") % [local_role, 1 + state.members.size(), session.MAX_PLAYERS]
	if session.is_resuming():
		layout.get_node("Phase").text = I18n.text("NETP_CHECK_SAVES")
	if state.members.empty():
		set_member_notice(I18n.text("NETP_WAIT_JOIN"))


func on_route_selected(index: int) -> void:
	if session.set_link_preference(session.LinkRouter.PREFERENCES[index]):
		refresh()


static func route_readings(paths: Array) -> String:
	var values := {"lan": "—", "steam": "—", "nat": "—"}
	for path in paths:
		if not path is Dictionary or not values.has(path.get("mode", "")):
			continue
		values[path.mode] = str(path.rtt_ms) if path.get("ready", false) and not path.get("timeout", false) and int(path.get("rtt_ms", -1)) >= 0 else "—"
	return I18n.text("NETP_ROUTE_READINGS") % [values.lan, values.steam, values.nat]


func request_layout() -> void:
	if not visible or _layout_pending:
		return
	_layout_pending = true
	call_deferred("fit_layout")


func fit_layout() -> void:
	_layout_pending = false
	if not visible:
		return
	layout_checks += 1
	var reading := [get_viewport_rect().size, $Frame/Header.get_combined_minimum_size(), $Frame/Footer.get_combined_minimum_size(), $Frame/Body/Layout.get_combined_minimum_size(), get_stylebox("panel").get_minimum_size(), TranslationServer.get_locale()]
	if reading == _layout_reading:
		return
	fit_layout_for_size(get_viewport_rect().size)
	_layout_reading = [get_viewport_rect().size, $Frame/Header.get_combined_minimum_size(), $Frame/Footer.get_combined_minimum_size(), $Frame/Body/Layout.get_combined_minimum_size(), get_stylebox("panel").get_minimum_size(), TranslationServer.get_locale()]
	layout_updates += 1


func fit_layout_for_size(viewport_size: Vector2) -> void:
	$Frame.rect_min_size = Vector2.ZERO
	rect_min_size = Vector2.ZERO
	var panel_margin: Vector2 = get_stylebox("panel").get_minimum_size()
	var inset := round(clamp(min(viewport_size.x, viewport_size.y) * 0.045, 16.0, 64.0))
	var panel_size := viewport_size - Vector2.ONE * (2.0 * inset)
	var fixed_height: float = $Frame/Header.get_combined_minimum_size().y + $Frame/Footer.get_combined_minimum_size().y + 2 * $Frame.get_constant("separation")
	$Frame/Body.rect_min_size = Vector2($Frame/Body.rect_min_size.x, max(120.0, panel_size.y - panel_margin.y - fixed_height))
	var scrollbar_width: float = $Frame/Body.get_v_scrollbar().get_combined_minimum_size().x
	var content_width: float = floor(panel_size.x - panel_margin.x - scrollbar_width - 8.0)
	$Frame/Body/Layout.rect_min_size = Vector2(content_width, $Frame/Body/Layout.rect_min_size.y)
	_fit_member_rows(content_width)
	$Frame/Body/Layout/OwnerKey/CopyInvitation.rect_min_size = Vector2(0, $Frame/Body/Layout/OwnerKey/CopyInvitation.rect_min_size.y)
	$Frame/Body/Layout/OwnerKey/Rotate.rect_min_size = Vector2(0, $Frame/Body/Layout/OwnerKey/Rotate.rect_min_size.y)
	$Frame/Body.minimum_size_changed()
	$Frame/Body/Layout.minimum_size_changed()
	rect_min_size = panel_size
	$Frame.rect_min_size = panel_size - panel_margin
	rect_size = panel_size
	rect_position = Vector2.ONE * inset


func open_fullscreen(from_dock := false) -> void:
	$Dock/Return.hide()
	var viewport_size: Vector2 = get_viewport_rect().size
	fit_layout_for_size(viewport_size)
	popup(Rect2(rect_position, rect_size))
	fit_layout_for_size(get_viewport_rect().size)
	if not from_dock:
		rect_pivot_offset = rect_size * 0.5
		_power_off(1.0)
		$RestoreTween.interpolate_method(self, "_power_off", 1.0, 0.0, POWER_OFF_TIME, Tween.TRANS_LINEAR, Tween.EASE_IN)
		$RestoreTween.start()


func _style_dock() -> void:
	var button := $Dock/Return as Button
	var normal := button.get_stylebox("normal") as StyleBoxFlat
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color("30383c")
	hover.border_color = Color("8ee6b6")
	button.add_stylebox_override("hover", hover)
	var pressed := hover.duplicate() as StyleBoxFlat
	pressed.bg_color = Color("172923")
	button.add_stylebox_override("pressed", pressed)
	var focus := hover.duplicate() as StyleBoxFlat
	focus.draw_center = false
	focus.shadow_size = 0
	button.add_stylebox_override("focus", focus)


func _dock_pivot() -> Vector2:
	var center := rect_size * 0.5
	var target: Vector2 = $Dock/Return.get_global_rect().get_center() - rect_position
	return center + (target - center) / (1.0 - DOCK_SCALE)


func restore_room() -> void:
	if not $Dock/Return.visible or get_viewport().gui_has_modal_stack():
		return
	if session.lobby_id == 0 and not session.reconnecting_lan():
		return
	$Dock/Return.hide()
	refresh()
	open_fullscreen(true)
	rect_pivot_offset = _dock_pivot()
	var tween := $RestoreTween
	rect_scale = Vector2.ONE * DOCK_SCALE
	modulate.a = 0.0
	tween.interpolate_property(self, "rect_scale", rect_scale, Vector2.ONE, 0.26, Tween.TRANS_CUBIC, Tween.EASE_OUT)
	tween.interpolate_property(self, "modulate:a", 0.0, 1.0, 0.16, Tween.TRANS_QUAD, Tween.EASE_OUT)
	tween.start()


func close_or_collapse() -> void:
	if session.lobby_id == 0:
		leave_and_close()
	else:
		_begin_exit(false)


func leave_and_close() -> void:
	_begin_exit(true)


func _begin_exit(disconnect_room: bool) -> void:
	if _exiting or not visible or native_pending:
		return
	_exiting = true
	_disconnecting = disconnect_room
	$Dock/Return.hide()
	set_process_input(true)
	var tween := $RestoreTween
	tween.remove_all()
	$Dock/Beam.hide()
	var duration := POWER_OFF_TIME if disconnect_room else COLLAPSE_TIME
	if disconnect_room:
		session.prepare_departure()
		rect_pivot_offset = rect_size * 0.5
		tween.interpolate_method(self, "_power_off", 0.0, 1.0, duration, Tween.TRANS_LINEAR, Tween.EASE_IN)
	else:
		rect_pivot_offset = _dock_pivot()
		tween.interpolate_property(self, "rect_scale", rect_scale, Vector2.ONE * DOCK_SCALE, duration, Tween.TRANS_CUBIC, Tween.EASE_IN)
		tween.interpolate_property(self, "modulate:a", modulate.a, 0.0, duration, Tween.TRANS_QUAD, Tween.EASE_IN)
	tween.interpolate_deferred_callback(self, duration, "hide")
	tween.start()


func _power_off(progress: float) -> void:
	var flatten := clamp(progress / 0.46, 0.0, 1.0)
	var pinch := clamp((progress - 0.5) / 0.42, 0.0, 1.0)
	var width := 1.0 - 0.99 * pinch * pinch
	rect_scale = Vector2(width, max(0.003, 1.0 - flatten * flatten))
	modulate.a = 1.0 - flatten * flatten
	var beam := $Dock/Beam as ColorRect
	beam.rect_size = Vector2(rect_size.x * width, 28.0 - 18.0 * pinch)
	beam.rect_position = rect_position + (rect_size - beam.rect_size) * 0.5
	beam.modulate.a = clamp((progress - 0.26) / 0.18, 0.0, 1.0) * clamp((1.0 - progress) / 0.15, 0.0, 1.0)
	beam.visible = beam.modulate.a > 0.0


func _fit_member_rows(content_width: float) -> void:
	var rows := $Frame/Body/Layout/Members
	rows.resize_seats(content_width)
	rows.minimum_size_changed()
	$Frame/Body/Layout.minimum_size_changed()
	$Frame/Body.minimum_size_changed()
	$Frame.minimum_size_changed()


func set_member_notice(text: String) -> void:
	var label := $Frame/Body/Layout/MemberNotice
	label.text = text
	label.visible = not text.empty() and not in_arena


func _show_arena(enabled: bool) -> void:
	in_arena = enabled
	$Frame/Body/Layout/Arena.visible = enabled
	$Frame/Body/Layout/Arena.attach(active_wave if enabled else null)
	if enabled and is_inside_tree():
		var focus := get_focus_owner()
		if focus != null:
			focus.release_focus()
	if is_inside_tree():
		call_deferred("_recenter")


func _can_open_native() -> bool:
	if not OS.has_feature("editor") or not is_inside_tree() or native_pending or native_hidden or scan != null or not scan_error.empty():
		return false
	var debug := get_node_or_null("/root/DebugService")
	var progress := get_node_or_null("/root/ProgressData")
	return debug != null and debug.disable_saving and progress != null and progress.has_method("netp_start_wave") and session.can_open_checkpoints()


func _poll_native_resume() -> void:
	if get_parent().has_node("NetPotatoSetup"):
		return
	if get_node("/root/ProgressData").netp_run_active() or get_node("/root/ProgressData").netp_transition_active():
		native_return_pending = false
		if not native_hidden:
			native_hidden = true
			hide()
		return
	if get_parent().has_node("NetPotatoResume"):
		return
	if not native_return_pending:
		native_return_pending = true
		return
	if not get_node("/root/ProgressData").netp_end_isolation():
		return
	native_pending = false
	native_return_pending = false
	session.cancel_native_run()
	var reopen := native_hidden
	native_hidden = false
	$Frame/Body/Layout/Actions.show()
	refresh()
	if reopen:
		open_fullscreen()


func _recenter() -> void:
	if visible:
		yield(get_tree(), "idle_frame")
		fit_layout()


func on_viewport_size_changed() -> void:
	if visible:
		request_layout()


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func on_mode_selected(index: int) -> void:
	if index < 0 or index >= sessions.size() or scan != null or not scan_error.empty() or not session._idle_session():
		$Frame/Body/Layout/Mode.select(sessions.find(session))
		return
	var next_session: Node = sessions[index]
	if next_session == session or not next_session.update_manifest(session.local_manifest):
		$Frame/Body/Layout/Mode.select(sessions.find(session))
		return
	session.disconnect("session_error", self, "on_session_error")
	session.disconnect("peer_compatibility_changed", self, "on_peer_compatibility_changed")
	session = next_session
	session.connect("session_error", self, "on_session_error")
	session.connect("peer_compatibility_changed", self, "on_peer_compatibility_changed")
	$Frame/Body/Layout/HostLatency.bind_session(session)
	$BlockList.hide()
	$Frame/Body/Layout/Notice.text = ""
	refresh()

func on_create_pressed() -> void:
	$Frame/Body/Layout/Notice.text = "" if session.create_private_room() else I18n.text("NETP_CREATE_FAILED")
	if session.lan != null and session.is_room_owner():
		$Frame/Body/Layout/Notice.text = I18n.text("NETP_SEND_LAN_CODE")
	refresh()


func on_copy_invitation_pressed() -> void:
	var code: String = session.invitation_code()
	if code.empty():
		$Frame/Body/Layout/Notice.text = I18n.text("NETP_CODE_NOT_READY")
		return
	clipboard_api.clipboard = code
	if clipboard_api.clipboard != code:
		$Frame/Body/Layout/Notice.text = I18n.text("NETP_CLIPBOARD_FAILED")
		return
	copied_digest = code.sha256_text()
	$Frame/Body/Layout/Notice.text = I18n.text("NETP_CODE_COPIED")


func on_startup_manifest_ready(error: String) -> void:
	scan_error = error
	scan = null
	refresh()


func _clear_copied_invitation() -> void:
	if not copied_digest.empty() and clipboard_api.clipboard.sha256_text() == copied_digest:
		clipboard_api.clipboard = ""
	copied_digest = ""


func on_rotate_invitation_pressed() -> void:
	if session.rotate_invitation():
		_clear_copied_invitation()
		$Frame/Body/Layout/Notice.text = I18n.text("NETP_CODE_ROTATED")
	else:
		$Frame/Body/Layout/Notice.text = I18n.text("NETP_ROTATE_FAILED")
	refresh()


func on_join_invitation_pressed() -> void:
	var code: String = $Frame/Body/Layout/InvitationCode.text.strip_edges()
	var from_clipboard := code.empty()
	if from_clipboard:
		code = clipboard_api.clipboard.strip_edges()
	var reason := _join_code(code)
	$Frame/Body/Layout/InvitationCode.clear()
	$Frame/Body/Layout/Notice.text = I18n.resolve(reason)
	if reason.empty() and from_clipboard and clipboard_api.clipboard.strip_edges() == code:
		clipboard_api.clipboard = ""
	refresh()


func _join_code(code: String) -> String:
	if scan != null or not scan_error.empty() or not session._idle_session():
		return I18n.text("NETP_JOIN_BUSY")
	var invitation := InvitationCode.decode(code)
	if invitation.empty():
		return I18n.text("NETP_CODE_INVALID")
	var local: bool = invitation.transport == InvitationCode.LAN
	for index in range(sessions.size()):
		if (sessions[index].lan != null) == local:
			if sessions[index] != session:
				on_mode_selected(index)
				$Frame/Body/Layout/Mode.select(index)
			return session.join_invitation_code(code)
	return I18n.text("NETP_LAN_UNAVAILABLE" if local else "NETP_STEAM_LOGIN")


func on_practice_pressed() -> void:
	if not session.start_native_run():
		$Frame/Body/Layout/Notice.text = I18n.text("NETP_START_DENIED")
	refresh()


func on_native_run_requested(source: Node) -> void:
	if source != session or native_pending or get_parent() != get_tree().current_scene:
		return
	var setup: Node = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/native_setup.gd").new()
	setup.name = "NetPotatoSetup"
	var reason: String = setup.open(session, get_parent(), native_folder)
	if not reason.empty():
		setup.free()
		session.cancel_native_run()
		$Frame/Body/Layout/Notice.text = I18n.resolve(reason)
		return
	native_pending = true
	native_hidden = true
	hide()


func on_resume_pressed() -> void:
	$Frame/Body/Layout/Notice.text = "" if session.resume_practice(OS.get_ticks_msec()) else I18n.text("NETP_ROSTER_VERIFY")
	refresh()


func on_native_pressed(create: bool, reduced: bool = false) -> void:
	if not _can_open_native() or get_parent() != get_tree().current_scene:
		return
	var resume: Node = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/native_resume.gd").new()
	var slot := int($Frame/Body/Layout/Native/Slot.value)
	var reason: String = resume.open_slot(session, slot, create, native_folder, reduced)
	if not reason.empty():
		resume.free()
		$Frame/Body/Layout/Notice.text = I18n.resolve(reason)
		return
	native_pending = true
	$Frame/Footer/Close.disabled = true
	$Frame/Body/Layout/Actions.hide()
	$Frame/Body/Layout/Native.hide()
	$Frame/Body/Layout/Notice.text = I18n.text("NETP_CONFIRM_SLOT") % slot


func on_invite_pressed() -> void:
	if session.is_room_owner() and session.live == null and session.checkpoints == null:
		invitation_dialog.open(session, profiles)


func on_ready_pressed(row: Control) -> void:
	if _exiting or row.pressed_peer <= 0 or row.pressed_peer != row.peer_id:
		return
	var value: bool = true if row.peer_id != session.local_player_id() else not session.lobby_presence.ready(row.peer_id)
	row.pressed_peer = 0
	if session.set_lobby_ready(value, row.peer_id):
		refresh()


func on_moderate(row: Control, permanent: bool) -> void:
	if _exiting or not row.controls.visible or row.pressed_peer != row.peer_id or not session.is_room_owner():
		return
	row.pressed_peer = 0
	var notice := $Frame/Body/Layout/Notice
	if permanent:
		notice.text = I18n.text("NETP_BLOCKED_OK" if session.block_player(row.peer_id, row.nickname.text) else "NETP_BLOCK_FAILED")
	else:
		notice.text = I18n.text("NETP_KICKED_OK" if session.remove_player(row.peer_id) else "NETP_KICK_FAILED")
	refresh()


func on_block_list_pressed() -> void:
	if session.lan != null:
		return
	_refresh_block_list()
	var viewport := get_viewport_rect().size
	$BlockList.popup_centered(Vector2(min(viewport.x * 0.88, 900), min(viewport.y * 0.8, 680)))


func _refresh_block_list() -> void:
	var rows := $BlockList/Content/Scroll/Rows
	for child in rows.get_children():
		child.free()
	var hint := $BlockList/Content/Hint
	if not session.block_list.readable:
		hint.text = I18n.text("NETP_BLOCK_READ_FAILED")
		return
	var names: Dictionary = session.block_list.names
	hint.text = I18n.text("NETP_BLOCK_EMPTY" if names.empty() else "NETP_BLOCK_SCOPE")
	for key in names:
		var peer_id := int(key)
		var row := HBoxContainer.new()
		row.name = key
		row.add_constant_override("separation", 14)
		rows.add_child(row)
		var portrait := TextureRect.new()
		portrait.name = "Avatar"
		portrait.rect_min_size = Vector2(64, 64)
		portrait.expand = true
		portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		portrait.texture = profiles.avatar(peer_id)
		row.add_child(portrait)
		var details := VBoxContainer.new()
		details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(details)
		for value in [profiles.nickname(peer_id, names[key]), I18n.text("NETP_STEAM_ID") % key]:
			var label := Label.new()
			label.text = value
			label.clip_text = true
			label.hint_tooltip = value
			label.add_font_override("font", MEMBER_FONT)
			details.add_child(label)
		var remove := Button.new()
		remove.text = I18n.text("NETP_UNBLOCK")
		remove.add_font_override("font", MEMBER_FONT)
		remove.connect("pressed", self, "on_unblock", [peer_id])
		row.add_child(remove)


func on_unblock(peer_id: int) -> void:
	if session.unblock_player(peer_id):
		call_deferred("_refresh_block_list")
	else:
		$BlockList/Content/Hint.text = I18n.text("NETP_BLOCK_SAVE_FAILED")


func on_avatar_ready(peer_id: int) -> void:
	var portrait := $BlockList/Content/Scroll/Rows.get_node_or_null("%s/Avatar" % peer_id)
	if portrait != null:
		portrait.texture = profiles.avatars[peer_id]


func on_peer_compatibility_changed(_peer_id: int, accepted: bool, reasons: PoolStringArray) -> void:
	if not reasons.empty():
		var localized := PoolStringArray()
		for reason in reasons:
			localized.append(I18n.resolve(reason))
		$Frame/Body/Layout/Notice.text = I18n.text("NETP_COMPAT_FAILED") % localized.join("; ").substr(0, 300)
	elif accepted:
		$Frame/Body/Layout/Notice.text = I18n.text("NETP_VERIFIED")
	refresh()


func on_session_error(message: String) -> void:
	$Frame/Body/Layout/Notice.text = I18n.resolve(message)
	refresh()


func on_panel_hidden() -> void:
	invitation_dialog.hide()
	$BlockList.hide()
	$RestoreTween.remove_all()
	$Dock/Beam.hide()
	_exiting = false
	set_process_input(false)
	rect_scale = Vector2.ONE
	rect_pivot_offset = Vector2.ZERO
	modulate.a = 1.0
	if native_hidden or not is_instance_valid(session):
		return
	if not _disconnecting and (session.lobby_id > 0 or session.reconnecting_lan()):
		if active_wave != null:
			active_wave.movement = Vector2.ZERO
		$Dock/Return/Latency.bind_session(session)
		$Dock/Return.show()
		return
	queue_free()
