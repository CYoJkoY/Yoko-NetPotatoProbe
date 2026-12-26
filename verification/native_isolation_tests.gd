extends SceneTree


class LateWriter:
	extends Node
	var progress: Node

	func _exit_tree() -> void:
		progress.killed_enemies["netpotato-late-exit"] = 99


func _init() -> void:
	call_deferred("run_tests")


func run_tests() -> void:
	if not OS.has_feature("editor") or Engine.has_singleton("Steam") or OS.get_cmdline_args().has("--disable-mods"):
		quit(1)
		return
	create_timer(15.0).connect("timeout", self, "quit", [1])
	var debug := get_root().get_node("DebugService")
	debug.disable_saving = true
	var progress := get_root().get_node("ProgressData")
	var run := get_root().get_node("RunData")
	assert(progress.has_method("netp_begin_isolation"))
	var previous := Node.new()
	get_root().add_child(previous)
	set_current_scene(previous)
	yield(self, "idle_frame")
	var original_data: Dictionary = progress.data
	var original_kills: Dictionary = progress.killed_enemies
	var original_save: Dictionary = progress.saved_run_state
	var original_players: Array = run.players_data
	var original_start: Dictionary = run.start_wave_state
	var original_wave: int = run.current_wave
	var serialized_data := JSON.print(original_data)
	var serialized_kills := JSON.print(original_kills)
	var serialized_save := JSON.print(original_save)
	var serialized_start := JSON.print(original_start)
	assert(not progress.netp_begin_isolation(null))
	assert(progress.netp_begin_isolation(previous))
	assert(not progress.netp_begin_isolation(previous))
	progress.data["netpotato-nested-test"] = {"values": [1, 2]}
	progress.killed_enemies["netpotato-isolation-test"] = 12
	progress.saved_run_state["netpotato-isolation-test"] = {"gold": 77}
	run.start_wave_state.clear()
	run.current_wave = 7
	run.players_data.clear()
	get_root().get_node("ChallengeService").register_jungle_kill("netpotato-isolation-test")
	progress.save()
	progress.reset_and_save_run_state({})
	assert(JSON.print(original_data) == serialized_data and JSON.print(original_kills) == serialized_kills)
	assert(JSON.print(original_save) == serialized_save and JSON.print(original_start) == serialized_start)
	assert(progress.netp_end_isolation())
	assert(run.current_wave == original_wave and run.players_data == original_players)
	assert(JSON.print(progress.data) == serialized_data and JSON.print(progress.killed_enemies) == serialized_kills)
	assert(JSON.print(progress.saved_run_state) == serialized_save and JSON.print(run.start_wave_state) == serialized_start)
	progress.saved_run_state["netpotato-reference-test"] = true
	assert(original_save.has("netpotato-reference-test"))
	progress.saved_run_state.erase("netpotato-reference-test")
	print("NetPotatoProbe: PASS isolation preserves original references, nested progress, solo run and pending save")
	assert(progress.netp_begin_isolation(previous))
	var writer := LateWriter.new()
	writer.progress = progress
	previous.add_child(writer)
	progress._netp_arena = weakref(writer)
	assert(not progress.netp_end_isolation())
	progress.netp_cancel_isolation()
	assert(progress.netp_progress_isolated() and writer.is_queued_for_deletion())
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(not progress.netp_progress_isolated())
	assert(JSON.print(progress.killed_enemies) == serialized_kills and not original_kills.has("netpotato-late-exit"))
	assert(progress.netp_begin_isolation(previous))
	var replacement := Node.new()
	get_root().add_child(replacement)
	set_current_scene(replacement)
	previous.queue_free()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(not progress.netp_progress_isolated() and JSON.print(progress.data) == serialized_data)
	print("NetPotatoProbe: PASS cancellation waits for late scene writes and restores after owner destruction")
	quit(0)
