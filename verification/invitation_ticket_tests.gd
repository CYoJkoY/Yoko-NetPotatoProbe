extends MainLoop

const Fixtures = preload("private_lobby_session_tests.gd")
const Session = preload("../session/private_lobby_session.gd")
const Code = preload("../session/invitation_code.gd")
const Key = preload("../session/room_key.gd")
const Launch = preload("../session/invitation_launch.gd")

class InviteSteam:
	extends Fixtures.FakeSteam
	signal join_game_requested
	signal lobby_join_requested
	signal new_launch_url_parameters
	var launch_command := ""
	var invites := []
	var packets := []
	var channel_packets := []
	var rejected_friends := []
	var lobby_invite_ok := true
	var grant_send_ok := true

	func getLaunchCommandLine() -> String:
		return launch_command

	func inviteUserToLobby(room: int, peer: int) -> bool:
		if not lobby_invite_ok:
			return false
		return .inviteUserToLobby(room, peer)

	func inviteUserToGame(peer: int, value: String) -> bool:
		invites.append({"peer": peer, "code": value})
		return not peer in rejected_friends

	func getFriendRelationship(_peer: int) -> int:
		return 3

	func sendP2PPacket(peer: int, data: PoolByteArray, delivery: int, channel: int) -> bool:
		if not grant_send_ok:
			return false
		packets.append({"peer": peer, "data": data, "delivery": delivery, "channel": channel})
		return true

	func getAvailableP2PPacketSize(channel: int) -> int:
		return channel_packets[0].data.size() if channel == 20 and not channel_packets.empty() else 0

	func readP2PPacket(_size: int, _channel: int) -> Dictionary:
		return channel_packets.pop_front()


func _initialize() -> void:
	run()


func _idle(_delta: float) -> bool:
	return true


