extends "checkpoint_tests.gd"

const BINDING := "res://mods-unpacked/Yoko-NetPotatoProbe/run/native_wave_binding.gd"
const CHARACTER := "res://items/characters/well_rounded/well_rounded_data.tres"
const PlayerStream = preload("../run/native_player_stream.gd")


class EmptySpawner:
	extends Node
	signal enemy_respawned(enemy)
	var enemies := []
	var bosses := []
	var _main: Node


class BulletBatch:
	extends "../run/native_bullets.gd"
	var rows := []

	func sample() -> Array:
		return rows


class SameClock:
	extends "../session/link_probe.gd"

	func packet_age(stamp: int, now: int) -> int:
		return int(max(0, now - stamp))


class MemoryStore:
	extends "../run/checkpoint_store.gd"
	var state := {}
	var identity := "first wave".sha256_text()

	func candidates() -> Array:
		return [{"id": identity, "sequence": 1}]

	func load_local(checkpoint_id: String) -> Dictionary:
		return state if checkpoint_id == identity else {}


class DestinationStore:
	extends "../run/checkpoint_store.gd"
	var occupied := false
	var writes := 0

	func has_local_files() -> bool:
		return occupied

	func save_candidate(_sequence: int, _barrier: String, _state: Dictionary, _shared_base: String) -> Dictionary:
		writes += 1
		return {"id": "copy".sha256_text()}


