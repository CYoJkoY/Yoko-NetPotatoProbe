extends Reference


static func mount(tree: SceneTree) -> void:
	load("res://addons/mod_loader/internal/script_extension.gd").apply_extension("res://mods-unpacked/Yoko-NetPotatoProbe/extensions/main_menu.gd")
	var manifest_file := File.new()
	assert(manifest_file.open("res://mods-unpacked/Yoko-NetPotatoProbe/manifest.json", File.READ) == OK)
	var manifest: Dictionary = JSON.parse(manifest_file.get_as_text()).result
	manifest_file.close()
	var mods := {"Yoko-NetPotatoProbe": {
		"is_active": true,
		"is_loadable": true,
		"manifest": manifest,
		"dir_path": "res://mods-unpacked/Yoko-NetPotatoProbe",
	}}
	var entry := load("res://mods-unpacked/Yoko-NetPotatoProbe/mod_main.gd").new() as Node
	entry.name = "Yoko-NetPotatoProbe"
	tree.get_root().get_node("ModLoader").add_child(entry)
	entry.netp_probe_report_steam_api(mods)
