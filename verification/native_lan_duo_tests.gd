extends "native_duo_tests.gd"

const SMG := "res://weapons/ranged/smg/1/smg_data.tres"
const GUEST_CHARACTER := "res://items/characters/ranger/ranger_data.tres"
var _shared_folder := ""
var _next_trace := 0


func run_tests() -> void:
	get_root().get_node("CursorManager").set_process(false)
	var arguments := OS.get_cmdline_args()
	host_side = arguments.has("--netpotato-loopback-host")
	if not OS.has_feature("editor") or arguments.has("--disable-mods") or host_side == arguments.has("--netpotato-loopback-guest"):
		quit(1)
		return
	for argument in arguments:
		if argument.begins_with(FOLDER_ARG):
			_shared_folder = argument.substr(FOLDER_ARG.length())
	assert(not _shared_folder.empty())
	folder = _shared_folder.plus_file("host" if host_side else "guest")
	if not _register_temporary(folder, "directory"):
		return
	assert(Directory.new().make_dir_recursive(folder) == OK)
	create_timer(180.0).connect("timeout", self, "quit", [1])
	var debug := get_root().get_node("DebugService")
	debug.disable_saving = false
	debug.invulnerable = true
	var previous := Node.new()
	get_root().add_child(previous)
	set_current_scene(previous)
	var progress := get_root().get_node("ProgressData")
	var run := get_root().get_node("RunData")
	assert(progress.has_method("netp_setup_controller"))
	var original := JSON.print(progress.saved_run_state)
	var original_data := JSON.print(progress.data)
	manifest = SessionTests.new().sample_manifest()
	var session := Session.new()
	get_root().add_child(session)
	session.connect("session_error", self, "_trace_session_error")
	assert(session.initialize_lan(manifest, HOST if host_side else GUEST))
	var invitation_path := _shared_folder.plus_file("invitation.txt")
	if host_side:
		assert(session.create_private_room())
		var invitation: String = session.invitation_code()
		assert(not invitation.empty() and not session.InvitationCode.decode(invitation).addresses.empty())
		if not _register_temporary(invitation_path):
			return
		var output := File.new()
		assert(output.open(invitation_path, File.WRITE) == OK)
		output.store_string(invitation)
		output.close()
		session._discovery.close()
	else:
		while not File.new().file_exists(invitation_path):
			yield(self, "idle_frame")
		var input := File.new()
		assert(input.open(invitation_path, File.READ) == OK)
		var invitation := input.get_as_text()
		input.close()
		assert(session.join_invitation_code(invitation).empty())
	while not session.can_open_checkpoints():
		exchange_packets(session, 0)
		yield(self, "idle_frame")
	assert(session.lan.error.empty() and session.live == null)
	print("NetPotatoProbe: PASS native LAN invitation address fallback without broadcast responder")
	var panel: PopupPanel = load("res://mods-unpacked/Yoko-NetPotatoProbe/ui/private_lobby.tscn").instance()
	previous.add_child(panel)
	panel.native_folder = folder
	panel.bind_session(session)
	panel.open_fullscreen()
	var ready_deadline := OS.get_ticks_msec() + 10000
	while not session.can_start_lobby():
		exchange_packets(session, 0)
		if not session.native_launch.empty():
			break
		if session.lobby_presence.seats.has(session.local_player_id()):
			assert(session.set_lobby_ready(true))
		if OS.get_ticks_msec() >= ready_deadline:
			printerr("NetPotatoProbe: lobby readiness timed out")
			quit(1)
			return
		yield(self, "idle_frame")
	if host_side:
		panel.on_practice_pressed()
		assert(not session.native_launch.empty())
	print("NetPotatoProbe: LAN setup waiting, host=", host_side, " launch=", session.native_launch)
	while progress.netp_setup_controller() == null:
		exchange_packets(session, 0)
		yield(self, "idle_frame")
	var setup: Node = progress.netp_setup_controller()
	assert(panel.native_pending and not panel.visible and session.live == null and progress.netp_progress_isolated())
	var store = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/checkpoint_store.gd").new()
	var identity := ("native-run-v1:" + str(session.native_launch.id)).sha256_text()
	var roster := [str(session.local_player_id())]
	for member in session.compatible_peers():
		roster.append(str(member))
	assert(store.configure(identity, str(session.local_player_id()), roster, session.local_manifest, folder))
	for slot in range(2):
		if not _register_temporary(store._path(slot)) or not _register_temporary(store._path(slot) + ".pending"):
			return
	var selection: Control = setup._selection
	print("NetPotatoProbe: LAN setup original character scene, host=", host_side)
	assert(selection.filename == get_root().get_node("MenuData").character_selection_scene)
	if setup._voting_stage != "character":
		printerr("NetPotatoProbe: character ballot must be active before the local player votes")
		quit(1)
		return
	var selected_character := CHARACTER if host_side else GUEST_CHARACTER
	selection._player_characters[0] = load(selected_character)
	selection._on_selections_completed()
	while setup._selection == selection:
		exchange_packets(session, GUEST if host_side else HOST)
		yield(self, "idle_frame")
	assert(setup._voting_stage == "map")
	assert(session.vote_native("map", {"zone": setup._maps[0]}))
	while setup._voting_stage == "map":
		exchange_packets(session, GUEST if host_side else HOST)
		if host_side and session.native_ballots.map.votes.size() == 2:
			assert(session.moderate_native("map", "zone", "confirm"))
		yield(self, "idle_frame")
	selection = setup._selection
	print("NetPotatoProbe: LAN setup weapon scene, host=", host_side, " path=", selection.filename)
	assert(selection.filename == get_root().get_node("MenuData").weapon_selection_scene)
	assert(setup._voting_stage.empty())
	assert(run.get_player_character(0).resource_path == selected_character)
	assert(session.native_ballots.character.votes.has(str(session.local_player_id())))
	assert(session.native_ballots.character.votes[str(GUEST if host_side else HOST)].character != selected_character)
	selection._player_weapons[0] = [load(PISTOL if host_side else SMG)]
	selection._on_selections_completed()
	selection = setup._selection
	print("NetPotatoProbe: LAN setup difficulty scene, host=", host_side, " path=", selection.filename)
	assert(selection.filename == get_root().get_node("MenuData").difficulty_selection_scene)
	assert(setup._voting_stage == "difficulty")
	yield(self, "idle_frame")
	var selected := false
	for element in selection._inventory1.get_children():
		if element.item.value == 0:
			selection._on_element_pressed(element, 0)
			selected = true
			break
	assert(selected)
	var peer_id := GUEST if host_side else HOST
	var launch_deadline := OS.get_ticks_msec() + 45000
	while current_scene == previous:
		exchange_packets(session, peer_id)
		if host_side and session.native_ballots.difficulty.votes.size() == 2 and not session.native_ballots.difficulty.closed:
			assert(session.moderate_native("difficulty", "difficulty", "confirm"))
		if OS.get_ticks_msec() >= launch_deadline:
			printerr("NetPotatoProbe: native launch timeout host=", host_side, " launch=", session.native_launch, " checkpoints=", session.checkpoints != null, " setup=", progress.netp_setup_controller() != null, " paused=", paused)
			if session.checkpoints != null:
				printerr("NetPotatoProbe: checkpoint store error=", session.checkpoints.store.error, " candidates=", session.checkpoints.store.candidates())
			var resume := previous.get_node_or_null("NetPotatoResume")
			if resume != null:
				printerr("NetPotatoProbe: resume checkpoint=", resume._checkpoint, " committed=", resume._committed, " checkpoint peers=", session.checkpoints.peers)
			quit(1)
			return
		yield(self, "idle_frame")
	assert(current_scene.filename == "res://main.tscn" and run.wave_in_progress and progress.netp_run_active())
	assert(session.native_ballots.difficulty.votes.size() == 2)
	print("NetPotatoProbe: PASS independent menus and explicit host-confirmed LAN ballots")
	print("NetPotatoProbe: original Main started, host=", host_side)
	assert(not debug.disable_saving and session.live == null and not run.is_coop_run)
	assert(run.get_player_count() == 1 and current_scene._players.size() == 1 and current_scene._players_ui.size() == 1)
	assert(run.get_player_character(0).resource_path == selected_character)
	assert(run.get_player_weapons(0)[0].weapon_id == load(PISTOL if host_side else SMG).weapon_id)
	current_scene._wave_manager.set_physics_process(false)
	var appearance_deadline := OS.get_ticks_msec() + 5000
	while (not session.checkpoints.player_stream.appearances.has(peer_id) or not session.checkpoints.player_stream.poses.has(peer_id)) and OS.get_ticks_msec() < appearance_deadline:
		exchange_packets(session, peer_id)
		yield(self, "idle_frame")
	if not session.checkpoints.player_stream.appearances.has(peer_id) or session.checkpoints.player_stream.poses.empty() or not session.checkpoints.player_stream.ghosts.empty():
		printerr("NetPotatoProbe: remote actor did not initialize host=", host_side, " looks=", session.checkpoints.player_stream.appearances.keys(), " poses=", session.checkpoints.player_stream.poses, " ghosts=", session.checkpoints.player_stream.ghosts)
		quit(1)
		return
	assert(session.checkpoints.player_stream.appearances.has(peer_id))
	assert(not session.checkpoints.player_stream.poses.empty() and session.checkpoints.player_stream.ghosts.empty())
	yield(self, "idle_frame")
	var remote_view := current_scene.find_node("RemotePlayers", true, false)
	assert(remote_view != null and remote_view._sprites.has(peer_id))
	assert(remote_view._looks[peer_id] == session.checkpoints.player_stream.appearances[peer_id])
	assert(is_equal_approx(remote_view._sprites[peer_id].modulate.a, 0.65))
	assert(remote_view._sprites[peer_id].get_node("Character").text == tr(session.checkpoints.player_stream.character_names[peer_id]))
	print("NetPotatoProbe: remote pose and outfit received")
	var pause_menu = get_current_scene()._pause_menu
	assert(not pause_menu.is_processing_input())
	var local_player: Node2D = current_scene._players[0]
	var movement_recorder := local_player.get_node_or_null("NetPotatoMovementRecorder")
	assert(movement_recorder != null and movement_recorder.stream == session.checkpoints.player_stream)
	var network_processing := session.is_processing()
	var mouse_only: bool = get_root().get_node("ProgressData").settings.mouse_only
	get_root().get_node("ProgressData").settings.mouse_only = false
	session.set_process(false)
	var position_before: Vector2 = local_player.position
	Input.action_press("button_move_right")
	var prediction_deadline := OS.get_ticks_msec() + 200
	while OS.get_ticks_msec() < prediction_deadline:
		yield(self, "physics_frame")
	Input.action_release("button_move_right")
	assert(local_player.position.x > position_before.x)
	if not host_side:
		assert(session.checkpoints.player_stream.movement.sequence > 0 and session.checkpoints.player_stream.movement.pending_count() > 0)
	session.set_process(network_processing)
	get_root().get_node("ProgressData").settings.mouse_only = mouse_only
	var acknowledgement_deadline := OS.get_ticks_msec() + 3000
	while not host_side and session.checkpoints.player_stream.movement.acknowledged == 0 and OS.get_ticks_msec() < acknowledgement_deadline:
		exchange_packets(session, peer_id)
		yield(self, "idle_frame")
	assert(host_side or session.checkpoints.player_stream.movement.acknowledged > 0)
	print("NetPotatoProbe: PASS original player moves without network polling and guest movement is acknowledged after resuming, host=", host_side)
	var physics_before: bool = local_player.is_physics_processing()
	var movement_before: bool = local_player._can_move
	yield(press_escape(), "completed")
	if not pause_menu._netp_open or paused:
		printerr("NetPotatoProbe: ESC did not open online menu, paused=", paused, " visible=", pause_menu.visible, " enabled=", pause_menu.enabled)
		quit(1)
		return
	assert(local_player.is_physics_processing() == physics_before)
	assert(not local_player._can_move)
	var bonus_before: float = local_player.decaying_bonus_speed
	local_player.decaying_bonus_speed = 100.0
	var pause_deadline := OS.get_ticks_msec() + 2200
	while OS.get_ticks_msec() < pause_deadline:
		exchange_packets(session, peer_id)
		yield(self, "idle_frame")
	assert(progress.netp_run_active() and not session.checkpoints.player_stream.poses.empty())
	assert(local_player.decaying_bonus_speed < 100.0)
	local_player.decaying_bonus_speed = bonus_before
	yield(press_escape(), "completed")
	assert(not pause_menu._netp_open and not paused and progress.netp_run_active())
	assert(local_player.is_physics_processing() == physics_before and local_player._can_move == movement_before)
	local_player._can_move = false
	local_player.set_physics_process(false)
	yield(press_escape(), "completed")
	yield(press_escape(), "completed")
	assert(not local_player._can_move and not local_player.is_physics_processing())
	local_player._can_move = movement_before
	local_player.set_physics_process(physics_before)
	for flag in ["dead", "cleaning_up"]:
		local_player._can_move = true
		pause_menu._set_local_input(false)
		local_player.set(flag, true)
		pause_menu._set_local_input(true)
		assert(not local_player._can_move)
		local_player.set(flag, false)
	local_player._can_move = movement_before
	print("NetPotatoProbe: PASS local pause preserves physics, decaying speed, movement locks and death/cleanup locks")
	print("NetPotatoProbe: PASS online ESC keeps network and native arena alive; remote appearance received")
	print("NetPotatoProbe: PASS room button to original character, weapon, difficulty and Main, independent selected weapon")
	run.players_data[0].gold = 80 if host_side else 120
	var handover := arguments.has("--netpotato-lan-handover")
	if handover:
		yield(test_native_lan_loss(session, previous, run, progress), "completed")
	else:
		for wave in range(1, 3):
			print("NetPotatoProbe: LAN wave boundary host=", host_side, " expected=", wave, " actual=", run.current_wave, " scene=", current_scene)
			assert(run.current_wave == wave)
			var passed = yield(test_wave_shop(session, peer_id, current_scene, previous, run, progress), "completed")
			assert(passed == true)
	var ready := File.new()
	var ready_path := _shared_folder.plus_file("host-ready" if host_side else "guest-ready")
	if not _register_temporary(ready_path):
		return
	assert(ready.open(ready_path, File.WRITE) == OK)
	ready.store_string("ready")
	ready.close()
	while not File.new().file_exists(_shared_folder.plus_file("guest-ready" if host_side else "host-ready")):
		exchange_packets(session, peer_id)
		yield(self, "idle_frame")
	current_scene.queue_free()
	while current_scene != previous or panel.native_pending:
		exchange_packets(session, peer_id)
		yield(self, "idle_frame")
	assert(not progress.netp_progress_isolated() and not progress.netp_run_active())
	assert(JSON.print(progress.data) == original_data and JSON.print(progress.saved_run_state) == original)
	assert(session.native_launch.empty() and session.live == null)
	panel.leave_and_close()
	yield(panel, "tree_exited")
	session.queue_free()
	if handover:
		print("NetPotatoProbe: PASS native LAN checkpoint recovery after unannounced server loss and personal save restoration; not cross-device")
	else:
		print("NetPotatoProbe: PASS real ENet LAN original Main waves 1-3, separate shops and personal save restoration; not cross-device")
	quit(0)


