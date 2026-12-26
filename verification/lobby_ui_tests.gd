extends SceneTree

const SessionTests = preload("private_lobby_session_tests.gd")
const PrivateLobbySession = preload("../session/private_lobby_session.gd")


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _init() -> void:
	call_deferred("netp_run_test")


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_send_key(key: int) -> void:
	var event := InputEventKey.new()
	event.scancode = key
	event.physical_scancode = key
	event.pressed = true
	get_root().unhandled_input(event)


func netp_hold_reveal(pressed: bool) -> void:
	var event := InputEventAction.new()
	event.action = "ui_accept"
	event.pressed = pressed
	Input.parse_input_event(event)


func netp_run_test() -> void:
	create_timer(60.0).connect("timeout", self, "quit", [1])
	var scene := Control.new()
	get_root().add_child(scene)
	set_current_scene(scene)
	yield(self, "idle_frame")
	assert(not Engine.has_singleton("Steam"))
	var entry := get_root().get_node_or_null("ModLoader/Yoko-NetPotatoProbe")
	if entry == null:
		print("NetPotatoProbe: FAIL: lobby UI test requires Mod Loader and Yoko-NetPotatoProbe enabled")
		quit(1)
		return
	assert(not entry.is_processing_unhandled_key_input())
	var steam := SessionTests.FakeSteam.new()
	steam.local_id = 76561198000000001
	steam.owner_id = steam.local_id
	steam.connection = {"connection_active": 1, "using_relay": 1}
	var session := PrivateLobbySession.new()
	session.practice_folder = ""
	assert(session.initialize_for_game(steam, str(steam.local_id), {}))
	entry.add_child(session)
	entry._lobby_session = session
	entry.set_process_unhandled_key_input(true)
	scene.theme = load("res://resources/themes/base_theme.tres")
	var menus := Control.new()
	menus.name = "Menus"
	scene.add_child(menus)
	var main := VBoxContainer.new()
	main.name = "MainMenu"
	menus.add_child(main)
	netp_send_key(KEY_F6)
	yield(self, "idle_frame")
	assert(not scene.has_node("NetPotatoLobby"))
	scene.filename = "res://ui/menus/title_screen/title_screen.tscn"
	main.hide()
	netp_send_key(KEY_F6)
	yield(self, "idle_frame")
	assert(not scene.has_node("NetPotatoLobby"))
	main.show()
	assert(main.is_visible_in_tree() and entry.is_processing_unhandled_key_input())
	assert(not get_root().gui_has_modal_stack() and get_current_scene() == scene)
	netp_send_key(KEY_F7)
	netp_send_key(KEY_F8)
	assert(not scene.has_node("NetPotatoLobby"))
	netp_send_key(KEY_F6)
	yield(self, "idle_frame")
	var panel := scene.get_node("NetPotatoLobby")
	assert(panel.visible and get_root().gui_has_modal_stack())
	var scan_started := OS.get_ticks_msec()
	while panel.scan != null:
		if OS.get_ticks_msec() - scan_started > 45000:
			print("NetPotatoProbe: FAIL: manifest scan timed out after ", panel.scan.index, " of ", panel.scan.manifest.mods.size(), " Mods")
			quit(1)
			return
		assert(not panel.get_node("Padding/Layout/Actions/Create").visible)
		yield(self, "idle_frame")
	assert(panel.scan_error.empty() and panel.get_node("Padding/Layout/Actions/Create").visible)
	assert(session.local_manifest.mods.size() > 0)
	for mod_entry in session.local_manifest.mods:
		assert(mod_entry.content.length() == 64)
	print("NetPotatoProbe: scanned active Mods: ", session.local_manifest.mods.size(), " in ms: ", OS.get_ticks_msec() - scan_started)
	assert(steam.created_limit == 0)
	var key_field := panel.get_node("Padding/Layout/Key")
	assert(key_field.secret and key_field.is_visible_in_tree())
	key_field.text = PrivateLobbySession.RoomKey.generate()
	panel.on_create_pressed()
	assert(steam.created_limit == 8 and steam.created_type == 0)
	session.on_lobby_created(1, 700)
	steam.members.append(steam.local_id)
	for number in range(1, 8):
		var peer_id := steam.local_id + number
		steam.members.append(peer_id)
		SessionTests.netp_offer(session, peer_id)
		session._handle_payload(peer_id, SessionTests.netp_decision(session, peer_id))
		session.peer_states[peer_id].probe.rtt_ms = 1234
	panel.refresh()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(key_field.text.empty() and not key_field.is_visible_in_tree())
	var reveal := panel.get_node("Padding/Layout/OwnerKey/Reveal")
	var value := panel.get_node("Padding/Layout/OwnerKey/Value")
	assert(reveal.is_visible_in_tree() and value.text.empty())
	reveal.grab_focus()
	assert(reveal.has_focus())
	netp_hold_reveal(true)
	yield(self, "idle_frame")
	panel.refresh()
	assert(not value.text.empty() and value.text == session.owner_key())
	netp_hold_reveal(false)
	yield(self, "idle_frame")
	assert(value.text.empty())
	netp_hold_reveal(true)
	yield(self, "idle_frame")
	assert(not value.text.empty())
	panel.notification(MainLoop.NOTIFICATION_WM_FOCUS_OUT)
	assert(value.text.empty())
	netp_hold_reveal(false)
	print("NetPotatoProbe: masked key input, hold, release and focus loss passed")
	var members := panel.get_node("Padding/Layout/Members")
	assert("1234 ms" in members.text)
	assert(members.get_line_count() == 7)
	assert(members.get_visible_line_count() >= 7)
	var resume := panel.get_node("Padding/Layout/Actions/Resume")
	assert(resume.visible and not resume.disabled)
	assert(not panel.get_node("Padding/Layout/Native").visible)
	assert(get_root().get_visible_rect().encloses(panel.get_global_rect()))
	print("NetPotatoProbe: simulated lobby dimensions ", panel.rect_size)
	panel.on_practice_pressed()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var arena := panel.get_node("Padding/Layout/Arena")
	assert(arena.visible and arena.live == session.live)
	assert(not resume.visible)
	assert(arena.potato != null and arena.alien != null and arena.pistol != null)
	assert(not members.visible and not panel.get_node("Padding/Layout/Peer").visible)
	assert(get_root().get_visible_rect().encloses(panel.get_global_rect()))
	assert(panel.get_global_rect().encloses(arena.get_global_rect()))
	assert("等待成员确认" in arena.hud(OS.get_ticks_msec()))
	assert(session.live.frame.players.size() == 8)
	var report: String = session.diagnostic_status(session.room_status())
	assert(report.count("relay:pong") == 7 and "epoch=1" in report and "present=8" in report)
	for member in steam.members:
		assert(not str(member) in report)
	print("NetPotatoProbe: simulated arena dimensions ", panel.rect_size)
	panel.on_practice_pressed()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(not arena.visible and arena.live == null and members.visible)
	assert(session.live != null and session.lobby_id == 700)
	panel.hide()
	yield(self, "idle_frame")
	assert(steam.left_lobby == 700 and not get_root().gui_has_modal_stack())
	assert(not scene.has_node("NetPotatoLobby"))
	assert(session.create_private_room())
	session.on_lobby_created(1, 701)
	entry.remove_child(session)
	assert(steam.left_lobby == 701 and not session.initialized)
	for signal_name in session.STEAM_SIGNALS:
		assert(not steam.is_connected(signal_name, session, "on_%s" % signal_name))
	entry._lobby_session = null
	entry.set_process_unhandled_key_input(false)
	session.free()
	print("NetPotatoProbe: simulated menu input, eight-seat layout and exit passed")
	quit(0)
