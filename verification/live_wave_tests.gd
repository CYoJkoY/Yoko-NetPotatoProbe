extends SceneTree

const SessionTests = preload("private_lobby_session_tests.gd")
const Session = preload("../session/private_lobby_session.gd")
const Live = preload("../run/live_wave.gd")
const Wave = preload("../run/practice_wave.gd")
const Prediction = preload("../run/practice_prediction.gd")
const FIRST := 76561198000000001
const ROOM := 109775240000000001

var members := []
var clients := {}
var metadata := {}
var now := 0
var owner := FIRST
var completed := 0


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _init() -> void:
	call_deferred("netp_run_tests")


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_run_tests() -> void:
	create_timer(25.0).connect("timeout", self, "quit", [1])
	var scene := Node.new()
	get_root().add_child(scene)
	set_current_scene(scene)
	yield(self, "idle_frame")
	print("NetPotatoProbe: BEGIN SIMULATION (in-memory packet delivery, no Steam)")
	for count in range(2, 9):
		netp_test_migration(count)
		if completed != count - 1:
			quit(1)
			return
	for count in range(2, 9):
		netp_test_rapid_rejoin(count)
		if not members.empty():
			quit(1)
			return
	netp_test_damage()
	netp_test_prediction()
	netp_test_input_clock()
	netp_test_input_cadence()
	assert(test_idle_traffic())
	netp_test_disagreement()
	netp_test_playback()
	netp_test_replaceable_snapshot_transport()
	if completed != 3 * (8 - 2 + 1):
		quit(1)
		return
	print("NetPotatoProbe: END SIMULATION: live wave migration, combat and conflict checks passed")
	quit(0)


func netp_add(member: int) -> void:
	var binding := SessionTests.FakeSteam.new()
	binding.local_id = member
	binding.owner_id = owner
	binding.members = members
	binding.metadata = metadata
	members.append(member)
	var session := Session.new()
	session.practice_folder = ""
	assert(session.initialize(binding, SessionTests.new().sample_manifest()))
	clients[member] = session
	if members.size() == 1:
		assert(session.create_private_room())
		session.on_lobby_created(1, ROOM)
	else:
		assert(session.wait_for_invite(owner, clients[owner].owner_key()))
		session.on_lobby_invite(owner, ROOM, session.APP_ID)
		binding.deliver_lobby_update(ROOM)
		session.on_lobby_joined(ROOM, 0, false, 1)
	assert(session.lobby_id == ROOM)


func netp_drop(member: int) -> void:
	clients[member].shutdown()
	assert(clients[member].live == null)
	clients[member].free()
	clients.erase(member)
	members.erase(member)


func netp_decode(packet: Dictionary) -> Dictionary:
	var text: String = packet.data.get_string_from_utf8()
	var prefix := str(ROOM) + ":"
	assert(text.begins_with(prefix))
	return JSON.parse(text.substr(prefix.length())).result


func netp_pump(steps: int, omit_receiver: int = 0) -> void:
	for _step in range(steps):
		now += 50
		for member in members:
			var client = clients[member]
			client.steam.owner_id = owner
			client.poll(now)
			owner = client.steam.owner_id
		for sender in members:
			for packet in clients[sender].steam.sent_packets:
				var payload := netp_decode(packet)
				if payload.get("type") == Live.PACKET:
					var transient: bool = payload.kind == "input" or (payload.kind == "state" and payload.has("anchor"))
					var immediate: bool = transient and packet.data.size() <= Session.P2P_UNRELIABLE_LIMIT
					assert(packet.send_type == (Session.P2P_SEND_UNRELIABLE_NO_DELAY if immediate else Session.P2P_SEND_RELIABLE))
				else:
					assert(packet.send_type == Session.P2P_SEND_RELIABLE)
				if packet.peer_id in members and packet.peer_id != omit_receiver:
					clients[packet.peer_id].steam.incoming.append({"remote_steam_id": sender, "data": packet.data})
			clients[sender].steam.sent_packets.clear()


