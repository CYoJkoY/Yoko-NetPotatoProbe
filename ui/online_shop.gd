extends "res://ui/menus/shop/shop.gd"

signal netp_ready_requested
signal netp_shop_saved(checkpoint_id)
signal netp_wave_ready(checkpoint_id)
signal netp_session_lost

const SoloRunAdapter = preload("../run/solo_run_adapter.gd")
const I18n = preload("../translations/catalog.gd")

var netp_exchange: Reference
var netp_session: Node
var netp_offers := {}
var netp_locks := []
var netp_initialized := false
var netp_ready := false
var netp_saved := ""
var netp_wave := ""
var netp_mode_panel: PopupPanel
var netp_mode_label: Label
var netp_blocker := ""


func fill_shop_items(player_locked_items: Array, player_index: int, just_entered_shop: bool = false) -> void:
	if not just_entered_shop or netp_offers.empty():
		.fill_shop_items(player_locked_items, player_index, just_entered_shop)
		return
	_shop_items = netp_offers.shop_items
	_reroll_count = netp_offers.reroll_count
	_paid_reroll_count = netp_offers.paid_reroll_count
	_initial_free_rerolls = netp_offers.initial_free_rerolls
	_free_rerolls = netp_offers.free_rerolls
	_item_steals = netp_offers.item_steals
	netp_offers = {}


func _ready() -> void:
	if not netp_locks.empty():
		RunData.locked_shop_items = netp_locks
		netp_locks = []
		_update_visual_locks()
	_pause_menu.enabled = false
	var offers: Control = _get_shop_items_container(0)
	var popup: Control = _get_item_popup(0)
	for offer in offers._shop_items:
		for action in ["buy", "steal", "dismantle", "ban"]:
			var event: String = "ban_item_pressed" if action == "ban" else action + "_button_pressed"
			var handler: String = "on_shop_item_" + action + "_button_pressed"
			if not offer.is_connected(event, offers, handler):
				return
			offer.disconnect(event, offers, handler)
			if offer.connect(event, self, "netp_on_offer_action", [handler]) != OK:
				return
	for event in ["shop_item_bought", "shop_item_stolen", "shop_item_dismantled", "shop_item_banned"]:
		if not netp_guard_signal(offers, event, "on_" + event):
			return
	for event in ["item_combine_button_pressed", "item_discard_button_pressed", "item_meca_upgrade_selected"]:
		if not netp_guard_signal(popup, event, "_on_" + event):
			return
	netp_initialized = true
	if RunData.current_wave == RunData.nb_of_waves - 1 and netp_session.native_rules != null:
		netp_build_mode_vote()


func update_go_next_button_text() -> void:
	if not netp_ready and not netp_blocker.empty():
		var reason := SoloRunAdapter.wave_blocker(RunData.players_data[0], RunData.locked_shop_items[0], RunData.current_wave, RunData.nb_of_waves, RunData.is_endless_run, RunData.current_zone)
		netp_blocker = I18n.resolve(reason) if not reason.empty() else ""
		_get_go_button(0).hint_tooltip = netp_blocker
	var label := I18n.text("NETP_READY")
	if not netp_wave.empty():
		label = I18n.text("NETP_NEXT_READY")
	elif not netp_saved.empty():
		label = I18n.text("NETP_NEXT_CHECK")
	elif netp_ready:
		label = I18n.text("NETP_WAIT_TEAM")
	if not netp_ready and not netp_blocker.empty():
		label = netp_blocker
	if is_instance_valid(netp_session) and netp_session.shop_barrier != null:
		label += " (%d/%d)" % [netp_session.shop_barrier.ready_count(), netp_session.checkpoints.peers.size() + 1]
	_get_go_button(0).text = label
	_get_go_button(0).disabled = netp_ready


func netp_connected() -> bool:
	return netp_initialized and is_inside_tree() and not is_queued_for_deletion() and is_instance_valid(netp_session) and not netp_session.is_queued_for_deletion() and netp_session.checkpoints == netp_exchange and netp_session.can_sync_shop() and netp_session.shop_barrier.view.get_ref() == self


