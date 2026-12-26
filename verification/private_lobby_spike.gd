extends Reference

const RouteObservation = preload("../session/route_observation.gd")
const RoomEvidence = preload("room_evidence.gd")
const APP_ID := 1942280
const LOBBY_TYPE_PRIVATE := 0
const P2P_SEND_RELIABLE := 2
const STEAM_OK := 1
const CHANNEL := 19
const TIMEOUT_MS := 90000
const PING := "NetPotatoProbe/2/ping"
const PONG := "NetPotatoProbe/2/pong"
const ACK := "NetPotatoProbe/2/ack"
const SAMPLE := "NetPotatoProbe/2/sample/"
const ECHO := "NetPotatoProbe/2/echo/"
const DONE := "NetPotatoProbe/2/done"
const SAMPLE_COUNT := 5
const SAMPLE_INTERVAL_MS := 250

var steam: Object
var role := ""
var callback_method := ""
var peer_id := 0
var lobby_id := 0
var pending_lobby_id := 0
var deadline := 0
var next_ping_at := 0
var linger_until := 0
var received_ping := false
var sent_ping := false
var ping_started := 0
var ping_attempts := 0
var finished := false
var measuring := false
var samples := []
var sample_started := -1
var sample_route := "unknown"
var next_sample_at := 0
var remote_done := false
var sent_done := false


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func start(binding: Object, arguments: PoolStringArray) -> void:
	steam = binding
	var host := "--netpotato-host" in arguments
	var guest := "--netpotato-guest" in arguments
	if host == guest:
		finish(false, "Choose exactly one of --netpotato-host or --netpotato-guest")
		return
	role = "host" if host else "guest"
	for argument in arguments:
		if argument.begins_with("--netpotato-peer="):
			var peer: String = argument.substr("--netpotato-peer=".length())
			if not peer.is_valid_integer() or int(peer) <= 0 or str(int(peer)) != peer:
				finish(false, "Expected a decimal SteamID64")
				return
			peer_id = int(peer)
	if guest and peer_id == 0:
		finish(false, "Guest needs --netpotato-peer=<host SteamID64>")
		return
	for candidate in ["run_callbacks", "runCallbacks"]:
		if steam.has_method(candidate):
			callback_method = candidate
			break
	if callback_method.empty():
		finish(false, "Steam callback method not found")
		return
	var result: Dictionary = steam.steamInitEx(APP_ID, false)
	if result.get("status", -1) != 0 or not steam.loggedOn() or not steam.isSubscribed():
		finish(false, "Steam initialization, login or ownership failed (status %s)" % result.get("status", -1))
		return
	if peer_id == steam.getSteamID():
		finish(false, "Peer must be a different signed-in Steam user")
		return
	if not wire_signal("lobby_created", "on_lobby_created") or not wire_signal("lobby_joined", "on_lobby_joined"):
		return
	if not wire_signal("lobby_invite", "on_lobby_invite") or not wire_signal("p2p_session_request", "on_p2p_session_request"):
		return
	if not wire_signal("p2p_session_connect_fail", "on_p2p_session_connect_fail"):
		return
	deadline = OS.get_ticks_msec() + TIMEOUT_MS
	if host:
		print("NetPotatoProbe: requesting a private Steam lobby")
		steam.createLobby(LOBBY_TYPE_PRIVATE, 2)
	else:
		print("NetPotatoProbe: waiting for the specified Steam user's lobby invite")


func poll() -> bool:
	if finished:
		return true
	steam.call(callback_method)
	if finished:
		return true
	var now := OS.get_ticks_msec()
	if linger_until > 0 and now >= linger_until:
		finish(true, "Received PONG from the invited host and queued ACK")
		return true
	if now >= deadline:
		finish(false, "Timed out (role=%s, invited_lobby=%s, joined=%s, ping=%s)" % [role, pending_lobby_id > 0, lobby_id > 0, sent_ping or received_ping])
		return true
	if lobby_id > 0 and peer_id > 0:
		if role == "guest" and not measuring and now >= next_ping_at:
			if peer_in_lobby():
				if send(PING):
					sent_ping = true
					ping_started = now
					ping_attempts += 1
			next_ping_at = now + 1000
		for _packet_index in range(8):
			var size: int = steam.getAvailableP2PPacketSize(CHANNEL)
			if size <= 0:
				break
			var packet: Dictionary = steam.readP2PPacket(min(size, 128), CHANNEL)
			if packet.empty():
				break
			if packet.get("remote_steam_id", 0) != peer_id or not peer_in_lobby():
				continue
			var data: PoolByteArray = packet.get("data", PoolByteArray())
			var prefix := str(lobby_id) + ":"
			var text := data.get_string_from_utf8()
			if not text.begins_with(prefix):
				continue
			var message := text.substr(prefix.length())
			if role == "host" and message == PING and not measuring:
				received_ping = true
				send(PONG)
			elif role == "guest" and sent_ping and not measuring and message == PONG and send(ACK):
				report_connection(now)
				measuring = true
			elif role == "host" and received_ping and message == ACK:
				measuring = true
			elif measuring:
				_receive_sample(message, now)
		if measuring and peer_in_lobby():
			_poll_samples(now)
	return finished


