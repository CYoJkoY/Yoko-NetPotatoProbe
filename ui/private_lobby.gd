extends PopupPanel

const LatencyIndicator = preload("latency_indicator.gd")
const MemberRow = preload("member_row.gd")
const InvitationCode = preload("../session/invitation_code.gd")
const MEMBER_FONT = preload("res://resources/fonts/actual/base/font_26.tres")
var profiles := preload("steam_profiles.gd").new()
const DOCK_SCALE := 0.08
const COLLAPSE_TIME := 0.23
const POWER_OFF_TIME := 0.32

const PHASES := {
	"idle": "未连接 · 私人在线合作，不影响原版存档",
	"waiting": "正在等待指定房主的邀请",
	"creating": "正在创建私人房间",
	"discovering": "正在同一局域网内查找受邀房间…",
	"checking": "收到邀请，正在入房前核对版本和 Mod 清单",
	"joining": "预检通过，正在加入 Steam 大厅",
	"cancelling": "正在取消上次请求，请等待 Steam 返回",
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
const ROUTE_NAMES := {"auto": "自动择优", "lan": "局域网直连", "steam": "Steam P2P", "nat": "NAT 打洞"}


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
	call_deferred("fit_layout")


func _exit_tree() -> void:
	_clear_copied_invitation()
	if is_instance_valid(session) and session.initialized:
		session.leave_room()
	var progress = get_node_or_null("/root/ProgressData")
	if progress != null and progress.has_method("netp_cancel_isolation"):
		progress.netp_cancel_isolation()


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func bind_session(lobby: Node, manifest_scan: Reference = null, lan_lobby: Node = null, owner: Node = null, manifest_error := "") -> void:
	session = lobby
	sessions = [lobby]
	if lobby.lan == null:
		profiles.bind(lobby.steam)
		profiles.connect("avatar_ready", self, "on_avatar_ready", [], CONNECT_DEFERRED)
	var mode := $Frame/Body/Layout/Mode
	mode.clear()
	mode.add_item("LAN · 私人局域网" if lobby.lan != null else "Steam · 私人邀请")
	if is_instance_valid(lan_lobby) and lan_lobby != lobby and lan_lobby.initialized:
		sessions.append(lan_lobby)
		mode.add_item("LAN · 私人局域网")
	mode.select(0)
	var choice := $Frame/Body/Layout/RouteChoice
	choice.clear()
	for route in session.LinkRouter.PREFERENCES:
		choice.add_item("战斗线路 · " + ROUTE_NAMES[route])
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
	if _exiting:
		return
	refresh_after = OS.get_ticks_msec() + 500
	var state: Dictionary = session.room_status()
	$Frame/Footer/Leave.visible = state.phase == "lobby"
	$Frame/Footer/Close.disabled = native_pending
	$Frame/Footer/Close.text = "收起房间" if state.phase == "lobby" else ("关闭" if state.phase == "idle" else "取消并关闭")
	call_deferred("fit_layout")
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
	$Frame/Header/Heading.text = "在线合作" if in_arena else "私人房间"
	$Frame/Header/Intro.text = "绿色光圈是你的角色 · 个人视角" if in_arena else "在线合作 · 私人邀请与局域网"
	layout.get_node("RoomSection").visible = not in_arena
	layout.get_node("PlayersSection").visible = not in_arena
	layout.get_node("InviteSection").visible = not in_arena and (idle or state.owner)
	layout.get_node("RoomActionsSection").visible = not in_arena and (idle or state.owner or active_wave != null or session.lan == null)
	for section in ["Room", "Players", "Invite", "RoomActions"]:
		layout.get_node(section + "Divider").visible = layout.get_node(section + "Section").visible
	layout.get_node("Members").visible = not in_arena and state.phase == "lobby"
	layout.get_node("MemberNotice").visible = not in_arena and not layout.get_node("MemberNotice").text.empty()
	layout.get_node("Notice").visible = not in_arena and not layout.get_node("Notice").text.empty()
	layout.get_node("Actions/Practice").visible = active_wave != null or (state.owner and not state.members.empty())
	layout.get_node("Actions/Practice").disabled = not state.owner or not session.native_launch.empty() or not session.can_open_checkpoints()
	layout.get_node("Actions/Resume").visible = false
	layout.get_node("Actions/Resume").disabled = session.is_resuming()
	layout.get_node("Native").visible = _can_open_native()
	layout.get_node("Native/Reduced").visible = session.RosterRecovery.eligible(session.native_source, session.compatible_peers())
	layout.get_node("Actions/Practice").text = "开始对局" if session.native_launch.empty() else "等待队友选角"
	var identity_text: String = ("LAN · 本机身份 %s" % state.local_id) if session.lan != null else ("Steam · 我的 SteamID64 %s" % state.local_id)
	layout.get_node("Identity").text = identity_text
	layout.get_node("Actions/Create").visible = idle
	layout.get_node("Actions/JoinInvitation").visible = idle
	layout.get_node("Actions/JoinInvitation").text = "从剪贴板加入" if layout.get_node("InvitationCode").text.empty() else "使用口令加入"
	layout.get_node("InvitationCode").visible = idle
	layout.get_node("InvitationCode").placeholder_text = "可粘贴到此处，也可点“从剪贴板加入”"
	layout.get_node("OwnerKey/CopyInvitation").disabled = session.lan == null and session.invitation_code().empty()
	layout.get_node("Actions/Invite").visible = state.owner and not in_arena and session.lan == null
	layout.get_node("Actions/Blocked").visible = not in_arena and session.lan == null
	layout.get_node("Actions/Create").text = "创建 LAN 房间" if session.lan != null else "创建私人房间"
	layout.get_node("OwnerKey").visible = state.owner and not in_arena
	layout.get_node("OwnerKey/Rotate").disabled = not state.owner or not session.can_rotate_invitation()
	if in_arena:
		var save_status: String = session.recovery.notice if session.recovery != null else ""
		if active_wave.team != active_wave.present:
			save_status = "缺员，暂停保存"
		layout.get_node("Identity").text = "主机 %s  ·  第 %d 任  ·  %s" % [active_wave.host, active_wave.epoch, save_status if not save_status.empty() else "自动射击"]
		layout.get_node("Phase").text = layout.get_node("Arena").hud(OS.get_ticks_msec())
		return
	if scan != null or not scan_error.empty():
		layout.get_node("Phase").text = "正在加载启动时的 Mod 清单：%d / %d" % [scan.index, scan.manifest.mods.size()] if scan != null else scan_error
		set_member_notice("")
		return
	if state.phase != "lobby":
		layout.get_node("Phase").text = PHASES[state.phase]
		if session.reconnecting_lan():
			layout.get_node("Phase").text = "房主已离开，正在重连局域网房间…"
			set_member_notice("正在查找新房主并重新校验房间，无需再次输入口令。")
		elif session.lan != null:
			layout.get_node("Phase").text = "正在连接并校验 LAN 房间" if state.phase == "joining" else PHASES[state.phase]
			set_member_notice("局域网房主：建房并复制口令。\n来宾：粘贴口令即可自动查找同一局域网内的房主。")
		else:
			set_member_notice("混合房间选 Steam，纯局域网选 LAN。来宾直接粘贴口令加入。\n直连测速会与已验证成员交换网络地址，NAT 探测会访问外部 STUN 服务。")
		return
	var rows := layout.get_node("Members")
	layout.get_node("MemberNotice").text = ""
	layout.get_node("MemberNotice").hide()
	while rows.get_child_count() < session.MAX_PLAYERS:
		var seat := MemberRow.new()
		rows.add_child(seat)
		seat.configure(self, rows.get_child_count())
	var source: Reference = profiles if session.lan == null else null
	var local_seat := 0 if state.owner else 1
	rows.get_child(local_seat).show_player({"id": state.local_id, "owner": state.owner, "ready": true, "rtt_ms": 0, "quality": {}, "timeout": false}, true, false, source, "本机")
	if not state.owner:
		rows.get_child(0).show_empty(1)
	var index := local_seat + 1
	for member in state.members:
		var result: String = LatencyIndicator.ROUTES[member.route] if member.ready else "校验中"
		if member.ready and session.lan == null:
			if member.fallback or not session.link_error.empty():
				result += " · 回退 Steam"
		if member.ready and member.timeout:
			result += " · 超时重试"
		elif member.ready and member.rtt_ms < 0:
			result += " · 换线测速" if member.quality.switching else " · 测速中"
		var position := 0 if member.owner else index
		if position >= rows.get_child_count():
			continue
		var row := rows.get_child(position)
		row.show_player(member, false, state.owner, source, result)
		if member.ready and source != null:
			row.latency.hint_tooltip += "\n" + route_readings(member.links)
		if not member.owner:
			index += 1
	for remaining in range(index, rows.get_child_count()):
		rows.get_child(remaining).show_empty(remaining + 1)
	var local_role := "房主" if state.owner else "成员"
	layout.get_node("PlayersSection").text = "队伍席位    %d / %d" % [1 + state.members.size(), session.MAX_PLAYERS]
	layout.get_node("Phase").text = "私人房间 · 你是%s · %d / %d" % [local_role, 1 + state.members.size(), session.MAX_PLAYERS]
	if session.is_resuming():
		layout.get_node("Phase").text = "正在核对所有成员的本地进度…"
	if state.members.empty():
		set_member_notice("等待来宾加入")


func on_route_selected(index: int) -> void:
	if session.set_link_preference(session.LinkRouter.PREFERENCES[index]):
		refresh()


static func route_readings(paths: Array) -> String:
	var values := {"lan": "—", "steam": "—", "nat": "—"}
	for path in paths:
		if not path is Dictionary or not values.has(path.get("mode", "")):
			continue
		values[path.mode] = str(path.rtt_ms) if path.get("ready", false) and not path.get("timeout", false) and int(path.get("rtt_ms", -1)) >= 0 else "—"
	return "LAN %s  Steam %s  NAT %s ms" % [values.lan, values.steam, values.nat]


func fit_layout() -> void:
	if not visible:
		return
	fit_layout_for_size(get_viewport_rect().size)


func fit_layout_for_size(viewport_size: Vector2) -> void:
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
	var minimum_row_width := 262.0
	var columns := 4
	while columns > 1 and minimum_row_width * columns + rows.get_constant("hseparation") * (columns - 1) > content_width:
		columns -= 1
	rows.columns = columns
	var row_width: float = floor((content_width - rows.get_constant("hseparation") * (rows.columns - 1)) / rows.columns)
	for row in rows.get_children():
		row.rect_min_size = Vector2(max(0.0, row_width), row.rect_min_size.y)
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
	if get_node("/root/ProgressData").netp_run_active():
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
		call_deferred("fit_layout")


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
	$Frame/Body/Layout/Notice.text = "" if session.create_private_room() else "暂时无法创建房间。"
	if session.lan != null and session.is_room_owner():
		$Frame/Body/Layout/Notice.text = "请复制口令，私发给同一局域网内的玩家。"
	refresh()


func on_copy_invitation_pressed() -> void:
	var code: String = session.invitation_code()
	if code.empty():
		$Frame/Body/Layout/Notice.text = "房间尚未就绪，或局域网发现端口 UDP 27463 不可用。"
		return
	clipboard_api.clipboard = code
	if clipboard_api.clipboard != code:
		$Frame/Body/Layout/Notice.text = "剪贴板不可用，请稍后再试。"
		return
	copied_digest = code.sha256_text()
	$Frame/Body/Layout/Notice.text = "私人邀请口令已复制。口令是可转发的入房凭证，请只发送给受邀玩家。"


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
		$Frame/Body/Layout/Notice.text = "旧口令已作废。请重新复制私人邀请口令。"
	else:
		$Frame/Body/Layout/Notice.text = "未能更换口令。请确认只有你在房间内且未开局。"
	refresh()


func on_join_invitation_pressed() -> void:
	var code: String = $Frame/Body/Layout/InvitationCode.text.strip_edges()
	var from_clipboard := code.empty()
	if from_clipboard:
		code = clipboard_api.clipboard.strip_edges()
	var reason := _join_code(code)
	$Frame/Body/Layout/InvitationCode.clear()
	$Frame/Body/Layout/Notice.text = "" if reason.empty() else reason
	if reason.empty() and from_clipboard and clipboard_api.clipboard.strip_edges() == code:
		clipboard_api.clipboard = ""
	refresh()


func _join_code(code: String) -> String:
	if scan != null or not scan_error.empty() or not session._idle_session():
		return "请先完成 Mod 检查并退出当前房间。"
	var invitation := InvitationCode.decode(code)
	if invitation.empty():
		return "口令无效或已过期，请房主重新复制。"
	var local: bool = invitation.transport == InvitationCode.LAN
	for index in range(sessions.size()):
		if (sessions[index].lan != null) == local:
			if sessions[index] != session:
				on_mode_selected(index)
				$Frame/Body/Layout/Mode.select(index)
			return session.join_invitation_code(code)
	return "局域网功能不可用。" if local else "请登录 Steam 并重新启动游戏后加入。"


func on_practice_pressed() -> void:
	if not session.start_native_run():
		$Frame/Body/Layout/Notice.text = "仅房主可开始对局，请确认至少一位队友已经通过双向校验。"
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
		$Frame/Body/Layout/Notice.text = reason
		return
	native_pending = true
	native_hidden = true
	hide()


func on_resume_pressed() -> void:
	$Frame/Body/Layout/Notice.text = "" if session.resume_practice(OS.get_ticks_msec()) else "请原班成员全部通过校验后重试。"
	refresh()


func on_native_pressed(create: bool, reduced: bool = false) -> void:
	if not _can_open_native() or get_parent() != get_tree().current_scene:
		return
	var resume: Node = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/native_resume.gd").new()
	var slot := int($Frame/Body/Layout/Native/Slot.value)
	var reason: String = resume.open_slot(session, slot, create, native_folder, reduced)
	if not reason.empty():
		resume.free()
		$Frame/Body/Layout/Notice.text = reason
		return
	native_pending = true
	$Frame/Footer/Close.disabled = true
	$Frame/Body/Layout/Actions.hide()
	$Frame/Body/Layout/Native.hide()
	$Frame/Body/Layout/Notice.text = "正在核对共同进度，请所有队友选择存档槽 %d 并确认。" % slot


func on_invite_pressed() -> void:
	$Frame/Body/Layout/Notice.text = "请同时私发邀请口令，好友收到 Steam 邀请后用口令加入。" if session.open_friend_invites() else "Steam 好友邀请窗口不可用，请检查游戏内覆盖界面或私发邀请口令。"
	refresh()


func on_moderate(row: Control, permanent: bool) -> void:
	if _exiting or not row.controls.visible or row.pressed_peer != row.peer_id or not session.is_room_owner():
		return
	row.pressed_peer = 0
	var notice := $Frame/Body/Layout/Notice
	if permanent:
		notice.text = "已拉黑。你主持的 Steam 房间将拒绝该玩家。" if session.block_player(row.peer_id, row.nickname.text) else "拉黑失败，请检查成员状态和本地存储。"
	else:
		notice.text = "已清退该成员。" if session.remove_player(row.peer_id) else "无法清退，请确认成员和房主权限。"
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
		hint.text = "无法读取本账号的黑名单。"
		return
	var names: Dictionary = session.block_list.names
	hint.text = "本机当前 Steam 账号暂无拉黑记录。" if names.empty() else "仅在本机当前 Steam 账号下生效。解除拉黑不会撤销当前房间的清退。"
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
		for value in [profiles.nickname(peer_id, names[key]), "Steam ID  " + key]:
			var label := Label.new()
			label.text = value
			label.clip_text = true
			label.hint_tooltip = value
			label.add_font_override("font", MEMBER_FONT)
			details.add_child(label)
		var remove := Button.new()
		remove.text = "解除拉黑"
		remove.add_font_override("font", MEMBER_FONT)
		remove.connect("pressed", self, "on_unblock", [peer_id])
		row.add_child(remove)


func on_unblock(peer_id: int) -> void:
	if session.unblock_player(peer_id):
		call_deferred("_refresh_block_list")
	else:
		$BlockList/Content/Hint.text = "无法保存黑名单，请检查本地存储。"


func on_avatar_ready(peer_id: int) -> void:
	var portrait := $BlockList/Content/Scroll/Rows.get_node_or_null("%s/Avatar" % peer_id)
	if portrait != null:
		portrait.texture = profiles.avatars[peer_id]


func on_peer_compatibility_changed(_peer_id: int, accepted: bool, reasons: PoolStringArray) -> void:
	if not reasons.empty():
		$Frame/Body/Layout/Notice.text = "兼容检查失败：%s" % reasons.join("；").substr(0, 150)
	elif accepted:
		$Frame/Body/Layout/Notice.text = "双向校验通过。房主可开始对局，各自选择角色与武器。"
	refresh()


func on_session_error(message: String) -> void:
	$Frame/Body/Layout/Notice.text = message
	refresh()


func on_panel_hidden() -> void:
	$BlockList.hide()
	$RestoreTween.remove_all()
	$Dock/Beam.hide()
	_exiting = false
	set_process_input(false)
	rect_scale = Vector2.ONE
	rect_pivot_offset = Vector2.ZERO
	modulate.a = 1.0
	if native_hidden:
		return
	if not _disconnecting and (session.lobby_id > 0 or session.reconnecting_lan()):
		if active_wave != null:
			active_wave.movement = Vector2.ZERO
		$Dock/Return/Latency.bind_session(session)
		$Dock/Return.show()
		return
	queue_free()