func _process(_delta: float) -> void:
	if netp_initialized and not is_queued_for_deletion() and not netp_connected():
		hide()
		set_process_input(false)
		queue_free()
		emit_signal("netp_session_lost")
	elif netp_connected():
		update_go_next_button_text()
		_update_endless_button()


func _update_endless_button() -> void:
	var owner: bool = is_instance_valid(netp_session) and netp_session.is_room_owner()
	var active: bool = owner and netp_session.shop_barrier != null and netp_saved.empty() and not netp_session.shop_barrier.force_requested
	var neighbour: NodePath = _endless_button.get_path() if active else NodePath()
	if _go_button.focus_neighbour_top != neighbour:
		_go_button.focus_neighbour_top = neighbour
		_stats_container.focus_neighbour_bottom = _endless_button.get_path() if active else _go_button.get_path()
		_stats_container.set_focus_neighbours()
	_endless_button.text = I18n.text("NETP_FORCE_NEXT_WAVE")
	_endless_button.icon = null
	_endless_button.visible = owner
	_endless_button.disabled = not active


func netp_can_act(player_index: int) -> bool:
	return player_index == 0 and netp_connected() and not netp_ready and not get_tree().paused


func _on_tree_exited() -> void:
	if is_instance_valid(netp_session) and netp_session.has_method("clear_online_shop"):
		netp_session.clear_online_shop(self)
	netp_initialized = false
	netp_exchange = null
	netp_session = null


func _on_GoButton_pressed(player_index: int) -> void:
	if not netp_can_act(player_index) or _get_item_popup(0).is_choosing_meca_upgrade():
		return
	var offers: Control = _get_shop_items_container(0)
	if offers._is_delay_active:
		return
	for offer in offers._shop_items:
		if offer.ban_button_pressed or UIService._is_in_animation.has(offer._panel):
			return
	if RunData.current_wave == RunData.nb_of_waves - 1 and netp_session.native_rules != null:
		if not netp_session.native_rules.mode_decided:
			netp_mode_panel.popup_centered()
			return
		RunData.is_endless_run = netp_session.native_rules.endless
	var reason := SoloRunAdapter.wave_blocker(RunData.players_data[0], RunData.locked_shop_items[0], RunData.current_wave, RunData.nb_of_waves, RunData.is_endless_run, RunData.current_zone)
	netp_blocker = I18n.resolve(reason) if not reason.empty() else ""
	if not reason.empty():
		_get_go_button(0).hint_tooltip = I18n.resolve(reason)
		_get_go_button(0).text = I18n.resolve(reason)
		return
	var snapshot := SoloRunAdapter.capture_shop(netp_session, self)
	netp_ready = true
	if not netp_session.submit_shop_ready(self, snapshot, OS.get_ticks_msec()):
		netp_ready = false
		netp_session.fail_shop("NETP_ERR_SHOP_LOAD")
		return
	_get_go_button(0).disabled = true
	_get_reroll_button(0).disabled = true
	set_process_input(false)
	for offer in _get_shop_items_container(0)._shop_items:
		offer._lock_button.disabled = true
	update_go_next_button_text()
	emit_signal("netp_ready_requested")


func netp_commit_ready(checkpoint_id: String, now: int) -> void:
	if not netp_connected() or not netp_ready or not netp_saved.empty():
		return
	if netp_session.shop_barrier.confirmed and netp_session.shop_barrier.saved == checkpoint_id:
		netp_saved = checkpoint_id
		update_go_next_button_text()
		emit_signal("netp_shop_saved", checkpoint_id)
		if netp_connected() and not SoloRunAdapter.stage_next_wave(netp_session, self, now):
			netp_session.fail_shop("NETP_ERR_SAVE_WRITE")