func netp_test_migration(count: int) -> void:
	owner = FIRST
	metadata = {}
	for index in range(count):
		netp_add(FIRST + index)
	var next := FIRST + 1
	assert(not clients[FIRST].start_practice())
	netp_pump(8)
	assert(not clients[next].start_practice())
	assert(clients[FIRST].start_practice())
	assert(not clients[FIRST].invite_player(FIRST + 10))
	clients[next].on_p2p_session_connect_fail(FIRST, 3)
	clients[next]._refresh_members(now)
	assert(clients[next].live == null)
	netp_pump(18)
	var host: Reference = clients[FIRST].live
	var other: Reference = clients[next].live
	assert(host.phase == "running" and other.phase == "running")
	var start: int = host.frame.players[str(next)][Wave.POS_X]
	var own: int = host.frame.players[str(FIRST)][Wave.POS_X]
	other.movement = Vector2.RIGHT
	netp_pump(15)
	assert(host.frame.players[str(next)][Wave.POS_X] > start)
	assert(host.frame.players[str(FIRST)][Wave.POS_X] == own)
	assert(other.local_position(now).x > other.frame.players[other.player][Wave.POS_X])
	assert(host.frame.tick >= 20 and not host.frame.enemies.empty())
	assert(host.timeline.frames.empty() and other.timeline.frames.size() >= 2)
	assert(other.timeline.playback(now) >= 0 and other.timeline.probe == clients[next].peer_states[FIRST].probe)
	var old_stamp: int = other.timeline.frames.back().stamp
	var ahead: Dictionary = other.frame.duplicate(true)
	ahead.tick += 1
	other.receive(host.player, {"kind": "state", "epoch": 1, "run": host.run_id, "host_ms": old_stamp, "frame": ahead, "applied": {}}, now)
	assert(other.frame.tick < ahead.tick)
	host.movement = Vector2.LEFT
	other.movement = Vector2.ZERO
	clients[next].on_p2p_session_connect_fail(FIRST, 3)
	netp_pump(12)
	assert(other.epoch == 1 and other.host == str(FIRST))
	assert(host.frame.players[str(FIRST)][Wave.POS_X] < own)
	assert(FIRST in clients[next].compatible_peers())
	netp_pump(7, next)
	var stale_tick: int = other.frame.tick
	var latest_tick := stale_tick
	for member in members:
		if member != FIRST:
			latest_tick = int(max(latest_tick, clients[member].live.frame.tick))
	if count > 2:
		assert(latest_tick > stale_tick)
	var outdated: Dictionary = host.frame.duplicate(true)
	var identity: String = host.run_id
	netp_drop(FIRST)
	owner = members.back()
	for _step in range(25):
		netp_pump(1)
		if other.phase == "confirming":
			assert(other.frame.tick == latest_tick)
	for member in members:
		var live: Reference = clients[member].live
		assert(live.phase == "running" and live.epoch == 2 and live.host == str(next))
		assert(live.frame.tick > latest_tick and live.run_id == identity)
	if count > 2:
		assert(not clients[next].is_room_owner())
	assert(other.timeline.frames.empty() and other.timeline.probe == null)
	assert(other._prediction._pending.empty() and other._prediction._confirmed_at < 0)
	netp_add(FIRST)
	netp_pump(25)
	assert(owner == FIRST and clients[FIRST].live.phase == "running")
	assert(clients[FIRST].live.host == str(next) and clients[FIRST].live.epoch == 2)
	var before: int = other.frame.tick
	outdated.tick = before + 5
	var bad := {"type": Live.PACKET, "kind": "state", "epoch": 1, "run": identity, "frame": outdated, "host_ms": now + 100, "applied": {}}
	clients[next]._handle_payload(FIRST, JSON.print(bad), now)
	assert(other.frame.tick == before)
	bad.epoch = 2
	bad.frame.players[str(next)][Wave.HP] = -1
	var rejoined: Reference = clients[FIRST].live
	var before_returned: int = rejoined.frame.tick
	clients[FIRST]._handle_payload(next, JSON.print(bad), now)
	assert(rejoined.frame.tick == before_returned)
	assert(clients[FIRST].remove_player(next))
	netp_pump(7)
	assert(clients[next].lobby_id == 0)
	netp_drop(next)
	netp_pump(440)
	for member in members:
		var live: Reference = clients[member].live
		assert(live.epoch == 3 and live.host == str(FIRST) and live.phase == "finished")
		assert(live.frame.tick > before and JSON.print(live.frame, "", true) == JSON.print(rejoined.frame, "", true))
	print("NetPotatoProbe: simulated seats=", count, " migration ticks=", stale_tick, "/", latest_tick, " final=", rejoined.frame.tick)
	for member in members.duplicate():
		netp_drop(member)
	completed += 1


