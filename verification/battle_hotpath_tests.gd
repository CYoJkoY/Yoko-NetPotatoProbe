extends "native_prediction_tests.gd"

class CountingBullets extends "../run/native_bullets.gd":
	var rows := []
	var queries := 0
	func active() -> Array:
		queries += 1
		return rows

	func birth(_bullet: Node) -> int:
		return 1

class ContactBullet extends Node2D:
	var _hitbox := {"_collision": null}
	var damage_calls := 0
	var stopped := 0
	var power := 3

	func get_damage() -> int:
		damage_calls += 1
		return power

	func stop() -> void:
		stopped += 1

class ContactSpawner extends Node:
	var enemies := []
	var bosses := []

class LegacyStream extends "../run/native_enemy_stream.gd":
	func collect_contacts(now: int, poses: Dictionary) -> void:
		var spawner = _source.get_ref()
		var projectiles := bullet_source.active()
		var active := {}
		for peer_id in poses:
			if not _pending_contacts.has(peer_id) and now < poses[peer_id].get("contact_until", 0):
				active[peer_id] = poses[peer_id]
		if active.empty():
			return
		var target_count := _pending_contacts.size() + active.size()
		for bullet in projectiles:
			var power: int = bullet.get_damage()
			if power > 0 and power <= MAX_DAMAGE:
				legacy_contact(bullet._hitbox._collision, bullet_source.birth(bullet), power, active, now, bullet)
				if _pending_contacts.size() == target_count:
					return
		for enemy in spawner.enemies + spawner.bosses:
			if not is_instance_valid(enemy) or enemy.dead or enemy._pending_die or enemy.is_queued_for_deletion():
				continue
			var birth: int = _births.get(enemy.get_instance_id(), 0)
			var damage := _contact_damage(enemy)
			if birth > 0 and damage > 0 and damage <= MAX_DAMAGE:
				legacy_contact(enemy._hitbox._collision, birth, damage, active, now)
				if _pending_contacts.size() == target_count:
					return

	func legacy_contact(shape: CollisionShape2D, birth: int, damage: int, poses: Dictionary, now: int, bullet: Node = null) -> void:
		var transform := shape.global_transform
		var radius := -1.0
		if shape.shape is CircleShape2D:
			radius = shape.shape.radius * sqrt(transform.x.length_squared() + transform.y.length_squared())
		for peer_id in poses:
			var pose: Dictionary = poses[peer_id]
			if _pending_contacts.has(peer_id) or now >= pose.get("contact_until", 0):
				continue
			if radius > 0.0:
				var reach: float = radius + pose.circle.radius
				if transform.origin.distance_squared_to(pose.transform.origin) > reach * reach:
					continue
			if shape.shape.collide(transform, pose.circle, pose.transform):
				_contact_serial += 1
				_pending_contacts[peer_id] = [str(peer_id), _contact_serial, birth, damage, now]
				if bullet != null:
					bullet.stop()
					return


func run_tests() -> void:
	if not OS.has_feature("editor") or Engine.has_singleton("Steam"):
		quit(1)
		return
	create_timer(30.0).connect("timeout", self, "quit", [1])
	get_root().get_node("DebugService").disable_saving = true
	get_root().get_node("CursorManager").set_process(false)
	yield(self, "idle_frame")
	if not test_appearance_cache() or not test_contact_shapes() or not test_projectile_candidates():
		quit(1)
		return
	print("NetPotatoProbe: PASS appearance change/catch-up, immutable contact shapes and projectile candidate equivalence")
	quit(0)


func test_appearance_cache() -> bool:
	var player := MovingPlayer.new()
	get_root().add_child(player)
	var animation := Node2D.new()
	animation.name = "Animation"
	player.add_child(animation)
	var sprite := Sprite.new()
	sprite.texture = PlayerStream.Appearance.DEFAULT_TEXTURE
	animation.add_child(sprite)
	var stream := PlayerStream.new()
	assert(stream.configure(run_id, player, [GUEST]))
	var first := stream.sample(100)
	assert(first.has("appearance"))
	var epoch := "appearance epoch".sha256_text()
	var payload := stream.appearance_payload(epoch)
	assert(not payload.empty() and stream.needs_appearance(GUEST))
	stream.appearance_sent(GUEST)
	assert(not stream.needs_appearance(GUEST) and stream.needs_appearance(HOST))
	var reliable_packets := 1
	for now in range(150, 60101, 50):
		var sample := stream.sample(now)
		assert(not sample.empty() and not sample.has("appearance"))
		assert(stream.appearance_payload(epoch) == payload)
		if stream.needs_appearance(GUEST):
			reliable_packets += 1
	assert(reliable_packets == 1)
	stream.mark_appearance_dirty()
	assert(not stream.sample(60200).has("appearance"))
	assert(not stream.needs_appearance(GUEST))
	sprite.flip_h = true
	stream.mark_appearance_dirty()
	assert(stream.sample(60300).has("appearance"))
	assert(stream.appearance_payload(epoch) != payload and stream.needs_appearance(GUEST))
	stream.appearance_sent(GUEST)
	sprite.flip_v = true
	assert(not stream.sample(60400).has("appearance"))
	assert(stream.sample(65400).has("appearance"))
	stream.appearance_payload(epoch)
	stream.appearance_sent(GUEST)
	stream.poses[GUEST] = {"expires": 65401}
	stream.prune(65401)
	assert(stream.needs_appearance(GUEST))
	stream.appearance_sent(GUEST)
	stream.appearance_payload("new epoch".sha256_text())
	assert(stream.needs_appearance(GUEST))
	stream.appearance_sent(GUEST)
	stream.remove_peer(GUEST)
	assert(stream.needs_appearance(GUEST))
	player.free()
	print("NetPotatoProbe: PASS unchanged 60s appearance fixture: 1 reliable publication versus 61 periodic publications; new peer, expiry, removal and epoch catch-up")
	return true


