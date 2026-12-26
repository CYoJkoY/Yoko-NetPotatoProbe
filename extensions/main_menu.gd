extends "res://ui/menus/pages/main_menu.gd"


func _ready() -> void:
	call_deferred("netp_add_online_button")


func netp_add_online_button() -> void:
	if not is_inside_tree():
		return
	var entry := get_node_or_null("/root/ModLoader/Yoko-NetPotatoProbe")
	if entry == null:
		return
	for anchor in [start_button, options_button, quit_button]:
		if is_instance_valid(anchor) and anchor is BaseButton and anchor.visible:
			if entry.netp_mount_online_button(self, anchor) != null:
				return
