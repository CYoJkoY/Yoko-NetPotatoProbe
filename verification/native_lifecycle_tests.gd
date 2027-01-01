extends "native_wave_tests.gd"

var reward_wait_passed := false
var authority_loss_passed := false
var endgame_shop_passed := false

class BoundaryStore:
	extends "../run/checkpoint_store.gd"
	var slots := []

	func candidates() -> Array:
		var result := []
		for snapshot in slots:
			result.append(_summary(snapshot))
		return result

	func load_local(checkpoint_id: String) -> Dictionary:
		for snapshot in slots:
			if _summary(snapshot).id == checkpoint_id:
				return snapshot.state.duplicate(true)
		return {}

	func save_candidate(sequence: int, barrier: String, state: Dictionary, _shared_base: String) -> Dictionary:
		var snapshot := {"sequence": sequence, "barrier": barrier, "state": JSON.parse(JSON.print(state)).result}
		var summary := _summary(snapshot)
		for stored in slots:
			if _summary(stored).id == summary.id:
				return summary
		slots.push_front(snapshot)
		if slots.size() > 2:
			slots.pop_back()
		return summary

func run_tests() -> void:
	if not get_root().get_node("ProgressData").has_method("netp_begin_isolation"):
		printerr("NetPotatoProbe: lifecycle tests require the Mod Loader")
		quit(1)
		return
	create_timer(100.0).connect("timeout", self, "quit", [1])
	get_root().get_node("DebugService").disable_saving = true
	get_root().get_node("DebugService").invulnerable = true
	var previous := Node.new()
	get_root().add_child(previous)
	set_current_scene(previous)
	yield(self, "idle_frame")
	manifest = SessionTests.new().sample_manifest()
	var adapter: Script = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/solo_run_adapter.gd")
	var progress := get_root().get_node("ProgressData")
	var run := get_root().get_node("RunData")
	var original := JSON.print(progress.saved_run_state)
	for scenario in [[19, false, true, "lost"], [20, false, true, "lost"], [21, true, true, "won"], [20, false, false, "won"]]:
		initialize_run(run)
		run.current_wave = scenario[0]
		run.is_endless_run = scenario[1]
		var host := make_session(HOST, GUEST)
		host.steam.members = [HOST]
		host.checkpoints.peers.clear()
		host.peer_states.erase(GUEST)
		assert(progress.netp_begin_isolation(previous))
		var store := MemoryStore.new()
		assert(store.configure(run_id, str(HOST), [str(HOST), str(GUEST)], manifest))
		store.state = JSON.parse(JSON.print(adapter.encode_current(progress))).result
		assert(not store.state.empty())
		host.checkpoints.store = store
		host.checkpoints.prepared_wave = store.identity
		assert(host.query_checkpoints(OS.get_ticks_msec()))
		var arena: Node = load("res://main.tscn").instance()
		var binding: Node = load(BINDING).new()
		assert(binding.prepare(arena, host, store.identity))
		get_root().add_child(arena)
		yield(self, "idle_frame")
		yield(self, "idle_frame")
		yield(self, "idle_frame")
		assert(arena._players.size() == 1)
		host._poll_enemies(OS.get_ticks_msec())
		arena._players[0].dead = scenario[2]
		run.all_last_wave_bosses_killed = not scenario[2]
		binding.netp_finish_authority()
		assert(host.native_rules.outcome == scenario[3])
		for frame in range(8):
			yield(self, "idle_frame")
		assert(not is_instance_valid(arena) and current_scene == previous)
		assert(host.checkpoints == null and host.native_source == null)
		assert(not progress.netp_progress_isolated() and not run.wave_in_progress)
		assert(JSON.print(progress.saved_run_state) == original)
		var results: Node = previous.get_child(previous.get_child_count() - 1)
		assert(results.summary.outcome == scenario[3] and results.summary.wave == scenario[0])
		assert(results.summary.totals[str(HOST)].deaths == int(scenario[2]))
		results._return_to_room()
		yield(self, "idle_frame")
		host.free()
	var waiting = _test_reward_wait(previous)
	if waiting is GDScriptFunctionState:
		yield(waiting, "completed")
	var migration = _test_authority_loss(previous)
	if migration is GDScriptFunctionState:
		yield(migration, "completed")
	var shop_flow = _test_endgame_shop(previous)
	if shop_flow is GDScriptFunctionState:
		yield(shop_flow, "completed")
	if not reward_wait_passed or not authority_loss_passed or not endgame_shop_passed:
		quit(1)
		return
	print("NetPotatoProbe: PASS real Main outcomes 19/20/21, final boss victory, results and native save isolation")
	quit(0)


