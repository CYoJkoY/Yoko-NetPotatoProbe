extends "native_wave_tests.gd"

const PISTOL := "res://weapons/ranged/pistol/1/pistol_data.tres"
const ALIEN := "res://entities/units/enemies/crash_zone/basic/baby_alien/baby_alien.tscn"
const PORT := 31928
const LOOPBACK := "127.0.0.1"

var channel := PacketPeerStream.new()
var host_side := false
var hit_count := 0
var confirmed := false
var death_seen := false
var bullet_confirmed := false
var contact_count := 0
var shop_test := false
var peer_done := false
var interrupt_shop := false
var ignore_receipt := false
var dropped_motion := false
var managed_packets := 0
var impaired := false
var binary_packets := 0
var impaired_drops := 0
var delayed_motion := []
var motion_number := 0
var long_reward_wait := false
var delayed_finish_test := false
var finish_delay_until := 0
var finish_drops := 0
var finish_ack_count := 0


func run_tests() -> void:
	get_root().get_node("CursorManager").set_process(false)
	var arguments := OS.get_cmdline_args()
	host_side = arguments.has("--netpotato-loopback-host")
	impaired = arguments.has("--netpotato-impaired-path")
	shop_test = arguments.has("--netpotato-shop-test")
	long_reward_wait = arguments.has("--netpotato-long-rewards")
	delayed_finish_test = arguments.has("--netpotato-delayed-finish")
	var resuming := arguments.has("--netpotato-resume-test")
	var reduced := arguments.has("--netpotato-reduced-test")
	assert(not reduced or (shop_test and not resuming))
	interrupt_shop = arguments.has("--netpotato-interrupt-shop")
	assert(not interrupt_shop or shop_test)
	if not OS.has_feature("editor") or Engine.has_singleton("Steam") or shop_test == arguments.has("--disable-mods") or host_side == arguments.has("--netpotato-loopback-guest") or (resuming and not shop_test):
		quit(1)
		return
	create_timer(60.0).connect("timeout", self, "quit", [1])
	var debug := get_root().get_node("DebugService")
	debug.disable_saving = true
	debug.invulnerable = false
	var previous := Node.new()
	get_root().add_child(previous)
	set_current_scene(previous)
	yield(self, "idle_frame")
	var progress := get_root().get_node("ProgressData")
	var original := JSON.print(progress.saved_run_state)
	var original_progress_data := JSON.print(progress.data)
	var run := get_root().get_node("RunData")
	if not shop_test:
		initialize_run(run)
		if not host_side:
			run.add_weapon(load(PISTOL), 0, true)
	manifest = SessionTests.new().sample_manifest()
	var local := HOST if host_side else GUEST
	var peer_id := GUEST if host_side else HOST
	if shop_test:
		assert(progress.has_method("netp_shop_active"))
		for argument in arguments:
			if argument.begins_with(FOLDER_ARG):
				var name: String = argument.substr(FOLDER_ARG.length())
				assert(name.begins_with(".tmp_") and name.ends_with("-checkpoints") and name.is_valid_filename())
				folder = "res://" + name
		assert(not folder.empty() and Directory.new().dir_exists(folder) == resuming)
	var session := make_session(local, peer_id)
	session.connect("session_error", self, "netp_duo_failed")
	var adapter: Script = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/solo_run_adapter.gd")
	if long_reward_wait or delayed_finish_test:
		var temporary_store = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/checkpoint_store.gd").new()
		if not temporary_store.configure("native-dev-v1:1".sha256_text(), str(local), [str(HOST), str(GUEST)], session.local_manifest, folder):
			quit(1)
			return
		for slot in range(2):
			if not netp_register_temporary(temporary_store._path(slot)) or not netp_register_temporary(temporary_store._path(slot) + ".pending"):
				return
	var identity: String
	if shop_test:
		session.checkpoints = null
	else:
		var store := MemoryStore.new()
		assert(store.configure(run_id, str(local), [str(HOST), str(GUEST)], manifest))
		store.state = adapter.encode_current(progress)
		assert(not store.state.empty())
		session.checkpoints.store = store
		identity = store.identity
		session.checkpoints.prepared_wave = identity
	var server := TCP_Server.new()
	var peer := StreamPeerTCP.new()
	if host_side:
		assert(server.listen(PORT, LOOPBACK) == OK)
		while not server.is_connection_available():
			yield(self, "idle_frame")
		peer = server.take_connection()
		server.stop()
	else:
		while peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			if peer.get_status() != StreamPeerTCP.STATUS_CONNECTING:
				peer = StreamPeerTCP.new()
				assert(peer.connect_to_host(LOOPBACK, PORT) == OK)
			yield(create_timer(0.1), "timeout")
	peer.set_no_delay(true)
	channel.stream_peer = peer
	var panel: PopupPanel
	var previous_store: Reference
	var prior_id := ""
	if shop_test:
		if reduced:
			initialize_run(run)
			run.add_weapon(load(PISTOL), 0, true)
			run.players_data[0].gold = 41 if host_side else 73
			prior_id = simulate_departure(session, adapter)
			previous_store = session.native_source.store
			run.players_data[0].gold = 0
		panel = load("res://mods-unpacked/Yoko-NetPotatoProbe/ui/private_lobby.tscn").instance()
		previous.add_child(panel)
		panel.native_folder = folder
		panel.bind_session(session)
		panel.popup_centered()
		var controls := panel.get_node("Frame/Body/Layout/Native")
		var button := controls.get_node("Reduced" if reduced else ("Resume" if resuming else "Start"))
		assert(button.is_visible_in_tree())
		netp_shop_event(controls.get_node("Start" if resuming else "Resume"), "pressed")
		assert(not panel.native_pending and not previous.has_node("NetPotatoResume"))
		assert(session.checkpoints.store.candidates().size() == (2 if resuming else 0))
		netp_shop_event(button, "pressed")
		assert(panel.native_pending and not controls.visible and previous.has_node("NetPotatoResume"))
		netp_shop_event(button, "pressed")
		assert(session.live == null and not session.is_resuming())
		if resuming and interrupt_shop:
			var recovered = yield(resume_interrupted_shop(session, peer_id, run, progress), "completed")
			assert(recovered == true)
		while current_scene == previous:
			exchange_packets(session, peer_id)
			yield(self, "idle_frame")
		assert(run.current_wave == (3 if resuming else 1) and run.wave_in_progress and progress.netp_run_active())
		get_root().get_node("ChallengeService").register_jungle_kill("netpotato-isolation-test")
		progress.save()
		assert(JSON.print(progress.data) == original_progress_data and JSON.print(progress.saved_run_state) == original)
		assert(current_scene._players.size() == 1 and current_scene._players_ui.size() == 1)
		assert(run.get_player_weapons(0).size() == 1)
		if reduced:
			assert(session.native_source == session.checkpoints and adapter.enemy_authority(session) == HOST)
			assert(run.get_player_gold(0) == (41 if host_side else 73))
			assert(session.checkpoints.store.context_id() != previous_store.context_id())
			assert(previous_store.load_local(prior_id).players_data[0].gold == run.get_player_gold(0))
			print("NetPotatoProbe: PASS 3-to-2 native recovery, new authority, personal gold and original slot")
	if resuming:
		var restored: String = session.checkpoints.prepared_wave
		var local_state: Dictionary = session.checkpoints.store.load_local(restored)
		assert(local_state.current_wave == 3 and run.get_player_gold(0) == local_state.players_data[0].gold)
		assert(session.checkpoints.enemy_stream.checkpoint == restored and session.checkpoints.player_stream.checkpoint == restored)
		print("NetPotatoProbe: resumed Main wave=3, local saved gold=", run.get_player_gold(0), ", shared wave=", restored)
		yield(finish_duo(session, peer_id, previous, progress, run, original, panel), "completed")
		assert(JSON.print(progress.data) == original_progress_data and not progress.netp_progress_isolated())
		peer.disconnect_from_host()
		print("NetPotatoProbe: PASS loopback restart ", "host" if host_side else "guest", "; not Steam")
		quit(0)
		return
	var arena: Node
	if shop_test:
		arena = current_scene
		run.players_data[0].gold = 80 if host_side else 120
		print("NetPotatoProbe: PASS native lobby start, first wave=", session.checkpoints.prepared_wave)
		for wave in [1, 2]:
			assert(run.current_wave == wave and run.wave_in_progress and current_scene == arena)
			var completed = yield(test_wave_shop(session, peer_id, arena, previous, run, progress), "completed")
			assert(completed == true and JSON.print(progress.saved_run_state) == original)
			arena = current_scene
		if interrupt_shop:
			assert(current_scene == previous and progress.netp_shop_active())
			var shop: Control = session.shop_barrier.view.get_ref()
			shop.queue_free()
			yield(self, "idle_frame")
			assert(not progress.netp_run_active() and session.shop_barrier == null)
			session.free()
			peer.disconnect_from_host()
			print("NetPotatoProbe: PASS interrupted shop ", "host" if host_side else "guest", "; not Steam")
			quit(0)
			return
		yield(finish_duo(session, peer_id, previous, progress, run, original, panel), "completed")
		assert(JSON.print(progress.data) == original_progress_data and not progress.netp_progress_isolated())
		peer.disconnect_from_host()
		print("NetPotatoProbe: PASS loopback shop ", "host" if host_side else "guest", "; not Steam")
		quit(0)
		return
	assert(session.query_checkpoints(OS.get_ticks_msec()))
	while not session.checkpoints.everyone_prepared(identity, OS.get_ticks_msec()):
		exchange_packets(session, peer_id)
		yield(self, "idle_frame")
	arena = start_arena(session, identity)
	var initial_gold: int = run.get_player_gold(0)
	var initial_xp: float = run.get_player_xp(0)
	if not host_side:
		run.bonus_gold = 1
	var player: Node2D = arena._players[0]
	player.set_physics_process(false)
	if not host_side:
		player.global_position += Vector2(300, 0)
	var initial_health: int = player.current_stats.health
	assert(not run.invulnerable and not player.is_connected("died", arena, "_on_player_died"))
	var spawner: Node = arena._entity_spawner
	var start := OS.get_ticks_msec()
	var enemy: Node
	if host_side:
		arena._wave_manager.set_physics_process(false)
		var position: Vector2 = arena._players[0].global_position + Vector2(175, 0)
		enemy = spawner.spawn_entity(load(ALIEN), spawner.SpawnEntityArgs.new(position, 1))
		enemy.set_physics_process(false)
		enemy.max_stats.health = 18
		enemy.current_stats.health = 18
	var saw_target := false
	var saw_damage := false
	while not confirmed:
		if OS.get_ticks_msec() - start > 6000:
			printerr("NetPotatoProbe: combat timed out; hits=", hit_count)
			quit(1)
			return
		exchange_packets(session, peer_id)
		assert(session.checkpoints.enemy_stream != null and arena._players.size() == 1 and arena._players_ui.size() == 1)
		if host_side:
			if hit_count == 1:
				assert(enemy.current_stats.health == 6)
				saw_damage = true
		else:
			assert(spawner.enemies.empty())
			var rows: Dictionary = session.checkpoints.enemy_stream.enemies
			if rows.has(1):
				saw_target = true
				saw_damage = saw_damage or rows[1].health == 6
			elif saw_target and rows.empty() and session.checkpoints.enemy_stream._drop_count == 1:
				assert(arena._entities_container.get_node("RemoteEnemies").get_child_count() == 0)
				assert(saw_damage and hit_count == 2)
				yield(create_timer(0.25), "timeout")
				var pistol = arena._players[0].current_weapons[0]
				assert(pistol._targets_in_range.empty() and pistol._current_target.empty() and pistol._nb_shots_taken >= 2)
				pistol.set_physics_process(false)
				assert(channel.put_packet("removed".to_utf8()) == OK)
				confirmed = true
		if not confirmed:
			session._poll_enemies(OS.get_ticks_msec())
			yield(self, "idle_frame")
	assert(saw_damage and hit_count == 2 and spawner.enemies.empty())
	assert(not host_side or dropped_motion)
	var reward := 1 if host_side else 2
	assert(arena._active_golds.size() <= 1)
	if not arena._active_golds.empty():
		var gold: Node = arena._active_golds.front()
		assert(gold.value == reward)
		gold.pickup(0)
	assert(arena._active_golds.empty() and run.bonus_gold == 0)
	assert(run.get_player_gold(0) == initial_gold + reward and run.get_player_xp(0) == initial_xp + reward)
	print("NetPotatoProbe: PASS native material pickup, gold and xp +", reward, "; duplicate frames ignored")
	assert(player.current_stats.health == initial_health and session.checkpoints.player_stream.poses.has(peer_id))
	var shot = yield(test_remote_bullet(session, peer_id, arena, player, initial_health), "completed")
	assert(shot == true)
	var contact_damage := int(ceil(initial_health * 0.6))
	if not host_side:
		session.checkpoints.enemy_stream.connect("contact_confirmed", self, "netp_confirm_contact", [contact_damage])
	if host_side:
		var target_position: Vector2 = player.global_position + Vector2(175, 0)
		enemy = spawner.spawn_entity(load(ALIEN), spawner.SpawnEntityArgs.new(target_position, 1))
		assert(enemy.current_target != player and enemy.current_target.global_position == session.checkpoints.player_stream.poses[peer_id].position)
		assert(enemy.players_ref.size() == 1 and spawner._players.size() == 1 and arena._players_ui.size() == 1)
		enemy.set_physics_process(true)
		yield(self, "idle_frame")
		assert(not enemy._hitbox.is_disabled())
		enemy._hitbox.damage = contact_damage
	var first_contact := -1
	start = OS.get_ticks_msec()
	while not death_seen:
		if OS.get_ticks_msec() - start > 4000:
			printerr("NetPotatoProbe: contact timed out; health=", player.current_stats.health, " first=", first_contact)
			quit(1)
			return
		exchange_packets(session, peer_id)
		assert(run.wave_in_progress and not arena.is_queued_for_deletion() and session.checkpoints.enemy_stream != null)
		if host_side:
			assert(not player.dead and player.current_stats.health == initial_health and spawner.enemies.size() == 1)
			if death_seen:
				assert(not session.checkpoints.player_stream.poses.has(peer_id))
				assert(session.checkpoints.player_stream.ghosts.has(peer_id))
				assert(enemy.current_target == player and enemy.global_position.x > player.global_position.x + 230)
				assert(channel.put_packet("death observed".to_utf8()) == OK)
		else:
			var enemies: Dictionary = session.checkpoints.enemy_stream.enemies
			if enemies.has(2) and not player.dead:
				assert(enemies[2].contact == contact_damage)
			if player.current_stats.health < initial_health:
				assert(contact_count > 0)
				assert(run.players_data[0].current_health == player.current_stats.health)
				if first_contact < 0:
					first_contact = OS.get_ticks_msec()
					assert(player.current_stats.health == initial_health - contact_damage)
					assert(not player._invincibility_timer.is_stopped())
				if player.dead:
					assert(OS.get_ticks_msec() - first_contact >= 300 and player.current_stats.health == 0)
					assert(not arena._players_ui[0].player_life_bar.visible)
			if death_seen:
				assert(first_contact >= 0 and contact_count >= 2 and player.dead and session.checkpoints.player_stream.poses.has(peer_id))
				var ghost := arena.find_node("GhostView", true, false)
				assert(ghost != null and arena._camera.targets == [ghost])
		if not death_seen:
			session._poll_enemies(OS.get_ticks_msec())
			yield(self, "idle_frame")
	print("NetPotatoProbe: PASS native pursuit, contact, invincibility, isolated guest death and retargeting; not Steam")
	arena.free()
	assert(current_scene == previous and JSON.print(progress.saved_run_state) == original)
	session.free()
	peer.disconnect_from_host()
	if arguments.has("--netpotato-expect-compressed"):
		assert(managed_packets > 0)
		print("NetPotatoProbe: PASS managed motion packets=", managed_packets)
	assert(binary_packets > 0)
	if impaired and host_side:
		assert(impaired_drops > 0)
	print("NetPotatoProbe: PASS binary motion packets=%d impaired_drops=%d simulated=%s" % [binary_packets, impaired_drops, impaired])
	print("NetPotatoProbe: PASS loopback ", "host" if host_side else "guest", "; pistol 18 -> 6 -> removed, duplicate packets ignored; not Steam")
	quit(0)