func netp_commit_wave(checkpoint_id: String) -> void:
	if not netp_connected() or not netp_wave.empty() or not netp_session.shop_barrier.wave_confirmed:
		return
	if netp_session.shop_barrier.wave_id != checkpoint_id:
		return
	if not SoloRunAdapter.apply_prepared_wave(netp_session, self, checkpoint_id):
		netp_session.fail_shop("NETP_ERR_SAVE_MISSING")
		return
	netp_wave = checkpoint_id
	hide()
	queue_free()
	emit_signal("netp_wave_ready", checkpoint_id)


func _on_RerollButton_pressed(player_index: int) -> void:
	if netp_can_act(player_index):
		._on_RerollButton_pressed(player_index)


func netp_guard_signal(source: Node, event: String, handler: String) -> bool:
	if not source.is_connected(event, self, handler):
		return false
	source.disconnect(event, self, handler)
	if event == "item_meca_upgrade_selected":
		return source.connect(event, self, "netp_on_upgrade") == OK
	return source.connect(event, self, "netp_on_shop_action", [handler]) == OK


func netp_on_offer_action(offer, handler: String) -> void:
	if netp_can_act(0) and offer.active:
		_get_shop_items_container(0).call(handler, offer)


func netp_on_shop_action(item, handler: String) -> void:
	if netp_can_act(0):
		call(handler, item, 0)


func netp_on_upgrade(weapon, upgrade) -> void:
	if netp_can_act(0):
		_on_item_meca_upgrade_selected(weapon, upgrade, 0)


func _on_EndlessButton_pressed() -> void:
	if not netp_connected() or not netp_session.is_room_owner():
		return
	netp_force_ready()
	if netp_connected() and netp_ready:
		netp_session.shop_barrier.request_force(netp_session)


func netp_force_ready() -> void:
	_on_GoButton_pressed(0)


func netp_build_mode_vote() -> void:
	netp_mode_panel = PopupPanel.new()
	add_child(netp_mode_panel)
	var margin := MarginContainer.new()
	for edge in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_constant_override(edge, 20)
	netp_mode_panel.add_child(margin)
	var rows := VBoxContainer.new()
	rows.add_constant_override("separation", 12)
	margin.add_child(rows)
	netp_mode_label = Label.new()
	netp_mode_label.rect_min_size.x = 560
	netp_mode_label.autowrap = true
	netp_mode_label.add_font_override("font", preload("res://resources/fonts/actual/base/font_22.tres"))
	rows.add_child(netp_mode_label)
	for forced in [false, true]:
		if forced and not netp_session.is_room_owner():
			continue
		var row := HBoxContainer.new()
		rows.add_child(row)
		for choice in [false, true]:
			var button := Button.new()
			button.add_font_override("font", preload("res://resources/fonts/actual/base/font_22.tres"))
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			button.text = I18n.text(("NETP_MODE_FORCE_ENDLESS" if choice else "NETP_MODE_FORCE_NORMAL") if forced else ("NETP_MODE_ENDLESS" if choice else "NETP_MODE_NORMAL"))
			button.connect("pressed", self, "netp_vote_mode", [choice, forced])
			row.add_child(button)
	netp_session.connect("native_rules_changed", self, "netp_refresh_mode")
	netp_refresh_mode()
	if not netp_session.native_rules.mode_decided:
		netp_mode_panel.call_deferred("popup_centered")


func netp_refresh_mode() -> void:
	var rules: Reference = netp_session.native_rules
	if rules.mode_decided:
		RunData.is_endless_run = rules.endless
		netp_mode_panel.hide()
		return
	var count := 0
	for choice in rules.votes.values():
		if choice:
			count += 1
	netp_mode_label.text = I18n.text("NETP_MODE_PROMPT") + "\n" + I18n.text("NETP_MODE_COUNTS") % [rules.votes.size() - count, count]


func netp_vote_mode(choice: bool, forced: bool) -> void:
	if netp_connected():
		netp_session.vote_run_mode(choice, forced)


func _is_pause_requested(_event: InputEvent, _player_index: int) -> bool:
	return false