func netp_test_rapid_rejoin(count: int) -> void:
	owner = FIRST
	metadata = {}
	for index in range(count):
		netp_add(FIRST + index)
	netp_pump(8)
	assert(clients[FIRST].start_practice())
	netp_pump(36)
	var authority := FIRST
	if count > 2:
		netp_drop(FIRST)
		owner = members.back()
		authority = FIRST + 1
		netp_pump(30)
	var witness: int = members.back()
	for member in members:
		if member != authority:
			clients[member]._read_packets(now + 1)
	var survivor: Reference = clients[witness].live
	assert(survivor.phase == "running" and survivor.host == str(authority))
	var term: int = survivor.epoch
	var snapshot: String = survivor._digest(survivor.frame)
	var tick: int = survivor.frame.tick
	assert(tick > 0)
	var original: String = metadata[Live.KEY]
	var request := JSON.print({"type": Live.PACKET, "kind": "reattach", "run": survivor.run_id, "epoch": term})
	for member in members:
		if member != owner and member != authority:
			clients[owner]._handle_payload(member, request, now)
	assert(metadata[Live.KEY] == original)
	netp_drop(authority)
	owner = witness
	clients[owner].steam.owner_id = owner
	netp_add(authority)
	for member in members:
		clients[member].steam.failed_key = Live.KEY
	netp_pump(20)
	var returning: Reference = clients[authority].live
	assert(returning != null and returning.frame.empty() and returning.epoch == term)
	assert(metadata[Live.KEY] == original and survivor._digest(survivor.frame) == snapshot)
	for member in members:
		clients[member].steam.failed_key = ""
	var confirmed := false
	for _step in range(60):
		netp_pump(1)
		if returning.phase == "confirming":
			assert(returning._digest(returning.frame) == snapshot)
			confirmed = true
	assert(confirmed and owner == (FIRST if count == 2 else witness))
	var resumed: String = metadata[Live.KEY]
	if owner != authority:
		clients[owner]._handle_payload(authority, request, now)
	assert(metadata[Live.KEY] == resumed)
	for member in members:
		var current: Reference = clients[member].live
		assert(current.phase == "running" and current.epoch == term + 1 and current.frame.tick > tick)
		assert(current.host == str(authority) and current.run_id == survivor.run_id)
	print("NetPotatoProbe: PASS rapid host rejoin seats=", count, " tick=", tick, " resumed=", returning.frame.tick, " epoch=", returning.epoch)
	for member in members.duplicate():
		netp_drop(member)
	completed += 1


func netp_test_damage() -> void:
	var rules := Wave.new()
	assert(rules.load_rules())
	var team := [str(FIRST), str(FIRST + 1)]
	var frame := rules.initial(team)
	var player: Array = frame.players[team[0]]
	frame.players[team[1]][Wave.POS_X] = 100
	frame.tick = 1
	frame.enemies = [[player[0], player[1], 3, 1], [player[0], player[1], 3, 1]]
	assert(not rules.valid(frame, team))
	frame.enemies[1][Wave.BIRTH] = 2
	assert(rules.valid(frame, team))
	rules.advance(frame, "test", team, {})
	assert(player[Wave.HP] == Wave.MAX_HP - 1 and player[Wave.MATERIALS] == 1)
	assert(frame.enemies.size() == 1 and frame.players[team[1]][Wave.MATERIALS] == 0)
	rules.advance(frame, "test", team, {})
	assert(player[Wave.HP] == Wave.MAX_HP - 1)
	completed += 1


