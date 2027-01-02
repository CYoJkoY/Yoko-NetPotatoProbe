extends MainLoop

const CompatibilityHandshake = preload("../session/compatibility_handshake.gd")
const RoomKey = preload("../session/room_key.gd")
const PrivateLobbySession = preload("../session/private_lobby_session.gd")
const PrivateLobbySpike = preload("private_lobby_spike.gd")
const RoomEvidence = preload("room_evidence.gd")
const LobbyPanel = preload("../ui/private_lobby.tscn")
const RouteObservation = preload("../session/route_observation.gd")
const SIMULATED_RTT_MIN_ROUNDS := 5
const SIMULATED_RTT_MAX_ROUNDS := 20


class FakeSteam:
	signal lobby_created
	signal lobby_joined
	signal lobby_invite
	signal lobby_data_update
	signal p2p_session_request
	signal p2p_session_connect_fail
	signal avatar_loaded

	var invite_window := 0
	var overlay_enabled := true
	var avatar_requests := []

	var local_id := 100
	var online := true
	var owner_id := 100
	var lobby_type := -1
	var lobby_id := 0
	var members := []
	var created_type := -1
	var created_limit := 0
	var member_limit := 8
	var invited_peer := 0
	var metadata := {}
	var incoming := []
	var joined := 0
	var left_lobby := 0
	var sent_packets := []
	var reject_packets := false
	var connection := {}
	var route_queries := []
	var relationship := 0
	var requested_room := 0
	var request_ok := true
	var failed_key := ""

	func activateGameOverlayInviteDialog(room_id: int) -> void:
		invite_window = room_id

	func isOverlayEnabled() -> bool:
		return overlay_enabled

	func getPersonaName() -> String:
		return "Local player"

	func getFriendPersonaName(peer_id: int) -> String:
		return "A very long Steam player name to check layout clipping %s" % peer_id

	func getPlayerAvatar(_size: int, peer_id: int) -> void:
		avatar_requests.append(peer_id)
		var event := "avatar_loaded"
		emit_signal(event, peer_id, 1, PoolByteArray([255, 180, 60, 255]))

	func deliver_lobby_update(room_id: int, success := 1, member_id := 0) -> void:
		var event := "lobby_data_update"
		assert(has_signal(event) and not get_signal_connection_list(event).empty())
		emit_signal(event, success, room_id, room_id if member_id == 0 else member_id)

	func requestLobbyData(room_id: int) -> bool:
		requested_room = room_id
		return request_ok

	func getFriendRelationship(_peer_id: int) -> int:
		return relationship

	func createLobby(room_type: int, member_limit: int) -> void:
		created_type = room_type
		created_limit = member_limit

	func inviteUserToLobby(_room_id: int, peer_id: int) -> bool:
		invited_peer = peer_id
		return true

	func joinLobby(room_id: int) -> void:
		joined = room_id

	func getSteamID() -> int:
		return local_id

	func loggedOn() -> bool:
		return online

	func getLobbyOwner(_room_id: int) -> int:
		return owner_id

	func setLobbyOwner(_room_id: int, peer_id: int) -> bool:
		owner_id = peer_id
		return true

	func setLobbyType(_room_id: int, room_type: int) -> bool:
		lobby_type = room_type
		return true

	func getLobbyData(_room_id: int, key: String) -> String:
		return metadata.get(key, "")

	func setLobbyData(_room_id: int, key: String, value: String) -> bool:
		if key == failed_key:
			return false
		metadata[key] = value
		return true

	func getLobbyMemberLimit(_room_id: int) -> int:
		return member_limit

	func getNumLobbyMembers(_room_id: int) -> int:
		return members.size()

	func getLobbyMemberByIndex(_room_id: int, index: int) -> int:
		return members[index]

	func leaveLobby(room_id: int) -> void:
		left_lobby = room_id

	func getAvailableP2PPacketSize(channel: int) -> int:
		for packet in incoming:
			if packet.get("channel", 19) == channel:
				return packet.data.size()
		return 0

	func getP2PSessionState(peer_id: int) -> Dictionary:
		route_queries.append(peer_id)
		return connection

	func readP2PPacket(_packet_size: int, channel: int) -> Dictionary:
		for index in range(incoming.size()):
			if incoming[index].get("channel", 19) == channel:
				var packet: Dictionary = incoming[index]
				incoming.remove(index)
				return packet
		return {}

	func sendP2PPacket(peer_id: int, data: PoolByteArray, send_type: int, channel: int) -> bool:
		if reject_packets:
			return false
		sent_packets.append({"peer_id": peer_id, "data": data, "send_type": send_type, "channel": channel})
		return true

	func acceptP2PSessionWithUser(_peer_id: int) -> bool:
		return true

	func closeP2PChannelWithUser(_peer_id: int, _channel: int) -> bool:
		return true

	func run_callbacks() -> void:
		pass

	func closeP2PSessionWithUser(_peer_id: int) -> bool:
		return true

	func deliver_to(receiver: Reference) -> void:
		for packet in sent_packets:
			assert(packet.peer_id == receiver.local_id)
			receiver.incoming.append({"remote_steam_id": local_id, "data": packet.data, "channel": packet.channel})
		sent_packets.clear()


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _initialize() -> void:
	preload("../translations/catalog.gd").install()
	netp_test_platform_identity()
	netp_test_private_room_is_required()
	netp_test_room_key()
	netp_test_invitation_codes()
	netp_test_compatible_peer_completes_both_directions()
	netp_test_compatible_peer_cache()
	netp_test_probe_timeout_and_recovery()
	netp_test_incompatible_peer_is_removed_by_owner()
	netp_test_invitation_is_opt_in()
	netp_test_preflight()
	netp_test_cancel_in_flight()
	netp_test_lobby_panel()
	netp_test_steam_blocks()
	netp_test_multiclient_exchange()
	netp_test_owner_returns_after_revalidation()
	netp_test_probe_exchange()
	netp_test_route_observation_is_conservative()
	print("NetPotatoProbe: private lobby session tests complete")


