extends SceneTree

const MOD_ID := "Yoko-NetPotatoProbe"
const MOD_ROOT := "res://mods-unpacked/" + MOD_ID + "/"
const ENTRY := MOD_ROOT + "mod_main.gd"

var entry: Node
var session: Node
var finished := false
var panel: PopupPanel
var requested_room := 0
var metadata_ready := false


func _init() -> void:
	OS.exit_code = 1
	call_deferred("netp_start")


func netp_start() -> void:
	var timeout := create_timer(25.0)
	timeout.connect("timeout", self, "netp_fail", ["No interactive panel, Steam callback or lobby metadata"])
	var archive := ""
	var expected := ""
	for argument in OS.get_cmdline_args():
		if argument.begins_with("--netpotato-zip="):
			archive = argument.substr("--netpotato-zip=".length())
		elif argument.begins_with("--netpotato-sha256="):
			expected = argument.substr("--netpotato-sha256=".length()).to_lower()
	if not archive.is_abs_path() or expected.length() != 64 or File.new().get_sha256(archive) != expected:
		netp_fail("Expected an absolute path and matching test ZIP digest")
		return
	if OS.has_feature("editor") or not Engine.has_singleton("Steam") or not OS.get_cmdline_args().has("--disable-mods"):
		netp_fail("Requires the Steam export and --disable-mods")
		return
	if not get_root().has_node("Platform") or not get_root().has_node("ProgressData"):
		netp_fail("Brotato autoloads unavailable")
		return
	if File.new().file_exists(ENTRY) or not ProjectSettings.load_resource_pack(archive, false):
		netp_fail("Expected an unmounted Mod and a loadable archive")
		return
	var script = load(ENTRY)
	if script == null or not script.can_instance():
		netp_fail("Could not load the packaged Mod entry")
		return
	var scene := Control.new()
	scene.theme = load("res://resources/themes/base_theme.tres")
	get_root().add_child(scene)
	set_current_scene(scene)
	var mods := netp_package_manifest()
	if mods.empty():
		netp_fail("Invalid packaged manifest")
		return
	entry = script.new()
	get_root().add_child(entry)
	entry.netp_probe_report_steam_api(mods)
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	session = entry.get_node_or_null("PrivateLobbySession")
	if session == null or not session.initialized:
		netp_fail("Mod did not bind to the game's Steam identity")
		return
	panel = entry.netp_open_lobby(scene)
	if panel == null or not panel.visible:
		netp_fail("Could not open the private lobby panel")
		return
	while is_instance_valid(panel) and panel.scan != null and not finished:
		yield(self, "idle_frame")
	if finished:
		return
	if not is_instance_valid(panel) or not panel.scan_error.empty() or not panel.get_node("Frame/Body/Layout/Actions/Create").is_visible_in_tree():
		netp_fail("Lobby closed or packaged Mod scan failed")
		return
	var manifest: Dictionary = session.local_manifest
	var compatibility = load(MOD_ROOT + "session/compatibility_manifest.gd")
	if manifest.mods.size() != 1 or manifest.mods[0].id != MOD_ID or compatibility.fingerprint(manifest).empty():
		netp_fail("Incomplete compatibility manifest")
		return
	print("NetPotatoProbe: panel ready, game=", manifest.game_version, " mod=", manifest.mods[0].version, " content=", manifest.mods[0].content)
	if not netp_check_practice_resources():
		netp_fail("Practice rules or textures unavailable in this game build")
		return
	print("NetPotatoProbe: practice rules and textures loaded")
	if OS.get_cmdline_args().has(session.BattleBackend.FLAG) and not OS.get_cmdline_args().has("--netpotato-lobby"):
		var worker = session.BattleBackend.new()
		worker.start()
		while not worker.ready and not worker.failed and not finished:
			worker.poll()
			yield(self, "idle_frame")
		var wave = session.LiveWave.new()
		var members := ["76561198000000001", "76561198000000002"]
		if not wave.accept(wave.descriptor("worker-test".sha256_text(), 1, members[0], members), members[0], true):
			worker.close()
			netp_fail("Practice frame initialization failed")
			return
		wave.phase = "running"
		wave._state(0)
		var small: PoolByteArray = ("123:" + wave._state(100)).to_utf8()
		if worker.submit(small) or worker.bypassed != 1:
			worker.close()
			netp_fail("Small practice delta should bypass the worker")
			return
		for _step in range(60):
			wave.rules.advance(wave.frame, wave.run_id, members, {})
		wave._state(3000)
		for _step in range(2):
			wave.rules.advance(wave.frame, wave.run_id, members, {})
		var raw: PoolByteArray = ("123:" + wave._state(3100)).to_utf8()
		if not worker.submit(raw):
			worker.close()
			netp_fail("Worker did not accept the practice snapshot")
			return
		var response: PoolByteArray = worker.poll()
		while response.empty() and not finished:
			yield(self, "idle_frame")
			response = worker.poll()
		worker.close()
		if worker.compressed != 1 or worker.unpack(response) != raw:
			netp_fail("Worker snapshot mismatch")
			return
		print("NetPotatoProbe: PASS Steam export managed practice snapshot ", raw.size(), " -> ", response.size())
	var evidence = load(MOD_ROOT + "verification/room_evidence.gd")
	if evidence == null or not evidence.can_instance() or not evidence.netp_sample(session).empty():
		netp_fail("Missing or invalid room evidence script; use the matching test ZIP")
		return
	if OS.get_cmdline_args().has("--netpotato-lobby"):
		timeout.disconnect("timeout", self, "netp_fail")
		panel.connect("tree_exited", self, "quit", [0], CONNECT_DEFERRED)
		print("NetPotatoProbe: interactive mode, waiting for a private invitation or manual room creation")
		netp_watch_room(evidence)
		return
	session.connect("session_error", self, "netp_fail")
	session.connect("room_created", self, "netp_room_created")
	if not panel.get_node("Frame/Body/Layout/Actions/Create").is_connected("pressed", panel, "on_create_pressed"):
		netp_fail("Create button is not connected")
		return
	panel.on_create_pressed()


