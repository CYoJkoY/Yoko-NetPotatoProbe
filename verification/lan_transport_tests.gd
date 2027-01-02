extends SceneTree

const LanTransport = preload("../session/lan_transport.gd")
const Manifest = preload("../session/compatibility_manifest.gd")
const Discovery = preload("../session/lan_discovery.gd")
const Session = preload("../session/private_lobby_session.gd")


func _init() -> void:
	call_deferred("run")


func test_discovery_batch(responder: Reference, secret: String) -> bool:
	var seekers := []
	for _slot in range(7):
		var seeker := Discovery.new()
		assert(seeker.open(secret, true, 0, true))
		assert(seeker.poll(secret, 0).empty())
		seekers.append(seeker)
	var deadline := OS.get_ticks_msec() + 1000
	while responder.socket.get_available_packet_count() < seekers.size() and OS.get_ticks_msec() < deadline:
		OS.delay_msec(1)
	responder.poll(secret, 10000)
	for seeker in seekers:
		while seeker.socket.get_available_packet_count() == 0 and OS.get_ticks_msec() < deadline:
			OS.delay_msec(1)
		assert(seeker.poll(secret, Discovery.TIMEOUT_MS) == "127.0.0.1")
		assert(seeker.error.empty() and seeker._remaining == Discovery.ATTEMPTS - 1)
		seeker.close()
	print("NetPotatoProbe: PASS seven concurrent discovery replies at deadline")
	return true


func poll_room(room: Array) -> void:
	for participant in room:
		participant.poll(OS.get_ticks_msec())
	OS.delay_msec(2)


func wait_for_roster(room: Array) -> bool:
	var deadline := OS.get_ticks_msec() + 2000
	while OS.get_ticks_msec() < deadline:
		poll_room(room)
		var synced := true
		for participant in room:
			assert(participant.error.empty())
			if participant.members.size() != room.size() or participant.members != room[0].members or not participant.local_id in participant.members:
				synced = false
		if synced:
			return true
	return false


func test_group(host: Reference, guest: Reference, secret: String, manifest: Dictionary) -> bool:
	var room := [host, guest]
	var duplicate := LanTransport.new()
	assert(duplicate.open("127.0.0.1", guest.local_id, secret, manifest))
	var deadline := OS.get_ticks_msec() + 1000
	while duplicate.error.empty() and OS.get_ticks_msec() < deadline:
		poll_room([host, guest, duplicate])
	assert(not duplicate.error.empty() and host.members.size() == 2 and host._pending.empty())
	duplicate.close()
	for slot in range(2, 8):
		var participant := LanTransport.new()
		assert(participant.open("127.0.0.1", host.local_id + slot, secret, manifest))
		room.append(participant)
	assert(wait_for_roster(room))
	var target: Reference = room[7]
	var message := "relayed".to_utf8()
	assert(guest.send(target.local_id, message, true))
	assert(host.send(target.local_id, message, true))
	deadline = OS.get_ticks_msec() + 1000
	while target.incoming.size() < 2 and OS.get_ticks_msec() < deadline:
		poll_room(room)
	assert(target.incoming.size() == 2 and room[2].incoming.empty())
	var senders := []
	for packet in target.incoming:
		assert(packet.data == message)
		senders.append(packet.sender)
	assert(guest.local_id in senders and host.local_id in senders)
	assert(guest.receive_stats().samples > 0 and guest.receive_stats().sent_bytes > 0)
	var identity: int = guest.local_id
	guest.close()
	var closed: Dictionary = guest.receive_stats()
	assert(guest.local_id == identity and guest.socket == null and guest._stamp.empty())
	assert(closed.samples == 0 and closed.packets == 0 and closed.sent_bytes == 0)
	assert(closed.peak_queued == 0 and closed.flushed_ticks == 0 and closed.sent_packets == 0)
	room.erase(guest)
	assert(wait_for_roster(room))
	assert(host.incoming.empty() and target.incoming.size() == 1 and target.incoming[0].sender == host.local_id)
	assert(guest.open("127.0.0.1", host.local_id + 1, secret, manifest))
	room.append(guest)
	assert(wait_for_roster(room))
	assert(host.remove(guest.local_id))
	room.erase(guest)
	assert(wait_for_roster(room))
	guest.close()
	assert(guest.open("127.0.0.1", host.local_id + 1, secret, manifest))
	deadline = OS.get_ticks_msec() + 1500
	while guest.error.empty() and OS.get_ticks_msec() < deadline:
		poll_room(room)
		guest.poll(OS.get_ticks_msec())
	assert(not guest.error.empty() and not guest.local_id in host.members and host._pending.empty())
	for participant in room:
		if participant != host:
			participant.close()
	print("NetPotatoProbe: PASS eight loopback LAN seats, duplicate rejection, relay, leave, rejoin and kick")
	return true


