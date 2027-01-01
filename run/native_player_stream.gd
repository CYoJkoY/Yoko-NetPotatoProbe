extends Reference

signal pose_changed(peer_id)

const Store = preload("checkpoint_store.gd")
const LinkProbe = preload("../session/link_probe.gd")
const Timeline = preload("player_timeline.gd")
const Schedule = preload("enemy_timeline.gd")
const Movement = preload("native_movement.gd")
const Appearance = preload("../ui/player_appearance.gd")
const PACKET := "netpotato_native_pose_v2"
const ACK_PACKET := "netpotato_native_move_ack_v1"
const APPEARANCE_PACKET := "netpotato_native_appearance_v1"
const INTERVAL_MS := Timeline.INTERVAL_MS
const CONTACT_MAX_AGE_MS := 250
const TIMEOUT_MS := 1500
const MAX_COORD := 1000000
const APPEARANCE_SCAN_MS := 5000

var checkpoint := ""
var poses := {}
var ghosts := {}
var defeated := {}
var appearances := {}
var character_names := {}
var _next_appearance := 0
var _local_appearance := {}
var _appearance_payload := ""
var _appearance_epoch := ""
var _appearance_delivered := {}
var _contact_circles := {}
var ghost_source: WeakRef
var _source: WeakRef
var _sequences := {}
var _sequence := 0
var _next_sample := 0
var _timelines := {}
var _appearance_sequences := {}
var movement := Movement.new()
var _local_id := 0
var _authority := 0
var _bounds := Rect2()
var _constrain := false
var _authority_states := {}
var _pending_ack := {}
var _ack_receipt := 0
var _was_alive := true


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
	_appearance_sequences.erase(peer_id)
	_authority_states.erase(peer_id)
	_appearance_delivered.erase(peer_id)
	_contact_circles.erase(peer_id)


func mark_appearance_dirty() -> void:
	_next_appearance = 0


func appearance_payload(epoch: String) -> String:
	if _local_appearance.empty():
		return ""
	if _appearance_payload.empty() or _appearance_epoch != epoch:
		_appearance_epoch = epoch
		_appearance_delivered.clear()
		var message := _local_appearance.duplicate()
		message.epoch = epoch
		_appearance_payload = JSON.print(message)
	return _appearance_payload


func needs_appearance(peer_id: int) -> bool:
	return not _local_appearance.empty() and not _appearance_delivered.has(peer_id)


func appearance_sent(peer_id: int) -> void:
	_appearance_delivered[peer_id] = true


func enable_movement(local_id: int, authority: int, bounds: Rect2, constrain: bool) -> void:
	_local_id = local_id
	_authority = authority
	_bounds = bounds
	_constrain = constrain
	var player = _source.get_ref()
	movement.reset(player.global_position)


func capture_movement() -> void:
	if _authority <= 0 or _local_id == _authority or _source == null:
		return
	var player = _source.get_ref()
	if not is_instance_valid(player) or not player.is_inside_tree() or player.get_tree().paused:
		return
	if player.dead or not _was_alive:
		if _was_alive == player.dead:
			movement.reset(player.global_position)
		_pending_ack.clear()
		_was_alive = not player.dead
		return
	movement.record(player.global_position)
	if not _pending_ack.empty():
		if movement.reconcile(_pending_ack, _bounds, _constrain):
			player.global_position = movement.position()
		_pending_ack.clear()


func receive_ack(peer_id: int, message: Dictionary) -> bool:
	if _authority <= 0 or _local_id == _authority or peer_id != _authority or message.get("type") != ACK_PACKET or message.get("checkpoint") != checkpoint:
		return false
	if message.get("generation") != movement.generation or not Movement.serial(message.get("sequence"), movement.acknowledged) or message.sequence > movement.sequence or not Movement.serial(message.get("receipt"), _ack_receipt + 1):
		return false
	if not Movement.coordinate(message.get("x")) or not Movement.coordinate(message.get("y")):
		return false
	_ack_receipt = int(message.receipt)
	_pending_ack = message
	return true


func movement_ack(peer_id: int) -> Dictionary:
	if _local_id != _authority or not _authority_states.has(peer_id):
		return {}
	var state: Dictionary = _authority_states[peer_id]
	if state.get("confirmed", false):
		return {}
	return {"type": ACK_PACKET, "checkpoint": checkpoint, "generation": state.generation, "sequence": state.sequence, "receipt": _sequences[peer_id], "x": state.position.x, "y": state.position.y}


