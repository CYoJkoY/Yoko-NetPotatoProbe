extends SceneTree

const Session = preload("../session/private_lobby_session.gd")
const Exchange = preload("../run/checkpoint_exchange.gd")
const EnemyStream = preload("../run/native_enemy_stream.gd")
const Recovery = preload("../session/native_lan_recovery.gd")
const Tests = preload("private_lobby_session_tests.gd")
const HOST := 76561198000000001
const NEXT := HOST + 1
const GUEST := HOST + 2

var last_error := ""


func record_error(reason: String) -> void:
	last_error = reason


func _init() -> void:
	call_deferred("run")


func pump(room: Array) -> void:
	for session in room:
		session.poll()
	OS.delay_msec(2)


func compatible(room: Array) -> bool:
	for session in room:
		if session.compatible_peers().size() != room.size() - 1:
			return false
	return true


func run() -> void:
	get_root().get_node("CursorManager").set_process(false)
	create_timer(18.0).connect("timeout", self, "quit", [1])
	var room := []
	var manifest: Dictionary = Tests.new().sample_manifest()
	for player in [HOST, NEXT, GUEST]:
		var session := Session.new()
		get_root().add_child(session)
		session.set_process(false)
		assert(session.initialize_lan(manifest, player))
		room.append(session)
	var host: Node = room[0]
	assert(host.create_private_room())
	for session in [room[1], room[2]]:
		assert(session.join_lan("127.0.0.1", host.owner_key()))
	var deadline := OS.get_ticks_msec() + 2000
	while not compatible(room) and OS.get_ticks_msec() < deadline:
		pump(room)
	assert(compatible(room))
	var roster := [HOST, NEXT, GUEST]
	for session in room:
		session.native_rules = Session.NativeRunRules.new()
		assert(session.native_rules.configure("b".repeat(64), roster))
		session.checkpoints = Exchange.new()
		session.checkpoints.peers = roster.duplicate()
		session.checkpoints.peers.erase(session.local_player_id())
		session.checkpoints.enemy_stream = EnemyStream.new()
		session.checkpoints.enemy_stream.host = HOST
		session.checkpoints.enemy_stream.checkpoint = "a".repeat(64)
		session.checkpoints.prepared_wave = "a".repeat(64)
		session.checkpoints.enemy_stream._finished = true
	assert(host._discovery.open(host.owner_key(), false, OS.get_ticks_msec(), true))
	deadline = OS.get_ticks_msec() + 1500
	while (room[1].lan.recovery_offer.empty() or JSON.print(room[1].lan.recovery_offer) != JSON.print(room[2].lan.recovery_offer)) and OS.get_ticks_msec() < deadline:
		pump(room)
	assert(not room[1].lan.recovery_offer.empty() and JSON.print(room[1].lan.recovery_offer) == JSON.print(room[2].lan.recovery_offer))
	var plan: Dictionary = room[1].lan.recovery_offer.duplicate(true)
	var expiring := Recovery.new()
	assert(expiring.configure(room[2].lan, [HOST, NEXT], OS.get_ticks_msec()))
	var reservation: Array = host.lan._recovery_packet.duplicate(true)
	host.lan._publish()
	assert(host.lan._recovery_packet == reservation)
	assert(plan.owner == NEXT and plan.members == roster)
	assert(not Recovery.new().configure(host.lan, [NEXT, GUEST], 0))
	assert(not Recovery.new().configure(room[1].lan, [HOST], 0))
	var invalid := ["reserve", str(host.lobby_id), str(GUEST), host.LanTransport.RoomKey.generate(), [], [str(HOST), str(NEXT), str(GUEST)]]
	room[1].lan._accept_recovery(invalid)
	assert(JSON.print(room[1].lan.recovery_offer) == JSON.print(plan))
	invalid[2] = str(NEXT)
	invalid[5] = [str(HOST), str(NEXT), str(NEXT)]
	room[1].lan._accept_recovery(invalid)
	assert(JSON.print(room[1].lan.recovery_offer) == JSON.print(plan))
	host.lan.socket.close_connection(0)
	host._discovery.close()
	var survivors := [room[1], room[2]]
	deadline = OS.get_ticks_msec() + 4000
	while not room[1].recovering_native_lan() and OS.get_ticks_msec() < deadline:
		pump([room[1]])
	assert(room[1].recovering_native_lan() and room[1].is_room_owner())
	assert(room[1].checkpoints.peers == [GUEST] and not room[1]._checkpoint_roster_valid())
	assert(not room[1]._native_lan_recovery.ready(room[1]))
	deadline = OS.get_ticks_msec() + 4000
	while not room[2].recovering_native_lan() and OS.get_ticks_msec() < deadline:
		pump([room[2]])
	assert(room[2].recovering_native_lan())
	var recovery_deadline: int = room[2]._native_lan_recovery.deadline
	room[2]._discovery.error = "NETP_ERR_LAN_NOT_FOUND"
	room[2].poll()
	assert(room[2].recovering_native_lan() and room[2]._discovery.error.empty())
	assert(room[2]._native_lan_recovery.deadline == recovery_deadline)
	deadline = OS.get_ticks_msec() + 5000
	while (not compatible(survivors) or room[1].recovering_native_lan() or room[2].recovering_native_lan()) and OS.get_ticks_msec() < deadline:
		pump(survivors)
	assert(compatible(survivors) and not room[1].recovering_native_lan() and not room[2].recovering_native_lan())
	assert(room[2].room_owner_id() == NEXT and room[2].checkpoints.peers == [NEXT])
	assert(room[1].native_handover_pending and room[2].native_handover_pending)
	print("NetPotatoProbe: PASS three-member ENet recovery retains both survivors, rejects invalid plans and waits for compatibility; not physical LAN")
	room[2].connect("session_error", self, "record_error")
	room[2]._native_lan_recovery = expiring
	room[2].poll(expiring.deadline)
	assert(last_error == "NETP_ERR_MIGRATION" and room[2].lobby_id == 0 and room[2].checkpoints == null)
	assert(not room[2].recovering_native_lan() and room[2].lan.socket == null)
	print("NetPotatoProbe: PASS discovery retries retain the original deadline; expired recovery exits without starting another authority")
	for session in room:
		session.shutdown()
		session.free()
	quit(0)
