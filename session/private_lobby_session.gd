extends Node

const I18n = preload("../translations/catalog.gd")

signal room_created(lobby_id)
signal room_joined(lobby_id)
signal peer_compatibility_changed(peer_id, accepted, reasons)
signal session_error(message)
signal mod_state_received(channel, data)
signal native_run_requested
signal steam_invitation_received
signal native_rules_changed
signal native_authority_lost

const APP_ID := 1942280
const LOBBY_TYPE_PRIVATE := 0
const MAX_PLAYERS := 8
const NativeRunRules = preload("../run/native_run_rules.gd")
var native_rules: Reference
var native_handover_pending := false
const P2P_SEND_UNRELIABLE_NO_DELAY := 1
const P2P_SEND_RELIABLE := 2
const P2P_CHANNEL := 19
const P2P_UNRELIABLE_LIMIT := 1200
const P2P_PACKET_LIMIT := 262144
const NETWORK_TICK_MS := 20
const ReceiveBudget = preload("receive_budget.gd")
const MAX_STEAM_PACKETS_PER_TICK := 64
const MAX_LAN_PACKETS_PER_TICK := 128
const CompatibilityHandshake = preload("compatibility_handshake.gd")
const CompatibilityManifest = preload("compatibility_manifest.gd")
const RoomKey = preload("room_key.gd")
const InvitationCode = preload("invitation_code.gd")
const InvitationTickets = preload("invitation_tickets.gd")
const InvitationLaunch = preload("invitation_launch.gd")
const OPTIONAL_INVITE_SIGNALS := ["lobby_join_requested", "join_game_requested", "new_launch_url_parameters"]
var invitations := InvitationTickets.new()
const LanJoin = preload("lan_join.gd")
const LinkProbe = preload("link_probe.gd")
const LobbyPresence = preload("lobby_presence.gd")
var lobby_presence := LobbyPresence.new()
const RouteObservation = preload("route_observation.gd")
const PracticeRoute = preload("practice_route.gd")
const LanTransport = preload("lan_transport.gd")
const LanDiscovery = preload("lan_discovery.gd")
const NativeLanRecovery = preload("native_lan_recovery.gd")
var _native_lan_recovery: Reference
const BattleBackend = preload("battle_backend.gd")
const NativeMotionCodec = preload("../run/native_motion_codec.gd")
const NativeMotionInterest = preload("../run/native_motion_interest.gd")
const MotionDelivery = preload("motion_delivery.gd")
var _motion_delivery := MotionDelivery.new()
const CheckpointExchange = preload("../run/checkpoint_exchange.gd")
const RosterRecovery = preload("../run/roster_recovery.gd")
const LiveWave = preload("../run/live_wave.gd")
const PracticeRecovery = preload("../run/practice_recovery.gd")
const OFFER_RETRY_MS := 3000
const PREFLIGHT_MS := 10000
const STAMP_KEY := "netpotato_compat_v1"
const STEAM_SIGNALS := ["lobby_created", "lobby_joined", "lobby_invite", "lobby_data_update", "p2p_session_request", "p2p_session_connect_fail"]
const STEAM_METHODS := [
	"requestLobbyData",
	"createLobby", "inviteUserToLobby", "joinLobby", "getSteamID", "getLobbyOwner", "setLobbyOwner",
	"setLobbyType", "getLobbyData", "setLobbyData", "getLobbyMemberLimit", "getNumLobbyMembers",
	"getLobbyMemberByIndex", "leaveLobby", "getAvailableP2PPacketSize", "readP2PPacket",
	"sendP2PPacket", "acceptP2PSessionWithUser", "closeP2PChannelWithUser",
]
const CREATOR_KEY := "netpotato_creator_v1"
const BLOCK_PREFIX := "netpotato_removed_"
const ShopBarrier = preload("../run/shop_barrier.gd")
const NativeEnemyStream = preload("../run/native_enemy_stream.gd")
const FinishDelivery = preload("../run/finish_delivery.gd")
const NativePlayerStream = preload("../run/native_player_stream.gd")
const LinkRouter = preload("link/link_router.gd")

var steam: Object
var lan: Reference
var _lan_join := LanJoin.new()
var native_launch := {}
const NativeBallot = preload("native_ballot.gd")
var native_ballots := NativeBallot.create()
var local_manifest := {}
var lobby_id := 0
var pending_lobby_id := 0
var checking_lobby_id := 0
var check_deadline := 0
var invited_by := 0
var peer_states := {}
var _compatible_cache := []
var _compatible_probes := {}
var _direct_packets := []
var _compatible_dirty := true
var _member_scope := false
var _member_room := -1
var _member_cache := []
var _member_index := {}
var membership_builds := 0
var compatible_builds := 0
var _room_prefix_lobby_id := -1
var _prefix_text := ""
var _prefix_bytes := PoolByteArray()
var initialized := false
var creating := false
var cancelling := false
var creator_id := 0
var next_owner_attempt := 0
var next_refresh := 0
var checkpoints: Reference
var native_source: Reference
var roster_recovery: Reference
var live: Reference
var recovery: Reference
var shop_barrier: Reference
var practice_folder := "user://Yoko-NetPotatoProbe/practice"
var _description := ""
var _next_reattach := 0
var _room_key := ""
var _next_network_tick := 0
var _receive_budget := ReceiveBudget.new(MAX_STEAM_PACKETS_PER_TICK)
var _network_ticks := 0
var _network_skipped := 0
var _network_max_us := 0
var _route_target := ""
var _practice_route: Reference
var _attempted_run := ""
var _battle_backend: Reference
var _managed_requested := BattleBackend.requested()
var _backend_epoch := -1
var _discovery := LanDiscovery.new()
var _expected_lan_owner := 0
var _motion_interest := NativeMotionInterest.new()
var _finish_delivery := FinishDelivery.new()
var _links: Reference
var _direct_enabled := false
var _links_room := 0
var _retry_links_at := 0
var link_error := ""
var mod_state := CompatibilityManifest.ModState.new()
var _route_preference := "auto"
var block_list := preload("steam_block_list.gd").new()


# azskills-layout
# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _process(_delta: float) -> void:
	_pump_network()


func _pump_network() -> void:
	var now := OS.get_ticks_msec()
	if not _network_due(now):
		return
	var started := OS.get_ticks_usec()
	poll()
	_network_max_us = int(max(_network_max_us, OS.get_ticks_usec() - started))


func _network_due(now: int) -> bool:
	if now < _next_network_tick:
		return false
	if _next_network_tick <= 0:
		_next_network_tick = now + NETWORK_TICK_MS
	else:
		var skipped := int((now - _next_network_tick) / NETWORK_TICK_MS)
		_network_skipped += skipped
		_next_network_tick += (skipped + 1) * NETWORK_TICK_MS
	_network_ticks += 1
	return true


func network_stats() -> Dictionary:
	var result := {"ticks": _network_ticks, "skipped_ticks": _network_skipped,
		"max_pump_us": _network_max_us, "receive": _receive_budget.snapshot()}
	if lan != null:
		result["lan_receive"] = lan.receive_stats()
	if _battle_backend != null:
		result["worker"] = _battle_backend.stats()
	result["motion_delivery"] = _motion_delivery.stats()
	result["mod_state_send"] = mod_state.stats()
	result["membership_builds"] = membership_builds
	return result


func _exit_tree() -> void:
	shutdown()


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func poll(now: int = -1) -> void:
	_member_room = -1
	_member_scope = true
	_poll_session(now)
	_member_scope = false


func _poll_session(now: int) -> void:
	if not initialized or (lan != null and lan.socket == null and not _discovery.searching and not _lan_join.active):
		return
	var realtime := now < 0
	if realtime:
		now = OS.get_ticks_msec()
	if _native_lan_recovery != null and now >= _native_lan_recovery.deadline:
		leave_room()
		emit_signal("session_error", "NETP_ERR_MIGRATION")
		return
	if lan == null:
		invitations.poll(self, now)
	if lan != null:
		if _lan_join.active:
			var found := _discovery.poll(_room_key, now)
			if not found.empty():
				_lan_join.add_address(found)
			var connected := _lan_join.poll(now)
			if connected != null:
				lan = connected
				_discovery.close()
			elif not _lan_join.error.empty():
				var reason: String = _lan_join.error
				_lan_join.error = ""
				leave_room()
				emit_signal("session_error", reason)
				return
			else:
				return
		if _discovery.socket != null:
			var address := _discovery.poll(_room_key, now)
			if not _discovery.error.empty():
				if _retry_native_lan_discovery(now):
					return
				lan.error = _discovery.error
			elif not address.empty():
				_discovery.close()
				if not lan.open(address, lan.local_id, _room_key, local_manifest):
					lan.error = "NETP_ERR_LAN_CONNECTION"
		lan.poll(now)
		if lan.error == "NETP_ERR_LAN_DISCONNECTED" and _begin_native_lan_recovery(now):
			return
		if not lan.succession.empty():
			_resume_lan_lobby(now)
			return
		if _expected_lan_owner > 0 and lan.owner > 0 and lan.owner != _expected_lan_owner:
			lan.error = "NETP_ERR_ROOM_IDENTITY"
		if not lan.error.empty():
			if lan.error in ["NETP_ERR_LAN_CONNECTION", "NETP_ERR_LAN_DISCONNECTED"] and _retry_native_lan_discovery(now):
				return
			var reason: String = lan.error
			leave_room()
			emit_signal("session_error", reason)
			return
		if lobby_id == 0 and lan.local_id in lan.members:
			_expected_lan_owner = 0
			lobby_id = lan.room
			creator_id = lan.owner
		if lobby_id > 0:
			for peer_id in peer_states.keys():
				if not peer_id in lan.members:
					_forget_peer(peer_id)
	if checking_lobby_id > 0 and now >= check_deadline:
		_fail_preflight("NETP_ERR_VERIFY_TIMEOUT")
	if lobby_id <= 0:
		return
	if now >= next_refresh:
		next_refresh = now + 250
		_refresh_members(now)
	_read_packets(now, realtime)
	lobby_presence.poll(self, now)
	if _native_lan_recovery != null and _native_lan_recovery.ready(self):
		_native_lan_recovery = null
	if not _finish_delivery.pending.empty():
		_finish_delivery.poll(self, now)
	mod_state.flush(self, now)
	if _direct_enabled and lan == null and not compatible_peers().empty():
		_ensure_links(now)
	if _links != null and _links.active():
		var allowed := compatible_peers()
		for peer_id in allowed:
			_links.attach(peer_id, now)
		_links.poll_into(now, allowed, _compatible_probes, _direct_packets)
		for packet in _direct_packets:
			var sender: int = packet.get("peer_id", 0)
			if not _is_lobby_member(sender) or _blocked(sender):
				continue
			var direct := _packet_message(sender, packet.get("data", PoolByteArray()))
			if _is_motion(direct):
				var received_at := OS.get_ticks_msec() if realtime else -1
				_handle_message(sender, direct, received_at if realtime else now, received_at, packet.probe)
		_direct_packets.clear()
	if checkpoints != null and checkpoints.enemy_stream != null:
		_poll_enemies(now)
	elif live == null and _battle_backend != null:
		_close_backend()
	_motion_delivery.pump(self, _room_prefix_bytes(), now)
	if shop_barrier != null and can_sync_shop():
		shop_barrier.poll(self, now)
	if native_rules != null and shop_barrier != null and native_rules.wave == native_rules.final_wave - 1 and local_player_id() == native_rules_authority():
		if native_rules.advance(checkpoints.peers + [local_player_id()], now, room_owner_id()):
			_publish_run_rules()
	var broadcast := false
	if live != null:
		var accepted := compatible_peers()
		if not _route_target.empty() and lan == null:
			_poll_practice_route(accepted, now)
		var payload: String = live.step(now, accepted)
		broadcast = _send_practice(accepted, payload, now)
		if broadcast and recovery == null and live.team == live.present and accepted.size() + 1 == live.team.size():
			_prepare_recovery()
	if recovery != null:
		recovery.poll(self, now, broadcast)
	for peer_id in compatible_peers():
		var probe: Reference = peer_states[peer_id].probe
		if probe.due(now):
			probe.observe_route("lan" if lan != null else RouteObservation.read(steam, peer_id).route)
			send_payload(peer_id, probe.next_ping(OS.get_ticks_msec() if realtime else now))


