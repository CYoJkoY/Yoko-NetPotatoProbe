extends SceneTree

const EnemyStream = preload("../run/native_enemy_stream.gd")
const PlayerStream = preload("../run/native_player_stream.gd")
const LinkProbe = preload("../session/link_probe.gd")
const HOST := 100
const GUEST := 200

var hits := []

class Spawner:
	extends Node
	signal enemy_respawned(enemy)
	var enemies := []
	var bosses := []
	var _main: Node


class PoseSource:
	extends Node2D
	var dead := false
	var _hurtbox := {"_collision": null}


class ContactEnemy:
	extends Node
	var dead := false
	var _pending_die := false
	var _is_charmed := false
	var current_stats := {"health": 10}
	var _hitbox: Node


class ContactBox:
	extends Area2D
	var active := true
	var deals_damage := true
	var is_healing := false
	var damage := 3
	var _collision: CollisionShape2D

	func is_disabled() -> bool:
		return _collision.disabled


func _init() -> void:
	call_deferred("run_tests")


func run_tests() -> void:
	create_timer(10.0).connect("timeout", self, "quit", [1])
	var scene := Node.new()
	get_root().add_child(scene)
	set_current_scene(scene)
	yield(self, "idle_frame")
	if not test_deltas() or not test_baseline_request() or not test_pacing() or not test_playback_gap():
		return
	if not test_route_quality() or not test_asymmetric_probe() or not test_contacts() or not test_full_roster() or not test_player_timeline() or not test_jitter_correction() or not test_cadence():
		quit(1)
		return
	print("NetPotatoProbe: PASS seven guest contacts, dead source, duplicate events, stale frames and render-rate independence; simulated transport")
	quit(0)


func test_deltas() -> bool:
	var guest := make_receiver()
	guest.scenes = ["alien"]
	var source := EnemyStream.new()
	var frame := {"type": EnemyStream.PACKET, "checkpoint": guest.checkpoint, "catalog": guest._catalog, "epoch": "wave".sha256_text(),
		"sequence": 1, "after_event": 0, "host_ms": 51000, "remaining_ms": 10000, "halfway": false, "rows": [], "bullets": [],
		"contacts": [], "drop_count": 0, "drops": [], "consumable_count": 0, "consumables": []}
	for index in range(128):
		frame.rows.append([index + 1, 0, index * 3, index * 7, 20, 30, 0, 2])
	var full := 0
	var wire := 0
	var late := {}
	for index in range(21):
		frame.sequence = index + 1
		frame.host_ms = 51000 + index * 100
		for row in frame.rows:
			if row[0] % 4 != 0:
				row[2] += 1
		if index == 3:
			frame.rows.pop_back()
			frame.rows[1][4] = 12
			frame.rows.append([129, 0, 10, 20, 10, 30, 0, 2])
		var packet := JSON.print(source.wire_frame(frame))
		wire += packet.to_utf8().size()
		full += JSON.print(frame).to_utf8().size()
		var message: Dictionary = JSON.parse(packet).result
		var now := 1000 + index * 100
		if index == 1:
			late = message
			continue
		if index == 10:
			continue
		if index > 10 and index < 20:
			assert(not guest.receive(HOST, message, now) and guest.sequence == 10)
			continue
		if index == 2:
			var bad := message.duplicate(true)
			bad.rows[0] = 777
			assert(not guest.receive(HOST, bad, now))
		assert(guest.receive(HOST, message, now))
		if index == 2:
			assert(not guest.receive(HOST, late, now))
		assert(guest.enemies.size() == frame.rows.size())
		for row in frame.rows:
			var entity: Dictionary = guest.enemies[row[0]]
			assert(entity.position == Vector2(row[2], row[3]) and entity.health == row[4])
	assert(wire < full * 0.75 and guest.sequence == 21)
	print("NetPotatoProbe: PASS native 21 frames, 128 enemies full=", full, " delta=", wire, " loss, stale, refresh and rebirth")
	return true


