extends Node

var stream: Reference


func _physics_process(_delta: float) -> void:
	if stream != null:
		stream.capture_movement()
