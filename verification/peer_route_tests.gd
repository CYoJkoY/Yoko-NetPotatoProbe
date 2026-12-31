extends SceneTree

const Router = preload("../session/link/link_router.gd")
const Probe = preload("../session/link_probe.gd")
const Session = preload("../session/private_lobby_session.gd")
const SessionTests = preload("private_lobby_session_tests.gd")
const HOST := 76561198000000001
const GUEST := 76561198000000002

var offers := []
var secret := ""
var tampered := false


func _link_signal(peer: int, payload: String) -> bool:
	var message = JSON.parse(payload).result
	var sender := HOST if peer == GUEST else GUEST
	var local := []
	for endpoint in message.candidates:
		if endpoint.a == "127.0.0.1":
			local.append(endpoint)
	message.candidates = local
	message.proof = Router.RoomKey.link_offer_proof(secret, 11, sender, peer, message.nonce, message.preference, local)
	if tampered:
		message.preference = "nat" if message.preference != "nat" else "lan"
	offers.append([peer, message])
	return true


func _init() -> void:
	call_deferred("run_tests")


func measured_probe(delay: int) -> Reference:
	var probe := Probe.new()
	for stamp in [100, 2200, 4300]:
		probe.next_ping(stamp)
		probe.receive({"type": "pong", "stamp": str(stamp)}, stamp + delay)
	return probe


func test_mixed_routes(router: Reference) -> void:
	var steam_probes := {}
	for offset in range(3):
		var peer := GUEST + offset
		router.attach(peer, 0)
		var entry: Dictionary = router.peers[peer]
		steam_probes[peer] = measured_probe(90)
		for mode in ["lan", "nat"]:
			var link := Router.DirectLink.new()
			link.kind = mode
			link.state = Router.DirectLink.STATE_READY
			link.probe = measured_probe(5 if mode == "lan" else 32)
			entry.links[mode] = link
		entry.remote_preference = Router.MODES[offset]
		router._select(peer, entry, 4500, steam_probes)
		assert(router.selected(peer) == Router.MODES[offset])
		var report: Dictionary = router.status(peer, steam_probes[peer], 4500)
		var readings := {}
		for path in report.links:
			readings[path.mode] = path.rtt_ms
		assert(readings.lan == 5 and readings.nat == 32 and readings.steam == 90)
	var failed: Dictionary = router.peers[GUEST + 2]
	failed.links.nat.probe.timeout = true
	router._select(GUEST + 2, failed, 4600, steam_probes)
	assert(router.selected(GUEST + 2) == "steam" and failed.fallback)
	assert(router.selected(GUEST) == "lan" and router.selected(GUEST + 1) == "steam")
	failed.links.nat.probe.timeout = false
	router._select(GUEST + 2, failed, 4700, steam_probes)
	assert(router.selected(GUEST + 2) == "nat" and not failed.fallback)
	for offset in range(3):
		router.detach(GUEST + offset)
	print("NetPotatoProbe: simulated mixed room, independent RTT, failover and recovery passed")