func test_baseline_request() -> bool:
	var guest := make_receiver()
	guest.scenes = ["alien"]
	var source := EnemyStream.new()
	var spawner := Spawner.new()
	source._source = weakref(spawner)
	source.checkpoint = guest.checkpoint
	source._epoch = "refresh".sha256_text()
	var frame := {"type": EnemyStream.PACKET, "checkpoint": guest.checkpoint, "catalog": guest._catalog,
		"epoch": source._epoch, "sequence": 1, "after_event": 0, "host_ms": 51000,
		"remaining_ms": 10000, "halfway": false, "rows": [[1, 0, 10, 20, 10, 30, 0, 2]],
		"bullets": [], "contacts": [], "drop_count": 0, "drops": [], "consumable_count": 0, "consumables": []}
	source.wire_frame(frame)
	frame.sequence = 2
	frame.host_ms = 51100
	var delta := source.wire_frame(frame)
	assert(delta.has("anchor") and not guest.receive(HOST, delta, 1100))
	var request: Dictionary = guest.take_refresh(1100)
	assert(not request.empty() and guest.take_refresh(1101).empty())
	var wrong := request.duplicate(true)
	wrong.after_event = 99
	assert(not source.request_refresh(wrong, 1100))
	wrong = request.duplicate(true)
	wrong.epoch = "other".sha256_text()
	assert(not source.request_refresh(wrong, 1100))
	assert(source.request_refresh(request, 1100) and not source.request_refresh(request, 1101))
	frame.sequence = 3
	frame.host_ms = 51200
	var full := source.wire_frame(frame)
	var fallback: Reference = guest.timeline.probe
	var direct := make_probe(1100)
	assert(not full.has("anchor") and guest.receive(HOST, full, 1200, direct))
	assert(guest.timeline.probe == direct and not guest.receive(HOST, full, 1201, fallback))
	assert(guest.timeline.probe == direct)
	frame.sequence = 4
	frame.host_ms = 51300
	assert(guest.receive(HOST, source.wire_frame(frame), 1310, fallback))
	assert(guest.timeline.probe == fallback and guest.timeline.frames.size() == 2)
	assert(guest.enemies.size() == 1 and guest.take_refresh(2000).empty())
	assert(guest.refresh_requests == 1 and source.refresh_responses == 1)
	guest.close()
	assert(guest.take_refresh(3000).empty())
	source.close()
	spawner.free()
	print("NetPotatoProbe: PASS lost baseline request, throttled full refresh and event/epoch guards")
	return true


func test_pacing() -> bool:
	var slow := EnemyStream.Timeline.LinkProbe.new()
	var fast := EnemyStream.Timeline.LinkProbe.new()
	slow._record(10)
	slow._record(110)
	slow.last_reply = 1000
	var count := 0
	for index in range(12):
		var now := 1000 + index * 100
		assert(fast.allow_motion(now))
		if slow.allow_motion(now):
			count += 1
	assert(count == 4 and slow.motion_stride == 3)
	for _index in range(slow.WINDOW):
		slow._record(20)
	for moment in [5000, 9000]:
		slow.last_reply = moment
		slow.allow_motion(moment)
		assert(slow.motion_stride == (2 if moment == 5000 else 1))
	slow.motion_result(false, 9100)
	slow.motion_result(false, 9200)
	assert(not slow.allow_motion(9300))
	slow.observe_route("lan")
	assert(slow.motion_stride == 1 and slow.allow_motion(9400))
	slow.timeout = true
	assert(slow.allow_motion(9500) and not slow.allow_motion(9600))
	print("NetPotatoProbe: PASS isolated peer cadence 12/4, gradual recovery, failed sends, route reset and timeout")
	return true


func test_playback_gap() -> bool:
	var timeline := EnemyStream.Timeline.new()
	timeline.push(1000, 0, {1: {"position": Vector2.ZERO}})
	timeline.push(1100, 100, {1: {"position": Vector2(100, 0)}, 2: {"position": Vector2.ZERO}})
	assert(timeline.playback(250) == 1100)
	assert(timeline.position(1) == Vector2(132, 0) and timeline.position(2) == Vector2.ZERO)
	assert(not timeline.compensating and timeline.position(1, false) == Vector2(100, 0))
	assert(timeline.playback(400) == 1100 and timeline.position(1) == Vector2(132, 0))
	assert(not timeline.accepts(1050) and not timeline.accepts(1100))
	timeline.push(1400, 410, {1: {"position": Vector2(400, 0)}})
	assert(timeline.playback(410) > 1100 and timeline.position(1).x >= 132.0)
	assert(timeline.position(1, false).x < timeline.position(1).x)
	timeline.playback(550)
	assert(timeline.position(1) == timeline.position(1, false))
	for stamp in [1700, 2000]:
		timeline.push(stamp, stamp - 1000, {1: {"position": Vector2(100, 0)}})
	assert(timeline._spacing == 250.0)
	print("NetPotatoProbe: PASS bounded visual lead, no invented spawn velocity, stalled freeze and adaptive buffering")
	return true