func test_remote_bullet(session: Node, peer_id: int, arena: Node, player: Node2D, health: int) -> bool:
	var stream: Reference = session.checkpoints.enemy_stream
	var bullet: Node2D
	var seen := false
	var moved := false
	var first := Vector2.ZERO
	if host_side:
		var pose: Dictionary = session.checkpoints.player_stream.poses[peer_id]
		bullet = spawn_bullet(arena, pose.transform.origin - Vector2(180, 0), 240)
	else:
		stream.connect("contact_confirmed", self, "netp_confirm_contact", [2])
	var start := OS.get_ticks_msec()
	while not bullet_confirmed:
		if OS.get_ticks_msec() - start > 4000:
			printerr("NetPotatoProbe: bullet timed out; seen=", seen, " health=", player.current_stats.health)
			return false
		exchange_packets(session, peer_id)
		if host_side:
			assert(player.current_stats.health == health)
			if bullet_confirmed:
				assert(arena.is_in_pool(bullet) and stream._contact_serial == 1)
		else:
			var view: Node = arena._entities_container.get_node("RemoteEnemies")
			assert(arena._enemy_projectiles.get_child_count() == 0)
			if not stream.bullets.empty():
				assert(view.get_child_count() == 1 and view.get_child(0) is Sprite and contact_count == 0)
				var point: Vector2 = view.get_child(0).global_position
				if not seen:
					first = point
					seen = true
				moved = moved or point.x > first.x
			elif contact_count > 0:
				assert(moved and view.get_child_count() == 0 and contact_count == 1 and player.current_stats.health == health - 2)
				if player._invincibility_timer.is_stopped():
					stream.disconnect("contact_confirmed", self, "netp_confirm_contact")
					contact_count = 0
					assert(player.on_healing_effect(2) == 2 and player.current_stats.health == health)
					assert(channel.put_packet("bullet observed".to_utf8()) == OK)
					bullet_confirmed = true
		if not bullet_confirmed:
			session._poll_enemies(OS.get_ticks_msec())
			yield(self, "idle_frame")
	print("NetPotatoProbe: PASS native bullet motion and single guest damage, no host damage; not Steam")
	return true


