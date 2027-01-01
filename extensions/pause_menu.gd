extends "res://ui/menus/ingame/pause_menu.gd"

var _netp_open := false
var _netp_input_frame := -1


func _input(event: InputEvent) -> void:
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
	var arena := get_parent().get_parent()
	for player in arena._players:
		player.set_physics_process(enabled)