func test_route_quality() -> bool:
	var probe := LinkProbe.new()
	probe.observe_route("direct")
	for stamp in [1000, 3000, 5000]:
		probe.next_ping(stamp)
		if stamp != 5000:
			probe.receive({"type": "pong", "stamp": str(stamp)}, stamp + (40 if stamp == 1000 else 60))
	probe.next_ping(11000)
	assert(probe.timeout and probe.quality().misses == 1 and probe.quality().jitter == 20)
	probe.observe_route("relay")
	probe.receive({"type": "pong", "stamp": "11000"}, 11030)
	assert(probe.quality().switching and probe.quality().samples == 0 and probe.rtt_ms == -1)
	for stamp in range(13000, 41000, 2000):
		probe.next_ping(stamp)
		probe.receive({"type": "pong", "stamp": str(stamp)}, stamp + 30)
	assert(not probe.quality().switching and probe.quality().samples == 12 and probe.quality().jitter == 0)
	print("NetPotatoProbe: PASS route reset, stale pong, bounded jitter and probe timeout window")
	return true


func record_hit(damage: int) -> void:
	hits.append(damage)


func test_cadence() -> bool:
	var spawner := Spawner.new()
	get_root().add_child(spawner)
	var player := PoseSource.new()
	var shape := CollisionShape2D.new()
	shape.disabled = true
	player._hurtbox._collision = shape
	player.add_child(shape)
	get_root().add_child(player)
	for rate in [30, 60, 144]:
		var players := PlayerStream.new()
		assert(players.configure("sample rate".sha256_text(), player, [HOST]))
		var enemies := EnemyStream.new()
		enemies._source = weakref(spawner)
		for index in range(rate * 5):
			var stamp := 1000 + int(index * 1000.0 / rate)
			var pose := players.sample(stamp)
			var state := enemies.sample(stamp)
			if not pose.empty():
				assert(pose.sample_ms == stamp)
			if not state.empty():
				assert(state.host_ms == stamp)
		assert(enemies.sequence == 50)
		assert(players._sequence == 100)
		assert(enemies.sample(7210).sequence == 51 and enemies.sample(7211).empty())
		assert(players.sample(7210).sequence == 101 and players.sample(7211).empty())
	player.free()
	spawner.free()
	print("NetPotatoProbe: PASS native enemy 10Hz and player 20Hz cadence at 30/60/144 FPS, no post-stall burst")
	return true


func make_probe(now: int) -> Reference:
	var probe := LinkProbe.new()
	probe.next_ping(now)
	probe.receive({"type": "pong", "stamp": str(now), "remote_receive_ms": now + 50020, "remote_send_ms": now + 50020}, now + 40)
	return probe


func test_asymmetric_probe() -> bool:
	for outbound in [10, 25, 40]:
		var local := LinkProbe.new()
		var remote := LinkProbe.new()
		var ping: Dictionary = JSON.parse(local.next_ping(50100)).result
		var pong: Dictionary = JSON.parse(remote.receive(ping, 100 + outbound, 180 + outbound)).result
		assert(pong.remote_ms == pong.remote_receive_ms and pong.remote_send_ms - pong.remote_receive_ms == 80)
		local.receive(pong, 50230)
		assert(local.rtt_ms == 50 and local.clock_sample(50230).offset == -50000 + outbound - 25)
		assert(local.packet_age(180, 50230) == 25 + outbound)
		assert(local.clock_sample(56230).empty())
	var probe := LinkProbe.new()
	probe.next_ping(1000)
	probe.receive({"type": "pong", "stamp": "1000", "remote_ms": 51020}, 1040)
	probe.next_ping(3000)
	for pair in [[110, 120], [120, 110], [110.5, 111], [-1, 0], [1, null], [null, 1], [1, "2"]]:
		probe.receive({"type": "pong", "stamp": "3000", "remote_ms": 53000, "remote_receive_ms": pair[0], "remote_send_ms": pair[1]}, 3005)
		assert(probe.pending == 3000 and probe.rtt_ms == 40 and probe.clock_sample(3005).offset == 50000)
	probe.receive({"type": "pong", "stamp": "3000", "remote_send_ms": 53001, "remote_ms": 53000}, 3005)
	assert(probe.pending == 3000)
	probe.receive({"type": "pong", "stamp": "3000"}, 3010)
	assert(probe.rtt_ms == 10 and probe.clock_sample(3010).rtt == 40)
	probe.observe_route("direct")
	probe.next_ping(5000)
	probe.receive({"type": "pong", "stamp": "5000", "remote_receive_ms": 50100, "remote_send_ms": 50150}, 6100)
	assert(probe.rtt_ms == 1050 and probe.clock_sample(6100).empty() and probe.pending == -1)
	print("NetPotatoProbe: PASS four timestamps, asymmetric delay, invalid samples and legacy pongs")
	return true


