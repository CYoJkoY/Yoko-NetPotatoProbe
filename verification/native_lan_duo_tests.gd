extends "native_duo_tests.gd"

const SMG := "res://weapons/ranged/smg/1/smg_data.tres"
var _shared_folder := ""


func run_tests() -> void:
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
	assert(Directory.new().make_dir_recursive(folder) == OK)
	create_timer(180.0).connect("timeout", self, "quit", [1])
	get_root().get_node("CursorManager").set_process(false)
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
	assert(session.initialize_lan(manifest, HOST if host_side else GUEST))
	var invitation_path := _shared_folder.plus_file("invitation.txt")
	if host_side:
		assert(session.create_private_room())
		var invitation: String = session.invitation_code()
		assert(not invitation.empty() and not session.InvitationCode.decode(invitation).addresses.empty())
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
	if host_side:
		panel.on_practice_pressed()
	print("NetPotatoProbe: LAN setup waiting, host=", host_side, " launch=", session.native_launch)
	while progress.netp_setup_controller() == null:
		exchange_packets(session, 0)
		yield(self, "idle_frame")
	var setup: Node = progress.netp_setup_controller()
	assert(panel.native_pending and not panel.visible and session.live == null and progress.netp_progress_isolated())
	var selection: Control = setup._selection
	print("NetPotatoProbe: LAN setup original character scene, host=", host_side)
	assert(selection.filename == get_root().get_node("MenuData").character_selection_scene)
	selection._player_characters[0] = load(CHARACTER)
	selection._on_selections_completed()
	selection = setup._selection
	print("NetPotatoProbe: LAN setup weapon scene, host=", host_side, " path=", selection.filename)
	assert(selection.filename == get_root().get_node("MenuData").weapon_selection_scene)
	selection._player_weapons[0] = [load(PISTOL if host_side else SMG)]
	selection._on_selections_completed()
	selection = setup._selection
	print("NetPotatoProbe: LAN setup difficulty scene, host=", host_side, " path=", selection.filename)
	assert(selection.filename == get_root().get_node("MenuData").difficulty_selection_scene)
	yield(self, "idle_frame")
	if not host_side:
		while session.native_launch.get("action") != "configure":
			exchange_packets(session, HOST)
			yield(self, "idle_frame")
	var selected := false
	for element in selection._inventory1.get_children():
		if element.item.value == 0:
			print("NetPotatoProbe: LAN setup choose difficulty, host=", host_side, " special=", element.is_special, " selected=", selection.difficulty_selected, " script=", selection.get_script().resource_path)
			selection._on_element_pressed(element, 0)
			print("NetPotatoProbe: LAN setup difficulty result, host=", host_side, " launch=", session.native_launch, " selected=", selection.difficulty_selected)
			selected = true
			break
	assert(selected)
	var peer_id := GUEST if host_side else HOST
	while current_scene == previous:
		exchange_packets(session, peer_id)
		yield(self, "idle_frame")
	assert(current_scene.filename == "res://main.tscn" and run.wave_in_progress and progress.netp_run_active())
	assert(not debug.disable_saving and session.live == null and not run.is_coop_run)
	assert(run.get_player_count() == 1 and current_scene._players.size() == 1 and current_scene._players_ui.size() == 1)
	assert(run.get_player_weapons(0)[0].weapon_id == load(PISTOL if host_side else SMG).weapon_id)
	print("NetPotatoProbe: PASS room button to original character, weapon, difficulty and Main, independent selected weapon")
	run.players_data[0].gold = 80 if host_side else 120
	for wave in range(1, 3):
		assert(run.current_wave == wave)
		var passed = yield(test_wave_shop(session, peer_id, current_scene, previous, run, progress), "completed")
		assert(passed == true)
	var ready := File.new()
	assert(ready.open(_shared_folder.plus_file("host-ready" if host_side else "guest-ready"), File.WRITE) == OK)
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
	print("NetPotatoProbe: PASS real ENet LAN original Main waves 1-3, separate shops and personal save restoration; not cross-device")
	quit(0)


func exchange_packets(session: Node, _peer_id: int) -> void:
	session.poll(OS.get_ticks_msec())