func run() -> void:
	var fixtures := Fixtures.new()
	var manifest: Dictionary = fixtures.sample_manifest()
	fixtures.free()
	var host_steam := InviteSteam.new()
	host_steam.local_id = 76561198000000641
	host_steam.owner_id = host_steam.local_id
	host_steam.members = [host_steam.local_id]
	var host := Session.new()
	assert(host.initialize(host_steam, manifest))
	host.lobby_id = 700
	host._room_key = Key.generate()
	var guest_steam := InviteSteam.new()
	guest_steam.local_id = host_steam.local_id + 1
	guest_steam.owner_id = host_steam.local_id
	var guest := Session.new()
	assert(guest.initialize(guest_steam, manifest))
	var now := OS.get_unix_time()
	var ticket := host.create_invitation(60, 1)
	var decoded := Code.decode(ticket)
	var launch := Launch.command_line(ticket)
	assert(not launch.empty() and launch.to_utf8().size() < 256)
	assert(Launch.from_arguments(["--disable-mods", launch]) == ticket)
	assert(Launch.from_command_line('"' + launch + '" --other-option') == ticket)
	assert(Launch.from_command_line(ticket) == ticket)
	assert(Launch.from_command_line("--unrelated=" + ticket).empty())
	assert(Launch.from_command_line("x".repeat(8193)).empty())
	assert(Launch.command_line("invalid").empty())
	assert(Launch.lobby_from_arguments(["+connect_lobby", "700"]) == 700)
	assert(Launch.lobby_from_command_line('+connect_lobby "700"') == 700)
	assert(Launch.lobby_from_command_line("+connect_lobby -1") == 0)
	assert(Launch.lobby_from_command_line("+connect_lobby 0700") == 0)
	assert(decoded.ticket and decoded.room == 700 and decoded.secret != host.owner_key())
	assert(not host.invitations.accept(decoded.secret, 701, guest_steam.local_id, now))
	assert(host.invitations.accept(decoded.secret, 700, guest_steam.local_id, now))
	assert(host.invitations.accept(decoded.secret, 700, guest_steam.local_id, now))
	assert(not host.invitations.accept(decoded.secret, 700, guest_steam.local_id + 1, now))
	assert(not host.invitations.accept(decoded.secret, 700, guest_steam.local_id, now + 61))
	assert(host.invitations.create(host, 0, 1).empty())
	assert(host.invitations.create(host, 60, 8).empty())
	var delivery := Code.decode(host.create_invitation(60, 1))
	var failed_request := {"type": "invite_request", "room": "700", "token": delivery.secret, "nonce": Key.generate()}
	failed_request.room = "701"
	host.invitations.receive(host, guest_steam.local_id, failed_request)
	assert(host.invitations.tickets[delivery.secret].peers.empty() and host_steam.packets.empty())
	failed_request.room = "700"
	host_steam.lobby_invite_ok = false
	host.invitations.receive(host, guest_steam.local_id, failed_request)
	assert(host.invitations.tickets[delivery.secret].peers.empty())
	host_steam.lobby_invite_ok = true
	host_steam.grant_send_ok = false
	host.invitations.receive(host, guest_steam.local_id, failed_request)
	assert(host.invitations.tickets[delivery.secret].peers.empty())
	host_steam.grant_send_ok = true
	host.invitations.receive(host, guest_steam.local_id + 1, failed_request)
	assert(host.invitations.tickets[delivery.secret].peers == [guest_steam.local_id + 1])
	assert(not host.invitations.accept(delivery.secret, 700, guest_steam.local_id, now))
	host_steam.packets.clear()
	print("NetPotatoProbe: PASS ticket expiry, room binding, recipient limits and idempotent retries")
	guest.invitations.ready = false
	guest.on_join_game_requested(host_steam.local_id, host.create_invitation(60, 1))
	assert(guest_steam.is_connected("join_game_requested", guest, "on_join_game_requested"))
	assert(not guest.invitations.queued.empty())
	assert(not guest.create_private_room())
	assert(guest.update_manifest(manifest) and guest.invitations.ready)
	guest.invitations.poll(guest, 1000)
	assert(not guest.invitations.pending.empty() and guest_steam.packets.size() == 1)
	var nonce: String = guest.invitations.pending.nonce
	var retry := Code._encode({"t": Code.STEAM, "r": "700", "o": str(host_steam.local_id), "k": guest.invitations.pending.secret, "e": now + 60, "x": 1})
	guest.on_join_game_requested(host_steam.local_id, Launch.command_line(retry))
	guest.invitations.poll(guest, 1000)
	assert(guest.invitations.pending.nonce == nonce and guest_steam.packets.size() == 1)
	var request: Dictionary = JSON.parse(guest_steam.packets.pop_front().data.get_string_from_utf8()).result
	host.invitations.receive(host, guest_steam.local_id, request)
	assert(host_steam.invited_peer == guest_steam.local_id and host_steam.packets.size() == 1)
	var response: Dictionary = JSON.parse(host_steam.packets.pop_front().data.get_string_from_utf8()).result
	guest.invitations.receive(guest, host_steam.local_id + 5, response)
	assert(not guest.invitations.pending.empty() and guest_steam.requested_room == 0)
	guest.invitations.receive(guest, host_steam.local_id, response)
	assert(guest.invitations.pending.empty() and guest_steam.requested_room == 700)
	assert(guest.checking_lobby_id == 700 and guest_steam.joined == 0)
	guest_steam.metadata[guest.STAMP_KEY] = guest.CompatibilityManifest.lobby_stamp(manifest)
	guest_steam.metadata[guest.CREATOR_KEY] = str(host_steam.local_id)
	guest_steam.metadata[Key.METADATA] = Key.stamp(host.owner_key(), 700)
	guest_steam.deliver_lobby_update(700)
	assert(guest_steam.joined == 700)
	print("NetPotatoProbe: PASS Steam acceptance waits for manifest then automatically performs private join preflight")
	guest.leave_room()
	guest.pending_lobby_id = 0
	guest.cancelling = false
	guest.checking_lobby_id = 0
	assert(host.invite_friends([guest_steam.local_id, guest_steam.local_id + 1]) == 2)
	assert(host_steam.invites.size() == 2)
	for invitation in host_steam.invites:
		var fields := Code.decode(Launch.from_command_line(invitation.code))
		assert(host.invitations.accept(fields.secret, 700, invitation.peer, now))
		assert(not host.invitations.accept(fields.secret, 700, invitation.peer + 50, now))
	host_steam.rejected_friends = [guest_steam.local_id + 2]
	assert(host.invite_friends([guest_steam.local_id + 2]) == 0)
	assert(not host.invitations.grants.has(guest_steam.local_id + 2))
	host.invitations.clear()
	assert(not host.invitations.accept(decoded.secret, 700, guest_steam.local_id, now))
	print("NetPotatoProbe: PASS batch friend invites are recipient-bound and failed or revoked grants cannot be redeemed")
	var fresh := Code.decode(host.create_invitation(60, 1))
	host.invitations.prune(now + 61)
	assert(not host.invitations.tickets.has(fresh.secret))
	var cold_steam := InviteSteam.new()
	cold_steam.local_id = guest_steam.local_id
	cold_steam.owner_id = host_steam.local_id
	cold_steam.launch_command = Launch.command_line(host.create_invitation(60, 1))
	var cold := Session.new()
	cold.invitations.ready = false
	assert(cold.initialize(cold_steam, manifest))
	assert(not cold.invitations.queued.empty() and cold.invitations.pending.empty())
	assert(cold_steam.is_connected("new_launch_url_parameters", cold, "on_new_launch_url_parameters"))
	assert(cold.update_manifest(manifest))
	cold.invitations.poll(cold, 1000)
	assert(not cold.invitations.pending.empty())
	var cold_nonce: String = cold.invitations.pending.nonce
	cold_steam.emit_signal("new_launch_url_parameters")
	cold.invitations.poll(cold, 1000)
	assert(cold.invitations.pending.nonce == cold_nonce)
	cold.shutdown()
	assert(not cold_steam.is_connected("new_launch_url_parameters", cold, "on_new_launch_url_parameters"))
	cold.free()
	var previous_tickets: int = host.invitations.tickets.size()
	var previous_grants: int = host.invitations.grants.size()
	assert(host.invite_player(guest_steam.local_id))
	assert(host.invitations.tickets.size() == previous_tickets and host.invitations.grants.size() == previous_grants)
	host_steam.lobby_invite_ok = false
	assert(not host.invite_player(guest_steam.local_id))
	assert(host.invitations.tickets.size() == previous_tickets and host.invitations.grants.size() == previous_grants)
	host_steam.lobby_invite_ok = true
	host.invitations.tickets.clear()
	host.invitations.grants.clear()
	host_steam.packets.clear()
	var native_steam := InviteSteam.new()
	native_steam.local_id = 444
	native_steam.owner_id = host_steam.local_id
	host_steam.metadata[host.CREATOR_KEY] = str(host_steam.local_id)
	host_steam.metadata[host.STAMP_KEY] = host.CompatibilityManifest.lobby_stamp(manifest)
	host_steam.metadata[Key.METADATA] = Key.stamp(host.owner_key(), 700)
	native_steam.metadata = host_steam.metadata.duplicate(true)
	var native_guest := Session.new()
	assert(native_guest.initialize(native_steam, manifest))
	native_guest.on_lobby_join_requested(700, 333)
	native_guest.on_lobby_join_requested(700, 333)
	native_guest.invitations.poll(native_guest, 1000)
	assert(native_steam.joined == 700 and native_guest.invitations.pending.empty())
	native_guest.on_lobby_joined(700, 0, false, 1)
	assert(native_guest.lobby_id == 0 and native_guest.invitations.pending.get("joined", false))
	native_guest.invitations.poll(native_guest, 1000)
	var native_request: Dictionary = JSON.parse(native_steam.packets.back().data.get_string_from_utf8()).result
	host.invitations.receive(host, native_steam.local_id, native_request)
	assert(host_steam.packets.empty())
	host_steam.members = [host_steam.local_id, native_steam.local_id, 445, 446, 447, 448, 449, 450]
	host_steam.channel_packets.append({"remote_steam_id": native_steam.local_id, "data": JSON.print(native_request).to_utf8()})
	host.invitations.poll(host, 1000)
	assert(host_steam.packets.size() == 1)
	var native_grant: Dictionary = JSON.parse(host_steam.packets.back().data.get_string_from_utf8()).result
	native_guest.invitations.receive(native_guest, 999, native_grant)
	assert(native_guest.lobby_id == 0)
	native_guest.invitations.receive(native_guest, host_steam.local_id, native_grant)
	assert(native_guest.lobby_id == 700 and native_guest._room_key == host.owner_key())
	native_guest.leave_room()
	assert(native_guest.invitations.native_room == 0)
	native_steam.launch_command = "+connect_lobby 700"
	native_guest.on_new_launch_url_parameters()
	native_guest.invitations.poll(native_guest, 1000)
	native_guest.on_lobby_joined(700, 0, false, 1)
	assert(native_guest.invitations.pending.get("joined", false))
	native_guest.invitations.poll(native_guest, native_guest.invitations.deadline)
	assert(native_steam.left_lobby == 700 and native_guest._idle_session())
	native_guest.invitations.ready = false
	native_guest.on_new_launch_url_parameters()
	native_guest.invitations.poll(native_guest, 1000)
	assert(native_guest.pending_lobby_id == 0 and native_guest.invitations.native_room == 700)
	assert(native_guest.update_manifest(manifest))
	native_guest.invitations.poll(native_guest, 1000)
	native_guest.on_lobby_joined(700, 0, false, 2)
	assert(native_guest._idle_session() and native_guest.invitations.pending.empty())
	native_guest.on_new_launch_url_parameters()
	native_guest.invitations.poll(native_guest, 1000)
	native_guest.on_lobby_joined(700, 0, false, 1)
	assert(native_guest.invitations.pending.get("joined", false))
	native_guest.leave_room()
	assert(native_guest._idle_session() and native_steam.left_lobby == 700)
	native_steam.metadata[native_guest.STAMP_KEY] = "incompatible"
	native_guest.on_new_launch_url_parameters()
	native_guest.invitations.poll(native_guest, 1000)
	native_guest.on_lobby_joined(700, 0, false, 1)
	assert(native_guest._idle_session() and native_guest.invitations.pending.empty())
	native_steam.metadata = host_steam.metadata.duplicate(true)
	native_steam.metadata[native_guest.BLOCK_PREFIX + str(native_steam.local_id)] = "1"
	native_guest.on_new_launch_url_parameters()
	native_guest.invitations.poll(native_guest, 1000)
	native_guest.on_lobby_joined(700, 0, false, 1)
	assert(native_guest._idle_session() and native_guest.invitations.pending.empty())
	native_steam.metadata = host_steam.metadata.duplicate(true)
	native_guest.on_new_launch_url_parameters()
	native_guest.invitations.poll(native_guest, 1000)
	native_guest.leave_room()
	assert(native_guest.cancelling)
	native_guest.on_lobby_joined(700, 0, false, 1)
	assert(native_guest._idle_session() and native_steam.left_lobby == 700)
	native_guest.shutdown()
	native_guest.free()
	print("NetPotatoProbe: PASS native Steam admission, overlay grants, full-room final slot, untrusted peers and timeout cleanup")
	host.shutdown()
	guest.shutdown()
	host.free()
	guest.free()
	print("NetPotatoProbe: PASS invitation ticket regression suite; simulated Steam only")