func netp_test_prediction() -> void:
	var rules := Wave.new()
	assert(rules.load_rules())
	var team := [str(FIRST), str(FIRST + 1)]
	var initial := rules.initial(team)
	var prediction := Prediction.new()
	var row: Array = initial.players[team[1]]
	var origin := Wave.position(row)
	prediction.record(1, Vector2.RIGHT, 950)
	assert(prediction.display(rules, row, 975) == origin)
	prediction.reconcile(rules, [], row, 0, 1000)
	prediction.record(1, Vector2.RIGHT, 1000)
	var ahead := prediction.display(rules, row, 1025)
	assert(ahead.x > origin.x and Wave.position(row) == origin)
	var confirmed := row.duplicate()
	rules.move_player(confirmed, Vector2.RIGHT)
	prediction.record(2, Vector2.DOWN, 1050)
	prediction.reconcile(rules, row, confirmed, 1, 1075)
	assert(prediction._pending.size() == 1 and prediction._pending.front().number == 2)
	var moved := confirmed.duplicate()
	rules.move_player(moved, Vector2.DOWN)
	prediction.record(3, Vector2.ZERO, 1100)
	assert(prediction.display(rules, confirmed, 1150) == Wave.position(moved))
	prediction.reconcile(rules, confirmed, confirmed, 3, 1150)
	assert(prediction._pending.empty() and prediction.display(rules, confirmed, 1150) == Wave.position(moved))
	assert(prediction.display(rules, confirmed, 1200).y < Wave.position(moved).y)
	assert(prediction.display(rules, confirmed, 1250) == Wave.position(confirmed))
	prediction.record(4, Vector2.LEFT, 1250)
	assert(prediction.display(rules, confirmed, 1400).x < Wave.position(confirmed).x)
	prediction.record(5, Vector2.LEFT, 1400)
	assert(prediction._pending.size() == 1 and prediction.display(rules, confirmed, 1500) == Wave.position(confirmed))
	prediction.reconcile(rules, confirmed, confirmed, 3, 1500)
	prediction.record(6, Vector2.LEFT, 1500)
	for stamp in [1600, 1700, 1800]:
		prediction.reconcile(rules, confirmed, confirmed, 3, stamp)
	assert(prediction._pending.empty() and prediction.display(rules, confirmed, 1900) == Wave.position(confirmed))
	prediction.record(7, Vector2.DOWN, 1900)
	moved[Wave.POS_X] += 600
	prediction.reconcile(rules, confirmed, moved, 6, 1950)
	assert(prediction.display(rules, moved, 1950) == Wave.position(moved))
	prediction.record(8, Vector2.LEFT, 2000)
	moved[Wave.HP] = 0
	prediction.reconcile(rules, confirmed, moved, 7, 2050)
	assert(prediction._pending.empty() and prediction._confirmed_at < 0)
	print("NetPotatoProbe: PASS movement prediction, partial ack, stop, correction, expiry and death")
	completed += 1


