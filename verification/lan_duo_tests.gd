extends SceneTree

const Session = preload("../session/private_lobby_session.gd")
const Indicator = preload("../ui/latency_indicator.gd")

var session: Node
var host_side := false
var joined := false
var finished := false
var deadline := 0
var disconnected := false


func _init() -> void:
	call_deferred("start")


func start() -> void:
	get_root().get_node("CursorManager").set_process(false)
	host_side = OS.get_cmdline_args().has("--netpotato-lan-host")
	if host_side == OS.get_cmdline_args().has("--netpotato-lan-guest"):
		quit(1)
		return
	deadline = OS.get_ticks_msec() + 20000
	create_timer(25.0).connect("timeout", self, "quit", [1])
	var manifest := {"protocol_version": Session.CompatibilityManifest.PROTOCOL_VERSION, "game_version": "lan-test", "loader_version": "lan-test", "updates": [], "dlcs": [], "mods": []}
	session = Session.new()
	session.practice_folder = ""
	get_root().add_child(session)
	assert(session.initialize_lan(manifest, 10000000000000001 if host_side else 10000000000000002))
	session.connect("session_error", self, "on_error")
	var key := OS.get_environment("NETPOTATO_TEST_KEY")
	assert(session.RoomKey.valid(key))
	if host_side:
		assert(session.lan.open("", session.local_player_id(), key, manifest))
		session._room_key = key
		assert(session._discovery.open(key, false, OS.get_ticks_msec(), true))
	else:
		assert(session.join_invitation_code(session.InvitationCode.local(key)).empty())
		assert(session._discovery.open(key, true, OS.get_ticks_msec(), true))
	while OS.get_ticks_msec() < deadline:
		if session.compatible_peers().size() == 1:
			joined = true
			if host_side and session.live == null:
				assert(session.start_practice())
		if host_side and session._managed_requested and session._battle_backend != null and not disconnected:
			if session._battle_backend.compressed >= 5 and not session._battle_backend._original.empty():
				session._battle_backend._socket.disconnect_from_host()
				disconnected = true
		if session.live != null and session.live.phase == "running" and session.live.frame.get("tick", 0) >= 80:
			var peer: int = session.compatible_peers()[0] if not session.compatible_peers().empty() else 0
			if peer > 0 and session.peer_states[peer].probe.rtt_ms >= 0:
				if host_side and session._managed_requested:
					assert(disconnected and session._battle_backend.failed)
					print("NetPotatoProbe: PASS LAN continued after worker disconnect")
				var indicator := Indicator.new()
				session.add_child(indicator)
				indicator.bind_session(session)
				var reading: int = session.peer_states[peer].probe.rtt_ms
				assert(indicator.get_node("Milliseconds").text == ("本机" if host_side else "%d ms" % reading))
				assert(indicator.state == (Indicator.PENDING if host_side else Indicator.signal_state(reading)))
				indicator.free()
				print("NetPotatoProbe: independent LAN ", "host" if host_side else "guest", " running tick=", session.live.frame.tick, " RTT=", session.peer_states[peer].probe.rtt_ms)
				finished = true
				break
		yield(self, "idle_frame")
	if not joined or not finished:
		print("NetPotatoProbe: FAIL: LAN gameplay deadline phase=", session.room_status().phase, " wave=", session.live.phase if session.live != null else "none")
		quit(1)
		return
	if not host_side:
		yield(create_timer(2.0), "timeout")
		session.leave_room()
		assert(session.lobby_id == 0 and session.lan.socket == null)
		print("NetPotatoProbe: independent LAN guest exit passed")
		quit(0)
		return
	deadline = OS.get_ticks_msec() + 5000
	while OS.get_ticks_msec() < deadline and session.lan.members.size() != 1:
		yield(self, "idle_frame")
	if session.lan.members.size() != 1 or not session.compatible_peers().empty():
		print("NetPotatoProbe: FAIL: host did not observe leave members=", session.lan.members, " peers=", session.compatible_peers())
		quit(1)
		return
	session.leave_room()
	assert(session.create_private_room())
	session.leave_room()
	print("NetPotatoProbe: independent LAN host membership cleanup and port reuse passed")
	quit(0)


func on_error(message: String) -> void:
	print("NetPotatoProbe: FAIL: ", message)
	quit(1)
