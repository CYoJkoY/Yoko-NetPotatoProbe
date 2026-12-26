extends Reference

const NETWORK_HINTS := ["lobby", "p2p", "network", "relay", "invite", "session", "socket", "join_requested", "callback", "connection", "messagetouser", "messagesonchannel", "getfriendrelationship"]


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func describe_steam_api(steam: Object) -> String:
	var version := "unknown"
	if steam.has_method("get_godotsteam_version"):
		version = str(steam.call("get_godotsteam_version"))
	return JSON.print({
		"binding_version": version,
		"methods": describe_network_entries(steam.get_method_list()),
		"signals": describe_network_entries(steam.get_signal_list()),
	})


static func describe_network_entries(entries: Array) -> Array:
	var result := []
	for entry in entries:
		var entry_name: String = entry.name
		if not matches_network_hint(entry_name):
			continue
		var arguments := []
		for argument in entry.args:
			var argument_name := str(argument.name)
			if argument_name.empty():
				argument_name = "arg%d" % (arguments.size() + 1)
			arguments.append("%s:%s" % [argument_name, argument.type])
		result.append("%s(%s)" % [entry_name, PoolStringArray(arguments).join(", ")])
	result.sort()
	return result


static func matches_network_hint(entry_name: String) -> bool:
	var normalized_name := entry_name.to_lower()
	for hint in NETWORK_HINTS:
		if normalized_name.find(hint) >= 0:
			return true
	return false