func _idle(_delta: float) -> bool:
	return true


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_test_probe_exchange() -> void:
	print("NetPotatoProbe: BEGIN SIMULATION (FakeSteam, no network)")
	var host := PrivateLobbySpike.new()
	var guest := PrivateLobbySpike.new()
	for spike in [host, guest]:
		spike.steam = FakeSteam.new()
		spike.steam.member_limit = 2
		spike.steam.members = [100, 200]
		spike.callback_method = "run_callbacks"
		spike.deadline = OS.get_ticks_msec() + 90000
	host.role = "host"
	host.peer_id = 200
	guest.role = "guest"
	guest.peer_id = 100
	guest.steam.local_id = 200
	host.on_lobby_created(1, 700)
	assert(host.steam.invited_peer == 200)
	guest.on_lobby_invite(100, 700, guest.APP_ID)
	assert(guest.steam.joined == 700)
	guest.on_lobby_joined(700, 0, false, 1)
	host.steam.incoming.append({"remote_steam_id": 200, "data": ("699:" + host.PING).to_utf8()})
	assert(not host.poll() and not host.received_ping)
	assert(not guest.poll() and guest.sent_ping)
	guest.steam.deliver_to(host.steam)
	assert(not host.poll() and host.received_ping)
	host.steam.deliver_to(guest.steam)
	assert(not guest.poll() and guest.measuring and guest.linger_until == 0)
	assert(guest.sample_started >= 0)
	guest._receive_sample(guest.ECHO + "3", guest.sample_started + 30)
	assert(guest.samples.empty())
	guest.steam.connection = {"connection_active": 1, "using_relay": 0}
	host.steam.connection = {"connection_active": 1, "using_relay": 1}
	for _step in range(30):
		guest.steam.deliver_to(host.steam)
		host.next_sample_at = 0
		if host.poll():
			break
		host.steam.deliver_to(guest.steam)
		guest.next_sample_at = 0
		assert(not guest.poll())
	assert(host.finished and OS.exit_code == 0 and host.sent_done and host.remote_done)
	assert(guest.linger_until > 0 and guest.sent_done and guest.remote_done)
	assert(guest.samples.size() == guest.SAMPLE_COUNT and host.samples.size() == host.SAMPLE_COUNT)
	assert(guest.samples[0].begins_with("unknown:") and guest.samples[1].begins_with("direct:") and host.samples[0].begins_with("relay:"))
	assert(guest.RoomEvidence.relationship_for(guest.steam, 100) == "none")
	guest.steam.relationship = 3
	assert(guest.RoomEvidence.relationship_for(guest.steam, 100) == "friend")
	guest.steam.relationship = 2
	assert(guest.RoomEvidence.relationship_for(guest.steam, 100) == "unknown")
	guest.linger_until = 1
	assert(guest.poll() and OS.exit_code == 0)
	host.close()
	guest.close()
	assert(host.steam.left_lobby == 700 and guest.steam.left_lobby == 700)
	print("NetPotatoProbe: END SIMULATION")


func netp_test_route_observation_is_conservative() -> void:
	var steam := FakeSteam.new()
	assert(RouteObservation.read(steam, 200).route == RouteObservation.UNKNOWN)
	steam.connection = {"connection_active": 1}
	assert(RouteObservation.read(steam, 200).route == RouteObservation.UNKNOWN)
	steam.connection.using_relay = 1
	var relay := RouteObservation.read(steam, 200)
	assert(relay.route == RouteObservation.RELAY and relay.proven and relay.source == "Steam P2P session state")
	steam.connection.using_relay = 0
	assert(RouteObservation.read(steam, 200).route == RouteObservation.DIRECT)
	steam.connection.connection_active = 0
	assert(RouteObservation.read(steam, 200).route == RouteObservation.UNKNOWN)
	steam.connection = {"connection_active": true, "using_relay": false}
	assert(RouteObservation.read(steam, 200).route == RouteObservation.DIRECT)
	for invalid in [null, "0", -1, 2]:
		steam.connection = {"connection_active": 1, "using_relay": invalid}
		assert(not RouteObservation.read(steam, 200).proven)
		steam.connection = {"connection_active": invalid, "using_relay": 0}
		assert(RouteObservation.read(steam, 200).route == RouteObservation.UNKNOWN)
	assert(RouteObservation.read(Reference.new(), 200).route == RouteObservation.UNKNOWN)
	print("NetPotatoProbe: conservative Steam route observation passed")


func netp_test_platform_identity() -> void:
	var steam := FakeSteam.new()
	var session := PrivateLobbySession.new()
	var manifest := sample_manifest()
	assert(not session.initialize_for_game(steam, "user", manifest))
	assert(not session.initialize_for_game(steam, "101", manifest))
	steam.online = false
	assert(not session.initialize_for_game(steam, "100", manifest))
	assert(not session.initialized and not session.create_private_room())
	steam.online = true
	assert(session.initialize_for_game(steam, "100", manifest))
	assert(session.create_private_room())
	session.on_lobby_created(1, 700)
	assert(session.is_room_owner())
	session.shutdown()
	assert(steam.left_lobby == 700)
	for signal_name in session.STEAM_SIGNALS:
		assert(not steam.is_connected(signal_name, session, "on_%s" % signal_name))
	session.free()
	print("NetPotatoProbe: platform identity and callback cleanup passed")


