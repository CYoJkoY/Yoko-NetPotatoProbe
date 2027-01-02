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
var native_room := 0
var native_joining := false


func queue_native(session: Node, room: int) -> bool:
	if room <= 0:
		return false
	if native_room == room:
		return true
	if not session._idle_session():
		return false
	native_room = room
	session.emit_signal("steam_invitation_received")
	return true


func begin_member_grant(session: Node, room: int, owner: int, now: int) -> void:
	if owner <= 0 or owner == session.local_player_id():
		session.steam.leaveLobby(room)
		session.report_invitation_error("NETP_ERR_ROOM_IDENTITY")
		return
	native_room = room
	native_joining = true
	pending = {"room": room, "owner": owner, "secret": "", "nonce": RoomKey.generate(), "joined": true}
	deadline = now + TIMEOUT_MS
	retry_at = 0


func leave_native(session: Node) -> void:
	if native_room > 0 and pending.get("joined", false):
		session.steam.leaveLobby(native_room)
	native_room = 0
	native_joining = false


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
	if native_room > 0 and not native_joining:
		native_joining = true
		deadline = now + TIMEOUT_MS
		session.pending_lobby_id = native_room
		session.steam.joinLobby(native_room)
	if native_room > 0 and now >= deadline:
		session.leave_room()
		session.report_invitation_error("NETP_INVITE_EXPIRED")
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
	if tickets.empty() and pending.empty() and not session.is_room_owner():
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
		var member: bool = session._is_lobby_member(peer)
		if not token is String or not RoomKey.valid(nonce) or (not member and session._room_members().size() >= session.MAX_PLAYERS) or int(room) != session.lobby_id:
			return
		var admitted_member: bool = token.empty() and member
		if token.empty():
			token = grants.get(peer, "")
		var now := OS.get_unix_time()
		if not admitted_member and not accept(token, session.lobby_id, peer, now, false):
			return
		if not member and not session.steam.inviteUserToLobby(session.lobby_id, peer):
			return
		if _send(session, peer, {"type": "invite_granted", "room": str(session.lobby_id), "nonce": nonce, "key": session.owner_key()}):
			accept(token, session.lobby_id, peer, now)
	elif message.get("type") == "invite_granted" and not pending.empty():
		if peer != pending.owner or message.get("room") != str(pending.room) or message.get("nonce") != pending.nonce or not RoomKey.valid(message.get("key")):
			return
		var invitation := pending.duplicate(true)
		pending.clear()
		if invitation.get("joined", false):
			native_room = 0
			native_joining = false
			session.pending_lobby_id = invitation.room
			session.invited_by = invitation.owner
			session._room_key = message.key
			session.on_lobby_joined(invitation.room, 0, false, 1)
			return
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
	native_room = 0
	native_joining = false
