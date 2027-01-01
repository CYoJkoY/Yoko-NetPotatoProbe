extends Node

const Adapter = preload("solo_run_adapter.gd")
const PlayerStream = preload("native_player_stream.gd")
const MovementRecorder = preload("native_movement_recorder.gd")
const GhostView = preload("../ui/ghost_view.gd")
const RemotePlayers = preload("../ui/remote_players.gd")
const RemoteTarget = preload("../ui/remote_target.gd")
const EnemyTargets = preload("native_enemy_targets.gd")
const LatencyIndicator = preload("../ui/latency_indicator.gd")
const RunRules = preload("native_run_rules.gd")
const Results = preload("../ui/run_results.gd")

var _session: Node
var _checkpoint := ""
var _stream: Reference
var _previous: WeakRef
var _targets: Node
var _exchange: Reference
var _ending_epoch := ""
var _deadline := 0
var _retry := 0
var _next_team_check := 0
var _recovering := false


func _input(event: InputEvent) -> void:
	var arena := get_parent()
	if not is_instance_valid(arena) or arena != get_tree().current_scene or not ProgressData.netp_run_active():
		return
	var menu = arena._pause_menu
	if menu.codex_is_opened:
		return
	if not (Utils.is_maybe_action(event, "ui_cancel") or Utils.is_maybe_action(event, "ui_pause")):
		return
	menu.netp_handle_menu_input(event)
	get_tree().set_input_as_handled()


func prepare(arena: Node, session: Node, checkpoint: String) -> bool:
	if not ProgressData.has_method("netp_progress_isolated") or not ProgressData.netp_progress_isolated():
		return false
	if get_parent() != null or not arena is Main or arena.filename != "res://main.tscn" or arena.get_parent() != null:
		return false
	if not Adapter.can_start_wave(session, checkpoint, OS.get_ticks_msec()):
		return false
	var tree := RunData.get_tree()
	if tree.current_scene == null or tree.current_scene is Main or tree.current_scene.is_queued_for_deletion() or not _supported_wave():
		return false
	_previous = weakref(tree.current_scene)
	_session = session
	_exchange = session.checkpoints
	_checkpoint = checkpoint
	for timer in ["WaveTimer", "EndWaveTimer"]:
		arena.get_node(timer).disconnect("timeout", arena, "_on_" + timer + "_timeout")
	arena.connect("tree_entered", tree, "set_current_scene", [arena], CONNECT_ONESHOT)
	arena.connect("ready", self, "netp_isolate_defeat", [], CONNECT_ONESHOT)
	arena.add_child(self)
	return true


func _supported_wave() -> bool:
	var zone = ZoneService.get_zone_data(RunData.current_zone)
	return zone != null and RunData.current_wave >= 1 and (RunData.is_endless_run or RunData.current_wave <= min(RunData.nb_of_waves, zone.waves_data.size()))


func _ready() -> void:
	set_process(false)
	set_physics_process(false)
	var arena := get_parent()
	if arena != get_tree().current_scene or not _supported_wave() or not is_instance_valid(_session) or _session.checkpoints != _exchange or not _session.can_use_run_checkpoints():
		arena.queue_free()
		return
	arena.get_node("UI/PauseMenu").set_process_input(false)
	var spawner := arena.get_node("EntitySpawner")
	if _session.native_rules != null:
		_session.native_rules.wave = RunData.current_wave
		_session.native_rules.final_wave = RunData.nb_of_waves
	var authority: bool = Adapter.enemy_authority(_session) == _session.local_player_id()
	if not Adapter.open_enemy_stream(_session, _checkpoint, OS.get_ticks_msec(), spawner if authority else null):
		arena.queue_free()
		return
	_stream = _exchange.enemy_stream
	_session.native_handover_pending = false
	_session.connect("native_authority_lost", self, "netp_on_authority_lost")
	var overlay := CanvasLayer.new()
	overlay.name = "NetPotatoLatencyHUD"
	overlay.layer = 20
	add_child(overlay)
	var latency := LatencyIndicator.new()
	latency.compact = true
	latency.name = "HostLatency"
	latency.theme = load("res://resources/themes/base_theme.tres")
	latency.anchor_left = 1.0
	latency.anchor_right = 1.0
	latency.margin_left = -490
	latency.alignment = BoxContainer.ALIGN_END
	latency.margin_right = -24
	latency.margin_top = 24
	latency.margin_bottom = 56
	overlay.add_child(latency)
	latency.bind_session(_session)
	_stream.connect("closed", arena, "queue_free", [], CONNECT_ONESHOT)
	if ProgressData.has_method("netp_bind_arena"):
		if not ProgressData.netp_bind_arena(arena):
			arena.queue_free()
			return
		_stream.connect("wave_finished", self, "netp_finish_wave", [], CONNECT_ONESHOT)
		arena.get_node("EndWaveTimer").connect("timeout", self, "netp_process_rewards", [], CONNECT_ONESHOT)
		if authority:
			arena.get_node("WaveTimer").connect("timeout", self, "netp_finish_authority", [], CONNECT_ONESHOT)
	spawner.connect("players_spawned", self, "netp_bind_players", [], CONNECT_ONESHOT)
	var timer := arena.get_node("WaveTimer")
	var half_timer := timer.get_node("HalfWaveTimer")
	if authority:
		set_physics_process(true)
		_stream.wave_timer = timer
		_stream.bullet_source.container = arena.get_node("EnemyProjectiles")
		half_timer.connect("timeout", self, "netp_on_halfway", [], CONNECT_ONESHOT)
		_stream.connect("damage_requested", self, "netp_apply_hit")
		_stream.connect("damage_recorded", self, "netp_record_damage")
	else:
		half_timer.disconnect("timeout", arena, "_on_HalfWaveTimer_timeout")
		_stream.connect("wave_clock", self, "netp_on_wave_clock")
		_stream.connect("materials_received", self, "netp_drop_materials")
		_stream.connect("contact_confirmed", self, "netp_on_contact")
		_stream.connect("consumables_received", self, "netp_drop_consumable")
		arena.get_node("WaveManager").set_physics_process(false)
		spawner.set_physics_process(false)