func netp_test_input_clock() -> void:
	var team := [str(FIRST), str(FIRST + 1)]
	var identity := "clock".sha256_text()
	var host := Live.new()
	assert(host.accept(Live.descriptor(identity, 1, team[0], team), team[0], true))
	host.set_present(team)
	host.receive(team[1], {"kind": "report", "run": identity, "epoch": 1, "frame": {}, "source": 0}, 1000)
	host.step(1000, [FIRST + 1])
	host.receive(team[1], {"kind": "ack", "run": identity, "epoch": 1, "digest": host._baseline}, 1050)
	var key = JSON.parse(host.step(1050, [FIRST + 1])).result
	var probe := Live.LinkProbe.new()
	probe.next_ping(1000)
	probe.receive({"type": "pong", "stamp": "1000", "remote_ms": 51025}, 1050)
	var packet := {"kind": "input", "run": identity, "epoch": 1, "number": 2, "horizontal": 200, "vertical": 100, "sample_ms": 50550}
	host.receive(team[1], packet, 1050, probe)
	assert(host._inputs.empty())
	packet.sample_ms = 51000
	host.receive(team[1], packet, 1050, probe)
	assert(host._inputs[team[1]].at == 1000 and host._applied.empty())
	host.receive(team[1], {"kind": "report", "run": identity, "epoch": 1}, 1060)
	packet.horizontal = 0
	for number in [1, 2]:
		packet.number = number
		host.receive(team[1], packet, 1070, probe)
	assert(host._inputs[team[1]].direction == Vector2.RIGHT)
	var state = JSON.parse(host.step(1100, [FIRST + 1])).result
	assert(state.applied[team[1]] == 2)
	for stamp in range(1150, 1500, 50):
		host.step(stamp, [FIRST + 1])
	var last := Wave.position(host.frame.players[team[1]])
	host.step(1500, [FIRST + 1])
	assert(Wave.position(host.frame.players[team[1]]) == last)
	var guest := Live.new()
	assert(guest.accept(Live.descriptor(identity, 1, team[0], team), team[1]))
	guest.set_present(team)
	state.host_ms = 51250
	assert(state.anchor == key.frame.tick)
	guest.receive(team[0], state, 1490, probe)
	assert(guest.frame.empty())
	key.host_ms = 51200
	guest.receive(team[0], key, 1495, probe)
	guest.receive(team[0], state, 1500, probe)
	assert(guest.frame.tick == state.frame.tick and guest._prediction._confirmed_at < 0)
	guest.movement = Vector2.RIGHT
	var fresh = JSON.parse(guest.step(1500, [FIRST])).result
	assert(fresh.number == 3 and guest.local_position(1525) == Wave.position(state.frame.players[team[1]]))
	print("NetPotatoProbe: PASS 50s clock offset, stale, duplicate, reordered and lost input")
	completed += 1


func netp_test_replaceable_snapshot_transport() -> void:
	var steam := SessionTests.FakeSteam.new()
	steam.local_id = FIRST
	steam.owner_id = FIRST
	steam.members = [FIRST, FIRST + 1]
	var session := Session.new()
	assert(session.initialize(steam, SessionTests.new().sample_manifest()))
	session.lobby_id = ROOM
	var small := "x".repeat(Session.P2P_UNRELIABLE_LIMIT - str(ROOM).length() - 1)
	assert(session.send_payload(FIRST + 1, small, Session.P2P_SEND_UNRELIABLE_NO_DELAY))
	assert(steam.sent_packets.back().send_type == Session.P2P_SEND_UNRELIABLE_NO_DELAY)
	assert(session.send_payload(FIRST + 1, small + "x", Session.P2P_SEND_UNRELIABLE_NO_DELAY))
	assert(steam.sent_packets.back().send_type == Session.P2P_SEND_RELIABLE)
	session.shutdown()
	session.free()
	print("NetPotatoProbe: PASS replaceable snapshot MTU fallback and reliable delivery")
	completed += 1


func test_idle_traffic() -> bool:
	var team := [str(FIRST), str(FIRST + 1)]
	var descriptor := Live.descriptor("idle".sha256_text(), 1, team[0], team)
	var host := Live.new()
	var guest := Live.new()
	assert(host.accept(descriptor, team[0], true) and guest.accept(descriptor, team[1]))
	host.set_present(team)
	guest.set_present(team)
	host.phase = "running"
	host._next_step = 1050
	var sent := 0
	var total := 0
	for stamp in range(1000, 3000, 50):
		var state := host.step(stamp, [FIRST + 1])
		if not state.empty():
			guest.receive(team[0], JSON.parse(state).result, stamp)
		var input := guest.step(stamp, [FIRST])
		if not input.empty():
			sent += 1
			total += input.to_utf8().size()
			host.receive(team[1], JSON.parse(input).result, stamp)
	assert(sent >= 10 and sent <= 12)
	guest.movement = Vector2.RIGHT
	assert(not guest.step(3000, [FIRST]).empty())
	guest.movement = Vector2.ZERO
	assert(not guest.step(3050, [FIRST]).empty() and not guest.step(3100, [FIRST]).empty())
	print("NetPotatoProbe: PASS idle traffic packets=", sent, "/40 bytes=", total, " move and unacknowledged stop sent")
	return true


