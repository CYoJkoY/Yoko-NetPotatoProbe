extends Reference

const Store = preload("checkpoint_store.gd")
const Bridge = preload("solo_shop_bridge.gd")
const Vanilla = preload("vanilla_run_adapter.gd")
const NativeEnemyStream = preload("native_enemy_stream.gd")
const RemoteEnemies = preload("../ui/remote_enemies.gd")
const ONLINE_SHOP := "res://mods-unpacked/Yoko-NetPotatoProbe/ui/online_shop.tscn"


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func capture(progress: Object, shop_items: Array = [], reroll_count: Array = [], paid_reroll_count: Array = [], initial_free_rerolls: Array = [], free_rerolls: Array = [], item_steals: Array = []) -> Dictionary:
	var run_data: Object = Vanilla._get_autoload("RunData")
	return Vanilla.capture(progress, run_data, shop_items, reroll_count, paid_reroll_count, initial_free_rerolls, free_rerolls, item_steals)


static func encode_current(progress: Object, shop_items: Array = [], reroll_count: Array = [], paid_reroll_count: Array = [], initial_free_rerolls: Array = [], free_rerolls: Array = [], item_steals: Array = []) -> Dictionary:
	var state := capture(progress, shop_items, reroll_count, paid_reroll_count, initial_free_rerolls, free_rerolls, item_steals)
	return Bridge.encode(state) if not state.empty() else {}


static func restore(store: Reference, checkpoint_id: String) -> Dictionary:
	return Bridge.restore_local(store, checkpoint_id) if store != null else {}


static func save_wave_boundary(session: Node, sequence: int, barrier: String, shared_base: String) -> Dictionary:
	if _shop_active() or not is_instance_valid(session) or not session.can_use_run_checkpoints() or not Store.is_digest(barrier):
		return {}
	var encoded := encode_current(ProgressData)
	if encoded.empty():
		return {}
	attach_rules(session, encoded)
	return session.checkpoints.store.save_candidate(sequence, barrier, encoded, shared_base)


static func save_shop_boundary(session: Node, shop: Control, sequence: int, barrier: String, shared_base: String) -> Dictionary:
	if not Store.is_digest(barrier) or not is_instance_valid(session) or session.shop_barrier != null:
		return {}
	var encoded := capture_shop(session, shop)
	if encoded.empty():
		return {}
	return session.checkpoints.store.save_candidate(sequence, barrier, encoded, shared_base)


static func capture_shop(session: Node, shop: Control) -> Dictionary:
	if not is_instance_valid(session) or not session.can_use_run_checkpoints() or not is_instance_valid(shop):
		return {}
	if not RunData.shop_effects_checked:
		return {}
	if shop.filename == ONLINE_SHOP:
		if not shop.is_inside_tree() or not shop.netp_initialized or shop.netp_session != session or not shop.netp_connected():
			return {}
	elif _shop_active() or shop.filename != "res://ui/menus/shop/shop.tscn" or shop.is_inside_tree():
		return {}
	var encoded := encode_current(ProgressData, shop._shop_items, shop._reroll_count, shop._paid_reroll_count,
		shop._initial_free_rerolls, shop._free_rerolls, shop._item_steals)
	if encoded.empty() or Store.boundary_phase(encoded) != Store.SHOP:
		return {}
	attach_rules(session, encoded)
	return encoded


static func attach_rules(session: Node, state: Dictionary) -> void:
	if session.native_rules != null:
		var rules: Dictionary = session.native_rules.snapshot()
		rules.wave = state.current_wave
		rules.final_wave = state.nb_of_waves
		state["netp_rules"] = rules


static func restore_rules(session: Node, state: Dictionary) -> bool:
	if not state.has("netp_rules"):
		return true
	var rules := preload("native_run_rules.gd").new()
	if session.native_rules == null or not rules.configure(session.native_rules.context, session.native_rules.members) or not rules.accept(state.netp_rules):
		return false
	session.native_rules = rules
	return true


static func _shop_active() -> bool:
	return ProgressData.has_method("netp_shop_active") and ProgressData.netp_shop_active()


static func wave_blocker(player: Reference, locked: Array, wave: int, limit: int, endless: bool, zone_id: int) -> String:
	if not endless and (wave >= limit or wave >= ZoneService.get_zone_data(zone_id).waves_data.size()):
		return "NETP_ERR_LAST_WAVE"
	for key in [Keys.item_hourglass_hash, Keys.item_lifeform_scanner_hash, Keys.extra_elite_next_wave_chance_hash, Keys.effect_mixing_up_wave_hash]:
		if player.effects.get(key, 0) > 0:
			return "NETP_ERR_WAVE_ITEMS"
	if not locked.empty() and (player.effects.get(Keys.curse_locked_items_hash, 0) > 0 or player.curse_locked_shop_items_pity > 0):
		return "NETP_ERR_CURSED_LOCK"
	return ""