func active() -> bool:
	return _stream != null and _stream.host > 0


func _valid_boundary() -> bool:
	return _valid_arena() and _session.can_use_run_checkpoints()


func _valid_arena() -> bool:
	return is_instance_valid(_session) and _session.checkpoints == _exchange and get_tree().current_scene == get_parent() and not get_parent().is_queued_for_deletion() and ProgressData.netp_progress_isolated()


func _valid_combat() -> bool:
	return active() and _valid_arena() and _exchange.enemy_stream == _stream and not get_parent()._cleaning_up


func _abort(reason: String) -> void:
	set_process(false)
	get_parent().queue_free()
	if is_instance_valid(_session):
		_session.fail_wave(_exchange, reason)


func _process(_delta: float) -> void:
	netp_poll_rewards(OS.get_ticks_msec())


func netp_poll_rewards(now: int) -> void:
	var previous = _previous.get_ref()
	if not _valid_boundary() or not is_instance_valid(previous) or not previous.is_inside_tree() or previous.is_queued_for_deletion():
		_abort("NETP_ERR_RUN_CHANGED")
		return
	if _deadline == 0:
		return
	if _exchange.ready(now):
		set_process(false)
		var shop := Adapter.open_finished_shop(_session, now, previous, _checkpoint)
		if shop == null:
			_abort("NETP_ERR_SHOP_LOAD")
			return
		shop.connect("netp_wave_ready", ProgressData, "netp_on_wave_ready", [shop, _previous], CONNECT_ONESHOT)
		get_parent().queue_free()
	elif now >= _retry:
		_retry = now + 1000
		_session.query_checkpoints(now, true)


func _physics_process(_delta: float) -> void:
	if _valid_combat() and _exchange.player_stream != null:
		var now := OS.get_ticks_msec()
		_stream.collect_contacts(now, _exchange.player_stream.poses)
		if now >= _next_team_check:
			_next_team_check = now + 250
			_record_deaths()
			if _stream.host == _session.local_player_id() and _team_dead():
				netp_finish_authority()


func netp_on_authority_lost() -> void:
	if _recovering or not _valid_arena():
		return
	_recovering = true
	set_process(false)
	set_physics_process(false)
	call_deferred("netp_recover_authority")


func netp_recover_authority() -> void:
	if not _valid_arena():
		return
	if _stream.is_connected("closed", get_parent(), "queue_free"):
		_stream.disconnect("closed", get_parent(), "queue_free")
	_session.close_enemy_stream()
	ProgressData.netp_recover_wave(get_parent(), _previous, _session)


func _record_deaths() -> void:
	if _session.native_rules == null or _stream.host != _session.local_player_id():
		return
	for peer in _exchange.player_stream.defeated:
		_session.native_rules.record_death(peer, RunData.current_wave)
	if get_parent()._players[0].dead:
		_session.native_rules.record_death(_session.local_player_id(), RunData.current_wave)


func _team_dead() -> bool:
	if not get_parent()._players[0].dead:
		return false
	for peer in _exchange.peers:
		if not _exchange.player_stream.defeated.has(peer):
			return false
	return true


