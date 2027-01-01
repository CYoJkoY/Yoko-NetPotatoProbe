extends "res://singletons/progress_data.gd"

var _netp_shop: WeakRef
var _netp_wave_transition := false
var _netp_arena: WeakRef
var _netp_saved_progress: Dictionary = {}
var _netp_saved_run: Dictionary = {}
var _netp_previous: WeakRef
var _netp_cancelling := false
var _netp_setup: WeakRef

const NETP_PROGRESS_FIELDS := [
	"data",
	"killed_enemies",
	"killed_by_enemies",
	"items_bought",
	"challenges_completed",
	"zones_unlocked",
	"characters_unlocked",
	"upgrades_unlocked",
	"consumables_unlocked",
	"weapons_unlocked",
	"items_unlocked",
	"systems_unlocked",
	"difficulties_unlocked",
	"active_update_data",
	"deactivated_update_data",
	"active_dlc_stats",
	"deactivated_dlc_stats",
	"saved_run_state",
	"last_saved_run_state"
]


func netp_begin_isolation(previous: Node) -> bool:
	if netp_progress_isolated() or netp_run_active():
		return false
	if not is_instance_valid(previous) or previous != get_tree().current_scene or previous.is_queued_for_deletion():
		return false
	for field in NETP_PROGRESS_FIELDS:
		var value = get(field)
		_netp_saved_progress[field] = value
		if value is Dictionary or value is Array:
			set(field, netp_copy_containers(value))
	for property in RunData.get_property_list():
		if int(property.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		var value = RunData.get(property.name)
		_netp_saved_run[property.name] = value
		if value is Dictionary or value is Array:
			RunData.set(property.name, netp_copy_containers(value))
	_netp_previous = weakref(previous)
	return true


func netp_setup_controller():
	return _netp_setup.get_ref() if _netp_setup != null else null


func netp_set_setup(controller: Node) -> void:
	_netp_setup = weakref(controller) if controller != null else null


func netp_setup_scene(path: String) -> bool:
	var controller = netp_setup_controller()
	if controller == null:
		return false
	controller.change_selection(path)
	return true


func netp_copy_containers(value):
	if value is Dictionary:
		var copy := {}
		for key in value:
			copy[key] = netp_copy_containers(value[key])
		return copy
	if value is Array:
		var copy := []
		for entry in value:
			copy.append(netp_copy_containers(entry))
		return copy
	return value


func netp_end_isolation() -> bool:
	if netp_run_active() or _netp_wave_transition:
		return false
	var previous = _netp_previous.get_ref() if _netp_previous != null else null
	if is_instance_valid(previous) and previous.has_node("NetPotatoResume"):
		return false
	if not netp_progress_isolated():
		return true
	for field in _netp_saved_progress:
		set(field, _netp_saved_progress[field])
	for field in _netp_saved_run:
		RunData.set(field, _netp_saved_run[field])
	_netp_saved_progress.clear()
	_netp_saved_run.clear()
	_netp_previous = null
	_netp_cancelling = false
	ItemService.init_unlocked_pool()
	return true


func netp_cancel_isolation() -> void:
	_netp_wave_transition = false
	if not netp_progress_isolated():
		return
	_netp_cancelling = true
	for reference in [_netp_arena, _netp_shop]:
		var view = reference.get_ref() if reference != null else null
		if is_instance_valid(view) and view.is_inside_tree():
			view.queue_free()
	var previous = _netp_previous.get_ref() if _netp_previous != null else null
	if is_instance_valid(previous) and previous.has_node("NetPotatoResume"):
		previous.get_node("NetPotatoResume").queue_free()


func _process(_delta: float) -> void:
	if not netp_progress_isolated():
		return
	var previous = _netp_previous.get_ref() if _netp_previous != null else null
	if not is_instance_valid(previous) or not previous.is_inside_tree() or previous.is_queued_for_deletion():
		netp_cancel_isolation()
	if _netp_cancelling:
		netp_end_isolation()


func netp_progress_isolated() -> bool:
	return not _netp_saved_progress.empty()


func netp_run_active() -> bool:
	var arena = _netp_arena.get_ref() if _netp_arena != null else null
	return (arena != null and arena.is_inside_tree()) or netp_shop_active()


func netp_transition_active() -> bool:
	return _netp_wave_transition


func netp_bind_arena(arena: Node) -> bool:
	if not netp_progress_isolated() or netp_run_active():
		return false
	if not is_instance_valid(arena) or arena != get_tree().current_scene or arena.filename != "res://main.tscn":
		return false
	_netp_arena = weakref(arena)
	return true


func netp_retire_arena(arena: Node, previous: WeakRef) -> void:
	var parent = previous.get_ref() if previous != null else null
	if is_instance_valid(parent) and parent.is_inside_tree():
		get_tree().set_current_scene(parent)
	get_tree().paused = false
	arena.connect("tree_exited", self, "netp_finish_retirement", [], CONNECT_ONESHOT | CONNECT_DEFERRED)
	arena.queue_free()


func netp_finish_retirement() -> void:
	_netp_arena = null
	RunData.wave_in_progress = false
	netp_end_isolation()


func netp_recover_wave(arena: Node, previous: WeakRef, session: Node) -> void:
	var parent = previous.get_ref() if previous != null else null
	if is_instance_valid(parent) and parent.is_inside_tree():
		get_tree().set_current_scene(parent)
	get_tree().paused = false
	arena.connect("tree_exited", self, "netp_begin_recovery", [previous, session], CONNECT_ONESHOT | CONNECT_DEFERRED)
	arena.queue_free()


func netp_begin_recovery(previous: WeakRef, session: Node) -> void:
	_netp_arena = null
	RunData.wave_in_progress = false
	var parent = previous.get_ref() if previous != null else null
	if not is_instance_valid(parent) or not parent.is_inside_tree() or not is_instance_valid(session) or session.checkpoints == null:
		netp_end_isolation()
		return
	session.checkpoints.cancel_transition()
	var coordinator: Node = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/native_resume.gd").new()
	if not coordinator.begin(session):
		coordinator.free()
		netp_cancel_isolation()


func netp_shop_active() -> bool:
	var shop = _netp_shop.get_ref() if _netp_shop != null else null
	return shop != null and shop.is_inside_tree()


func netp_can_edit_locks(player_index: int) -> bool:
	return not netp_shop_active() or _netp_shop.get_ref().netp_can_act(player_index)


func netp_bind_shop(shop: Control) -> bool:
	if netp_shop_active() or not is_instance_valid(shop) or shop.is_inside_tree() or shop.filename != "res://mods-unpacked/Yoko-NetPotatoProbe/ui/online_shop.tscn":
		return false
	_netp_shop = weakref(shop)
	return true


func netp_on_wave_ready(checkpoint: String, shop: Control, previous: WeakRef) -> void:
	if not netp_shop_active() or _netp_shop.get_ref() != shop or shop.netp_wave != checkpoint:
		return
	_netp_wave_transition = true
	shop.connect("tree_exited", self, "netp_start_wave", [shop.netp_session, shop.netp_exchange, previous, checkpoint], CONNECT_ONESHOT | CONNECT_DEFERRED)


func netp_start_wave(session: Node, exchange: Reference, previous: WeakRef, checkpoint: String) -> void:
	_netp_wave_transition = false
	if not is_instance_valid(session) or session.is_queued_for_deletion() or session.checkpoints != exchange or exchange.prepared_wave != checkpoint:
		return
	if netp_run_active() or exchange.enemy_stream != null:
		return
	if previous.get_ref() != get_tree().current_scene or not netp_progress_isolated():
		session.fail_wave(exchange, "NETP_ERR_RUN_CHANGED")
		return
	var binding = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/native_wave_binding.gd").new()
	var arena: Node = load("res://main.tscn").instance()
	if not binding.prepare(arena, session, checkpoint):
		binding.free()
		arena.free()
		session.fail_wave(exchange, "NETP_ERR_SAVE_MISSING")
		return
	get_tree().root.add_child(arena)
	if arena.is_queued_for_deletion() or not binding.active():
		session.fail_wave(exchange, "NETP_ERR_ENEMY_STREAM")


func save_run_state(shop_items := [], reroll_count := [], paid_reroll_count := [], initial_free_rerolls := [], free_rerolls := [], item_steals := []) -> void:
	if netp_run_active() or netp_progress_isolated():
		return
	.save_run_state(shop_items, reroll_count, paid_reroll_count, initial_free_rerolls, free_rerolls, item_steals)


func save() -> void:
	if netp_run_active() or netp_progress_isolated():
		return
	.save()


func reset_and_save_run_state(run_state: Dictionary) -> void:
	if not netp_run_active() and not netp_progress_isolated():
		.reset_and_save_run_state(run_state)