func netp_test_input_cadence() -> void:
	var team := [str(FIRST), str(FIRST + 1)]
	var identity := "cadence".sha256_text()
	for fps in [30, 60, 144]:
		var guest := Live.new()
		assert(guest.accept(Live.descriptor(identity, 1, team[0], team), team[1]))
		guest.set_present(team)
		guest.step(990, [FIRST])
		var frame := guest.rules.initial(team)
		guest.receive(team[0], {"kind": "state", "epoch": 1, "run": identity, "frame": frame, "host_ms": 51000, "applied": {}}, 1000)
		guest.movement = Vector2.RIGHT
		var sent := 0
		for index in range(fps):
			var stamp := 1000 + int(index * 1000.0 / fps)
			if not guest.step(stamp, [FIRST]).empty():
				sent += 1
			guest.local_position(stamp)
		assert(sent == Wave.HZ and guest.local_position(2000) == Wave.position(frame.players[team[1]]))
	print("NetPotatoProbe: PASS 20 inputs/s at 30, 60 and 144 FPS, no prediction after stall")
	completed += 1


func netp_test_disagreement() -> void:
	var team := [str(FIRST), str(FIRST + 1)]
	var identity := "test".sha256_text()
	var live := Live.new()
	assert(live.accept(Live.descriptor(identity, 1, team[0], team), team[0], true))
	assert(live.accept(Live.descriptor(identity, 2, team[0], team), team[0]))
	live.set_present(team)
	assert(live.step(5000, [FIRST + 1]).empty() and live.phase == "collecting")
	var conflict: Dictionary = live.frame.duplicate(true)
	conflict.players[team[1]][Wave.HP] -= 1
	live.receive(team[1], {"kind": "report", "epoch": 2, "run": identity, "frame": conflict, "source": 1}, 5100)
	assert(live.step(5200, [FIRST + 1]).empty() and live.phase == "conflict")
	completed += 1


func netp_test_playback() -> void:
	var team := [str(FIRST), str(FIRST + 1)]
	var identity := "playback".sha256_text()
	var guest := Live.new()
	assert(guest.accept(Live.descriptor(identity, 1, team[0], team), team[1]))
	guest.set_present(team)
	var frame := guest.rules.initial(team)
	var packet := {"kind": "state", "run": identity, "epoch": 1, "host_ms": 50000, "frame": frame, "applied": {}}
	frame.tick = 2
	frame.enemies = [[100, 200, 3, 1], [900, 300, 3, 2]]
	frame.players[team[0]][Wave.POS_X] = 300
	guest.receive(team[0], JSON.parse(JSON.print(packet)).result, 100)
	packet.host_ms += 100
	frame.tick += 2
	frame.enemies = [[800, 300, 3, 2], [200, 200, 3, 1]]
	frame.players[team[0]][Wave.POS_X] = 400
	guest.receive(team[0], JSON.parse(JSON.print(packet)).result, 200)
	var confirmed := JSON.print(guest.frame, "", true)
	assert(guest.timeline.playback(250) == 50050)
	assert(guest.timeline.position(1) == Vector2(150, 200))
	assert(guest.timeline.position(2) == Vector2(850, 300))
	assert(guest.timeline.position(-FIRST).x == 350)
	assert(not guest.timeline.frames.back().rows.has(-(FIRST + 1)))
	assert(JSON.print(guest.frame, "", true) == confirmed)
	assert(guest.accept(Live.descriptor(identity, 2, team[0], team), team[1]))
	packet.epoch = 2
	packet.host_ms = 20
	guest.receive(team[0], JSON.parse(JSON.print(packet)).result, 300)
	assert(guest.timeline.playback(300) == 20 and guest.timeline.position(1) == Vector2(200, 200))
	print("NetPotatoProbe: PASS practice birth ordering, independent clocks and immutable confirmed frame")
	completed += 1
