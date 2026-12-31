extends SceneTree

const Fixture = preload("lan_soak_fixture.gd")


func _init() -> void:
	call_deferred("run")


func run() -> void:
	get_root().get_node("CursorManager").set_process(false)
	quit(0 if Fixture.new().run() else 1)