func netp_confirm_contact(damage: int, expected: int) -> void:
	assert(not host_side and damage == expected)
	contact_count += 1


func netp_duo_failed(reason: String) -> void:
	print("NetPotatoProbe: FAIL ", reason)
	quit(1)


func simulate_departure(session: Node, adapter: Script) -> String:
	var departed := HOST - 1
	session.steam.members.append(departed)
	SessionTests.netp_offer(session, departed)
	session._handle_payload(departed, SessionTests.netp_decision(session, departed))
	session.steam.sent_packets.clear()
	assert(session.open_checkpoints("native-dev-v1:1".sha256_text(), folder))
	assert(adapter.enemy_authority(session) == departed)
	var first: Dictionary = adapter.save_wave_boundary(session, 1, run_id, "")
	assert(not first.empty())
	if host_side:
		assert(not adapter.save_wave_boundary(session, 2, "partial".sha256_text(), first.id).empty())
	session.native_source = session.checkpoints
	session.steam.members.erase(departed)
	session._refresh_members(OS.get_ticks_msec())
	assert(session.checkpoints == null and session.native_source != null)
	return first.id


func netp_register_temporary(path: String) -> bool:
	var helper := OS.get_environment("NETPOTATO_TEST_TEMP_HELPER")
	var owner := OS.get_environment("NETPOTATO_TEST_TEMP_OWNER")
	var relative := path.trim_prefix("res://")
	var task_root := "res://"
	var mod_prefix := "mods-unpacked/Yoko-NetPotatoProbe/"
	if relative.begins_with(mod_prefix):
		relative = relative.trim_prefix(mod_prefix)
		task_root += mod_prefix
	if helper.empty() or owner.empty() or not relative.begins_with(".tmp_"):
		printerr("NetPotatoProbe: temporary manifest helper, owner and project-relative path are required")
		quit(1)
		return false
	var output := []
	var script := "process.chdir(process.argv[2]);process.argv=[process.argv[0],process.argv[1],...process.argv.slice(3)];await import('node:url').then(u=>import(u.pathToFileURL(process.argv[1]).href));"
	var result := OS.execute("node", ["--input-type=module", "-e", script, helper, ProjectSettings.globalize_path(task_root), "add", owner, relative, "file"], true, output, true)
	if result != 0:
		printerr("NetPotatoProbe: temporary registration failed ", output)
		quit(1)
	return result == 0


