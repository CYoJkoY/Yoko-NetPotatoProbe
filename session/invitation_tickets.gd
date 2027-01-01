extends Reference

const RoomKey = preload("room_key.gd")
const Code = preload("invitation_code.gd")
const CHANNEL := 20
const MAX_PACKET := 2048
const MAX_TICKETS := 64
const TIMEOUT_MS := 15000

var tickets := {}
var grants := {}
var pending := {}
var queued := ""
var ready := true
var retry_at := 0
var deadline := 0
var prune_at := 0


func create(session: Node, seconds: int, uses: int, recipient: int = 0) -> String:
	if session.lan != null or not session.is_room_owner() or seconds < 60 or seconds > Code.VALIDITY_SECONDS or uses < 1 or uses > 7:
		return ""
	prune(OS.get_unix_time())
	if tickets.size() >= MAX_TICKETS:
		return ""
	var secret := RoomKey.generate()
	var expires := OS.get_unix_time() + seconds
	tickets[secret] = {"expires": expires, "uses": uses, "peers": [], "recipient": recipient, "room": session.lobby_id}
	if recipient > 0:
		grants[recipient] = secret
	return Code._encode({"t": Code.STEAM, "r": str(session.lobby_id), "o": str(session.local_player_id()), "k": secret, "e": expires, "x": 1})


func prune(now: int) -> void:
	for secret in tickets.keys():
		if tickets[secret].expires <= now:
			tickets.erase(secret)
	for peer in grants.keys():
		if not tickets.has(grants[peer]):
			grants.erase(peer)


func accept(secret: String, room: int, peer: int, now: int, record := true) -> bool:
	if not tickets.has(secret):
		return false
	var ticket: Dictionary = tickets[secret]
	if ticket.room != room or ticket.expires <= now or (ticket.recipient != 0 and ticket.recipient != peer):
		return false
	if peer in ticket.peers:
		return true
	if ticket.peers.size() >= ticket.uses:
		return false
	if record:
		ticket.peers.append(peer)
	return true


func start(session: Node, invitation: Dictionary) -> bool:
	if not session._idle_session() or not pending.empty() or invitation.owner == session.local_player_id():
		return false
	pending = invitation.duplicate(true)
	pending["nonce"] = RoomKey.generate()
	deadline = OS.get_ticks_msec() + TIMEOUT_MS
	retry_at = 0
	return true


func poll(session: Node, now: int) -> void:
	if not ready:
		return
	if now >= prune_at:
		prune_at = now + 1000
		prune(OS.get_unix_time())
		if not tickets.empty() and not session.is_room_owner():
			tickets.clear()
			grants.clear()
	if not queued.empty():
		var value := queued
		queued = ""
		var reason: String = session.join_invitation_code(value)
		if not reason.empty():
			session.report_invitation_error(reason)
	if not pending.empty():
		if now >= deadline:
			pending.clear()
			session.report_invitation_error("NETP_INVITE_EXPIRED")
		elif now >= retry_at:
			retry_at = now + 1000
			_send(session, pending.owner, {"type": "invite_request", "room": str(pending.room), "token": pending.secret, "nonce": pending.nonce})
	if tickets.empty() and pending.empty():
		return
	for _index in range(8):
		var size: int = session.steam.getAvailableP2PPacketSize(CHANNEL)
		if size <= 0:
			break
		var packet: Dictionary = session.steam.readP2PPacket(min(size, MAX_PACKET), CHANNEL)
		if packet.empty():
			break
		if size > MAX_PACKET:
			continue
		var parsed := JSON.parse(packet.get("data", PoolByteArray()).get_string_from_utf8())
		if parsed.error == OK and parsed.result is Dictionary:
			receive(session, int(packet.get("remote_steam_id", 0)), parsed.result)


func receive(session: Node, peer: int, message: Dictionary) -> void:
	var room = message.get("room")
	if not room is String or not room.is_valid_integer() or room != str(int(room)):
		return
	if peer <= 0 or session._blocked(peer):
		return
	if message.get("type") == "invite_request" and session.is_room_owner() and session.live == null and session.checkpoints == null:
		var token = message.get("token", "")
		var nonce = message.get("nonce", "")
		if not token is String or not RoomKey.valid(nonce) or session._room_members().size() >= session.MAX_PLAYERS or int(room) != session.lobby_id:
			return
		if token.empty():
			token = grants.get(peer, "")
		var now := OS.get_unix_time()
		if int(room) != session.lobby_id or not accept(token, session.lobby_id, peer, now, false):
			return
		if not session.steam.inviteUserToLobby(session.lobby_id, peer):
			return
		if _send(session, peer, {"type": "invite_granted", "room": str(session.lobby_id), "nonce": nonce, "key": session.owner_key()}):
			accept(token, session.lobby_id, peer, now)
	elif message.get("type") == "invite_granted" and not pending.empty():
		if peer != pending.owner or message.get("room") != str(pending.room) or message.get("nonce") != pending.nonce or not RoomKey.valid(message.get("key")):
			return
		var invitation := pending.duplicate(true)
		pending.clear()
		var reason: String = session.join_invitation_code(Code.steam(invitation.room, invitation.owner, message.key))
		if not reason.empty():
			session.report_invitation_error(reason)


func _send(session: Node, peer: int, message: Dictionary) -> bool:
	return session.steam.sendP2PPacket(peer, JSON.print(message).to_utf8(), session.P2P_SEND_RELIABLE, CHANNEL)


func clear() -> void:
	tickets.clear()
	grants.clear()
	pending.clear()
	queued = ""
	prune_at = 0