func netp_test_private_room_is_required() -> void:
	var steam := FakeSteam.new()
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	assert(session.create_private_room())
	assert(not session.create_private_room())
	assert(steam.created_type == 0)
	assert(steam.created_limit == 8)
	session.on_lobby_created(1, 700)
	assert(session.lobby_id == 700)
	assert(steam.lobby_type == 0)
	assert(session.invite_player(200))
	assert(steam.invited_peer == 200)
	session.on_lobby_joined(701, 0, false, 1)
	assert(session.lobby_id == 700 and steam.left_lobby == 0)
	session.shutdown()
	session.free()


static func netp_wait(session: Node, owner: int, room: int) -> bool:
	var key := RoomKey.generate()
	session.steam.metadata[RoomKey.METADATA] = RoomKey.stamp(key, room)
	return session.wait_for_invite(owner, key)


static func netp_offer(session: Node, peer_id: int) -> void:
	if session._room_key.empty():
		session._room_key = RoomKey.generate()
	session._handle_payload(peer_id, CompatibilityHandshake.create_offer(session.local_manifest, RoomKey.generate()))


static func netp_decision(session: Node, peer_id: int) -> String:
	var proof := RoomKey.proof(session._room_key, session.lobby_id, peer_id, session.steam.local_id, session.peer_states[peer_id].challenge, true)
	return CompatibilityHandshake.create_decision(true, PoolStringArray(), proof)


func netp_test_room_key() -> void:
	var steam := FakeSteam.new()
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	steam.failed_key = RoomKey.METADATA
	assert(session.create_private_room())
	session.on_lobby_created(1, 699)
	assert(steam.left_lobby == 699 and session._room_key.empty())
	steam.failed_key = ""
	steam.members = [100, 200]
	assert(session.create_private_room())
	session.on_lobby_created(1, 700)
	var key := session.owner_key()
	assert(RoomKey.valid(key) and not key in JSON.print(steam.metadata))
	assert(not key in JSON.print(session.room_status()))
	assert(not session.rotate_invitation())
	steam.members = [100]
	steam.failed_key = RoomKey.METADATA
	assert(not session.rotate_invitation() and session.owner_key() == key)
	steam.failed_key = ""
	assert(session.rotate_invitation() and session.owner_key() != key)
	assert(not RoomKey.matches(RoomKey.stamp(key, 700), steam.metadata[RoomKey.METADATA]))
	key = session.owner_key()
	assert(RoomKey.matches(RoomKey.stamp(key, 700), steam.metadata[RoomKey.METADATA]))
	steam.members.append(200)
	netp_offer(session, 200)
	var stale := netp_decision(session, 200)
	session._forget_peer(200)
	netp_offer(session, 200)
	session._handle_payload(200, stale)
	assert(session.compatible_peers().empty())
	var nonce: String = session.peer_states[200].challenge
	for invalid in ["", steam.metadata[RoomKey.METADATA], RoomKey.proof(key, 700, 100, 200, nonce, true), RoomKey.proof(key, 701, 200, 100, nonce, true), RoomKey.proof(RoomKey.generate(), 700, 200, 100, nonce, true)]:
		session._handle_payload(200, CompatibilityHandshake.create_decision(true, PoolStringArray(), invalid))
		assert(session.compatible_peers().empty())
	session._handle_payload(200, netp_decision(session, 200))
	assert(session.compatible_peers() == [200])
	var previous := netp_decision(session, 200)
	var prior_probe: Reference = session.peer_states[200].probe
	var fresh_offer := CompatibilityHandshake.create_offer(session.local_manifest, RoomKey.generate(), true)
	session._handle_payload(200, fresh_offer)
	assert(session.peer_states[200].probe != prior_probe)
	session._handle_payload(200, previous)
	assert(session.compatible_peers().empty())
	session._handle_payload(200, netp_decision(session, 200))
	var current_probe: Reference = session.peer_states[200].probe
	session._handle_payload(200, fresh_offer)
	assert(session.peer_states[200].probe == current_probe and session.compatible_peers() == [200])
	for packet in steam.sent_packets:
		assert(not key in packet.data.get_string_from_utf8())
	session.leave_room()
	assert(session._room_key.empty())
	steam.owner_id = 200
	steam.metadata[session.CREATOR_KEY] = "200"
	assert(not session.wait_for_invite(200, ""))
	assert(not session.wait_for_invite(200, "z" + key.substr(1)))
	assert(session.wait_for_invite(200, RoomKey.generate()))
	session.on_lobby_invite(200, 700, session.APP_ID)
	steam.deliver_lobby_update(700)
	assert(steam.joined == 0 and session._room_key.empty())
	assert(session.wait_for_invite(200, key))
	session.on_lobby_invite(200, 700, session.APP_ID)
	steam.deliver_lobby_update(700)
	assert(steam.joined == 700)
	steam.metadata.erase(RoomKey.METADATA)
	session.on_lobby_joined(700, 0, false, 1)
	assert(session.lobby_id == 0 and session._room_key.empty())
	session.shutdown()
	session.free()
	print("NetPotatoProbe: room key preflight, recheck, challenge binding and cleanup passed")


