extends Reference


static func relationship_for(steam: Object, peer_id: int) -> String:
	if steam != null and steam.has_method("getFriendRelationship"):
		var value = steam.call("getFriendRelationship", peer_id)
		if typeof(value) == TYPE_INT:
			if value == 0:
				return "none"
			if value == 3:
				return "friend"
	return "unknown"


static func netp_sample(session: Node) -> String:
	if not session.initialized or session.lobby_id <= 0:
		return ""
	var peers: Array = session.compatible_peers()
	if peers.empty() or peers.size() >= session.MAX_PLAYERS or not session._roster_matches(peers):
		return ""
	var status: Dictionary = session.room_status()
	if status.members.size() != peers.size():
		return ""
	var local := str(status.local_id)
	var roster := [local]
	var links := PoolStringArray()
	var relationship := "unknown"
	for member in status.members:
		if not member.ready or member.timeout or member.rtt_ms < 0:
			return ""
		roster.append(str(member.id))
		links.append("%s:%dms" % [member.route, member.rtt_ms])
		if peers.size() == 1:
			relationship = relationship_for(session.steam, member.id)
	roster.sort()
	var identity := str(session.lobby_id) + ":" + PoolStringArray(roster).join(":")
	var prefix := "SIMULATED "
	if Engine.has_singleton("Steam") and session.steam == Engine.get_singleton("Steam"):
		prefix = ""
	return "%sroom_sample=%s seat=%d/%d owner=%s relationship=%s links=[%s]" % [
		prefix, identity.sha256_text().left(16), roster.find(local) + 1, roster.size(),
		status.owner, relationship, links.join(",")]
