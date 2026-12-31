extends SceneTree

const LanTransport = preload("../session/lan_transport.gd")
const Manifest = preload("../session/compatibility_manifest.gd")
const Discovery = preload("../session/lan_discovery.gd")


func _init() -> void:
	call_deferred("run")


func test_discovery_batch(responder: Reference, secret: String) -> void:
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


func poll_room(room: Array) -> void:
	for participant in room:
		participant.poll(OS.get_ticks_msec())
	OS.delay_msec(2)


func wait_for_roster(room: Array) -> void:
	var deadline := OS.get_ticks_msec() + 2000
	while OS.get_ticks_msec() < deadline:
		poll_room(room)
		var synced := true
		for participant in room:
			assert(participant.error.empty())
			if participant.members.size() != room.size() or participant.members != room[0].members or not participant.local_id in participant.members:
				synced = false
		if synced:
			return
	assert(false)


func test_group(host: Reference, guest: Reference, secret: String, manifest: Dictionary) -> void:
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
	wait_for_roster(room)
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
	guest.close()
	room.erase(guest)
	wait_for_roster(room)
	assert(host.incoming.empty() and target.incoming.size() == 1 and target.incoming[0].sender == host.local_id)
	assert(guest.open("127.0.0.1", host.local_id + 1, secret, manifest))
	room.append(guest)
	wait_for_roster(room)
	assert(host.remove(guest.local_id))
	room.erase(guest)
	wait_for_roster(room)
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
	test_discovery_batch(responder, secret)
	responder.close()
	var mismatch := manifest.duplicate(true)
	mismatch.game_version = "other-build"
	assert(guest.open(address, 10000000000000002, secret, mismatch))
	var mismatch_deadline := OS.get_ticks_msec() + 1000
	while guest.error.empty() and OS.get_ticks_msec() < mismatch_deadline:
		poll_room([host, guest])
	assert("Mod" in guest.error and host.members == [host.local_id] and guest.members.empty())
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
	test_group(host, guest, secret, manifest)
	guest.close()
	host.close()
	print("NetPotatoProbe: private LAN transport handshake, manifest check, and payload passed")
	quit(0)
