extends Reference

const I18n = preload("../translations/catalog.gd")

const EXTENSIONS := ["gd", "gdc", "cs", "dll", "tres", "res", "tscn", "scn", "json", "cfg"]

var manifest: Dictionary
var error := ""
var index := 0
var roots := {}
var pending := []
var hashes := {}
var started := false


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _init(source: Dictionary, mod_data: Dictionary) -> void:
	manifest = source.duplicate(true)
	for entry in manifest.mods:
		roots[entry.id] = mod_data[entry.id].dir_path


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func advance() -> bool:
	var deadline := OS.get_ticks_usec() + 3000
	while index < manifest.mods.size() and error.empty():
		var entry: Dictionary = manifest.mods[index]
		if not started:
			pending.append("")
			started = true
		if pending.empty():
			if not hashes.has("mod_main.gd") or not hashes.has("manifest.json"):
				error = I18n.message("NETP_ERR_MOD_MISSING", [entry.id])
				return true
			entry.content = JSON.print(hashes, "", true).sha256_text()
			hashes.clear()
			index += 1
			started = false
		else:
			var relative: String = pending.pop_back()
			if entry.id == "Yoko-NetPotatoProbe" and relative == "verification/":
				continue
			var path: String = roots[entry.id].plus_file(relative)
			if relative.empty() or relative.ends_with("/"):
				if not _list_files(path, relative):
					error = I18n.message("NETP_ERR_MOD_READ", [entry.id])
			else:
				var digest := File.new().get_sha256(path)
				if digest.empty():
					error = I18n.message("NETP_ERR_MOD_READ", [entry.id + "/" + relative])
				hashes[relative] = digest
		if OS.get_ticks_usec() >= deadline:
			break
	return not error.empty() or index == manifest.mods.size()


func _list_files(path: String, relative: String) -> bool:
	var directory := Directory.new()
	if directory.open(path) != OK or directory.list_dir_begin(true, false) != OK:
		return false
	var filename := directory.get_next()
	while not filename.empty():
		if not (relative.empty() and filename in [".azflow", ".git"]):
			if directory.current_is_dir():
				pending.append(relative + filename + "/")
			elif filename.get_extension().to_lower() in EXTENSIONS:
				pending.append(relative + filename)
		filename = directory.get_next()
	directory.list_dir_end()
	return true
