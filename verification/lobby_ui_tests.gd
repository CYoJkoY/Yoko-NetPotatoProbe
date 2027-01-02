extends SceneTree

const SessionTests = preload("private_lobby_session_tests.gd")
const PrivateLobbySession = preload("../session/private_lobby_session.gd")
const CompatibilityManifest = preload("../session/compatibility_manifest.gd")
const SyncApi = preload("../session/netpotato_api.gd")
const I18n = preload("../translations/catalog.gd")
const InvitationTests = preload("invitation_ticket_tests.gd")

class FriendSteam:
	extends InvitationTests.InviteSteam
	var friends := [76561198000000031, 76561198000000032]

	func getFriendCount(_flags: int) -> int:
		return friends.size()

	func getFriendByIndex(index: int, _flags: int) -> int:
		return friends[index]

var received_state := {}
var sampled_states := 0

signal netp_session_changed(available)


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _init() -> void:
	call_deferred("netp_run_test")


func sample_state() -> Dictionary:
	sampled_states += 1
	return {"wave": 3}


func invalid_state() -> Array:
	return []


func binding_error(channel: String, reason: String) -> void:
	received_state["binding_error"] = {"channel": channel, "reason": reason}


func receive_state(channel: String, data: Dictionary) -> void:
	received_state[channel] = data


func apply_bound_state(data: Dictionary) -> void:
	received_state["bound"] = data


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_send_key(key: int) -> void:
	var event := InputEventKey.new()
	event.scancode = key
	event.physical_scancode = key
	event.pressed = true
	get_root().unhandled_input(event)


func netp_capture(path: String) -> void:
	yield(self, "idle_frame")
	yield(VisualServer, "frame_post_draw")
	var image := get_root().get_texture().get_data()
	image.flip_y()
	assert(image.save_png(path) == OK)


func netp_click(button: Button) -> void:
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var ancestor := button.get_parent()
	while ancestor != null:
		if ancestor is ScrollContainer:
			ancestor.ensure_control_visible(button)
			yield(self, "idle_frame")
			yield(self, "idle_frame")
			assert(ancestor.get_global_rect().has_point(button.get_global_rect().get_center()))
		ancestor = ancestor.get_parent()
	for pressed in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = BUTTON_LEFT
		event.button_mask = BUTTON_MASK_LEFT if pressed else 0
		event.position = get_root().get_final_transform().xform(button.get_global_rect().get_center())
		event.global_position = event.position
		event.pressed = pressed
		Input.parse_input_event(event)
		yield(self, "idle_frame")


func netp_spectator_key(code: int) -> void:
	for pressed in [true, false]:
		var key := InputEventKey.new()
		key.scancode = code
		key.pressed = pressed
		Input.parse_input_event(key)
		yield(self, "idle_frame")


func netp_accept(pressed: bool) -> void:
	var event := InputEventAction.new()
	event.action = "ui_accept"
	event.pressed = pressed
	Input.parse_input_event(event)


