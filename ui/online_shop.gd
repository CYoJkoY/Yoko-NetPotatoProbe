extends "res://ui/menus/shop/shop.gd"

signal netp_ready_requested
signal netp_shop_saved(checkpoint_id)
signal netp_wave_ready(checkpoint_id)
signal netp_session_lost

const SoloRunAdapter = preload("../run/solo_run_adapter.gd")

var netp_exchange: Reference
var netp_session: Node
var netp_offers := {}
var netp_locks := []
var netp_initialized := false
var netp_ready := false
var netp_saved := ""
var netp_wave := ""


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
	_endless_button.disabled = true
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


func update_go_next_button_text() -> void:
	var chinese := TranslationServer.get_locale().begins_with("zh")
	var label := "准备" if chinese else "Ready"
	if not netp_wave.empty():
		label = "下一波已就绪" if chinese else "Next wave ready"
	elif not netp_saved.empty():
		label = "核对下一波" if chinese else "Checking next wave"
	elif netp_ready:
		label = "等待队友" if chinese else "Waiting for team"
	_get_go_button(0).text = label


func netp_connected() -> bool:
	return netp_initialized and is_inside_tree() and not is_queued_for_deletion() and is_instance_valid(netp_session) and not netp_session.is_queued_for_deletion() and netp_session.checkpoints == netp_exchange and netp_session.can_sync_shop() and netp_session.shop_barrier.view.get_ref() == self


func _process(_delta: float) -> void:
	if netp_initialized and not is_queued_for_deletion() and not netp_connected():
		hide()
		set_process_input(false)
		queue_free()
		emit_signal("netp_session_lost")


func netp_can_act(player_index: int) -> bool:
	return player_index == 0 and netp_connected() and not netp_ready and not get_tree().paused


func _on_tree_exited() -> void:
	if is_instance_valid(netp_session) and netp_session.has_method("clear_online_shop"):
		netp_session.clear_online_shop(self)
	netp_initialized = false
	netp_exchange = null
	netp_session = null


func _on_GoButton_pressed(player_index: int) -> void:
	if not netp_can_act(player_index):
		return
	var reason := SoloRunAdapter.wave_blocker(RunData.players_data[0], RunData.locked_shop_items[0], RunData.current_wave, RunData.nb_of_waves, RunData.is_endless_run, RunData.current_zone)
	if not reason.empty():
		_get_go_button(0).hint_tooltip = reason
		_get_go_button(0).text = reason
		return
	var snapshot := SoloRunAdapter.capture_shop(netp_session, self)
	if not netp_session.submit_shop_ready(self, snapshot, OS.get_ticks_msec()):
		netp_session.fail_shop("无法准备：未能采集本地商店状态。")
		return
	netp_ready = true
	_get_go_button(0).disabled = true
	_get_reroll_button(0).disabled = true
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
			netp_session.fail_shop("下一波存档生成失败，已保留共同商店进度。")


func netp_commit_wave(checkpoint_id: String) -> void:
	if not netp_connected() or not netp_wave.empty() or not netp_session.shop_barrier.wave_confirmed:
		return
	if netp_session.shop_barrier.wave_id != checkpoint_id:
		return
	if not SoloRunAdapter.apply_prepared_wave(netp_session, self, checkpoint_id):
		netp_session.fail_shop("无法加载下一波，请重新载入共同进度。")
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
	return


func _is_pause_requested(_event: InputEvent, _player_index: int) -> bool:
	return false