func run_tests() -> void:
	if not OS.has_feature("editor") or Engine.has_singleton("Steam") or OS.get_cmdline_args().has("--disable-mods"):
		quit(1)
		return
	create_timer(18.0).connect("timeout", self, "quit", [1])
	var debug := get_root().get_node("DebugService")
	debug.disable_saving = true
	debug.invulnerable = true
	var previous := Node.new()
	get_root().add_child(previous)
	set_current_scene(previous)
	yield(self, "idle_frame")
	var progress := get_root().get_node("ProgressData")
	var original := JSON.print(progress.saved_run_state)
	var run := get_root().get_node("RunData")
	manifest = SessionTests.new().sample_manifest()
	assert(test_peer_delivery())
	assert(test_native_delivery())
	test_native_inactivity()
	test_roster_guards()
	var host := make_session(HOST, GUEST)
	var guest := make_session(GUEST, HOST)
	var adapter: Script = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/solo_run_adapter.gd")
	assert(progress.netp_begin_isolation(previous))
	initialize_run(run)
	for session in [host, guest]:
		var store := MemoryStore.new()
		assert(store.configure(run_id, str(session.steam.local_id), [str(HOST), str(GUEST)], manifest))
		store.state = JSON.parse(JSON.print(adapter.encode_current(progress))).result
		assert(not store.state.empty())
		session.checkpoints.store = store
		session.checkpoints.prepared_wave = store.identity
	var checkpoint: String = host.checkpoints.prepared_wave
	assert(test_finish_barrier(host, guest, checkpoint))
	var now := OS.get_ticks_msec()
	for session in [host, guest]:
		var peer: Node = guest if session == host else host
		assert(session.query_checkpoints(now))
		session.steam.deliver_to(peer.steam)
		peer._read_packets(now)
		peer.steam.deliver_to(session.steam)
		session._read_packets(now)
		assert(session.checkpoints.everyone_prepared(checkpoint, now))
	var arena := start_arena(host, checkpoint)
	assert(arena != null and run.wave_in_progress)
	var host_indicator = arena.find_node("HostLatency", true, false)
	assert(host_indicator != null and host_indicator.is_visible_in_tree())
	assert(host_indicator.theme != null and host_indicator.get_node("Milliseconds").get_font("font") != null)
	assert(host_indicator.state == 0 and host_indicator.get_node("Milliseconds").text == "0 ms")
	var capture := OS.get_environment("NETPOTATO_NATIVE_CAPTURE")
	if not capture.empty():
		yield(self, "idle_frame")
		yield(VisualServer, "frame_post_draw")
		var image := get_root().get_texture().get_data()
		image.flip_y()
		assert(image.save_png(capture) == OK)
	assert(arena._wave_manager.is_physics_processing() and arena._entity_spawner.is_physics_processing())
	var player: Node2D = arena._players[0]
	var pooled = yield(test_pooled_bullet(arena), "completed")
	assert(pooled == true)
	test_pose_roster(player, checkpoint)
	player.global_position += Vector2(140, 0)
	while arena._entity_spawner.enemies.empty():
		host._poll_enemies(OS.get_ticks_msec())
		var startup := find_packet(host, EnemyStream.PACKET)
		if not startup.empty() and not startup.has("anchor"):
			guest.steam.incoming.append({"remote_steam_id": HOST, "data": (str(host.lobby_id) + ":" + JSON.print(startup)).to_utf8()})
		host.steam.sent_packets.clear()
		yield(self, "physics_frame")
	while true:
		var ready_pose := find_pose(host)
		if not find_packet(host, EnemyStream.PACKET).empty() and not ready_pose.empty() and Vector2(ready_pose.x, ready_pose.y) == player.global_position.round():
			break
		yield(self, "physics_frame")
		host._poll_enemies(OS.get_ticks_msec())
	var count: int = arena._entity_spawner.enemies.size()
	assert(count > 0)
	var first_position: Vector2 = arena._entity_spawner.enemies.front().global_position.round()
	var host_enemy_instance: int = arena._entity_spawner.enemies.front().get_instance_id()
	var birth: int = host.checkpoints.enemy_stream._births[host_enemy_instance]
	var frame := find_packet(host, EnemyStream.PACKET)
	assert(birth > 0 and birth != host_enemy_instance and frame.rows.front()[0] == birth)
	assert(frame.host_ms > 0)
	var pose: Dictionary = find_pose(host)
	assert(not pose.empty() and Vector2(pose.x, pose.y) == player.global_position.round())
	test_native_targets(arena, host.checkpoints.player_stream, checkpoint)
	arena.free()
	assert(host.checkpoints.enemy_stream == null and host.checkpoints.player_stream == null and current_scene == previous and not run.wave_in_progress)
	initialize_run(run)
	arena = start_arena(guest, checkpoint)
	assert(arena != null and run.wave_in_progress)
	var guest_indicator = arena.find_node("HostLatency", true, false)
	assert(guest_indicator != null and guest_indicator.is_visible_in_tree())
	assert(guest_indicator.get_node("Milliseconds").text == "-- ms")
	assert(not arena._wave_manager.is_physics_processing() and not arena._entity_spawner.is_physics_processing())
	arena._wave_timer.start(0.2)
	host.steam.deliver_to(guest.steam)
	guest._read_packets(OS.get_ticks_msec())
	assert(arena._wave_timer.time_left > 1.0)
	assert(not arena._wave_timer.half_wave_timer.is_connected("timeout", arena, "_on_HalfWaveTimer_timeout"))
	var mirror: Reference = guest.checkpoints.enemy_stream
	assert(mirror.enemies.size() == count)
	assert(arena._entity_spawner.enemies.empty())
	assert(mirror.enemies.has(birth) and not mirror.enemies.has(host_enemy_instance))
	assert(not mirror.timeline.frames.empty() and mirror.timeline.frames.back().stamp == frame.host_ms)
	assert(mirror._expires <= OS.get_ticks_msec() + mirror.SILENCE_TIMEOUT_MS)
	var view: Node = arena._entities_container.get_node("RemoteEnemies")
	assert(view.get_child_count() == count and view.get_child(0) is KinematicBody2D)
	assert(view.get_child(0).global_position == first_position)
	var player_view: Node = arena._entities_container.get_node("RemotePlayers")
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(player_view.get_child_count() == 1 and player_view.get_child(0) is Node2D)
	assert(player_view.get_child(0).get_child(1) is Sprite)
	assert(player_view.get_child(0).global_position == Vector2(pose.x, pose.y))
	assert(arena._players.size() == 1 and arena._players_ui.size() == 1)
	var players: Reference = guest.checkpoints.player_stream
	var sample_time := OS.get_ticks_msec()
	guest._poll_enemies(sample_time)
	assert(not find_pose(guest).empty())
	assert(not players.receive(GUEST, pose, sample_time) and not players.receive(HOST, pose, sample_time))
	var moved := pose.duplicate()
	moved.sequence += 1
	moved.sample_ms += 100
	moved.x += 36
	moved.checkpoint = "wrong".sha256_text()
	assert(not players.receive(HOST, moved, sample_time))
	moved.checkpoint = checkpoint
	moved.epoch = "previous battle".sha256_text()
	guest._handle_payload(HOST, JSON.print(moved), sample_time)
	assert(players.poses[HOST].position == Vector2(pose.x, pose.y))
	moved.epoch = mirror.epoch()
	guest._handle_payload(HOST, JSON.print(moved), sample_time)
	assert(players.poses[HOST].position == Vector2(moved.x, moved.y))
	while OS.get_ticks_msec() - sample_time < 600:
		yield(self, "idle_frame")
	var rendered: Vector2 = players.render_position(HOST, OS.get_ticks_msec())
	assert(player_view.get_child(0).global_position.distance_to(rendered) < 1.0)
	assert(rendered == Vector2(moved.x, moved.y))
	players.prune(sample_time + PlayerStream.TIMEOUT_MS)
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(player_view.get_child_count() == 0 and guest.checkpoints.enemy_stream != null)
	moved.sequence += 1
	moved.sample_ms += 100
	assert(players.receive(HOST, moved, OS.get_ticks_msec()))
	moved.sequence += 1
	moved.sample_ms += 100
	moved.alive = false
	assert(players.receive(HOST, moved, OS.get_ticks_msec()) and players.poses.empty())
	assert(players.ghosts.has(HOST) and not players.ghosts[HOST].has("circle"))
	yield(self, "idle_frame")
	assert(player_view.get_child_count() == 1 and player_view.get_child(0).modulate == player_view.Spectator.TINT)
	players.prune(OS.get_ticks_msec() + PlayerStream.TIMEOUT_MS)
	assert(players.ghosts.empty() and players.defeated.has(HOST))
	assert(not players.receive(HOST, pose, OS.get_ticks_msec()) and players.defeated.has(HOST))
	moved.sequence += 1
	moved.sample_ms += 100
	moved.alive = true
	assert(players.receive(HOST, moved, OS.get_ticks_msec()) and not players.defeated.has(HOST))
	yield(create_timer(2.5), "timeout")
	assert(arena._entity_spawner.enemies.empty() and arena._entity_spawner.queue_to_spawn.empty())
	assert(arena._entity_spawner.active_births == 0 and arena._players.size() == 1)
	guest.fail_wave(host.checkpoints, "stale exchange")
	assert(guest.checkpoints.enemy_stream == mirror and guest.checkpoints.prepared_wave == checkpoint)
	guest._poll_enemies(OS.get_ticks_msec())
	assert(guest.checkpoints.enemy_stream == mirror and not arena.is_queued_for_deletion())
	mirror._expires = OS.get_ticks_msec()
	guest._poll_enemies(OS.get_ticks_msec())
	assert(guest.checkpoints.enemy_stream == null and guest.checkpoints.player_stream == null and arena.is_queued_for_deletion())
	assert(guest.checkpoints.prepared_wave.empty() and not guest.checkpoints.ready(OS.get_ticks_msec()))
	yield(self, "idle_frame")
	assert(not is_instance_valid(arena) and current_scene == previous and JSON.print(progress.saved_run_state) == original)
	assert(not run.wave_in_progress and run.wave_timer == null)
	assert(progress.netp_end_isolation() and not progress.netp_progress_isolated())
	host.free()
	guest.free()
	print("NetPotatoProbe: PASS full Main, solo HUD, native spawns, remote poses and timeout teardown; simulated transport")
	quit(0)