func netp_test_invitation_codes() -> void:
	var code := PrivateLobbySession.InvitationCode.steam(700, 76561198000000001, RoomKey.generate())
	var decoded := PrivateLobbySession.InvitationCode.decode(code)
	assert(decoded.transport == PrivateLobbySession.InvitationCode.STEAM)
	assert(decoded.room == 700 and decoded.owner == 76561198000000001 and RoomKey.valid(decoded.secret))
	assert(PrivateLobbySession.InvitationCode.decode(code, int(decoded.expires_at)).empty())
	assert(PrivateLobbySession.InvitationCode.decode(code, int(decoded.expires_at) - PrivateLobbySession.InvitationCode.VALIDITY_SECONDS - 1).empty())
	var lan_key := RoomKey.generate()
	var exact := PrivateLobbySession.InvitationCode.steam(109775240000000001, decoded.owner, lan_key)
	assert(PrivateLobbySession.InvitationCode.decode(exact).room == 109775240000000001)
	var local := PrivateLobbySession.InvitationCode.local(lan_key)
	assert(PrivateLobbySession.InvitationCode.decode(local).address.empty())
	var lan_code := PrivateLobbySession.InvitationCode.lan("192.168.1.20", lan_key)
	decoded = PrivateLobbySession.InvitationCode.decode(lan_code)
	assert(decoded.transport == PrivateLobbySession.InvitationCode.LAN)
	assert(decoded.address == "192.168.1.20" and decoded.port == 27462 and decoded.secret == lan_key)
	assert(PrivateLobbySession.InvitationCode.decode(lan_code, int(decoded.expires_at)).empty())
	for malformed in ["", "NP2." + code, code + "!", PrivateLobbySession.InvitationCode.lan("127.0.0.1", lan_key), PrivateLobbySession.InvitationCode.lan("8.8.8.8", lan_key), PrivateLobbySession.InvitationCode.lan("10.0.0.1", lan_key, 1234)]:
		assert(PrivateLobbySession.InvitationCode.decode(malformed).empty())
	var steam := FakeSteam.new()
	steam.owner_id = 76561198000000001
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	assert(session.join_invitation_code(lan_code) == "NETP_ERR_MODE_LAN")
	var direct := PrivateLobbySession.InvitationCode.steam(700, steam.owner_id, RoomKey.generate())
	var direct_fields: Dictionary = PrivateLobbySession.InvitationCode.decode(direct)
	steam.metadata[session.STAMP_KEY] = session.CompatibilityManifest.lobby_stamp(sample_manifest())
	steam.metadata[RoomKey.METADATA] = RoomKey.stamp(direct_fields.secret, 700)
	assert(session.join_invitation_code(direct).empty())
	assert(steam.requested_room == 700 and session.checking_lobby_id == 700)
	steam.deliver_lobby_update(700)
	assert(steam.joined == 700)
	session.leave_room()
	assert(not direct_fields.secret in JSON.print(session.room_status()))
	session.shutdown()
	session.free()
	print("NetPotatoProbe: Steam/LAN invitation parsing and direct private join preflight passed")


func netp_test_invitation_is_opt_in() -> void:
	var steam := FakeSteam.new()
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	for signal_name in session.STEAM_SIGNALS:
		assert(steam.is_connected(signal_name, session, "on_%s" % signal_name))
	session.on_lobby_invite(200, 701, session.APP_ID)
	assert(steam.joined == 0)
	assert(netp_wait(session, 200, 701))
	session.on_lobby_invite(300, 701, session.APP_ID)
	session.on_lobby_invite(200, 701, 42)
	assert(steam.joined == 0)
	session.on_lobby_invite(200, 701, session.APP_ID)
	steam.metadata[session.STAMP_KEY] = session.CompatibilityManifest.lobby_stamp(sample_manifest())
	assert(steam.requested_room == 701 and steam.joined == 0)
	steam.deliver_lobby_update(701)
	assert(steam.joined == 701)
	session.on_lobby_joined(701, 0, false, 1)
	assert(session.lobby_id == 0)
	assert(steam.left_lobby == 701)
	steam.metadata[session.CREATOR_KEY] = "100"
	assert(netp_wait(session, 200, 702))
	session.on_lobby_invite(200, 702, session.APP_ID)
	steam.deliver_lobby_update(702)
	session.on_lobby_joined(702, 0, false, 1)
	assert(session.lobby_id == 0 and steam.left_lobby == 702)
	session.shutdown()
	session.free()


func netp_test_preflight() -> void:
	var steam := FakeSteam.new()
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	steam.failed_key = session.STAMP_KEY
	assert(session.create_private_room())
	session.on_lobby_created(1, 699)
	assert(session.lobby_id == 0 and steam.left_lobby == 699)
	steam.failed_key = ""
	steam.owner_id = 200
	steam.metadata[session.CREATOR_KEY] = "200"
	var stamp := PrivateLobbySession.CompatibilityManifest.lobby_stamp(sample_manifest())
	var changed := sample_manifest()
	changed.mods[0].content = "changed".sha256_text()
	for invalid in ["", "[]", stamp.replace("1.2.0.8", "1.2.0.7"), stamp.replace("6.3.0", "6.2.0"), PrivateLobbySession.CompatibilityManifest.lobby_stamp(changed)]:
		steam.metadata[session.STAMP_KEY] = invalid
		assert(netp_wait(session, 200, 700))
		session.on_lobby_invite(200, 700, session.APP_ID)
		assert(session.room_status().phase == "checking")
		steam.deliver_lobby_update(700)
		assert(steam.joined == 0 and session.room_status().phase == "idle")
	steam.metadata[session.STAMP_KEY] = stamp
	for outcome in ["cancel", "timeout", "failed", "denied", "blocked"]:
		steam.request_ok = outcome != "denied"
		assert(netp_wait(session, 200, 700))
		session.on_lobby_invite(200, 700, session.APP_ID)
		if outcome == "cancel":
			session.leave_room()
		elif outcome == "timeout":
			session.poll(session.check_deadline)
		elif outcome == "failed":
			steam.deliver_lobby_update(700, 0)
		elif outcome == "blocked":
			steam.metadata[session.BLOCK_PREFIX + "100"] = "1"
		steam.deliver_lobby_update(700)
		assert(steam.joined == 0 and session.room_status().phase == "idle")
	steam.metadata.erase(session.BLOCK_PREFIX + "100")
	assert(netp_wait(session, 200, 700))
	session.on_lobby_invite(200, 700, session.APP_ID)
	steam.deliver_lobby_update(701)
	steam.deliver_lobby_update(700, 1, 200)
	assert(steam.joined == 0 and session.room_status().phase == "checking")
	steam.deliver_lobby_update(700)
	assert(steam.joined == 700 and session.room_status().phase == "joining")
	steam.metadata[session.STAMP_KEY] = ""
	session.on_lobby_joined(700, 0, false, 1)
	assert(steam.left_lobby == 700 and session.lobby_id == 0)
	session.shutdown()
	session.free()
	print("NetPotatoProbe: simulated preflight rejection and cancellation passed")


