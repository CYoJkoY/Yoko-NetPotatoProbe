extends "native_wave_tests.gd"

var settlements := []


func run_tests() -> void:
	if not OS.has_feature("editor") or Engine.has_singleton("Steam"):
		quit(1)
		return
	create_timer(10.0).connect("timeout", self, "quit", [1])
	get_root().get_node("CursorManager").set_process(false)
	get_root().get_node("DebugService").disable_saving = true
	manifest = SessionTests.new().sample_manifest()
	var host := make_session(HOST, GUEST)
	var guest := make_session(GUEST, HOST)
	var spawner := EmptySpawner.new()
	get_root().add_child(spawner)
	for session in [host, guest]:
		var stream := EnemyStream.new()
		stream.host = HOST
		stream.local_peer = session.steam.local_id
		stream.checkpoint = run_id
		stream._catalog = "finish delivery".sha256_text()
		stream._expires = 10000
		session.checkpoints.enemy_stream = stream
		session.checkpoints.prepared_wave = run_id
	var source: Reference = host.checkpoints.enemy_stream
	var mirror: Reference = guest.checkpoints.enemy_stream
	source._source = weakref(spawner)
	source._epoch = "finish delivery epoch".sha256_text()
	source.bullet_source = BulletBatch.new()
	host._poll_enemies(100)
	var baseline := find_packet(host, EnemyStream.PACKET)
	assert(not baseline.empty())
	host.steam.deliver_to(guest.steam)
	guest._read_packets(100)
	var finish: Dictionary = source.finish_message(200)
	var late := EnemyStream.new()
	late.host = HOST
	late.local_peer = GUEST
	late.checkpoint = run_id
	late._catalog = "finish delivery".sha256_text()
	late._expires = 10000
	assert(late.receive(HOST, baseline, 100, SameClock.new()))
	var invalid := finish.duplicate(true)
	invalid.epoch = "wrong epoch".sha256_text()
	assert(not late.receive_finish(HOST, invalid, 200, SameClock.new()))
	invalid = finish.duplicate(true)
	invalid.after_event += 1
	assert(not late.receive_finish(HOST, invalid, 200, SameClock.new()))
	assert(not late.receive_finish(GUEST, finish, 200, SameClock.new()))
	assert(not late.receive_finish(HOST, finish, late._expires, SameClock.new()) and not late.finishing())
	guest.peer_states[HOST].probe = SameClock.new()
	host.checkpoints.enemy_stream.connect("wave_finished", self, "on_settlement", [host])
	guest.checkpoints.enemy_stream.connect("wave_finished", self, "on_settlement", [guest])
	host.steam.reject_packets = true
	assert(host.finish_native_wave(finish, 200))
	assert(host.checkpoints == null and host._finish_delivery.pending.size() == 1)
	assert(settlements == [HOST] and host.steam.sent_packets.empty())
	host.steam.reject_packets = false
	host._finish_delivery.poll(host, 449)
	assert(host.steam.sent_packets.empty())
	host._finish_delivery.poll(host, 450)
	assert(host.steam.sent_packets.size() == 1)
	var packet: Dictionary = host.steam.sent_packets[0]
	assert(packet.send_type == Session.P2P_SEND_RELIABLE)
	guest.steam.reject_packets = true
	host.steam.deliver_to(guest.steam)
	guest._read_packets(3500)
	var accepted: bool = mirror.finishing()
	assert(guest.checkpoints == null and settlements == [HOST, GUEST])
	assert(guest.steam.sent_packets.empty())
	guest.steam.reject_packets = false
	host._finish_delivery.poll(host, 3500)
	assert(host.steam.sent_packets.size() == 1 and host.steam.sent_packets[0].data == packet.data)
	host.steam.deliver_to(guest.steam)
	guest._read_packets(3510)
	assert(settlements == [HOST, GUEST] and guest.steam.sent_packets.size() == 1)
	var ack: Dictionary = guest.steam.sent_packets[0]
	var forged: Dictionary = host._packet_message(GUEST, ack.data)
	forged.token = "wrong".sha256_text()
	host._handle_message(GUEST, forged, 3520)
	assert(host._finish_delivery.pending.size() == 1)
	guest.steam.deliver_to(host.steam)
	host._read_packets(3520)
	assert(host._finish_delivery.pending.empty())
	host._finish_delivery.poll(host, 100000)
	assert(host.steam.sent_packets.empty())
	invalid = finish.duplicate(true)
	invalid.epoch = "wrong epoch".sha256_text()
	guest._handle_message(HOST, invalid, 3530)
	assert(guest.steam.sent_packets.empty() and settlements == [HOST, GUEST])
	assert(not guest.finish_native_wave(finish, 3530))
	host._finish_delivery.stage([GUEST], finish, packet.data, 4000)
	host._finish_delivery.poll(host, 4000)
	assert(host.steam.sent_packets.size() == 1)
	host.steam.sent_packets.clear()
	host._finish_delivery.poll(host, 4249)
	assert(host.steam.sent_packets.empty())
	host._finish_delivery.poll(host, 4250)
	assert(host.steam.sent_packets.size() == 1)
	host.steam.sent_packets.clear()
	host.steam.members.erase(GUEST)
	host._finish_delivery.poll(host, 5000)
	assert(host._finish_delivery.pending.empty() and host.steam.sent_packets.empty())
	guest.leave_room()
	assert(not guest._finish_delivery.recorded(HOST, finish))
	host.free()
	guest.free()
	spawner.free()
	if not accepted:
		printerr("NetPotatoProbe: FAIL reliable wave result rejected after 3.3 seconds within live stream deadline")
		quit(1)
		return
	print("NetPotatoProbe: PASS delayed reliable settlement, failed send, lost acknowledgement, exact replay, stale epoch, bounded retries and departure cleanup")
	quit(0)


func on_settlement(_epoch: String, session: Node) -> void:
	settlements.append(session.local_player_id())
	session.complete_native_run()