func _receive_sample(message: String, now: int) -> void:
	if message == DONE:
		remote_done = true
	elif message.begins_with(SAMPLE):
		var index := message.substr(SAMPLE.length())
		if index.is_valid_integer() and int(index) >= 0 and int(index) < SAMPLE_COUNT and index == str(int(index)):
			send(ECHO + index)
	elif sample_started >= 0 and message == ECHO + str(samples.size()) and now >= sample_started:
		var route: String = RouteObservation.read(steam, peer_id).route
		if route != sample_route:
			route = RouteObservation.UNKNOWN
		samples.append("%s:%dms" % [route, now - sample_started])
		sample_started = -1
		next_sample_at = now + SAMPLE_INTERVAL_MS


func _poll_samples(now: int) -> void:
	if samples.size() < SAMPLE_COUNT:
		if sample_started < 0 and now >= next_sample_at and send(SAMPLE + str(samples.size())):
			sample_started = now
			sample_route = RouteObservation.read(steam, peer_id).route
		return
	if not sent_done and (role == "host" or remote_done):
		sent_done = send(DONE)
	if sent_done and remote_done and linger_until == 0:
		if role == "host":
			finish(true, "Received PING and ACK from the invited guest")
		else:
			linger_until = now + 1500


func report_connection(now: int) -> void:
	var route: String = RouteObservation.read(steam, peer_id).route
	var elapsed := str(now - ping_started) if ping_attempts == 1 else "unknown (retried)"
	print("NetPotatoProbe: Steam path=", route, " first_exchange_ms=", elapsed)


func close() -> void:
	if lobby_id > 0:
		if peer_id > 0:
			steam.closeP2PSessionWithUser(peer_id)
		steam.leaveLobby(lobby_id)
		lobby_id = 0


func finish(success: bool, message: String) -> void:
	OS.exit_code = 0 if success else 1
	var real_client := Engine.has_singleton("Steam") and steam == Engine.get_singleton("Steam")
	var prefix := "NetPotatoProbe: " if real_client else "NetPotatoProbe: SIMULATED "
	print(prefix, "PASS: " if success else "FAIL: ", message)
	if real_client and success and peer_id > 0 and lobby_id > 0:
		print("NetPotatoProbe: exchange=", str(lobby_id).sha256_text().left(16), " role=", role,
			" relationship=", RoomEvidence.relationship_for(steam, peer_id), " rtt=[", PoolStringArray(samples).join(","), "]")
	finished = true


func wire_signal(signal_name: String, handler: String) -> bool:
	if not steam.has_signal(signal_name) or steam.connect(signal_name, self, handler) != OK:
		finish(false, "Cannot connect Steam signal %s" % signal_name)
		return false
	return true


func peer_in_lobby() -> bool:
	if lobby_id <= 0 or peer_id <= 0:
		return false
	for member_index in range(steam.getNumLobbyMembers(lobby_id)):
		if steam.getLobbyMemberByIndex(lobby_id, member_index) == peer_id:
			return true
	return false


func send(message: String) -> bool:
	return steam.sendP2PPacket(peer_id, (str(lobby_id) + ":" + message).to_utf8(), P2P_SEND_RELIABLE, CHANNEL)


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func on_lobby_created(result: int, created_lobby_id: int) -> void:
	if role != "host" or finished:
		return
	if result != STEAM_OK or created_lobby_id <= 0:
		finish(false, "Private lobby creation failed (result %d)" % result)
		return
	lobby_id = created_lobby_id
	if steam.getLobbyOwner(lobby_id) != steam.getSteamID() or steam.getLobbyMemberLimit(lobby_id) != 2:
		finish(false, "Created lobby owner or member limit did not match")
		return
	if peer_id == 0:
		finish(true, "Private two-seat lobby created; owner and member limit verified")
		return
	if not steam.inviteUserToLobby(lobby_id, peer_id):
		finish(false, "Steam refused to send the lobby invite")
		return
	print("NetPotatoProbe: Steam accepted the invite request; waiting for guest P2P traffic")


func on_lobby_invite(inviter_id: int, invited_lobby_id: int, game_id: int) -> void:
	if role != "guest" or finished or inviter_id != peer_id or (game_id & 16777215) != APP_ID:
		return
	if invited_lobby_id > 0 and pending_lobby_id == 0:
		pending_lobby_id = invited_lobby_id
		print("NetPotatoProbe: received invite from the specified host")
		steam.joinLobby(pending_lobby_id)


func on_lobby_joined(joined_lobby_id: int, _permissions: int, _locked: bool, result: int) -> void:
	if role != "guest" or finished or joined_lobby_id <= 0 or joined_lobby_id != pending_lobby_id:
		return
	if result != STEAM_OK:
		finish(false, "Joining the private lobby failed (result %d)" % result)
		return
	lobby_id = joined_lobby_id
	if steam.getLobbyOwner(lobby_id) != peer_id or steam.getLobbyMemberLimit(lobby_id) != 2:
		finish(false, "Lobby owner or member limit did not match the expected test room")
		return
	print("NetPotatoProbe: joined the specified host's private lobby")


func on_p2p_session_request(remote_id: int) -> void:
	if not finished and remote_id == peer_id and peer_in_lobby():
		if not steam.acceptP2PSessionWithUser(remote_id):
			finish(false, "Could not accept P2P session from the expected lobby member")


func on_p2p_session_connect_fail(remote_id: int, error: int) -> void:
	if not finished and remote_id == peer_id:
		finish(false, "Steam P2P connection failed (error %d)" % error)