func netp_run_test() -> void:
	create_timer(60.0).connect("timeout", self, "quit", [1])
	get_root().get_node("DebugService").disable_saving = true
	if OS.get_cmdline_args().has("--disable-mods"):
		load("res://mods-unpacked/Yoko-NetPotatoProbe/verification/isolated_ui_fixture.gd").mount(self)
	var scene := Control.new()
	get_root().add_child(scene)
	set_current_scene(scene)
	yield(self, "idle_frame")
	assert(not Engine.has_singleton("Steam"))
	var entry := get_root().get_node_or_null("ModLoader/Yoko-NetPotatoProbe")
	if entry == null:
		print("NetPotatoProbe: FAIL: lobby UI test requires Mod Loader and Yoko-NetPotatoProbe enabled")
		quit(1)
		return
	assert(not entry.is_processing_unhandled_key_input())
	assert(is_instance_valid(entry._lobby_session))
	assert(entry._lobby_session == entry._lan_session and entry._lan_session.initialized)
	assert(entry._lan_session.lan.socket == null and entry._lan_session._discovery.socket == null)
	var lan_session: Node = entry._lan_session
	entry._lobby_session = null
	scene.theme = load("res://resources/themes/base_theme.tres")
	scene.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	var menu_scene := load("res://ui/menus/pages/main_menu.tscn") as PackedScene
	var offline := menu_scene.instance()
	scene.add_child(offline)
	yield(self, "idle_frame")
	assert(offline.find_node("NetPotatoOnlineButton", true, false) == null)
	var menu_data := get_root().get_node("MenuData")
	var title_path: String = menu_data.title_screen_scene
	menu_data.title_screen_scene = "res://custom_title_screen.tscn"
	scene.filename = menu_data.title_screen_scene
	offline.start_button.hide()
	offline.netp_add_online_button()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var unavailable := offline.find_node("NetPotatoOnlineButton", true, false) as Button
	assert(unavailable != null and unavailable.disabled and unavailable.focus_mode == Control.FOCUS_NONE)
	assert(unavailable.get_index() == offline.options_button.get_index() + 1)
	assert("networking" in unavailable.hint_tooltip)
	yield(netp_click(unavailable), "completed")
	assert(not scene.has_node("NetPotatoLobby"))
	offline.free()
	entry._lan_session = lan_session
	menu_data.title_screen_scene = title_path
	scene.filename = title_path
	var steam := FriendSteam.new()
	steam.local_id = 76561198000000001
	steam.owner_id = steam.local_id
	steam.connection = {"connection_active": 1, "using_relay": 1}
	var session := PrivateLobbySession.new()
	session.practice_folder = ""
	session.block_list.folder = "user://netp-ui-block-%s-%s" % [OS.get_process_id(), OS.get_ticks_usec()]
	if not OS.get_environment("NETPOTATO_TEST_BLOCK_DIR").empty():
		session.block_list.folder = OS.get_environment("NETPOTATO_TEST_BLOCK_DIR")
	assert(session.initialize_for_game(steam, str(steam.local_id), lan_session.local_manifest))
	session.set_process(false)
	assert(session._direct_enabled)
	session._direct_enabled = false
	entry.add_child(session)
	entry._lobby_session = session
	assert(SyncApi.available() and not SyncApi.is_online())
	assert(SyncApi.connect_state(self, "receive_state") and SyncApi.connect_state(self, "receive_state"))
	assert(SyncApi.bind_state("Example_Wave", 1, self, "sample_state"))
	assert(not SyncApi.register_channel("Example_Wave", 2))
	entry._forward_state("Example_Wave", sample_state())
	assert(received_state.Example_Wave.wave == 3)
	entry.emit_signal("netp_session_changed", true)
	var menus := Control.new()
	menus.name = "CustomMenus"
	scene.add_child(menus)
	menus.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	var main := menu_scene.instance()
	menus.add_child(main)
	var start := main.start_button as Button
	var column := start.get_parent()
	var extra := Button.new()
	extra.name = "OtherModButton"
	extra.text = "Other Mod"
	column.add_child(extra)
	column.move_child(extra, start.get_index() + 1)
	extra.focus_neighbour_bottom = extra.get_path_to(start)
	extra.connect("pressed", extra, "hide")
	start.grab_focus()
	var count := column.get_child_count()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var button := column.get_node("NetPotatoOnlineButton") as Button
	assert(button != null and not button.disabled and button.is_visible_in_tree())
	entry.emit_signal("netp_session_changed", false)
	assert(button.disabled and button.focus_mode == Control.FOCUS_NONE)
	entry.emit_signal("netp_session_changed", true)
	assert(not button.disabled and button.focus_mode == Control.FOCUS_ALL)
	assert(button.get_index() == start.get_index() + 1 and start.has_focus())
	assert(netp_rect_contains(get_root().get_visible_rect(), button.get_global_rect()))
	assert(not button.get_global_rect().intersects(extra.get_global_rect()))
	assert(not button.get_global_rect().intersects(start.get_global_rect()))
	main.netp_add_online_button()
	assert(column.get_child_count() == count + 1)
	assert(extra.focus_neighbour_bottom == extra.get_path_to(start))
	yield(netp_click(extra), "completed")
	if extra.visible or scene.has_node("NetPotatoLobby"):
		print("NetPotatoProbe: FAIL: custom button click at ", extra.get_global_rect(), " focus: ", extra.get_focus_owner(), " viewport: ", get_root().get_final_transform())
		quit(1)
		return
	extra.show()
	main.hide()
	button.netp_open_private_lobby()
	assert(not scene.has_node("NetPotatoLobby"))
	main.show()
	var other_popup := PopupPanel.new()
	scene.add_child(other_popup)
	other_popup.popup_centered(Vector2(200, 100))
	button.netp_open_private_lobby()
	assert(not scene.has_node("NetPotatoLobby"))
	other_popup.hide()
	other_popup.free()
	assert(main.is_visible_in_tree() and not entry.is_processing_unhandled_key_input())
	assert(not get_root().gui_has_modal_stack() and get_current_scene() == scene)
	netp_send_key(KEY_F6)
	netp_send_key(KEY_F7)
	netp_send_key(KEY_F8)
	assert(not scene.has_node("NetPotatoLobby"))
	scene.filename = "res://invitation_startup_pending.tscn"
	entry.netp_on_steam_invitation()
	assert(entry._invitation_ui_pending and not scene.has_node("NetPotatoLobby"))
	scene.filename = title_path
	entry._present_steam_invitation()
	assert(not entry._invitation_ui_pending)
	yield(self, "idle_frame")
	var panel := scene.get_node("NetPotatoLobby")
	assert(panel.rect_scale.y < 1.0 and panel.get_node("RestoreTween").is_active())
	panel.get_node("RestoreTween").seek(0.13)
	assert(panel.get_node("Dock/Beam").visible and panel.rect_scale.x > panel.rect_scale.y)
	yield(create_timer(0.4), "timeout")
	assert(panel.rect_scale == Vector2.ONE and panel.modulate.a == 1.0 and not panel.get_node("Dock/Beam").visible)
	get_root().set_size_override(true, Vector2(1280, 720))
	yield(self, "idle_frame")
	panel.fit_layout()
	assert(panel.visible and get_root().gui_has_modal_stack())
	assert(entry.netp_open_lobby(scene) == null)
	print("NetPotatoProbe: native menu, offline state, other Mod controls and UI accept passed")
	assert(button.align == Button.ALIGN_LEFT and panel.scan == entry._manifest_scan)
	var scan_started := OS.get_ticks_msec()
	while panel.scan != null:
		if OS.get_ticks_msec() - scan_started > 45000:
			print("NetPotatoProbe: FAIL: manifest scan timed out after ", panel.scan.index, " of ", panel.scan.manifest.mods.size(), " Mods")
			quit(1)
			return
		assert(not panel.get_node("Frame/Body/Layout/Actions/Create").visible)
		yield(self, "idle_frame")
	assert(panel.scan_error.empty() and panel.get_node("Frame/Body/Layout/Actions/Create").visible)
	var layout := panel.get_node("Frame/Body/Layout")
	assert(panel.get_node("Frame/Header/Heading").align == Label.ALIGN_LEFT)
	assert(panel.get_node("Frame/Header/Heading").text == I18n.text("NETP_PRIVATE_ROOM"))
	assert(layout.get_node("RoomSection").get_index() < layout.get_node("PlayersSection").get_index())
	assert(layout.get_node("PlayersSection").get_index() < layout.get_node("InviteSection").get_index())
	assert(layout.get_node("InviteSection").get_index() < layout.get_node("RoomActionsSection").get_index())
	assert(panel.get_node("Frame/Header/Intro").text == I18n.text("NETP_ROOM_INTRO"))
	var popup_bounds: Rect2 = panel.get_global_rect()
	var scroll_bounds: Rect2 = panel.get_node("Frame/Body").get_global_rect()
	assert(popup_bounds.position.x >= 16 and popup_bounds.position.y >= 16)
	assert(popup_bounds.get_center().distance_to(get_root().get_visible_rect().get_center()) <= 1)
	assert(scroll_bounds.position.x >= popup_bounds.position.x + 20 and scroll_bounds.position.y > popup_bounds.position.y + 40)
	assert(scroll_bounds.end.x <= popup_bounds.end.x - 20 and scroll_bounds.end.y < popup_bounds.end.y - 54)
	assert(panel.get_node("Frame/Body").follow_focus)
	assert(session.local_manifest.mods.size() > 0)
	for mod_entry in session.local_manifest.mods:
		assert(mod_entry.content.length() == 64)
	print("NetPotatoProbe: reused startup manifest for ", session.local_manifest.mods.size(), " active Mods in ms: ", OS.get_ticks_msec() - scan_started)
	assert(steam.created_limit == 0)
	assert(not layout.has_node("Key") and not layout.has_node("Peer"))
	assert(panel.get_node("Frame/Body/Layout/Actions/JoinInvitation").is_visible_in_tree())
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(netp_buttons_fit(panel, panel))
	var member_notice := layout.get_node("MemberNotice")
	assert(member_notice.is_visible_in_tree() and member_notice.rect_size.x >= 700)
	assert(member_notice.get_line_count() <= 3)
	assert(layout.get_node("Members").get_child_count() == 1)
	assert(panel.get_node("Frame/Header/Intro").get_line_count() <= 2)
	assert(layout.get_node("PlayersSection").get_stylebox("normal") is StyleBoxEmpty)
	assert(layout.get_node("PlayersDivider").is_visible_in_tree())
	var idle_capture := OS.get_environment("NETPOTATO_IDLE_CAPTURE")
	if not idle_capture.empty():
		yield(netp_capture(idle_capture), "completed")
	print("NetPotatoProbe: full-width Chinese hints and native section styling passed")
	panel.on_create_pressed()
	assert(steam.created_limit == 8 and steam.created_type == 0)
	session.on_lobby_created(1, 700)
	steam.members.append(steam.local_id)
	assert(SyncApi.is_room_owner() and SyncApi.room_owner_id() == steam.local_id)
	assert(not SyncApi.register_channel("Late_Channel", 1))
	entry._next_bind = 0
	entry._poll_bound_state(OS.get_ticks_msec())
	assert(SyncApi.read("Example_Wave").wave == 3)
	assert(SyncApi.bind_state("Example_Wave", 1, self, "sample_state", self, "apply_bound_state"))
	assert(received_state.bound.wave == 3)
	received_state.erase("bound")
	steam.owner_id = 200
	assert(SyncApi.bind_state("Example_Wave", 1, self, "sample_state", self, "apply_bound_state"))
	assert(received_state.bound.wave == 3)
	steam.owner_id = steam.local_id
	assert(SyncApi.contract().event_driven_bindings)
	assert(SyncApi.bind_state("Example_Wave", 1, self, "sample_state", self, "apply_bound_state", true))
	entry._poll_bound_state(2000)
	var revision: int = session.mod_state.latest["Example_Wave"].revision
	entry._poll_bound_state(2300)
	assert(session.mod_state.latest["Example_Wave"].revision == revision)
	assert(SyncApi.mark_state_dirty("Example_Wave"))
	entry._poll_bound_state(2301)
	assert(not entry._dirty_bindings.has("Example_Wave") and session.mod_state.latest["Example_Wave"].revision == revision)
	entry._last_bound_room = -1
	entry._next_bind = 0
	var samples_before := sampled_states
	entry._poll_bound_state(2600)
	assert(sampled_states == samples_before + 1)
	assert(session.mod_state.latest["Example_Wave"].revision == revision)
	assert(SyncApi.network_diagnostics().has("receive"))
	entry.connect("netp_binding_error", self, "binding_error")
	assert(SyncApi.bind_state("Example_Wave", 1, self, "invalid_state", null, "", true))
	entry._poll_bound_state(2601)
	assert(received_state.binding_error.channel == "Example_Wave")
	assert("Dictionary" in received_state.binding_error.reason)
	entry.disconnect("netp_binding_error", self, "binding_error")
	SyncApi.unbind_state("Example_Wave")
	assert(not SyncApi.mark_state_dirty("Example_Wave"))
	print("NetPotatoProbe: PASS event-driven bindings, equal-state suppression, room resample, diagnostics, invalid data and unbind")
	print("NetPotatoProbe: external Mod API registration, binding and notification passed")
	panel.refresh()
	var rotate := panel.get_node("Frame/Body/Layout/OwnerKey/Rotate")
	var copy_invitation := panel.get_node("Frame/Body/Layout/OwnerKey/CopyInvitation")
	var initial_key: String = session.owner_key()
	assert(not rotate.disabled)
	assert(copy_invitation.is_connected("pressed", panel, "on_copy_invitation_pressed"))
	assert(not panel.has_node("Frame/Body/Layout/OwnerKey/Reveal"))
	assert(not panel.has_node("Frame/Body/Layout/OwnerKey/Value"))
	assert(rotate.is_connected("pressed", panel, "on_rotate_invitation_pressed"))
	panel.on_rotate_invitation_pressed()
	assert(session.owner_key() != initial_key)
	var readings := [1234, 50, 51, 100, 101, 200, 201]
	panel.refresh()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(not copy_invitation.is_visible_in_tree() and not rotate.is_visible_in_tree())
	assert(netp_buttons_fit(panel, panel))
	print("NetPotatoProbe: legacy invitation controls are replaced by the invitation tile")
	var seats := layout.get_node("Members")
	assert(not seats.invite.visible and seats.get_child(0).peer_id == steam.local_id)
	for seat in seats.get_children():
		if seat != seats.invite and seat.peer_id == 0:
			assert(seat.visible and seat.invite.visible and seat.invite.plus.texture != null)
			assert(seat.invite.plus.rect_size.x <= 32)
	var empty_capture := OS.get_environment("NETPOTATO_EMPTY_CAPTURE")
	if not empty_capture.empty():
		session.lobby_presence.poll(session, OS.get_ticks_msec())
		panel.refresh()
		yield(netp_capture(empty_capture), "completed")
	var vacant := seats.get_child(1)
	var invite_button: Button = vacant.invite
	var motion := InputEventMouseMotion.new()
	motion.position = get_root().get_final_transform().xform(invite_button.get_global_rect().get_center())
	motion.global_position = motion.position
	Input.parse_input_event(motion)
	assert(invite_button.is_connected("mouse_entered", invite_button, "_hover"))
	assert(invite_button.is_connected("mouse_exited", invite_button, "_hover"))
	invite_button.grab_focus()
	yield(create_timer(0.32), "timeout")
	assert(abs(vacant.invite.plus.rect_rotation - 90) < 1)
	motion = InputEventMouseMotion.new()
	motion.position = Vector2.ZERO
	motion.global_position = motion.position
	Input.parse_input_event(motion)
	invite_button.release_focus()
	yield(create_timer(0.32), "timeout")
	assert(abs(vacant.invite.plus.rect_rotation) < 1)
	yield(netp_click(invite_button), "completed")
	yield(self, "idle_frame")
	var invitations: PopupPanel = panel.invitation_dialog
	assert(invitations.visible and invitations.choices.visible and not invitations.friends.visible)
	invitations.show_friends()
	assert(invitations.list.get_item_count() == 2)
	invitations.list.select(0, false)
	invitations.list.select(1, false)
	panel.profiles.on_avatar_loaded(invitations.peers[0], 1, PoolByteArray([255, 255, 255, 255]))
	assert(invitations.list.get_item_icon(0) != null)
	assert(invitations.list.is_selected(0) and invitations.list.is_selected(1))
	invitations.send_friends()
	assert(steam.invites.size() == 2)
	invitations.show_code()
	yield(netp_invitation_numbers(invitations), "completed")
	yield(netp_invitation_layout(invitations), "completed")
	invitations.minutes.value = 2
	invitations.uses.value = 3
	var generated_code: String = invitations.copy_code()
	var ticket := session.InvitationCode.decode(generated_code)
	assert(ticket.ticket and session.invitations.tickets[ticket.secret].uses == 3)
	assert(abs(session.invitations.tickets[ticket.secret].expires - OS.get_unix_time() - 120) <= 1)
	var clipboard_available: bool = OS.clipboard == generated_code
	assert(invitations.notice.text in [I18n.text("NETP_CODE_COPIED"), I18n.text("NETP_CLIPBOARD_FAILED")])
	var invite_close: Button = invitations.get_child(0).get_child(0).get_children().back()
	yield(self, "idle_frame")
	yield(netp_click(invite_close), "completed")
	assert(not invitations.visible)
	assert(session.lobby_id > 0 and panel.visible)
	print("NetPotatoProbe: PASS invitation close responds to actual pointer input without leaving the room")
	if clipboard_available:
		assert(OS.clipboard == generated_code)
	else:
		print("NetPotatoProbe: SKIP OS clipboard persistence; unavailable, localized failure notice verified")
	OS.clipboard = ""
	invitations.revoke_codes()
	assert(session.invitations.tickets.empty())
	print("NetPotatoProbe: PASS eight portrait seats, bounded rotating invite icon, multi-friend selection and configurable expiring codes")
	for number in range(1, 8):
		var peer_id := steam.local_id + number
		steam.members.append(peer_id)
		SessionTests.netp_offer(session, peer_id)
		session._handle_payload(peer_id, SessionTests.netp_decision(session, peer_id))
		session.peer_states[peer_id].probe.rtt_ms = readings[number - 1]
	panel.refresh()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(rotate.disabled)
	var members := panel.get_node("Frame/Body/Layout/Members")
	assert(members is Container and members.get_child_count() == 9)
	assert(not members.invite.visible)
	assert(members.get_child(0).owner_state and members.get_child(0).peer_id == steam.local_id)
	assert(not members.get_child(0).controls.visible and members.get_child(1).controls.visible)
	assert(members.get_child(1).portrait.texture != null)
	session.lobby_presence.poll(session, max(OS.get_ticks_msec(), session.lobby_presence.next_sample))
	var prepared_row := members.get_child(1)
	assert(session.lobby_presence.seats.has(prepared_row.peer_id))
	var readiness_button: Button = prepared_row.status
	var body: ScrollContainer = panel.get_node("Frame/Body")
	print("NetPotatoProbe: readiness pointer target before scrolling ", readiness_button.get_global_rect(), " within ", body.get_global_rect())
	yield(netp_click(readiness_button), "completed")
	panel.refresh()
	if not session.lobby_presence.ready(prepared_row.peer_id):
		printerr("Readiness click failed: ", readiness_button.get_global_rect(), " disabled=", readiness_button.disabled, " seat=", session.lobby_presence.seats.get(prepared_row.peer_id), " card=", prepared_row.get_global_rect(), " focus=", readiness_button.has_focus(), " peer=", prepared_row.peer_id)
		quit(1)
		return
	assert(session.lobby_presence.ready(prepared_row.peer_id))
	assert(prepared_row.border == prepared_row.GREEN and prepared_row.flow.visible)
	assert(prepared_row.status.text == I18n.text("NETP_SEAT_READY"))
	assert(prepared_row.status.disabled)
	assert(not prepared_row.status.has_focus())
	assert(prepared_row.status.get_stylebox("disabled") == preload("res://resources/themes/button_styles/button_normal.tres"))
	print("NetPotatoProbe: PASS scrolled readiness pointer input, green state, native disabled style and released focus")
	session.lobby_presence.seats[prepared_row.peer_id].offline_since = OS.get_ticks_msec()
	panel.refresh()
	assert(prepared_row.border == prepared_row.RED and prepared_row.flow.visible)
	assert(prepared_row.status.disabled and not prepared_row.kick.disabled)
	assert(prepared_row.status.text == I18n.text("NETP_SEAT_DISCONNECTED"))
	var offline_capture := OS.get_environment("NETPOTATO_OFFLINE_CAPTURE")
	if not offline_capture.empty():
		yield(netp_capture(offline_capture), "completed")
	session.lobby_presence.seats[prepared_row.peer_id].offline_since = -1
	panel.refresh()
	assert(steam.avatar_requests.size() == 8 + steam.friends.size())
	for member in steam.members:
		assert(steam.avatar_requests.count(member) == 1)
	var blocked_id := int(steam.local_id) + 90
	assert(session.block_list.change(blocked_id, true, "Blocked player"))
	panel.on_block_list_pressed()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var popup := panel.get_node("BlockList")
	var blocked_rows := popup.get_node("Content/Scroll/Rows")
	assert(popup.visible and blocked_rows.get_child_count() == 1)
	var blocked := blocked_rows.get_child(0)
	assert(blocked.get_node("Avatar").texture != null)
	assert(str(blocked_id) in blocked.get_child(1).get_child(1).text)
	assert(netp_rect_contains(popup.get_global_rect(), blocked.get_child(2).get_global_rect()))
	yield(netp_click(blocked.get_child(2)), "completed")
	yield(self, "idle_frame")
	assert(not session.block_list.contains(blocked_id) and blocked_rows.get_child_count() == 0)
	popup.hide()
	var directory := Directory.new()
	print("NetPotatoProbe: PASS Steam block list avatar, ID and unblock button")
	var choice := layout.get_node("RouteChoice")
	assert(choice.is_visible_in_tree() and choice.get_item_count() == 4)
	assert(session.link_modes() == ["lan", "steam", "nat"])
	assert(choice.is_connected("item_selected", panel, "on_route_selected"))
	for index in [3, 1, 2, 0]:
		panel.on_route_selected(index)
		assert(session.link_preference() == PrivateLobbySession.LinkRouter.PREFERENCES[index])
	var route_summary := I18n.text("NETP_ROUTE_READINGS") % ["—", str(readings[0]), "—"]
	assert(route_summary in members.get_child(1).latency.hint_tooltip)
	print("NetPotatoProbe: route choices and pending measurements passed")
	var original_rows := members.get_children()
	for _iteration in range(20):
		panel.refresh()
	assert(members.get_children() == original_rows)
	for row in members.get_children():
		if row == members.invite:
			continue
		var reading: int = 0 if row.owner_state else readings[row.get_index() - 1]
		assert(row.latency.get_node("Milliseconds").text == "%d ms" % reading)
		assert(row.latency.state == row.latency.signal_state(reading))
		assert(netp_rect_contains(layout.get_global_rect(), row.get_global_rect()))
		assert(netp_rect_contains(row.get_global_rect(), row.latency.get_node("Milliseconds").get_global_rect()))
		assert(row.nickname.clip_text and row.nickname.get_line_count() == 1)
		assert(netp_rect_contains(row.get_global_rect(), row.latency.get_global_rect()))
		assert(row.card_style.border_width_left == row.card_style.border_width_right)
		assert(row.card_style.border_color == row.border)
		assert(row.latency.get_node("Milliseconds").get_color("font_color") != Color.white)
	assert(panel.get_node("Frame/Body/Layout/HostLatency/Milliseconds").text == "0 ms")
	assert(panel.get_node("Frame/Body/Layout/HostLatency").state == 0)
	assert(panel.get_node("Frame/Body").get_v_scrollbar().max_value > 0)
	for path in ["HostLatency", "Actions"]:
		assert(netp_rect_contains(layout.get_global_rect(), panel.get_node("Frame/Body/Layout/" + path).get_global_rect()))
	assert(netp_rect_contains(panel.get_global_rect(), panel.get_node("Frame/Footer").get_global_rect()))
	var capture := OS.get_environment("NETPOTATO_LOBBY_CAPTURE")
	if not capture.empty():
		yield(netp_capture(capture), "completed")
	var resume := panel.get_node("Frame/Body/Layout/Actions/Resume")
	assert(not resume.visible)
	assert(not panel.get_node("Frame/Body/Layout/Native").visible)
	print("NetPotatoProbe: simulated lobby bounds ", panel.get_global_rect(), " viewport ", get_root().get_visible_rect())
	assert(netp_rect_contains(get_root().get_visible_rect(), panel.get_global_rect()))
	var initial_viewport_size := get_root().get_visible_rect().size
	var live_panel = panel
	var live_layout = layout
	var live_members = members
	var live_copy = copy_invitation
	var live_rotate = rotate
	var layout_viewport := Viewport.new()
	layout_viewport.size = initial_viewport_size
	get_root().add_child(layout_viewport)
	panel = load("res://mods-unpacked/Yoko-NetPotatoProbe/ui/private_lobby.tscn").instance()
	layout_viewport.add_child(panel)
	panel.bind_session(session)
	layout = panel.get_node("Frame/Body/Layout")
	members = layout.get_node("Members")
	copy_invitation = layout.get_node("OwnerKey/CopyInvitation")
	rotate = layout.get_node("OwnerKey/Rotate")
	panel.open_fullscreen()
	panel.get_node("RestoreTween").remove_all()
	panel.rect_scale = Vector2.ONE
	panel.modulate.a = 1.0
	for viewport_size in [Vector2(800, 600), Vector2(1024, 720), Vector2(1280, 900), Vector2(1920, 1080)]:
		layout_viewport.size = viewport_size
		panel.fit_layout_for_size(viewport_size)
		for iteration in range(4):
			yield(self, "idle_frame")
		panel.fit_layout_for_size(viewport_size)
		yield(self, "idle_frame")
		print("NetPotatoProbe: inset resize ", viewport_size, " panel=", panel.get_global_rect())
		assert(netp_rect_contains(Rect2(Vector2.ZERO, viewport_size), panel.get_global_rect()))
		assert(panel.get_global_rect().get_center().distance_to(viewport_size / 2) <= 1)
		assert(panel.rect_position.x >= 16 and panel.rect_position.y >= 16)
		assert(netp_rect_contains(panel.get_global_rect(), panel.get_node("Frame/Footer").get_global_rect()))
		assert(abs(copy_invitation.rect_size.x - rotate.rect_size.x) <= 1.0)
		assert(panel.get_node("Frame/Body").get_h_scrollbar().max_value <= panel.get_node("Frame/Body").rect_size.x)
		assert(netp_buttons_fit(panel, panel))
		assert(members.get_child(0).rect_size.y >= 266)
		for row in members.get_children():
			if row == members.invite:
				continue
			assert(row.nickname.rect_size.x > 70 and row.nickname.get_line_count() == 1)
			if row.rect_size != members.get_child(0).rect_size:
				printerr("NetPotatoProbe: unequal seat ", row.get_index(), " size=", row.rect_size, " minimum=", row.get_combined_minimum_size(), " owner=", members.get_child(0).rect_size)
				quit(1)
				return
			assert(netp_rect_contains(row.get_global_rect(), row.status.get_global_rect()))
			assert(netp_rect_contains(row.get_global_rect(), row.latency.get_global_rect()))
			if not row.owner_state:
				assert(netp_rect_contains(row.get_global_rect(), row.block.get_global_rect()))
				assert(netp_rect_contains(row.get_global_rect(), row.kick.get_global_rect()))
			assert(netp_rect_contains(layout.get_global_rect(), row.get_global_rect()))
		assert(panel.get_node("Frame/Header/Intro").get_line_count() <= 2)
		print("NetPotatoProbe: tested viewport containment passed ", viewport_size)
	var previous_locale := TranslationServer.get_locale()
	for locale in I18n.LOCALES:
		TranslationServer.set_locale(locale)
		for viewport_size in [Vector2(800, 600), Vector2(1280, 900)]:
			layout_viewport.size = viewport_size
			panel.fit_layout_for_size(viewport_size)
			for iteration in range(4):
				yield(self, "idle_frame")
			panel.fit_layout_for_size(viewport_size)
			yield(self, "idle_frame")
			assert(panel.get_node("Frame/Header/Heading").text == I18n.text("NETP_PRIVATE_ROOM"))
			assert(layout.get_node("Actions/Practice").text == I18n.text("NETP_START"))
			assert(panel.get_node("Frame/Body").get_h_scrollbar().max_value <= panel.get_node("Frame/Body").rect_size.x)
			assert(netp_buttons_fit(panel, panel))
			assert(abs(copy_invitation.rect_size.x - rotate.rect_size.x) <= 1.0)
		print("NetPotatoProbe: localized lobby containment passed ", locale)
	TranslationServer.set_locale(previous_locale)
	panel.session = null
	panel.free()
	layout_viewport.queue_free()
	panel = live_panel
	layout = live_layout
	members = live_members
	copy_invitation = live_copy
	rotate = live_rotate
	panel.open_fullscreen()
	panel.get_node("RestoreTween").remove_all()
	panel.rect_scale = Vector2.ONE
	panel.modulate.a = 1.0
	panel.fit_layout()
	for iteration in range(4):
		yield(self, "idle_frame")
	panel.fit_layout()
	var layout_updates: int = panel.layout_updates
	var row = seats.get_child(0)
	var row_updates: int = row.refresh_count
	for iteration in range(100):
		panel.refresh()
		panel.fit_layout()
	assert(panel.layout_updates == layout_updates and row.refresh_count == row_updates)
	for iteration in range(4):
		yield(self, "idle_frame")
	var layout_checks: int = panel.layout_checks
	for iteration in range(8):
		panel.refresh()
		yield(self, "idle_frame")
	assert(panel.layout_checks == layout_checks)
	panel.request_layout()
	panel.request_layout()
	assert(panel._layout_pending)
	yield(self, "idle_frame")
	assert(panel.layout_checks == layout_checks + 1 and not panel._layout_pending)
	var cached_member := {"id": steam.local_id, "owner": true, "ready": true, "player_ready": false, "rtt_ms": 0, "timeout": false, "quality": {}}
	row.show_player(cached_member, true, false, panel.profiles, I18n.text("NETP_LOCAL"))
	row_updates = row.refresh_count
	for iteration in range(100):
		row.show_player(cached_member.duplicate(true), true, false, panel.profiles, I18n.text("NETP_LOCAL"))
	assert(row.refresh_count == row_updates)
	cached_member.player_ready = true
	row.show_player(cached_member, true, false, panel.profiles, I18n.text("NETP_LOCAL"))
	assert(row.refresh_count == row_updates + 1 and row.border == row.GREEN)
	cached_member.offline = true
	row.show_player(cached_member, true, false, panel.profiles, I18n.text("NETP_LOCAL"))
	assert(row.refresh_count == row_updates + 2 and row.border == row.RED)
	cached_member.offline = false
	cached_member.rtt_ms = 110
	row.show_player(cached_member, false, false, panel.profiles, I18n.text("NETP_LOCAL"))
	assert(row.refresh_count == row_updates + 3 and row.latency.get_node("Milliseconds").text == "110 ms")
	panel.refresh()
	assert(SyncApi.contract().appearance_change_notification)
	assert(not SyncApi.mark_appearance_dirty())
	print("NetPotatoProbe: PASS 100 unchanged lobby refreshes avoid seat mutation and layout; copied reports suppressed; ready, offline and RTT changes invalidate caches")
	if not capture.empty():
		yield(netp_capture(capture), "completed")
	assert(layout.get_node("Actions/Practice").text == I18n.text("NETP_START"))
	assert(not layout.get_node("Actions/Resume").visible)
	assert(session.start_practice())
	panel.refresh()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	var arena := panel.get_node("Frame/Body/Layout/Arena")
	assert(arena.visible and arena.live == session.live)
	assert(panel.get_node("Frame/Body/Layout/HostLatency").is_visible_in_tree())
	capture = OS.get_environment("NETPOTATO_PRACTICE_CAPTURE")
	if not capture.empty():
		yield(netp_capture(capture), "completed")
	assert(not resume.visible)
	assert(arena.potato != null and arena.alien != null and arena.pistol != null)
	assert(not members.visible and not layout.get_node("Actions/Blocked").visible)
	assert(netp_rect_contains(get_root().get_visible_rect(), panel.get_global_rect()))
	assert(netp_rect_contains(layout.get_global_rect(), arena.get_global_rect()))
	panel.get_node("Frame/Footer/Close").grab_focus()
	yield(self, "idle_frame")
	assert(panel.get_node("Frame/Footer/Close").has_focus())
	assert(netp_rect_contains(panel.get_global_rect(), panel.get_node("Frame/Footer").get_global_rect()))
	assert(arena.hud(OS.get_ticks_msec()) == I18n.text("NETP_PRACTICE_SYNC"))
	assert(session.live.frame.players.size() == 8)
	var local: Array = session.live.frame.players[session.live.player]
	var health: int = local[arena.Wave.HP]
	local[arena.Wave.HP] = 0
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(arena.ghost != null and session.live.movement == Vector2.ZERO)
	yield(netp_spectator_key(KEY_E), "completed")
	var watched = arena.ghost.target
	assert(watched != null and watched != session.live.player)
	yield(netp_spectator_key(KEY_E), "completed")
	assert(arena.ghost.target != watched)
	yield(netp_spectator_key(KEY_Q), "completed")
	assert(arena.ghost.target == watched)
	yield(netp_spectator_key(KEY_F), "completed")
	assert(arena.ghost.target == null and local[arena.Wave.HP] == 0)
	var left: Transform2D = arena.camera_transform(Vector2.ZERO)
	var right: Transform2D = arena.camera_transform(arena.WORLD.end)
	assert(left.x == right.x and left.y == right.y and left.origin != right.origin)
	assert(left.x.x == left.y.y and left.xform(arena.WORLD.end).x > arena.rect_size.x)
	local[arena.Wave.HP] = health
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(arena.ghost == null)
	print("NetPotatoProbe: PASS practice spectator keys, local framing and revival")
	var report: String = session.diagnostic_status(session.room_status())
	assert(report.count("relay:pong") == 7 and "epoch=1" in report and "present=8" in report)
	for member in steam.members:
		assert(not str(member) in report)
	print("NetPotatoProbe: simulated arena dimensions ", panel.rect_size)
	panel._show_arena(false)
	panel.refresh()
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	assert(not arena.visible and arena.live == null and members.visible)
	assert(session.live != null and session.lobby_id == 700)
	var dock := panel.get_node("Dock/Return") as Button
	var normal := dock.get_stylebox("normal") as StyleBoxFlat
	for state in ["hover", "pressed", "focus"]:
		var style := dock.get_stylebox(state) as StyleBoxFlat
		for side in [0, 1, 2, 3]:
			assert(style.get_corner_radius(side) == normal.get_corner_radius(side))
			assert(style.get_expand_margin(side) == normal.get_expand_margin(side))
			assert(style.get_border_width(side) == normal.get_border_width(side))
		assert(style.shadow_size <= normal.shadow_size)
	assert(dock.get_stylebox("hover").bg_color != normal.bg_color)
	var original_wave: Reference = session.live
	yield(netp_click(panel.get_node("Frame/Footer/Close")), "completed")
	yield(create_timer(0.09), "timeout")
	if not (panel.visible and not dock.visible and panel.rect_scale.x < 1.0 and panel.rect_scale.x > 0.08):
		printerr("NetPotatoProbe: collapse did not animate visible=", panel.visible, " dock=", dock.visible, " scale=", panel.rect_scale, " exiting=", panel._exiting, " pending=", panel.native_pending, " button=", panel.get_node("Frame/Footer/Close").get_global_rect(), " mouse=", panel.get_global_mouse_position())
		quit(1)
		return
	assert(panel.visible and not dock.visible and panel.rect_scale.x < 1.0 and panel.rect_scale.x > 0.08)
	assert(panel.get_global_transform().xform(panel.rect_size * 0.5).x > get_root().get_visible_rect().get_center().x)
	panel.leave_and_close()
	yield(create_timer(0.22), "timeout")
	yield(self, "idle_frame")
	assert(not panel.visible and dock.is_visible_in_tree() and not get_root().gui_has_modal_stack())
	assert(dock.get_node("Latency/Milliseconds").text == "0 ms" and not dock.get_node("Latency").get_child(0).visible)
	assert(dock.get_node("Latency").state == 0)
	assert(session.lobby_id == 700 and session.live == original_wave)
	var prior_host: String = original_wave.host
	steam.route_queries.clear()
	dock.get_node("Latency").refresh_host()
	assert(steam.route_queries.empty())
	original_wave.host = str(steam.local_id + 2)
	yield(create_timer(0.4), "timeout")
	assert(dock.get_node("Latency/Milliseconds").text == "50 ms" and dock.get_node("Latency").state == 0)
	assert(not steam.route_queries.empty())
	for queried_id in steam.route_queries:
		assert(queried_id == steam.local_id + 2)
	original_wave.host = prior_host
	dock.get_node("Latency").refresh_host()
	assert(dock.get_node("Latency/Milliseconds").text == "0 ms")
	print("NetPotatoProbe: PASS collapsed room tracks the current host")
	yield(netp_click(dock), "completed")
	yield(self, "idle_frame")
	assert(panel.visible and not dock.visible and panel.rect_scale.x < 1.0)
	yield(create_timer(0.35), "timeout")
	assert(panel.rect_scale == Vector2.ONE and panel.modulate.a == 1.0)
	assert(scene.get_node("NetPotatoLobby") == panel and not arena.visible and session.live == original_wave)
	var selected := members.get_child(1)
	var selected_id: int = selected.peer_id
	panel.get_node("Frame/Body").ensure_control_visible(selected.block)
	yield(self, "idle_frame")
	yield(netp_click(selected.block), "completed")
	assert(session.block_list.contains(selected_id) and not session.peer_states.has(selected_id))
	assert(not session.block_list.contains(selected.peer_id))
	assert(directory.remove(session.block_list._path()) == OK)
	assert(directory.remove(session.block_list.folder) == OK)
	print("NetPotatoProbe: PASS seat block button targets the selected player")
	yield(netp_click(panel.get_node("Frame/Footer/Leave")), "completed")
	panel.close_or_collapse()
	yield(create_timer(0.17), "timeout")
	var beam := panel.get_node("Dock/Beam") as ColorRect
	assert(panel.visible and beam.is_visible_in_tree() and not dock.visible and session.lobby_id == 700)
	assert(panel.rect_scale.y < 0.1 and beam.rect_size.x > beam.rect_size.y)
	assert(beam.get_global_rect().get_center().distance_to(get_root().get_visible_rect().get_center()) <= 1.0)
	var beam_width := beam.rect_size.x
	yield(create_timer(0.06), "timeout")
	assert(beam.rect_size.x < beam_width)
	yield(panel, "tree_exited")
	yield(self, "idle_frame")
	assert(steam.left_lobby == 700 and not get_root().gui_has_modal_stack())
	assert(not scene.has_node("NetPotatoLobby"))
	assert(button.has_focus())
	print("NetPotatoProbe: PASS aligned dock, animated collapse and centered power-off")
	var cached_fingerprint := CompatibilityManifest.fingerprint(session.local_manifest)
	assert(not cached_fingerprint.empty())
	assert(cached_fingerprint == CompatibilityManifest.fingerprint(lan_session.local_manifest))
	yield(netp_click(button), "completed")
	var reopened := scene.get_node("NetPotatoLobby")
	if reopened == null:
		printerr("NetPotatoProbe: lobby did not reopen button=", button.get_global_rect(), " visible=", button.is_visible_in_tree(), " disabled=", button.disabled, " scene=", get_current_scene() == scene, " mouse=", button.get_global_mouse_position(), " modal=", get_root().gui_has_modal_stack())
		quit(1)
		return
	assert(reopened.scan == null and entry._manifest_scan == null)
	assert(CompatibilityManifest.fingerprint(session.local_manifest) == cached_fingerprint and reopened.scan_error.empty())
	reopened.on_mode_selected(1)
	assert(reopened.session == lan_session)
	lan_session._room_key = PrivateLobbySession.RoomKey.generate()
	assert(lan_session._discovery.open(lan_session._room_key, true, OS.get_ticks_msec(), true))
	lan_session._expected_lan_owner = 10000000000000001
	reopened.hide()
	yield(self, "idle_frame")
	assert(not reopened.is_queued_for_deletion() and reopened.get_node("Dock/Return").visible)
	var pending := reopened.get_node("Dock/Return/Latency")
	assert(pending.visible and pending._value.text == "-- ms" and I18n.text("NETP_LAN_RECONNECT") in pending.hint_tooltip)
	reopened.restore_room()
	yield(self, "idle_frame")
	assert(reopened.visible and reopened.get_node("Frame/Body/Layout/Phase").text == I18n.text("NETP_LAN_RECONNECT"))
	lan_session.leave_room()
	reopened.hide()
	yield(self, "idle_frame")
	assert(not scene.has_node("NetPotatoLobby"))
	assert(session.create_private_room())
	session.on_lobby_created(1, 701)
	entry.remove_child(session)
	assert(steam.left_lobby == 701 and not session.initialized)
	for signal_name in session.STEAM_SIGNALS:
		assert(not steam.is_connected(signal_name, session, "on_%s" % signal_name))
	entry._lobby_session = null
	session.free()
	print("NetPotatoProbe: simulated menu input, eight-seat layout and exit passed")
	quit(0)


