extends "native_wave_tests.gd"

const Movement = preload("../run/native_movement.gd")
const PlayerTimeline = preload("../run/player_timeline.gd")
const Recorder = preload("../run/native_movement_recorder.gd")
const BOX := Rect2(0, 0, 100, 100)

class MovingPlayer:
	extends Node2D
	var dead := false
	var side_effects := 0
	var _hurtbox: Node2D

	func _init() -> void:
		_hurtbox = PredictionHurtbox.new()
		add_child(_hurtbox)

class PredictionHurtbox:
	extends Node2D
	var _collision := CollisionShape2D.new()

	func _init() -> void:
		_collision.shape = CircleShape2D.new()
		_collision.shape.radius = 8
		add_child(_collision)

class Clock:
	extends Reference
	func clock_sample(_now: int) -> Dictionary:
		return {"offset": 50000.0, "rtt": 40}


func run_tests() -> void:
	if not OS.has_feature("editor") or Engine.has_singleton("Steam"):
		quit(1)
		return
	create_timer(25.0).connect("timeout", self, "quit", [1])
	get_root().get_node("DebugService").disable_saving = true
	get_root().get_node("CursorManager").set_process(false)
	yield(self, "idle_frame")
	if not test_history() or not test_batched_history() or not test_invalid_commands() or not test_player_interpolation() or not test_normal_movement_stream() or not test_wire_delivery() or not test_bounded_soak():
		quit(1)
		return
	print("NetPotatoProbe: PASS native prediction, authority acknowledgement, replay, 100ms interpolation, loss/reordering, bounded histories and simulated session delivery")
	quit(0)


func test_history() -> bool:
	var prediction := Movement.new()
	prediction.reset(Vector2(10, 10))
	prediction.record(Vector2(12, 10))
	var first: Dictionary = prediction.packet()
	prediction.record(Vector2(15, 10))
	assert(prediction.sequence == 2 and prediction.pending_count() == 2 and prediction.position() == Vector2(15, 10))
	var state := Movement.advance({}, first, BOX, true)
	assert(state.sequence == 1 and state.position == Vector2(12, 10))
	state.position.x = 11
	assert(prediction.reconcile({"generation": 1, "sequence": 1, "x": 11, "y": 10}))
	assert(prediction.position() == Vector2(14, 10) and prediction.pending_count() == 1 and prediction.replayed == 1)
	assert(not prediction.reconcile({"generation": 1, "sequence": 0, "x": 10, "y": 10}))
	assert(not prediction.reconcile({"generation": 1, "sequence": 9, "x": 10, "y": 10}))
	state = Movement.advance(state, prediction.packet(), BOX, true)
	assert(state.position == prediction.position() and state.sequence == 2)
	var repeated := Movement.advance(state, prediction.packet(), BOX, true)
	assert(repeated.sequence == state.sequence and repeated.position == state.position)
	assert(Movement.advance(state, first, BOX, true).empty())
	assert(prediction.reconcile({"generation": 1, "sequence": 2, "x": 14, "y": 10}))
	assert(prediction.pending_count() == 0 and prediction.acknowledged == 2)
	prediction.record(Vector2(99, 10))
	prediction.record(Vector2(102, 10))
	assert(prediction.reconcile({"generation": 1, "sequence": 3, "x": 99, "y": 10}, BOX, true))
	assert(prediction.position() == Vector2(100, 10))
	prediction.record(Vector2(1000, 1000))
	assert(prediction.generation == 2 and prediction.pending_count() == 0)
	assert(not prediction.reconcile({"generation": 1, "sequence": 4, "x": 0, "y": 0}))
	assert(Movement.advance(state, prediction.packet(), BOX, true).position == Vector2(100, 100))
	prediction.reset(Vector2.ZERO)
	for index in range(Movement.MAX_COMMANDS * 3):
		prediction.record(Vector2(index + 1, 0))
		assert(prediction.pending_count() <= Movement.MAX_COMMANDS)
	assert(prediction.rebases >= 2 and prediction.position() == Vector2(Movement.MAX_COMMANDS * 3, 0))
	return true