func test_auto_switch(router: Reference) -> void:
	router.attach(GUEST, 0)
	var entry: Dictionary = router.peers[GUEST]
	var steam := measured_probe(60)
	var probes := {GUEST: steam}
	var lan := Router.DirectLink.new()
	lan.kind = "lan"
	lan.state = Router.DirectLink.STATE_READY
	lan.probe = measured_probe(49)
	entry.links.lan = lan
	router._select(GUEST, entry, 4400, probes)
	assert(entry.challenger.empty())
	lan.probe = measured_probe(48)
	for stamp in range(4500, 6400, 20):
		router._select(GUEST, entry, stamp, probes)
		assert(entry.selected == "steam" and entry.challenger == "lan")
	assert(not lan.probe.next_ping(6400).empty())
	lan.probe.receive({"type": "pong", "stamp": "6400"}, 6448)
	router._select(GUEST, entry, 6450, probes)
	assert(entry.selected == "lan" and not entry.fallback)
	var nat := Router.DirectLink.new()
	nat.kind = "nat"
	nat.state = Router.DirectLink.STATE_READY
	nat.probe = measured_probe(8)
	entry.links.nat = nat
	router._select(GUEST, entry, 6460, probes)
	assert(entry.selected == "lan" and entry.challenger == "nat")
	nat.probe.timeout = true
	router._select(GUEST, entry, 6480, probes)
	assert(entry.selected == "lan" and entry.challenger.empty())
	nat.probe.timeout = false
	lan.probe.timeout = true
	router._select(GUEST, entry, 6500, probes)
	assert(entry.selected == "nat" and not entry.fallback)
	nat.probe.timeout = true
	router._select(GUEST, entry, 6520, probes)
	assert(entry.selected == "steam" and entry.fallback)
	entry.next_punch = 30000
	router._probe(entry, 16000)
	assert(entry.links.empty() and entry.next_punch == 16000 and entry.next_offer == 0)
	router._select(GUEST, entry, 16000, probes)
	assert(entry.selected == "steam" and entry.fallback)
	router.detach(GUEST)
	print("NetPotatoProbe: PASS auto route margin, distinct samples, immediate failover and retry")


func reference_cost(probe: Reference, now: int) -> int:
	if probe.timeout or probe.last_reply < 0 or now < probe.last_reply or now - probe.last_reply > Probe.INTERVAL_MS + 1000:
		return -1
	var total := 0
	var valid := 0
	for result in probe._results:
		if result >= 0:
			total += result
			valid += 1
	if valid < 3:
		return -1
	var misses := 0
	var variation := 0
	var pairs := 0
	var previous := -1
	for result in probe._results:
		if result < 0:
			misses += 1
		elif previous >= 0:
			variation += abs(int(result) - previous)
			pairs += 1
		previous = result
	var jitter: int = int(round(float(variation) / pairs)) if pairs > 0 else -1
	return int(round(float(total) / valid)) + int(max(0, jitter)) + int(1000.0 * misses / probe._results.size())


func test_probe_cache() -> void:
	var probe := Probe.new()
	probe.last_reply = 10000
	for result in [40, -1, 52, 60, -1, 44, 58, 66, 50, 62]:
		probe._record(result)
	var expected := reference_cost(probe, 10500)
	assert(expected > 0)
	assert(probe.route_cost(10500) == expected)
	var cost_builds: int = probe.cost_builds
	var stats_builds: int = probe.stats_builds
	for _step in range(10):
		assert(probe.route_cost(10500) == expected)
		assert(probe.quality().misses == 2 and probe.quality().samples == 10)
	assert(probe.cost_builds == cost_builds and probe.stats_builds == stats_builds)
	probe._record(-1)
	assert(probe.route_cost(10500) == reference_cost(probe, 10500))
	assert(probe.cost_builds == cost_builds + 1)
	assert(probe.route_cost(10500 + Probe.INTERVAL_MS + 1500) == -1)
	assert(probe.route_cost(9999) == -1)
	probe.timeout = true
	assert(probe.route_cost(10500) == -1)
	probe.timeout = false
	probe.observe_route("steam")
	assert(probe.route_cost(10500) == -1 and probe.quality().samples == 0)
	print("NetPotatoProbe: PASS probe statistics and route cost stay cached between samples")


