extends "res://ui/menus/run/character_selection.gd"

var _netp_approved := false


func _on_selections_completed() -> void:
	var setup = ProgressData.netp_setup_controller() if ProgressData.has_method("netp_setup_controller") else null
	if setup == null or _netp_approved:
		._on_selections_completed()
		return
	if _player_characters.empty() or _player_characters[0] == null:
		return
	if ProgressData.settings.zone_is_random and _random_zone_index > 0:
		_setup_zone(_zone_selection_button.get_item_id(randi() % _random_zone_index))
	setup.submit_vote("character", {"character": _player_characters[0].resource_path, "zone": RunData.current_zone})


func netp_apply_character_vote(result: Dictionary) -> void:
	var character: CharacterData
	for candidate in ItemService.characters:
		if candidate.resource_path == result.character:
			character = candidate
			break
	var valid_zone := false
	for zone in ZoneService.zones:
		if zone.my_id == int(result.zone):
			valid_zone = true
	if character == null or not valid_zone:
		ProgressData.netp_setup_controller().cancel("NETP_ERR_SELECTION_MOD")
		return
	_player_characters[0] = character
	_setup_zone(int(result.zone))
	_netp_approved = true
	var random_zone: bool = ProgressData.settings.zone_is_random
	ProgressData.settings.zone_is_random = false
	_on_selections_completed()
	ProgressData.settings.zone_is_random = random_zone


func _go_back() -> void:
	if ProgressData.has_method("netp_setup_scene") and ProgressData.netp_setup_scene(MenuData.title_screen_scene):
		return
	._go_back()