func test_batched_history() -> bool:
	var history := Movement.new()
	history.reset(Vector2.ZERO)
	for index in range(Movement.MAX_COMMANDS):
		history.record(Vector2(index + 1, 0))
	var state := {}
	var batches := 0
	while history.pending_count() > 0:
		var packet := history.packet(Movement.WIRE_COMMANDS)
		assert(packet.commands.size() <= Movement.WIRE_COMMANDS)
		state = Movement.advance(state, packet, Rect2(), false)
		assert(not state.empty())
		assert(history.reconcile({"generation": state.generation, "sequence": state.sequence, "x": state.position.x, "y": state.position.y}))
		assert(history.position() == Vector2(Movement.MAX_COMMANDS, 0))
		batches += 1
		assert(batches <= Movement.MAX_COMMANDS)
	assert(batches == Movement.MAX_COMMANDS / Movement.WIRE_COMMANDS)
	assert(state.position == Vector2(Movement.MAX_COMMANDS, 0))
	return true


func test_invalid_commands() -> bool:
	var prediction := Movement.new()
	prediction.reset(Vector2.ZERO)
	prediction.record(Vector2.ONE)
	var packet: Dictionary = JSON.parse(JSON.print(prediction.packet())).result
	assert(Movement.valid(packet))
	for field in ["generation", "base", "origin", "commands"]:
		var invalid := packet.duplicate(true)
		invalid[field] = "invalid"
		assert(not Movement.valid(invalid) and Movement.advance({}, invalid, BOX, false).empty())
	for invalid_value in [NAN, INF, -INF, 1000001.0, "0", null]:
		var invalid := packet.duplicate(true)
		invalid.commands[0][1] = invalid_value
		assert(not Movement.valid(invalid))
	var gap := packet.duplicate(true)
	gap.commands[0][0] = 2
	assert(not Movement.valid(gap))
	gap = packet.duplicate(true)
	gap.commands.append(gap.commands[0].duplicate())
	assert(not Movement.valid(gap))
	gap = packet.duplicate(true)
	gap.commands.resize(Movement.MAX_COMMANDS + 1)
	assert(not Movement.valid(gap))
	gap = packet.duplicate(true)
	gap.base = 1
	gap.commands.clear()
	assert(Movement.advance({"generation": 1, "sequence": 0, "position": Vector2.ZERO}, gap, BOX, false).empty())
	return true


func test_player_interpolation() -> bool:
	for rate in [30, 60, 144]:
		var timeline := PlayerTimeline.new()
		timeline.probe = Clock.new()
		for index in range(4):
			timeline.push(51000 + index * 50, 1020 + index * 50, Vector2(index * 5, 0))
		for index in range(int(rate * 0.075) + 1):
			timeline.render(1100 + int(1000.0 * index / rate))
		assert(timeline.render(1175).is_equal_approx(Vector2(7.5, 0)))
		timeline.push(51075, 1176, Vector2(999, 0))
		assert(timeline.render(1175).is_equal_approx(Vector2(7.5, 0)))
		assert(timeline.render(9000) == Vector2(15, 0))
		assert(timeline.render(1180) == Vector2(15, 0))
		timeline.push(51200, 1220, Vector2(1000, 1000))
		assert(timeline.size() == 1 and timeline.render(1220) == Vector2(1000, 1000))
		for index in range(1000):
			timeline.push(51250 + index * 50, 1270 + index * 50, Vector2(1001 + index, 1000))
		assert(timeline.size() == PlayerTimeline.MAX_FRAMES and timeline.frames.size() == PlayerTimeline.MAX_FRAMES)
	var unsynchronized := PlayerTimeline.new()
	unsynchronized.push(51000, 1020, Vector2.ZERO)
	unsynchronized.push(51050, 1070, Vector2(10, 0))
	unsynchronized.push(51100, 1120, Vector2(20, 0))
	assert(unsynchronized.render(1170) == Vector2(10, 0))
	return true


func test_normal_movement_stream() -> bool:
	var player := MovingPlayer.new()
	get_root().add_child(player)
	var stream := PlayerStream.new()
	assert(stream.configure(run_id, player, [HOST]))
	stream.enable_movement(GUEST, HOST, BOX, true)
	var recorder := Recorder.new()
	recorder.stream = stream
	player.add_child(recorder)
	player.position = Vector2(10, 0)
	player.side_effects += 1
	stream.capture_movement()
	var first := stream.sample(100)
	assert(first.movement.commands[0] == [1, 10.0, 0.0])
	assert(stream.sample(120).empty() and not stream.sample(150).empty() and stream.sample(151).empty())
	player.position = Vector2(15, 0)
	stream.capture_movement()
	var ack := {"type": PlayerStream.ACK_PACKET, "checkpoint": run_id, "generation": 1, "sequence": 1, "receipt": 1, "x": 8, "y": 0}
	assert(not stream.receive_ack(GUEST, ack))
	assert(stream.receive_ack(HOST, ack))
	assert(not stream.receive_ack(HOST, ack))
	assert(player.position == Vector2(15, 0))
	player.position = Vector2(17, 0)
	stream.capture_movement()
	assert(player.position == Vector2(15, 0) and stream.movement.pending_count() == 2 and player.side_effects == 1)
	get_root().pause_mode = Node.PAUSE_MODE_PROCESS
	paused = true
	player.position.x += 1
	stream.capture_movement()
	assert(stream.movement.position() == Vector2(15, 0))
	paused = false
	get_root().pause_mode = Node.PAUSE_MODE_INHERIT
	player.dead = true
	stream.capture_movement()
	assert(stream.movement.generation == 2 and stream.movement.pending_count() == 0)
	assert(not stream.receive_ack(HOST, ack))
	player.dead = false
	stream.capture_movement()
	assert(stream.movement.generation == 3)
	player.free()
	stream.capture_movement()
	return true


