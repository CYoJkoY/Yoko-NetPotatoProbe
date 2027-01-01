extends SceneTree

const Presence = preload("../session/lobby_presence.gd")

class FakeSession extends Node:
	const MAX_PLAYERS := 8
	var local := 1
	var host := 1
	var peers := [2, 3]
	var peer_states := {}
	var native_launch := {}
	var checkpoints = null
	var live = null
	var lobby_id := 50
	var sent := []
	var removed := []
	var can_send := true
	var presence: Reference

	func local_player_id() -> int:
		return local

	func room_owner_id() -> int:
		return host

	func is_room_owner() -> bool:
		return host == local

	func compatible_peers() -> Array:
		return peers

	func send_payload(peer_id: int, payload: String) -> bool:
		sent.append({"id": peer_id, "message": JSON.parse(payload).result})
		return can_send

	func _is_lobby_member(peer_id: int) -> bool:
		return peer_id in peers

	func remove_player(peer_id: int) -> bool:
		removed.append(peer_id)
		peers.erase(peer_id)
		presence.forget(peer_id)
		return true


func _init() -> void:
	call_deferred("run")


func run() -> void:
	var scene := Node.new()
	root.add_child(scene)
	set_current_scene(scene)
	var host := FakeSession.new()
	var state := Presence.new()
	host.presence = state
	state.poll(host, 0)
	assert(state.ready(1) and not state.ready(2) and not state.all_ready(host))
	var first: int = host.sent.size()
	state.poll(host, 250)
	assert(host.sent.size() == first)
	assert(state.set_ready(host, 2, true) and state.set_ready(host, 3, true))
	assert(state.all_ready(host))
	assert(not state.set_ready(host, 99, true))
	host.native_launch = {"id": "running"}
	assert(not state.set_ready(host, 2, false))
	host.native_launch.clear()
	state.poll(host, 500)
	host.can_send = false
	assert(state.set_ready(host, 3, false))
	state.poll(host, 750)
	assert(state.dirty)
	host.can_send = true
	state.poll(host, 1000)
	assert(not state.dirty and state.set_ready(host, 3, true))
	state.poll(host, 1250)
	var client := FakeSession.new()
	client.local = 2
	client.peers = [1, 3]
	var mirror := Presence.new()
	var packet: Dictionary = host.sent.back().message
	mirror.receive(client, 3, packet, 500)
	assert(mirror.seats.empty())
	mirror.receive(client, 1, packet, 500)
	assert(mirror.ready(2) and mirror.remote_revision == packet.revision)
	var stale: Dictionary = packet.duplicate(true)
	stale.revision -= 1
	stale.seats[0].ready = not stale.seats[0].ready
	mirror.receive(client, 1, stale, 501)
	assert(mirror.remote_revision == packet.revision)
	var corrupt: Dictionary = packet.duplicate(true)
	corrupt.revision += 1
	corrupt.seats.append(corrupt.seats[0])
	mirror.receive(client, 1, corrupt, 501)
	assert(mirror.remote_revision == packet.revision)
	state.receive(host, 2, {"type": Presence.REQUEST, "ready": false}, 500)
	assert(not state.ready(2))
	state.receive(host, 2, {"type": Presence.REQUEST, "ready": true}, 500)
	assert(state.ready(2))
	host.peers.erase(2)
	state.poll(host, 1500)
	assert(state.seats[2].offline_since == 1500 and not state.ready(2) and not state.all_ready(host))
	state.poll(host, 61499)
	assert(state.seats.has(2))
	state.poll(host, 61750)
	assert(not state.seats.has(2))
	host.peers.append(2)
	state.poll(host, 62000)
	assert(state.seats.has(2) and not state.ready(2))
	assert(state.set_ready(host, 2, true))
	host.peers.erase(2)
	state.poll(host, 62250)
	host.peers.append(2)
	state.poll(host, 62500)
	assert(state.seats[2].offline_since == -1 and not state.ready(2))
	host.peer_states[2] = {"probe": preload("../session/link_probe.gd").new()}
	host.peer_states[2].probe.timeout = true
	state.poll(host, 62750)
	assert(state.seats[2].offline_since == 62750)
	assert(not state.set_ready(host, 2, true))
	state.poll(host, 122750)
	assert(2 in host.removed and not state.seats.has(2))
	client.host = 2
	client.local = 2
	mirror.poll(client, 123000)
	assert(mirror.owner == 2 and mirror.ready(2))
	state.reset()
	assert(state.seats.empty() and state.owner == 0)
	host.free()
	client.free()
	print("NetPotatoProbe: PASS lobby readiness authority, bounded presence, reconnect reset, grace expiry and owner change")
	quit()