func netp_invitation_numbers(dialog: Control):
	for iteration in range(8):
		yield(self, "idle_frame")
	for number in [dialog.minutes, dialog.uses]:
		assert(not number is SpinBox)
		assert(number.decrease.get_stylebox("normal") == dialog.THEME.get_stylebox("normal", "Button"))
		assert(number.increase.get_stylebox("hover") == dialog.THEME.get_stylebox("hover", "Button"))
		number.value = 1
		assert(number.decrease.disabled and not number.increase.disabled)
		yield(netp_click(number.increase), "completed")
		assert(number.value == 2 and number.input.text == "2")
		yield(netp_click(number.decrease), "completed")
		assert(number.value == 1 and number.decrease.disabled)
		number.input.text = "-12"
		number.commit()
		assert(number.value == 1 and number.input.text == "1")
		number.input.text = "invalid"
		number.commit()
		assert(number.value == 1 and number.input.text == "1")
		number.input.text = ""
		number.commit()
		assert(number.value == 1 and number.input.text == "1")
		number.input.grab_focus()
		var key := InputEventKey.new()
		key.scancode = KEY_UP
		key.pressed = true
		Input.parse_input_event(key)
		yield(self, "idle_frame")
		assert(number.value == 2)
		key = InputEventKey.new()
		key.scancode = KEY_DOWN
		key.pressed = true
		Input.parse_input_event(key)
		yield(self, "idle_frame")
		assert(number.value == 1)
	dialog.minutes.input.text = "99999999"
	dialog.uses.input.text = "99999999"
	dialog.minutes.commit()
	dialog.uses.commit()
	assert(dialog.minutes.value == 1440 and dialog.minutes.increase.disabled)
	assert(dialog.uses.value == 7 and dialog.uses.increase.disabled)
	dialog.minutes.input.text = " 2 "
	dialog.uses.input.text = "3"
	var generated: String = dialog.copy_code()
	var ticket: Dictionary = dialog.session.InvitationCode.decode(generated)
	assert(ticket.ticket and dialog.session.invitations.tickets[ticket.secret].uses == 3)
	assert(abs(dialog.session.invitations.tickets[ticket.secret].expires - OS.get_unix_time() - 120) <= 1)
	assert(dialog.minutes.value == 2 and dialog.uses.value == 3)
	print("NetPotatoProbe: PASS native invitation minus/plus pointer input, keyboard stepping, invalid input, bounds and pending-text submission")