func test_roster_guards() -> void:
	var session := make_session(HOST, GUEST)
	var departed := HOST - 1
	var old := Session.CheckpointExchange.new()
	var original := MemoryStore.new()
	old.store = original
	original.state = {"wave": 1}
	assert(old.configure(run_id, HOST, [GUEST, departed], manifest, folder))
	session.native_source = old
	assert(not Session.RosterRecovery.eligible(old, []))
	assert(not Session.RosterRecovery.eligible(old, old.peers))
	assert(not Session.RosterRecovery.eligible(old, [GUEST + 1]))
	var destination := DestinationStore.new()
	assert(destination.configure(run_id, str(HOST), [str(HOST), str(GUEST)], manifest))
	session.checkpoints.store = destination
	session.steam.members.append(departed)
	assert(not session.begin_roster_recovery(100))
	session.steam.members.erase(departed)
	destination.occupied = true
	assert(not session.begin_roster_recovery(100))
	destination.occupied = false
	assert(session.begin_roster_recovery(100))
	var attempt: Reference = session.roster_recovery
	var request: Dictionary = JSON.parse(attempt.source.query(101)).result
	var response: Dictionary = JSON.parse(old.receive(GUEST, request, 102)).result
	var packet := {"type": Session.RosterRecovery.PACKET, "destination": original.context_id(), "body": response}
	session._handle_payload(GUEST, JSON.print(packet), 103)
	assert(not attempt.source.ready(103))
	packet.destination = destination.context_id()
	session._handle_payload(departed, JSON.print(packet), 104)
	assert(not attempt.source.ready(104))
	session._handle_payload(GUEST, JSON.print(packet), 105)
	assert(attempt.confirm(original.identity, 106) and destination.writes == 0)
	request = JSON.parse(attempt.source.query(107)).result
	packet.body.prepared_wave = original.identity
	session._handle_payload(GUEST, JSON.print(packet), 108)
	assert(not attempt.source.ready(108))
	packet.body = JSON.parse(old.receive(GUEST, request, 109)).result
	session._handle_payload(GUEST, JSON.print(packet), 110)
	assert(attempt.confirm(original.identity, 111) and destination.writes == 0)
	request = JSON.parse(attempt.source.query(112)).result
	old.prepared_wave = original.identity
	packet.body = JSON.parse(old.receive(GUEST, request, 113)).result
	session._handle_payload(GUEST, JSON.print(packet), 114)
	assert(attempt.source.everyone_prepared(original.identity, 115))
	destination.occupied = true
	assert(not attempt.confirm(original.identity, 116))
	destination.occupied = false
	assert(not attempt.confirm(original.identity, attempt.deadline))
	assert(destination.writes == 0)
	session.leave_room()
	assert(session.native_source == null and session.roster_recovery == null)
	session.free()
	print("NetPotatoProbe: PASS reduced roster membership, slot, consent, stale reply and timeout guards")