func test_contact_shapes() -> bool:
	var receiver := PlayerStream.new()
	receiver.checkpoint = run_id
	receiver._sequences[GUEST] = 0
	var message := {"type": PlayerStream.PACKET, "checkpoint": run_id, "sequence": 1, "sample_ms": 1, "x": 0, "y": 0, "alive": true, "hurt": [0, 0, 8]}
	assert(receiver.receive(GUEST, message, 1))
	var original: Dictionary = receiver.poses[GUEST]
	var circle: CircleShape2D = original.circle
	for sequence in range(2, 1002):
		message.sequence = sequence
		message.sample_ms = sequence
		message.hurt[0] = sequence
		assert(receiver.receive(GUEST, message, sequence))
		assert(receiver.poses[GUEST].circle == circle)
	assert(original.transform.origin == Vector2.ZERO and circle.radius == 8)
	message.sequence += 1
	message.sample_ms += 1
	message.hurt[2] = 12
	assert(receiver.receive(GUEST, message, message.sample_ms))
	assert(receiver.poses[GUEST].circle != circle and circle.radius == 8)
	var updated: CircleShape2D = receiver.poses[GUEST].circle
	message.sequence += 1
	message.sample_ms += 1
	message.hurt[2] = 900
	assert(not receiver.receive(GUEST, message, message.sample_ms))
	assert(receiver._contact_circles[GUEST] == updated and updated.radius == 12)
	receiver.prune(10000)
	assert(receiver._contact_circles.empty())
	print("NetPotatoProbe: PASS 1001 accepted constant-radius poses reuse one shape; changed radius allocates without mutating retained poses")
	return true


func test_projectile_candidates() -> bool:
	var spawner := ContactSpawner.new()
	get_root().add_child(spawner)
	var source := EnemyStream.new()
	var legacy := LegacyStream.new()
	var bullets := CountingBullets.new()
	for stream in [source, legacy]:
		stream._source = weakref(spawner)
		stream.bullet_source = bullets
	source.collect_contacts(100, {})
	assert(bullets.queries == 0)
	var circle := CircleShape2D.new()
	circle.radius = 10
	var poses := {}
	for peer in range(1, 8):
		poses[peer] = {"circle": circle, "transform": Transform2D(0.0, Vector2(peer * 30, 0)), "contact_until": 1000}
	for index in range(512):
		var bullet := ContactBullet.new()
		var shape := CollisionShape2D.new()
		shape.shape = CircleShape2D.new()
		shape.shape.radius = 4
		bullet._hitbox._collision = shape
		spawner.add_child(bullet)
		bullet.add_child(shape)
		bullet.position = Vector2(1000 + index, 1000)
		bullets.rows.append(bullet)
	var durations := [[], []]
	for iteration in range(40):
		for offset in range(2):
			var mode: int = (iteration + offset) % 2
			var stream: Reference = source if mode == 1 else legacy
			var started := OS.get_ticks_usec()
			stream.collect_contacts(100, poses)
			var elapsed := OS.get_ticks_usec() - started
			if iteration >= 8:
				durations[mode].append(elapsed)
			assert(stream._pending_contacts.empty())
	for samples in durations:
		samples.sort()
	print("NetPotatoProbe: synthetic 512 off-region circular projectiles/7 targets contact usec median/p95 legacy=", durations[0][16], "/", durations[0][30], " candidate=", durations[1][16], "/", durations[1][30])
	for bullet in bullets.rows:
		assert(bullet.damage_calls == 40)
	for iteration in range(32):
		for index in range(bullets.rows.size()):
			var bullet: Node2D = bullets.rows[index]
			bullet.position = Vector2((index * 43 + iteration * 11) % 450 - 100, (index * 17) % 90 - 45)
			bullet.scale = Vector2(0.5 + (index % 5), 0.5 + (index % 3))
			bullet.rotation = index * 0.1
			bullet.power = 0 if index % 9 == 0 else 3
			if index % 13 == 0:
				var rectangle := RectangleShape2D.new()
				rectangle.extents = Vector2(8, 4)
				bullet._hitbox._collision.shape = rectangle
		for stream in [legacy, source]:
			stream._pending_contacts.clear()
			stream._contact_serial = 0
			for bullet in bullets.rows:
				bullet.stopped = 0
			stream.collect_contacts(100, poses)
			var stopped := []
			for bullet in bullets.rows:
				stopped.append(bullet.stopped)
			if stream == legacy:
				stream.set_meta("stopped", stopped)
			else:
				assert(stopped == legacy.get_meta("stopped"))
		assert(JSON.print(source._pending_contacts) == JSON.print(legacy._pending_contacts))
	spawner.free()
	print("NetPotatoProbe: PASS 32 deterministic mixed-shape/scaled fixtures preserve contact events and projectile consumption; off-region damage calls eliminated")
	return true