func make_receiver() -> Reference:
	var stream := EnemyStream.new()
	stream.host = HOST
	stream.local_peer = GUEST
	stream.checkpoint = "timing wave".sha256_text()
	stream._catalog = "timing catalog".sha256_text()
	stream._expires = 10000
	stream.timeline.probe = make_probe(900)
	stream.connect("contact_confirmed", self, "record_hit")
	return stream


func test_contacts() -> bool:
	var spawner := Spawner.new()
	get_root().add_child(spawner)
	var shape := CollisionShape2D.new()
	shape.shape = CircleShape2D.new()
	shape.shape.radius = 10
	var enemy := ContactEnemy.new()
	var hitbox := ContactBox.new()
	hitbox.collision_layer = 4
	hitbox._collision = shape
	enemy._hitbox = hitbox
	spawner.add_child(enemy)
	enemy.add_child(hitbox)
	hitbox.add_child(shape)
	spawner.enemies.append(enemy)
	var circle := CircleShape2D.new()
	circle.radius = 10
	var poses := {GUEST: {"circle": circle, "transform": Transform2D.IDENTITY, "contact_until": 51300}}
	var source := EnemyStream.new()
	source.host = HOST
	source.checkpoint = "timing wave".sha256_text()
	source._catalog = "timing catalog".sha256_text()
	source._epoch = "timing epoch".sha256_text()
	source._source = weakref(spawner)
	source._births[enemy.get_instance_id()] = 7
	shape.position = Vector2(100, 0)
	source.collect_contacts(51080, poses)
	assert(source._pending_contacts.empty())
	shape.position = Vector2(0, 0)
	source.collect_contacts(51090, poses)
	assert(source._pending_contacts.size() == 1 and source._contact_serial == 1)
	source.collect_contacts(51095, poses)
	assert(source._contact_serial == 1)
	shape.position = Vector2(100, 0)
	source.collect_contacts(51099, poses)
	spawner.enemies.clear()
	var frame: Dictionary = source.sample(51100)
	assert(frame.rows.empty() and frame.contacts == [[str(GUEST), 1, 7, 3, 51090]] and source._pending_contacts.empty())
	var guest := make_receiver()
	frame.bullets = [[7, 10, 20]]
	assert(guest.receive(HOST, JSON.parse(JSON.print(frame)).result, 1100) and hits == [3])
	assert(guest.bullets[7].position == Vector2(10, 20) and guest.enemies.empty())
	assert(not guest.receive(HOST, frame, 1101) and hits == [3])
	var invalid := frame.duplicate(true)
	invalid.after_event = 1
	invalid.sequence = 2
	invalid.host_ms = 51200
	invalid.contacts[0][4] = 51201
	assert(not guest.receive(HOST, invalid, 1200) and guest.sequence == 1 and guest._received_contact_serial == 1)
	var repeated := frame.duplicate(true)
	repeated.after_event = 1
	repeated.sequence = 2
	repeated.host_ms = 51200
	var oversized := []
	oversized.resize(EnemyStream.Bullets.MAX_BULLETS + 1)
	for bad in [null, oversized, [[7, 1, 1], [7, 2, 2]], [[0, 0, 0]], [[1, 1.5, 4]], [[1, 1, -1000001]], [[1, 1]]]:
		repeated.bullets = bad
		assert(not guest.receive(HOST, repeated, 1200))
		assert(guest.sequence == 1 and guest.bullets[7].position == Vector2(10, 20) and guest.timeline.frames.size() == 1)
	repeated.bullets = [[7, 110, 20]]
	assert(guest.receive(HOST, repeated, 1200) and hits == [3])
	guest.timeline.playback(1270)
	assert(guest.timeline.position(-7).is_equal_approx(Vector2(60, 20)) and guest.bullets[7].position == Vector2(110, 20))
	guest.timeline.probe = make_probe(4000)
	guest._expires = 10000
	var stale := repeated.duplicate(true)
	stale.after_event = 2
	stale.sequence = 3
	stale.host_ms = 51300
	stale.contacts = [[str(GUEST), 2, 8, 9, 51299]]
	assert(not guest.receive(HOST, stale, 4400) and guest.sequence == 2 and hits == [3])
	stale.host_ms = 54400
	assert(guest.receive(HOST, stale, 4400) and hits == [3] and guest._received_contact_serial == 2)
	shape.position = Vector2.ZERO
	poses[GUEST].contact_until = 54500
	source._collect_contacts(shape, 8, 4, poses, 54390)
	source._expires = 55000
	var finish: Dictionary = source.finish_message(54400)
	finish.sequence = guest.sequence
	finish.after_event = guest.sequence
	assert(guest.receive_finish(HOST, JSON.parse(JSON.print(finish)).result, 4400) and hits == [3])
	assert(not guest.receive_finish(HOST, finish, 4401))
	var other := make_receiver()
	other.sequence = source.sequence
	other._last_event_frame = source.sequence
	other._epoch = source._epoch
	other.timeline.probe = make_probe(4000)
	finish.sequence = source.sequence
	finish.after_event = source.sequence
	assert(other.receive_finish(HOST, finish, 4400) and hits == [3, 4])
	poses[GUEST].contact_until = 54500
	source._pending_contacts.clear()
	source._collect_contacts(shape, 9, 4, poses, 54500)
	assert(source._pending_contacts.empty())
	source.close()
	spawner.free()
	return true


