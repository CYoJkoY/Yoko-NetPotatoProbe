extends Reference

const Transport = preload("lan_transport.gd")
const Probe = preload("link_probe.gd")
const Wave = preload("../run/live_wave.gd")
const OPTION := "--netpotato-practice-lan="
const MARGIN_MS := 12
const MAX_BYTES := 1100

var peer := 0
var owner := 0
var selected := false
var probe := Probe.new()
var transport := Transport.new()
var _steam_route := ""
var _warmup := 0
var _deadline := 0


static func requested() -> String:
	for argument in OS.get_cmdline_args():
		if argument.begins_with(OPTION):
			return argument.substr(OPTION.length())
	return ""


func open(session: Node, target: String, other: int) -> bool:
	owner = session.room_owner_id()
	peer = other
	if target == "host":
		if not session.is_room_owner():
			return false
		target = ""
	elif owner != peer or not Transport.private_address(target):
		return false
	probe.observe_route("lan")
	_deadline = OS.get_ticks_msec() + 15000
	return transport.open(target, session.local_player_id(), session._room_key, session.local_manifest, session.lobby_id, [other])


func choose(steam_probe: Reference, now: int) -> void:
	if steam_probe.route != _steam_route:
		_steam_route = steam_probe.route
		_warmup = now
		selected = false
	var local_cost := probe.route_cost(now)
	var steam_cost: int = steam_probe.route_cost(now)
	if local_cost < 0 or now - _warmup < 2 * Probe.INTERVAL_MS:
		selected = false
	elif steam_cost < 0:
		selected = steam_probe.timeout
	elif abs(steam_cost - local_cost) >= MARGIN_MS:
		selected = local_cost < steam_cost


func poll(session: Node, now: int) -> bool:
	transport.poll(now)
	if not transport.error.empty() or transport.socket == null:
		return false
	if not peer in transport.members:
		return probe.last_reply < 0 and now < _deadline
	for packet in transport.incoming:
		if packet.sender != peer or packet.data.size() > MAX_BYTES:
			continue
		var parsed := JSON.parse(packet.data.get_string_from_utf8())
		if parsed.error != OK or not parsed.result is Dictionary:
			continue
		var message: Dictionary = parsed.result
		if message.get("type") in ["ping", "pong"]:
			var response := probe.receive(message, now)
			if not response.empty():
				transport.send(peer, response.to_utf8(), false)
		elif message.get("type") == Wave.PACKET and message.get("kind") in ["state", "input"]:
			session.live.receive(str(peer), message, now, probe)
	transport.incoming.clear()
	if probe.due(now):
		transport.send(peer, probe.next_ping(now).to_utf8(), false)
	choose(session.peer_states[peer].probe, now)
	return true


func send(peer_id: int, payload: String) -> bool:
	if not selected or peer_id != peer:
		return false
	var data := payload.to_utf8()
	return data.size() <= MAX_BYTES and transport.send(peer, data, false)
