extends MainLoop

const MOD_ID := "Yoko-NetPotatoProbe"
const MOD_ROOT := "res://mods-unpacked/" + MOD_ID + "/"
const SESSION_PATH := MOD_ROOT + "session/private_lobby_session.gd"

var steam: Object
var session: Node
var callback := ""
var deadline := 0
var failed := false


func _initialize() -> void:
	OS.exit_code = 1
	var archive := ""
	var expected := ""
	for argument in OS.get_cmdline_args():
		if argument.begins_with("--netpotato-zip="):
			archive = argument.substr("--netpotato-zip=".length())
		elif argument.begins_with("--netpotato-sha256="):
			expected = argument.substr("--netpotato-sha256=".length()).to_lower()
	if not archive.is_abs_path() or expected.length() != 64 or File.new().get_sha256(archive) != expected:
		fail("Expected an absolute path and matching test ZIP digest")
		return
	var mount_only := OS.has_feature("editor") and OS.get_cmdline_args().has("--netpotato-mount-only")
	if not mount_only and (OS.has_feature("editor") or not Engine.has_singleton("Steam") or File.new().file_exists(SESSION_PATH)):
		fail("Requires a Steam export without an already mounted probe")
		return
	if not ProjectSettings.load_resource_pack(archive, mount_only):
		fail("Cannot mount test ZIP")
		return
	if not check_package():
		fail("Cannot load the packaged lobby scene or scan the Mod")
		return
	var adapter = load(SESSION_PATH)
	if adapter == null or not adapter.can_instance():
		fail("Cannot instantiate the packaged adapter")
		return
	print("NetPotatoProbe: mounted ZIP sha256=", expected, " CSharpScript registered=", ClassDB.class_exists("CSharpScript"))
	if mount_only:
		print("NetPotatoProbe: PASS: development ZIP mount and lobby load only; no Steam")
		OS.exit_code = 0
		return
	steam = Engine.get_singleton("Steam")
	print("NetPotatoProbe: using manual Steam callback pump (no SceneTree)")
	for method in ["run_callbacks", "runCallbacks"]:
		if steam.has_method(method):
			callback = method
			break
	if callback.empty() or steam.steamInitEx(adapter.APP_ID, false).get("status", -1) != 0 or not steam.loggedOn() or not steam.isSubscribed():
		fail("Steam callbacks, initialization, login or ownership unavailable")
		return
	session = adapter.new()
	session.connect("session_error", self, "fail")
	if not session.initialize(steam, {}) or not session.create_private_room():
		fail("Cannot start the packaged private session")
		return
	deadline = OS.get_ticks_msec() + 20000


func _idle(_delta: float) -> bool:
	if failed or deadline == 0:
		return true
	steam.call(callback)
	if failed:
		return true
	if OS.get_ticks_msec() >= deadline:
		fail("Timed out waiting for the room and its metadata")
		return true
	var room: int = session.lobby_id
	if room == 0 or steam.getLobbyData(room, session.CREATOR_KEY) != str(steam.getSteamID()):
		return false
	session.poll(OS.get_ticks_msec())
	if failed or not session.is_room_owner() or steam.getLobbyMemberLimit(room) != 8 or steam.getNumLobbyMembers(room) != 1:
		fail("Unexpected owner, capacity or membership")
		return true
	session.leave_room()
	if session.room_status().phase != "idle":
		fail("Session did not return to idle")
		return true
	print("NetPotatoProbe: PASS: packaged private adapter, owner metadata, seats=8, clients=1, local leave")
	OS.exit_code = 0
	return true


func _finalize() -> void:
	if session != null:
		session.shutdown()
		session.free()


func check_package() -> bool:
	var scene = load(MOD_ROOT + "ui/private_lobby.tscn")
	var scanner = load(MOD_ROOT + "session/manifest_scan.gd")
	if scene == null or not scene.can_instance() or scanner == null or not scanner.can_instance():
		return false
	var panel = scene.instance()
	if panel == null:
		return false
	var ready: bool = panel.has_method("bind_session") and panel.has_node("Frame/Body/Layout/Arena") and panel.get_node("Frame/Body/Layout/Arena").has_method("attach")
	panel.free()
	if not ready:
		return false
	var mods := {}
	mods[MOD_ID] = {"dir_path": MOD_ROOT}
	var scan = scanner.new({"mods": [{"id": MOD_ID}]}, mods)
	var timeout := OS.get_ticks_msec() + 5000
	while not scan.advance():
		if OS.get_ticks_msec() >= timeout:
			return false
	var digest: String = scan.manifest.mods[0].get("content", "")
	if not scan.error.empty() or digest.length() != 64:
		return false
	print("NetPotatoProbe: packaged lobby scene instantiated, Mod content=", digest)
	return true


func fail(message: String) -> void:
	if not failed:
		print("NetPotatoProbe: FAIL: ", message)
	failed = true
