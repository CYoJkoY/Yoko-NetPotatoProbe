extends Node

signal netp_session_changed(available)
signal netp_manifest_ready(error)

const LOG_NAME := "Yoko-NetPotatoProbe"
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


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _init() -> void:
	if ModLoaderStore.is_initializing and ModLoaderMod.get_mod_data_all().has(LOG_NAME):
		var extensions := ModLoaderMod.get_unpacked_dir() + LOG_NAME + "/extensions/"
		for script in ["progress_data.gd", "run_data.gd", "challenge_service.gd", "main_menu.gd"]:
			ModLoaderMod.install_script_extension(extensions + script)


func _ready() -> void:
	call_deferred("netp_probe_report_steam_api")


func _process(_delta: float) -> void:
	if _manifest_scan == null or not _manifest_scan.advance():
		return
	_manifest_error = _manifest_scan.error
	if _manifest_error.empty():
		if is_instance_valid(_lobby_session) and not _lobby_session.update_manifest(_manifest_scan.manifest):
			_manifest_error = "无法应用启动时缓存的 Mod 清单。"
		if is_instance_valid(_lan_session) and _lan_session != _lobby_session and not _lan_session.update_manifest(_manifest_scan.manifest):
			_manifest_error = "无法应用启动时缓存的 Mod 清单。"
	_manifest_scan = null
	set_process(false)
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
	if scene.has_node("NetPotatoLobby") or not is_instance_valid(_lobby_session) or not _lobby_session.initialized:
		return null
	var panel := LobbyPanel.instance() as PopupPanel
	scene.add_child(panel)
	panel.bind_session(_lobby_session, _manifest_scan, _lan_session, self, _manifest_error)
	panel.popup_centered()
	return panel


func netp_probe_report_steam_api(mods = null) -> void:
	if is_instance_valid(_lan_session):
		return
	if mods == null:
		mods = ModLoaderMod.get_mod_data_all()
	var manifest := LocalManifestProvider.build_local_manifest(get_node("/root/ProgressData"), mods)
	_manifest_scan = ManifestScan.new(manifest, mods)
	ModLoaderLog.info("Compatibility: game=%s loader=%s active_mods=%d" % [manifest.game_version, manifest.loader_version, manifest.mods.size()], LOG_NAME)
	_lan_session = PrivateLobbySession.new()
	_lan_session.name = "PrivateLanSession"
	add_child(_lan_session)
	_lan_session.connect("session_error", self, "netp_on_session_error")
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
	add_child(_lobby_session)
	_lobby_session.connect("session_error", self, "netp_on_session_error")
	if not _lobby_session.initialize_for_game(steam, get_node("/root/Platform").get_user_id(), manifest):
		ModLoaderLog.warning("Steam lobby unavailable; enabling private LAN sessions.", LOG_NAME)
		_lobby_session.queue_free()
		_lobby_session = _lan_session
	else:
		ModLoaderLog.info("Private Steam lobby adapter ready. Select Online Co-op on the main menu.", LOG_NAME)
	emit_signal("netp_session_changed", true)


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func netp_on_session_error(message: String) -> void:
	ModLoaderLog.warning(message, LOG_NAME)
