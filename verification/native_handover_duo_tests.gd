extends "native_duo_tests.gd"

const LifecycleTests = preload("native_lifecycle_tests.gd")
const DEPARTED := 76561198000000000

var suppress_packets := false


func run_tests() -> void:
	var arguments := OS.get_cmdline_args()
	host_side = arguments.has("--netpotato-loopback-host")
	if not get_root().get_node("ProgressData").has_method("netp_begin_isolation") or Engine.has_singleton("Steam"):
		quit(1)
		return
	create_timer(45.0).connect("timeout", self, "quit", [1])
	get_root().get_node("DebugService").disable_saving = true
	get_root().get_node("DebugService").invulnerable = true
	get_root().get_node("CursorManager").set_process(false)
	var previous := Node.new()
	get_root().add_child(previous)
	set_current_scene(previous)
	yield(self, "idle_frame")
	var progress := get_root().get_node("ProgressData")
	var original := JSON.print(progress.saved_run_state)
	var original_data := JSON.print(progress.data)
	var run := get_root().get_node("RunData")
	initialize_run(run)
	run.add_weapon(load(PISTOL), 0, true)
	run.players_data[0].gold = 81 if host_side else 123
	manifest = SessionTests.new().sample_manifest()
	var local := HOST if host_side else GUEST
	var remote := GUEST if host_side else HOST
	var session := make_session(local, remote)
	session.connect("session_error", self, "netp_duo_failed")
	session.steam.owner_id = DEPARTED
	session.steam.members.append(DEPARTED)
	SessionTests.netp_offer(session, DEPARTED)
	session._handle_payload(DEPARTED, SessionTests.netp_decision(session, DEPARTED))
	var store := LifecycleTests.BoundaryStore.new()
	assert(store.configure(run_id, str(local), [str(DEPARTED), str(HOST), str(GUEST)], manifest))
	session.checkpoints.store = store
	session.checkpoints.peers = [remote, DEPARTED]
	session.native_rules = session.NativeRunRules.new()
	assert(session.native_rules.configure(store.context_id(), [DEPARTED, HOST, GUEST]))
	var adapter: Script = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/solo_run_adapter.gd")
	assert(progress.netp_begin_isolation(previous))
	var state: Dictionary = adapter.encode_current(progress)
	adapter.attach_rules(session, state)
	var saved: Dictionary = store.save_candidate(1, "authority-loss".sha256_text(), state, "")
	assert(not saved.empty())
	session.checkpoints.prepared_wave = saved.id
	var now := OS.get_ticks_msec()
	assert(session.query_checkpoints(now))
	for member in session.checkpoints.peers:
		session.checkpoints._reports[member] = {saved.id: 1}
		session.checkpoints._prepared_peers[member] = saved.id
	session.steam.sent_packets.clear()
	var arena: Node = load("res://main.tscn").instance()
	var binding: Node = load(BINDING).new()
	assert(binding.prepare(arena, session, saved.id))
	get_root().add_child(arena)
	for frame in range(3):
		yield(self, "idle_frame")
	assert(current_scene == arena and session.checkpoints.enemy_stream.host == DEPARTED)
	arena._wave_manager.set_physics_process(false)
	arena._wave_timer.stop()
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
	assert(channel.put_packet("ready".to_utf8()) == OK)
	while not peer_done:
		exchange_packets(session, remote)
		yield(self, "idle_frame")
	peer_done = false
	session.steam.members.erase(DEPARTED)
	session.steam.owner_id = HOST
	session._forget_peer(DEPARTED)
	while current_scene == arena or current_scene == previous:
		exchange_packets(session, remote)
		yield(self, "idle_frame")
	var recovered: Node = current_scene
	assert(recovered.filename == "res://main.tscn" and run.current_wave == 1)
	assert(session.checkpoints.enemy_stream.host == HOST and not session.native_handover_pending)
	assert(run.get_player_gold(0) == (81 if host_side else 123))
	assert(session.native_rules.outcome.empty() and progress.netp_run_active())
	recovered._wave_manager.set_physics_process(false)
	recovered._wave_timer.stop()
	assert(channel.put_packet("ready".to_utf8()) == OK)
	while not peer_done:
		exchange_packets(session, remote)
		yield(self, "idle_frame")
	suppress_packets = true
	var silence_end := OS.get_ticks_msec() + 2600
	while OS.get_ticks_msec() < silence_end:
		exchange_packets(session, remote)
		yield(self, "idle_frame")
		assert(current_scene == recovered and session.checkpoints.enemy_stream != null)
	suppress_packets = false
	if host_side:
		var source: Reference = session.checkpoints.enemy_stream
		source._expires = OS.get_ticks_msec() - 1
		session._poll_enemies(OS.get_ticks_msec())
		assert(session.checkpoints.enemy_stream == source and source.host == HOST)
	var deadline := OS.get_ticks_msec() + 1500
	while OS.get_ticks_msec() < deadline:
		exchange_packets(session, remote)
		yield(self, "idle_frame")
	assert(session.checkpoints.player_stream.poses.has(remote))
	assert(session.checkpoints.enemy_stream.sequence > 0 and not recovered.is_queued_for_deletion())
	print("NetPotatoProbe: PASS real Main survived 2.6 seconds without packets and resumed player synchronization host=", host_side)
	progress.netp_retire_arena(recovered, weakref(previous))
	for frame in range(4):
		yield(self, "idle_frame")
	assert(current_scene == previous and not progress.netp_progress_isolated())
	assert(JSON.print(progress.saved_run_state) == original and JSON.print(progress.data) == original_data)
	session.free()
	peer.disconnect_from_host()
	print("NetPotatoProbe: PASS independent survivors recovered original Main after authority loss host=", host_side)
	quit(0)


func exchange_packets(session: Node, peer_id: int) -> void:
	var now := OS.get_ticks_msec()
	session.poll(now)
	for packet in session.steam.sent_packets:
		if packet.peer_id == peer_id and not suppress_packets:
			assert(channel.put_packet(packet.data) == OK)
	session.steam.sent_packets.clear()
	while channel.get_available_packet_count() > 0:
		var data := channel.get_packet()
		if data == "ready".to_utf8():
			peer_done = true
			continue
		if not suppress_packets:
			session.steam.incoming.append({"remote_steam_id": peer_id, "data": data})
	session._read_packets(now)
