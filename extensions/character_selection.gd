extends "res://ui/menus/run/character_selection.gd"


func _go_back() -> void:
	if ProgressData.has_method("netp_setup_scene") and ProgressData.netp_setup_scene(MenuData.title_screen_scene):
		return
	._go_back()
