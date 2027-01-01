extends "res://ui/menus/run/difficulty_selection/difficulty_selection.gd"


func _on_element_pressed(element: InventoryElement, inventory_player_index: int) -> void:
	var setup = ProgressData.netp_setup_controller() if ProgressData.has_method("netp_setup_controller") else null
	if setup == null:
		._on_element_pressed(element, inventory_player_index)
		return
	if difficulty_selected or element.is_special or not setup.accept_difficulty(int(element.item.value)):
		return


func netp_apply_difficulty_vote(value: int) -> void:
	var setup = ProgressData.netp_setup_controller()
	if setup == null or difficulty_selected:
		return
	var difficulty: DifficultyData
	for candidate in ItemService.difficulties:
		if int(candidate.value) == value:
			difficulty = candidate
			break
	if difficulty == null:
		setup.cancel("NETP_ERR_SELECTION_MOD")
		return
	difficulty_selected = true
	var character = RunData.get_player_character(0)
	var info = ProgressData.get_character_difficulty_info(character.my_id_hash, RunData.current_zone)
	info.difficulty_selected_value = difficulty.value
	RunData.current_difficulty = difficulty.value
	RunData.reset_elites_spawn()
	RunData.init_elites_spawn()
	RunData.init_events_nightmare()
	RunData.enabled_dlcs = ProgressData.available_dlc_ids.duplicate()
	RunData.active_update_data_ids = ProgressData.active_update_data.duplicate()
	RunData.active_dlc_stats = ProgressData.active_dlc_stats.duplicate()
	ItemService.init_unlocked_pool()
	for effect in difficulty.effects:
		effect.apply(0)
	var player_data = RunData.players_data[0]
	player_data.uses_ban = RunData.is_ban_mode_active
	player_data.remaining_ban_token = RunData.BAN_MAX_TOKEN
	RunData.init_bosses_spawn()
	RunData.current_run_accessibility_settings = ProgressData.settings.enemy_scaling.duplicate()
	ProgressData.load_status = LoadStatus.SAVE_OK
	ProgressData.increment_stat("run_started")
	ProgressData.data["chal_hourglass_quit_wave"] = false
	setup.finish_selection()