func ready_room(room: Array) -> bool:
	var deadline := OS.get_ticks_msec() + 4500
	while OS.get_ticks_msec() < deadline:
		poll_room(room)
		var ready := true
		for member in room:
			if member.compatible_peers().size() != room.size() - 1 or member.lobby_id == 0 or member.lobby_id != room[0].lobby_id:
				ready = false
		if ready:
			return true
	return false


func test_successor(manifest: Dictionary) -> bool:
	var host := Session.new()
	var next := Session.new()
	var guest := Session.new()
	var room := [host, next, guest]
	for index in range(room.size()):
		assert(room[index].initialize_lan(manifest, 10000000000000001 + index))
	assert(host.create_private_room() and not host.prepare_departure())
	var flushed: int = host.lan.receive_stats().flushed_ticks
	host.poll(OS.get_ticks_msec())
	assert(host.lan.receive_stats().flushed_ticks == flushed)
	var secret := host.owner_key()
	assert(next.join_lan("127.0.0.1", secret) and ready_room([host, next]))
	assert(guest.join_lan("127.0.0.1", secret) and ready_room(room))
	assert(test_native_launch(room))
	assert(not guest.prepare_departure())
	host.lan.blocked.append(10000000000000004)
	host.checkpoints = Reference.new()
	assert(not host.prepare_departure())
	host.checkpoints = null
	assert(host.prepare_departure() and not host.prepare_departure())
	var deadline := OS.get_ticks_msec() + 320
	while OS.get_ticks_msec() < deadline and (next.lan.succession.empty() or guest.lan.succession.empty()):
		poll_room([host.lan, next.lan, guest.lan])
	assert(not next.lan.succession.empty() and not guest.lan.succession.empty())
	host.leave_room()
	next._resume_lan_lobby(OS.get_ticks_msec(), true)
	guest._resume_lan_lobby(OS.get_ticks_msec(), true)
	assert(guest.reconnecting_lan() and guest.room_status().phase == "discovering")
	assert(next.is_room_owner() and next.owner_key() != secret and next.lan.blocked == [10000000000000004])
	assert(ready_room([next, guest]) and guest.room_owner_id() == next.local_player_id())
	assert(not guest.reconnecting_lan() and host.local_player_id() != guest.room_owner_id())
	for member in room:
		member.shutdown()
		member.free()
	print("NetPotatoProbe: PASS private LAN lobby succession, new secret, exclusions and compatibility recheck")
	return true


func test_idle_host_loss(manifest: Dictionary) -> bool:
	var host := Session.new()
	var next := Session.new()
	var guest := Session.new()
	var room := [host, next, guest]
	for index in range(room.size()):
		assert(room[index].initialize_lan(manifest, 10000000000000101 + index))
		room[index]._discovery._loopback = true
	assert(host.create_private_room())
	for member in [next, guest]:
		assert(member.join_lan("127.0.0.1", host.owner_key()))
	var deadline := OS.get_ticks_msec() + 5000
	while OS.get_ticks_msec() < deadline and (host.compatible_peers().size() != 2 or next.lan.recovery_offer.empty() or guest.lan.recovery_offer.empty()):
		poll_room(room)
	assert(host.compatible_peers().size() == 2 and not next.lan.recovery_offer.empty() and not guest.lan.recovery_offer.empty())
	var old_room: int = host.lobby_id
	host.leave_room()
	deadline = OS.get_ticks_msec() + 5000
	while OS.get_ticks_msec() < deadline and (next.room_owner_id() != next.local_player_id() or guest.room_owner_id() != next.local_player_id() or next.compatible_peers().size() != 1 or guest.compatible_peers().size() != 1 or next.recovering_native_lan() or guest.recovering_native_lan()):
		poll_room([next, guest])
	assert(next.lobby_id > 0 and next.lobby_id != old_room and next.room_owner_id() == next.local_player_id())
	assert(guest.room_owner_id() == next.local_player_id() and next.compatible_peers().size() == 1 and guest.compatible_peers().size() == 1)
	assert(not next.recovering_native_lan() and not guest.recovering_native_lan())
	next.leave_room()
	guest.leave_room()
	for participant in room:
		participant.free()
	print("NetPotatoProbe: PASS sudden idle LAN host loss recovers before seat grace expiry with compatibility recheck")
	return true