func _send_practice(accepted: Array, payload: String, now: int) -> bool:
	var host: bool = live.player == live.host
	var running: bool = live.phase == "running" and not live.stalled(now)
	var saving: bool = host and running and recovery != null and not payload.empty() and recovery.needs_snapshot(live)
	var motion: bool = running and not saving and (not host or not live.keyframe)
	var managed: bool = _managed_requested and host and running and _practice_route == null and live.host in live.present
	if _battle_backend != null and (not managed or _backend_epoch != live.epoch):
		_close_backend()
	var bytes := PoolByteArray()
	var current := not payload.empty()
	if managed:
		_open_backend(live.epoch)
		bytes = _battle_backend.poll(not payload.empty())
		if not payload.empty():
			var raw := _pack_payload(payload)
			if saving or not motion or not _battle_backend.submit(raw):
				bytes = raw
			else:
				current = false
	elif not payload.empty():
		bytes = _pack_payload(payload)
	if bytes.empty():
		return false
	var delivery := P2P_SEND_UNRELIABLE_NO_DELAY if motion else P2P_SEND_RELIABLE
	var broadcast := host and current
	for peer_id in accepted:
		if str(peer_id) in live.present and (host or str(peer_id) == live.host):
			var probe := _motion_probe(peer_id)
			if motion and _practice_route != null and _practice_route.selected and _practice_route.peer == peer_id and bytes.size() <= PracticeRoute.MAX_BYTES:
				probe = _practice_route.probe
			if motion and host and not saving and not probe.allow_motion(now):
				broadcast = false
				continue
			var sent: bool = motion and _practice_route != null and _practice_route.send(peer_id, payload)
			if not sent:
				sent = _send_bytes(peer_id, bytes, delivery)
			if motion and host:
				probe.motion_result(sent, now)
			if not sent:
				broadcast = false
	return broadcast


func _close_practice_route() -> void:
	if _practice_route != null:
		_practice_route.transport.close()
		_practice_route = null


func _poll_practice_route(accepted: Array, now: int) -> void:
	if _practice_route == null and _attempted_run == live.run_id:
		return
	if live.team.size() != 2 or accepted.size() != 1 or not str(accepted[0]) in live.team or not _roster_matches(accepted) or _blocked(accepted[0]):
		_close_practice_route()
		return
	if _practice_route != null and (_practice_route.owner != room_owner_id() or _practice_route.peer != accepted[0] or _attempted_run != live.run_id):
		_close_practice_route()
	if _practice_route == null and _attempted_run != live.run_id:
		_attempted_run = live.run_id
		var candidate := PracticeRoute.new()
		if candidate.open(self, _route_target, accepted[0]):
			_practice_route = candidate
	if _practice_route != null and not _practice_route.poll(self, now):
		_close_practice_route()


func initialize_for_game(steam_binding: Object, platform_user: String, compatibility_manifest: Dictionary) -> bool:
	if not platform_user.is_valid_integer() or int(platform_user) <= 0:
		emit_signal("session_error", "NETP_STEAM_LOGIN")
		return false
	if not steam_binding.has_method("loggedOn") or not steam_binding.loggedOn():
		emit_signal("session_error", "NETP_STEAM_LOGIN")
		return false
	if not steam_binding.has_method("getSteamID") or str(steam_binding.getSteamID()) != platform_user:
		emit_signal("session_error", "NETP_ERR_ROOM_IDENTITY")
		return false
	if not initialize(steam_binding, compatibility_manifest):
		return false
	_direct_enabled = true
	return true


func initialize(steam_binding: Object, compatibility_manifest: Dictionary) -> bool:
	if initialized:
		return false
	steam = steam_binding
	local_manifest = compatibility_manifest.duplicate(true)
	for method_name in STEAM_METHODS:
		if not steam.has_method(method_name):
			emit_signal("session_error", I18n.message("NETP_ERR_STEAM_API", [method_name]))
			return false
	for signal_name in STEAM_SIGNALS:
		if not steam.has_signal(signal_name):
			emit_signal("session_error", I18n.message("NETP_ERR_STEAM_API", [signal_name]))
			return false
	for signal_name in STEAM_SIGNALS:
		var handler = "on_%s" % signal_name
		if steam.connect(signal_name, self, handler) != OK:
			emit_signal("session_error", I18n.message("NETP_ERR_STEAM_API", [signal_name]))
			_disconnect_steam_signals()
			return false
	for signal_name in OPTIONAL_INVITE_SIGNALS:
		if steam.has_signal(signal_name) and not steam.is_connected(signal_name, self, "on_" + signal_name):
			steam.connect(signal_name, self, "on_" + signal_name)
	block_list.select_account(local_player_id())
	initialized = true
	var launch_code := InvitationLaunch.from_arguments(Array(OS.get_cmdline_args()))
	if not launch_code.empty():
		queue_steam_invitation(launch_code)
	else:
		invitations.queue_native(self, InvitationLaunch.lobby_from_arguments(Array(OS.get_cmdline_args())))
	on_new_launch_url_parameters()
	return true


func initialize_lan(compatibility_manifest: Dictionary, player_id := 0) -> bool:
	if initialized:
		return false
	lan = LanTransport.new()
	local_manifest = compatibility_manifest.duplicate(true)
	lan.local_id = player_id if player_id > 0 else LanTransport.installation_id()
	initialized = true
	return true


func create_private_room() -> bool:
	if not _idle_session() or CompatibilityManifest.lobby_stamp(local_manifest).empty():
		return false
	if lan != null:
		_room_key = RoomKey.generate()
		if not lan.open("", lan.local_id, _room_key, local_manifest):
			_room_key = ""
			return false
		lobby_id = lan.room
		creator_id = lan.local_id
		return true
	creating = true
	steam.createLobby(LOBBY_TYPE_PRIVATE, MAX_PLAYERS)
	return true


func join_lan(address: String, secret: String) -> bool:
	if lan == null or not _idle_session() or not RoomKey.valid(secret) or not LanTransport.private_address(address):
		return false
	_room_key = secret
	if not lan.open(address, lan.local_id, secret, local_manifest):
		_room_key = ""
		return false
	return true


func _idle_session(ignore_invitation := false) -> bool:
	return initialized and lobby_id == 0 and not creating and not cancelling and checking_lobby_id == 0 and invited_by == 0 and pending_lobby_id == 0 and not _discovery.searching and not _lan_join.active and (lan == null or lan.socket == null) and (ignore_invitation or (invitations.pending.empty() and invitations.queued.empty() and invitations.native_room == 0))


func update_manifest(manifest: Dictionary) -> bool:
	if not _idle_session(true):
		return false
	local_manifest = manifest.duplicate(true)
	invitations.ready = true
	return true


func room_status(only_peer_id: int = -1) -> Dictionary:
	var status := {"phase": "idle", "owner": false, "local_id": local_player_id(), "members": []}
	if cancelling:
		status.phase = "cancelling"
	elif not invitations.pending.empty() or not invitations.queued.empty():
		status.phase = "checking"
	elif creating:
		status.phase = "creating"
	elif pending_lobby_id > 0:
		status.phase = "joining"
	elif checking_lobby_id > 0:
		status.phase = "checking"
	elif invited_by > 0:
		status.phase = "waiting"
	elif _discovery.searching or _lan_join.active:
		status.phase = "discovering"
	elif lan != null and lan.socket != null and lobby_id == 0:
		status.phase = "joining"
	elif lobby_id > 0:
		status.phase = "lobby"
		var owner_id: int = room_owner_id()
		status.owner = owner_id == status.local_id
		var peers := []
		if only_peer_id < 0:
			peers = peer_states.keys()
			peers.sort()
		elif only_peer_id != status.local_id and peer_states.has(only_peer_id):
			peers.append(only_peer_id)
		else:
			return status
		var accepted := compatible_peers()
		for peer_id in peers:
			var route_state := {"route": "lan", "source": "private LAN", "active": true, "proven": true} if lan != null and peer_id in accepted else (RouteObservation.read(steam, peer_id) if peer_id in accepted else {"route": "unknown", "source": "unverified", "active": false, "proven": false})
			var probe: Reference = peer_states[peer_id].probe
			probe.observe_route(route_state.route)
			if _practice_route != null and _practice_route.selected and _practice_route.peer == peer_id:
				probe = _practice_route.probe
				route_state = {"route": "lan", "source": "practice LAN", "proven": true}
			var link_state := {"selected": "lan" if lan != null else "steam", "links": [{"mode": "steam", "ready": peer_id in accepted, "rtt_ms": probe.rtt_ms, "timeout": probe.timeout}] if lan == null else []}
			if _links != null and _links.active():
				link_state = _links.status(peer_id, peer_states[peer_id].probe, OS.get_ticks_msec())
				if link_state.get("selected", "steam") != "steam":
					var direct_probe = _links.probe_for(peer_id)
					if direct_probe != null:
						probe = direct_probe
						route_state = {"route": link_state.selected, "source": "UDP", "proven": true}
			status.members.append({"id": peer_id, "owner": peer_id == owner_id, "ready": peer_id in accepted,
				"player_ready": lobby_presence.ready(peer_id), "offline": lobby_presence.seats.get(peer_id, {}).get("offline_since", -1) >= 0,
				"route": route_state.route, "route_source": route_state.source, "route_proven": route_state.proven,
				"rtt_ms": probe.rtt_ms, "timeout": probe.timeout, "quality": probe.quality(),
				"path": link_state.get("selected", "steam"), "preference": link_state.get("preference", "auto"),
				"fallback": link_state.get("fallback", false), "links": link_state.get("links", [])})
		if only_peer_id < 0:
			for peer_id in lobby_presence.seats:
				if peer_id == status.local_id or peer_id in peers:
					continue
				status.members.append({"id": peer_id, "owner": peer_id == owner_id, "ready": false, "player_ready": false, "offline": true, "rtt_ms": -1, "timeout": true, "quality": {}, "route": "unknown", "links": [], "fallback": false})
	return status


