extends CanvasLayer

const Resume = preload("native_resume.gd")
const TIMEOUT_MS := 180000

var _session: Node
var _selection: Control
var _notice: AcceptDialog
var _deadline := 0
var _launch_id := ""
var _opened := false
var _starting := false
var _folder := "user://Yoko-NetPotatoProbe/runs"


func open(session: Node, previous: Node, folder: String = "user://Yoko-NetPotatoProbe/runs") -> String:
	if session.native_launch.empty() or not is_instance_valid(previous) or previous != RunData.get_tree().current_scene or not session.can_open_checkpoints():
		return "当前无法开始原版联机对局，请确认所有队友都已通过兼容性检查。"
	if not ProgressData.netp_begin_isolation(previous):
		return "无法隔离原版存档，请先退出正在运行的对局。"
	_session = session
	_folder = folder
	_launch_id = session.native_launch.id
	_deadline = OS.get_ticks_msec() + TIMEOUT_MS
	layer = 80
	RunData.is_coop_run = false
	RunData.is_streamplay_run = false
	RunData.menu_selection_back = false
	RunData.play_mode = RunData.PlayMode.SOLO
	previous.add_child(self)
	ProgressData.netp_set_setup(self)
	_opened = true
	change_selection(MenuData.character_selection_scene)
	return ""


func _process(_delta: float) -> void:
	if not _opened or _starting:
		return
	if not is_instance_valid(_session) or _session.native_launch.get("id") != _launch_id or OS.get_ticks_msec() >= _deadline or not _session.can_open_checkpoints():
		cancel("联机选角已中断，请确认队友在线后重新开始。")


func _exit_tree() -> void:
	if _opened and ProgressData.netp_setup_controller() == self:
		ProgressData.netp_set_setup(null)
		ProgressData.netp_end_isolation()


func change_selection(path: String) -> void:
	if path == MenuData.title_screen_scene:
		cancel("")
		return
	if not path in [MenuData.character_selection_scene, MenuData.weapon_selection_scene, MenuData.difficulty_selection_scene]:
		cancel("其他 Mod 的自定义选角页面需要接入联机选角接口，已安全返回房间。")
		return
	if _selection != null:
		remove_child(_selection)
		_selection.queue_free()
	_selection = load(path).instance()
	add_child(_selection)
	_selection.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	var coop := _selection.find_node("CoopButton", true, false)
	if coop != null:
		coop.hide()


func accept_difficulty(difficulty: int) -> bool:
	if RunData.is_coop_run or RunData.is_endless_run or RunData.get_player_count() != 1:
		show_notice("在线联机使用每人一个角色的标准模式，请返回选角并选择单人标准对局。")
		return false
	if _session.is_room_owner():
		return true
	var launch: Dictionary = _session.native_launch
	if RunData.current_zone != launch.get("zone") or difficulty != launch.get("difficulty"):
		show_notice("请选择与房主相同的区域 %d 和难度 %d；角色和武器可以各自选择。" % [int(launch.get("zone", -1)) + 1, int(launch.get("difficulty", -1))])
		return false
	return true


func finish_selection() -> void:
	if _starting:
		return
	if _session.is_room_owner() and not _session.configure_native_run(RunData.current_zone, RunData.current_difficulty):
		cancel("无法发送房主的对局设置，请重新开始。")
		return
	_starting = true
	var resume := Resume.new()
	var reason := resume.open_slot(_session, 1, true, _folder, false, _launch_id)
	if not reason.empty():
		resume.free()
		_starting = false
		cancel(reason)
		return
	ProgressData.netp_set_setup(null)
	_opened = false
	queue_free()


func show_notice(message: String) -> void:
	if _notice == null:
		_notice = AcceptDialog.new()
		add_child(_notice)
	_notice.dialog_text = message
	_notice.popup_centered_minsize(Vector2(620, 160))


func cancel(reason: String) -> void:
	if not _opened:
		return
	_opened = false
	ProgressData.netp_set_setup(null)
	if is_instance_valid(_session):
		_session.cancel_native_run()
		if not reason.empty():
			_session.on_resume_failed(reason)
	ProgressData.netp_end_isolation()
	queue_free()
