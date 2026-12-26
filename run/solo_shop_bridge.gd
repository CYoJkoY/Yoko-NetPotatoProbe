extends Reference

const Store = preload("checkpoint_store.gd")
const Vanilla = preload("vanilla_run_adapter.gd")


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func encode(state: Dictionary) -> Dictionary:
	if not Store.valid_solo(state) or not Vanilla.is_native_player(state.players_data[0]) or not Vanilla.is_native_background(state.get("current_background")):
		return {}
	if not state.get("challenges_completed_this_run") is Array or state.players_data[0].current_character == null or Store.boundary_phase(state).empty():
		return {}
	return load("res://singletons/progress_data_loader_v3.gd").new().serialize_run_state(state)


static func restore_local(store: Reference, checkpoint_id: String) -> Dictionary:
	var saved: Dictionary = store.load_local(checkpoint_id)
	if saved.empty() or Store.boundary_phase(saved).empty():
		return {}
	var result: Dictionary = load("res://singletons/progress_data_loader_v3.gd").new().deserialize_run_state(saved)
	if not Store.valid_solo(result) or result.players_data[0].current_character == null or result.current_background.name.to_lower() != saved.current_background:
		return {}
	var player: Reference = result.players_data[0]
	for key in ["items", "weapons"]:
		if player.get(key).size() != saved.players_data[0][key].size():
			return {}
	for key in ["shop_items", "locked_shop_items"]:
		if result[key][0].size() != saved[key][0].size():
			return {}
	for field in Store.SHOP_COUNTERS:
		if not result[field].empty():
			result[field] = [int(result[field][0]), 0, 0, 0]
	return result
