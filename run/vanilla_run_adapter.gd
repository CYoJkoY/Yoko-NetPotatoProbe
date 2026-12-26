extends Reference

const Store = preload("checkpoint_store.gd")


# ══════════════════════════════════════════ Native Brotato boundary ══════════════════════════════════════════ #

static func at_solo_boundary(run_data: Object, allow_empty: bool = false) -> bool:
	if run_data == null or not _has_native_solo_fields(run_data):
		return false
	if run_data.play_mode != 0 or run_data.is_coop_run or run_data.is_streamplay_run or run_data.wave_in_progress:
		return false
	return run_data.players_data.size() == 1 or (allow_empty and run_data.players_data.empty())


static func capture(progress: Object, run_data: Object, shop_items: Array = [], reroll_count: Array = [], paid_reroll_count: Array = [], initial_free_rerolls: Array = [], free_rerolls: Array = [], item_steals: Array = []) -> Dictionary:
	if progress == null or run_data == null or not at_solo_boundary(run_data) or not progress.has_method("get_run_state"):
		return {}
	var state = progress.get_run_state(shop_items, reroll_count, paid_reroll_count, initial_free_rerolls, free_rerolls, item_steals)
	if not state is Dictionary or not valid_native_state(state):
		return {}
	return state.duplicate(true)


static func serialize(state: Dictionary) -> Dictionary:
	if not valid_native_state(state):
		return {}
	var serialized: Dictionary = load("res://singletons/progress_data_loader_v3.gd").new().serialize_run_state(state)
	return serialized if serialized is Dictionary and valid_serialized_state(serialized) else {}


static func deserialize(state: Dictionary) -> Dictionary:
	if not valid_serialized_state(state):
		return {}
	var parsed = JSON.parse(JSON.print(state)).result
	var native: Dictionary = load("res://singletons/progress_data_loader_v3.gd").new().deserialize_run_state(parsed)
	return native if native is Dictionary and valid_native_state(native) else {}


static func restore(run_data: Object, serialized_state: Dictionary) -> bool:
	if run_data == null or not run_data.has_method("resume_from_state") or not at_solo_boundary(run_data, true):
		return false
	var native := deserialize(serialized_state)
	if native.empty():
		return false
	run_data.resume_from_state(native)
	return true


static func valid_native_state(state: Dictionary) -> bool:
	if not Store.valid_solo(state) or not is_native_player(state.players_data[0]) or not is_native_background(state.get("current_background")):
		return false
	if not Store.valid_run_fields(state) or not _has_non_null_field(state.players_data[0], "current_character"):
		return false
	var zone_service: Object = _get_autoload("ZoneService")
	if zone_service == null:
		return false
	for zone in zone_service.zones:
		if zone.my_id == state.current_zone:
			return true
	return false


static func valid_serialized_state(state: Dictionary) -> bool:
	if not state is Dictionary or not Store.valid_solo(state) or not Store.valid_run_fields(state):
		return false
	if not state.players_data[0] is Dictionary or not state.get("current_background") is String or state.current_background.empty():
		return false
	return state.players_data[0].get("current_character", "") is String and not state.players_data[0].current_character.empty()


static func _has_native_solo_fields(run_data: Object) -> bool:
	for field in ["play_mode", "is_coop_run", "is_streamplay_run", "wave_in_progress", "players_data"]:
		if not field in run_data:
			return false
	return true


static func is_native_script_object(value: Object, script_path: String) -> bool:
	if value == null or not value.has_method("get_script"):
		return false
	var script: Script = value.get_script()
	return script != null and script.resource_path == script_path


static func is_native_player(value: Object) -> bool:
	return value != null and value.has_method("serialize") and value.has_method("get_list_of_items_that_can_get_mutated") and "current_character" in value and "weapons" in value and "items" in value


static func is_native_background(value: Object) -> bool:
	return value != null and value.has_method("get_zone_consumable_sprite") and "name" in value and not value.name.empty()


static func _has_non_null_field(value: Object, field: String) -> bool:
	return value != null and field in value and value.get(field) != null


static func _get_autoload(autoload_name: String) -> Object:
	var main_loop = Engine.get_main_loop()
	if main_loop == null or not main_loop.has_method("get_root"):
		return null
	var root = main_loop.get_root()
	return root.get_node_or_null(autoload_name) if root != null and root.has_method("get_node_or_null") else null
