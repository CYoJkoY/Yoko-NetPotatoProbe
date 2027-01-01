extends SceneTree

const Catalog = preload("../translations/catalog.gd")
const CSV := "res://mods-unpacked/Yoko-NetPotatoProbe/translations/NetPotatoProbe.csv"


func _init() -> void:
	call_deferred("run")


func run() -> void:
	get_root().get_node("CursorManager").set_process(false)
	Catalog.install()
	var original := TranslationServer.get_locale()
	var source := File.new()
	assert(source.open(CSV, File.READ) == OK)
	var header := source.get_csv_line()
	assert(header.size() == 14)
	var resources := []
	for column in range(1, header.size()):
		var resource = load(Catalog.ROOT + header[column] + ".translation")
		assert(resource is Translation)
		assert(resource.get_locale() == header[column])
		resources.append(resource)
	var count := 0
	while not source.eof_reached():
		var row := source.get_csv_line()
		if row.size() == 1 and row[0].empty() and source.eof_reached():
			break
		assert(row.size() == 14)
		for column in range(1, row.size()):
			assert(resources[column - 1].get_message(row[0]) == row[column])
			TranslationServer.set_locale(header[column])
			assert(Catalog.text(row[0]) == row[column])
		count += 1
	source.close()
	for resource in resources:
		assert(resource.get_message_list().size() == count)
	for locale in Catalog.LOCALES:
		TranslationServer.set_locale(locale)
		var message := Catalog.message("NETP_COMPAT_VERSION", ["test-mod", "1", "2"])
		assert(Catalog.resolve(message) == Catalog.text("NETP_COMPAT_VERSION") % ["test-mod", "1", "2"])
		assert(Catalog.resolve(Catalog.message("NETP_MATCH_HOST", [2, 5])) == Catalog.text("NETP_MATCH_HOST") % [2, 5])
		assert(Catalog.resolve(Catalog.message("NETP_MATCH_HOST", [2])) == Catalog.text("NETP_COMPAT_INVALID"))
		assert(Catalog.resolve(Catalog.message("NETP_MATCH_HOST", [{}, 1])) == Catalog.text("NETP_COMPAT_INVALID"))
		assert(Catalog.resolve(Catalog.message("NETP_MATCH_HOST", ["invalid", 1])) == Catalog.text("NETP_COMPAT_INVALID"))
		assert(Catalog.resolve(Catalog.message("NETP_UNKNOWN_KEY", [1])) == Catalog.text("NETP_COMPAT_INVALID"))
		assert(Catalog.resolve("NETP_ERR_JOIN") == Catalog.text("NETP_ERR_JOIN"))
	Catalog.install()
	TranslationServer.set_locale(original)
	print("NetPotatoProbe: thirteen-locale resources and message formatting passed (%d keys)" % count)
	quit()
