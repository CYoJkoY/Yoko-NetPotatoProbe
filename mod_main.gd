extends Node

signal netp_session_changed(available)
signal netp_manifest_ready(error)
signal netp_state_received(channel, data)
signal netp_binding_error(channel, reason)

const LOG_NAME := "Yoko-NetPotatoProbe"
const NETP_API_VERSION := 1
const BIND_INTERVAL_MS := 250
const SteamApiInventory = preload("steam_api_inventory.gd")
const LocalManifestProvider = preload("session/local_manifest_provider.gd")
const ManifestScan = preload("session/manifest_scan.gd")
const PrivateLobbySession = preload("session/private_lobby_session.gd")
const LobbyPanel = preload("ui/private_lobby.tscn")
const OnlineButton = preload("ui/online_button.gd")

var _lobby_session: Node
var _lan_session: Node
var _manifest_scan: Reference
var _manifest_error := ""
var _channels := {}
var _bindings := {}
var _next_bind := 0
var _last_bound_owner := 0
var _last_bound_room := 0
var _dirty_bindings := {}
var _invitation_ui_pending := false


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _init() -> void:
	if ModLoaderStore.is_initializing and ModLoaderMod.get_mod_data_all().has(LOG_NAME):
		var extensions := ModLoaderMod.get_unpacked_dir() + LOG_NAME + "/extensions/"
		for script in ["progress_data.gd", "run_data.gd", "challenge_service.gd", "main_menu.gd", "base_selection.gd", "character_selection.gd", "difficulty_selection.gd", "pause_menu.gd"]:
			ModLoaderMod.install_script_extension(extensions + script)


func _ready() -> void:
	preload("translations/catalog.gd").install()
	add_to_group("NetPotatoSyncV1")
	call_deferred("netp_probe_report_steam_api")


func netp_register_channel(channel: String, schema: int) -> bool:
	if not PrivateLobbySession.CompatibilityManifest.ModState.valid_channel(channel, schema):
		return false
	if _channels.has(channel):
		return _channels[channel] == schema
	if _channels.size() >= PrivateLobbySession.CompatibilityManifest.ModState.MAX_CHANNELS:
		return false
	for session in [_lobby_session, _lan_session]:
		if is_instance_valid(session) and not session._idle_session():
			return false
	_channels[channel] = schema
	for session in [_lobby_session, _lan_session]:
		if is_instance_valid(session):
			session.local_manifest.channels = _channels.duplicate()
	return true


func netp_api_version() -> int:
	return NETP_API_VERSION


func netp_mark_appearance_dirty() -> bool:
	for session in [_lobby_session, _lan_session]:
		if session != null and session.checkpoints != null and session.checkpoints.player_stream != null:
			session.checkpoints.player_stream.mark_appearance_dirty()
			return true
	return false


func netp_api_contract() -> Dictionary:
	return {
		"api_version": NETP_API_VERSION,
		"protocol": "mod_state_v2",
		"transports": ["lan", "steam", "nat"],
		"max_players": PrivateLobbySession.MAX_PLAYERS,
		"max_channels": PrivateLobbySession.CompatibilityManifest.ModState.MAX_CHANNELS,
		"authoritative_host": true,
		"optional_channels": true,
		"event_driven_bindings": true,
		"network_diagnostics": true,
		"appearance_change_notification": true,
		"callbacks": ["netp_session_changed", "netp_manifest_ready", "netp_state_received", "netp_binding_error"]
	}


func netp_session_info() -> Dictionary:
	var session := _active_session()
	if session == null:
		return {"api_version": NETP_API_VERSION, "state": "offline"}
	return {
		"api_version": NETP_API_VERSION,
		"state": session.session_state(),
		"room_id": session.lobby_id,
		"local_player_id": session.local_player_id(),
		"room_owner_id": session.room_owner_id(),
		"transport": session.selected_link_mode()
	}


func netp_publish_state(channel: String, data: Dictionary) -> bool:
	var session := _active_session()
	if session != null:
		return session.mod_state.publish(session, channel, data)
	return false


func netp_read_state(channel: String) -> Dictionary:
	var session := _active_session()
	if session != null:
		return session.mod_state.read(channel)
	return {}


func netp_is_online() -> bool:
	return _active_session() != null


func netp_is_room_owner() -> bool:
	var session := _active_session()
	return session != null and session.is_room_owner()


func netp_local_player_id() -> int:
	var session := _active_session()
	return session.local_player_id() if session != null else 0


func netp_room_owner_id() -> int:
	var session := _active_session()
	return session.room_owner_id() if session != null else 0


func netp_peers() -> Array:
	var session := _active_session()
	return session.compatible_peers().duplicate() if session != null else []


