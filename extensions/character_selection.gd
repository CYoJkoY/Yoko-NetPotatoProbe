extends "res://ui/menus/run/character_selection.gd"

func _on_selections_completed() -> void:
	var setup = ProgressData.netp_setup_controller() if ProgressData.has_method("netp_setup_controller") else null
	if setup == null:
		._on_selections_completed()
		return
	if _player_characters.empty() or _player_characters[0] == null:
		return
	var selected = _player_characters[0]
	if selected is InventoryElement:
		selected = selected.item
	setup.submit_vote("character", {"character": netp_character_vote_path(selected)})
	_has_player_selected[0] = false


func netp_character_vote_path(character: CharacterData) -> String:
	for candidate in ItemService.characters:
		if candidate.my_id == character.my_id:
			return candidate.resource_path
	return ""


func netp_apply_character_vote(result: Dictionary) -> void:
	var character: CharacterData
	for candidate in ItemService.characters:
		if candidate.resource_path == result.character:
			character = candidate
			break
	if character == null:
		ProgressData.netp_setup_controller().cancel("NETP_ERR_SELECTION_MOD")
		return
	_player_characters[0] = character
	RunData.add_character(character, 0)
	ProgressData.settings.zone_is_random = false
	ProgressData.netp_setup_controller().open_map_vote(self)


func _go_back() -> void:
	if ProgressData.has_method("netp_setup_scene") and ProgressData.netp_setup_scene(MenuData.title_screen_scene):
		return
	._go_back()