func _loss_marker(name: String) -> bool:
	var path := _shared_folder.plus_file(name)
	if not _register_temporary(path):
		return false
	var output := File.new()
	if output.open(path, File.WRITE) != OK:
		return false
	output.store_string("ready")
	output.close()
	return true


func test_native_lan_loss(session: Node, previous: Node, run: Node, progress: Node) -> void:
	var old_arena := weakref(current_scene)
	var checkpoint: String = session.checkpoints.enemy_stream.checkpoint
	var deadline := OS.get_ticks_msec() + 22000
	if host_side:
		while not File.new().file_exists(_shared_folder.plus_file("loss-ready")) and OS.get_ticks_msec() < deadline:
			exchange_packets(session, 0)
			yield(self, "idle_frame")
		if not File.new().file_exists(_shared_folder.plus_file("loss-ready")):
			printerr("NetPotatoProbe: guest did not arm LAN recovery")
			quit(1)
			return
		session.lan.socket.close_connection(0)
		paused = true
		print("NetPotatoProbe: native LAN server closed without a succession request")
		while not File.new().file_exists(_shared_folder.plus_file("loss-restored")) and OS.get_ticks_msec() < deadline:
			yield(self, "idle_frame")
		paused = false
		if not File.new().file_exists(_shared_folder.plus_file("loss-restored")):
			printerr("NetPotatoProbe: guest did not confirm LAN checkpoint recovery")
			quit(1)
			return
	else:
		while session.lan.recovery_offer.empty() and OS.get_ticks_msec() < deadline:
			exchange_packets(session, 0)
			yield(self, "idle_frame")
		if session.lan.recovery_offer.empty():
			printerr("NetPotatoProbe: native LAN recovery was not armed before authority loss")
			quit(1)
			return
		assert(_loss_marker("loss-ready"))
		while OS.get_ticks_msec() < deadline:
			exchange_packets(session, 0)
			if session.checkpoints == null:
				printerr("NetPotatoProbe: native LAN authority loss erased the recoverable checkpoint")
				quit(1)
				return
			if current_scene != null and current_scene.filename == "res://main.tscn" and current_scene != old_arena.get_ref() and progress.netp_run_active():
				break
			yield(self, "idle_frame")
		if current_scene == null or current_scene.filename != "res://main.tscn" or current_scene == old_arena.get_ref() or current_scene == previous:
			printerr("NetPotatoProbe: native LAN authority recovery did not load a replacement Main")
			quit(1)
			return
		assert(session.lan.owner == session.local_player_id() and session.checkpoints.peers.empty())
		assert(session.checkpoints.enemy_stream.checkpoint == checkpoint and run.current_wave == 1)
		assert(session.checkpoints.enemy_stream.host == session.local_player_id() and session._checkpoint_roster_valid())
		var timer: Timer = current_scene._wave_timer
		var before := timer.time_left
		var running_until := OS.get_ticks_msec() + 2000
		while OS.get_ticks_msec() < running_until:
			exchange_packets(session, 0)
			yield(self, "idle_frame")
		assert(timer.time_left < before and progress.netp_run_active())
		assert(_loss_marker("loss-restored"))