func set_lobby_ready(value: bool, peer_id: int = 0) -> bool:
	if lobby_id <= 0:
		return false
	if peer_id == 0:
		peer_id = local_player_id()
	if is_room_owner():
		return lobby_presence.set_ready(self, peer_id, value)
	if peer_id != local_player_id() or not native_launch.empty() or checkpoints != null or live != null:
		return false
	return send_payload(room_owner_id(), JSON.print({"type": LobbyPresence.REQUEST, "ready": value}))


func can_start_lobby() -> bool:
	return lobby_presence.all_ready(self)


func local_player_id() -> int:
	return lan.local_id if lan != null else steam.getSteamID()


func room_owner_id() -> int:
	return lan.owner if lan != null else steam.getLobbyOwner(lobby_id)


func _room_data(key: String) -> String:
	return lan.description if lan != null and key == LiveWave.KEY else steam.getLobbyData(lobby_id, key)


func _set_room_data(key: String, value: String) -> bool:
	if lan != null and key == LiveWave.KEY:
		return lan.set_wave(value)
	return steam.setLobbyData(lobby_id, key, value)


func _room_members() -> Array:
	if lan != null:
		return lan.members.duplicate()
	if _member_scope and _member_room == lobby_id:
		return _member_cache
	var result := []
	for index in range(steam.getNumLobbyMembers(lobby_id)):
		result.append(steam.getLobbyMemberByIndex(lobby_id, index))
	membership_builds += 1
	if _member_scope:
		_member_room = lobby_id
		_member_cache = result
		_member_index.clear()
		for peer in result:
			_member_index[peer] = true
	return result


func diagnostic_status(status: Dictionary) -> String:
	var links := PoolStringArray()
	for member in status.members:
		if not member.ready:
			links.append("unverified")
		elif member.timeout:
			links.append("timeout")
		else:
			links.append(member.route + (":pong" if member.rtt_ms >= 0 else ":pending"))
	var report := "phase=%s owner=%s peers=[%s]" % [status.phase, status.owner, links.join(",")]
	if live != null:
		report += " wave=%s epoch=%d host=%s present=%d" % [live.phase, live.epoch, live.player == live.host, live.present.size()]
	if recovery != null and not recovery.notice.empty():
		report += " checkpoint=" + recovery.notice
	return report


func owner_key() -> String:
	return _room_key if is_room_owner() else ""


func can_rotate_invitation() -> bool:
	return is_room_owner() and live == null and checkpoints == null and not is_resuming() and _room_members() == [local_player_id()] and peer_states.empty()


func rotate_invitation() -> bool:
	if not can_rotate_invitation():
		return false
	var replacement := RoomKey.generate()
	if not RoomKey.valid(replacement):
		return false
	if lan != null:
		if not lan.rotate_key(replacement):
			return false
	elif not steam.setLobbyData(lobby_id, RoomKey.METADATA, RoomKey.stamp(replacement, lobby_id)):
		return false
	_room_key = replacement
	invitations.clear()
	_close_links()
	return true


func invitation_code() -> String:
	if not is_room_owner() or _room_key.empty():
		return ""
	if lan != null:
		var addresses := []
		for address in IP.get_local_addresses():
			if InvitationCode._valid_address(address):
				addresses.append(address)
		if _discovery.socket == null and not _discovery.open(_room_key, false, OS.get_ticks_msec()) and addresses.empty():
			return ""
		return InvitationCode.local(_room_key, addresses)
	return InvitationCode.steam(lobby_id, local_player_id(), _room_key)


func join_invitation_code(value: String) -> String:
	var invitation := InvitationCode.decode(value.strip_edges())
	if invitation.empty():
		return "NETP_CODE_INVALID"
	if invitation.transport == InvitationCode.LAN:
		if lan == null:
			return "NETP_ERR_MODE_LAN"
		if invitation.address.empty():
			if not _idle_session() or CompatibilityManifest.lobby_stamp(local_manifest).empty():
				return "NETP_ERR_DISCOVERY"
			var now := OS.get_ticks_msec()
			var discovering := _discovery.open(invitation.secret, true, now)
			var addresses: Array = invitation.get("addresses", [])
			if not discovering and addresses.empty():
				return "NETP_ERR_DISCOVERY"
			_room_key = invitation.secret
			_lan_join.open(addresses, lan.local_id, _room_key, local_manifest, now)
			return ""
		return "" if join_lan(invitation.address, invitation.secret) else "NETP_ERR_LAN_CONNECTION"
	if lan != null:
		return "NETP_ERR_MODE_STEAM"
	if not _idle_session() or invitation.owner == local_player_id():
		return "NETP_ERR_JOIN"
	if invitation.get("ticket", false):
		return "" if invitations.start(self, invitation) else "NETP_ERR_JOIN"
	_room_key = invitation.secret
	invited_by = invitation.owner
	checking_lobby_id = invitation.room
	check_deadline = OS.get_ticks_msec() + PREFLIGHT_MS
	if not steam.requestLobbyData(invitation.room):
		_fail_preflight("NETP_ERR_ROOM_READ")
		return "NETP_ERR_ROOM_READ"
	return ""


func wait_for_invite(owner_id: int, secret: String) -> bool:
	if lan != null or not _idle_session() or owner_id <= 0 or owner_id == local_player_id() or not RoomKey.valid(secret):
		return false
	_room_key = secret
	invited_by = owner_id
	return true


func invite_player(peer_id: int) -> bool:
	if lan != null or not is_room_owner() or peer_id <= 0 or peer_id == local_player_id() or _blocked(peer_id):
		return false
	if live != null and not str(peer_id) in live.team:
		return false
	return steam.inviteUserToLobby(lobby_id, peer_id)


func open_friend_invites() -> bool:
	if lan != null or not is_room_owner() or not steam.has_method("activateGameOverlayInviteDialog"):
		return false
	if steam.has_method("isOverlayEnabled") and not steam.isOverlayEnabled():
		return false
	steam.activateGameOverlayInviteDialog(lobby_id)
	return true


func create_invitation(seconds: int, uses: int) -> String:
	return invitations.create(self, seconds, uses)


func report_invitation_error(reason: String) -> void:
	emit_signal("session_error", reason)


func invite_friends(peers: Array) -> int:
	if lan != null or not is_room_owner() or peers.empty() or peers.size() > 7 or not steam.has_method("inviteUserToGame") or not steam.has_method("getFriendRelationship"):
		return 0
	var sent := 0
	var seen := {}
	for peer in peers:
		if not peer is int or peer <= 0 or seen.has(peer) or peer == local_player_id() or _blocked(peer) or _is_lobby_member(peer) or steam.getFriendRelationship(peer) != 3:
			continue
		seen[peer] = true
		var previous: String = invitations.grants.get(peer, "")
		var code := invitations.create(self, 900, 1, peer)
		if code.empty():
			continue
		var launch := InvitationLaunch.command_line(code)
		if not launch.empty() and steam.inviteUserToGame(peer, launch):
			sent += 1
		else:
			invitations.tickets.erase(invitations.grants.get(peer, ""))
			invitations.grants.erase(peer)
			if invitations.tickets.has(previous):
				invitations.grants[peer] = previous
	return sent


func on_join_game_requested(_peer_id: int, connect_string: String) -> void:
	var code := InvitationLaunch.from_command_line(connect_string)
	if not code.empty():
		queue_steam_invitation(code)


func on_new_launch_url_parameters() -> void:
	if steam == null or not steam.has_method("getLaunchCommandLine"):
		return
	var value = steam.getLaunchCommandLine()
	if value is String:
		var code := InvitationLaunch.from_command_line(value)
		if not code.empty():
			queue_steam_invitation(code)
		else:
			invitations.queue_native(self, InvitationLaunch.lobby_from_command_line(value))


func queue_steam_invitation(value: String) -> bool:
	var invitation := InvitationCode.decode(value)
	if invitation.get("transport", "") == InvitationCode.STEAM and not invitations.pending.empty():
		return invitation.owner == invitations.pending.owner and invitation.room == invitations.pending.room and invitation.secret == invitations.pending.secret
	if value == invitations.queued:
		return not value.empty()
	if lan != null or not _idle_session() or not invitations.pending.empty() or invitation.empty() or invitation.transport != InvitationCode.STEAM:
		return false
	invitations.queued = value
	emit_signal("steam_invitation_received")
	return true


func on_lobby_join_requested(room: int, _inviter: int) -> void:
	if lan != null:
		return
	if not invitations.pending.empty() and int(invitations.pending.room) == room:
		return
	invitations.queue_native(self, room)


func block_player(peer_id: int, nickname: String) -> bool:
	if lan != null or not is_room_owner() or not _is_lobby_member(peer_id) or peer_id == local_player_id():
		return false
	if block_list.account != local_player_id() or not block_list.change(peer_id, true, nickname):
		return false
	if not remove_player(peer_id) and peer_states.has(peer_id):
		_forget_peer(peer_id)
	return true


func unblock_player(peer_id: int) -> bool:
	return lan == null and block_list.account == local_player_id() and block_list.change(peer_id, false)


func remove_player(peer_id: int) -> bool:
	if not is_room_owner() or peer_id == local_player_id():
		return false
	if not _is_lobby_member(peer_id):
		if lobby_presence.seats.has(peer_id) and lobby_presence.seats[peer_id].offline_since >= 0:
			lobby_presence.forget(peer_id)
			return true
		return false
	if lan != null:
		if not lan.remove(peer_id):
			return false
		_forget_peer(peer_id)
		lobby_presence.forget(peer_id)
		return true
	if not steam.setLobbyData(lobby_id, BLOCK_PREFIX + str(peer_id), "1"):
		emit_signal("session_error", "NETP_KICK_FAILED")
		return false
	_forget_peer(peer_id)
	lobby_presence.forget(peer_id)
	return true


func _blocked(peer_id: int) -> bool:
	if lan != null:
		return peer_id in lan.blocked
	if block_list.contains(peer_id) and block_list.account == local_player_id() and is_room_owner():
		return true
	return steam.getLobbyData(lobby_id, BLOCK_PREFIX + str(peer_id)) == "1"


func _forget_peer(peer_id: int) -> void:
	_motion_delivery.forget(peer_id)
	mod_state.delivered.erase(peer_id)
	if _links != null:
		_links.detach(peer_id)
	if native_rules != null and checkpoints != null:
		if peer_id in checkpoints.peers:
			checkpoints.peers.erase(peer_id)
			checkpoints.invalidate_query()
			if shop_barrier != null:
				shop_barrier.roster_changed()
			if checkpoints.player_stream != null:
				checkpoints.player_stream.remove_peer(peer_id)
			if checkpoints.enemy_stream != null and checkpoints.enemy_stream.host == peer_id:
				native_handover_pending = true
				emit_signal("native_authority_lost")
	else:
		_close_practice_route()
		close_enemy_stream()
		roster_recovery = null
		checkpoints = null
		shop_barrier = null
	var interrupted := is_resuming()
	recovery = null
	peer_states.erase(peer_id)
	if _compatible_probes.has(peer_id):
		_compatible_dirty = true
	if lan == null:
		steam.closeP2PChannelWithUser(peer_id, P2P_CHANNEL)
	if interrupted:
		emit_signal("session_error", "NETP_ERR_RECOVERY_MEMBER")


