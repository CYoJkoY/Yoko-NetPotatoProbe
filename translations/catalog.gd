extends Reference

const LOCALES := ["en", "fr", "zh", "ja", "ko", "zh_TW", "ru", "pl", "es", "pt", "de", "tr", "it"]
const ROOT := "res://mods-unpacked/Yoko-NetPotatoProbe/translations/NetPotatoProbe."


static func install() -> void:
	var script = load("res://mods-unpacked/Yoko-NetPotatoProbe/translations/catalog.gd")
	if script.has_meta("installed"):
		return
	var resources := []
	for locale in LOCALES:
		var resource = load(ROOT + locale + ".translation")
		if not resource is Translation or resource.get_locale() != locale:
			push_error("NetPotatoProbe: invalid translation resource: " + locale)
			return
		resources.append(resource)
	for resource in resources:
		TranslationServer.add_translation(resource)
	script.set_meta("installed", true)


static func text(key: String) -> String:
	install()
	return TranslationServer.translate(key)


static func message(key: String, arguments: Array = []) -> String:
	return key if arguments.empty() else JSON.print([key, arguments])


static func resolve(message: String) -> String:
	if message.begins_with("NETP_"):
		return text(message)
	if not message.begins_with("[") or message.length() > 4096:
		return message
	var parsed := JSON.parse(message)
	if parsed.error != OK or not parsed.result is Array or parsed.result.size() != 2:
		return message
	var fields: Array = parsed.result
	if not fields[0] is String or not fields[0].begins_with("NETP_") or not fields[1] is Array:
		return message
	var pattern := text(fields[0])
	if pattern == fields[0]:
		return text("NETP_COMPAT_INVALID")
	var expected := pattern.count("%s") + pattern.count("%d")
	if fields[1].size() != expected:
		return text("NETP_COMPAT_INVALID")
	var cursor := 0
	for value in fields[1]:
		if not value is String and not value is int and not value is float:
			return text("NETP_COMPAT_INVALID")
		cursor = pattern.find("%", cursor)
		if pattern.substr(cursor, 2) == "%d" and not value is int and not value is float:
			return text("NETP_COMPAT_INVALID")
		cursor += 2
	return pattern % fields[1] if expected > 0 else pattern
