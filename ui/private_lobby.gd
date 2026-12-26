extends PopupPanel

const PHASES := {
	"idle": "未连接 · 私人合作练习，不影响原版存档",
	"waiting": "正在等待指定房主的邀请",
	"creating": "正在创建私人房间",
	"checking": "收到邀请，正在入房前核对版本和 Mod 清单",
	"joining": "预检通过，正在加入 Steam 大厅",
	"cancelling": "正在取消上次请求，请等待 Steam 返回",
}
const ROUTES := {"unknown": "线路未知", "relay": "Steam 中继", "direct": "直连"}

var session: Node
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


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _notification(what: int) -> void:
	if what == MainLoop.NOTIFICATION_WM_FOCUS_OUT and is_inside_tree():
		on_key_visibility(false)


func _process(_delta: float) -> void:
	if native_pending or native_hidden:
		_poll_native_resume()
		return
	if visible and scan != null and scan.advance():
		scan_error = scan.error
		if scan_error.empty() and not session.update_manifest(scan.manifest):
			scan_error = "上次请求尚未结束，请稍后重新打开面板。"
		scan = null
		refresh()
	if visible and session != null and OS.get_ticks_msec() >= refresh_after:
		refresh()
	if visible and in_arena:
		$Padding/Layout/Phase.text = $Padding/Layout/Arena.hud(OS.get_ticks_msec())


func _exit_tree() -> void:
	if is_instance_valid(session) and session.initialized:
		session.leave_room()
	var progress = get_node_or_null("/root/ProgressData")
	if progress != null and progress.has_method("netp_cancel_isolation"):
		progress.netp_cancel_isolation()


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func bind_session(lobby: Node, manifest_scan: Reference = null) -> void:
	session = lobby
	scan = manifest_scan
	session.connect("session_error", self, "on_session_error")
	session.connect("peer_compatibility_changed", self, "on_peer_compatibility_changed")
	refresh()


func refresh() -> void:
	refresh_after = OS.get_ticks_msec() + 500
	var state: Dictionary = session.room_status()
	if Engine.has_singleton("Steam"):
		var report: String = session.diagnostic_status(state)
		if report != last_report:
			print("NetPotatoProbe: ", report)
			last_report = report
	var layout := $Padding/Layout
	var idle: bool = state.phase == "idle" and scan == null and scan_error.empty()
	if active_wave != session.live:
		active_wave = session.live
		_show_arena(active_wave != null)
	layout.get_node("Heading").text = "合作练习  /  绿色光圈是你" if in_arena else "私人房间  /  连接测试"
	layout.get_node("Members").visible = not in_arena
	layout.get_node("Notice").visible = not in_arena
	layout.get_node("Actions/Practice").visible = active_wave != null or (state.owner and not state.members.empty())
	layout.get_node("Actions/Practice").disabled = session.is_resuming()
	layout.get_node("Actions/Resume").visible = active_wave == null and state.owner and not state.members.empty()
	layout.get_node("Actions/Resume").disabled = session.is_resuming()
	layout.get_node("Native").visible = _can_open_native()
	layout.get_node("Native/Reduced").visible = session.RosterRecovery.eligible(session.native_source, session.compatible_peers())
	layout.get_node("Actions/Practice").text = "房间管理" if in_arena else ("返回练习" if active_wave != null else "开始练习")
	layout.get_node("Identity").text = "我的 SteamID64：%s" % state.local_id
	layout.get_node("Actions/Create").visible = idle
	layout.get_node("Actions/Wait").visible = idle
	layout.get_node("Actions/Invite").visible = state.owner and not in_arena
	layout.get_node("Actions/Remove").visible = state.owner and not in_arena
	layout.get_node("Peer").visible = idle or (state.owner and not in_arena)
	layout.get_node("Key").visible = idle
	if not idle:
		layout.get_node("Key").clear()
	layout.get_node("OwnerKey").visible = state.owner and not in_arena
	if not state.owner or in_arena:
		on_key_visibility(false)
	if in_arena:
		var save_status: String = session.recovery.notice if session.recovery != null else ""
		if active_wave.team != active_wave.present:
			save_status = "缺员，暂停保存"
		layout.get_node("Identity").text = "主机 %s  ·  第 %d 任  ·  %s" % [active_wave.host, active_wave.epoch, save_status if not save_status.empty() else "自动射击"]
		layout.get_node("Phase").text = layout.get_node("Arena").hud(OS.get_ticks_msec())
		layout.get_node("Leave").text = "离开房间并关闭"
		return
	layout.get_node("Leave").text = "关闭" if idle else "取消并关闭"
	if scan != null or not scan_error.empty():
		layout.get_node("Phase").text = "正在检查 Mod 文件：%d / %d" % [scan.index, scan.manifest.mods.size()] if scan != null else scan_error
		layout.get_node("Members").text = ""
		return
	if state.phase != "lobby":
		layout.get_node("Phase").text = PHASES[state.phase]
		layout.get_node("Members").text = "房主：建房后私发密钥，等来宾准备好再邀请。\n来宾：填写房主 ID 和密钥，点击等待邀请。"
		return
	var lines := PoolStringArray()
	for member in state.members:
		var role := "房主" if member.owner else "成员"
		var result: String = "双向校验通过 · %s" % ROUTES[member.route] if member.ready else "未通过双向校验"
		if member.ready and member.timeout:
			result += " · 响应超时"
		elif member.ready and member.rtt_ms >= 0:
			result += " · %d ms" % member.rtt_ms
		lines.append("%s  %s   %s" % [role, member.id, result])
	var local_role := "房主" if state.owner else "成员"
	layout.get_node("Phase").text = "私人房间 · 你是%s · %d / %d" % [local_role, 1 + lines.size(), session.MAX_PLAYERS]
	if session.is_resuming():
		layout.get_node("Phase").text = "正在核对所有成员的本地进度…"
	layout.get_node("Members").text = "等待来宾加入" if lines.empty() else lines.join("\n")
	layout.get_node("Leave").text = "离开房间并关闭"


