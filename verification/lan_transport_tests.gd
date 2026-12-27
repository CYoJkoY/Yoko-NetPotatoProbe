extends SceneTree

const LanTransport = preload("../session/lan_transport.gd")
const Manifest = preload("../session/compatibility_manifest.gd")
const Discovery = preload("../session/lan_discovery.gd")


func _init() -> void:
	call_deferred("run")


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
	responder.close()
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
	guest.close()
	host.close()
	print("NetPotatoProbe: private LAN transport handshake, manifest check, and payload passed")
	quit(0)
