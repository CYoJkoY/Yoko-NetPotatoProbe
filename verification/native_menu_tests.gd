extends "lobby_ui_tests.gd"


func netp_run_test() -> void:
	create_timer(30.0).connect("timeout", self, "quit", [1])
	get_root().get_node("DebugService").disable_saving = true
	get_root().get_node("CursorManager").set_process(false)
	if OS.get_cmdline_args().has("--disable-mods"):
		load("res://mods-unpacked/Yoko-NetPotatoProbe/verification/isolated_ui_fixture.gd").mount(self)
	var scene := load("res://ui/menus/title_screen/title_screen.tscn").instance() as Control
	get_root().add_child(scene)
	set_current_scene(scene)
	for frame in range(10):
		yield(self, "idle_frame")
	yield(self, "idle_frame")
	var entry := get_root().get_node("ModLoader/Yoko-NetPotatoProbe")
	var menu := scene.get_node("Menus/MainMenu")
	var button := menu.start_button.get_parent().get_node("NetPotatoOnlineButton") as Button
	assert(button.is_visible_in_tree() and not button.disabled)
	assert(entry._lobby_session.initialized)
	yield(netp_click(button), "completed")
	yield(self, "idle_frame")
	if not scene.has_node("NetPotatoLobby"):
		print("NetPotatoProbe: FAIL: native press delay swallowed Online click")
		quit(1)
		return
	var panel := scene.get_node("NetPotatoLobby") as PopupPanel
	assert(panel.visible)
	yield(create_timer(0.4), "timeout")
	assert(panel.rect_position.x >= 16 and panel.rect_position.y >= 16)
	assert(panel.get_global_rect().get_center().distance_to(get_root().get_visible_rect().get_center()) <= 1)
	print("NetPotatoProbe: native first mouse click opened startup lobby")
	yield(netp_click(panel.get_node("Frame/Footer/Close")), "completed")
	yield(create_timer(0.16), "timeout")
	assert(panel.visible and panel.get_node("Dock/Beam").visible)
	yield(panel, "tree_exited")
	yield(self, "idle_frame")
	yield(create_timer(0.2), "timeout")
	button.grab_focus()
	netp_accept(true)
	yield(self, "idle_frame")
	netp_accept(false)
	yield(self, "idle_frame")
	assert(scene.has_node("NetPotatoLobby") and scene.get_node("NetPotatoLobby").visible)
	print("NetPotatoProbe: native keyboard accept reopened startup lobby")
	panel = scene.get_node("NetPotatoLobby") as PopupPanel
	panel.hide()
	yield(self, "idle_frame")
	yield(create_timer(0.2), "timeout")
	button.disconnect("pressed", button, "netp_open_private_lobby")
	button.connect("pressed", button, "netp_open_private_lobby")
	yield(netp_click(button), "completed")
	yield(self, "idle_frame")
	assert(button.disabled)
	assert(scene.has_node("NetPotatoLobby") and scene.get_node("NetPotatoLobby").visible)
	panel = scene.get_node("NetPotatoLobby") as PopupPanel
	panel.native_hidden = true
	panel.hide()
	panel.native_hidden = false
	entry.netp_open_lobby(scene)
	assert(panel.visible and scene.get_node("NetPotatoLobby") == panel)
	panel.hide()
	assert(panel.is_queued_for_deletion())
	var replacement: PopupPanel = entry.netp_open_lobby(scene)
	assert(replacement != null and replacement != panel and replacement.visible)
	replacement.hide()
	yield(self, "idle_frame")
	yield(create_timer(0.08), "timeout")
	var other_popup := PopupPanel.new()
	scene.add_child(other_popup)
	other_popup.popup(Rect2(0, 0, 200, 200))
	button.netp_open_private_lobby()
	yield(self, "idle_frame")
	assert(not scene.has_node("NetPotatoLobby"))
	other_popup.hide()
	other_popup.queue_free()
	button.netp_open_private_lobby()
	button.netp_set_available(false)
	button.emit_signal("pressed")
	yield(self, "idle_frame")
	assert(not scene.has_node("NetPotatoLobby"))
	button.netp_set_available(true)
	button.disabled = true
	button.netp_open_private_lobby()
	yield(self, "idle_frame")
	assert(not scene.has_node("NetPotatoLobby"))
	button.disabled = false
	button.netp_open_private_lobby()
	button.disabled = true
	yield(self, "idle_frame")
	assert(not scene.has_node("NetPotatoLobby"))
	button.disabled = false
	button.grab_focus()
	netp_accept(true)
	yield(self, "idle_frame")
	netp_accept(false)
	yield(self, "idle_frame")
	assert(scene.has_node("NetPotatoLobby") and scene.get_node("NetPotatoLobby").visible)
	scene.get_node("NetPotatoLobby").hide()
	yield(create_timer(0.08), "timeout")
	assert(button.has_focus())
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.scancode = KEY_ENTER
		key.physical_scancode = KEY_ENTER
		key.pressed = pressed
		Input.parse_input_event(key)
		yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(scene.has_node("NetPotatoLobby") and scene.get_node("NetPotatoLobby").visible)
	scene.get_node("NetPotatoLobby").hide()
	yield(create_timer(0.08), "timeout")
	for pressed in [true, false]:
		var joypad := InputEventJoypadButton.new()
		joypad.button_index = JOY_BUTTON_0
		joypad.pressed = pressed
		Input.parse_input_event(joypad)
		yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(scene.has_node("NetPotatoLobby") and scene.get_node("NetPotatoLobby").visible)
	print("NetPotatoProbe: native menu reversed signal order, modal guards and reopening passed")
	print("NetPotatoProbe: PASS Online activation through pointer, ui_accept, Enter and joypad button")
	quit(0)