func netp_bind_state(channel: String, schema: int, source: Object, getter: String, applier = null, setter := "", event_driven := false) -> bool:
	if not is_instance_valid(source) or getter.empty() or not source.has_method(getter):
		return false
	if applier != null and (not is_instance_valid(applier) or setter.empty() or not applier.has_method(setter)):
		return false
	if not netp_register_channel(channel, schema):
		return false
	_bindings[channel] = {"source": source, "getter": getter, "applier": applier, "setter": setter,
		"has_sample": false, "last_data": {}, "event_driven": event_driven}
	_dirty_bindings[channel] = true
	var session := _active_session()
	if applier != null and session != null and session.mod_state.latest.has(channel):
		applier.call(setter, session.mod_state.read(channel))
	return true


func netp_unbind_state(channel: String) -> void:
	_bindings.erase(channel)
	_dirty_bindings.erase(channel)


func netp_mark_state_dirty(channel: String) -> bool:
	if not _bindings.has(channel):
		return false
	_dirty_bindings[channel] = true
	return true


func netp_network_diagnostics() -> Dictionary:
	var session := _active_session()
	return session.network_stats() if session != null else {}


func _active_session() -> Node:
	for session in [_lobby_session, _lan_session]:
		if is_instance_valid(session) and session.lobby_id > 0:
			return session
	return null


func _forward_state(channel: String, data: Dictionary) -> void:
	var binding: Dictionary = _bindings.get(channel, {})
	if not binding.empty() and is_instance_valid(binding.get("applier")) and not netp_is_room_owner():
		binding.applier.call(binding.setter, data)
	emit_signal("netp_state_received", channel, data)


func _process(_delta: float) -> void:
	if _invitation_ui_pending:
		_present_steam_invitation()
	if _manifest_scan != null and _manifest_scan.advance():
		_finish_manifest_scan()
	if _manifest_scan != null or _bindings.empty():
		return
	_poll_bound_state(OS.get_ticks_msec())


func _poll_bound_state(now: int) -> void:
	var polling := now >= _next_bind
	if not polling and (_dirty_bindings.empty() or _last_bound_owner == 0):
		return
	if polling:
		_next_bind = now + BIND_INTERVAL_MS
	var session := _active_session()
	if session == null or not session.is_room_owner():
		_last_bound_owner = 0
		_last_bound_room = 0
		return
	var owner := netp_room_owner_id()
	if owner != _last_bound_owner or session.lobby_id != _last_bound_room:
		_last_bound_owner = owner
		_last_bound_room = session.lobby_id
		for binding in _bindings.values():
			binding["has_sample"] = false
			binding["resample"] = true
	for channel in _bindings.keys():
		var binding: Dictionary = _bindings.get(channel, {})
		if binding.empty() or (not _dirty_bindings.has(channel) and not binding.get("resample", false) and (binding.event_driven or not polling)):
			continue
		_dirty_bindings.erase(channel)
		binding["resample"] = false
		if not is_instance_valid(binding.source) or not binding.source.has_method(binding.getter):
			netp_unbind_state(channel)
			emit_signal("netp_binding_error", channel, "State source is no longer available.")
			continue
		var data = binding.source.call(binding.getter)
		if not _bindings.has(channel) or _bindings[channel] != binding:
			continue
		if not data is Dictionary:
			emit_signal("netp_binding_error", channel, "State getter must return a Dictionary.")
			continue
		if not binding.get("has_sample", false) or data != binding.get("last_data", {}):
			if netp_publish_state(channel, data):
				binding["last_data"] = data.duplicate(true)
				binding["has_sample"] = true
			else:
				emit_signal("netp_binding_error", channel, "State rejected; check channel registration, size and supported values.")


func _finish_manifest_scan() -> void:
	_manifest_error = _manifest_scan.error
	_manifest_scan.manifest.channels = _channels.duplicate()
	if _manifest_error.empty():
		if is_instance_valid(_lobby_session) and not _lobby_session.update_manifest(_manifest_scan.manifest):
			_manifest_error = "NETP_ERR_MANIFEST_CACHE"
		if is_instance_valid(_lan_session) and _lan_session != _lobby_session and not _lan_session.update_manifest(_manifest_scan.manifest):
			_manifest_error = "NETP_ERR_MANIFEST_CACHE"
	_manifest_scan = null
	emit_signal("netp_manifest_ready", _manifest_error)


# ══════════════════════════════════════════ Custom ══════════════════════════════════════════ #

