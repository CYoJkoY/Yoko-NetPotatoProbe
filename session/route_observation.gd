extends Reference

const UNKNOWN := "unknown"
const DIRECT := "direct"
const RELAY := "relay"


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func _valid_flag(value) -> bool:
	return typeof(value) == TYPE_BOOL or (typeof(value) == TYPE_INT and value in [0, 1])


static func read(steam: Object, peer_id: int) -> Dictionary:
	var result := {"route": UNKNOWN, "source": "unverified", "active": false, "proven": false}
	if steam == null or peer_id <= 0 or not steam.has_method("getP2PSessionState"):
		return result
	var state = steam.getP2PSessionState(peer_id)
	if not state is Dictionary or not _valid_flag(state.get("connection_active")):
		return result
	result.active = bool(state.connection_active)
	if not result.active or not _valid_flag(state.get("using_relay")):
		return result
	result.route = RELAY if bool(state.using_relay) else DIRECT
	result.source = "Steam P2P session state"
	result.proven = true
	return result