func _exit_tree() -> void:
	if active() and is_instance_valid(_session):
		_stream.disconnect("closed", get_parent(), "queue_free")
		_session.close_enemy_stream(_stream)
	_stream = null
	if RunData.wave_timer == get_parent().get_node_or_null("WaveTimer") and RunData.wave_timer != null:
		RunData.wave_timer = null
		RunData._reset_per_wave_properties()
	var previous = _previous.get_ref() if _previous != null else null
	if is_instance_valid(previous) and previous.is_inside_tree() and get_tree().current_scene == get_parent():
		get_tree().set_current_scene(previous)


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func netp_finish_authority() -> void:
	if not active() or not is_instance_valid(_session) or _session.checkpoints != _exchange or not _session._checkpoint_roster_valid():
		_abort("NETP_ERR_RUN_CHANGED")
		return
	var now := OS.get_ticks_msec()
	var message: Dictionary = _stream.finish_message(now)
	if message.empty() or _session.native_rules == null:
		_abort("NETP_ERR_SETTLEMENT")
		return
	_record_deaths()
	var rules: Reference = _session.native_rules
	rules.wave = RunData.current_wave
	rules.outcome = RunRules.defeat_result(RunData.current_wave, RunData.nb_of_waves) if _team_dead() else RunRules.completed_result(RunData.current_wave, RunData.nb_of_waves, RunData.is_endless_run, RunData.all_last_wave_bosses_killed)
	rules.revision += 1
	message["run_summary"] = rules.snapshot()
	if not _session.finish_native_wave(message, now):
		_abort("NETP_ERR_SETTLEMENT")


func netp_finish_wave(epoch: String) -> void:
	var arena := get_parent()
	if not active() or not _ending_epoch.empty() or not is_instance_valid(_session) or _session.checkpoints != _exchange or not ProgressData.netp_progress_isolated() or arena != get_tree().current_scene or arena.is_queued_for_deletion():
		return
	if _session.native_rules == null or not _session.native_rules.accept(_stream.finish_summary):
		_abort("NETP_ERR_RUN_CHANGED")
		return
	_ending_epoch = epoch
	_stream.disconnect("closed", arena, "queue_free")
	_session.close_enemy_stream(_stream)
	_exchange.prepared_wave = ""
	if not _session.native_rules.outcome.empty():
		call_deferred("_show_results")
		return
	set_process(true)
	arena._pause_menu.enabled = false
	arena._pause_menu.set_process_input(false)
	arena.get_node("WaveManager").set_physics_process(false)
	arena.get_node("EntitySpawner").set_physics_process(false)
	yield(get_tree(), "idle_frame")
	if not _valid_boundary():
		_abort("NETP_ERR_RUN_CHANGED")
		return
	arena._on_WaveTimer_timeout()


func _show_results() -> void:
	var previous = _previous.get_ref()
	if not is_instance_valid(previous) or not is_instance_valid(_session):
		return
	var page := Results.new()
	page.summary = _session.native_rules.snapshot()
	page.session = _session
	_exchange.cancel_transition()
	_session.complete_native_run()
	ProgressData.netp_retire_arena(get_parent(), _previous)
	previous.call_deferred("add_child", page)


func netp_process_rewards() -> void:
	if _ending_epoch.empty() or not _valid_boundary() or not RunData.wave_in_progress:
		_abort("NETP_ERR_SETTLEMENT")
		return
	var arena := get_parent()
	InputService.set_gamepad_echo_processing(true)
	arena._wave_cleared_label.hide()
	arena._wave_timer_label.hide()
	RunData.on_wave_end()
	LinkedStats.reset()
	arena._clear_displayed_consumables_ui()
	if arena._upgrades_ui.show_options(arena._consumables_to_process, arena._upgrades_to_process):
		arena._upgrades_ui.connect("options_processed", self, "netp_rewards_done", [], CONNECT_ONESHOT)
	else:
		netp_rewards_done()


func netp_rewards_done() -> void:
	if not _valid_boundary() or _ending_epoch.empty() or RunData.wave_in_progress:
		_abort("NETP_ERR_SETTLEMENT")
		return
	get_parent()._upgrades_ui.hide()
	_exchange.invalidate_query()
	_exchange.finished_epoch = _ending_epoch
	_deadline = 1


func netp_isolate_defeat() -> void:
	var arena := get_parent()
	if not active() or arena._players.size() != 1 or not arena._players[0].is_connected("died", arena, "_on_player_died"):
		arena.queue_free()
		return
	var player: Node = arena._players[0]
	arena._camera.targets = [player]
	if _stream.host != _session.local_player_id():
		for weapon in player.current_weapons:
			weapon._range.collision_mask |= RemoteTarget.TARGET_LAYER
	player.disconnect("died", arena, "_on_player_died")
	player.connect("died", self, "netp_on_player_died")


