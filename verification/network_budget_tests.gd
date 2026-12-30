extends "private_lobby_session_tests.gd"

const ReceiveBudget = preload("../session/receive_budget.gd")


func _initialize() -> void:
	if not test_cadence() or not test_budgets() or not test_backlog():
		return
	print("NetPotatoProbe: PASS bounded cadence, byte/time budgets, preserved backlog and bounded diagnostics; simulated transport")


func test_cadence() -> bool:
	for rate in [30, 60, 144]:
		var session := PrivateLobbySession.new()
		var calls := 0
		for frame in range(rate):
			if session._network_due(int(frame * 1000.0 / rate)):
				calls += 1
		assert(calls == (30 if rate == 30 else 50))
		assert(not session._network_due(int((rate - 1) * 1000.0 / rate)))
		assert(session._network_due(10000))
		assert(not session._network_due(10000))
		assert(session._next_network_tick == 10020)
		assert(session.network_stats().skipped_ticks > 0)
		session.free()
	return true


func test_budgets() -> bool:
	var budget := ReceiveBudget.new(2)
	budget.byte_limit = 100
	budget.time_limit_us = 10
	budget.begin(100)
	assert(budget.allows(1000, 110))
	budget.record(101)
	assert(not budget.allows(1, 101))
	budget.finish(true, 111)
	assert(budget.snapshot().oversized_ticks == 1)
	budget.begin(200)
	budget.record(50)
	assert(budget.allows(50, 209) and not budget.allows(51, 209))
	assert(not budget.allows(1, 210))
	budget.record(1)
	assert(not budget.allows(1, 209))
	budget.finish(true, 212)
	for index in range(300):
		budget.begin(index * 100)
		budget.finish(false, index * 100 + index)
	var stats := budget.snapshot()
	assert(stats.packets == 3 and stats.bytes == 152 and stats.deferred_ticks == 2)
	assert(stats.samples == 256 and stats.p95_us == 287 and stats.p99_us == 297 and stats.max_us == 299)
	stats.packets = -1
	assert(budget.snapshot().packets == 3)
	return true


func test_backlog() -> bool:
	var steam := FakeSteam.new()
	steam.members = [100, 200]
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	session.lobby_id = 700
	session.poll(0)
	netp_offer(session, 200)
	session._handle_payload(200, netp_decision(session, 200))
	assert(session.compatible_peers() == [200])
	session._receive_budget.byte_limit = 80
	session._receive_budget.time_limit_us = 1000000
	steam.sent_packets.clear()
	for stamp in range(3):
		steam.incoming.append({"remote_steam_id": 200,
			"data": ("700:" + JSON.print({"type": "ping", "stamp": str(stamp)})).to_utf8()})
	session._read_packets(100)
	assert(steam.incoming.size() == 1 and steam.sent_packets.size() == 2)
	assert(session.network_stats().receive.deferred_ticks == 1)
	session._read_packets(200)
	assert(steam.incoming.empty() and steam.sent_packets.size() == 3)
	for index in range(3):
		var pong: Dictionary = JSON.parse(steam.sent_packets[index].data.get_string_from_utf8().substr(4)).result
		assert(pong.type == "pong" and pong.stamp == str(index))
	steam.incoming.append({"remote_steam_id": 200,
		"data": ("700:" + JSON.print({"type": "ping", "stamp": "987654321"})).to_utf8()})
	var before := OS.get_ticks_msec()
	session._next_network_tick = 0
	session._pump_network()
	var found := false
	for packet in steam.sent_packets:
		var reply: Dictionary = JSON.parse(packet.data.get_string_from_utf8().substr(4)).result
		if reply.get("type") == "pong" and reply.get("stamp") == "987654321":
			assert(reply.remote_receive_ms >= before and reply.remote_send_ms >= reply.remote_receive_ms)
			found = true
	assert(found)
	session.shutdown()
	session.free()
	return true