func _peer_state(peer_id: int) -> Dictionary:
	if not peer_states.has(peer_id):
		peer_states[peer_id] = {"challenge": RoomKey.generate(), "next_offer": 0, "local_accepted_remote": false, "remote_accepted_local": false, "probe": LinkProbe.new()}
	return peer_states[peer_id]


func _refresh_members(now: int) -> void:
	if _blocked(local_player_id()) or not _is_lobby_member(local_player_id()):
		leave_room()
		emit_signal("session_error", "NETP_ERR_REMOVED")
		return
	for peer_id in peer_states.keys():
		if not _is_lobby_member(peer_id) or _blocked(peer_id):
			_forget_peer(peer_id)
	var enforce_blocks := lan == null and not block_list.names.empty() and block_list.account == local_player_id() and is_room_owner()
	for peer_id in _room_members():
		if peer_id <= 0 or peer_id == local_player_id():
			continue
		if enforce_blocks and block_list.contains(peer_id):
			var key := BLOCK_PREFIX + str(peer_id)
			if steam.getLobbyData(lobby_id, key) != "1":
				steam.setLobbyData(lobby_id, key, "1")
			continue
		if _blocked(peer_id):
			continue
		var state := _peer_state(peer_id)
		if now >= state.next_offer and not (state.remote_accepted_local and state.local_accepted_remote):
			state.next_offer = now + OFFER_RETRY_MS
			send_payload(peer_id, CompatibilityHandshake.create_offer(local_manifest, state.challenge, not state.local_accepted_remote))
	if lan == null and is_room_owner() and creator_id in compatible_peers() and now >= next_owner_attempt:
		next_owner_attempt = now + 3000
		if not steam.setLobbyOwner(lobby_id, creator_id):
			emit_signal("session_error", "NETP_ERR_MIGRATION")
	_refresh_wave(now)
	if lan != null and native_rules != null and checkpoints != null and checkpoints.enemy_stream != null and not native_handover_pending:
		lan.arm_recovery(checkpoints.peers + [local_player_id()])
	elif lan != null and is_room_owner() and _waiting_lan_lobby():
		lan.arm_recovery(compatible_peers() + [local_player_id()])


func is_room_owner() -> bool:
	return lobby_id > 0 and room_owner_id() == local_player_id()


## Read-only view of the peers that finished the compatibility handshake.
## The returned array is shared between callers until a handshake state changes.
func compatible_peers() -> Array:
	if _compatible_dirty:
		var result := []
		var probes := {}
		for peer_id in peer_states:
			var state: Dictionary = peer_states[peer_id]
			if state.local_accepted_remote and state.remote_accepted_local:
				result.append(peer_id)
				probes[peer_id] = state.probe
		_compatible_cache = result
		_compatible_probes = probes
		_compatible_dirty = false
		compatible_builds += 1
	return _compatible_cache


func start_practice() -> bool:
	if shop_barrier != null or (checkpoints != null and checkpoints.enemy_stream != null):
		return false
	if not is_room_owner() or live != null or is_resuming() or not _room_data(LiveWave.KEY).empty():
		return false
	var peers := compatible_peers()
	if peers.empty() or peers.size() >= MAX_PLAYERS or not _roster_matches(peers):
		return false
	var local_id := str(local_player_id())
	var team := [local_id]
	for peer_id in peers:
		team.append(str(peer_id))
	team.sort()
	return _launch_wave(Crypto.new().generate_random_bytes(32).hex_encode(), team, {})


func is_resuming() -> bool:
	return recovery != null and recovery.resuming


func _prepare_recovery() -> bool:
	if shop_barrier != null or (checkpoints != null and checkpoints.enemy_stream != null):
		return false
	if recovery != null and _roster_matches(recovery.exchange.peers):
		return true
	if is_resuming():
		return false
	var peers := compatible_peers()
	if practice_folder.empty() or peers.empty() or not _roster_matches(peers):
		return false
	if live != null and (live.team != live.present or live.team.size() != peers.size() + 1):
		return false
	var candidate := PracticeRecovery.new()
	if not candidate.configure(local_player_id(), peers, local_manifest, practice_folder):
		return false
	candidate.connect("resume_failed", self, "on_resume_failed")
	recovery = candidate
	return true


func resume_practice(now: int) -> bool:
	if not is_room_owner() or live != null or is_resuming() or not _room_data(LiveWave.KEY).empty():
		return false
	return _prepare_recovery() and recovery.begin(self, now, true)


func _launch_wave(identity: String, team: Array, restored: Dictionary) -> bool:
	if not is_room_owner() or live != null or not _room_data(LiveWave.KEY).empty():
		return false
	var local_id := str(local_player_id())
	var description := LiveWave.descriptor(identity, 1, local_id, team)
	var wave := LiveWave.new()
	if not wave.accept(description, local_id, true):
		return false
	if not restored.empty():
		if not wave.rules.valid(restored, team) or wave.rules.finished(restored):
			return false
		wave.frame = restored
	if not _set_room_data(LiveWave.KEY, description):
		return false
	live = wave
	_description = description
	live.set_present(team)
	return true


func _refresh_wave(now: int) -> void:
	if checkpoints != null and checkpoints.enemy_stream != null:
		return
	var description: String = _room_data(LiveWave.KEY)
	var local_id := str(local_player_id())
	if not description.empty() and description != _description:
		if live == null and not _roster_matches(compatible_peers()):
			return
		var wave: Reference = live if live != null else LiveWave.new()
		if wave.accept(description, local_id):
			live = wave
			_description = description
	if live == null:
		return
	var present := []
	for member in live.team:
		if _is_lobby_member(int(member)) and not _blocked(int(member)):
			present.append(member)
	live.set_present(present)
	if description != _description or present.empty():
		return
	if live.phase == "reattaching":
		var owner: int = room_owner_id()
		if owner == local_player_id():
			_advance_wave_term(local_id)
		elif owner in compatible_peers() and now >= _next_reattach:
			_next_reattach = now + 1000
			send_payload(owner, JSON.print({"type": LiveWave.PACKET, "kind": "reattach", "run": live.run_id, "epoch": live.epoch}))
		return
	if live.host in present or not is_room_owner():
		return
	var successor: String = present[0]
	if successor != local_id and not int(successor) in compatible_peers():
		return
	_advance_wave_term(successor)


func _advance_wave_term(successor: String) -> void:
	if not is_room_owner() or not successor in live.present or _room_data(LiveWave.KEY) != _description:
		return
	var next := LiveWave.descriptor(live.run_id, live.epoch + 1, successor, live.team)
	if _set_room_data(LiveWave.KEY, next) and live.accept(next, live.player):
		_description = next


func can_open_checkpoints() -> bool:
	if lobby_id <= 0 or live != null or is_resuming() or shop_barrier != null or (checkpoints != null and checkpoints.enemy_stream != null):
		return false
	var accepted := compatible_peers()
	return not accepted.empty() and accepted.size() < MAX_PLAYERS and _roster_matches(accepted)


func start_native_run() -> bool:
	if not is_room_owner() or not native_launch.empty() or not can_open_checkpoints() or not can_start_lobby():
		return false
	native_launch = {"id": RoomKey.generate(), "action": "open"}
	native_ballots = NativeBallot.create()
	if not _send_native_launch():
		cancel_native_run()
		return false
	emit_signal("native_run_requested")
	return true


func configure_native_run(zone: int, difficulty: int) -> bool:
	if not is_room_owner() or native_launch.get("action") != "open" or not NativeBallot.valid_choice("map", {"zone": zone}) or not NativeBallot.valid_choice("difficulty", {"difficulty": difficulty}):
		return false
	native_launch["action"] = "configure"
	native_launch["zone"] = zone
	native_launch["difficulty"] = difficulty
	return _send_native_launch()


func _send_native_launch() -> bool:
	var message := native_launch.duplicate()
	message["type"] = "native_run"
	var payload := JSON.print(message)
	var sent := true
	for peer_id in compatible_peers():
		if not send_payload(peer_id, payload):
			sent = false
	return sent


func _receive_native_launch(peer_id: int, message: Dictionary) -> void:
	if message.get("action") == "cancel" and is_room_owner() and peer_id in compatible_peers() and not native_launch.empty() and message.get("id") == native_launch.get("id"):
		cancel_native_run()
		return
	if peer_id != room_owner_id() or is_room_owner() or not RoomKey.valid(str(message.get("id", ""))):
		return
	var action: String = str(message.get("action", ""))
	if action == "open":
		if native_launch.empty() and can_open_checkpoints():
			native_launch = {"id": message.id, "action": "open"}
			native_ballots = NativeBallot.create()
			emit_signal("native_run_requested")
	elif action == "configure" and native_launch.get("id") == message.id and native_launch.get("action") == "open":
		var zone = message.get("zone")
		var difficulty = message.get("difficulty")
		if not typeof(zone) in [TYPE_INT, TYPE_REAL] or not typeof(difficulty) in [TYPE_INT, TYPE_REAL]:
			return
		if not NativeBallot.valid_choice("map", {"zone": zone}) or not NativeBallot.valid_choice("difficulty", {"difficulty": difficulty}):
			return
		native_launch = {"id": message.id, "action": action, "zone": int(zone), "difficulty": int(difficulty)}
		emit_signal("native_run_requested")
	elif action == "cancel" and native_launch.get("id") == message.id:
		native_launch = {}


func cancel_native_run() -> void:
	if not native_launch.empty():
		native_launch["action"] = "cancel"
		_send_native_launch()
	native_launch = {}
	native_ballots = NativeBallot.create()


func vote_native(stage: String, choice: Dictionary) -> bool:
	if native_launch.get("action") != "open" or not NativeBallot.valid_choice(stage, choice):
		return false
	if is_room_owner():
		if not NativeBallot.submit(native_ballots, stage, local_player_id(), choice):
			return false
		_publish_native_ballots()
		return true
	return send_payload(room_owner_id(), JSON.print({"type": "native_vote", "id": native_launch.id, "stage": stage, "choice": choice}))


func moderate_native(stage: String, field: String, action: String) -> bool:
	if not is_room_owner() or native_launch.get("action") != "open":
		return false
	if action == "confirm" and stage == "difficulty":
		var roster := compatible_peers().duplicate()
		roster.append(local_player_id())
		if not NativeBallot.all_voted(native_ballots.difficulty, roster):
			return false
	if not NativeBallot.moderate(native_ballots, stage, field, local_player_id(), action):
		return false
	_publish_native_ballots()
	return true


func advance_native_ballots(now: int) -> void:
	if not is_room_owner() or native_launch.get("action") != "open":
		return
	var roster := compatible_peers().duplicate()
	roster.append(local_player_id())
	var changed := false
	for stage in NativeBallot.STAGES:
		if NativeBallot.advance(native_ballots, stage, roster, local_player_id(), now):
			changed = true
	if changed:
		_publish_native_ballots()


func _publish_native_ballots() -> void:
	for peer in compatible_peers():
		send_payload(peer, JSON.print({"type": "native_ballots", "id": native_launch.id, "ballots": native_ballots}))


