extends MainLoop

const Fixture = preload("lan_soak_fixture.gd")


func _initialize() -> void:
	OS.exit_code = 1
	if Fixture.new().run():
		OS.exit_code = 0


func _idle(_delta: float) -> bool:
	return true