func test_player_timeline() -> bool:
	var player := Node2D.new()
	get_root().add_child(player)
	for rate in [30, 60, 144]:
		var stream := PlayerStream.new()
		assert(stream.configure("poses".sha256_text(), player, [HOST]))
		var probe := make_probe(900)
		var packet := {"type": PlayerStream.PACKET, "checkpoint": stream.checkpoint, "sequence": 1, "sample_ms": 51000, "x": 0, "y": 0, "alive": true}
		assert(stream.receive(HOST, packet, 1020, probe))
		packet.sequence = 2
		packet.sample_ms = 51100
		packet.x = 100
		assert(stream.receive(HOST, packet, 1120, probe))
		for tick in range(int(0.04 * rate) + 1):
			stream.render_position(HOST, 1120 + int(1000.0 * tick / rate))
		assert(stream.render_position(HOST, 1160).is_equal_approx(Vector2(60, 0)))
		assert(stream.poses[HOST].position == Vector2(100, 0))
		packet.sequence = 3
		packet.sample_ms = 51050
		assert(not stream.receive(HOST, packet, 1200, probe) and stream._sequences[HOST] == 2)
		assert(stream.render_position(HOST, 1500) == Vector2(100, 0))
		stream.prune(2620)
		assert(stream.poses.empty() and stream._timelines.empty())
	player.free()
	return true


func test_full_roster() -> bool:
	var source := EnemyStream.new()
	var shape := CollisionShape2D.new()
	shape.shape = CircleShape2D.new()
	shape.shape.radius = 10
	get_root().add_child(shape)
	var poses := {}
	for index in range(7):
		var circle := CircleShape2D.new()
		circle.radius = 10
		poses[GUEST + index] = {"circle": circle, "transform": Transform2D(0.0, Vector2(index, 0)), "contact_until": 51150}
	source._collect_contacts(shape, 11, 2, poses, 51050)
	source._collect_contacts(shape, 12, 6, poses, 51060)
	var events := source._pending_contacts.values()
	assert(events.size() == 7 and source._contact_serial == 7)
	for peer_id in poses:
		var guest := make_receiver()
		guest.local_peer = peer_id
		var contact: Dictionary = guest._contact_for_local(events, 51100, 1120)
		assert(contact.damage == 2 and contact.serial == source._pending_contacts[peer_id][1])
		guest._apply_contact(contact)
		assert(guest._contact_for_local(events, 51100, 1121).damage == 0)
	shape.free()
	return true


func test_jitter_correction() -> bool:
	for rate in [30, 60, 144]:
		var timeline := EnemyStream.Timeline.new()
		timeline.probe = make_probe(900)
		for stamp in [50800, 50900, 51000]:
			timeline.push(stamp, stamp - 50000, {1: {"position": Vector2(stamp - 50800, 0)}})
		assert(timeline.playback(1000) == 50880)
		timeline.push(51100, 1001, {1: {"position": Vector2(300, 0)}})
		for tick in range(1, int(0.1 * rate) + 1):
			timeline.playback(1000 + int(1000.0 * tick / rate))
		assert(timeline.playback(1100) == 50960 and timeline.position(1).is_equal_approx(Vector2(160, 0)))
		timeline.probe = null
		for tick in range(1, int(0.1 * rate) + 1):
			timeline.playback(1100 + int(1000.0 * tick / rate))
		assert(timeline.playback(1200) == 51080 and timeline.position(1).is_equal_approx(Vector2(280, 0)))
	return true
