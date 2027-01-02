extends Reference

const Code = preload("invitation_code.gd")
const ARGUMENT := "--netpotato-invite="
const STEAM_LIMIT := 256


static func command_line(code: String) -> String:
	var value := ARGUMENT + code
	return value if value.to_utf8().size() < STEAM_LIMIT and not Code.decode(code).empty() else ""


static func from_arguments(arguments: Array) -> String:
	for argument in arguments:
		var value := str(argument).strip_edges().trim_prefix('"').trim_suffix('"')
		if value.begins_with(ARGUMENT):
			value = value.substr(ARGUMENT.length())
		if not Code.decode(value).empty():
			return value
	return ""


static func from_command_line(value: String) -> String:
	if value.length() > 8192:
		return ""
	return from_arguments(Array(value.replace("\t", " ").replace("\n", " ").replace("\r", " ").split(" ", false)))


static func lobby_from_arguments(arguments: Array) -> int:
	for index in range(arguments.size() - 1):
		if str(arguments[index]).strip_edges() == "+connect_lobby":
			var value := str(arguments[index + 1]).strip_edges().trim_prefix('"').trim_suffix('"')
			if value.is_valid_integer() and value == str(int(value)) and int(value) > 0:
				return int(value)
	return 0


static func lobby_from_command_line(value: String) -> int:
	if value.length() > 8192:
		return 0
	return lobby_from_arguments(Array(value.replace("\t", " ").replace("\n", " ").replace("\r", " ").split(" ", false)))