func _test_endgame_shop(previous: Node) -> void:
	var progress := get_root().get_node("ProgressData")
	var run := get_root().get_node("RunData")
	var adapter: Script = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/solo_run_adapter.gd")
	for endless in [false, true]:
		initialize_run(run)
		run.current_wave = 19
		var host := make_session(HOST, GUEST)
		assert(progress.netp_begin_isolation(previous))
		var store := BoundaryStore.new()
		assert(store.configure(run_id, str(HOST), [str(HOST), str(GUEST)], manifest))
		host.checkpoints.store = store
		host._forget_peer(GUEST)
		host.steam.members.erase(GUEST)
		var rules: Reference = host.native_rules
		rules.wave = 19
		rules.final_wave = 20
		var wave: Dictionary = adapter.save_wave_boundary(host, 1, "wave19".sha256_text(), "")
		assert(not wave.empty())
		host.checkpoints.finished_epoch = "finished19".sha256_text()
		assert(host.query_checkpoints(OS.get_ticks_msec()))
		var shop: Control = adapter.open_finished_shop(host, OS.get_ticks_msec(), previous, wave.id)
		assert(shop != null and shop.netp_mode_panel != null)
		shop.connect("netp_wave_ready", progress, "netp_on_wave_ready", [shop, weakref(previous)], CONNECT_ONESHOT)
		shop._on_GoButton_pressed(0)
		assert(not shop.netp_ready)
		assert(host.vote_run_mode(endless))
		assert(rules.advance([HOST], OS.get_ticks_msec() + rules.REVIEW_MS))
		shop.netp_refresh_mode()
		assert(run.is_endless_run == endless and not shop.netp_mode_panel.visible)
		shop._on_GoButton_pressed(0)
		assert(shop.netp_ready)
		var deadline := OS.get_ticks_msec() + 10000
		while get_current_scene() == previous and OS.get_ticks_msec() < deadline:
			host.poll(OS.get_ticks_msec())
			yield(self, "idle_frame")
		var arena: Node = get_current_scene()
		print("NetPotatoProbe: wave19 transition scene=", arena.filename, " wave=", run.current_wave, " endless=", run.is_endless_run, " shop=", is_instance_valid(shop), " checkpoints=", host.checkpoints != null, " isolated=", progress.netp_progress_isolated())
		assert(arena.filename == "res://main.tscn" and run.current_wave == 20 and run.is_endless_run == endless)
		assert(host.checkpoints.enemy_stream != null)
		assert(host.native_rules.mode_decided and host.native_rules.endless == endless and host.native_rules.wave == 20)
		progress.netp_retire_arena(arena, weakref(previous))
		for frame in range(4):
			yield(self, "idle_frame")
		host.free()
	endgame_shop_passed = true
	print("NetPotatoProbe: PASS real wave19 shop blocks ready until vote, then loads native wave20 for normal and endless choices")


