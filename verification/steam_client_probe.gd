extends MainLoop

const SteamApiInventory = preload("../steam_api_inventory.gd")
const PrivateLobbySpike = preload("private_lobby_spike.gd")

var spike: Reference


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _initialize() -> void:
	if not Engine.has_singleton("Steam"):
		print("NetPotatoProbe: Steam singleton unavailable")
		OS.exit_code = 1
		return

	var steam = Engine.get_singleton("Steam")
	var arguments := OS.get_cmdline_args()
	if not ("--netpotato-host" in arguments or "--netpotato-guest" in arguments):
		print("NetPotatoProbe: ", SteamApiInventory.describe_steam_api(steam))
		return

	spike = PrivateLobbySpike.new()
	spike.start(steam, arguments)


func _idle(_delta: float) -> bool:
	return spike == null or spike.poll()


func _finalize() -> void:
	if spike != null:
		spike.close()