func netp_test_cancel_in_flight() -> void:
	var steam := FakeSteam.new()
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	assert(session.create_private_room())
	session.leave_room()
	assert(session.room_status().phase == "cancelling")
	assert(not session.create_private_room())
	session.on_lobby_created(1, 700)
	assert(steam.left_lobby == 700 and session.room_status().phase == "idle")
	steam.metadata[session.STAMP_KEY] = session.CompatibilityManifest.lobby_stamp(sample_manifest())
	assert(netp_wait(session, 200, 701))
	session.on_lobby_invite(200, 701, session.APP_ID)
	steam.deliver_lobby_update(701)
	session.leave_room()
	session.on_lobby_joined(702, 0, false, 1)
	assert(steam.left_lobby == 700 and session.room_status().phase == "cancelling")
	session.on_lobby_joined(701, 0, false, 1)
	assert(steam.left_lobby == 701 and session.room_status().phase == "idle")
	session.shutdown()
	session.free()


func netp_test_lobby_panel() -> void:
	var steam := FakeSteam.new()
	steam.local_id = 76561198000000001
	steam.owner_id = steam.local_id
	var peer_id := steam.local_id + 1
	steam.members = [steam.local_id, peer_id]
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	var panel := LobbyPanel.instance()
	panel.clipboard_api = {"clipboard": ""}
	var detached_seats := panel.get_node("Frame/Body/Layout/Members")
	detached_seats.add_child(detached_seats.invite)
	var local := PrivateLobbySession.new()
	assert(local.initialize_lan(sample_manifest(), peer_id))
	panel.bind_session(session, null, local)
	var layout := panel.get_node("Frame/Body/Layout")
	assert(not layout.has_node("Key") and not layout.has_node("Peer"))
	layout.get_node("InvitationCode").text = PrivateLobbySession.InvitationCode.local(RoomKey.generate())
	panel.on_join_invitation_pressed()
	assert(panel.session == local and local.room_status().phase == "discovering")
	assert(not local.create_private_room() and local.lan.socket == null)
	local.leave_room()
	assert(local._discovery.socket == null and local._room_key.empty())
	layout.get_node("InvitationCode").text = PrivateLobbySession.InvitationCode.steam(700, peer_id, RoomKey.generate())
	panel.on_join_invitation_pressed()
	assert(panel.session == session and session.checking_lobby_id == 700 and local._discovery.socket == null)
	session.leave_room()
	panel.refresh()
	assert(not layout.get_node("Native").visible)
	assert(layout.get_node("Actions/Create").visible)
	assert(not layout.has_node("Actions/Remove") and not layout.has_node("Actions/Wait"))
	assert(not session.open_friend_invites())
	panel.on_create_pressed()
	assert(steam.created_type == 0 and steam.created_limit == 8)
	session.on_lobby_created(1, 700)
	panel.refresh()
	assert(not layout.has_node("Actions/Invite"))
	assert(not layout.get_node("OwnerKey").visible)
	steam.members = [steam.local_id]
	panel.on_copy_invitation_pressed()
	panel.on_rotate_invitation_pressed()
	assert(panel.clipboard_api.clipboard.empty())
	panel.on_copy_invitation_pressed()
	panel.clipboard_api.clipboard = "unrelated text"
	panel.on_rotate_invitation_pressed()
	assert(panel.clipboard_api.clipboard == "unrelated text")
	steam.members.append(peer_id)
	panel.on_copy_invitation_pressed()
	var copied_code: String = panel.clipboard_api.clipboard
	assert(PrivateLobbySession.InvitationCode.decode(copied_code).transport == PrivateLobbySession.InvitationCode.STEAM)
	session.leave_room()
	assert(session.room_status().phase == "idle")
	var copied_fields: Dictionary = PrivateLobbySession.InvitationCode.decode(copied_code)
	steam.local_id = peer_id
	steam.metadata[session.STAMP_KEY] = session.CompatibilityManifest.lobby_stamp(sample_manifest())
	steam.metadata[RoomKey.METADATA] = RoomKey.stamp(copied_fields.secret, 700)
	layout.get_node("InvitationCode").text = "NP1.invalid"
	panel.on_join_invitation_pressed()
	assert(layout.get_node("InvitationCode").text.empty() and session.room_status().phase == "idle")
	layout.get_node("InvitationCode").text = copied_code
	panel.on_join_invitation_pressed()
	assert(steam.requested_room == 700 and session.room_status().phase == "checking")
	session.leave_room()
	steam.requested_room = 0
	layout.get_node("InvitationCode").clear()
	panel.clipboard_api.clipboard = copied_code
	panel.on_join_invitation_pressed()
	assert(steam.requested_room == 700 and panel.clipboard_api.clipboard.empty())
	session.leave_room()
	steam.requested_room = 0
	steam.local_id = steam.owner_id
	panel.on_create_pressed()
	session.on_lobby_created(1, 700)
	assert(not layout.has_node("OwnerKey/Reveal"))
	assert(not layout.has_node("OwnerKey/Value"))
	assert(session.open_friend_invites())
	assert(steam.invite_window == 700)
	steam.overlay_enabled = false
	assert(not session.open_friend_invites())
	session.poll(1)
	steam.connection = {"connection_active": 1, "using_relay": 1}
	netp_offer(session, peer_id)
	var seats := layout.get_node("Members")
	seats.resize_seats(1600.0)
	seats._arrange()
	assert(seats.get_child_count() == 9 and seats.get_child(7).peer_id == 0 and seats.get_child(7).invite.visible)
	seats.get_child(0)._fit_nickname()
	assert(seats.get_child(0).nickname.text == "Local player" and not seats.get_child(0).controls.visible)
	assert(preload("../translations/catalog.gd").text("NETP_VERIFYING") == seats.get_child(1).status.text)
	session._handle_payload(peer_id, netp_decision(session, peer_id))
	assert(preload("../translations/catalog.gd").text("NETP_ROUTE_RELAY") in seats.get_child(1).latency.hint_tooltip)
	assert(seats.get_child(1).portrait.texture != null and seats.get_child(1).controls.visible)
	steam.connection.using_relay = 0
	steam.owner_id = peer_id
	panel.refresh()
	assert(preload("../translations/catalog.gd").text("NETP_ROUTE_DIRECT") in seats.get_child(0).latency.hint_tooltip and seats.get_child(0).peer_id == peer_id)
	assert(not seats.get_child(0).controls.visible and not seats.get_child(1).controls.visible)
	assert(not session.open_friend_invites() and not session.block_player(peer_id, "peer"))
	panel.on_moderate(seats.get_child(0), false)
	assert(session.compatible_peers() == [peer_id])
	steam.owner_id = steam.local_id
	panel.refresh()
	assert(steam.avatar_requests.size() == 2)
	assert(seats.get_child(1).kick.is_connected("pressed", panel, "on_moderate"))
	seats.get_child(1).pressed_peer = peer_id + 1
	panel.on_moderate(seats.get_child(1), false)
	assert(session.compatible_peers() == [peer_id])
	seats.get_child(1).capture_peer()
	panel.on_moderate(seats.get_child(1), false)
	assert(session.compatible_peers().empty())
	panel.free()
	local.free()
	session.shutdown()
	session.free()