func test_native_launch(room: Array) -> bool:
	var host = room[0]
	assert(not room[1].start_native_run())
	host.lobby_presence.next_sample = 0
	host.lobby_presence.poll(host, OS.get_ticks_msec())
	assert(not host.start_native_run())
	assert(room[1].set_lobby_ready(true))
	var ready_deadline := OS.get_ticks_msec() + 1500
	while OS.get_ticks_msec() < ready_deadline and not host.lobby_presence.ready(room[1].local_player_id()):
		poll_room(room)
	assert(host.lobby_presence.ready(room[1].local_player_id()))
	assert(not host.lobby_presence.ready(room[2].local_player_id()) and not host.start_native_run())
	assert(not room[1].set_lobby_ready(true, room[2].local_player_id()))
	assert(host.set_lobby_ready(true, room[2].local_player_id()))
	ready_deadline = OS.get_ticks_msec() + 1500
	while OS.get_ticks_msec() < ready_deadline and not room[1].lobby_presence.ready(room[2].local_player_id()):
		poll_room(room)
	assert(room[1].lobby_presence.ready(room[2].local_player_id()))
	print("NetPotatoProbe: PASS LAN independent readiness, remote request, owner override and replicated state")
	assert(host.start_native_run())
	var deadline := OS.get_ticks_msec() + 1500
	while OS.get_ticks_msec() < deadline and (room[1].native_launch.empty() or room[2].native_launch.empty()):
		poll_room(room)
	for participant in room:
		assert(JSON.print(participant.native_launch) == JSON.print(host.native_launch) and participant.live == null)
	var peer_ids: Array = host.compatible_peers().duplicate()
	assert(host.vote_native("difficulty", {"difficulty": 0}))
	assert(room[1].vote_native("difficulty", {"difficulty": 3}))
	assert(room[2].vote_native("difficulty", {"difficulty": 3}))
	deadline = OS.get_ticks_msec() + 1500
	while OS.get_ticks_msec() < deadline and host.native_ballots.difficulty.votes.size() < 3:
		poll_room(room)
	assert(host.native_ballots.difficulty.votes.size() == 3)
	assert(host.NativeBallot.winner(host.native_ballots.difficulty, "difficulty", host.local_player_id()) == 3)
	assert(not room[1].moderate_native("difficulty", "difficulty", "decide"))
	assert(host.moderate_native("difficulty", "difficulty", "veto"))
	assert(host.NativeBallot.winner(host.native_ballots.difficulty, "difficulty", host.local_player_id()) == 0)
	assert(host.moderate_native("difficulty", "difficulty", "decide"))
	host.advance_native_ballots(OS.get_ticks_msec())
	host.advance_native_ballots(host.native_ballots.difficulty.deadline + 1)
	assert(host.native_ballots.difficulty.result.empty())
	assert(host.moderate_native("difficulty", "difficulty", "confirm"))
	deadline = OS.get_ticks_msec() + 1500
	while OS.get_ticks_msec() < deadline and room[2].native_ballots.difficulty.result.empty():
		poll_room(room)
	for participant in room:
		assert(participant.native_ballots.difficulty.result.difficulty == 0)
	assert(host.compatible_peers() == peer_ids and not host.local_player_id() in host.compatible_peers())
	print("NetPotatoProbe: PASS LAN selection votes, owner veto and decision, peer-cache isolation")
	assert(not room[1].configure_native_run(0, 0))
	assert(host.configure_native_run(1, 3))
	deadline = OS.get_ticks_msec() + 1500
	while OS.get_ticks_msec() < deadline and room[2].native_launch.get("action") != "configure":
		poll_room(room)
	for participant in room:
		assert(JSON.print(participant.native_launch) == JSON.print(host.native_launch))
	room[1].cancel_native_run()
	deadline = OS.get_ticks_msec() + 1500
	while OS.get_ticks_msec() < deadline and (not host.native_launch.empty() or not room[2].native_launch.empty()):
		poll_room(room)
	for participant in room:
		assert(participant.native_launch.empty())
	print("NetPotatoProbe: PASS reliable LAN original-run launch, host configuration and client cancellation")
	return true