static func stage_next_wave(session: Node, shop: Control, now: int) -> bool:
	if not is_instance_valid(session) or not session.can_sync_shop():
		return false
	var barrier: Reference = session.shop_barrier
	if not barrier.confirmed or barrier.view.get_ref() != shop or not barrier.wave_id.empty():
		return false
	var store: Reference = barrier.exchange.store
	var state := restore(store, barrier.saved)
	if state.empty() or Store.boundary_phase(state) != Store.SHOP or not Vanilla.valid_native_state(state):
		return false
	if not wave_blocker(state.players_data[0], state.locked_shop_items[0], state.current_wave, state.nb_of_waves, state.is_endless_run, state.current_zone).empty():
		return false
	var snapshot: Dictionary = store.load_local(barrier.saved)
	if snapshot.empty():
		return false
	snapshot.current_wave = int(snapshot.current_wave) + 1
	if snapshot.has("netp_rules"):
		snapshot.netp_rules.wave = snapshot.current_wave
	snapshot.shop_items = [[], [], [], []]
	for field in Store.SHOP_COUNTERS:
		snapshot[field] = []
	var identity := JSON.print(["next_wave_v1", barrier.saved]).sha256_text()
	var candidate: Dictionary = store.save_candidate(barrier.sequence + 1, identity, snapshot, barrier.saved)
	if candidate.empty():
		return false
	var loaded := restore(store, candidate.id)
	if loaded.empty() or not Vanilla.valid_native_state(loaded) or Store.boundary_phase(loaded) != Store.WAVE:
		return false
	if loaded.current_wave != state.current_wave + 1 or loaded.current_zone != state.current_zone:
		return false
	barrier.begin_wave_check(candidate.id, loaded, now)
	return true


static func apply_prepared_wave(session: Node, shop: Control, checkpoint_id: String) -> bool:
	if not _shop_active() or not is_instance_valid(session) or not session.can_sync_shop() or not Vanilla.at_solo_boundary(RunData):
		return false
	var barrier: Reference = session.shop_barrier
	if not barrier.wave_confirmed or barrier.view.get_ref() != shop or shop.get_tree().paused or barrier.wave_id != checkpoint_id or barrier.exchange.prepared_wave != checkpoint_id:
		return false
	var state: Dictionary = barrier.wave_state
	if state.empty() or state.current_zone != RunData.current_zone or state.current_wave != RunData.get_next_wave():
		return false
	if not Vanilla.valid_native_state(state) or Store.boundary_phase(state) != Store.WAVE:
		return false
	if not restore_rules(session, state):
		return false
	barrier.wave_state = {}
	RunData.resume_from_state(state)
	return true


static func enemy_authority(session: Node) -> int:
	var members: Array = session.checkpoints.peers + [session.local_player_id()]
	return members.min()


static func can_start_wave(session: Node, checkpoint_id: String, now: int) -> bool:
	if _shop_active() or not is_instance_valid(session) or not session.can_use_run_checkpoints() or session.shop_barrier != null:
		return false
	var exchange: Reference = session.checkpoints
	if not exchange.everyone_prepared(checkpoint_id, now):
		return false
	if not Vanilla.at_solo_boundary(RunData) or RunData.get_tree().paused:
		return false
	var state: Dictionary = exchange.store.load_local(checkpoint_id)
	if state.empty() or state.is_endless_run != RunData.is_endless_run or Store.boundary_phase(state) != Store.WAVE or state.current_wave != RunData.current_wave or state.current_zone != RunData.current_zone or state.current_difficulty != RunData.current_difficulty:
		return false
	var zone = ZoneService.get_zone_data(RunData.current_zone)
	return zone != null and RunData.current_wave >= 1 and (RunData.is_endless_run or RunData.current_wave <= zone.waves_data.size())


static func open_enemy_stream(session: Node, checkpoint_id: String, now: int, spawner: Node = null) -> bool:
	if not can_start_wave(session, checkpoint_id, now):
		return false
	var exchange: Reference = session.checkpoints
	var local_id: int = session.local_player_id()
	var authority := enemy_authority(session)
	if (authority == local_id) != (spawner != null) or (spawner != null and not spawner is EntitySpawner):
		return false
	var stream := NativeEnemyStream.new()
	var zone = ZoneService.get_zone_data(RunData.current_zone)
	var catalog: Array = zone.endless_enemy_scenes.duplicate()
	catalog.append_array(zone.endless_nightmare_enemy_scenes)
	catalog.append_array(ZoneService.extra_enemy_scenes)
	for wave in zone.waves_data:
		for group in wave.groups_data:
			for unit in group.wave_units_data:
				if unit.type in [1, 4] and unit.unit_scene != null:
					catalog.append(unit.unit_scene)
	if not stream.configure(checkpoint_id, authority, zone.waves_data[min(RunData.current_wave, zone.waves_data.size()) - 1], spawner, now, catalog):
		return false
	stream.local_peer = local_id
	if spawner == null:
		stream.timeline.probe = session.peer_states[authority].probe
		var arena := RunData.get_tree().current_scene
		if not arena is Main:
			return false
		var entities: YSort = arena.get_node_or_null("Entities")
		if not is_instance_valid(entities) or not entities.is_inside_tree():
			return false
		var view := RemoteEnemies.new()
		view.name = "RemoteEnemies"
		if not view.netp_bind(stream):
			view.free()
			return false
		entities.add_child(view)
		view.connect("tree_exiting", session, "close_enemy_stream", [stream], Object.CONNECT_ONESHOT)
	exchange.finished_epoch = ""
	exchange.enemy_stream = stream
	return true


