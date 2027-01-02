extends SceneTree

const Catalog = preload("../translations/catalog.gd")


func _init() -> void:
	call_deferred("run")


func run() -> void:
	get_root().get_node("CursorManager").set_process(false)
	var mod_root: String = get_script().resource_path.get_base_dir().get_base_dir()
	var csv: String = mod_root + "/translations/NetPotatoProbe.csv"
	var source := File.new()
	if source.open(csv, File.READ) != OK:
		quit(1)
		return
	var header := source.get_csv_line()
	var resources := []
	if header.size() != Catalog.LOCALES.size() + 1 or header[0] != "key":
		quit(1)
		return
	for column in range(1, header.size()):
		if not header[column] in Catalog.LOCALES:
			quit(1)
			return
		var resource := Translation.new()
		resource.set_locale(header[column])
		resources.append(resource)
	var keys := {}
	while not source.eof_reached():
		var row := source.get_csv_line()
		if row.size() == 1 and row[0].empty() and source.eof_reached():
			break
		if row.size() != header.size() or not row[0].begins_with("NETP_") or keys.has(row[0]):
			quit(1)
			return
		keys[row[0]] = true
		for column in range(1, row.size()):
			if row[column].strip_edges().empty():
				quit(1)
				return
			resources[column - 1].add_message(row[0], row[column])
	source.close()
	var snapshot := {"translations/NetPotatoProbe.csv": source.get_sha256(csv)}
	for resource in resources:
		var path: String = mod_root + "/translations/NetPotatoProbe." + resource.get_locale() + ".translation"
		if ResourceSaver.save(path, resource) != OK:
			quit(1)
			return
		snapshot["translations/NetPotatoProbe." + resource.get_locale() + ".translation"] = source.get_sha256(path)
	if source.open(mod_root + "/verification/translation_resources.json", File.WRITE) != OK:
		quit(1)
		return
	source.store_string(JSON.print(snapshot, "  ") + "\n")
	source.close()
	print("NetPotatoProbe: built %d keys in %d translation resources" % [keys.size(), resources.size()])
	quit()