func run() -> void:
	get_root().get_node("CursorManager").set_process(false)
	create_timer(15.0).connect("timeout", self, "quit", [1])
	assert(LanTransport.private_address("127.0.0.1"))
	assert(LanTransport.private_address("192.168.1.8"))
	assert(not LanTransport.private_address("8.8.8.8"))
	var manifest := {"protocol_version": Manifest.PROTOCOL_VERSION, "game_version": "lan-test", "loader_version": "lan-test", "updates": [], "dlcs": [], "mods": []}
	var secret := "00112233445566778899aabbccddeeff"
	var host := LanTransport.new()
	var guest := LanTransport.new()
	assert(host.open("", 10000000000000001, secret, manifest))
	secret = LanTransport.RoomKey.generate()
	assert(host.rotate_key(secret))
	var responder := Discovery.new()
	var seeker := Discovery.new()
	assert(responder.open(secret, false, 0, true))
	var invalid := LanTransport.RoomKey.generate()
	assert(seeker.open(invalid, true, 0, true))
	for stamp in range(0, Discovery.TIMEOUT_MS + 1, 40):
		assert(seeker.poll(invalid, stamp).empty())
		responder.poll(secret, stamp)
	assert(seeker._remaining == 0 and not seeker.error.empty())
	assert(seeker.open(secret, true, 0, true))
	assert(not secret in seeker._query.get_string_from_ascii())
	assert(seeker._query.get_string_from_ascii() != seeker._expected)
	var address := ""
	for stamp in range(Discovery.TIMEOUT_MS, Discovery.TIMEOUT_MS * 2, 40):
		address = seeker.poll(secret, stamp - Discovery.TIMEOUT_MS)
		responder.poll(secret, stamp)
		if not address.empty():
			break
		OS.delay_msec(2)
	assert(address == "127.0.0.1")
	seeker.close()
	var discovery_ok := test_discovery_batch(responder, secret)
	responder.close()
	if not discovery_ok:
		quit(1)
		return
	var mismatch := manifest.duplicate(true)
	mismatch.game_version = "other-build"
	assert(guest.open(address, 10000000000000002, secret, mismatch))
	var mismatch_deadline := OS.get_ticks_msec() + 1000
	while guest.error.empty() and OS.get_ticks_msec() < mismatch_deadline:
		poll_room([host, guest])
	assert(guest.error == "NETP_ERR_COMPAT" and host.members == [host.local_id] and guest.members.empty())
	guest.close()
	assert(guest.open(address, 10000000000000002, secret, manifest))
	var deadline := OS.get_ticks_msec() + 5000
	while OS.get_ticks_msec() < deadline and (host.members.size() != 2 or guest.members.size() != 2):
		host.poll(OS.get_ticks_msec())
		guest.poll(OS.get_ticks_msec())
		OS.delay_msec(5)
	assert(guest.error.empty() and host.members.size() == 2 and guest.members.size() == 2)
	assert(not guest.rotate_key(secret) and not host.rotate_key(LanTransport.RoomKey.generate()))
	var message := "lan-payload".to_utf8()
	assert(guest.send(host.local_id, message, true))
	deadline = OS.get_ticks_msec() + 1000
	while OS.get_ticks_msec() < deadline and host.incoming.empty():
		host.poll(OS.get_ticks_msec())
		guest.poll(OS.get_ticks_msec())
		OS.delay_msec(5)
	assert(host.incoming.size() == 1)
	assert(host.incoming[0].sender == guest.local_id)
	assert(host.incoming[0].data == message)
	var group_ok := test_group(host, guest, secret, manifest)
	guest.close()
	host.close()
	if not group_ok or not test_successor(manifest) or not test_idle_host_loss(manifest):
		quit(1)
		return
	print("NetPotatoProbe: private LAN transport handshake, manifest check, and payload passed")
	quit(0)