func test_finish_barrier(host: Node, guest: Node, checkpoint: String) -> bool:
	var local: Reference = host.checkpoints
	var remote: Reference = guest.checkpoints
	local.prepared_wave = ""
	local.finished_epoch = "this attempt".sha256_text()
	var request: Dictionary = JSON.parse(local.query(100)).result
	var reply: Dictionary = JSON.parse(remote.receive(HOST, request, 100)).result
	local.receive(GUEST, reply, 101)
	assert(not local.ready(101) and local.awaiting(GUEST))
	remote.prepared_wave = ""
	remote.finished_epoch = "old attempt".sha256_text()
	reply = JSON.parse(remote.receive(HOST, request, 102)).result
	local.receive(GUEST, reply, 102)
	assert(not local.ready(102) and local.awaiting(GUEST))
	remote.finished_epoch = local.finished_epoch
	reply = JSON.parse(remote.receive(HOST, request, 103)).result
	local.receive(GUEST, reply, 10100)
	assert(not local.ready(10100))
	request = JSON.parse(local.query(10101, true)).result
	local.receive(GUEST, reply, 10102)
	assert(not local.ready(10102))
	reply = JSON.parse(remote.receive(HOST, request, 10103)).result
	local.receive(GUEST, reply, 10104)
	assert(host.shared_checkpoint(10104).id == checkpoint)
	host.fail_wave(local, "interrupted settlement")
	assert(local.finished_epoch.empty() and not local.ready(10104))
	assert(not remote.finished_epoch.empty())
	for exchange in [local, remote]:
		exchange.invalidate_query()
		exchange.finished_epoch = ""
		exchange.prepared_wave = checkpoint
	print("NetPotatoProbe: PASS finish barrier: pending rewards, epoch, timeout and retry")
	return true


func initialize_run(run: Node) -> void:
	run.reset()
	run.current_wave = 1
	run.current_zone = 0
	run.add_character(load(CHARACTER), 0)
	run.current_background = get_root().get_node("ItemService").backgrounds[0]


func spawn_bullet(arena: Node, point: Vector2, speed: int) -> Node2D:
	var scene: PackedScene = load(EnemyStream.Bullets.SCENE)
	var pool_id: int = get_root().get_node("Keys").generate_hash(scene.resource_path)
	var bullet: Node2D = arena.get_node_from_pool(pool_id, arena._enemy_projectiles)
	if bullet == null:
		bullet = scene.instance()
		arena.add_enemy_projectile(bullet)
		bullet.set_meta("pool_id", pool_id)
	bullet.global_position = point
	bullet.velocity = Vector2(speed, 0)
	bullet.set_damage(2)
	bullet.shoot()
	return bullet