func _receive_native_ballot(peer_id: int, message: Dictionary) -> void:
	if native_launch.get("action") != "open" or message.get("id") != native_launch.get("id") or not peer_id in compatible_peers():
		return
	if message.type == "native_vote" and is_room_owner():
		var stage = message.get("stage")
		var choice = message.get("choice")
		if stage is String and NativeBallot.valid_choice(stage, choice) and NativeBallot.submit(native_ballots, stage, peer_id, choice):
			_publish_native_ballots()
	elif message.type == "native_ballots" and peer_id == room_owner_id() and not is_room_owner():
		var ballots = message.get("ballots")
		if not ballots is Dictionary or ballots.size() != NativeBallot.STAGES.size():
			return
		for stage in NativeBallot.STAGES:
			if not ballots.get(stage) is Dictionary:
				return
			var round_state: Dictionary = ballots[stage]
			if not round_state.get("closed") is bool or not round_state.get("revisions") is Dictionary or round_state.revisions.size() > 8:
				return
			for revision in round_state.revisions.values():
				if not typeof(revision) in [TYPE_INT, TYPE_REAL] or is_nan(revision) or is_inf(revision) or revision < 1 or revision > 1000000 or int(revision) != revision:
					return
			if not round_state.get("votes") is Dictionary or round_state.votes.size() > 8 or not round_state.get("vetoes") is Dictionary or not round_state.get("decisions") is Dictionary or not round_state.get("result") is Dictionary or not typeof(round_state.get("deadline")) in [TYPE_INT, TYPE_REAL]:
				return
			for choice in round_state.votes.values():
				if not NativeBallot.valid_choice(stage, choice):
					return
			if not round_state.result.empty() and not NativeBallot.valid_choice(stage, round_state.result):
				return
		native_ballots = ballots


func open_checkpoints(run_id: String, folder: String = CheckpointExchange.Store.ROOT) -> bool:
	if not can_open_checkpoints():
		return false
	var exchange := CheckpointExchange.new()
	if not exchange.configure(run_id, local_player_id(), compatible_peers(), local_manifest, folder):
		return false
	roster_recovery = null
	checkpoints = exchange
	native_rules = NativeRunRules.new()
	var roster: Array = exchange.peers + [local_player_id()]
	roster.sort()
	native_rules.configure(exchange.store.context_id(), roster)
	return true


func native_rules_authority() -> int:
	if checkpoints == null:
		return 0
	if checkpoints.enemy_stream != null:
		return checkpoints.enemy_stream.host
	var roster: Array = checkpoints.peers + [local_player_id()]
	return roster.min()


func vote_run_mode(choice: bool, decide: bool = false) -> bool:
	if native_rules == null or shop_barrier == null or native_rules.wave != native_rules.final_wave - 1 or native_rules.mode_decided:
		return false
	if decide and not is_room_owner():
		return false
	var message := {"type": NativeRunRules.PACKET, "context": native_rules.context, "choice": choice, "decide": decide}
	if native_rules_authority() == local_player_id():
		_receive_run_rules(local_player_id(), message, OS.get_ticks_msec())
		return true
	return send_payload(native_rules_authority(), JSON.print(message))


func _receive_run_rules(peer_id: int, message: Dictionary, now: int) -> void:
	if native_rules == null or message.get("context") != native_rules.context:
		return
	if message.has("state"):
		if peer_id == native_rules_authority() and peer_id != local_player_id() and message.state is Dictionary and native_rules.accept(message.state):
			emit_signal("native_rules_changed")
		return
	if local_player_id() != native_rules_authority() or shop_barrier == null or native_rules.wave != native_rules.final_wave - 1:
		return
	if not message.get("choice") is bool or not message.get("decide") is bool or native_rules.mode_decided:
		return
	if message.decide:
		if peer_id != room_owner_id():
			return
		native_rules.decide(message.choice)
	elif not native_rules.vote(peer_id, message.choice, checkpoints.peers + [local_player_id()], now, room_owner_id()):
		return
	native_rules.revision += 1
	_publish_run_rules()


func _publish_run_rules() -> void:
	if native_rules == null or local_player_id() != native_rules_authority():
		return
	var payload := JSON.print({"type": NativeRunRules.PACKET, "context": native_rules.context, "state": native_rules.snapshot()})
	for peer_id in checkpoints.peers:
		send_payload(peer_id, payload)
	emit_signal("native_rules_changed")


func finish_native_wave(message: Dictionary, now: int) -> bool:
	if not _checkpoint_roster_valid() or checkpoints.enemy_stream == null or checkpoints.enemy_stream.host != local_player_id():
		return false
	var stream: Reference = checkpoints.enemy_stream
	var bytes := _pack_payload(JSON.print(message))
	if stream.finishing() or bytes.size() > P2P_PACKET_LIMIT:
		return false
	_finish_delivery.stage(checkpoints.peers, message, bytes, now)
	if not stream.receive_finish(local_player_id(), message, now):
		_finish_delivery.cancel(message)
		return false
	_finish_delivery.poll(self, now)
	return true


func complete_native_run() -> void:
	native_handover_pending = false
	close_enemy_stream()
	checkpoints = null
	native_source = null
	shop_barrier = null
	native_launch = {}
	_attempted_run = ""
	_description = ""
	if is_room_owner():
		if lan != null:
			lan.set_wave("")
		else:
			_set_room_data(LiveWave.KEY, "")


func begin_roster_recovery(now: int) -> bool:
	if roster_recovery != null or not can_use_run_checkpoints() or shop_barrier != null or not _roster_matches(checkpoints.peers):
		return false
	var attempt := RosterRecovery.new()
	if not attempt.configure(native_source, checkpoints, now):
		return false
	roster_recovery = attempt
	return true


func close_enemy_stream(expected: Reference = null) -> void:
	if checkpoints != null and checkpoints.enemy_stream != null and (expected == null or checkpoints.enemy_stream == expected):
		_motion_delivery.clear()
		_close_backend()
		checkpoints.player_stream = null
		checkpoints.enemy_stream.close()
		checkpoints.enemy_stream = null
		_motion_interest = NativeMotionInterest.new()
		checkpoints.invalidate_query()


func fail_wave(exchange: Reference, reason: String) -> void:
	if exchange == null or exchange != checkpoints:
		return
	exchange.cancel_transition()
	close_enemy_stream()
	emit_signal("session_error", reason)


func _open_backend(epoch: int) -> void:
	if _battle_backend == null:
		_backend_epoch = epoch
		_battle_backend = BattleBackend.new()
		_battle_backend.start()


func _close_backend() -> void:
	if _battle_backend != null:
		_battle_backend.close()
		_battle_backend = null
		_backend_epoch = -1


func _broadcast_frame(bytes: PoolByteArray, motion: bool, now: int) -> bool:
	if bytes.empty():
		return true
	for peer_id in checkpoints.peers:
		var probe := _motion_probe(peer_id)
		if motion and not probe.allow_motion(now):
			continue
		var sent := _send_motion_bytes(peer_id, bytes, now) if motion else _send_bytes(peer_id, bytes, P2P_SEND_RELIABLE)
		if motion:
			probe.motion_result(sent, now)
		elif not sent:
			fail_wave(checkpoints, "NETP_ERR_ENEMY_STREAM")
			return false
	return true


func _poll_enemies(now: int) -> void:
	if native_handover_pending:
		return
	if not _checkpoint_roster_valid() or checkpoints.prepared_wave != checkpoints.enemy_stream.checkpoint:
		fail_wave(checkpoints, "NETP_ERR_ENEMY_STREAM")
		return
	if checkpoints.enemy_stream.finishing():
		return
	if checkpoints.enemy_stream.expired(now):
		fail_wave(checkpoints, "NETP_ERR_ENEMY_STREAM")
		return
	var hits: Dictionary = checkpoints.enemy_stream.take_hits()
	var refresh: Dictionary = checkpoints.enemy_stream.take_refresh(now)
	if not refresh.empty():
		send_payload(checkpoints.enemy_stream.host, JSON.print(refresh))
	if not hits.empty() and not send_payload(checkpoints.enemy_stream.host, JSON.print(hits)):
		fail_wave(checkpoints, "NETP_ERR_HIT_STREAM")
		return
	var players: Reference = checkpoints.player_stream
	if players != null:
		players.prune(now)
	var frame: Dictionary = checkpoints.enemy_stream.sample(now)
	if _managed_requested and players == null and checkpoints.enemy_stream.host == local_player_id():
		_open_backend(-1)
		if not _broadcast_frame(_battle_backend.poll(not frame.empty()), true, now):
			return
	elif _battle_backend != null:
		_close_backend()
	if not frame.empty():
		var message: Dictionary = checkpoints.enemy_stream.wire_frame(frame)
		var motion := NativeEnemyStream.replaceable(frame) and message.has("anchor")
		_motion_interest.observe(frame.bullets, now)
		if motion and players != null:
			_send_native_motion(message, players.poses, now)
		else:
			var bytes: PoolByteArray = _native_frame_bytes(message, motion)
			var queued: bool = motion and _battle_backend != null and _battle_backend.submit(bytes)
			if not queued and not _broadcast_frame(bytes, motion, now):
				return
	if players != null and not checkpoints.enemy_stream.epoch().empty():
		var pose: Dictionary = players.sample(now)
		if not pose.empty():
			pose.epoch = checkpoints.enemy_stream.epoch()
			var appearance_payload: String = players.appearance_payload(pose.epoch)
			if pose.has("appearance"):
				pose.erase("appearance")
				pose.erase("character")
			var pose_payload := JSON.print(pose)
			var presentation_payload := pose_payload
			if pose.has("movement") and checkpoints.peers.size() > 1:
				var presentation := pose.duplicate()
				presentation.erase("movement")
				presentation_payload = JSON.print(presentation)
			for peer_id in checkpoints.peers:
				var payload := pose_payload if peer_id == checkpoints.enemy_stream.host else presentation_payload
				send_payload(peer_id, payload, P2P_SEND_UNRELIABLE_NO_DELAY)
				if not appearance_payload.empty() and players.needs_appearance(peer_id):
					if send_payload(peer_id, appearance_payload, P2P_SEND_RELIABLE):
						players.appearance_sent(peer_id)


func _send_native_motion(message: Dictionary, poses: Dictionary, now: int) -> void:
	var shared_prefix := PoolByteArray()
	var room_prefix := PoolByteArray()
	for peer_id in checkpoints.peers:
		var probe := _motion_probe(peer_id)
		if not probe.allow_motion(now):
			continue
		if shared_prefix.empty():
			shared_prefix = NativeMotionCodec.encode_prefix(message)
		var selected: Dictionary = _motion_interest.for_recipient(message, poses.get(peer_id, {}), now)
		var body: PoolByteArray = NativeMotionCodec.append_bullets(shared_prefix, selected.bullets)
		var packet := PoolByteArray()
		if not body.empty():
			if room_prefix.empty():
				room_prefix = _room_prefix_bytes()
			packet = room_prefix
			packet.append_array(body)
		else:
			packet = _native_frame_bytes(selected, true)
		probe.motion_result(_send_motion_bytes(peer_id, packet, now), now)


