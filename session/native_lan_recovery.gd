extends Reference

const TIMEOUT_MS := 20000

var offer := {}
var members := []
var previous_owner := 0
var previous_room := 0
var deadline := 0


func configure(transport: Reference, peers: Array, now: int) -> bool:
	var plan: Dictionary = transport.recovery_offer
	var roster := peers + [transport.local_id]
	roster.sort()
	if transport.local_id == transport.owner or plan.empty() or plan.old_room != transport.room or plan.get("members", []) != roster:
		return false
	if not transport.owner in roster or not plan.owner in roster or plan.owner == transport.owner:
		return false
	offer = plan.duplicate(true)
	members = roster
	previous_owner = transport.owner
	members.erase(previous_owner)
	previous_room = transport.room
	deadline = now + TIMEOUT_MS
	return true


func ready(session: Node) -> bool:
	if session.lan == null or session.lobby_id == 0 or session.lobby_id == previous_room or session.room_owner_id() != offer.owner:
		return false
	var present: Array = session.compatible_peers() + [session.local_player_id()]
	present.sort()
	return present == members
