extends "res://singletons/progress_data.gd"

var _netp_shop: WeakRef
var _netp_arena: WeakRef


func netp_run_active() -> bool:
	var arena = _netp_arena.get_ref() if _netp_arena != null else null
	return (arena != null and arena.is_inside_tree()) or netp_shop_active()


func netp_bind_arena(arena: Node) -> bool:
	if not OS.has_feature("editor") or not DebugService.disable_saving or netp_run_active():
		return false
	if not is_instance_valid(arena) or arena != get_tree().current_scene or arena.filename != "res://main.tscn":
		return false
	_netp_arena = weakref(arena)
	return true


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
	shop.connect("tree_exited", self, "netp_start_wave", [shop.netp_session, shop.netp_exchange, previous, checkpoint], CONNECT_ONESHOT | CONNECT_DEFERRED)


func netp_start_wave(session: Node, exchange: Reference, previous: WeakRef, checkpoint: String) -> void:
	if not is_instance_valid(session) or session.is_queued_for_deletion() or session.checkpoints != exchange or exchange.prepared_wave != checkpoint:
		return
	if netp_run_active() or exchange.enemy_stream != null:
		return
	if previous.get_ref() != get_tree().current_scene or not OS.has_feature("editor") or not DebugService.disable_saving:
		session.fail_wave(exchange, "当前场景已变化，请重新核对共同进度。")
		return
	var binding = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/native_wave_binding.gd").new()
	var arena: Node = load("res://main.tscn").instance()
	if not binding.prepare(arena, session, checkpoint):
		binding.free()
		arena.free()
		session.fail_wave(exchange, "下一波检查点不匹配，请重新核对共同进度。")
		return
	get_tree().root.add_child(arena)
	if arena.is_queued_for_deletion() or not binding.active():
		session.fail_wave(exchange, "下一波同步初始化失败，请重新核对共同进度。")


func save_run_state(shop_items := [], reroll_count := [], paid_reroll_count := [], initial_free_rerolls := [], free_rerolls := [], item_steals := []) -> void:
	if netp_run_active():
		return
	.save_run_state(shop_items, reroll_count, paid_reroll_count, initial_free_rerolls, free_rerolls, item_steals)


func reset_and_save_run_state(run_state: Dictionary) -> void:
	if not netp_run_active():
		.reset_and_save_run_state(run_state)