func press_escape() -> void:
	for pressed in [true, false]:
		var escape := InputEventKey.new()
		escape.scancode = KEY_ESCAPE
		escape.pressed = pressed
		Input.parse_input_event(escape)
		yield(self, "idle_frame")
	yield(self, "idle_frame")


func exchange_packets(session: Node, _peer_id: int) -> void:
	session.poll(OS.get_ticks_msec())
	if session.shop_barrier != null and OS.get_ticks_msec() >= _next_trace:
		_next_trace = OS.get_ticks_msec() + 5000
		var barrier: Reference = session.shop_barrier
		print("NetPotatoProbe: LAN shop progress host=", host_side, " vote=", not barrier.vote.empty(), " saved=", not barrier.saved.empty(), " confirmed=", barrier.confirmed, " next=", not barrier.wave_id.empty(), " receipts=", barrier._receipts.size(), " peers=", session.checkpoints.peers)


func _trace_session_error(message: String) -> void:
	printerr("NetPotatoProbe: native LAN session error host=", host_side, " ", message)


func _register_temporary(path: String, kind := "file") -> bool:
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
	var script := "process.chdir(process.argv.splice(2,1)[0]); await import((await import('node:url')).pathToFileURL(process.argv[1]));"
	var result := OS.execute("node", ["--input-type=module", "-e", script, helper, ProjectSettings.globalize_path(task_root), "add", owner, relative, kind], true, output, true)
	if result != 0:
		printerr("NetPotatoProbe: temporary path registration failed: ", path, " ", output)
		quit(1)
	return result == 0
