extends "lobby_ui_tests.gd"


func netp_run_test() -> void:
	create_timer(30.0).connect("timeout", self, "quit", [1])
	get_root().get_node("DebugService").disable_saving = true
	get_root().get_node("CursorManager").set_process(false)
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
	assert(scene.has_node("NetPotatoLobby"))
	var panel := scene.get_node("NetPotatoLobby") as PopupPanel
	assert(panel.visible)
	assert(abs(panel.rect_position.x) <= 1 and abs(panel.rect_position.y) <= 1)
	assert(abs(panel.rect_size.x - get_root().get_visible_rect().size.x) <= 1)
	assert(abs(panel.rect_size.y - get_root().get_visible_rect().size.y) <= 1)
	print("NetPotatoProbe: native first mouse click opened startup lobby")
	panel.hide()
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
	yield(netp_click(button), "completed")
	yield(self, "idle_frame")
	assert(button.disabled)
	assert(scene.has_node("NetPotatoLobby") and scene.get_node("NetPotatoLobby").visible)
	print("NetPotatoProbe: native menu cooldown cannot swallow lobby activation")
	quit(0)