func resume_interrupted_shop(session: Node, peer_id: int, run: Node, progress: Node) -> bool:
	while not session.can_sync_shop():
		exchange_packets(session, peer_id)
		yield(self, "idle_frame")
	var barrier: Reference = session.shop_barrier
	var shop: Control = barrier.view.get_ref()
	var snapshot: Dictionary = session.checkpoints.store.load_local(barrier.base)
	assert(progress.netp_shop_active() and run.current_wave == 2 and snapshot.current_wave == 2)
	assert(run.get_player_gold(0) == snapshot.players_data[0].gold and shop._reroll_count[0] == (0 if host_side else 1))
	assert(barrier.sequence == 6 and not shop.netp_ready and not snapshot.shop_items[0].empty())
	assert(shop._shop_items[0].size() == snapshot.shop_items[0].size())
	var gold: int = run.get_player_gold(0)
	netp_shop_event(shop._get_go_button(0), "pressed")
	while not run.wave_in_progress:
		exchange_packets(session, peer_id)
		if session.can_sync_shop():
			barrier.poll(session, OS.get_ticks_msec())
		yield(self, "idle_frame")
	assert(run.current_wave == 3 and run.get_player_gold(0) == gold and not progress.netp_shop_active())
	print("NetPotatoProbe: PASS recovered common shop without repeated rewards, base=", barrier.base)
	return true