func test_pooled_bullet(arena: Node) -> bool:
	var stream := EnemyStream.new()
	stream._source = weakref(arena._entity_spawner)
	stream.bullet_source.container = arena._enemy_projectiles
	var point: Vector2 = arena._players[0].global_position + Vector2(140, 0)
	var bullet := spawn_bullet(arena, point, 0)
	assert(stream.bullet_source.sample()[0][0] == 1)
	bullet.stop()
	assert(arena.is_in_pool(bullet) and stream.bullet_source.sample().empty())
	assert(spawn_bullet(arena, point, 0) == bullet)
	yield(self, "physics_frame")
	assert(stream.bullet_source.sample()[0][0] == 2)
	var poses := {}
	for index in range(7):
		poses[GUEST + index] = {"circle": CircleShape2D.new(), "transform": Transform2D(0.0, point), "contact_until": 500}
	stream.collect_contacts(500, poses)
	assert(stream._pending_contacts.empty() and bullet.is_inside_tree())
	for pose in poses.values():
		pose.contact_until = 600
	stream.collect_contacts(501, poses)
	stream.collect_contacts(502, poses)
	assert(stream._pending_contacts.size() == 1 and arena.is_in_pool(bullet))
	assert(stream._pending_contacts.values()[0] == [str(GUEST), 1, 2, 2, 501])
	assert(stream.bullet_source.sample().empty())
	assert(spawn_bullet(arena, point, 0) == bullet)
	stream.collect_contacts(503, {})
	assert(not stream.bullet_source._births.has(bullet))
	assert(stream.bullet_source.active().has(bullet))
	assert(stream.bullet_source.birth(bullet) == 3)
	bullet.stop()
	assert(spawn_bullet(arena, point + Vector2(20, 0), 0) == bullet)
	var rows := stream.bullet_source.sample()
	assert(rows.size() == 2 and rows[0][0] == 4 and rows[1] == [3, round(point.x), round(point.y)])
	bullet.stop()
	assert(stream.bullet_source.sample().empty() and stream._pending_contacts.size() == 1)
	stream.close()
	print("NetPotatoProbe: PASS pooled bullet rebirth, short-lived visual, stale poses and one hit across seven overlapping guests")
	return true


func test_native_targets(arena: Node, stream: Reference, checkpoint: String) -> void:
	var spawner: Node = arena._entity_spawner
	var enemy: Node2D = spawner.enemies.front()
	var player: Node2D = arena._players[0]
	var position := enemy.global_position.round()
	var packet := {"type": PlayerStream.PACKET, "checkpoint": checkpoint, "sequence": 1, "sample_ms": 100, "x": position.x, "y": position.y, "alive": true}
	var movement := PlayerStream.Movement.new()
	movement.reset(position)
	packet["movement"] = movement.packet()
	assert(stream.receive(GUEST, packet, 100))
	var target: Node2D = enemy.current_target
	assert(target != player and target.global_position == position and spawner._players.size() == 1)
	stream.prune(100 + PlayerStream.TIMEOUT_MS)
	assert(target.dead and enemy.current_target == player)
	packet.sequence = 2
	assert(stream.receive(GUEST, packet, 2000))
	assert(not target.dead and enemy.current_target == target)
	assert(arena._camera.targets == [player])
	player.die()
	assert(player.dead and enemy.current_target == target and not arena.is_queued_for_deletion())
	var ghost := arena.find_node("GhostView", true, false)
	assert(ghost != null and arena._camera.targets == [ghost] and ghost._body.get_child_count() > 0)
	var matched := false
	for sprite in ghost._body.get_children():
		assert(sprite is Sprite and sprite.get_child_count() == 0 and sprite.get_script() == null)
		if sprite.texture == player.get_node("Animation/Sprite").texture:
			matched = true
	assert(matched)
	assert(ghost.view.select(KEY_E, stream.poses.keys()) and ghost.view.target == GUEST)
	ghost.advance(0.0)
	assert(ghost.global_position == position and player.dead)
	var dead_pose: Dictionary = stream.sample(OS.get_ticks_msec() + 1000)
	assert(not dead_pose.alive and not dead_pose.has("hurt"))
	assert(Vector2(dead_pose.x, dead_pose.y) == ghost._body.global_position.round())
	stream.prune(2000 + PlayerStream.TIMEOUT_MS)
	ghost.advance(0.0)
	assert(ghost.view.target == null and arena._camera.targets == [ghost])
	ghost.view.move(Vector2.ONE, 100, arena._camera._max_bounds)
	assert(ghost.view.position == arena._camera._max_bounds.end and player.dead)
	assert(target.dead and enemy.current_target != target and enemy.current_target.global_position == player.global_position)
	var replacement = spawner.spawn_entity(load(enemy.filename), spawner.SpawnEntityArgs.new(position, 1))
	assert(is_instance_valid(replacement.current_target) and replacement.current_target == enemy.current_target)
	packet.sequence = 3
	assert(stream.receive(GUEST, packet, 4000))
	assert(enemy.current_target == target and replacement.current_target == target)
	assert(arena._players.size() == 1 and arena._players_ui.size() == 1 and enemy.players_ref.size() == 1)
	player.dead = false
	ghost.advance(0.0)
	assert(ghost.is_queued_for_deletion() and arena._camera.targets == [player] and stream.ghost_source == null)
	assert(arena._players_ui[0].player_life_bar.visible and spawner.targetable_pets.size() == 1)
	print("NetPotatoProbe: PASS native ghost appearance, harmless pose, target loss and simulated revival")
	print("NetPotatoProbe: PASS native host death, expired guest, spawn and reacquisition; simulated transport")