static func open_shared_shop(session: Node, now: int, parent: Node) -> Control:
	return _open_shop(session, now, parent, true)


static func open_finished_shop(session: Node, now: int, parent: Node, checkpoint: String) -> Control:
	if not is_instance_valid(session) or not session.can_use_run_checkpoints() or not Vanilla.at_solo_boundary(RunData):
		return null
	if session.checkpoints.finished_epoch.empty() or session.shared_checkpoint(now).get("id") != checkpoint or RunData.shop_effects_checked:
		return null
	var state: Dictionary = session.checkpoints.store.load_local(checkpoint)
	if state.empty() or Store.boundary_phase(state) != Store.WAVE or state.current_wave != RunData.current_wave or state.current_zone != RunData.current_zone or state.current_difficulty != RunData.current_difficulty:
		return null
	return _open_shop(session, now, parent, false)


static func _open_shop(session: Node, now: int, parent: Node, restoring: bool) -> Control:
	if not is_instance_valid(session) or not is_instance_valid(parent) or not parent.is_inside_tree() or not ProgressData.has_method("netp_shop_active"):
		return null
	if ProgressData.netp_shop_active() or RunData.resumed_from_state_in_shop or parent.get_tree().paused:
		return null
	var scene: PackedScene = load(ONLINE_SHOP)
	if scene == null or not scene.can_instance():
		return null
	var shop: Control = scene.instance()
	if not shop.has_method("netp_connected") or not ProgressData.netp_bind_shop(shop) or not session.bind_online_shop(shop, now):
		shop.free()
		return null
	var offers := restore_shared_shop(session, now) if restoring else {}
	if restoring and offers.empty():
		session.clear_online_shop(shop)
		shop.free()
		return null
	shop.netp_session = session
	shop.netp_exchange = session.checkpoints
	shop.netp_offers = offers
	if restoring:
		shop.netp_locks = RunData.locked_shop_items.duplicate(true)
	parent.add_child(shop)
	if not shop.is_inside_tree() or not shop.netp_initialized:
		session.clear_online_shop(shop)
		shop.free()
		return null
	return shop


static func restore_shared_shop(session: Node, now: int) -> Dictionary:
	if _shop_active() or not is_instance_valid(session) or not session.can_use_run_checkpoints():
		return {}
	var shared: Dictionary = session.shared_checkpoint(now)
	if shared.empty() or not Vanilla.at_solo_boundary(RunData, true):
		return {}
	var state := restore(session.checkpoints.store, shared.id)
	if state.empty() or Store.boundary_phase(state) != Store.SHOP or not state.shop_effects_checked or not Vanilla.valid_native_state(state):
		return {}
	if not restore_rules(session, state):
		return {}
	RunData.resume_from_state(state)
	var shop := {"shop_items": state.shop_items}
	for field in Store.SHOP_COUNTERS:
		shop[field] = state[field]
	return shop


static func restore_shared_boundary(session: Node, now: int) -> bool:
	if _shop_active() or not is_instance_valid(session) or not session.can_use_run_checkpoints():
		return false
	var shared: Dictionary = session.shared_checkpoint(now)
	if shared.empty():
		return false
	return restore_run_data(Vanilla._get_autoload("RunData"), session.checkpoints.store, shared.id)


static func _at_solo_boundary(run_data: Object, allow_empty: bool = false) -> bool:
	if run_data == null or run_data.play_mode != 0 or run_data.is_coop_run or run_data.is_streamplay_run or run_data.wave_in_progress:
		return false
	return run_data.players_data.size() == 1 or (allow_empty and run_data.players_data.empty())


static func restore_run_data(run_data: Object, store: Reference, checkpoint_id: String) -> bool:
	if _shop_active() or not Vanilla.at_solo_boundary(run_data, true) or not run_data.has_method("resume_from_state"):
		return false
	var state := restore(store, checkpoint_id)
	if state.empty() or Store.boundary_phase(state) != Store.WAVE or not Vanilla.valid_native_state(state):
		return false
	run_data.resume_from_state(state)
	return true


static func _valid_native_state(state: Dictionary) -> bool:
	return Vanilla.valid_native_state(state)