func test_direct_frame_buffer() -> void:
	var socket := Router.DirectSocket.new()
	var data := PoolByteArray([7, 8, 9])
	socket._store_frame("192.0.2.1", 31001, data)
	var first_slot: Dictionary = socket.frame_at(0)
	first_slot.reused = true
	assert(first_slot.address == "192.0.2.1" and first_slot.port == 31001 and first_slot.data == data)
	socket._frame_count = 0
	socket._store_frame("192.0.2.2", 31002, PoolByteArray([10, 11]))
	assert(socket.frame_at(0).address == "192.0.2.2")
	assert(socket.frame_at(0).port == 31002 and socket.frame_at(0).data == PoolByteArray([10, 11]))
	assert(socket.frame_at(0).reused)
	assert(socket.frame_at(1).empty())
	assert(socket._frame_buffer.size() == 1)
	for index in range(socket.DEFAULT_POLL_LIMIT + 1):
		socket._store_frame("192.0.2.2", 32000 + index, data)
	assert(socket._frame_buffer.size() == socket.DEFAULT_POLL_LIMIT)
	assert(socket._frame_count == socket.DEFAULT_POLL_LIMIT)
	assert(socket.frame_at(socket.DEFAULT_POLL_LIMIT).empty())
	var detached := socket.poll()
	assert(detached.empty())
	assert(socket.poll_into() == 0)
	assert(socket.open())
	assert(socket.poll_into() == 0 and socket._frame_buffer.empty())
	assert(socket.send("127.0.0.1", socket.port, data))
	wait_for_datagram(socket)
	assert(socket.poll_into(0) == 0 and socket._frame_buffer.empty())
	detached = socket.poll()
	assert(detached.size() == 1 and detached[0].data == data)
	assert(detached[0].address == "127.0.0.1" and detached[0].port == socket.port)
	assert(socket.send("127.0.0.1", socket.port, PoolByteArray([12, 13])))
	wait_for_datagram(socket)
	assert(socket.poll_into() == 1)
	assert(socket.frame_at(0).data == PoolByteArray([12, 13]))
	assert(detached[0].data == data)
	detached[0].port = 1
	assert(socket.frame_at(0).port == socket.port)
	socket.close()
	assert(socket._frame_buffer.empty() and socket.frame_at(0).empty())
	assert(socket.poll_into() == 0)
	print("NetPotatoProbe: PASS UDP slots reused, detached results isolated and close clears storage; local loopback")


func wait_for_datagram(socket: Reference) -> void:
	for _attempt in range(100):
		if socket.socket.get_available_packet_count() > 0:
			return
		OS.delay_msec(1)
	assert(false)