func netp_on_player_died(player: Node2D, _args) -> void:
	get_parent()._players_ui[0].player_life_bar.hide()
	if _targets != null:
		_targets.netp_local_defeated(player)
	if _valid_combat() and _exchange.player_stream != null and not has_node("GhostView"):
		var ghost := GhostView.new()
		ghost.name = "GhostView"
		add_child(ghost)
		ghost.connect("revived", get_parent()._players_ui[0].player_life_bar, "show")
		if _targets != null:
			ghost.connect("revived", _targets, "netp_local_revived")
		ghost.start(player, _exchange.player_stream, get_parent()._camera, $NetPotatoLatencyHUD)


func netp_on_halfway() -> void:
	if _valid_combat():
		_stream.halfway = true


func netp_on_wave_clock(remaining_ms: int, crossed_halfway: bool) -> void:
	if not _valid_combat():
		return
	var arena := get_parent()
	var timer: Timer = arena._wave_timer
	var seconds := remaining_ms / 1000.0
	if seconds > 0.0 and abs(timer.time_left - seconds) > 0.15:
		var duration := timer.wait_time
		timer.start(seconds)
		timer.wait_time = duration
	if crossed_halfway:
		arena._on_HalfWaveTimer_timeout()


func netp_on_contact(damage: int) -> void:
	var arena := get_parent()
	if not _valid_combat() or arena._players.size() != 1:
		return
	var player: Node = arena._players[0]
	if not player.dead and not player._pending_die and not player._hurtbox.is_disabled() and player._invincibility_timer.is_stopped():
		player.take_damage(damage, TakeDamageArgs.new(RunData.DUMMY_PLAYER_INDEX))


func netp_apply_hit(enemy: Node, damage: int) -> void:
	if _valid_combat():
		enemy.take_damage(damage, TakeDamageArgs.new(RunData.DUMMY_PLAYER_INDEX))


func netp_record_damage(peer_id: int, amount: int) -> void:
	if _session.native_rules != null:
		_session.native_rules.add_damage(peer_id, amount)


func netp_drop_materials(position: Vector2, base_value: int, spread: int, guaranteed: bool) -> void:
	var arena := get_parent()
	if not active() or arena.is_queued_for_deletion() or arena != get_tree().current_scene or arena._cleaning_up:
		return
	var chance: float = 1.0 if RunData.current_wave < 5 else max(0.5, 1.0 - RunData.current_wave * 0.015)
	if arena._is_horde_wave:
		chance *= 0.65
	if not guaranteed and not Utils.get_chance_success(chance):
		return
	var value: float = arena.get_gold_value(EntityType.ENEMY, Utils.default_die_args, base_value)
	arena.spawn_gold(value, position, int(clamp((value - 1) * 25, spread, 200)))


func netp_drop_consumable(position: Vector2, consumable_id: int) -> void:
	var arena := get_parent()
	if not active() or arena.is_queued_for_deletion() or arena != get_tree().current_scene or arena._cleaning_up:
		return
	var data: ConsumableData = ItemService.get_element(ItemService.consumables, consumable_id)
	if data == null:
		_abort("NETP_ERR_UNKNOWN_RESOURCE")
		return
	data = data.duplicate()
	if RunData.current_background != null:
		data.icon = RunData.current_background.get_zone_consumable_sprite(data)
	arena.spawn_consumable(data, position, position)


func netp_bind_players(local_players: Array) -> void:
	if not active() or not is_instance_valid(_session):
		return
	var stream := PlayerStream.new()
	if local_players.size() != 1 or not stream.configure(_checkpoint, local_players[0], _session.checkpoints.peers):
		_session.close_enemy_stream(_stream)
		return
	_session.checkpoints.player_stream = stream
	stream.enable_movement(_session.local_player_id(), _stream.host, ZoneService.get_current_zone_rect(), local_players[0].should_collide_with_borders)
	var recorder := MovementRecorder.new()
	recorder.name = "NetPotatoMovementRecorder"
	recorder.stream = stream
	local_players[0].add_child(recorder)
	if _stream.host == _session.local_player_id():
		_targets = EnemyTargets.new()
		add_child(_targets)
		_targets.netp_bind(get_parent().get_node("EntitySpawner"), stream)
	var view := RemotePlayers.new()
	view.name = "RemotePlayers"
	view.netp_bind(stream)
	get_parent().get_node("Entities").add_child(view)
