extends Reference

const Transport = preload("../session/lan_transport.gd")
const Manifest = preload("../session/compatibility_manifest.gd")
const DURATION_ARG := "--netpotato-soak-seconds="
const SEATS := 8
const STEP_MS := 20

var peers := []
var received := 0
var barriers := 0
var last_marker := {}
var motion_by_source := {}
var busy_us := 0
var peak_memory := 0
var max_wait_ms := 0


func phase(name: String) -> void:
	print("NetPotatoProbe: phase=", name, " allocator=", OS.get_static_memory_usage(), " allocator_peak=", OS.get_static_memory_peak_usage())


func run() -> bool:
	print("NetPotatoProbe: soak_pid=", OS.get_process_id(), " executable=", OS.get_executable_path())
	phase("idle")
	OS.delay_msec(2000)
	var seconds := 60
	for arg in OS.get_cmdline_args():
		if arg.begins_with(DURATION_ARG):
			seconds = int(clamp(int(arg.substr(DURATION_ARG.length())), 10, 86400))
	phase("connect")
	var passed := exercise(seconds)
	if not release_peers():
		passed = false
	last_marker.clear()
	motion_by_source.clear()
	phase("closed")
	OS.delay_msec(2000)
	if passed:
		print("NetPotatoProbe: PASS sustained eight-seat private LAN loopback")
	return passed


func release_peers() -> bool:
	var references := []
	for peer in peers:
		references.append(weakref(peer))
		if peer.socket != null:
			references.append(weakref(peer.socket))
		peer.close()
	peers.clear()
	for reference in references:
		if reference.get_ref() != null:
			push_error("LAN transport or socket still referenced after close")
			return false
	return true


func pump(drain: bool) -> bool:
	var started := OS.get_ticks_usec()
	for peer in peers:
		peer.poll(OS.get_ticks_msec())
		if not peer.error.empty():
			return false
		if not drain:
			continue
		for packet in peer.incoming:
			max_wait_ms = int(max(max_wait_ms, OS.get_ticks_msec() - packet.received_at))
			if packet.data.size() == 4:
				var source: int = packet.sender - peers[0].local_id
				if source < 1 or source >= SEATS or peers[source % (SEATS - 1) + 1] != peer:
					return false
				var serial: int = packet.data[0] | (packet.data[1] << 8) | (packet.data[2] << 16) | (packet.data[3] << 24)
				if serial != last_marker.get(source, 0) + 1:
					return false
				last_marker[source] = serial
				barriers += 1
			elif packet.data.size() != 512:
				return false
			else:
				motion_by_source[packet.sender] = motion_by_source.get(packet.sender, 0) + 1
			received += 1
		peer.incoming.clear()
	busy_us += OS.get_ticks_usec() - started
	return true


func exercise(seconds: int) -> bool:
	var manifest := {"protocol_version": Manifest.PROTOCOL_VERSION, "game_version": "soak", "loader_version": "soak", "updates": [], "dlcs": [], "mods": []}
	var secret := Transport.RoomKey.generate()
	for index in range(SEATS):
		var peer := Transport.new()
		peers.append(peer)
		if not peer.open("" if index == 0 else "127.0.0.1", 10000000000000001 + index, secret, manifest):
			return false
	var deadline := OS.get_ticks_msec() + 4000
	var ready := false
	while OS.get_ticks_msec() < deadline:
		if not pump(true):
			return false
		ready = true
		for peer in peers:
			if peer.members.size() != SEATS:
				ready = false
		if ready:
			break
		OS.delay_msec(STEP_MS)
	if not ready:
		return false
	phase("connected_idle")
	deadline = OS.get_ticks_msec() + 2000
	while OS.get_ticks_msec() < deadline:
		if not pump(true):
			return false
		OS.delay_msec(STEP_MS)
	var payload := PoolByteArray()
	payload.resize(512)
	var marker := PoolByteArray()
	var serial := 0
	var sent := 0
	var expected := 0
	phase("load")
	var baseline := OS.get_static_memory_usage()
	var started := OS.get_ticks_msec()
	var scheduled := started
	var skipped := 0
	peak_memory = baseline
	var tick := 0
	busy_us = 0
	while OS.get_ticks_msec() - started < seconds * 1000:
		var burst := tick % 250 == 50
		var sending := OS.get_ticks_usec()
		if tick % 50 == 0:
			serial += 1
			marker = PoolByteArray([serial & 255, (serial >> 8) & 255, (serial >> 16) & 255, (serial >> 24) & 255])
		for index in range(1, SEATS):
			var guest: Reference = peers[index]
			for _repeat in range(4 if burst else 1):
				if not peers[0].send(guest.local_id, payload, false) or not guest.send(peers[0].local_id, payload, false):
					return false
				sent += 2
			if tick % 50 == 0:
				if not guest.send(peers[index % (SEATS - 1) + 1].local_id, marker, true):
					return false
				expected += 1
		busy_us += OS.get_ticks_usec() - sending
		if not pump(tick % 250 < 50 or tick % 250 >= 54):
			return false
		tick += 1
		if tick % 50 == 0 or tick % 250 == 54:
			peak_memory = int(max(peak_memory, OS.get_static_memory_usage()))
		if tick % 500 == 0:
			print("NetPotatoProbe: tick=", tick, " memory=", OS.get_static_memory_usage() - baseline, " motion=", received - barriers, "/", sent, " wait_ms=", max_wait_ms)
		var now := OS.get_ticks_msec()
		if now - scheduled >= STEP_MS:
			skipped += int((now - scheduled) / STEP_MS)
			scheduled = now + STEP_MS
		else:
			scheduled += STEP_MS
		var wait := scheduled - now
		if wait > 0:
			OS.delay_msec(wait)
	phase("drain")
	deadline = OS.get_ticks_msec() + 2000
	while OS.get_ticks_msec() < deadline:
		if not pump(true):
			return false
		if barriers == expected and received == sent + expected:
			break
		OS.delay_msec(2)
	var sent_bytes := 0
	var peak_queue := 0
	var deferred := 0
	for peer in peers:
		var stats: Dictionary = peer.receive_stats()
		if stats.queued != 0 or peer.socket.get_available_packet_count() != 0 or stats.peak_queued > 64 or stats.samples > 256 or peer.members.size() != SEATS:
			return false
		sent_bytes += stats.sent_bytes
		deferred += stats.deferred_ticks
		peak_queue = int(max(peak_queue, stats.peak_queued))
	var final_memory := OS.get_static_memory_usage()
	print("NetPotatoProbe: seconds=", seconds, " ticks=", tick, " skipped_slots=", skipped, " active_us=", busy_us, " memory_delta=", final_memory - baseline, " peak_delta=", max(final_memory, peak_memory) - baseline, " enqueued_bytes=", sent_bytes, " peak_queue=", peak_queue, " wait_ms=", max_wait_ms, " deferred=", deferred, " motion=", received - barriers, "/", sent, " reliable=", barriers, "/", expected)
	print("NetPotatoProbe: motion_by_source=", motion_by_source)
	for source in range(1, SEATS):
		if last_marker.get(source, 0) != serial:
			return false
	return barriers == expected and received - barriers >= sent * 0.98 and tick >= seconds * 45 and peak_queue >= 14
