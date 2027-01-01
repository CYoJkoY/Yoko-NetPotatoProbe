extends Reference

const GROUP := "NetPotatoSyncV1"
const VERSION := 1


static func entry() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return null
	var nodes := tree.get_nodes_in_group(GROUP)
	return nodes[0] if not nodes.empty() and is_instance_valid(nodes[0]) else null


static func available() -> bool:
	return entry() != null


static func version() -> int:
	return VERSION


static func api_version() -> int:
	var node := entry()
	return node.netp_api_version() if node != null else VERSION


static func contract() -> Dictionary:
	var node := entry()
	return node.netp_api_contract() if node != null else {
		"api_version": VERSION,
		"protocol": "mod_state_v2",
		"transports": ["lan", "steam", "nat"],
		"max_players": 8,
		"max_channels": 32,
		"authoritative_host": true,
		"optional_channels": true
	}


static func session_info() -> Dictionary:
	var node := entry()
	return node.netp_session_info() if node != null else {"api_version": VERSION, "state": "offline"}


static func network_diagnostics() -> Dictionary:
	var node := entry()
	return node.netp_network_diagnostics() if node != null and node.has_method("netp_network_diagnostics") else {}


static func mark_appearance_dirty() -> bool:
	var node := entry()
	return node != null and node.has_method("netp_mark_appearance_dirty") and node.netp_mark_appearance_dirty()


static func is_online() -> bool:
	var node := entry()
	return node != null and node.netp_is_online()


static func is_room_owner() -> bool:
	var node := entry()
	return node != null and node.netp_is_room_owner()


static func local_player_id() -> int:
	var node := entry()
	return node.netp_local_player_id() if node != null else 0


static func room_owner_id() -> int:
	var node := entry()
	return node.netp_room_owner_id() if node != null else 0


static func peers() -> Array:
	var node := entry()
	return node.netp_peers() if node != null else []


static func register_channel(channel: String, schema: int) -> bool:
	var node := entry()
	return node != null and node.netp_register_channel(channel, schema)


static func bind_state(channel: String, schema: int, source: Object, getter: String, applier = null, setter := "", event_driven := false) -> bool:
	var node := entry()
	if node == null:
		return false
	if event_driven and not node.has_method("netp_mark_state_dirty"):
		return false
	if node.has_method("netp_mark_state_dirty"):
		return node.netp_bind_state(channel, schema, source, getter, applier, setter, event_driven)
	return node.netp_bind_state(channel, schema, source, getter, applier, setter)


static func mark_state_dirty(channel: String) -> bool:
	var node := entry()
	return node != null and node.has_method("netp_mark_state_dirty") and node.netp_mark_state_dirty(channel)


static func unbind_state(channel: String) -> void:
	var node := entry()
	if node != null:
		node.netp_unbind_state(channel)


static func publish(channel: String, data: Dictionary) -> bool:
	var node := entry()
	return node != null and node.netp_publish_state(channel, data)


static func read(channel: String) -> Dictionary:
	var node := entry()
	return node.netp_read_state(channel) if node != null else {}


static func connect_state(target: Object, method: String) -> bool:
	var node := entry()
	if node == null or not is_instance_valid(target) or not target.has_method(method):
		return false
	return node.is_connected("netp_state_received", target, method) or node.connect("netp_state_received", target, method) == OK