func start_arena(session: Node, checkpoint: String) -> Node:
	var arena: Node = load("res://main.tscn").instance()
	var binding = load(BINDING).new()
	assert(not binding.prepare(arena, session, "wrong".sha256_text()))
	var run := get_root().get_node("RunData")
	run.current_wave = 2
	assert(not binding.prepare(arena, session, checkpoint))
	run.current_wave = 1
	assert(binding.prepare(arena, session, checkpoint))
	get_root().add_child(arena)
	assert(binding.active() and arena == current_scene)
	var stream: Reference = session.checkpoints.enemy_stream
	assert(stream.sequence == 0 and not stream.expired(OS.get_ticks_msec() + stream.TIMEOUT_MS))
	assert(arena._players.size() == 1 and arena._players_ui.size() == 1)
	assert(arena._players_ui[0].hud_container.is_visible_in_tree())
	return arena


func netp_record_contact(amount: int, damage: Array) -> void:
	damage.append(amount)


func test_peer_delivery() -> bool:
	var host := make_session(HOST, GUEST)
	var slow := GUEST + 1
	host.steam.members.append(slow)
	host.checkpoints.peers.append(slow)
	var probe: Reference = host._peer_state(slow).probe
	probe.motion_result(false, 10)
	probe.motion_result(false, 20)
	var counts := {GUEST: 0, slow: 0}
	for stamp in range(100, 1300, 100):
		assert(host._broadcast_frame("motion".to_utf8(), true, stamp))
		for packet in host.steam.sent_packets:
			assert(packet.send_type == Session.P2P_SEND_UNRELIABLE_NO_DELAY)
			counts[packet.peer_id] += 1
		host.steam.sent_packets.clear()
		assert(host._broadcast_frame("event".to_utf8(), false, stamp))
		var recipients := []
		for packet in host.steam.sent_packets:
			assert(packet.send_type == Session.P2P_SEND_RELIABLE)
			recipients.append(packet.peer_id)
		assert(recipients.size() == 2 and GUEST in recipients and slow in recipients)
		host.steam.sent_packets.clear()
	assert(counts[GUEST] == 12 and counts[slow] == 4)
	host.free()
	print("NetPotatoProbe: PASS native broadcast motion 12/4, reliable events 12/12")
	return true


