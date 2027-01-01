extends CanvasLayer

const I18n = preload("../translations/catalog.gd")

const Resume = preload("native_resume.gd")
const BallotUI = preload("../ui/native_ballot.gd")
const TIMEOUT_MS := 180000

var _session: Node
var _selection: Control
var _notice: AcceptDialog
var _deadline := 0
var _launch_id := ""
var _opened := false
var _starting := false
var _folder := "user://Yoko-NetPotatoProbe/runs"
var _ballot: Control
var _voting_stage := ""
var _applied := {}
var _difficulty_ready := false


func open(session: Node, previous: Node, folder: String = "user://Yoko-NetPotatoProbe/runs") -> String:
	if session.native_launch.empty() or not is_instance_valid(previous) or previous != RunData.get_tree().current_scene or not session.can_open_checkpoints():
		return "NETP_ROSTER_VERIFY"
	if not ProgressData.netp_begin_isolation(previous):
		return "NETP_ERR_PROGRESS_ISOLATE"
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
		cancel("NETP_ERR_RUN_CHANGED")
		return
	_session.advance_native_ballots(OS.get_ticks_msec())
	if not _voting_stage.empty():
		var result: Dictionary = _session.native_ballots[_voting_stage].result
		if not result.empty() and not _applied.has(_voting_stage):
			_applied[_voting_stage] = true
			if is_instance_valid(_ballot):
				_ballot.queue_free()
			if _voting_stage == "character":
				_selection.netp_apply_character_vote(result)
			else:
				_selection.netp_apply_difficulty_vote(int(result.difficulty))
	if _difficulty_ready and not _starting:
		finish_selection()


func _exit_tree() -> void:
	if _opened and ProgressData.netp_setup_controller() == self:
		ProgressData.netp_set_setup(null)
		ProgressData.netp_end_isolation()


func change_selection(path: String) -> void:
	if path == MenuData.title_screen_scene:
		cancel("")
		return
	if not path in [MenuData.character_selection_scene, MenuData.weapon_selection_scene, MenuData.difficulty_selection_scene]:
		cancel("NETP_ERR_SELECTION_MOD")
		return
	if _selection != null:
		remove_child(_selection)
		_selection.queue_free()
	_voting_stage = ""
	if path == MenuData.character_selection_scene:
		_voting_stage = "character"
	elif path == MenuData.difficulty_selection_scene:
		_voting_stage = "difficulty"
	_selection = load(path).instance()
	add_child(_selection)
	_selection.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	var coop := _selection.find_node("CoopButton", true, false)
	if coop != null:
		coop.hide()


func accept_difficulty(difficulty: int) -> bool:
	if RunData.is_coop_run or RunData.is_endless_run or RunData.get_player_count() != 1:
		show_notice("NETP_ERR_STANDARD_ONLY")
		return false
	submit_vote("difficulty", {"difficulty": difficulty})
	return false


func submit_vote(stage: String, choice: Dictionary) -> void:
	if _starting or stage != _voting_stage or _applied.has(stage):
		return
	_session.vote_native(stage, choice)
	if is_instance_valid(_ballot):
		_ballot.queue_free()
	_ballot = BallotUI.new()
	_selection.add_child(_ballot)
	_ballot.bind(_session, stage)


func finish_selection() -> void:
	if _starting:
		return
	_difficulty_ready = true
	if not _session.is_room_owner() and _session.native_launch.get("action") != "configure":
		return
	if _session.is_room_owner() and not _session.configure_native_run(RunData.current_zone, RunData.current_difficulty):
		cancel("NETP_ERR_LAUNCH_SEND")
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
	_notice.dialog_text = I18n.resolve(message)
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