func test_wire_delivery() -> bool:
	manifest = SessionTests.new().sample_manifest()
	var host := make_session(HOST, GUEST)
	var guest := make_session(GUEST, HOST)
	var host_player := MovingPlayer.new()
	var guest_player := MovingPlayer.new()
	get_root().add_child(host_player)
	get_root().add_child(guest_player)
	for session in [host, guest]:
		var enemy := EnemyStream.new()
		enemy.host = HOST
		enemy.local_peer = session.steam.local_id
		enemy.checkpoint = run_id
		enemy._epoch = "movement wire epoch".sha256_text()
		enemy._expires = 10000
		session.checkpoints.enemy_stream = enemy
		session.checkpoints.prepared_wave = run_id
		var players := PlayerStream.new()
		var player: Node2D = host_player if session == host else guest_player
		assert(players.configure(run_id, player, session.checkpoints.peers))
		players.enable_movement(session.steam.local_id, HOST, BOX, true)
		session.checkpoints.player_stream = players
	guest_player.position.x = 10
	var source: Reference = guest.checkpoints.player_stream
	source.capture_movement()
	var pose: Dictionary = source.sample(100)
	pose.epoch = guest.checkpoints.enemy_stream.epoch()
	assert(guest.send_payload(HOST, JSON.print(pose), Session.P2P_SEND_UNRELIABLE_NO_DELAY))
	guest.steam.deliver_to(host.steam)
	host._read_packets(100)
	assert(host.checkpoints.player_stream.poses[GUEST].position == Vector2(10, 0))
	assert(host.steam.sent_packets.size() == 1)
	guest_player.position.x = 15
	source.capture_movement()
	host.steam.deliver_to(guest.steam)
	guest._read_packets(130)
	assert(source._ack_receipt == 1 and guest_player.position.x == 15)
	source.capture_movement()
	assert(source.movement.acknowledged == 1 and source.movement.pending_count() == 1 and guest_player.position.x == 15)
	pose = source.sample(150)
	pose.epoch = "wrong epoch".sha256_text()
	host._handle_message(GUEST, pose, 150)
	assert(host.checkpoints.player_stream._sequences[GUEST] == 1)
	pose.epoch = guest.checkpoints.enemy_stream.epoch()
	host._handle_message(GUEST, JSON.parse(JSON.print(pose)).result, 150)
	assert(host.checkpoints.player_stream.poses[GUEST].position.x == 15)
	host._handle_message(GUEST, pose, 151)
	assert(host.checkpoints.player_stream._sequences[GUEST] == 2)
	var animation := Node2D.new()
	animation.name = "Animation"
	guest_player.add_child(animation)
	for index in range(PlayerStream.Appearance.MAX_PARTS):
		var sprite := Sprite.new()
		sprite.texture = PlayerStream.Appearance.DEFAULT_TEXTURE
		animation.add_child(sprite)
	for index in range(Movement.MAX_COMMANDS):
		guest_player.position += Vector2(0.123456789, -0.23456789)
		source.capture_movement()
	source._next_appearance = 0
	guest._poll_enemies(200)
	var appearance := {}
	var sent_motion := false
	for packet in guest.steam.sent_packets:
		var decoded: Dictionary = guest._packet_message(GUEST, packet.data)
		if decoded.get("type") == PlayerStream.PACKET:
			assert(packet.send_type == Session.P2P_SEND_UNRELIABLE_NO_DELAY)
			assert(packet.data.size() <= Session.P2P_UNRELIABLE_LIMIT and not decoded.has("appearance"))
			assert(decoded.movement.commands.size() <= Movement.WIRE_COMMANDS)
			sent_motion = true
		elif decoded.get("type") == PlayerStream.APPEARANCE_PACKET:
			assert(packet.send_type == Session.P2P_SEND_RELIABLE)
			assert(decoded.appearance.size() == PlayerStream.Appearance.MAX_PARTS)
			appearance = decoded
	assert(sent_motion and not appearance.empty())
	guest.steam.deliver_to(host.steam)
	host._read_packets(200)
	assert(host.checkpoints.player_stream.appearances[GUEST].size() == PlayerStream.Appearance.MAX_PARTS)
	guest.steam.sent_packets.clear()
	guest._poll_enemies(250)
	for packet in guest.steam.sent_packets:
		assert(guest._packet_message(GUEST, packet.data).get("type") != PlayerStream.APPEARANCE_PACKET)
	guest.checkpoints.player_stream._appearance_delivered.clear()
	guest.steam.reject_packets = true
	guest._poll_enemies(300)
	assert(guest.checkpoints.player_stream.needs_appearance(HOST))
	guest.steam.reject_packets = false
	guest.steam.sent_packets.clear()
	guest._poll_enemies(350)
	var retry_count := 0
	for packet in guest.steam.sent_packets:
		if guest._packet_message(GUEST, packet.data).get("type") == PlayerStream.APPEARANCE_PACKET:
			retry_count += 1
	assert(retry_count == 1 and not guest.checkpoints.player_stream.needs_appearance(HOST))
	assert(not host.checkpoints.player_stream.receive_appearance(GUEST, appearance))
	appearance.sequence += 1
	appearance.checkpoint = "wrong checkpoint".sha256_text()
	assert(not host.checkpoints.player_stream.receive_appearance(GUEST, appearance))
	appearance.checkpoint = run_id
	appearance.epoch = "wrong epoch".sha256_text()
	host._handle_message(GUEST, appearance, 201)
	assert(host.checkpoints.player_stream._appearance_sequences[GUEST] == 3)
	host_player.free()
	guest_player.free()
	host.shutdown()
	guest.shutdown()
	host.free()
	guest.free()
	return true