func finish_duo(session: Node, peer_id: int, previous: Node, progress: Node, run: Node, original: String, panel: PopupPanel = null) -> void:
	var arena := current_scene
	var acknowledged := false
	while not acknowledged or not peer_done:
		exchange_packets(session, peer_id)
		session._poll_enemies(OS.get_ticks_msec())
		assert(session.checkpoints.enemy_stream != null and current_scene == arena)
		if not acknowledged and session.checkpoints.player_stream.poses.has(peer_id) and session.checkpoints.enemy_stream.sequence > 0:
			assert(channel.put_packet("done".to_utf8()) == OK)
			acknowledged = true
		yield(self, "idle_frame")
	if panel != null:
		assert(not panel.visible and panel.native_hidden and session.lobby_id == 700)
	arena.queue_free()
	yield(self, "idle_frame")
	assert(current_scene == previous and not progress.netp_run_active() and not run.wave_in_progress)
	assert(JSON.print(progress.saved_run_state) == original)
	if panel != null:
		yield(self, "idle_frame")
		yield(self, "idle_frame")
		assert(panel.visible and not panel.native_pending and session.lobby_id == 700)
		panel.leave_and_close()
		yield(panel, "tree_exited")
		yield(self, "idle_frame")
		assert(not is_instance_valid(panel) and session.lobby_id == 0)
		print("NetPotatoProbe: PASS native lobby resume, return and explicit leave")
	session.free()
	yield(self, "idle_frame")