func netp_test_steam_blocks() -> void:
	var steam := FakeSteam.new()
	steam.local_id = 76561198000000001
	steam.owner_id = steam.local_id
	var peer_id := steam.local_id + 1
	steam.members = [steam.local_id, peer_id]
	steam.lobby_id = 700
	var session := PrivateLobbySession.new()
	var folder := "user://netp-block-test-%s-%s" % [OS.get_process_id(), OS.get_ticks_usec()]
	session.block_list.folder = folder
	assert(session.initialize(steam, sample_manifest()))
	session.lobby_id = 700
	assert(not session.block_player(steam.local_id, "me"))
	assert(not session.block_player(peer_id + 1, "absent"))
	assert(session.block_player(peer_id, "guest"))
	assert(not session.invite_player(peer_id))
	session.block_list.select_account(peer_id)
	assert(session.block_list.names.empty())
	session.block_list.select_account(steam.local_id)
	assert(session.block_list.names[str(peer_id)] == "guest")
	steam.metadata.clear()
	session._refresh_members(100)
	assert(not session.peer_states.has(peer_id) and steam.metadata[session.BLOCK_PREFIX + str(peer_id)] == "1")
	assert(session.unblock_player(peer_id) and session._blocked(peer_id))
	steam.metadata.clear()
	session.block_list.select_account(steam.local_id)
	session._refresh_members(200)
	assert(session.peer_states.has(peer_id) and not session._blocked(peer_id))
	var directory := Directory.new()
	assert(directory.remove(session.block_list._path()) == OK)
	assert(directory.remove(folder) == OK)
	session.shutdown()
	session.free()
	print("NetPotatoProbe: PASS owner enforcement, Steam account isolation and persisted unblock")


func netp_test_compatible_peer_completes_both_directions() -> void:
	var steam := FakeSteam.new()
	steam.lobby_id = 700
	steam.members = [100, 200]
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	session.lobby_id = 700
	netp_offer(session, 200)
	var accepted_offer: String = steam.sent_packets[0].data.get_string_from_utf8()
	assert(accepted_offer.begins_with("700:"))
	assert(CompatibilityHandshake.read_decision(accepted_offer.substr(4)).accepted)
	session._handle_payload(200, netp_decision(session, 200))
	assert(session.compatible_peers() == [200])
	session.shutdown()
	assert(not steam.is_connected("lobby_created", session, "on_lobby_created"))
	assert(session.lobby_id == 0)
	session.free()


func netp_test_compatible_peer_cache() -> void:
	var steam := FakeSteam.new()
	steam.lobby_id = 700
	steam.members = [100, 200]
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	session.lobby_id = 700
	assert(session.compatible_peers().empty())
	var idle_builds: int = session.compatible_builds
	for _step in range(20):
		assert(session.compatible_peers().empty())
	assert(session.compatible_builds == idle_builds)
	netp_offer(session, 200)
	assert(session.compatible_peers().empty())
	var offered_builds: int = session.compatible_builds
	assert(offered_builds == idle_builds)
	session._handle_payload(200, netp_decision(session, 200))
	assert(session.compatible_peers() == [200])
	var original_probe: Reference = session.peer_states[200].probe
	assert(session._compatible_probes.get(200) == original_probe)
	var accepted_builds: int = session.compatible_builds
	assert(accepted_builds > offered_builds)
	for _step in range(20):
		assert(session.compatible_peers() == [200])
		assert(session._compatible_probes.get(200) == original_probe)
	session._handle_payload(200, netp_decision(session, 200))
	assert(session.compatible_peers() == [200])
	assert(session.compatible_builds == accepted_builds)
	netp_offer(session, 200)
	assert(session.compatible_peers().empty() and session._compatible_probes.empty())
	session._handle_payload(200, netp_decision(session, 200))
	assert(session.compatible_peers() == [200])
	assert(session._compatible_probes[200] != original_probe)
	assert(session._compatible_probes[200] == session.peer_states[200].probe)
	assert(session.compatible_builds == accepted_builds + 2)
	session._forget_peer(200)
	assert(session.compatible_peers().empty() and session._compatible_probes.empty())
	assert(session.compatible_builds == accepted_builds + 3)
	session.lobby_id = 700
	var prefix_before: PoolByteArray = session._room_prefix_bytes()
	var packed := session._pack_payload("ping")
	assert(packed.get_string_from_utf8() == "700:ping")
	assert(prefix_before.get_string_from_utf8() == "700:")
	var prefix_build := session._room_prefix_bytes()
	assert(prefix_build == prefix_before)
	session.lobby_id = 701
	assert(session._pack_payload("ping").get_string_from_utf8() == "701:ping")
	assert(session._pack_payload("测试").get_string_from_utf8() == "701:测试")
	assert(session._native_frame_bytes({"type": "test"}, false).get_string_from_utf8() == '701:{"type":"test"}')
	assert(session._room_prefix_text() == "701:")
	assert(session._room_prefix_bytes() != prefix_before)
	session.shutdown()
	session.free()
	print("NetPotatoProbe: PASS compatible peer and room prefix caches invalidate only on changes")


