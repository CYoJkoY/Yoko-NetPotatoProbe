extends "native_wave_tests.gd"

const OFFLINE_WEAPON := "res://weapons/ranged/pistol/1/pistol_data.tres"


func run_tests() -> void:
	if not OS.has_feature("editor") or OS.get_cmdline_args().has("--disable-mods"):
		quit(1)
		return
	create_timer(25.0).connect("timeout", self, "quit", [1])
	get_root().get_node("DebugService").disable_saving = true
	get_root().get_node("CursorManager").set_process(false)
	var previous := Node.new()
	get_root().add_child(previous)
	set_current_scene(previous)
	yield(self, "idle_frame")
	var run := get_root().get_node("RunData")
	var progress := get_root().get_node("ProgressData")
	var coop := get_root().get_node("CoopService")
	for count in [1, 2]:
		initialize_run(run)
		coop.connected_players = [[coop.KEYBOARD_REMAPPED_DEVICE_ID, coop.PlayerType.KEYBOARD_AND_MOUSE], [coop.GAMEPAD_REMAPPED_DEVICE_ID, coop.PlayerType.GAMEPAD_XBOX]] if count > 1 else []
		run.set_coop_run(count > 1)
		run.set_player_count(count, true)
		for index in count:
			run.add_character(load(CHARACTER), index)
			run.add_weapon(load(OFFLINE_WEAPON), index)
		var arena := load("res://main.tscn").instance() as Node
		arena.connect("tree_entered", self, "activate_arena", [arena], CONNECT_ONESHOT)
		get_root().add_child(arena)
		yield(self, "idle_frame")
		arena._wave_manager.set_physics_process(false)
		assert(not progress.netp_run_active() and not progress.netp_progress_isolated())
		assert(arena._players.size() == count and run.get_player_count() == count)
		arena._pause_menu.pause(0)
		assert(paused and not arena._pause_menu._netp_open)
		for pressed in [true, false]:
			var escape := InputEventKey.new()
			escape.scancode = KEY_ESCAPE
			escape.pressed = pressed
			Input.parse_input_event(escape)
			yield(self, "idle_frame")
		yield(self, "idle_frame")
		assert(not paused and not arena._pause_menu._netp_open)
		print("NetPotatoProbe: PASS offline original Main pause and resume players=", count)
		arena.queue_free()
		yield(self, "idle_frame")
		yield(self, "idle_frame")
		set_current_scene(previous)
	quit(0)


func activate_arena(arena: Node) -> void:
	set_current_scene(arena)