func test_wave_shop(session: Node, peer_id: int, arena: Node, previous: Node, run: Node, progress: Node) -> bool:
	var wave: int = run.current_wave
	arena._wave_manager.set_physics_process(false)
	arena._wave_timer.start(2.5 if host_side else 0.2)
	var initial_gold: int = run.get_player_gold(0)
	if wave == 1:
		assert(initial_gold == (80 if host_side else 120))
	var harvest := int(get_root().get_node("Utils").get_stat(get_root().get_node("Keys").stat_harvesting_hash, 0))
	assert(harvest >= 0)
	var initial_level: int = run.get_player_level(0)
	if wave == 1 and not host_side:
		run.add_xp(int(ceil(run.get_next_level_xp_needed(0))), 0)
		assert(run.get_player_level(0) == initial_level + 1 and arena._upgrades_to_process[0].size() == 1)
	var upgraded := false
	var saw_peer := false
	var stream: Reference = session.checkpoints.enemy_stream
	var invalid_checked := false
	var reward_started := 0
	var waited_for_rewards := false
	var shop_deadline := OS.get_ticks_msec() + (45000 if long_reward_wait else 18000)
	while not session.can_sync_shop():
		if OS.get_ticks_msec() >= shop_deadline:
			printerr("NetPotatoProbe: reward/shop timeout host=", host_side, " wave=", wave, " level=", run.get_player_level(0), " upgraded=", upgraded)
			quit(1)
			return false
		self.exchange_packets(session, peer_id)
		if not upgraded and is_instance_valid(arena) and arena._upgrades_ui._player_is_choosing[0]:
			if long_reward_wait and wave == 1 and reward_started == 0:
				assert(not host_side)
				reward_started = OS.get_ticks_msec()
			var choices: Control = arena._upgrades_ui._get_player_container(0)
			assert(choices._upgrades_container.visible and session.checkpoints.finished_epoch.empty())
			if not long_reward_wait or wave != 1 or OS.get_ticks_msec() - reward_started >= 33000:
				netp_shop_event(choices._upgrade_ui_1.button, "pressed")
				upgraded = true
		if long_reward_wait and wave == 1 and host_side and session.checkpoints.enemy_stream == null:
			if reward_started == 0:
				reward_started = OS.get_ticks_msec()
			if OS.get_ticks_msec() - reward_started >= 31000:
				assert(is_instance_valid(arena) and not arena.is_queued_for_deletion())
				assert(not session.checkpoints.finished_epoch.empty() and session.shop_barrier == null)
				waited_for_rewards = true
		var now := OS.get_ticks_msec()
		if session.checkpoints.enemy_stream != null:
			session._poll_enemies(now)
			if session.checkpoints.player_stream != null:
				saw_peer = saw_peer or session.checkpoints.player_stream.poses.has(peer_id)
			if stream.sequence > 0 and not invalid_checked:
				var message := {"type": EnemyStream.FINISH_PACKET, "epoch": stream._epoch, "checkpoint": stream.checkpoint, "sequence": stream.sequence, "after_event": stream._last_event_frame,
					"host_ms": now, "contacts": [], "halfway": stream.halfway, "drop_count": 0, "drops": [], "consumable_count": 0, "consumables": []}
				assert(not stream.receive_finish(GUEST, message, now))
				message.epoch = "wrong".sha256_text()
				assert(not stream.receive_finish(HOST, message, now))
				invalid_checked = true
		yield(self, "idle_frame")
	if long_reward_wait and wave == 1:
		assert(waited_for_rewards if host_side else upgraded)
		print("NetPotatoProbe: PASS real reward selection exceeded 30 seconds without abort host=", host_side)
	assert(invalid_checked and saw_peer and stream.halfway and not is_instance_valid(arena) and current_scene == previous and not run.wave_in_progress)
	var shop: Control = session.shop_barrier.view.get_ref()
	assert(progress.netp_shop_active() and shop.netp_connected() and run.current_wave == wave and run.get_player_count() == 1)
	assert(wave != 1 or upgraded == (not host_side))
	assert(run.get_player_level(0) == initial_level + int(upgraded))
	assert(shop._shop_items[0].size() > 0 and shop._shop_items[1].empty())
	print("NetPotatoProbe: initial=", initial_gold, ", harvest=", harvest, ", shop gold=", run.get_player_gold(0))
	assert(run.get_player_gold(0) == initial_gold + harvest)
	shop.connect("netp_wave_ready", self, "netp_on_wave")
	shop.connect("netp_shop_saved", self, "netp_on_saved")
	if not host_side:
		var until := OS.get_ticks_msec() + 1200
		while OS.get_ticks_msec() < until:
			self.exchange_packets(session, peer_id)
			assert(run.current_wave == wave and not shop.netp_ready and session.shop_barrier.saved.empty())
			yield(self, "idle_frame")
		print("NetPotatoProbe: shop reroll begin wave=", wave)
		netp_shop_event(shop._get_reroll_button(0), "pressed")
		print("NetPotatoProbe: shop reroll end wave=", wave)
		assert(shop._reroll_count[0] == 1)
	var gold: int = run.players_data[0].gold
	ignore_receipt = interrupt_shop and host_side and wave == 2
	print("NetPotatoProbe: shop ready begin wave=", wave)
	netp_shop_event(shop._get_go_button(0), "pressed")
	print("NetPotatoProbe: shop ready end wave=", wave, " ready=", shop.netp_ready)
	assert(shop.netp_ready and run.current_wave == wave)
	if interrupt_shop and wave == 2:
		var signalled := false
		while not signalled or not peer_done:
			exchange_packets(session, peer_id)
			var barrier: Reference = session.shop_barrier
			barrier.poll(session, OS.get_ticks_msec())
			if not signalled and not barrier.saved.empty() and (host_side or not barrier.wave_id.empty()):
				assert(channel.put_packet("done".to_utf8()) == OK)
				signalled = true
			yield(self, "idle_frame")
		assert(session.shop_barrier.wave_id.empty() == host_side and not run.wave_in_progress)
		assert(session.checkpoints.store.load_local(session.shop_barrier.saved).players_data[0].gold == gold)
		print("NetPotatoProbe: saved common shop=", session.shop_barrier.saved, ", staged wave=", session.shop_barrier.wave_id)
		return true
	while wave_events.size() < wave or current_scene == previous:
		self.exchange_packets(session, peer_id)
		if session.can_sync_shop():
			session.shop_barrier.poll(session, OS.get_ticks_msec())
		yield(self, "idle_frame")
	assert(run.current_wave == wave + 1 and run.players_data[0].gold == gold and not progress.netp_shop_active())
	assert(saved_events.size() == wave and wave_events.size() == wave and session.checkpoints.prepared_wave == wave_events.back())
	assert(current_scene.filename == "res://main.tscn" and run.wave_in_progress and progress.netp_run_active())
	assert(current_scene._players.size() == 1 and current_scene._players_ui.size() == 1 and current_scene._players_ui[0].hud_container.is_visible_in_tree())
	assert(current_scene._entity_spawner.is_physics_processing() == host_side and session.shop_barrier == null)
	assert(session.checkpoints.enemy_stream != stream and session.checkpoints.enemy_stream.checkpoint == wave_events.back())
	assert(session.checkpoints.player_stream.checkpoint == wave_events.back())
	var saved: Dictionary = session.checkpoints.store.load_local(saved_events.back())
	assert(saved.reroll_count[0] == (0 if host_side else 1) and saved.players_data[0].gold == gold)
	assert(session.checkpoints.store.load_local(wave_events.back()).current_wave == wave + 1)
	if delayed_finish_test and wave == 1:
		while (host_side and not session._finish_delivery.pending.empty()) or (not host_side and finish_ack_count < 2):
			exchange_packets(session, peer_id)
			yield(self, "idle_frame")
		assert((host_side and finish_drops >= 2) or (not host_side and finish_ack_count >= 2))
		print("NetPotatoProbe: PASS native result delayed over three seconds and lost acknowledgement recovered without duplicate settlement")
	print("NetPotatoProbe: PASS individual shop, loaded Main wave=", wave + 1, ", local saved gold=", gold, ", shared wave=", wave_events.back())
	return true