func _send_motion_bytes(peer_id: int, bytes: PoolByteArray, now: int) -> bool:
	if bytes.size() <= MotionDelivery.DATAGRAM_BYTES:
		_motion_delivery.outgoing.erase(peer_id)
		return _send_bytes(peer_id, bytes, P2P_SEND_UNRELIABLE_NO_DELAY)
	return _motion_delivery.enqueue(peer_id, bytes, now)


func _native_frame_bytes(message: Dictionary, motion: bool) -> PoolByteArray:
	var encoded: PoolByteArray = NativeMotionCodec.encode(message) if motion else PoolByteArray()
	var bytes: PoolByteArray = encoded if not encoded.empty() else JSON.print(message).to_utf8()
	var packed := _room_prefix_bytes()
	packed.append_array(bytes)
	return packed


func bind_online_shop(shop: Control, now: int) -> bool:
	if shop_barrier != null or not can_use_run_checkpoints():
		return false
	var barrier := ShopBarrier.new()
	if not barrier.bind(shop, checkpoints, now):
		return false
	shop_barrier = barrier
	return true


func clear_online_shop(shop: Control) -> void:
	if shop_barrier != null and shop_barrier.view.get_ref() == shop:
		if not shop_barrier.wave_confirmed:
			shop_barrier.exchange.cancel_transition()
		shop_barrier = null


func can_sync_shop() -> bool:
	if shop_barrier == null or shop_barrier.exchange != checkpoints or not can_use_run_checkpoints():
		return false
	var shop = shop_barrier.view.get_ref()
	return shop != null and shop.is_inside_tree() and not shop.is_queued_for_deletion()


func submit_shop_ready(shop: Control, snapshot: Dictionary, now: int) -> bool:
	if not can_sync_shop() or shop_barrier.view.get_ref() != shop or not shop_barrier.submit(snapshot):
		return false
	shop_barrier.poll(self, now)
	return true


func fail_shop(reason: String) -> void:
	if shop_barrier != null:
		shop_barrier.exchange.cancel_transition()
	shop_barrier = null
	emit_signal("session_error", reason)


func _roster_matches(peers: Array) -> bool:
	if lobby_id <= 0 or _room_members().size() != peers.size() + 1 or not _is_lobby_member(local_player_id()) or _blocked(local_player_id()):
		return false
	var accepted := compatible_peers()
	for peer_id in peers:
		if not peer_id in accepted or not _is_lobby_member(peer_id) or _blocked(peer_id):
			return false
	return true


func _checkpoint_roster_valid() -> bool:
	if checkpoints == null or live != null or is_resuming() or recovering_native_lan():
		return false
	if native_rules == null:
		return _roster_matches(checkpoints.peers)
	if lobby_id <= 0 or not local_player_id() in native_rules.members or _blocked(local_player_id()):
		return false
	var room := _room_members()
	for peer_id in checkpoints.peers.duplicate():
		if not peer_id in room:
			_forget_peer(peer_id)
	var accepted := compatible_peers()
	for peer_id in checkpoints.peers:
		if not peer_id in native_rules.members or not peer_id in room or not peer_id in accepted or _blocked(peer_id):
			return false
	return true


func can_use_run_checkpoints() -> bool:
	return _checkpoint_roster_valid() and checkpoints.enemy_stream == null


func query_checkpoints(now: int, retry: bool = false) -> bool:
	if not can_use_run_checkpoints():
		return false
	var payload: String = checkpoints.query(now, retry)
	var sent := true
	for peer_id in checkpoints.peers:
		if checkpoints.awaiting(peer_id) and not send_payload(peer_id, payload):
			sent = false
	return sent


func shared_checkpoint(now: int) -> Dictionary:
	if not can_use_run_checkpoints():
		return {}
	return checkpoints.common_candidate(now)


func _waiting_lan_lobby() -> bool:
	return lan != null and lobby_id > 0 and live == null and checkpoints == null and shop_barrier == null and not is_resuming() and lan.description.empty()


func reconnecting_lan() -> bool:
	return _expected_lan_owner > 0


func prepare_departure() -> bool:
	if not _waiting_lan_lobby() or not is_room_owner() or compatible_peers().size() + 1 != lan.members.size():
		return false
	return lan.offer_succession()


func recovering_native_lan() -> bool:
	return _native_lan_recovery != null


func _begin_native_lan_recovery(now: int) -> bool:
	if _native_lan_recovery != null:
		return false
	var peers := []
	if _waiting_lan_lobby() and not lan.recovery_offer.empty():
		peers = lan.recovery_offer.get("members", []).duplicate()
		peers.erase(local_player_id())
	elif native_rules != null and checkpoints != null and checkpoints.enemy_stream != null and checkpoints.enemy_stream.checkpoint.length() == 64:
		peers = checkpoints.peers
	else:
		return false
	var attempt := NativeLanRecovery.new()
	if not attempt.configure(lan, peers, now):
		return false
	var player: int = lan.local_id
	var loopback: bool = _discovery._loopback
	_native_lan_recovery = attempt
	lan.close()
	_discovery.close()
	_lan_join.close()
	_room_key = attempt.offer.key
	lobby_id = 0
	creator_id = attempt.offer.owner
	_expected_lan_owner = attempt.offer.owner
	_forget_peer(attempt.previous_owner)
	peer_states.clear()
	_compatible_dirty = true
	next_refresh = 0
	var opened := false
	if player == attempt.offer.owner:
		opened = lan.open("", player, _room_key, local_manifest) and _discovery.open(_room_key, false, now, loopback)
		if opened:
			lan.blocked = attempt.offer.blocked
			lobby_id = lan.room
	else:
		opened = _discovery.open(_room_key, true, now, loopback)
	if not opened:
		leave_room()
		emit_signal("session_error", "NETP_ERR_MIGRATION")
	return true


func _retry_native_lan_discovery(now: int) -> bool:
	if _native_lan_recovery == null or local_player_id() == _native_lan_recovery.offer.owner or now >= _native_lan_recovery.deadline:
		return false
	var loopback: bool = _discovery._loopback
	lan.close()
	_lan_join.close()
	lobby_id = 0
	peer_states.clear()
	_compatible_dirty = true
	return _discovery.open(_room_key, true, now, loopback)


func _resume_lan_lobby(now: int, loopback := false) -> void:
	var offer: Dictionary = lan.succession
	var eligible: bool = _waiting_lan_lobby() and lan.owner in compatible_peers()
	leave_room()
	if eligible and RoomKey.valid(offer.key):
		_room_key = offer.key
		if offer.owner == lan.local_id:
			if lan.open("", lan.local_id, _room_key, local_manifest) and _discovery.open(_room_key, false, now, loopback):
				lan.blocked = offer.blocked
				lobby_id = lan.room
				creator_id = lan.local_id
				return
		elif _discovery.open(_room_key, true, now, loopback):
			_expected_lan_owner = offer.owner
			return
	leave_room()
	emit_signal("session_error", "NETP_ERR_MIGRATION")


func leave_room() -> void:
	_motion_delivery.clear()
	_member_room = -1
	_member_cache.clear()
	_member_index.clear()
	lobby_presence.reset()
	_native_lan_recovery = null
	_finish_delivery.clear()
	native_handover_pending = false
	native_rules = null
	invitations.leave_native(self)
	invitations.clear()
	_lan_join.close()
	native_launch = {}
	_expected_lan_owner = 0
	_discovery.close()
	_close_practice_route()
	_close_links()
	_close_backend()
	_attempted_run = ""
	_room_key = ""
	native_source = null
	roster_recovery = null
	close_enemy_stream()
	checking_lobby_id = 0
	check_deadline = 0
	checkpoints = null
	shop_barrier = null
	recovery = null
	live = null
	_description = ""
	_next_reattach = 0
	if lan != null:
		lan.close()
	if creating or pending_lobby_id > 0:
		cancelling = true
		return
	if lobby_id > 0:
		for peer_id in peer_states.keys():
			_forget_peer(peer_id)
		if lan == null:
			steam.leaveLobby(lobby_id)
	creating = false
	creator_id = 0
	next_refresh = 0
	next_owner_attempt = 0
	lobby_id = 0
	pending_lobby_id = 0
	invited_by = 0
	peer_states.clear()
	_compatible_cache.clear()
	_compatible_probes.clear()
	_compatible_dirty = true
	mod_state.reset()


func shutdown() -> void:
	leave_room()
	_direct_enabled = false
	_disconnect_steam_signals()
	cancelling = false
	creating = false
	pending_lobby_id = 0
	invited_by = 0
	initialized = false
	steam = null


func _packet_text(peer_id: int, bytes: PoolByteArray) -> String:
	var message := _packet_message(peer_id, bytes)
	return "" if message.empty() else _room_prefix_text() + JSON.print(message)


func _packet_message(peer_id: int, bytes: PoolByteArray, allow_fragments: bool = true) -> Dictionary:
	if not bytes.empty() and bytes[0] == BattleBackend.MARKER:
		var native_host: bool = checkpoints != null and checkpoints.enemy_stream != null and peer_id == checkpoints.enemy_stream.host
		var practice_host: bool = live != null and str(peer_id) == live.host
		if not (native_host or practice_host) or not peer_id in compatible_peers():
			return {}
		bytes = BattleBackend.unpack(bytes)
	var prefix := _room_prefix_bytes()
	if bytes.size() <= prefix.size():
		return {}
	for index in range(prefix.size()):
		if bytes[index] != prefix[index]:
			return {}
	var body := bytes.subarray(prefix.size(), bytes.size() - 1)
	if not body.empty() and body[0] == MotionDelivery.MARKER:
		var authorized: bool = checkpoints != null and checkpoints.enemy_stream != null and peer_id == checkpoints.enemy_stream.host
		if not allow_fragments or not authorized or not peer_id in compatible_peers():
			return {}
		var assembled := _motion_delivery.receive(peer_id, body, prefix.size(), OS.get_ticks_msec())
		if assembled.empty():
			return {}
		var message := _packet_message(peer_id, assembled, false)
		return message if _is_motion(message) else {}
	if not body.empty() and body[0] == NativeMotionCodec.MARKER:
		var message = NativeMotionCodec.decode(body)
		return message if message is Dictionary else {}
	var parsed := JSON.parse(body.get_string_from_utf8())
	return parsed.result if parsed.error == OK and parsed.result is Dictionary else {}


