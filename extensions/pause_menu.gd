extends "res://ui/menus/ingame/pause_menu.gd"

var _netp_open := false
var _netp_input_frame := -1
var _netp_movement := []


func _input(event: InputEvent) -> void:
	netp_handle_menu_input(event)


func netp_handle_menu_input(event: InputEvent) -> void:
	if not _netp_online() or _netp_input_frame == Engine.get_idle_frames():
		return
	if _netp_open and (Utils.is_player_cancel_released(event, 0) or Utils.is_player_pause_released(event, 0)):
		if not codex_is_opened:
			_netp_input_frame = Engine.get_idle_frames()
			manage_back()
			get_viewport().set_input_as_handled()


func pause(player_index: int) -> void:
	if not _netp_online():
		.pause(player_index)
		return
	if not enabled or _netp_open or _netp_input_frame == Engine.get_idle_frames():
		return
	_netp_input_frame = Engine.get_idle_frames()
	_netp_open = true
	.pause(player_index)
	get_tree().paused = false
	get_parent().get_parent()._skip_pause_check = true
	_set_local_input(false)


func unpause() -> void:
	if _netp_open:
		_netp_open = false
		_set_local_input(true)
		get_parent().get_parent()._skip_pause_check = true
	.unpause()


func _netp_online() -> bool:
	return ProgressData.has_method("netp_run_active") and ProgressData.netp_run_active() and get_parent().get_parent() == get_tree().current_scene


func _set_local_input(enabled: bool) -> void:
	if enabled:
		for saved in _netp_movement:
			var player: Node = saved.player.get_ref()
			if is_instance_valid(player) and not player.is_queued_for_deletion() and not player.dead and not player.cleaning_up:
				player._can_move = saved.can_move
		_netp_movement.clear()
		return
	if not _netp_movement.empty():
		return
	var arena := get_parent().get_parent()
	for player in arena._players:
		_netp_movement.append({"player": weakref(player), "can_move": player._can_move})
		player._can_move = false
		player._current_movement = Vector2.ZERO