func test_bounded_soak() -> bool:
	var histories := []
	var authorities := []
	var pending_acks := []
	for _peer in range(7):
		var prediction := Movement.new()
		prediction.reset(Vector2(50, 50))
		histories.append(prediction)
		authorities.append({})
		pending_acks.append({})
	var started := OS.get_ticks_usec()
	var worst_tick := 0
	var max_commands := 0
	var max_bytes := 0
	var largest_sample := 0
	var samples := []
	for tick in range(3600):
		var tick_start := OS.get_ticks_usec()
		for peer in range(7):
			var prediction: Reference = histories[peer]
			prediction.record(prediction.position() + Vector2(0.25 if tick % 120 < 60 else -0.25, 0))
			if tick % 3 == 0 and tick % 17 != 0 and not (tick > 300 and tick < 600):
				var packet: Dictionary = prediction.packet(Movement.WIRE_COMMANDS)
				authorities[peer] = Movement.advance(authorities[peer], packet, BOX, true)
				assert(not authorities[peer].empty())
				var state: Dictionary = authorities[peer]
				if tick % 23 != 0:
					pending_acks[peer] = {"generation": state.generation, "sequence": state.sequence, "x": state.position.x, "y": state.position.y}
			if tick % 12 == 0 and not pending_acks[peer].empty():
				prediction.reconcile(pending_acks[peer], BOX, true)
			max_commands = max(max_commands, prediction.pending_count())
			if prediction.pending_count() > largest_sample:
				largest_sample = prediction.pending_count()
				max_bytes = max(max_bytes, JSON.print(prediction.packet(Movement.WIRE_COMMANDS)).to_utf8().size())
			assert(prediction.pending_count() <= Movement.MAX_COMMANDS and prediction._commands.size() == Movement.MAX_COMMANDS)
		var cost := OS.get_ticks_usec() - tick_start
		worst_tick = max(worst_tick, cost)
		samples.append(cost)
	var elapsed := OS.get_ticks_usec() - started
	assert(max_commands == Movement.MAX_COMMANDS)
	samples.sort()
	print("NetPotatoProbe: prediction synthetic 7 peers x 3600 steps: usec=", elapsed, " p95_step_usec=", samples[3420], " p99_step_usec=", samples[3564], " worst_step_usec=", worst_tick, " max_pending=", max_commands, " max_sampled_json_bytes=", max_bytes)
	return true
