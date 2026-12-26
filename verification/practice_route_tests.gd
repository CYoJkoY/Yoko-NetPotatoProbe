extends "live_wave_tests.gd"

const Probe = preload("../session/link_probe.gd")
const Route = preload("../session/practice_route.gd")


func netp_run_tests() -> void:
	create_timer(25.0).connect("timeout", self, "quit", [1])
	var scene := Node.new()
	get_root().add_child(scene)
	set_current_scene(scene)
	yield(self, "idle_frame")
	assert(test_choice())
	netp_add(FIRST)
	netp_add(FIRST + 1)
	var host: Node = clients[FIRST]
	var guest: Node = clients[FIRST + 1]
	host._route_target = "host"
	guest._route_target = "127.0.0.1"
	now = OS.get_ticks_msec()
	netp_pump(8)
	assert(host.start_practice())
	var delayed := []
	var switched := -1
	var before := -1
	var local_packets := 0
	while true:
		yield(self, "idle_frame")
		now = OS.get_ticks_msec()
		while not delayed.empty() and delayed[0].at <= now:
			var delivery: Dictionary = delayed.pop_front()
			clients[delivery.to].steam.incoming.append(delivery.packet)
		for member in members:
			var client: Node = clients[member]
			client.poll(now)
			for packet in client.steam.sent_packets:
				if switched >= 0 and before < 0 and netp_decode(packet).get("kind") == "input":
					local_packets += 1
				delayed.append({"at": now + 65, "to": packet.peer_id, "packet": {"remote_steam_id": member, "data": packet.data}})
			client.steam.sent_packets.clear()
		if switched < 0 and guest._practice_route != null and guest._practice_route.selected and host._practice_route.selected:
			assert(guest.room_status().members[0].route == "lan")
			print("NetPotatoProbe: loopback RTT=", guest._practice_route.probe.rtt_ms, " simulated default=", guest.peer_states[FIRST].probe.rtt_ms)
			switched = now
		elif switched >= 0 and now - switched > 600 and before < 0:
			assert(local_packets == 0 and guest.live.phase == "running")
			before = host.live.frame.tick
			guest._practice_route.transport.close()
		elif before >= 0 and now - switched > 1800:
			assert(guest._practice_route == null and guest.live.frame.tick > before)
			assert(guest.room_status().members[0].route != "lan")
			break
	netp_drop(FIRST + 1)
	netp_drop(FIRST)
	print("NetPotatoProbe: PASS dual-path practice with UDP loopback, delayed simulated Steam and port loss")
	quit(0)


func test_choice() -> bool:
	var route := Route.new()
	var steam := Probe.new()
	steam.observe_route("relay")
	route.choose(steam, 0)
	for stamp in [100, 2100, 4100]:
		steam.next_ping(stamp)
		route.probe.next_ping(stamp)
		steam.receive({"type": "pong", "stamp": str(stamp)}, stamp + 30)
		route.probe.receive({"type": "pong", "stamp": str(stamp)}, stamp + 70)
	route.selected = true
	route.choose(steam, 4200)
	assert(not route.selected)
	route.selected = true
	route.choose(steam, 8100)
	assert(not route.selected)
	return true