func _read_packets(now: int, realtime: bool = false) -> void:
	_receive_budget.begin()
	if lan != null:
		var packet_count := 0
		while packet_count < min(lan.incoming.size(), MAX_LAN_PACKETS_PER_TICK):
			var packet = lan.incoming[packet_count]
			if not _receive_budget.allows(packet.data.size()):
				break
			packet_count += 1
			_receive_budget.record(packet.data.size())
			if lobby_id <= 0 or not _is_lobby_member(packet.sender) or _blocked(packet.sender):
				continue
			var received_at: int = packet.get("received_at", OS.get_ticks_msec()) if realtime else -1
			var message := _packet_message(packet.sender, packet.data)
			if not message.empty():
				_handle_message(packet.sender, message, OS.get_ticks_msec() if realtime else now, received_at)
		if packet_count >= lan.incoming.size():
			lan.incoming.clear()
		else:
			var remaining := []
			for remaining_index in range(packet_count, lan.incoming.size()):
				remaining.append(lan.incoming[remaining_index])
			lan.incoming = remaining
		_receive_budget.finish(not lan.incoming.empty())
		return
	for _packet_index in range(MAX_STEAM_PACKETS_PER_TICK):
		if lobby_id <= 0:
			break
		var packet_size: int = steam.getAvailableP2PPacketSize(P2P_CHANNEL)
		if packet_size <= 0:
			break
		if not _receive_budget.allows(min(packet_size, P2P_PACKET_LIMIT)):
			break
		var packet: Dictionary = steam.readP2PPacket(min(packet_size, P2P_PACKET_LIMIT), P2P_CHANNEL)
		var received_at := OS.get_ticks_msec() if realtime else -1
		if packet.empty():
			break
		_receive_budget.record(min(packet_size, P2P_PACKET_LIMIT))
		var peer_id: int = packet.get("remote_steam_id", 0)
		if packet_size > P2P_PACKET_LIMIT or not _is_lobby_member(peer_id) or _blocked(peer_id):
			continue
		var payload: PoolByteArray = packet.get("data", PoolByteArray())
		var message := _packet_message(peer_id, payload)
		if not message.empty():
			_handle_message(peer_id, message, OS.get_ticks_msec() if realtime else now, received_at)
	_receive_budget.finish(lobby_id > 0 and steam.getAvailableP2PPacketSize(P2P_CHANNEL) > 0)


func _handle_payload(peer_id: int, payload: String, now: int = 0, received_at: int = -1) -> void:
	var parsed := JSON.parse(payload)
	if parsed.error != OK or not parsed.result is Dictionary:
		return
	_handle_message(peer_id, parsed.result, now, received_at)


func _handle_message(peer_id: int, message: Dictionary, now: int = 0, received_at: int = -1, path_probe: Reference = null) -> void:
	var state := _peer_state(peer_id)
	if message.get("type") in [LobbyPresence.PACKET, LobbyPresence.REQUEST]:
		if _is_lobby_member(peer_id) and not _blocked(peer_id):
			lobby_presence.receive(self, peer_id, message, now)
		return
	if message.get("type") == "native_run":
		if state.local_accepted_remote and state.remote_accepted_local and _is_lobby_member(peer_id) and not _blocked(peer_id):
			_receive_native_launch(peer_id, message)
		return
	if path_probe == null:
		path_probe = state.probe
	if message.get("type") == FinishDelivery.PACKET:
		if state.local_accepted_remote and state.remote_accepted_local and _is_lobby_member(peer_id) and not _blocked(peer_id):
			_finish_delivery.acknowledge(peer_id, message)
		return
	if message.get("type") == NativeEnemyStream.FINISH_PACKET:
		if not state.local_accepted_remote or not state.remote_accepted_local or not _is_lobby_member(peer_id) or _blocked(peer_id):
			return
		if _finish_delivery.recorded(peer_id, message):
			send_payload(peer_id, _finish_delivery.accept(peer_id, message))
			return
	if message.get("type") == RosterRecovery.PACKET:
		if roster_recovery != null and roster_recovery.target == checkpoints and _checkpoint_roster_valid():
			var reply: String = roster_recovery.receive(peer_id, message, now)
			if not reply.empty():
				send_payload(peer_id, reply)
		return
	if message.get("type") in [NativeEnemyStream.PACKET, NativeEnemyStream.HIT_PACKET, NativeEnemyStream.FINISH_PACKET, NativeEnemyStream.REFRESH_PACKET]:
		if _checkpoint_roster_valid() and peer_id in checkpoints.peers and checkpoints.enemy_stream != null and checkpoints.prepared_wave == checkpoints.enemy_stream.checkpoint:
			if message.type == NativeEnemyStream.REFRESH_PACKET:
				checkpoints.enemy_stream.request_refresh(message, now)
			elif message.type == NativeEnemyStream.HIT_PACKET:
				checkpoints.enemy_stream.receive_hits(peer_id, message, now)
			elif message.type == NativeEnemyStream.FINISH_PACKET:
				if checkpoints.enemy_stream.receive_finish(peer_id, message, now, path_probe):
					send_payload(peer_id, _finish_delivery.accept(peer_id, message))
			else:
				checkpoints.enemy_stream.receive(peer_id, message, now, path_probe)
		return
	if message.get("type") in [NativePlayerStream.PACKET, NativePlayerStream.ACK_PACKET, NativePlayerStream.APPEARANCE_PACKET]:
		if _checkpoint_roster_valid() and checkpoints.player_stream != null and checkpoints.enemy_stream != null and checkpoints.prepared_wave == checkpoints.player_stream.checkpoint and not checkpoints.enemy_stream.epoch().empty() and message.get("epoch") == checkpoints.enemy_stream.epoch():
			if message.type == NativePlayerStream.APPEARANCE_PACKET:
				checkpoints.player_stream.receive_appearance(peer_id, message)
			elif message.type == NativePlayerStream.ACK_PACKET:
				checkpoints.player_stream.receive_ack(peer_id, message)
			elif checkpoints.player_stream.receive(peer_id, message, now, path_probe):
				var ack: Dictionary = checkpoints.player_stream.movement_ack(peer_id)
				if not ack.empty():
					ack.epoch = checkpoints.enemy_stream.epoch()
					send_payload(peer_id, JSON.print(ack), P2P_SEND_UNRELIABLE_NO_DELAY)
		return
	if message.get("type") == PracticeRecovery.PACKET:
		if state.local_accepted_remote and state.remote_accepted_local and _prepare_recovery():
			recovery.receive(self, peer_id, message, now)
		return
	if message.get("type") == LiveWave.PACKET:
		if live != null and state.local_accepted_remote and state.remote_accepted_local and _is_lobby_member(peer_id) and not _blocked(peer_id):
			if message.get("kind") == "reattach":
				if str(peer_id) == live.host and message.get("run") == live.run_id and message.get("epoch") == live.epoch:
					_advance_wave_term(live.host)
			else:
				live.receive(str(peer_id), message, now, path_probe)
		return
	if message.get("type") in [CheckpointExchange.REQUEST, CheckpointExchange.RESPONSE]:
		if _checkpoint_roster_valid() and (checkpoints.enemy_stream == null or message.type == CheckpointExchange.REQUEST):
			if shop_barrier != null and not shop_barrier.wave_confirmed:
				if not can_sync_shop() or shop_barrier.view.get_ref().get_tree().paused:
					return
			var reply: String = checkpoints.receive(peer_id, message, now)
			if not reply.empty():
				send_payload(peer_id, reply)
		return
	if message.get("type") == ShopBarrier.REQUEST:
		ShopBarrier.reply_to_request(self, peer_id, message)
		return
	if message.get("type") == ShopBarrier.RESPONSE:
		if can_sync_shop():
			shop_barrier.receive(self, peer_id, message, now)
		return
	if message.get("type") == CompatibilityManifest.ModState.PACKET:
		mod_state.receive(self, peer_id, message)
		return
	if message.get("type") in ["native_vote", "native_ballots"]:
		_receive_native_ballot(peer_id, message)
		return
	if message.get("type") == NativeRunRules.PACKET:
		if state.local_accepted_remote and state.remote_accepted_local and checkpoints != null and peer_id in checkpoints.peers:
			_receive_run_rules(peer_id, message, now)
		return
	if message.get("type", "") == "link_offer":
		if _links != null and _links.active() and state.local_accepted_remote and state.remote_accepted_local:
			_links.receive_signal(peer_id, message, now)
		return
	if message.get("type", "") in ["ping", "pong"]:
		if state.local_accepted_remote and state.remote_accepted_local:
			if message.type == "pong":
				state.probe.observe_route("lan" if lan != null else RouteObservation.read(steam, peer_id).route)
			var reply_at := -1
			if received_at >= 0:
				now = received_at
				reply_at = OS.get_ticks_msec()
			var response: String = state.probe.receive(message, now, reply_at)
			if not response.empty():
				send_payload(peer_id, response)
		return
	if message.get("type", "") == "compatibility_offer":
		if not RoomKey.valid(message.get("challenge")):
			return
		var evaluation := CompatibilityHandshake.evaluate_offer(JSON.print(message), local_manifest)
		var proof := RoomKey.proof(_room_key, lobby_id, local_player_id(), peer_id, message.challenge, evaluation.accepted)
		if proof.empty():
			return
		var was_compatible: bool = state.local_accepted_remote and state.remote_accepted_local
		var reconnect: bool = evaluation.accepted and state.has("remote_challenge") and state.remote_challenge != message.challenge
		if reconnect:
			mod_state.delivered.erase(peer_id)
			if peer_id == room_owner_id():
				mod_state.reset()
			if _links != null:
				_links.detach(peer_id)
			state.probe = LinkProbe.new()
			state.remote_accepted_local = false
			if message.get("request_offer") == true:
				state.challenge = RoomKey.generate()
		if evaluation.accepted:
			state.remote_challenge = message.challenge
		state.local_accepted_remote = evaluation.accepted
		peer_states[peer_id] = state
		if was_compatible != (state.local_accepted_remote and state.remote_accepted_local):
			_compatible_dirty = true
		send_payload(peer_id, CompatibilityHandshake.create_decision(evaluation.accepted, evaluation.reasons, proof))
		if reconnect or (evaluation.accepted and message.get("request_offer") == true and state.remote_accepted_local):
			send_payload(peer_id, CompatibilityHandshake.create_offer(local_manifest, state.challenge))
		_emit_peer_state(peer_id, evaluation.reasons)
		if not evaluation.accepted:
			_reject_peer(peer_id)
	elif message.get("type", "") == "compatibility_decision":
		var decision := CompatibilityHandshake.read_decision(JSON.print(message))
		if not decision.valid:
			return
		var expected := RoomKey.proof(_room_key, lobby_id, peer_id, local_player_id(), state.challenge, decision.accepted)
		if not RoomKey.matches(expected, decision.proof):
			return
		var was_compatible: bool = state.local_accepted_remote and state.remote_accepted_local
		state.remote_accepted_local = decision.accepted
		peer_states[peer_id] = state
		if was_compatible != (state.local_accepted_remote and state.remote_accepted_local):
			_compatible_dirty = true
		_emit_peer_state(peer_id, decision.reasons)
		if not decision.accepted:
			_reject_peer(peer_id)


func _emit_peer_state(peer_id: int, reasons: PoolStringArray) -> void:
	var state: Dictionary = peer_states[peer_id]
	var accepted: bool = state.local_accepted_remote and state.remote_accepted_local
	emit_signal("peer_compatibility_changed", peer_id, accepted, reasons)


func _reject_peer(peer_id: int) -> void:
	if is_room_owner():
		remove_player(peer_id)
	elif room_owner_id() == peer_id:
		leave_room()


func send_payload(peer_id: int, payload: String, send_type: int = P2P_SEND_RELIABLE) -> bool:
	return _send_bytes(peer_id, _pack_payload(payload), send_type)