func netp_watch_room(evidence: Script) -> void:
	var previous := ""
	while is_instance_valid(panel) and is_instance_valid(session):
		var sample: String = evidence.netp_sample(session)
		var signature := sample.get_slice(" links=", 0)
		if not sample.empty() and signature != previous:
			print("NetPotatoProbe: ", sample)
		previous = signature
		yield(create_timer(0.5), "timeout")


func netp_check_practice_resources() -> bool:
	var wave = session.LiveWave.new()
	if not wave.rules.load_rules():
		return false
	var arena := panel.get_node("Frame/Body/Layout/Arena")
	arena.attach(wave)
	arena.attach(null)
	return arena.potato != null and arena.alien != null and arena.pistol != null


func netp_package_manifest() -> Dictionary:
	var file := File.new()
	if file.open(MOD_ROOT + "manifest.json", File.READ) != OK:
		return {}
	var parsed := JSON.parse(file.get_as_text())
	file.close()
	if parsed.error != OK or not parsed.result is Dictionary:
		return {}
	var data: Dictionary = parsed.result
	if data.get("namespace") != "Yoko" or data.get("name") != "NetPotatoProbe" or not data.get("version_number") is String:
		return {}
	return {MOD_ID: {"is_active": true, "is_loadable": true, "dir_path": MOD_ROOT, "manifest": data}}


func netp_room_created(room: int) -> void:
	yield(self, "idle_frame")
	var steam: Object = session.steam
	while not finished and steam.getLobbyData(room, session.CREATOR_KEY) != str(steam.getSteamID()):
		yield(self, "idle_frame")
	if finished:
		return
	if not session.is_room_owner() or steam.getLobbyMemberLimit(room) != 8 or steam.getNumLobbyMembers(room) != 1:
		netp_fail("Unexpected lobby membership or ownership")
		return
	requested_room = room
	if steam.connect("lobby_data_update", self, "netp_check_metadata") != OK or not steam.requestLobbyData(room):
		netp_fail("Could not request Steam lobby metadata")
		return
	while not metadata_ready and not finished:
		yield(self, "idle_frame")
	steam.disconnect("lobby_data_update", self, "netp_check_metadata")
	if finished:
		return
	print("NetPotatoProbe: own lobby compatibility stamp read back; friend API=", steam.has_method("getFriendRelationship"))
	panel.refresh()
	if not panel.get_node("Frame/Body/Layout/Actions/Invite").is_visible_in_tree():
		netp_fail("Owner cannot access private invitations")
		return
	panel.leave_and_close()
	yield(panel, "tree_exited")
	yield(self, "idle_frame")
	if session.lobby_id != 0 or get_root().gui_has_modal_stack():
		netp_fail("Closing the panel did not leave the room")
		return
	get_root().remove_child(entry)
	var cleaned: bool = not session.initialized and session.lobby_id == 0 and session.steam == null
	for signal_name in session.STEAM_SIGNALS:
		if steam.is_connected(signal_name, session, "on_%s" % signal_name):
			cleaned = false
	entry.free()
	if not cleaned:
		netp_fail("Session or callbacks survived removal")
		return
	finished = true
	print("NetPotatoProbe: PASS: SteamPlatform identity, automatic room callback, seats=8, clients=1, tree exit cleanup")
	quit(0)


func netp_check_metadata(success: int, room: int, member: int) -> void:
	if room == requested_room and member == room and success == 1:
		var stamp: String = session.steam.getLobbyData(room, session.STAMP_KEY)
		var expected: String = session.RoomKey.stamp(session.owner_key(), room)
		metadata_ready = session.CompatibilityManifest.lobby_mismatch(session.local_manifest, stamp).empty() and session.RoomKey.matches(expected, session.steam.getLobbyData(room, session.RoomKey.METADATA))


func netp_fail(reason: String) -> void:
	if not finished:
		finished = true
		print("NetPotatoProbe: FAIL: ", reason)
		quit(1)