func netp_invitation_layout(dialog: Control):
	var previous_locale := TranslationServer.get_locale()
	var previous_size := get_root().get_visible_rect().size
	for size in [Vector2(800, 600), Vector2(1024, 720), Vector2(1280, 900), Vector2(1920, 1080)]:
		get_root().size = size
		for locale in I18n.LOCALES:
			TranslationServer.set_locale(locale)
			dialog.open(dialog.session, dialog.profiles)
			for mode in ["show_friends", "show_code"]:
				dialog.call(mode)
				for iteration in range(8):
					yield(self, "idle_frame")
				var bounds: Rect2 = dialog.get_global_rect()
				assert(netp_rect_contains(get_root().get_visible_rect(), bounds))
				assert(netp_rect_contains(bounds, dialog.close_button.get_global_rect()))
				assert(netp_rect_contains(bounds, dialog.notice.get_global_rect()))
				assert(dialog.notice.rect_global_position.y >= dialog.heading.get_global_rect().end.y)
				assert(dialog.notice.get_global_rect().end.y <= dialog.body.rect_global_position.y)
				assert(dialog.close_button.rect_global_position.y >= dialog.body.get_global_rect().end.y)
				assert(dialog.notice.get_font("font").size == 17)
				assert(dialog.list.get_font("font").size == 22)
				assert(dialog.list.get_stylebox("bg") == dialog.THEME.get_stylebox("normal", "Button"))
				assert(dialog.list.get_stylebox("selected") == dialog.THEME.get_stylebox("hover", "Button"))
				assert(dialog.minutes.get_line_edit().get_font("font").size == 22)
				assert(dialog.get_stylebox("panel") == dialog.PANEL)
				assert(dialog.close_button.get_stylebox("normal") == dialog.THEME.get_stylebox("normal", "Button"))
				assert(dialog.body.scroll_horizontal_enabled == false)
				assert(dialog.body_content.rect_size.x <= dialog.body.rect_size.x)
				for row in dialog.code.get_children():
					if row is HBoxContainer and row.is_visible_in_tree():
						assert(row.get_child(0).get_global_rect().end.x <= row.get_child(1).rect_global_position.x)
						var number: Control = row.get_child(1)
						assert(netp_rect_contains(dialog.body.get_global_rect(), number.get_global_rect()))
						for control in number.get_children():
							assert(netp_rect_contains(number.get_global_rect(), control.get_global_rect()))
		print("NetPotatoProbe: PASS native invitation bounds and compact hints across thirteen locales ", size)
	var capture := OS.get_environment("NETPOTATO_INVITATION_CAPTURE")
	if not capture.empty():
		get_root().size = Vector2(1280, 900)
		TranslationServer.set_locale("zh")
		dialog.open(dialog.session, dialog.profiles)
		for mode in ["show_friends", "show_code"]:
			dialog.call(mode)
			for iteration in range(8):
				yield(self, "idle_frame")
			yield(netp_capture(capture + "-" + mode + ".png"), "completed")
	TranslationServer.set_locale(previous_locale)
	get_root().size = previous_size
	dialog.open(dialog.session, dialog.profiles)
	dialog.show_code()
	for iteration in range(8):
		yield(self, "idle_frame")


func netp_buttons_fit(panel: Control, parent: Node) -> bool:
	for child in parent.get_children():
		if child is BaseButton and child.is_visible_in_tree():
			if not netp_rect_contains(panel.get_global_rect(), child.get_global_rect()):
				var content := panel.get_node_or_null("Frame/Body/Layout")
				if content == null or not netp_rect_contains(content.get_global_rect(), child.get_global_rect()):
					return false
		if not netp_buttons_fit(panel, child):
			return false
	return true


func netp_rect_contains(container: Rect2, content: Rect2) -> bool:
	return content.position.x >= container.position.x and content.position.y >= container.position.y and content.end.x <= container.end.x and content.end.y <= container.end.y