func netp_test_probe_timeout_and_recovery() -> void:
	var steam := FakeSteam.new()
	steam.members = [100, 200]
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	session.lobby_id = 700
	session.poll(0)
	session._handle_payload(200, JSON.print({"type": "ping", "stamp": "1"}))
	assert(steam.sent_packets.size() == 1)
	session.poll(3000)
	assert(steam.sent_packets.size() == 2)
	netp_offer(session, 200)
	session._handle_payload(200, netp_decision(session, 200))
	session.poll(3050)
	session.poll(9050)
	assert(session.room_status().members[0].timeout)
	session._handle_payload(200, JSON.print({"type": "pong", "stamp": "3050"}), 9060)
	assert(session.room_status().members[0].rtt_ms == -1)
	session._handle_payload(200, JSON.print({"type": "pong", "stamp": "9050"}), 9082)
	assert(not session.room_status().members[0].timeout)
	assert(session.room_status().members[0].rtt_ms == 32)
	steam.connection = {"connection_active": 1, "using_relay": 0}
	assert(session.room_status().members[0].rtt_ms == -1)
	session.poll(11050)
	steam.connection.using_relay = 1
	session._handle_payload(200, JSON.print({"type": "pong", "stamp": "11050"}), 11100)
	assert(session.room_status().members[0].rtt_ms == -1)
	assert(RoomEvidence.netp_sample(session).empty())
	session.poll(13050)
	session._handle_payload(200, JSON.print({"type": "pong", "stamp": "13050"}), 13118)
	assert("relay:68ms" in RoomEvidence.netp_sample(session))
	steam.connection.using_relay = 0
	assert(RoomEvidence.netp_sample(session).empty())
	assert("direct:pending" in session.diagnostic_status(session.room_status()))
	session.poll(15050)
	session._handle_payload(200, JSON.print({"type": "pong", "stamp": "15050"}), 15071)
	assert("direct:21ms" in RoomEvidence.netp_sample(session))
	var ping := JSON.print({"type": "ping", "stamp": "15100"})
	steam.incoming.append({"remote_steam_id": 200, "data": ("700:" + ping).to_utf8()})
	var before := OS.get_ticks_msec()
	session._read_packets(0, true)
	var pong: Dictionary = JSON.parse(steam.sent_packets.back().data.get_string_from_utf8().substr(4)).result
	assert(pong.type == "pong" and pong.stamp == "15100" and pong.remote_receive_ms >= before)
	assert(pong.remote_send_ms >= pong.remote_receive_ms and pong.remote_send_ms <= OS.get_ticks_msec())
	if before >= 5:
		session._handle_payload(200, ping, 0, before - 5)
		pong = JSON.parse(steam.sent_packets.back().data.get_string_from_utf8().substr(4)).result
		assert(pong.remote_receive_ms == before - 5 and pong.remote_send_ms >= before)
	print("NetPotatoProbe: PASS route changes discard stale and in-flight timings")
	session.shutdown()
	session.free()


func netp_test_incompatible_peer_is_removed_by_owner() -> void:
	var steam := FakeSteam.new()
	steam.lobby_id = 700
	steam.members = [100, 200]
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	session.lobby_id = 700
	var remote_manifest := sample_manifest()
	remote_manifest.game_version = "1.2.0.7"
	session._room_key = RoomKey.generate()
	session._handle_payload(200, CompatibilityHandshake.create_offer(remote_manifest, RoomKey.generate()))
	assert(not session.invite_player(200))
	assert(steam.metadata[session.BLOCK_PREFIX + "200"] == "1")
	assert(session.compatible_peers().empty())
	session.shutdown()
	session.free()