func exchange_packets(session: Node, peer_id: int) -> void:
	var now := OS.get_ticks_msec()
	if not session._finish_delivery.pending.empty():
		session._finish_delivery.poll(session, now)
	for index in range(delayed_motion.size() - 1, -1, -1):
		if delayed_motion[index].due <= now:
			assert(channel.put_packet(delayed_motion[index].data) == OK)
			delayed_motion.remove(index)
	for packet in session.steam.sent_packets:
		assert(packet.peer_id == peer_id)
		var raw: PoolByteArray = session.BattleBackend.unpack(packet.data)
		var outgoing: String = session._packet_text(session.local_player_id(), raw)
		if delayed_finish_test and host_side and EnemyStream.FINISH_PACKET in outgoing:
			if finish_delay_until == 0:
				finish_delay_until = now + 3300
			if now < finish_delay_until:
				finish_drops += 1
				continue
		if delayed_finish_test and not host_side and session.FinishDelivery.PACKET in outgoing:
			finish_ack_count += 1
			if finish_ack_count == 1:
				continue
		var prefix_size: int = (str(session.lobby_id) + ":").to_utf8().size()
		if raw.size() > prefix_size and raw[prefix_size] == session.NativeMotionCodec.MARKER:
			binary_packets += 1
			if not dropped_motion:
				dropped_motion = true
				impaired_drops += 1
				print("NetPotatoProbe: skipped replaceable native binary frame")
				continue
			if impaired:
				motion_number += 1
				if motion_number % 7 == 0:
					impaired_drops += 1
					continue
				delayed_motion.append({"due": now + (120 if motion_number % 3 == 0 else 40), "data": packet.data})
				if motion_number % 5 == 0:
					delayed_motion.append({"due": now + 160, "data": packet.data})
				continue
		if packet.data[0] == session.BattleBackend.MARKER:
			assert(host_side and EnemyStream.PACKET in outgoing)
			managed_packets += 1
		if EnemyStream.PACKET in outgoing:
			assert(host_side)
			var frame: Dictionary = JSON.parse(outgoing.substr(outgoing.find(":") + 1)).result
			if packet.send_type == session.P2P_SEND_UNRELIABLE_NO_DELAY:
				assert(frame.contacts.empty() and frame.drops.empty() and frame.consumables.empty())
				if not dropped_motion:
					dropped_motion = true
					print("NetPotatoProbe: skipped replaceable native frame ", frame.sequence)
					continue
		if EnemyStream.HIT_PACKET in outgoing:
			assert(not host_side and packet.send_type == session.P2P_SEND_RELIABLE)
			hit_count += 1
		assert(channel.put_packet(packet.data) == OK)
	session.steam.sent_packets.clear()
	while channel.get_available_packet_count() > 0:
		var data := channel.get_packet()
		if data == "done".to_utf8():
			peer_done = true
			continue
		if host_side and data == "removed".to_utf8():
			confirmed = true
			break
		if host_side and data == "bullet observed".to_utf8():
			bullet_confirmed = true
			break
		if not host_side and data == "death observed".to_utf8():
			death_seen = true
			break
		var text: String = session._packet_text(peer_id, data)
		var raw: PoolByteArray = session.BattleBackend.unpack(data)
		var prefix_size: int = (str(session.lobby_id) + ":").to_utf8().size()
		if raw.size() > prefix_size and raw[prefix_size] == session.NativeMotionCodec.MARKER:
			binary_packets += 1
		if data[0] == session.BattleBackend.MARKER:
			assert(not host_side and EnemyStream.PACKET in text)
			managed_packets += 1
		if ignore_receipt and session.ShopBarrier.RESPONSE in text and not session.shop_barrier.saved.empty():
			continue
		if host_side and PlayerStream.PACKET in text and not JSON.parse(text.substr(text.find(":") + 1)).result.alive:
			death_seen = true
		var incoming := {"remote_steam_id": peer_id, "data": data}
		session.steam.incoming.append(incoming)
		if EnemyStream.FINISH_PACKET in text or EnemyStream.PACKET in text:
			session.steam.incoming.append(incoming)
		if EnemyStream.HIT_PACKET in text:
			assert(host_side)
			hit_count += 1
			session.steam.incoming.append(incoming)
	session._read_packets(OS.get_ticks_msec())