func _test_reward_wait(previous: Node) -> void:
	var progress := get_root().get_node("ProgressData")
	var run := get_root().get_node("RunData")
	var adapter: Script = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/solo_run_adapter.gd")
	initialize_run(run)
	var host := make_session(HOST, GUEST)
	var guest := make_session(GUEST, HOST)
	assert(progress.netp_begin_isolation(previous))
	for session in [host, guest]:
		var store := MemoryStore.new()
		assert(store.configure(run_id, str(session.local_player_id()), [str(HOST), str(GUEST)], manifest))
		store.state = JSON.parse(JSON.print(adapter.encode_current(progress))).result
		session.checkpoints.store = store
		session.checkpoints.prepared_wave = store.identity
	var now := OS.get_ticks_msec()
	assert(host.query_checkpoints(now))
	host.steam.deliver_to(guest.steam)
	guest._read_packets(now + 1)
	guest.steam.deliver_to(host.steam)
	host._read_packets(now + 2)
	var arena: Node = load("res://main.tscn").instance()
	var binding: Node = load(BINDING).new()
	assert(binding.prepare(arena, host, host.checkpoints.prepared_wave))
	get_root().add_child(arena)
	for frame in range(3):
		yield(self, "idle_frame")
	host._poll_enemies(OS.get_ticks_msec())
	var original_stream: Reference = host.checkpoints.enemy_stream
	host.steam.members.append(999)
	assert(host._checkpoint_roster_valid())
	host.steam.members.erase(999)
	var peer_state: Dictionary = host.peer_states[GUEST]
	host.steam.members.erase(GUEST)
	host._forget_peer(GUEST)
	assert(host.checkpoints.enemy_stream == original_stream and not host.native_handover_pending)
	assert(host._checkpoint_roster_valid() and not arena.is_queued_for_deletion())
	host.steam.members.append(GUEST)
	host.peer_states[GUEST] = peer_state
	host._compatible_dirty = true
	host.checkpoints.peers.append(GUEST)
	binding.netp_finish_authority()
	yield(self, "idle_frame")
	assert(original_stream.finishing())
	arena.get_node("EndWaveTimer").stop()
	binding.netp_process_rewards()
	assert(not run.wave_in_progress)
	if binding._deadline == 0:
		binding.netp_rewards_done()
	assert(binding._deadline > 0 and host.checkpoints.finished_epoch == binding._ending_epoch)
	binding.netp_poll_rewards(OS.get_ticks_msec() + 120000)
	yield(self, "idle_frame")
	assert(host.checkpoints.enemy_stream == null and not arena.is_queued_for_deletion())
	assert(host.native_rules.outcome.empty())
	progress.netp_retire_arena(arena, weakref(previous))
	for frame in range(4):
		yield(self, "idle_frame")
	assert(not progress.netp_progress_isolated())
	host.native_handover_pending = true
	host.complete_native_run()
	assert(not host.native_handover_pending)
	host.native_handover_pending = true
	host.leave_room()
	assert(not host.native_handover_pending)
	host.free()
	guest.free()
	reward_wait_passed = true
	print("NetPotatoProbe: PASS member departure preserves Main and finished combat survives a 120-second reward wait")


func _test_authority_loss(previous: Node) -> void:
	var progress := get_root().get_node("ProgressData")
	var run := get_root().get_node("RunData")
	var adapter: Script = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/solo_run_adapter.gd")
	initialize_run(run)
	var host := make_session(HOST, GUEST)
	var guest := make_session(GUEST, HOST)
	assert(progress.netp_begin_isolation(previous))
	for session in [host, guest]:
		var store := MemoryStore.new()
		assert(store.configure(run_id, str(session.local_player_id()), [str(HOST), str(GUEST)], manifest))
		store.state = JSON.parse(JSON.print(adapter.encode_current(progress))).result
		session.checkpoints.store = store
		session.checkpoints.prepared_wave = store.identity
	var now := OS.get_ticks_msec()
	assert(guest.query_checkpoints(now))
	guest.steam.deliver_to(host.steam)
	host._read_packets(now + 1)
	host.steam.deliver_to(guest.steam)
	guest._read_packets(now + 2)
	var arena: Node = load("res://main.tscn").instance()
	var binding: Node = load(BINDING).new()
	assert(binding.prepare(arena, guest, guest.checkpoints.prepared_wave))
	get_root().add_child(arena)
	for frame in range(3):
		yield(self, "idle_frame")
	assert(guest.checkpoints.enemy_stream.host == HOST)
	guest.steam.members.erase(HOST)
	guest.steam.owner_id = GUEST
	assert(guest._checkpoint_roster_valid())
	assert(guest.native_handover_pending)
	for frame in range(12):
		yield(self, "idle_frame")
	assert(not is_instance_valid(arena))
	assert(current_scene != null and current_scene.filename == "res://main.tscn" and current_scene != previous)
	assert(guest.checkpoints != null and guest.checkpoints.enemy_stream != null)
	assert(guest.checkpoints.enemy_stream.host == GUEST and not guest.native_handover_pending)
	assert(progress.netp_progress_isolated())
	var recovered: Node = current_scene
	guest.checkpoints.enemy_stream.disconnect("closed", recovered, "queue_free")
	guest.close_enemy_stream()
	progress.netp_retire_arena(recovered, weakref(previous))
	for frame in range(4):
		yield(self, "idle_frame")
	assert(not progress.netp_progress_isolated())
	host.free()
	guest.free()
	authority_loss_passed = true
	print("NetPotatoProbe: PASS authority loss restores the agreed local checkpoint in a new Main; not seamless migration")