func test_stun() -> void:
	var transaction := PoolByteArray([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
	var response := Router.StunClient.binding_request(transaction)
	response[0] = 1
	response[3] = 12
	response.append_array(PoolByteArray([0, 32, 0, 8, 0, 1, 0x12 ^ 0x21, 0x34 ^ 0x12, 203 ^ 0x21, 0 ^ 0x12, 113 ^ 0xa4, 7 ^ 0x42]))
	var endpoint := Router.StunClient.parse_response(response, transaction)
	assert(endpoint.address == "203.0.113.7" and endpoint.port == 4660)
	response[8] = 42
	assert(Router.StunClient.parse_response(response, transaction).empty())
	print("NetPotatoProbe: STUN XOR mapped address and transaction checks passed")


func test_authenticated_probe(host: Reference, guest: Reference) -> void:
	var measured = host.peers[GUEST].links.lan.probe
	measured.pending = 7030
	measured.rtt_ms = -1
	var pong := JSON.print({"type": "pong", "stamp": "7030"}).to_utf8()
	var frame := {"address": "127.0.0.1", "port": guest.socket.port, "data": pong}
	host._handle_frame(frame, 7060, [GUEST], [])
	assert(measured.pending == 7030 and measured.rtt_ms == -1)
	var signed_probe := PoolByteArray([Router.PROBE_MARKER])
	signed_probe.append_array(Router.id_bytes(GUEST))
	signed_probe.append(Router.UNRELIABLE_MARKER)
	signed_probe.append_array(pong)
	signed_probe.append_array(Crypto.new().hmac_digest(HashingContext.HASH_SHA256, guest.peers[HOST].send_key, signed_probe))
	var forged_probe: PoolByteArray = signed_probe.subarray(0, signed_probe.size() - 1)
	forged_probe[forged_probe.size() - 1] = forged_probe[forged_probe.size() - 1] ^ 1
	frame.data = forged_probe
	host._handle_frame(frame, 7060, [GUEST], [])
	assert(measured.pending == 7030 and measured.rtt_ms == -1)
	frame.data = signed_probe
	host._handle_frame(frame, 7060, [GUEST], [])
	assert(measured.pending == -1 and measured.rtt_ms == 30)
	host._handle_frame(frame, 7090, [GUEST], [])
	assert(measured.rtt_ms == 30)
	var forged_motion: PoolByteArray = signed_probe.subarray(0, signed_probe.size() - 1)
	forged_motion[0] = Router.DATA_MARKER
	frame.data = forged_motion
	var incoming := []
	host._handle_frame(frame, 7090, [GUEST], incoming)
	assert(incoming.empty())
	print("NetPotatoProbe: authenticated RTT, tamper rejection and replay rejection passed")


func pump_pair(host: Reference, guest: Reference, start: int, until: int, drop_udp := false) -> void:
	for now in range(start, until, 20):
		if drop_udp:
			host.socket.poll_into()
		host.poll(now, [GUEST], {})
		if drop_udp:
			guest.socket.poll_into()
		guest.poll(now, [HOST], {})
		for offer in offers:
			if offer[0] == HOST:
				host.receive_signal(GUEST, offer[1], now)
			else:
				guest.receive_signal(HOST, offer[1], now)
		offers.clear()
		OS.delay_msec(1)


func test_repeated_offers(host: Reference, guest: Reference) -> void:
	var entry: Dictionary = host.peers[GUEST]
	guest._refresh_candidates()
	guest._offer(HOST, guest.peers[HOST], 10)
	host.receive_signal(GUEST, offers.pop_front()[1], 10)
	host._start_punch(GUEST, entry, 10)
	assert(entry.pending.size() == 1)
	var attempt = entry.pending[0]
	guest._offer(HOST, guest.peers[HOST], 3010)
	host.receive_signal(GUEST, offers.pop_front()[1], 3010)
	assert(entry.pending == [attempt] and entry.next_punch == 10 + Router.RETRY_MS)
	Router._schedule_offer(guest.peers[HOST])
	print("NetPotatoProbe: PASS repeated candidate offers preserve in-flight handshake")


func test_udp_recovery(host: Reference, guest: Reference) -> void:
	var session := Session.new()
	var steam := SessionTests.FakeSteam.new()
	steam.local_id = HOST
	steam.members = [HOST, GUEST]
	session.steam = steam
	session.lobby_id = 11
	session._links = host
	assert(host.set_preference(GUEST, "lan"))
	pump_pair(host, guest, 11200, 12500)
	assert(host.selected(GUEST) == "lan" and guest.selected(HOST) == "lan")
	assert(session._send_bytes(GUEST, "event".to_utf8(), Session.P2P_SEND_RELIABLE))
	assert(steam.sent_packets.size() == 1 and steam.sent_packets[0].send_type == Session.P2P_SEND_RELIABLE)
	var old_probe = host.probe_for(GUEST)
	pump_pair(host, guest, 12500, 21800, true)
	assert(host.selected(GUEST) == "steam" and guest.selected(HOST) == "steam")
	assert(host.peers[GUEST].fallback and not host.send(GUEST, "offline".to_utf8()))
	assert(session._send_bytes(GUEST, "fallback".to_utf8(), Session.P2P_SEND_UNRELIABLE_NO_DELAY))
	assert(steam.sent_packets.size() == 2 and steam.sent_packets[1].data.get_string_from_utf8() == "fallback")
	assert(not host.peers[GUEST].links.has("lan"))
	pump_pair(host, guest, 21800, 27500)
	assert(host.selected(GUEST) == "lan" and guest.selected(HOST) == "lan")
	assert(not host.peers[GUEST].fallback and host.probe_for(GUEST) != old_probe)
	assert(session._send_bytes(GUEST, "recovered".to_utf8(), Session.P2P_SEND_UNRELIABLE_NO_DELAY))
	assert(steam.sent_packets.size() == 2)
	wait_for_datagram(guest.socket)
	var packets: Array = guest.poll(27500, [HOST], {})
	assert(packets.size() == 1 and packets[0].data.get_string_from_utf8() == "recovered")
	print("NetPotatoProbe: PASS UDP interruption, Steam selection and authenticated direct link recovery")


func run_tests() -> void:
	get_root().get_node("CursorManager").set_process(false)
	create_timer(15.0).connect("timeout", self, "quit", [1])
	secret = Router.RoomKey.generate()
	var host := Router.new()
	var guest := Router.new()
	assert(host.configure(self, HOST, 11, secret, true))
	assert(guest.configure(self, GUEST, 11, secret, true))
	for router in [host, guest]:
		router.stun_enabled = false
		assert(router.open(0))
	test_stun()
	test_probe_cache()
	test_direct_frame_buffer()
	test_mixed_routes(host)
	test_auto_switch(host)
	host.attach(GUEST, 0)
	guest.attach(HOST, 0)
	assert(guest.set_preference(HOST, "lan"))
	test_repeated_offers(host, guest)
	pump_pair(host, guest, 10, 7010)
	if host.selected(GUEST) != "lan" or guest.selected(HOST) != "lan":
		print("NetPotatoProbe: route warm-up failed: ", host.status(GUEST, null, 7010), guest.status(HOST, null, 7010))
		quit(1)
		return
	assert(host.probe_for(GUEST).quality().misses == 0 and guest.probe_for(HOST).quality().misses == 0)
	assert(host.send(GUEST, "motion".to_utf8()))
	OS.delay_msec(10)
	var packets := guest.poll(7020, [HOST], {})
	assert(packets.size() == 1 and packets[0].data.get_string_from_utf8() == "motion")
	var incoming := [{"stale": true}]
	guest.attach(HOST + 1000, 7020)
	guest.poll_into(7021, [HOST], {}, incoming)
	assert(incoming.empty() and guest.peers.size() == 1 and guest.peers.has(HOST))
	assert(host.send(GUEST, "next".to_utf8()))
	wait_for_datagram(guest.socket)
	guest.poll_into(7022, [HOST], {}, incoming)
	assert(incoming.size() == 1 and incoming[0].data.get_string_from_utf8() == "next")
	guest.poll_into(7023, [HOST], {}, incoming)
	assert(incoming.empty() and packets[0].data.get_string_from_utf8() == "motion")
	print("NetPotatoProbe: authenticated UDP loopback passed")
	test_authenticated_probe(host, guest)
	tampered = true
	host.set_preference(GUEST, "auto")
	guest.set_preference(HOST, "steam")
	pump_pair(host, guest, 7100, 9100)
	assert(host.selected(GUEST) == "lan" and not host.status(GUEST, null, 9100).fallback)
	tampered = false
	host.set_preference(GUEST, "nat")
	guest.set_preference(HOST, "lan")
	pump_pair(host, guest, 9200, 11200)
	assert(host.selected(GUEST) == "steam" and guest.selected(HOST) == "steam")
	assert(host.status(GUEST, null, 11200).fallback and guest.status(HOST, null, 11200).fallback)
	print("NetPotatoProbe: route preference negotiation passed")
	test_udp_recovery(host, guest)
	host.close()
	guest.close()
	var socket := Router.DirectSocket.new()
	assert(socket.open())
	var stun := Router.StunClient.new()
	stun.begin(socket.socket, 0, [["localhost", 3478]])
	OS.delay_msec(20)
	stun.poll(50)
	stun.close()
	socket.close()
	print("NetPotatoProbe: resolver lifecycle passed")
	quit(0)
