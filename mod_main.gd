extends Node

const LOG_NAME := "Yoko-NetPotatoProbe"
const SteamApiInventory = preload("steam_api_inventory.gd")
const LocalManifestProvider = preload("session/local_manifest_provider.gd")
const ManifestScan = preload("session/manifest_scan.gd")
const PrivateLobbySession = preload("session/private_lobby_session.gd")
const LobbyPanel = preload("ui/private_lobby.tscn")

var _lobby_session: Node


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _init() -> void:
	if ModLoaderStore.is_initializing and ModLoaderMod.get_mod_data_all().has(LOG_NAME):
		var extensions := ModLoaderMod.get_unpacked_dir() + LOG_NAME + "/extensions/"
		for script in ["progress_data.gd", "run_data.gd", "challenge_service.gd"]:
			ModLoaderMod.install_script_extension(extensions + script)


func _ready() -> void:
	set_process_unhandled_key_input(false)
	call_deferred("netp_probe_report_steam_api")


func _unhandled_key_input(event: InputEventKey) -> void:
	if not event.pressed or event.echo or event.scancode != KEY_F6 or event.is_action("open_bug_report"):
		return
	var scene := get_tree().current_scene
	if scene == null or scene.filename != "res://ui/menus/title_screen/title_screen.tscn":
		return
	if get_viewport().gui_has_modal_stack() or scene.has_node("NetPotatoLobby"):
		return
	var menu := scene.get_node_or_null("Menus/MainMenu")
	if menu == null or not menu.is_visible_in_tree():
		return
	get_tree().set_input_as_handled()
	netp_open_lobby(scene, ModLoaderMod.get_mod_data_all())


# ══════════════════════════════════════════ Custom ══════════════════════════════════════════ #

func netp_open_lobby(scene: Node, mods: Dictionary) -> PopupPanel:
	if scene.has_node("NetPotatoLobby") or not is_instance_valid(_lobby_session) or not _lobby_session.initialized:
		return null
	var manifest := LocalManifestProvider.build_local_manifest(get_node("/root/ProgressData"), mods)
	var panel := LobbyPanel.instance() as PopupPanel
	scene.add_child(panel)
	panel.bind_session(_lobby_session, ManifestScan.new(manifest, mods))
	panel.popup_centered()
	return panel


func netp_probe_report_steam_api() -> void:
	var manifest := LocalManifestProvider.build_local_manifest(get_node("/root/ProgressData"), ModLoaderMod.get_mod_data_all())
	ModLoaderLog.info("Compatibility: game=%s loader=%s active_mods=%d" % [manifest.game_version, manifest.loader_version, manifest.mods.size()], LOG_NAME)
	if not Engine.has_singleton("Steam"):
		ModLoaderLog.warning("Steam singleton unavailable. Launch the Steam build to inspect its API.", LOG_NAME)
		return

	var steam = Engine.get_singleton("Steam")
	ModLoaderLog.info(SteamApiInventory.describe_steam_api(steam), LOG_NAME)
	_lobby_session = PrivateLobbySession.new()
	_lobby_session.name = "PrivateLobbySession"
	add_child(_lobby_session)
	_lobby_session.connect("session_error", self, "netp_on_session_error")
	if not _lobby_session.initialize_for_game(steam, get_node("/root/Platform").get_user_id(), manifest):
		ModLoaderLog.warning("Private Steam lobby capability unavailable; online session remains disabled.", LOG_NAME)
		_lobby_session.queue_free()
		_lobby_session = null
		return
	set_process_unhandled_key_input(true)
	ModLoaderLog.info("Private Steam lobby adapter ready. Press F6 on the main menu to test.", LOG_NAME)


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func netp_on_session_error(message: String) -> void:
	ModLoaderLog.warning(message, LOG_NAME)