func netp_mount_online_button(menu: Control, anchor: BaseButton) -> Button:
	var scene := get_tree().current_scene
	if scene == null or not (scene is TitleScreen or scene.filename == get_node("/root/MenuData").title_screen_scene):
		return null
	if not is_instance_valid(menu) or not is_instance_valid(anchor) or anchor.is_queued_for_deletion():
		return null
	if not (scene == menu or scene.is_a_parent_of(menu)) or not menu.is_a_parent_of(anchor):
		return null
	var container := anchor.get_parent()
	if not (container is BoxContainer or container is GridContainer) or not container.visible:
		return null
	var existing := menu.find_node("NetPotatoOnlineButton", true, false)
	if existing != null:
		return existing as OnlineButton
	var button := OnlineButton.new()
	button.name = "NetPotatoOnlineButton"
	button.netp_setup(self, is_instance_valid(_lobby_session) and _lobby_session.initialized)
	container.add_child(button)
	container.move_child(button, anchor.get_index() + 1)
	return button


func netp_open_lobby(scene: Node) -> PopupPanel:
	if not is_instance_valid(scene) or not scene.is_inside_tree():
		return null
	var existing := scene.get_node_or_null("NetPotatoLobby")
	if existing != null and existing.is_queued_for_deletion():
		existing.name = "NetPotatoLobbyClosing"
		existing = null
	if existing != null:
		if existing.get_node("Dock/Return").visible:
			existing.restore_room()
		elif not existing.visible:
			existing.open_fullscreen()
		return null
	if not is_instance_valid(_lobby_session) or not _lobby_session.initialized:
		return null
	var panel := LobbyPanel.instance() as PopupPanel
	scene.add_child(panel)
	panel.bind_session(_lobby_session, _manifest_scan, _lan_session, self, _manifest_error)
	var button := scene.find_node("NetPotatoOnlineButton", true, false)
	if button != null and button.has_method("netp_restore_focus"):
		panel.connect("popup_hide", button, "netp_restore_focus", [], CONNECT_DEFERRED)
		panel.connect("tree_exited", button, "netp_restore_focus", [], CONNECT_DEFERRED)
	panel.open_fullscreen()
	return panel


func netp_probe_report_steam_api(mods = null) -> void:
	if is_instance_valid(_lan_session):
		return
	if mods == null:
		mods = ModLoaderMod.get_mod_data_all()
	var manifest := LocalManifestProvider.build_local_manifest(get_node("/root/ProgressData"), mods)
	manifest.channels = _channels.duplicate()
	_manifest_scan = ManifestScan.new(manifest, mods)
	ModLoaderLog.info("Compatibility: game=%s loader=%s active_mods=%d" % [manifest.game_version, manifest.loader_version, manifest.mods.size()], LOG_NAME)
	_lan_session = PrivateLobbySession.new()
	_lan_session.name = "PrivateLanSession"
	add_child(_lan_session)
	_lan_session.connect("session_error", self, "netp_on_session_error")
	_lan_session.connect("mod_state_received", self, "_forward_state")
	_lan_session.initialize_lan(manifest)
	if not Engine.has_singleton("Steam"):
		ModLoaderLog.info("Steam unavailable; enabling private LAN sessions.", LOG_NAME)
		_lobby_session = _lan_session
		emit_signal("netp_session_changed", true)
		return

	var steam = Engine.get_singleton("Steam")
	ModLoaderLog.info(SteamApiInventory.describe_steam_api(steam), LOG_NAME)
	_lobby_session = PrivateLobbySession.new()
	_lobby_session.name = "PrivateLobbySession"
	_lobby_session.invitations.ready = false
	add_child(_lobby_session)
	_lobby_session.connect("steam_invitation_received", self, "netp_on_steam_invitation")
	_lobby_session.connect("session_error", self, "netp_on_session_error")
	_lobby_session.connect("mod_state_received", self, "_forward_state")
	if not _lobby_session.initialize_for_game(steam, get_node("/root/Platform").get_user_id(), manifest):
		ModLoaderLog.warning("Steam lobby unavailable; enabling private LAN sessions.", LOG_NAME)
		_lobby_session.queue_free()
		_lobby_session = _lan_session
	else:
		ModLoaderLog.info("Private Steam lobby adapter ready. Select Online Co-op on the main menu.", LOG_NAME)
	emit_signal("netp_session_changed", true)


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func netp_on_steam_invitation() -> void:
	_invitation_ui_pending = true
	_present_steam_invitation()


func _present_steam_invitation() -> void:
	var scene := get_tree().current_scene
	if scene == null or not (scene is TitleScreen or scene.filename == get_node("/root/MenuData").title_screen_scene):
		return
	if not is_instance_valid(_lobby_session) or not _lobby_session.initialized:
		return
	_invitation_ui_pending = false
	netp_open_lobby(scene)

func netp_on_session_error(message: String) -> void:
	ModLoaderLog.warning(message, LOG_NAME)