func _show_arena(enabled: bool) -> void:
	in_arena = enabled
	$Padding/Layout/Arena.visible = enabled
	$Padding/Layout/Arena.attach(active_wave if enabled else null)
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
	var reopen := native_hidden
	native_hidden = false
	$Padding/Layout/Actions.show()
	refresh()
	if reopen:
		popup_centered()


func _recenter() -> void:
	if visible:
		rect_size = Vector2.ZERO
		rect_position = (get_viewport_rect().size - rect_size) / 2.0


func peer_input() -> int:
	var raw: String = $Padding/Layout/Peer.text.strip_edges()
	if raw.length() != 17 or not raw.is_valid_integer() or str(int(raw)) != raw or int(raw) <= 0 or int(raw) == session.room_status().local_id:
		$Padding/Layout/Notice.text = "请输入对方的 17 位 SteamID64，不是昵称或好友代码。"
		return 0
	return int(raw)


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func on_create_pressed() -> void:
	$Padding/Layout/Notice.text = "" if session.create_private_room() else "暂时无法创建房间。"
	refresh()


func on_practice_pressed() -> void:
	if session.live != null:
		_show_arena(not in_arena)
	elif not session.start_practice():
		$Padding/Layout/Notice.text = "无法开始练习，请确认全员均已通过双向校验。"
	refresh()


func on_resume_pressed() -> void:
	$Padding/Layout/Notice.text = "" if session.resume_practice(OS.get_ticks_msec()) else "请原班成员全部通过校验后重试。"
	refresh()


func on_native_pressed(create: bool, reduced: bool = false) -> void:
	if not _can_open_native() or get_parent() != get_tree().current_scene:
		return
	var resume: Node = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/native_resume.gd").new()
	var slot := int($Padding/Layout/Native/Slot.value)
	var reason: String = resume.open_slot(session, slot, create, native_folder, reduced)
	if not reason.empty():
		resume.free()
		$Padding/Layout/Notice.text = reason
		return
	native_pending = true
	$Padding/Layout/Actions.hide()
	$Padding/Layout/Native.hide()
	$Padding/Layout/Notice.text = "正在核对共同进度，请所有队友选择存档槽 %d 并确认。" % slot


func on_key_visibility(reveal: bool) -> void:
	$Padding/Layout/OwnerKey/Value.text = session.owner_key() if reveal and not in_arena else ""


func on_wait_pressed() -> void:
	var peer_id := peer_input()
	if peer_id > 0:
		var key: String = $Padding/Layout/Key.text.strip_edges().to_lower()
		$Padding/Layout/Notice.text = "" if session.wait_for_invite(peer_id, key) else "请输入 32 位房间密钥（0–9、a–f）。"
		refresh()


func on_invite_pressed() -> void:
	var peer_id := peer_input()
	if peer_id > 0:
		$Padding/Layout/Notice.text = "邀请已提交，等待对方加入。" if session.invite_player(peer_id) else "无法发送邀请。"


func on_remove_pressed() -> void:
	var peer_id := peer_input()
	if peer_id > 0:
		$Padding/Layout/Notice.text = "已清退该成员。" if session.remove_player(peer_id) else "无法清退，请确认成员 ID 和房主权限。"
		refresh()


func on_peer_compatibility_changed(_peer_id: int, accepted: bool, reasons: PoolStringArray) -> void:
	if not reasons.empty():
		$Padding/Layout/Notice.text = "兼容检查失败：%s" % reasons.join("；").substr(0, 150)
	elif accepted:
		$Padding/Layout/Notice.text = "双向校验通过。全员就绪后，房主可开始一波练习。"
	refresh()


func on_session_error(message: String) -> void:
	$Padding/Layout/Notice.text = message
	refresh()


func on_panel_hidden() -> void:
	on_key_visibility(false)
	$Padding/Layout/Key.clear()
	if native_hidden:
		return
	session.leave_room()
	queue_free()
