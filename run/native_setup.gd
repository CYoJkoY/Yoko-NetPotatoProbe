extends CanvasLayer

const I18n = preload("../translations/catalog.gd")

const Resume = preload("native_resume.gd")
const BallotUI = preload("../ui/native_ballot.gd")

var _session: Node
var _selection: Control
var _notice: AcceptDialog
var _launch_id := ""
var _opened := false
var _starting := false
var _folder := "user://Yoko-NetPotatoProbe/runs"
var _ballot: Control
var _voting_stage := ""
var _applied := {}
var _difficulty_ready := false
var _maps := []


func open(session: Node, previous: Node, folder: String = "user://Yoko-NetPotatoProbe/runs") -> String:
	if session.native_launch.empty() or not is_instance_valid(previous) or previous != RunData.get_tree().current_scene or not session.can_open_checkpoints():
		return "NETP_ROSTER_VERIFY"
	if not ProgressData.netp_begin_isolation(previous):
		return "NETP_ERR_PROGRESS_ISOLATE"
	_session = session
	_folder = folder
	_launch_id = session.native_launch.id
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


func _ready() -> void:
	get_viewport().connect("size_changed", self, "_viewport_resized")


func _viewport_resized() -> void:
	if not is_instance_valid(_selection):
		return
	_selection.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	_selection.rect_position = Vector2.ZERO
	_selection.rect_size = get_viewport().get_visible_rect().size
	_fit_native_selection()
	_fit_difficulty()


func _process(_delta: float) -> void:
	advance_setup()


func advance_setup() -> void:
	if not _opened or _starting:
		return
	if not is_instance_valid(_session) or _session.native_launch.get("id") != _launch_id or not _session.can_open_checkpoints():
		cancel("NETP_ERR_RUN_CHANGED")
		return
	_session.advance_native_ballots(OS.get_ticks_msec())
	if _voting_stage == "character" and _session.native_ballots.character.closed and not _applied.has("character"):
		var choice = _session.native_ballots.character.votes.get(str(_session.local_player_id()))
		if choice is Dictionary:
			_applied.character = true
			_selection.netp_apply_character_vote(choice)
	if not _voting_stage.empty():
		var result: Dictionary = _session.native_ballots[_voting_stage].result
		if not result.empty() and not _applied.has(_voting_stage):
			_applied[_voting_stage] = true
			if is_instance_valid(_ballot):
				_ballot.queue_free()
			if _voting_stage == "map":
				if not int(result.zone) in _maps:
					cancel("NETP_ERR_SELECTION_MOD")
					return
				var zone = ZoneService.get_zone_data(int(result.zone))
				if zone == null or zone.my_id != int(result.zone):
					cancel("NETP_ERR_SELECTION_MOD")
					return
				RunData.current_zone = int(result.zone)
				ProgressData.settings.zone_selected = RunData.current_zone
				RunData.reset_background()
				if RunData.some_player_has_weapon_slots():
					change_selection(MenuData.weapon_selection_scene)
				else:
					RunData.add_starting_items_and_weapons()
					change_selection(MenuData.difficulty_selection_scene)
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
	if path != MenuData.difficulty_selection_scene:
		_wrap_native_selection()
	if _voting_stage == "character":
		_selection._zone_selection_button.hide()
		_ballot = BallotUI.new()
		_selection.add_child(_ballot)
		_ballot.bind(_session, "character")
	elif _voting_stage == "difficulty":
		_ballot = BallotUI.new()
		var margin := _selection.get_node("MarginContainer")
		var layout := margin.get_node("VBoxContainer")
		margin.remove_child(layout)
		var scroll := ScrollContainer.new()
		scroll.name = "OnlineSelectionScroll"
		scroll.scroll_horizontal_enabled = false
		margin.add_child(scroll)
		scroll.add_child(layout)
		layout.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		layout.add_child(_ballot)
		_ballot.bind(_session, "difficulty")
		_selection.connect("resized", self, "_fit_difficulty")
		_fit_difficulty()
	_viewport_resized()


func _wrap_native_selection() -> void:
	var margin := _selection.get_node("MarginContainer")
	var layout := margin.get_node("VBoxContainer")
	margin.remove_child(layout)
	var scroll := ScrollContainer.new()
	scroll.name = "OnlineSelectionScroll"
	scroll.scroll_horizontal_enabled = false
	margin.add_child(scroll)
	scroll.add_child(layout)
	layout.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_selection.connect("resized", self, "_fit_native_selection")
	_fit_native_selection()


func _fit_native_selection() -> void:
	if not is_instance_valid(_selection) or _voting_stage in ["map", "difficulty"]:
		return
	var layout := _selection.get_node("MarginContainer/OnlineSelectionScroll/VBoxContainer")
	var available := max(320.0, get_viewport().get_visible_rect().size.x - 80.0)
	var title := layout.get_node_or_null("Title")
	if title != null:
		title.clip_text = true
	var inventories := layout.get_node("Inventories")
	inventories.rect_min_size.y = 180
	for inventory in _selection._get_inventories():
		var cell_width: float = inventory.element_size.x + inventory.get_constant("hseparation")
		inventory.columns = int(clamp(floor((available - 20) / max(1.0, cell_width)), 1, 17))
	if _voting_stage == "character":
		_selection._run_options_panel.hide()
		var right_panel: Control = _selection._panel1.find_node("right_panel", true, false)
		if right_panel != null:
			right_panel.rect_min_size.x = min(450.0, max(300.0, available - 304.0))
	else:
		_selection._character_panel.visible = available >= 1250


func _fit_difficulty() -> void:
	if not is_instance_valid(_selection) or _voting_stage != "difficulty":
		return
	var layout := _selection.get_node("MarginContainer/OnlineSelectionScroll/VBoxContainer")
	var width := get_viewport().get_visible_rect().size.x
	var compact := width < 1350
	_selection._character_panel.visible = not compact
	_selection._weapon_panel.visible = not compact
	var inventory_scroll := layout.get_node("ScrollContainer")
	inventory_scroll.rect_min_size.y = 160
	for inventory in _selection._get_inventories():
		var cell_width: float = inventory.element_size.x + inventory.get_constant("hseparation")
		inventory.columns = int(clamp(floor((width - 90) / max(1.0, cell_width)), 1, 15))
	var title := layout.get_node("TitleContainer/Title")
	title.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.align = Label.ALIGN_CENTER
	title.clip_text = true
	if compact:
		title.add_font_override("font", BallotUI.FONT)
	else:
		title.remove_font_override("font")


func open_map_vote(character_menu: Control) -> void:
	_maps.clear()
	for index in character_menu._zone_selection_button.get_item_count():
		if index == character_menu._random_zone_index or character_menu._zone_selection_button.is_item_disabled(index):
			continue
		var identity: int = character_menu._zone_selection_button.get_item_id(index)
		var zone = ZoneService.get_zone_data(identity)
		if zone != null and zone.my_id == identity and not identity in _maps:
			_maps.append(identity)
	if _maps.empty():
		cancel("NETP_ERR_SELECTION_MOD")
		return
	remove_child(_selection)
	_selection.queue_free()
	_selection = Control.new()
	add_child(_selection)
	_selection.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	_voting_stage = "map"
	_viewport_resized()
	_ballot = BallotUI.new()
	_selection.add_child(_ballot)
	_ballot.bind(_session, "map", _maps)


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
