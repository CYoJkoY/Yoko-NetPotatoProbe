extends "res://ui/menus/run/base_selection.gd"


func _change_scene(path: String) -> void:
	if ProgressData.has_method("netp_setup_scene") and ProgressData.netp_setup_scene(path):
		return
	._change_scene(path)