func netp_test_multiclient_exchange() -> void:
	var manifest := sample_manifest()
	manifest.channels = {"Example_Loot": 1}
	var mismatch := manifest.duplicate(true)
	mismatch.channels.Example_Loot = 2
	assert(not CompatibilityHandshake.evaluate_offer(CompatibilityHandshake.create_offer(mismatch, RoomKey.generate()), manifest).accepted)
	for count in range(2, 9):
		var sessions := {}
		var members := []
		var metadata := {}
		var creator := 76561198000000001
		var room := 109775240000000001
		for index in range(count):
			var peer_id: int = creator + index
			members.append(peer_id)
			var steam := FakeSteam.new()
			steam.owner_id = creator
			steam.local_id = peer_id
			steam.members = members
			steam.metadata = metadata
			var session := PrivateLobbySession.new()
			session._receive_budget.time_limit_us = 2147483647
			sessions[peer_id] = session
			assert(session.initialize(steam, manifest))
			if index == 0:
				assert(session.create_private_room())
				session.on_lobby_created(1, room)
			else:
				assert(session.wait_for_invite(creator, sessions[creator].owner_key()))
				session.on_lobby_invite(creator, room, session.APP_ID)
				steam.deliver_lobby_update(room)
				session.on_lobby_joined(room, 0, false, 1)
			assert(session.lobby_id == room)
		for step in range(SIMULATED_RTT_MAX_ROUNDS):
			for peer_id in members:
				var session = sessions[peer_id]
				session.poll(step * 10)
				if step < 2:
					assert(session.compatible_peers().empty())
				if step < 4:
					assert(RoomEvidence.netp_sample(session).empty())
			for sender in members:
				for packet in sessions[sender].steam.sent_packets:
					sessions[packet.peer_id].steam.incoming.append({"remote_steam_id": sender, "data": packet.data, "channel": packet.channel})
				sessions[sender].steam.sent_packets.clear()
			if step + 1 >= SIMULATED_RTT_MIN_ROUNDS and netp_simulated_rtt_samples_ready(sessions, count - 1):
				break
		var shared := ""
		var seats := []
		for session in sessions.values():
			assert(session.compatible_peers().size() == count - 1)
			for member in session.room_status().members:
				if member.rtt_ms != 20 or member.timeout:
					push_error("Simulated RTT mismatch: count=%d local=%d peer=%d rtt=%d timeout=%s" % [count, session.local_player_id(), member.id, member.rtt_ms, str(member.timeout)])
				assert(member.rtt_ms == 20 and not member.timeout)
			var sample := RoomEvidence.netp_sample(session)
			assert(sample.begins_with("SIMULATED room_sample="))
			assert(not str(creator) in sample and not str(room) in sample)
			assert("unknown:20ms" in sample)
			var tag := sample.get_slice(" seat=", 0)
			assert(shared.empty() or shared == tag)
			shared = tag
			var seat := sample.get_slice(" ", 2)
			assert(not seat in seats and seat.ends_with("/%d" % count))
			seats.append(seat)
			if count == 2:
				assert("relationship=none" in sample)
				session.steam.relationship = 3
				assert("relationship=friend" in RoomEvidence.netp_sample(session))
			else:
				assert("relationship=unknown" in sample)
			var probe = session.peer_states[session.compatible_peers()[0]].probe
			probe.timeout = true
			assert(RoomEvidence.netp_sample(session).empty())
			probe.timeout = false
		var host = sessions[creator]
		var guest = sessions[creator + 1]
		var channel := "Example_Loot"
		assert(not guest.mod_state.publish(guest, channel, {"gold": 900}))
		assert(not host.mod_state.publish(host, channel, {"bad": Vector2.ZERO}))
		assert(not host.mod_state.publish(host, "Undeclared", {}))
		assert(host.mod_state.publish(host, channel, {"gold": 40}))
		host.steam.reject_packets = true
		host.mod_state.flush(host, 100)
		host.steam.reject_packets = false
		host.mod_state.flush(host, 200)
		assert(host.steam.sent_packets.size() == count - 1)
		for packet in host.steam.sent_packets:
			var client = sessions[packet.peer_id]
			assert(packet.send_type == PrivateLobbySession.P2P_SEND_RELIABLE)
			var message: Dictionary = client._packet_message(creator, packet.data)
			client._handle_message(creator, message)
			assert(client.mod_state.read(channel).gold == 40)
			message.data.gold = 0
			client._handle_message(creator, message)
			assert(client.mod_state.read(channel).gold == 40)
		host.steam.sent_packets.clear()
		assert(host.mod_state.publish(host, channel, {"gold": 40}))
		host.mod_state.flush(host, 300)
		assert(host.steam.sent_packets.empty())
		guest.steam.owner_id = creator + 1
		guest.mod_state.flush(guest, 310)
		assert(guest.steam.sent_packets.size() == count - 1)
		guest.steam.owner_id = creator
		assert(sessions[creator].remove_player(creator + 1))
		assert(RoomEvidence.netp_sample(sessions[creator]).empty())
		sessions[creator + 1]._refresh_members(500)
		assert(sessions[creator + 1].lobby_id == 0)
		assert(guest.mod_state.read(channel).empty())
		for session in sessions.values():
			session.shutdown()
			session.free()
	print("NetPotatoProbe: 2-8 simulated Mod state fanout, retry and ownership passed")


func netp_simulated_rtt_samples_ready(sessions: Dictionary, expected_peers: int) -> bool:
	for session in sessions.values():
		var status: Dictionary = session.room_status()
		if status.members.size() != expected_peers:
			return false
		for member in status.members:
			if member.rtt_ms < 0:
				return false
	return true


func netp_test_owner_returns_after_revalidation() -> void:
	var steam := FakeSteam.new()
	steam.members = [100, 200]
	var session := PrivateLobbySession.new()
	assert(session.initialize(steam, sample_manifest()))
	session.lobby_id = 700
	session.creator_id = 200
	session._refresh_members(1)
	assert(steam.owner_id == 100)
	netp_offer(session, 200)
	session._handle_payload(200, netp_decision(session, 200))
	session._refresh_members(2)
	assert(steam.owner_id == 200)
	steam.members.erase(200)
	session._refresh_members(3)
	assert(session.compatible_peers().empty())
	session.shutdown()
	session.free()


func sample_manifest() -> Dictionary:
	return {
		"protocol_version": PrivateLobbySession.CompatibilityManifest.PROTOCOL_VERSION,
		"game_version": "1.2.0.8",
		"loader_version": "6.3.0",
		"updates": [],
		"dlcs": [],
		"mods": [{"id": "Yoko-NetPotatoProbe", "version": "0.1.0", "content": "test".sha256_text()}],
	}