func test_native_delivery() -> bool:
	var host := make_session(HOST, GUEST)
	var guest := make_session(GUEST, HOST)
	var spawner := EmptySpawner.new()
	get_root().add_child(spawner)
	for session in [host, guest]:
		var stream := EnemyStream.new()
		stream.host = HOST
		stream.local_peer = session.steam.local_id
		stream.checkpoint = run_id
		stream._catalog = "delivery".sha256_text()
		stream._expires = 5000
		session.checkpoints.enemy_stream = stream
		session.checkpoints.prepared_wave = run_id
	var source: Reference = host.checkpoints.enemy_stream
	var mirror: Reference = guest.checkpoints.enemy_stream
	source._source = weakref(spawner)
	source._epoch = "delivery epoch".sha256_text()
	source.bullet_source = BulletBatch.new()
	var damage := []
	mirror.connect("contact_confirmed", self, "netp_record_contact", [damage])
	host._poll_enemies(100)
	assert(host.steam.sent_packets.front().send_type == Session.P2P_SEND_RELIABLE)
	host.steam.deliver_to(guest.steam)
	guest._read_packets(100)
	assert(mirror.sequence == 1)
	host.steam.reject_packets = true
	host._poll_enemies(200)
	assert(host.checkpoints.enemy_stream == source and host.steam.sent_packets.empty())
	host.steam.reject_packets = false
	source._pending_contacts[GUEST] = [str(GUEST), 1, 9, 4, 290]
	host._poll_enemies(300)
	var contact: Dictionary = host.steam.sent_packets.pop_front()
	assert(contact.send_type == Session.P2P_SEND_RELIABLE)
	host._poll_enemies(400)
	assert(host.steam.sent_packets.front().send_type == Session.P2P_SEND_UNRELIABLE_NO_DELAY)
	host.steam.deliver_to(guest.steam)
	guest._read_packets(400)
	assert(mirror.sequence == 1 and damage.empty())
	assert(not mirror.receive_finish(HOST, source.finish_message(400), 400))
	for _copy in range(2):
		guest.steam.incoming.append({"remote_steam_id": HOST, "data": contact.data})
	guest._read_packets(410)
	assert(mirror.sequence == 3 and damage == [4])
	for birth in range(1, 151):
		source.bullet_source.rows.append([birth, 100, 100])
	host._poll_enemies(500)
	var large: Dictionary = host.steam.sent_packets.front()
	assert(large.data.size() > Session.P2P_UNRELIABLE_LIMIT and large.send_type == Session.P2P_SEND_RELIABLE)
	host.steam.deliver_to(guest.steam)
	guest._read_packets(500)
	assert(mirror.sequence == 5 and mirror.bullets.size() == 150)
	source.bullet_source.rows.clear()
	source._pending_drops = [[9, 100, 200, 3, 15, false]]
	source._drop_count = 1
	host._poll_enemies(600)
	source._pending_consumables = [[1, 120, 220, 123456789]]
	source._consumable_count = 1
	host._poll_enemies(700)
	assert(host.steam.sent_packets.size() == 2)
	for packet in host.steam.sent_packets:
		assert(packet.send_type == Session.P2P_SEND_RELIABLE)
	host.steam.deliver_to(guest.steam)
	guest._read_packets(700)
	assert(mirror.sequence == 7 and mirror._drop_count == 1 and mirror._consumable_count == 1)
	for stamp in [800, 900, 1000]:
		host._poll_enemies(stamp)
		var packet: Dictionary = host.steam.sent_packets.pop_front()
		assert(packet.send_type == Session.P2P_SEND_UNRELIABLE_NO_DELAY)
	host._poll_enemies(1100)
	assert(host.steam.sent_packets.front().send_type == Session.P2P_SEND_RELIABLE)
	host.steam.deliver_to(guest.steam)
	guest._read_packets(1100)
	assert(mirror.sequence == 11 and mirror.bullets.empty())
	source.bullet_source.rows.append([151, 100, 100])
	host._poll_enemies(1200)
	assert(host.steam.sent_packets.front().send_type == Session.P2P_SEND_UNRELIABLE_NO_DELAY)
	var finish: Dictionary = source.finish_message(1210)
	for field in ["after_event", "consumables", "consumable_count"]:
		var incomplete := finish.duplicate(true)
		incomplete.erase(field)
		assert(not mirror.receive_finish(HOST, incomplete, 1210))
	var stale := finish.duplicate(true)
	stale.sequence = 6
	assert(not mirror.receive_finish(HOST, stale, 1210))
	assert(mirror.receive_finish(HOST, finish, 1210) and mirror.sequence == 12)
	host.steam.deliver_to(guest.steam)
	guest._read_packets(1220)
	assert(mirror.bullets.empty() and not mirror.receive_finish(HOST, finish, 1220))
	host.steam.reject_packets = true
	source._pending_contacts[GUEST] = [str(GUEST), 2, 10, 4, 1290]
	host._poll_enemies(1300)
	assert(host.checkpoints.enemy_stream == null and host.checkpoints.prepared_wave.empty())
	guest.close_enemy_stream()
	host.free()
	guest.free()
	spawner.free()
	print("NetPotatoProbe: PASS native packet loss, event ordering, large frames, refresh and dropped final motion")
	return true