func sample(now: int) -> Dictionary:
	if _source == null or now < _next_sample:
		return {}
	_next_sample = Schedule.next_deadline(_next_sample, now, INTERVAL_MS)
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
	if _authority > 0 and _local_id != _authority and not player.dead:
		pose["movement"] = movement.packet(Movement.WIRE_COMMANDS)
		pose.movement["borders"] = _constrain
	if now >= _next_appearance:
		_next_appearance = now + APPEARANCE_SCAN_MS
		var look := Appearance.capture(player)
		if not look.empty():
			var character := ""
			var run = player.get_node_or_null("/root/RunData")
			if run != null and run.get_player_count() == 1 and run.get_player_character(0) != null:
				character = run.get_player_character(0).name
			if look != _local_appearance.get("appearance", []) or character != _local_appearance.get("character", ""):
				_local_appearance = {"type": APPEARANCE_PACKET, "checkpoint": checkpoint, "sequence": _sequence, "appearance": look, "character": character}
				_appearance_payload = ""
				_appearance_delivered.clear()
				pose["appearance"] = look
				pose["character"] = character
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
			var circle: CircleShape2D = _contact_circles.get(peer_id)
			if circle == null or circle.radius != hurt[2]:
				circle = CircleShape2D.new()
				circle.radius = hurt[2]
			pose.circle = circle
			pose.transform = Transform2D(0.0, Vector2(hurt[0], hurt[1]))
			pose.contact_until = sampled_at + CONTACT_MAX_AGE_MS
	if _authority > 0 and _local_id == _authority and message.alive:
		var commands = message.get("movement", {})
		if not commands is Dictionary:
			return false
		var constrain: bool = _constrain and commands.get("borders", true) == true
		var state := Movement.advance(_authority_states.get(peer_id, {}), commands, _bounds, constrain)
		if state.empty():
			return false
		state["confirmed"] = commands.base == state.sequence and state.position.is_equal_approx(Vector2(commands.origin[0], commands.origin[1]))
		_authority_states[peer_id] = state
		if pose.has("transform"):
			pose.transform.origin += state.position - pose.position
		pose.position = state.position
	if message.has("appearance"):
		appearances[peer_id] = message.appearance
		character_names[peer_id] = message.get("character", "")
		_appearance_sequences[peer_id] = int(message.sequence)
	_sequences[peer_id] = int(message.sequence)
	if pose.has("circle"):
		_contact_circles[peer_id] = pose.circle
	if message.alive:
		defeated.erase(peer_id)
		ghosts.erase(peer_id)
		poses[peer_id] = pose
		if timeline == null:
			timeline = Timeline.new()
			_timelines[peer_id] = timeline
		timeline.probe = probe
		timeline.push(int(message.sample_ms), now, pose.position)
	else:
		defeated[peer_id] = true
		ghosts[peer_id] = pose
		if not poses.erase(peer_id):
			return true
		_timelines.erase(peer_id)
	emit_signal("pose_changed", peer_id)
	return true


func receive_appearance(peer_id: int, message: Dictionary) -> bool:
	if not _sequences.has(peer_id) or message.get("type") != APPEARANCE_PACKET or message.get("checkpoint") != checkpoint:
		return false
	if not Movement.serial(message.get("sequence"), _appearance_sequences.get(peer_id, 0) + 1) or not Appearance.valid(message.get("appearance", {})):
		return false
	if not message.get("character", "") is String or message.get("character", "").length() > 128:
		return false
	_appearance_sequences[peer_id] = int(message.sequence)
	appearances[peer_id] = message.appearance
	character_names[peer_id] = message.get("character", "")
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
			_appearance_delivered.erase(peer_id)
			_contact_circles.erase(peer_id)
			_timelines.erase(peer_id)
			emit_signal("pose_changed", peer_id)


func render_position(peer_id: int, now: int) -> Vector2:
	var timeline: Reference = _timelines.get(peer_id)
	if timeline == null:
		return poses[peer_id].position if poses.has(peer_id) else Vector2.ZERO
	return timeline.render(now)


func _valid_coordinate(value) -> bool:
	return Store.valid_number(value, -MAX_COORD) and value <= MAX_COORD
