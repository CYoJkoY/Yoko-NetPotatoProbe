extends Reference

signal pose_changed(peer_id)

const Store = preload("checkpoint_store.gd")
const LinkProbe = preload("../session/link_probe.gd")
const Timeline = preload("enemy_timeline.gd")
const Appearance = preload("../ui/player_appearance.gd")
const PACKET := "netpotato_native_pose_v2"
const INTERVAL_MS := Timeline.INTERVAL_MS
const CONTACT_MAX_AGE_MS := 250
const TIMEOUT_MS := 1500
const MAX_COORD := 1000000

var checkpoint := ""
var poses := {}
var ghosts := {}
var defeated := {}
var appearances := {}
var character_names := {}
var _next_appearance := 0
var ghost_source: WeakRef
var _source: WeakRef
var _sequences := {}
var _sequence := 0
var _next_sample := 0
var _timelines := {}


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func configure(identity: String, source: Node2D, peers: Array) -> bool:
	if not checkpoint.empty() or not Store.is_digest(identity) or not is_instance_valid(source) or not source.is_inside_tree():
		return false
	checkpoint = identity
	_source = weakref(source)
	for peer_id in peers:
		_sequences[peer_id] = 0
	return true


func remove_peer(peer_id: int) -> void:
	poses.erase(peer_id)
	ghosts.erase(peer_id)
	defeated.erase(peer_id)
	appearances.erase(peer_id)
	character_names.erase(peer_id)
	_sequences.erase(peer_id)
	_timelines.erase(peer_id)


func sample(now: int) -> Dictionary:
	if _source == null or now < _next_sample:
		return {}
	_next_sample = Timeline.next_deadline(_next_sample, now, INTERVAL_MS)
	var player = _source.get_ref()
	if not is_instance_valid(player) or not player.is_inside_tree() or player.get_tree().paused:
		return {}
	var position: Vector2 = player.global_position.round()
	if player.dead and ghost_source != null:
		var ghost = ghost_source.get_ref()
		if is_instance_valid(ghost):
			position = ghost.global_position.round()
	if not _valid_coordinate(position.x) or not _valid_coordinate(position.y):
		return {}
	_sequence += 1
	var pose := {"type": PACKET, "checkpoint": checkpoint, "sequence": _sequence, "sample_ms": now, "x": position.x, "y": position.y, "alive": not player.dead}
	if now >= _next_appearance:
		_next_appearance = now + 1000
		var look := Appearance.capture(player)
		if not look.empty():
			pose["appearance"] = look
			var run = player.get_node_or_null("/root/RunData")
			if run != null and run.get_player_count() == 1 and run.get_player_character(0) != null:
				pose["character"] = run.get_player_character(0).name
	var shape: CollisionShape2D = player._hurtbox._collision
	if not player.dead and not shape.disabled and shape.shape is CircleShape2D:
		pose.hurt = [round(shape.global_position.x), round(shape.global_position.y), round(shape.shape.radius * abs(shape.global_scale.x))]
	return pose


func receive(peer_id: int, message: Dictionary, now: int, probe: Reference = null) -> bool:
	if not _sequences.has(peer_id) or message.get("type") != PACKET or message.get("checkpoint") != checkpoint:
		return false
	if not Store.valid_number(message.get("sequence"), _sequences[peer_id] + 1) or typeof(message.get("alive")) != TYPE_BOOL:
		return false
	if not LinkProbe.valid_stamp(message.get("sample_ms")) or not _valid_coordinate(message.get("x")) or not _valid_coordinate(message.get("y")):
		return false
	var timeline: Reference = _timelines.get(peer_id)
	if timeline != null and not timeline.accepts(message.sample_ms):
		return false
	var age: int = probe.packet_age(int(message.sample_ms), now) if probe != null else 0
	if age >= TIMEOUT_MS:
		return false
	var sampled_at := now - age
	var pose := {"position": Vector2(message.x, message.y), "seen": sampled_at, "expires": sampled_at + TIMEOUT_MS}
	if message.has("appearance"):
		if not Appearance.valid(message.appearance) or not message.get("character", "") is String or message.get("character", "").length() > 128:
			return false
	if message.has("hurt"):
		var hurt = message.hurt
		if not hurt is Array or hurt.size() != 3 or not _valid_coordinate(hurt[0]) or not _valid_coordinate(hurt[1]) or not Store.valid_number(hurt[2], 1) or hurt[2] > 512:
			return false
		if age < CONTACT_MAX_AGE_MS and message.alive:
			var circle := CircleShape2D.new()
			circle.radius = hurt[2]
			pose.circle = circle
			pose.transform = Transform2D(0.0, Vector2(hurt[0], hurt[1]))
			pose.contact_until = sampled_at + CONTACT_MAX_AGE_MS
	if message.has("appearance"):
		appearances[peer_id] = message.appearance
		character_names[peer_id] = message.get("character", "")
	_sequences[peer_id] = int(message.sequence)
	if message.alive:
		defeated.erase(peer_id)
		ghosts.erase(peer_id)
		poses[peer_id] = pose
		if timeline == null:
			timeline = Timeline.new()
			_timelines[peer_id] = timeline
		timeline.probe = probe
		timeline.push(int(message.sample_ms), now, {peer_id: pose})
	else:
		defeated[peer_id] = true
		ghosts[peer_id] = pose
		if not poses.erase(peer_id):
			return true
		_timelines.erase(peer_id)
	emit_signal("pose_changed", peer_id)
	return true


func prune(now: int) -> void:
	if not ghosts.empty():
		for peer_id in ghosts.keys():
			if now >= ghosts[peer_id].expires:
				ghosts.erase(peer_id)
	for peer_id in poses.keys():
		if now >= poses[peer_id].expires:
			poses.erase(peer_id)
			_timelines.erase(peer_id)
			emit_signal("pose_changed", peer_id)


func render_position(peer_id: int, now: int) -> Vector2:
	var timeline: Reference = _timelines.get(peer_id)
	if timeline == null:
		return poses[peer_id].position if poses.has(peer_id) else Vector2.ZERO
	timeline.playback(now)
	return timeline.position(peer_id)


func _valid_coordinate(value) -> bool:
	return Store.valid_number(value, -MAX_COORD) and value <= MAX_COORD