func _refresh_room_prefix() -> void:
	if _room_prefix_lobby_id != lobby_id:
		_room_prefix_lobby_id = lobby_id
		_prefix_text = str(lobby_id) + ":"
		_prefix_bytes = _prefix_text.to_utf8()


func _room_prefix_text() -> String:
	_refresh_room_prefix()
	return _prefix_text


func _room_prefix_bytes() -> PoolByteArray:
	_refresh_room_prefix()
	return _prefix_bytes


func _pack_payload(payload: String) -> PoolByteArray:
	var packed := _room_prefix_bytes()
	packed.append_array(payload.to_utf8())
	return packed


func _send_bytes(peer_id: int, bytes: PoolByteArray, send_type: int) -> bool:
	if not _is_lobby_member(peer_id) or _blocked(peer_id) or peer_id == local_player_id():
		return false
	if bytes.size() > P2P_PACKET_LIMIT:
		emit_signal("session_error", "NETP_ERR_PACKET_SIZE")
		return false
	if send_type == P2P_SEND_UNRELIABLE_NO_DELAY and bytes.size() > P2P_UNRELIABLE_LIMIT:
		send_type = P2P_SEND_RELIABLE
	if send_type == P2P_SEND_UNRELIABLE_NO_DELAY and _links != null and _links.active() and _links.send(peer_id, bytes):
		return true
	if lan != null:
		return lan.send(peer_id, bytes, send_type == P2P_SEND_RELIABLE)
	return steam.sendP2PPacket(peer_id, bytes, send_type, P2P_CHANNEL)


func _is_lobby_member(peer_id: int) -> bool:
	if lobby_id <= 0 or peer_id <= 0:
		return false
	if lan != null:
		return peer_id in lan.members
	if _member_scope:
		_room_members()
		return _member_index.has(peer_id)
	return peer_id in _room_members()


func _disconnect_steam_signals() -> void:
	if steam == null:
		return
	for signal_name in STEAM_SIGNALS + OPTIONAL_INVITE_SIGNALS:
		var handler = "on_%s" % signal_name
		if steam.has_signal(signal_name) and steam.is_connected(signal_name, self, handler):
			steam.disconnect(signal_name, self, handler)


func _link_signal(peer_id: int, payload: String) -> bool:
	return send_payload(peer_id, payload, P2P_SEND_RELIABLE)


func _motion_probe(peer_id: int) -> Reference:
	var direct = _links.probe_for(peer_id) if _links != null else null
	return direct if direct != null else peer_states[peer_id].probe


static func _is_motion(message: Dictionary) -> bool:
	match message.get("type"):
		NativePlayerStream.PACKET:
			return true
		LiveWave.PACKET:
			return message.get("kind") == "input" or (message.get("kind") == "state" and message.has("anchor"))
		NativeEnemyStream.PACKET:
			for field in ["contacts", "drops", "consumables"]:
				if not message.get(field) is Array or not message[field].empty():
					return false
			return message.has("anchor") and typeof(message.get("sequence")) in [TYPE_INT, TYPE_REAL] and NativeEnemyStream.replaceable(message)
	return false


func _ensure_links(now: int) -> void:
	if lobby_id <= 0 or (_links_room == lobby_id and (_links != null or now < _retry_links_at)) or not RoomKey.valid(_room_key):
		return
	_links_room = lobby_id
	_retry_links_at = now + LinkRouter.RETRY_MS
	var router := LinkRouter.new()
	if not router.configure(self, local_player_id(), lobby_id, _room_key):
		link_error = "NETP_ERR_DIRECT"
		return
	if not router.open(now):
		link_error = router.error
		return
	link_error = ""
	router.set_preference(0, _route_preference)
	_links = router


func _close_links() -> void:
	if _links != null:
		_links.close()
	_links = null
	_links_room = 0
	_retry_links_at = 0
	link_error = ""


func link_preference(peer_id: int = 0) -> String:
	if _links == null or not _links.active():
		return _route_preference
	return _links.preference(peer_id)


func set_link_preference(mode: String, peer_id: int = 0) -> bool:
	if lan != null or not mode in LinkRouter.PREFERENCES:
		return false
	if peer_id == 0:
		_route_preference = mode
	if _links == null or not _links.active():
		return peer_id == 0
	return _links.set_preference(peer_id, mode)


func link_modes() -> Array:
	return ["lan", "steam", "nat"]


func session_state() -> String:
	return str(room_status().get("phase", "idle"))


func selected_link_mode() -> String:
	if lan != null:
		return "lan"
	if _links != null and _links.active():
		var owner_id := room_owner_id()
		return _links.selected(owner_id) if owner_id > 0 else _route_preference
	return "steam"


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func on_resume_failed(reason: String) -> void:
	emit_signal("session_error", reason)


func on_lobby_created(result: int, created_lobby_id: int) -> void:
	if not creating:
		return
	creating = false
	if cancelling:
		cancelling = false
		if result == 1 and created_lobby_id > 0:
			steam.leaveLobby(created_lobby_id)
		return
	if result != 1 or created_lobby_id <= 0:
		emit_signal("session_error", I18n.message("NETP_ERR_STEAM_RESULT", [str(result)]))
		return
	lobby_id = created_lobby_id
	creator_id = steam.getSteamID()
	if not is_room_owner() or steam.getLobbyMemberLimit(lobby_id) != MAX_PLAYERS or not steam.setLobbyType(lobby_id, LOBBY_TYPE_PRIVATE) or not steam.setLobbyData(lobby_id, CREATOR_KEY, str(creator_id)):
		emit_signal("session_error", "NETP_ERR_ROOM_IDENTITY")
		leave_room()
		return
	if not steam.setLobbyData(lobby_id, STAMP_KEY, CompatibilityManifest.lobby_stamp(local_manifest)):
		leave_room()
		emit_signal("session_error", "NETP_ERR_PUBLISH")
		return
	_room_key = RoomKey.generate()
	var stamp := RoomKey.stamp(_room_key, lobby_id)
	if stamp.length() != 64 or not steam.setLobbyData(lobby_id, RoomKey.METADATA, stamp):
		leave_room()
		emit_signal("session_error", "NETP_ERR_KEY")
		return
	emit_signal("room_created", lobby_id)


func on_lobby_joined(joined_lobby_id: int, _permissions: int, _locked: bool, result: int) -> void:
	if pending_lobby_id <= 0 or joined_lobby_id != pending_lobby_id:
		return
	pending_lobby_id = 0
	var native_invitation: bool = invitations.native_room == joined_lobby_id
	if native_invitation:
		invitations.native_room = 0
		invitations.native_joining = false
	var expected_owner := invited_by
	invited_by = 0
	var key := _room_key
	_room_key = ""
	if cancelling:
		cancelling = false
		if result == 1:
			steam.leaveLobby(joined_lobby_id)
		return
	if result != 1 or joined_lobby_id <= 0:
		emit_signal("session_error", I18n.message("NETP_ERR_STEAM_RESULT", [str(result)]))
		return
	var creator: String = steam.getLobbyData(joined_lobby_id, CREATOR_KEY)
	if not creator.is_valid_integer() or int(creator) <= 0 or steam.getLobbyMemberLimit(joined_lobby_id) != MAX_PLAYERS:
		steam.leaveLobby(joined_lobby_id)
		emit_signal("session_error", "NETP_COMPAT_MISSING")
		return
	if not native_invitation and expected_owner != steam.getLobbyOwner(joined_lobby_id):
		steam.leaveLobby(joined_lobby_id)
		emit_signal("session_error", "NETP_ERR_ROOM_IDENTITY")
		return
	var mismatch := CompatibilityManifest.lobby_mismatch(local_manifest, steam.getLobbyData(joined_lobby_id, STAMP_KEY))
	if native_invitation and mismatch.empty():
		if steam.getLobbyData(joined_lobby_id, BLOCK_PREFIX + str(local_player_id())) == "1":
			steam.leaveLobby(joined_lobby_id)
			emit_signal("session_error", "NETP_ERR_REMOVED")
			return
		invitations.begin_member_grant(self, joined_lobby_id, steam.getLobbyOwner(joined_lobby_id), OS.get_ticks_msec())
		return
	if mismatch.empty() and not RoomKey.matches(RoomKey.stamp(key, joined_lobby_id), steam.getLobbyData(joined_lobby_id, RoomKey.METADATA)):
		mismatch = "NETP_CODE_INVALID"
	if not mismatch.empty():
		steam.leaveLobby(joined_lobby_id)
		emit_signal("session_error", mismatch)
		return
	_room_key = key
	lobby_id = joined_lobby_id
	creator_id = int(creator)
	if _blocked(steam.getSteamID()):
		leave_room()
		emit_signal("session_error", "NETP_ERR_REMOVED")
		return
	emit_signal("room_joined", lobby_id)


func on_lobby_invite(inviter_id: int, invited_lobby_id: int, game_id: int) -> void:
	if (game_id & 16777215) != APP_ID or invited_lobby_id <= 0 or invited_by <= 0 or invited_by != inviter_id or pending_lobby_id > 0 or checking_lobby_id > 0:
		return
	checking_lobby_id = invited_lobby_id
	check_deadline = OS.get_ticks_msec() + PREFLIGHT_MS
	if not steam.requestLobbyData(invited_lobby_id):
		_fail_preflight("NETP_ERR_ROOM_READ")


func _fail_preflight(reason: String) -> void:
	_room_key = ""
	checking_lobby_id = 0
	check_deadline = 0
	invited_by = 0
	emit_signal("session_error", reason)


func on_lobby_data_update(success: int, room: int, member: int) -> void:
	if checking_lobby_id <= 0 or room != checking_lobby_id or member != room:
		return
	if success != 1 or OS.get_ticks_msec() >= check_deadline:
		_fail_preflight("NETP_ERR_ROOM_READ")
		return
	var mismatch := CompatibilityManifest.lobby_mismatch(local_manifest, steam.getLobbyData(room, STAMP_KEY))
	if not mismatch.empty():
		_fail_preflight(mismatch)
		return
	if steam.getLobbyData(room, BLOCK_PREFIX + str(steam.getSteamID())) == "1":
		_fail_preflight("NETP_ERR_REMOVED")
		return
	if not RoomKey.matches(RoomKey.stamp(_room_key, room), steam.getLobbyData(room, RoomKey.METADATA)):
		_fail_preflight("NETP_CODE_INVALID")
		return
	checking_lobby_id = 0
	check_deadline = 0
	pending_lobby_id = room
	steam.joinLobby(pending_lobby_id)


func on_p2p_session_request(peer_id: int) -> void:
	if not _blocked(peer_id) and (_is_lobby_member(peer_id) or (is_room_owner() and not invitations.tickets.empty()) or peer_id == int(invitations.pending.get("owner", 0))):
		steam.acceptP2PSessionWithUser(peer_id)


func on_p2p_session_connect_fail(peer_id: int, error: int) -> void:
	if peer_states.has(peer_id):
		_forget_peer(peer_id)
		emit_signal("session_error", I18n.message("NETP_ERR_STEAM_RESULT", [str(error)]))


func _notify_mod_state(channel: String, data: Dictionary) -> void:
	emit_signal("mod_state_received", channel, data)