func test_native_inactivity() -> void:
	var spawner := EmptySpawner.new()
	get_root().add_child(spawner)
	var source := EnemyStream.new()
	var mirror := EnemyStream.new()
	for stream in [source, mirror]:
		stream.host = HOST
		stream.local_peer = GUEST
		stream.checkpoint = run_id
		stream._catalog = "silence regression".sha256_text()
		stream._expires = 10000
	source._source = weakref(spawner)
	source._epoch = "silence epoch".sha256_text()
	source.bullet_source = BulletBatch.new()
	var clock := SameClock.new()
	assert(mirror.receive(HOST, source.sample(100), 100, clock))
	var deadline: int = mirror._expires
	var delayed: Dictionary = source.sample(200)
	assert(not mirror.receive(HOST, delayed, 3200, clock))
	assert(mirror.sequence == 1 and mirror._expires == deadline)
	assert(not mirror.expired(3200))
	assert(not source.expired(3300))
	assert(mirror.receive(HOST, source.sample(3300), 3300, clock))
	assert(mirror.sequence == 3 and mirror._expires > deadline)
	deadline = mirror._expires
	var invalid: Dictionary = source.sample(3400)
	invalid.rows = ["invalid"]
	assert(not mirror.receive(HOST, invalid, 3400, clock))
	assert(mirror._expires == deadline and mirror.expired(deadline))
	assert(not mirror.receive(HOST, source.sample(deadline), deadline, clock))
	assert(not source.expired(deadline))
	spawner.free()
	assert(source.expired(deadline))
	print("NetPotatoProbe: PASS native source stall and bounded silence; stale or invalid packets cannot extend liveness")


func find_pose(session: Node) -> Dictionary:
	return find_packet(session, PlayerStream.PACKET)


func find_packet(session: Node, kind: String) -> Dictionary:
	for index in range(session.steam.sent_packets.size() - 1, -1, -1):
		var packet: Dictionary = session.steam.sent_packets[index]
		var raw: PoolByteArray = session.BattleBackend.unpack(packet.data)
		var decoded: Dictionary = session._packet_message(session.local_player_id(), raw)
		if decoded is Dictionary and decoded.get("type") == kind:
			if kind == PlayerStream.PACKET:
				assert(packet.send_type == session.P2P_SEND_UNRELIABLE_NO_DELAY)
			return decoded
	return {}


func test_pose_roster(player: Node2D, checkpoint: String) -> void:
	var peers := [201, 202, 203, 204, 205, 206, 207]
	var stream := PlayerStream.new()
	assert(stream.configure(checkpoint, player, peers))
	var packet := {"type": PlayerStream.PACKET, "checkpoint": checkpoint, "sequence": 1, "sample_ms": 100, "x": 0, "y": 0, "alive": true}
	for peer_id in peers:
		packet.x = peer_id
		assert(stream.receive(peer_id, packet, 100))
		assert(stream.poses[peer_id].position == Vector2(peer_id, 0))
	assert(stream.poses.size() == 7 and not stream.receive(208, packet, 100))
	packet.sequence = 2
	packet.x = PlayerStream.MAX_COORD + 1
	assert(not stream.receive(207, packet, 150))
	packet.x = 340
	packet.sample_ms = 200
	assert(stream.receive(207, packet, 200))
	assert(not stream.receive(207, packet, 300))
	stream.prune(100 + PlayerStream.TIMEOUT_MS)
	assert(stream.poses.size() == 1 and stream.poses[207].position == Vector2(340, 0))
	var probe := Session.LinkProbe.new()
	probe.next_ping(1600)
	probe.receive({"type": "pong", "stamp": "1600", "remote_ms": 51620}, 1640)
	packet.sequence = 3
	packet.hurt = [340, 0, 21]
	packet.sample_ms = 51600
	assert(stream.receive(207, packet, 1700, probe))
	assert(stream.poses[207].contact_until == 1850 and stream.poses[207].circle.radius == 21)
	packet.sequence = 4
	packet.sample_ms = 51700
	assert(stream.receive(207, packet, 1950, probe))
	assert(not stream.poses[207].has("circle") and stream.poses[207].expires == 3200)
	packet.sequence = 5
	packet.sample_ms = 51800
	assert(not stream.receive(207, packet, 3300, probe))
	packet.sample_ms = 53300.5
	assert(not stream.receive(207, packet, 3300, probe))
