extends SceneTree

const SessionTests = preload("private_lobby_session_tests.gd")
const Session = preload("../session/private_lobby_session.gd")
const Store = preload("../run/checkpoint_store.gd")
const EnemyStream = preload("../run/native_enemy_stream.gd")
const HOST := 76561198000000001
const GUEST := 76561198000000002
const FOLDER_ARG := "--netpotato-test-dir="

var folder := ""
var run_id := "shared run".sha256_text()
var manifest := {}
var bridge: Script
var ready_requests := 0
var lost_shops := 0
var saved_events := []
var wave_events := []
var received_hits := []
var clock_events := []


class ShopView:
	extends Control
	var commits := []
	var waves := []

	func netp_commit_ready(checkpoint_id: String, _now: int) -> void:
		commits.append(checkpoint_id)

	func netp_commit_wave(checkpoint_id: String) -> void:
		waves.append(checkpoint_id)


class Target:
	extends Node2D
	signal died(entity, args)
	var dead := false


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _init() -> void:
	call_deferred("run_tests")


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_shop_event(source: Control, event: String, arguments := []) -> void:
	assert(source.has_signal(event) and not source.get_signal_connection_list(event).empty())
	source.callv("emit_signal", [event] + arguments)


func run_tests() -> void:
	create_timer(15.0).connect("timeout", self, "quit", [1])
	var scene := Node.new()
	get_root().add_child(scene)
	set_current_scene(scene)
	yield(self, "idle_frame")
	assert(not Engine.has_singleton("Steam"))
	get_root().get_node("DebugService").disable_saving = true
	manifest = SessionTests.new().sample_manifest()
	var members := [str(HOST), str(GUEST)]
	var preview := Store.new()
	assert(preview.configure(run_id, str(HOST), members, manifest))
	print("NetPotatoProbe: test context ", preview.context_id())
	var full := Store.new()
	assert(full.configure(run_id, str(HOST), full_roster(), manifest))
	print("NetPotatoProbe: eight-seat test context ", full.context_id())
	for roster in [members, members + [str(HOST - 1)]]:
		var native := Store.new()
		assert(native.configure("native-dev-v1:1".sha256_text(), str(HOST), roster, manifest))
		print("NetPotatoProbe: native slot 1 roster=", roster.size(), " context ", native.context_id())
	test_material_batches()
	test_enemy_clock()
	for argument in OS.get_cmdline_args():
		if argument.begins_with(FOLDER_ARG):
			var name: String = argument.substr(FOLDER_ARG.length())
			assert(name.begins_with(".tmp_") and name.ends_with("-checkpoints") and name.is_valid_filename())
			folder = "res://" + name
	if folder.empty():
		print("NetPotatoProbe: dry run only, specify a new test directory for disk checks")
		quit(0)
		return
	assert(not Directory.new().dir_exists(folder))
	bridge = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/solo_shop_bridge.gd")
	var progress := get_root().get_node("ProgressData")
	var original := JSON.print(progress.saved_run_state)
	var items := get_root().get_node("ItemService")
	var state: Dictionary = progress.get_run_state([[[items.items[0], 2]]], [2], [1], [1], [0], [0])
	var player = load("res://singletons/player_run_data.gd").new()
	player.current_character = items.characters[0]
	player.items = [items.items[1]]
	player.weapons = [items.weapons[0]]
	player.gold = 57
	state.current_background = items.backgrounds[0]
	state.current_wave = 4
	state.shop_effects_checked = true
	state.players_data = [player]
	state.locked_shop_items = [[[items.items[2], 4]]]
	state.is_coop_run = true
	assert(bridge.encode(state).empty())
	state.is_coop_run = false
	state.players_data.append(player)
	assert(bridge.encode(state).empty())
	state.players_data.pop_back()
	var encoded: Dictionary = bridge.encode(state)
	assert(encoded.players_data[0].gold == 57)
	assert(Store.boundary_phase(encoded) == Store.SHOP)
	var sold_out := encoded.duplicate(true)
	sold_out.shop_items[0].clear()
	assert(Store.boundary_phase(sold_out) == Store.SHOP)
	var wave := sold_out.duplicate(true)
	for field in Store.SHOP_COUNTERS:
		wave[field] = []
	assert(Store.boundary_phase(wave) == Store.WAVE)
	var identity := {"sequence": 1, "barrier": "first".sha256_text(), "state": sold_out}
	var shop_id: String = preview._summary(identity).id
	identity.state = wave
	assert(preview._summary(identity).id != shop_id)
	var isolated := Store.new()
	assert(isolated.configure(run_id, str(HOST), members, manifest, folder))
	for invalid in [null, [], [-1], [1.5], [0, 0, 0, 0]]:
		var broken := encoded.duplicate(true)
		broken.free_rerolls = invalid
		assert(isolated.save_candidate(1, identity.barrier, broken, "").empty())
	assert(not Directory.new().dir_exists(folder))
	var host := make_session(HOST, GUEST)
	var guest := make_session(GUEST, HOST)
	var first: Dictionary = host.checkpoints.store.save_candidate(1, "first".sha256_text(), encoded, "")
	assert(not first.empty())
	assert(host.checkpoints.store.save_candidate(1, "first".sha256_text(), encoded, "").id == first.id)
	player.gold = 999
	var other: Dictionary = bridge.encode(state)
	assert(guest.checkpoints.store.save_candidate(1, "first".sha256_text(), other, "").id == first.id)
	assert(guest.checkpoints.store.save_candidate(1, "other".sha256_text(), other, "").empty())
	assert(host.checkpoints.store.save_candidate(2, "second".sha256_text(), encoded, "absent".sha256_text()).empty())
	assert(host.open_checkpoints(run_id, folder))
	assert(guest.open_checkpoints(run_id, folder))
	assert(exchange(host, guest).id == first.id)
	var restored: Dictionary = bridge.restore_local(host.checkpoints.store, first.id)
	assert(restored.players_data.size() == 1 and restored.players_data[0].gold == 57)
	assert(restored.players_data[0].current_character.my_id == player.current_character.my_id)
	assert(restored.players_data[0].weapons[0].my_id == items.weapons[0].my_id)
	assert(restored.players_data[0].items[0].my_id == items.items[1].my_id)
	assert(restored.shop_items[0][0][0].my_id == items.items[0].my_id and restored.reroll_count[0] == 2)
	assert(restored.locked_shop_items[0][0][0].my_id == items.items[2].my_id)
	assert(bridge.restore_local(guest.checkpoints.store, first.id).players_data[0].gold == 999)
	print("NetPotatoProbe: native V3 character, weapon, inventory, shop and separate player saves passed")
	var adapter: Script = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/solo_run_adapter.gd")
	var vanilla: Script = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/vanilla_run_adapter.gd")
	var run := get_root().get_node("RunData")
	var previous := [run.players_data, run.current_wave, run.current_background]
	run.players_data = [player]
	run.current_wave = 4
	run.current_background = items.backgrounds[0]
	run.is_coop_run = false
	run.is_streamplay_run = false
	run.wave_in_progress = false
	var captured: Dictionary = vanilla.capture(progress, run, [[[items.items[0], 2]]], [2], [1], [1], [0], [0])
	assert(not captured.empty() and captured.players_data.size() == 1)
	var serialized_native: Dictionary = vanilla.serialize(captured)
	assert(not serialized_native.empty() and serialized_native.players_data[0] is Dictionary)
	var decoded_native: Dictionary = vanilla.deserialize(serialized_native)
	assert(not decoded_native.empty() and vanilla.is_native_player(decoded_native.players_data[0]))
	assert(original == JSON.print(progress.saved_run_state))
	print("NetPotatoProbe: vanilla run capture, V3 serialize and deserialize passed")
	for flag in ["is_coop_run", "is_streamplay_run", "wave_in_progress"]:
		run.set(flag, true)
		assert(vanilla.capture(progress, run).empty())
		assert(not vanilla.restore(run, serialized_native))
		run.set(flag, false)
	run.players_data.append(player)
	assert(vanilla.capture(progress, run).empty())
	run.players_data.pop_back()
	var failed_state := serialized_native.duplicate(true)
	failed_state.erase("enemy_scaling")
	var native_wave_before: int = run.current_wave
	var native_gold_before: int = run.players_data[0].gold
	assert(not vanilla.restore(run, failed_state))
	assert(run.current_wave == native_wave_before and run.players_data[0].gold == native_gold_before)
	print("NetPotatoProbe: vanilla adapter rejected multiplayer, active-wave and malformed restore without mutation")
	var adapted: Dictionary = adapter.encode_current(progress, [[[items.items[0], 2]]], [2], [1], [1], [0], [0])
	for flag in ["is_coop_run", "is_streamplay_run", "wave_in_progress"]:
		run.set(flag, true)
		assert(adapter.capture(progress).empty())
		assert(not adapter.restore_shared_boundary(host, 104))
		assert(run.players_data[0].gold == 999 and run.get(flag))
		run.set(flag, false)
	run.players_data.append(player)
	assert(adapter.capture(progress).empty())
	assert(not adapter.restore_shared_boundary(host, 104))
	run.players_data = previous[0]
	run.current_wave = previous[1]
	run.current_background = previous[2]
	assert(adapted.players_data[0].gold == 999 and adapted.reroll_count[0] == 2)
	assert(adapter.restore(host.checkpoints.store, first.id).players_data[0].gold == 57)
	run.is_coop_run = true
	assert(not adapter.restore_run_data(run, host.checkpoints.store, first.id))
	assert(run.is_coop_run and run.current_wave == previous[1])
	run.is_coop_run = false
	assert(not adapter.restore_shared_boundary(host, 104))
	var shop_state: Dictionary = adapter.restore_shared_shop(host, 104)
	assert(shop_state.shop_items[0][0][0].my_id == items.items[0].my_id)
	assert(shop_state.reroll_count == [2, 0, 0, 0] and shop_state.reroll_count[0] is int)
	assert(shop_state.paid_reroll_count[0] == 1 and shop_state.initial_free_rerolls[0] == 1)
	assert(run.get_player_count() == 1 and run.players_data[0].gold == 57 and run.current_wave == 4)
	assert(run.players_data[0].current_character.my_id == player.current_character.my_id)
	assert(original == JSON.print(progress.saved_run_state))
	print("NetPotatoProbe: native run restore adapter preserved vanilla save state and rejected co-op data")
	var changed := manifest.duplicate(true)
	changed.mods[0].content = "changed".sha256_text()
	var incompatible := Store.new()
	assert(incompatible.configure(run_id, str(HOST), members, changed, folder))
	assert(incompatible.load_local(first.id).empty())
	encoded.current_wave = 5
	other.current_wave = 5
	run.current_wave = 5
	var second: Dictionary = adapter.save_wave_boundary(host, 2, "second".sha256_text(), first.id)
	assert(not second.empty())
	assert(exchange(host, guest).id == first.id)
	assert(not adapter.restore_shared_shop(host, 104).empty())
	assert(run.current_wave == 4 and run.players_data[0].gold == 57)
	run.players_data[0].gold = 999
	run.current_wave = 5
	assert(adapter.save_wave_boundary(guest, 2, "second".sha256_text(), first.id).id == second.id)
	assert(exchange(host, guest).id == second.id)
	assert(adapter.restore_shared_shop(host, 104).empty())
	assert(run.players_data[0].gold == 999)
	assert(adapter.restore_shared_boundary(host, 104))
	assert(run.current_wave == 5 and run.players_data[0].gold == 57)
	if OS.get_cmdline_args().has("--disable-mods"):
		for local in [host, guest]:
			local.checkpoints.prepared_wave = second.id
		assert(exchange(host, guest).id == second.id)
		assert(exchange(guest, host).id == second.id)
		assert(test_enemy_stream(adapter, {HOST: host, GUEST: guest}, second.id))
		for local in [host, guest]:
			assert(local.open_checkpoints(run_id, folder))
		assert(exchange(host, guest).id == second.id)
	print("NetPotatoProbe: V3 lobby boundary saves and common-only restore passed")
	assert(host.query_checkpoints(10))
	host.steam.deliver_to(guest.steam)
	guest._read_packets(11)
	assert(host.query_checkpoints(12))
	guest.steam.deliver_to(host.steam)
	host._read_packets(13)
	assert(host.shared_checkpoint(13).empty())
	host.steam.sent_packets.clear()
	var file := File.new()
	assert(file.open(guest.checkpoints.store._path(1), File.WRITE) == OK)
	file.store_string("partial")
	file.close()
	assert(guest.open_checkpoints(run_id, folder))
	assert(bridge.restore_local(guest.checkpoints.store, second.id).empty())
	assert(not adapter.restore_run_data(run, guest.checkpoints.store, second.id))
	assert(exchange(host, guest).id == first.id)
	assert(not adapter.restore_shared_shop(host, 104).empty())
	assert(host.shared_checkpoint(11000).empty())
	assert(adapter.restore_shared_shop(host, 11000).empty())
	assert(not adapter.restore_shared_boundary(host, 11000))
	var incomplete := encoded.duplicate(true)
	incomplete.erase("enemy_scaling")
	var third: Dictionary = host.checkpoints.store.save_candidate(3, "third".sha256_text(), incomplete, first.id)
	assert(third.empty())
	incomplete = encoded.duplicate(true)
	incomplete.players_data[0].erase("gold")
	assert(host.checkpoints.store.save_candidate(3, "third".sha256_text(), incomplete, first.id).empty())
	assert(host.checkpoints.store.load_local(second.id).current_wave == 5)
	assert(run.current_wave == 4 and run.players_data[0].gold == 57)
	assert(exchange(host, guest).id == first.id)
	var shop: Control = load(run.get_shop_scene_path()).instance()
	var barrier := "third".sha256_text()
	var pistol: Resource = load("res://weapons/ranged/pistol/1/pistol_data.tres")
	shop._shop_items[0] = [[pistol, 4]]
	run.locked_shop_items[0] = shop._shop_items[0].duplicate(true)
	shop._reroll_count[0] = 6
	shop._paid_reroll_count[0] = 3
	shop._initial_free_rerolls[0] = 3
	shop._free_rerolls[0] = 1
	shop._item_steals[0] = 2
	for flag in ["wave_in_progress", "is_coop_run", "is_streamplay_run"]:
		run.set(flag, true)
		assert(adapter.save_shop_boundary(host, shop, 3, barrier, first.id).empty())
		assert(adapter.restore_shared_shop(host, 104).empty())
		run.set(flag, false)
	var saved_shop: Dictionary = adapter.save_shop_boundary(host, shop, 3, barrier, first.id)
	assert(not saved_shop.empty())
	shop._shop_items[0].clear()
	run.locked_shop_items[0].clear()
	shop._reroll_count[0] = 9
	run.players_data[0].gold = 8
	assert(adapter.save_shop_boundary(guest, shop, 3, barrier, first.id).id == saved_shop.id)
	shop.free()
	assert(exchange(host, guest).id == saved_shop.id)
	var offers: Dictionary = adapter.restore_shared_shop(host, 104)
	assert(offers.shop_items[0][0][0].my_id == pistol.my_id and offers.shop_items[0][0][1] == 4)
	assert(offers.reroll_count[0] == 6 and offers.paid_reroll_count[0] == 3 and offers.item_steals[0] == 2)
	assert(offers.initial_free_rerolls[0] == 3 and offers.free_rerolls[0] == 1 and run.players_data[0].gold == 57)
	assert(exchange(guest, host).id == saved_shop.id)
	var empty_shop: Dictionary = adapter.restore_shared_shop(guest, 104)
	assert(empty_shop.shop_items[0].empty() and empty_shop.reroll_count[0] == 9 and run.players_data[0].gold == 8)
	assert(original == JSON.print(progress.saved_run_state))
	print("NetPotatoProbe: independent native shop offers, sold-out state and phase separation passed")
	if OS.get_cmdline_args().has("--netpotato-shop-test"):
		assert(progress.has_method("netp_shop_active") and not progress.netp_shop_active())
		assert(adapter.open_shared_shop(host, 11000, scene) == null)
		var previous_last := JSON.print(progress.last_saved_run_state)
		var purchases: Dictionary = progress.items_bought.duplicate()
		var challenges := get_root().get_node("ChallengeService")
		var completed := JSON.print(progress.challenges_completed)
		var online: Control = adapter.open_shared_shop(host, 104, scene)
		assert(online != null and progress.netp_shop_active())
		online.update_next_wave_ui()
		assert(online._get_go_button(0).text == preload("../translations/catalog.gd").text("NETP_READY") + " (0/2)")
		assert(online._endless_button.visible and not online._endless_button.disabled)
		var pending_popup: Control = online._get_item_popup(0)
		pending_popup._pending_upgrade = pistol
		online.netp_force_ready()
		assert(not online.netp_ready and host.shop_barrier.vote.empty())
		pending_popup._pending_upgrade = null
		if OS.get_cmdline_args().has("--netpotato-shop-readiness-only"):
			var readiness_keys: Node = get_root().get_node("Keys")
			var readiness_ui: Node = get_root().get_node("UIService")
			run.players_data[0].effects[readiness_keys.item_hourglass_hash] = 1
			online.netp_force_ready()
			assert(not online.netp_ready and not online.netp_blocker.empty())
			run.players_data[0].effects[readiness_keys.item_hourglass_hash] = 0
			online.update_go_next_button_text()
			assert(online.netp_blocker.empty() and online._get_go_button(0).hint_tooltip.empty())
			assert(online._get_go_button(0).text.ends_with("(0/2)"))
			var readiness_offers: Control = online._get_shop_items_container(0)
			var readiness_offer: Control = readiness_offers.get_shop_item_node(0)
			netp_shop_event(readiness_offer, "dismantle_button_pressed", [readiness_offer])
			assert(readiness_offers._is_delay_active)
			online.netp_force_ready()
			assert(not online.netp_ready and host.shop_barrier.vote.empty())
			yield(create_timer(0.1), "timeout")
			assert(not readiness_offers._is_delay_active)
			readiness_offer.ban_button_pressed = true
			online.netp_force_ready()
			assert(not online.netp_ready and host.shop_barrier.vote.empty())
			readiness_offer.cancel_ban_hold()
			readiness_ui._ban_item_control(readiness_offer._panel)
			online.netp_force_ready()
			assert(not online.netp_ready and host.shop_barrier.vote.empty())
			yield(create_timer(0.3), "timeout")
			assert(not readiness_ui._is_in_animation.has(readiness_offer._panel))
			netp_shop_event(online._endless_button, "pressed")
			assert(online.netp_ready and host.shop_barrier.force_requested)
			assert(online._get_go_button(0).disabled and online._get_go_button(0).text.ends_with("(1/2)"))
			assert(not online.is_processing_input())
			for shop_offer in online._get_shop_items_container(0)._shop_items:
				assert(shop_offer._lock_button.disabled)
			assert(host.shop_barrier.saved.empty())
			var readiness_state := JSON.print(adapter.capture_shop(host, online))
			for readiness_action in ["buy_button_pressed", "steal_button_pressed", "dismantle_button_pressed", "ban_item_pressed"]:
				netp_shop_event(readiness_offer, readiness_action, [readiness_offer])
			assert(JSON.print(adapter.capture_shop(host, online)) == readiness_state)
			online.queue_free()
			yield(self, "idle_frame")
			for session in [host, guest]:
				session.shutdown()
				session.free()
			print("NetPotatoProbe: native shop readiness and force button passed")
			quit(0)
			return
		assert(adapter.open_shared_shop(guest, 104, scene) == null)
		assert(adapter.restore_shared_shop(guest, 104).empty())
		assert(adapter.save_wave_boundary(host, 4, "fourth".sha256_text(), saved_shop.id).empty())
		progress.reset_and_save_new_run_state()
		challenges.complete_challenge(challenges.chal_survivor_1_hash, false)
		assert(JSON.print(progress.challenges_completed) == completed)
		assert(JSON.print(progress.saved_run_state) == original)
		assert(online._reroll_count[0] == 6 and online._item_steals[0] == 2)
		var container: Control = online._get_shop_items_container(0)
		var offer: Control = container.get_shop_item_node(0)
		assert(offer.active and offer.locked and offer.item_data.my_id == pistol.my_id)
		assert(run.get_player_locked_shop_items(0).size() == 1)
		assert(run.get_player_gold(0) == 57)
		var price: int = offer.value
		assert(price == items.get_value(4, pistol.value, 0, true, true, pistol.my_id_hash))
		assert(price > 0 and price <= 57)
		assert(not offer._button.disabled)
		offer.change_lock_status(false)
		assert(run.get_player_locked_shop_items(0).empty())
		offer.change_lock_status(true)
		assert(run.get_player_locked_shop_items(0).size() == 1)
		run.players_data[0].remaining_ban_token = 1
		var banned: Array = run.players_data[0].banned_items.duplicate()
		online.connect("netp_session_lost", self, "netp_on_shop_lost")
		host.steam.members.erase(GUEST)
		netp_shop_event(offer._button, "pressed")
		offer.steal_item()
		netp_shop_event(offer, "dismantle_button_pressed", [offer])
		netp_shop_event(offer, "ban_item_pressed", [offer])
		assert(offer.active and not container._is_delay_active)
		assert(run.players_data[0].remaining_ban_token == 1 and run.players_data[0].banned_items == banned)
		offer.change_lock_status(false)
		assert(run.get_player_locked_shop_items(0).size() == 1)
		offer.change_lock_status(true)
		assert(run.get_player_locked_shop_items(0).size() == 1)
		var popup: Control = online._get_item_popup(0)
		var weapon: Resource = run.get_player_weapons(0)[0]
		netp_shop_event(popup, "item_discard_button_pressed", [weapon])
		netp_shop_event(popup, "item_combine_button_pressed", [weapon])
		netp_shop_event(popup, "item_meca_upgrade_selected", [weapon, pistol])
		netp_shop_event(container, "shop_item_bought", [offer])
		netp_shop_event(container, "shop_item_stolen", [offer])
		netp_shop_event(online._get_reroll_button(0), "pressed")
		assert(run.get_player_gold(0) == 57 and run.get_player_weapons(0).size() == 1)
		assert(online._shop_items[0].size() == 1 and online._item_steals[0] == 2 and online._reroll_count[0] == 6)
		yield(self, "idle_frame")
		yield(self, "idle_frame")
		assert(lost_shops == 1 and not is_instance_valid(online) and not progress.netp_shop_active())
		run.unlock_player_shop_item(pistol, 0)
		assert(run.get_player_locked_shop_items(0).empty())
		run.lock_player_shop_item(pistol, 4, 0)
		assert(run.get_player_locked_shop_items(0).size() == 1)
		print("NetPotatoProbe: disconnected shop blocked offer, ban, lock, weapon and reroll actions; vanilla locks restored")
		host.steam.members.append(GUEST)
		assert(exchange(host, guest).id == saved_shop.id)
		online = adapter.open_shared_shop(host, 104, scene)
		assert(online != null and progress.netp_shop_active())
		offer = online._get_shop_items_container(0).get_shop_item_node(0)
		assert(offer.active and offer.locked and offer.value == price)
		netp_shop_event(offer._button, "pressed")
		yield(self, "idle_frame")
		assert(run.get_player_gold(0) == 57 - price)
		assert(run.get_player_weapons(0).size() == 2)
		assert(run.get_player_weapons(0).back().my_id == pistol.my_id)
		assert(online._shop_items[0].empty() and run.get_player_locked_shop_items(0).empty())
		assert(JSON.print(progress.items_bought) == JSON.print(purchases))
		online.on_paused()
		online.on_unpaused()
		online.update_next_wave_ui()
		assert(online._get_go_button(0).text == preload("../translations/catalog.gd").text("NETP_READY") + " (0/2)")
		online.connect("netp_ready_requested", self, "netp_on_ready")
		online.connect("netp_shop_saved", self, "netp_on_saved")
		online.connect("netp_wave_ready", self, "netp_on_wave")
		var guest_view := ShopView.new()
		scene.add_child(guest_view)
		assert(guest.bind_online_shop(guest_view, 104))
		assert(not adapter.stage_next_wave(guest, guest_view, 104))
		var guest_snapshot: Dictionary = guest.checkpoints.store.load_local(saved_shop.id)
		assert(not guest.submit_shop_ready(guest_view, {}, 12000))
		var zone_limit: int = get_root().get_node("ZoneService").get_zone_data(run.current_zone).waves_data.size()
		var run_limit: int = run.nb_of_waves
		run.current_wave = zone_limit
		run.nb_of_waves = zone_limit + 1
		netp_shop_event(online._get_go_button(0), "pressed")
		assert(not online.netp_ready and ready_requests == 0 and host.shop_barrier.vote.empty())
		run.current_wave = 4
		run.nb_of_waves = run_limit
		netp_shop_event(online._get_go_button(0), "pressed")
		netp_shop_event(online._get_go_button(0), "pressed")
		netp_shop_event(online._get_reroll_button(0), "pressed")
		assert(ready_requests == 1 and run.current_wave == 4 and current_scene == scene)
		assert(online.netp_ready and online._reroll_count[0] == 6 and saved_events.empty())
		assert(online._get_go_button(0).disabled and online._get_go_button(0).text.ends_with("(1/2)"))
		assert(not online.is_processing_input())
		for shop_offer in online._get_shop_items_container(0)._shop_items:
			assert(shop_offer._lock_button.disabled)
		assert(not host.open_checkpoints(run_id, folder) and not host.start_practice())
		var sessions := {HOST: host, GUEST: guest}
		var now := OS.get_ticks_msec() + 12000
		pump_shops(sessions, now)
		assert(host.shop_barrier.saved.empty() and saved_events.empty())
		assert(guest.submit_shop_ready(guest_view, guest_snapshot, now))
		for step in range(6):
			pump_shops(sessions, now + (step + 1) * 1100, HOST)
		assert(saved_events.size() == 1 and guest_view.commits.empty())
		assert(wave_events.empty() and not host.shop_barrier.wave_id.empty())
		assert(not adapter.stage_next_wave(host, online, now + 7000))
		assert(not host.shop_barrier.wave_confirmed)
		var pending_wave: String = host.shop_barrier.wave_id
		assert(host.checkpoints.prepared_wave == pending_wave)
		assert(not adapter.apply_prepared_wave(host, online, pending_wave))
		assert(guest.checkpoints.store.load_local(pending_wave).empty())
		assert(not guest.shop_barrier.saved.empty() and not guest.shop_barrier.confirmed)
		assert(online.netp_saved == saved_events[0] and current_scene == scene and run.current_wave == 4)
		assert(adapter.restore(host.checkpoints.store, online.netp_saved).players_data[0].gold == 57 - price)
		assert(adapter.restore(guest.checkpoints.store, online.netp_saved).players_data[0].gold == 8)
		assert(adapter.save_shop_boundary(guest, online, 4, "fourth".sha256_text(), saved_shop.id).empty())
		online.queue_free()
		assert(not online.netp_connected())
		yield(self, "idle_frame")
		assert(not progress.netp_shop_active() and host.shop_barrier == null)
		assert(host.checkpoints.prepared_wave.empty())
		for step in range(3):
			pump_shops(sessions, now + 19000 + step * 1100)
		assert(guest_view.commits == saved_events)
		guest.clear_online_shop(guest_view)
		guest_view.free()
		assert(exchange(guest, host).id == saved_events[0])
		print("NetPotatoProbe: lost receipt recovered after first shop closed and request expired")
		online = adapter.open_shared_shop(guest, 104, scene)
		yield(self, "idle_frame")
		assert(online != null and online._shop_items[0].empty() and online._has_bonus_free_reroll[0])
		assert(not online._get_shop_items_container(0).get_shop_item_node(0).active)
		assert(run.get_player_gold(0) == 8 and online._reroll_count[0] == 9)
		guest.steam.members.erase(HOST)
		assert(not online.netp_connected())
		assert(adapter.save_shop_boundary(guest, online, 4, "fourth".sha256_text(), saved_shop.id).empty())
		online.connect("netp_ready_requested", self, "netp_on_ready")
		netp_shop_event(online._get_go_button(0), "pressed")
		assert(ready_requests == 1 and run.current_wave == 4 and current_scene == scene)
		online.on_paused()
		assert(original == JSON.print(progress.saved_run_state) and previous_last == JSON.print(progress.last_saved_run_state))
		online.queue_free()
		yield(self, "idle_frame")
		assert(not progress.netp_shop_active())
		guest.steam.members.append(HOST)
		assert(exchange(host, guest).id == saved_events[0])
		assert(exchange(guest, host).id == saved_events[0])
		online = adapter.open_shared_shop(host, 104, scene)
		assert(online != null and run.current_wave == 4 and run.get_player_gold(0) == 57 - price)
		assert(run.get_player_weapons(0).size() == 2)
		online.connect("netp_wave_ready", self, "netp_on_wave")
		guest_view = ShopView.new()
		scene.add_child(guest_view)
		assert(guest.bind_online_shop(guest_view, 104))
		netp_shop_event(online._get_go_button(0), "pressed")
		now = OS.get_ticks_msec()
		assert(guest.submit_shop_ready(guest_view, guest.checkpoints.store.load_local(saved_events[0]), now))
		for step in range(6):
			pump_shops(sessions, now + (step + 1) * 1100)
		assert(guest_view.commits == [online.netp_saved] and not online.netp_saved.empty())
		assert(wave_events.empty() and host.shop_barrier.wave_id != pending_wave)
		var unprepared: Dictionary = guest.checkpoints.store.load_local(online.netp_saved)
		unprepared.current_wave = 5
		unprepared.shop_items = [[], [], [], []]
		for field in Store.SHOP_COUNTERS:
			unprepared[field] = []
		var next_barrier := JSON.print(["next_wave_v1", online.netp_saved]).sha256_text()
		var on_disk: Dictionary = guest.checkpoints.store.save_candidate(guest.shop_barrier.sequence + 1, next_barrier, unprepared, online.netp_saved)
		assert(on_disk.id == host.shop_barrier.wave_id and guest.checkpoints.prepared_wave.empty())
		for step in range(5):
			pump_shops(sessions, now + 7100 + step * 1100)
		assert(wave_events.empty() and run.current_wave == 4 and online.netp_connected())
		assert(not adapter.apply_prepared_wave(host, online, on_disk.id))
		print("NetPotatoProbe: matching files without remote native load did not advance wave")
		assert(adapter.stage_next_wave(guest, guest_view, now + 12500))
		pump_shops(sessions, now + 12600)
		pump_shops(sessions, now + 12601)
		assert(guest.checkpoints.everyone_prepared(on_disk.id, now + 12602))
		paused = true
		pump_shops(sessions, now + 12602)
		assert(not guest.checkpoints.ready(now + 12603) and guest_view.waves.empty())
		assert(wave_events.empty() and run.current_wave == 4 and online.netp_connected())
		assert(guest.query_checkpoints(now + 12603))
		pump_shops(sessions, now + 12604)
		assert(host.steam.sent_packets.empty())
		paused = false
		print("NetPotatoProbe: zone limit blocked ready; paused shops withheld and invalidated wave confirmations")
		for step in range(7):
			pump_shops(sessions, now + 13700 + step * 1100)
		assert(wave_events.size() == 1 and guest_view.waves == wave_events and online.netp_wave == wave_events[0])
		assert(run.current_wave == 5 and current_scene == scene and not run.wave_in_progress)
		assert(run.get_player_count() == 1 and run.get_player_gold(0) == 57 - price)
		assert(run.get_player_weapons(0).size() == 2 and run.get_player_weapons(0).back().my_id == pistol.my_id)
		assert(online.is_queued_for_deletion() and not online.visible and host.shop_barrier.wave_state.empty())
		assert(not adapter.apply_prepared_wave(host, online, wave_events[0]))
		assert(not adapter.restore_shared_boundary(host, now + 20000))
		guest.clear_online_shop(guest_view)
		guest_view.free()
		yield(self, "idle_frame")
		assert(not progress.netp_shop_active() and host.shop_barrier == null)
		assert(host.checkpoints.prepared_wave == wave_events[0])
		assert(exchange(guest, host).id == wave_events[0] and guest.checkpoints.everyone_prepared(wave_events[0], 104))
		assert(previous_last == JSON.print(progress.last_saved_run_state) and original == JSON.print(progress.saved_run_state))
		print("NetPotatoProbe: confirmed shop closed and applied native wave 5 once without vanilla save changes")
		for local in [host, guest]:
			assert(local.open_checkpoints(run_id, folder))
			var remote := host if local == guest else guest
			assert(exchange(local, remote).id == wave_events[0])
			assert(adapter.restore_shared_shop(local, 104).empty())
			assert(adapter.restore_shared_boundary(local, 104))
			assert(run.current_wave == 5 and run.get_player_count() == 1)
			assert(run.get_player_gold(0) == (8 if local == guest else 57 - price))
			assert(run.get_player_weapons(0).size() == (1 if local == guest else 2))
		assert(previous_last == JSON.print(progress.last_saved_run_state))
		print("NetPotatoProbe: partial next wave fell back to shop; both native wave 5 inventories restored after reopen")
		run.add_item_to_item_count(pistol)
		assert(progress.items_bought[pistol.my_id_hash] == purchases.get(pistol.my_id_hash, 0) + 1)
		progress.items_bought = purchases
		print("NetPotatoProbe: native shop UI, purchase, ready signal and vanilla save isolation passed")
	else:
		assert(adapter.open_shared_shop(guest, 104, scene) == null)
	host.steam.members.erase(GUEST)
	assert(host.shared_checkpoint(100).empty())
	assert(not adapter.restore_shared_boundary(host, 104))
	assert(adapter.save_wave_boundary(host, 3, "third".sha256_text(), first.id).empty())
	for session in [host, guest]:
		session.shutdown()
		assert(session.checkpoints == null)
		session.free()
	assert(original == JSON.print(progress.saved_run_state))
	print("NetPotatoProbe: simulated negotiation, stale reply, timeout, interrupted write and common fallback passed")
	encoded.current_wave = 4
	test_full_roster(encoded)
	quit(0)


func test_enemy_stream(adapter: Script, sessions: Dictionary, checkpoint_id: String) -> bool:
	var host: Node = sessions[HOST]
	var guest: Node = sessions[GUEST]
	var previous := current_scene
	var arena = Node.new()
	get_root().add_child(arena)
	arena.set_script(load("res://main.gd"))
	set_current_scene(arena)
	arena._entities_container = YSort.new()
	arena._entities_container.name = "Entities"
	arena.add_child(arena._entities_container)
	var target := Target.new()
	arena.add_child(target)
	var spawner = load("res://global/entity_spawner.gd").new()
	var timer := Timer.new()
	timer.name = "StructureTimer"
	spawner.add_child(timer)
	arena.add_child(spawner)
	spawner._main = arena
	spawner._zone_max_pos = Vector2(2000, 1000)
	spawner._players = [target]
	assert(not adapter.open_enemy_stream(host, checkpoint_id, 104))
	assert(not adapter.open_enemy_stream(guest, checkpoint_id, 104, spawner))
	assert(not adapter.open_enemy_stream(host, "wrong".sha256_text(), 104, spawner))
	paused = true
	assert(not adapter.open_enemy_stream(host, checkpoint_id, 104, spawner))
	paused = false
	assert(adapter.open_enemy_stream(host, checkpoint_id, 104, spawner))
	assert(arena._entities_container.get_child_count() == 0)
	var views := {}
	for member in sessions:
		if member != HOST:
			assert(adapter.open_enemy_stream(sessions[member], checkpoint_id, 104))
			views[member] = arena._entities_container.get_children().back()
	assert(views.size() == sessions.size() - 1)
	var view: YSort = views[GUEST]
	assert(not host.start_practice())
	assert(not host.open_checkpoints(run_id, folder))
	assert(not guest.query_checkpoints(105))
	assert(not adapter.restore_shared_boundary(guest, 105))
	var mirror: Reference = guest.checkpoints.enemy_stream
	var alien: PackedScene = load("res://entities/units/enemies/crash_zone/basic/baby_alien/baby_alien.tscn")
	var args = spawner.SpawnEntityArgs.new(Vector2(600, 500), 1)
	spawner.spawn_entity(alien, args)
	var enemy = spawner.enemies.front()
	assert(enemy.enemy_id == "baby_alien" and enemy.current_stats.health > 0)
	host._poll_enemies(1000)
	host._poll_enemies(1001)
	assert(host.steam.sent_packets.size() == sessions.size() - 1)
	var payload: String = host.steam.sent_packets.front().data.get_string_from_utf8().substr(4)
	var packet: Dictionary = JSON.parse(payload).result
	assert(not mirror.receive(GUEST, packet, 1000))
	pump_shops(sessions, 1010)
	assert(mirror.sequence == 1 and mirror.enemies.size() == 1 and mirror.enemies[1].scene == alien)
	assert(mirror.enemies[1].position == args.position and mirror.enemies[1].health == enemy.current_stats.health)
	assert(view.get_child_count() == 1)
	var sprite: KinematicBody2D = view.get_child(0)
	assert(sprite.sprite.texture == enemy.stats.icon and sprite.global_position == args.position)
	assert(sprite.collision_layer == sprite.TARGET_LAYER and sprite.collision_mask == 0 and not sprite.has_method("die"))
	assert(mirror.enemies[1].contact == enemy._hitbox.damage and not sprite.has_node("Hitbox"))
	assert(not mirror.receive(HOST, packet, 1011))
	packet.sequence = 2
	packet.host_ms = 1100
	packet.checkpoint = "stale".sha256_text()
	assert(not mirror.receive(HOST, packet, 1012))
	packet.checkpoint = checkpoint_id
	packet.rows.append(packet.rows[0].duplicate())
	assert(not mirror.receive(HOST, packet, 1013))
	packet.rows.pop_back()
	for damage in [-1, 0.5, mirror.MAX_DAMAGE + 1, null]:
		packet.rows[0][mirror.CONTACT] = damage
		assert(not mirror.receive(HOST, packet, 1014) and mirror.sequence == 1)
	packet.rows[0][mirror.CONTACT] = 1
	packet.rows[0][mirror.FLAGS] = 4
	assert(not mirror.receive(HOST, packet, 1014) and mirror.sequence == 1)
	packet.rows[0][mirror.FLAGS] = 0
	packet.rows[0][1] = -1
	assert(not mirror.receive(HOST, packet, 1014) and mirror.sequence == 1)
	assert(view.get_child_count() == 1 and sprite.global_position == args.position)
	enemy.global_position = Vector2(731, 250)
	enemy.current_stats.health -= 1
	enemy._hitbox.active = false
	host._poll_enemies(1100)
	pump_shops(sessions, 1110)
	assert(mirror.enemies[1].contact == 0)
	enemy._hitbox.active = true
	assert(mirror.enemies[1].position == enemy.global_position and mirror.enemies[1].health == enemy.current_stats.health)
	view.netp_advance(1160)
	assert(sprite.global_position == args.position.linear_interpolate(enemy.global_position, 0.5))
	view.netp_advance(1240)
	assert(sprite.global_position == enemy.global_position and not view.is_processing())
	var source: Reference = host.checkpoints.enemy_stream
	source.connect("damage_requested", self, "netp_record_hit")
	received_hits.clear()
	assert(not source.queue_hit(1, 1) and not mirror.queue_hit(2, 1) and not mirror.queue_hit(1, 0))
	assert(mirror.queue_hit(1, 3))
	var delayed: Dictionary = mirror.take_hits()
	assert(not mirror.receive_hits(HOST, delayed, 1110))
	var invalid := delayed.duplicate(true)
	invalid.hits.append([1, 0.5])
	assert(not source.receive_hits(GUEST, invalid, 1110))
	invalid = delayed.duplicate(true)
	invalid.epoch = "previous launch".sha256_text()
	assert(not source.receive_hits(GUEST, invalid, 1110))
	invalid = delayed.duplicate(true)
	invalid.checkpoint = "previous wave".sha256_text()
	assert(not source.receive_hits(GUEST, invalid, 1110))
	host._handle_payload(HOST + 10, JSON.print(delayed), 1110)
	assert(received_hits.empty())
	var death = load("res://entities/entity.gd").DieArgs.new()
	death.cleaning_up = true
	enemy.die(death)
	assert(spawner.enemies.empty())
	host._poll_enemies(1200)
	pump_shops(sessions, 1210)
	assert(mirror.sequence == 3 and mirror.enemies.empty())
	assert(view.get_child_count() == 0 and not is_instance_valid(sprite))
	enemy.death_animation_finished()
	assert(arena.is_in_pool(enemy))
	for behavior in enemy.effect_behaviors.get_children():
		assert(behavior.is_queued_for_deletion())
		enemy.effect_behaviors.remove_child(behavior)
	spawner.spawn_entity(alien, args)
	assert(spawner.enemies.front() == enemy and not enemy.dead)
	host._handle_payload(GUEST, JSON.print(delayed), 1299)
	assert(received_hits.empty())
	host._poll_enemies(1300)
	pump_shops(sessions, 1310)
	for member in sessions:
		if member == HOST:
			continue
		var client: Node = sessions[member]
		assert(client.checkpoints.enemy_stream.queue_hit(2, int(member - HOST)))
		client._poll_enemies(1311)
		assert(client.steam.sent_packets.size() == 1 and client.steam.sent_packets[0].peer_id == HOST)
		client.steam.sent_packets.append(client.steam.sent_packets[0])
	pump_shops(sessions, 1312)
	assert(received_hits.size() == sessions.size() - 1)
	for index in range(1, sessions.size()):
		assert([enemy, index] in received_hits)
	received_hits.clear()
	print("NetPotatoProbe: native hit batches, duplicates and stale targets passed; simulated seats=", sessions.size())
	for member in sessions:
		if member == HOST:
			continue
		var stream: Reference = sessions[member].checkpoints.enemy_stream
		assert(stream.sequence == 4 and stream.enemies.size() == 1 and stream.enemies.has(2))
		assert(views[member].get_child_count() == 1 and views[member].get_child(0).global_position == args.position)
		if member != GUEST:
			views[member].free()
			assert(sessions[member].checkpoints.enemy_stream == null)
	guest.close_enemy_stream(host.checkpoints.enemy_stream)
	assert(guest.checkpoints.enemy_stream == mirror)
	guest._poll_enemies(3310)
	assert(guest.checkpoints.enemy_stream == null and mirror.enemies.empty())
	assert(not view.visible and view.is_queued_for_deletion())
	assert(view.get_child(0).collision_layer == 0)
	assert(not adapter.open_enemy_stream(guest, checkpoint_id, 3311))
	host.steam.members.erase(GUEST)
	host._poll_enemies(1400)
	assert(host.checkpoints.enemy_stream == null and host.steam.sent_packets.empty())
	host.steam.members.append(GUEST)
	set_current_scene(previous)
	arena.set_script(null)
	arena.free()
	print("NetPotatoProbe: remote sprites, interpolation and teardown passed; simulated seats=", sessions.size())
	print("NetPotatoProbe: native wave EntitySpawner birth, movement, health, death and pooled rebirth mirrored; simulated seats=", sessions.size())
	return true


func netp_record_hit(enemy: Node, damage: int) -> void:
	received_hits.append([enemy, damage])


func netp_on_shop_lost() -> void:
	lost_shops += 1


func netp_on_ready() -> void:
	ready_requests += 1


func netp_on_saved(checkpoint_id: String) -> void:
	saved_events.append(checkpoint_id)


func netp_on_wave(checkpoint_id: String) -> void:
	wave_events.append(checkpoint_id)


func pump_shops(sessions: Dictionary, now: int, lose_receipt_from: int = 0) -> void:
	for session in sessions.values():
		if session.can_sync_shop():
			session.shop_barrier.poll(session, now)
	for session in sessions.values():
		for packet in session.steam.sent_packets:
			var text: String = packet.data.get_string_from_utf8()
			assert(not "players_data" in text and not "gold" in text and not "shop_items" in text)
			if session.steam.local_id == lose_receipt_from:
				var message: Dictionary = JSON.parse(text.substr(4)).result
				if message.type == Session.ShopBarrier.RESPONSE and message.saved != "":
					continue
			sessions[packet.peer_id].steam.incoming.append({"remote_steam_id": session.steam.local_id, "data": packet.data})
		session.steam.sent_packets.clear()
	for session in sessions.values():
		session._read_packets(now)


func make_session(player_id: int, peer_id: int) -> Node:
	var session := Session.new()
	var steam := SessionTests.FakeSteam.new()
	steam.local_id = player_id
	steam.owner_id = HOST
	steam.members = [HOST, GUEST]
	assert(session.initialize(steam, manifest))
	session.lobby_id = 700
	assert(not session.open_checkpoints(run_id, folder))
	SessionTests.netp_offer(session, peer_id)
	assert(not session.open_checkpoints(run_id, folder))
	session._handle_payload(peer_id, SessionTests.netp_decision(session, peer_id))
	assert(session.open_checkpoints(run_id, folder))
	steam.sent_packets.clear()
	return session


func exchange(host: Node, guest: Node) -> Dictionary:
	assert(host.query_checkpoints(100))
	assert(host.shared_checkpoint(100).empty())
	host.steam.deliver_to(guest.steam)
	guest._read_packets(101)
	assert(guest.steam.sent_packets.size() == 1)
	var text: String = guest.steam.sent_packets[0].data.get_string_from_utf8()
	assert(not "players_data" in text and not "gold" in text and not str(GUEST) in text)
	guest.steam.deliver_to(host.steam)
	host._read_packets(102)
	return host.shared_checkpoint(103)


func full_roster() -> Array:
	var result := []
	for index in range(8):
		result.append(str(HOST + index))
	return result


func test_enemy_clock() -> void:
	var probe := Session.LinkProbe.new()
	var remote := Session.LinkProbe.new()
	var ping: Dictionary = JSON.parse(probe.next_ping(50100)).result
	var pong: Dictionary = JSON.parse(remote.receive(ping, 120)).result
	probe.receive(pong, 50140)
	assert(probe.rtt_ms == 40 and probe.clock_sample(50140).offset == -50000)
	probe.receive(pong, 50190)
	assert(probe.clock_sample(50190).offset == -50000)
	var timeline := EnemyStream.Timeline.new()
	timeline.probe = probe
	timeline.push(100, 50120, {1: {"position": Vector2.ZERO}})
	timeline.push(200, 50220, {1: {"position": Vector2(100, 0)}})
	assert(timeline.playback(50250) == 130)
	assert(timeline.position(1).is_equal_approx(Vector2(30, 0)))
	timeline.push(400, 50450, {1: {"position": Vector2(300, 0)}})
	assert(timeline.playback(50450) > 200 and timeline.cursor < 400)
	assert(is_equal_approx(timeline.position(1).x, timeline.cursor - 100))
	assert(timeline.playback(51000) == 400 and timeline.position(1).x == 300)
	assert(timeline.playback(50500) == 400)
	probe.observe_route("relay")
	assert(probe.clock_sample(51000).empty())
	for index in range(1, 21):
		timeline.push(400 + index * 100, 51000 + index * 100, {})
	assert(timeline.frames.size() <= timeline.MAX_FRAMES)
	for rate in [30, 60, 144]:
		var playback := EnemyStream.Timeline.new()
		for index in range(5):
			playback.push(1000 + index * 100, 100 + index * 100, {1: {"position": Vector2(index * 100, 0)}})
		for tick in range(rate + 1):
			playback.playback(200 + int(300.0 * tick / rate))
		assert(playback.cursor == 1300 and playback.position(1) == Vector2(300, 0))
	print("NetPotatoProbe: PASS clock offset, RTT, jitter, gap, no rewind, bounded history and route reset")


func netp_record_clock(remaining_ms: int, crossed: bool) -> void:
	clock_events.append([remaining_ms, crossed])


func test_material_batches() -> void:
	var members := full_roster()
	var drops := [[1, 100, 200, 3, 15, false]]
	var consumables := [[1, 120, 220, 123456789]]
	for member in members:
		var stream: Reference = EnemyStream.new()
		stream.host = int(HOST)
		stream.checkpoint = run_id
		stream._catalog = "native catalog".sha256_text()
		stream._expires = 10000
		clock_events.clear()
		stream.connect("wave_clock", self, "netp_record_clock")
		var frame := {"type": EnemyStream.PACKET, "checkpoint": run_id, "catalog": stream._catalog, "after_event": 0,
			"remaining_ms": 4000, "halfway": true,
			"epoch": "material epoch".sha256_text(), "host_ms": 50000, "contacts": [], "sequence": 1, "rows": [], "bullets": [], "drop_count": 1, "drops": drops,
			"consumable_count": 1, "consumables": consumables}
		var incomplete := frame.duplicate(true)
		incomplete.erase("remaining_ms")
		assert(not stream.receive(HOST, incomplete, 100))
		incomplete = frame.duplicate(true)
		incomplete.consumables[0][3] = 1.5
		assert(not stream.receive(HOST, incomplete, 100) and clock_events.empty())
		assert(stream.receive(HOST, JSON.parse(JSON.print(frame)).result, 100))
		assert(stream._drop_count == 1 and stream._received_births.has(1) and stream._consumable_count == 1 and stream._received_consumable_serials.has(1))
		assert(not stream.receive(HOST, frame, 101) and stream._drop_count == 1)
		var repeated := frame.duplicate(true)
		repeated.after_event = 1
		repeated.sequence = 2
		repeated.host_ms += 100
		assert(not stream.receive(HOST, repeated, 102) and stream.sequence == 1)
		var next_frame := frame.duplicate(true)
		next_frame.after_event = 1
		next_frame.sequence = 2
		next_frame.drop_count = 1
		next_frame.drops = []
		next_frame.consumable_count = 1
		next_frame.consumables = []
		assert(not stream.receive(HOST, next_frame, 102))
		next_frame.host_ms += 100
		next_frame.contacts = [[member, 1, 1]]
		assert(not stream.receive(HOST, next_frame, 102))
		next_frame.contacts.clear()
		next_frame.halfway = false
		assert(not stream.receive(HOST, next_frame, 102))
		next_frame.halfway = true
		next_frame.remaining_ms = 3900
		var stale := next_frame.duplicate(true)
		stale.epoch = "old launch".sha256_text()
		assert(not stream.receive(HOST, stale, 102))
		assert(stream.receive(HOST, next_frame, 103))
		var finish := {"type": EnemyStream.FINISH_PACKET, "checkpoint": run_id, "after_event": 1,
			"epoch": frame.epoch, "host_ms": 50100, "contacts": [], "sequence": 2, "halfway": true, "drop_count": 1, "drops": [], "consumable_count": 1, "consumables": []}
		assert(stream.receive_finish(HOST, finish, 104))
		assert(not stream.receive_finish(HOST, finish, 105))
		assert(clock_events == [[4000, true], [3900, false], [0, false]])
	var late_stream: Reference = EnemyStream.new()
	late_stream.host = int(HOST)
	late_stream.checkpoint = run_id
	late_stream._catalog = "native catalog".sha256_text()
	late_stream._expires = 10000
	late_stream._epoch = "last enemy".sha256_text()
	late_stream.sequence = 1
	clock_events.clear()
	late_stream.connect("wave_clock", self, "netp_record_clock")
	var finish_with_last_drop := {"type": EnemyStream.FINISH_PACKET, "checkpoint": run_id, "after_event": 0,
		"epoch": "last enemy".sha256_text(), "host_ms": 50000, "contacts": [], "sequence": 1, "halfway": true, "drop_count": 1, "drops": drops,
		"consumable_count": 1, "consumables": consumables}
	assert(late_stream.receive_finish(HOST, JSON.parse(JSON.print(finish_with_last_drop)).result, 100))
	assert(clock_events == [[0, true]])
	assert(late_stream._drop_count == 1 and late_stream._received_births.has(1) and late_stream._consumable_count == 1 and late_stream._received_consumable_serials.has(1))
	assert(not late_stream.receive_finish(HOST, finish_with_last_drop, 101) and late_stream._drop_count == 1)
	var invalid := finish_with_last_drop.duplicate(true)
	invalid.consumables = [[1, 120, 220, 123456789]]
	invalid.sequence = 2
	assert(not late_stream.receive_finish(HOST, invalid, 102))
	print("NetPotatoProbe: native material batches, duplicate rejection, final-drop recovery; simulated seats=8")


func test_full_roster(encoded: Dictionary) -> void:
	var members := full_roster()
	var sessions := {}
	for member in members:
		var local := int(member)
		var steam := SessionTests.FakeSteam.new()
		steam.owner_id = HOST
		steam.local_id = local
		var session := Session.new()
		assert(session.initialize(steam, manifest))
		session.lobby_id = 800
		for peer in members:
			steam.members.append(int(peer))
			if peer != member:
				SessionTests.netp_offer(session, int(peer))
				session._handle_payload(int(peer), SessionTests.netp_decision(session, int(peer)))
		steam.sent_packets.clear()
		assert(session.open_checkpoints(run_id, folder))
		encoded.players_data[0].gold = local - HOST
		var first: Dictionary = session.checkpoints.store.save_candidate(1, "first".sha256_text(), encoded, "")
		assert(not first.empty())
		var barrier := "divergent" if member == members.back() else "second"
		assert(not session.checkpoints.store.save_candidate(2, barrier.sha256_text(), encoded, first.id).empty())
		sessions[local] = session
	var host: Node = sessions[HOST]
	assert(host.query_checkpoints(100))
	for packet in host.steam.sent_packets:
		var guest: Node = sessions[packet.peer_id]
		guest.steam.incoming.append({"remote_steam_id": HOST, "data": packet.data})
		guest._read_packets(101)
		guest.steam.deliver_to(host.steam)
		assert(host.shared_checkpoint(102).empty())
		host._read_packets(102)
	var selected: Dictionary = host.shared_checkpoint(103)
	assert(selected.sequence == 1)
	host.steam.sent_packets.clear()
	for session in sessions.values():
		assert(session.query_checkpoints(200))
	pump_shops(sessions, 201)
	pump_shops(sessions, 202)
	var views := {}
	for member in sessions:
		var session: Node = sessions[member]
		var view := ShopView.new()
		get_root().add_child(view)
		views[member] = view
		assert(session.bind_online_shop(view, 203))
		assert(session.submit_shop_ready(view, session.checkpoints.store.load_local(selected.id), 15000))
	var stale: Dictionary = JSON.parse(host.steam.sent_packets[0].data.get_string_from_utf8().substr(4)).result
	stale.type = Session.ShopBarrier.RESPONSE
	stale.vote = "expired".sha256_text()
	stale.saved = ""
	host._handle_payload(GUEST, JSON.print(stale), 26000)
	assert(host.shop_barrier._votes.empty())
	host.steam.sent_packets.clear()
	for step in range(7):
		pump_shops(sessions, 26000 + step * 1100)
	assert(views[HOST].commits.size() == 1)
	var adapter: Script = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/solo_run_adapter.gd")
	for member in sessions:
		var session: Node = sessions[member]
		assert(views[member].commits == views[HOST].commits and session.shop_barrier.sequence == 3)
		assert(session.checkpoints.store.load_local(views[member].commits[0]).players_data[0].gold == member - HOST)
		assert(bridge.restore_local(session.checkpoints.store, selected.id).players_data[0].gold == member - HOST)
		assert(adapter.stage_next_wave(session, views[member], 34000))
	pump_shops(sessions, 34000)
	var delayed: Dictionary = sessions[GUEST].steam.sent_packets.pop_front()
	assert(delayed.peer_id == HOST)
	pump_shops(sessions, 35100)
	assert(not host.checkpoints.ready(35100))
	host.shop_barrier.poll(host, 36200)
	var retries := []
	for packet in host.steam.sent_packets:
		var message: Dictionary = JSON.parse(packet.data.get_string_from_utf8().substr(4)).result
		if message.type == Session.CheckpointExchange.REQUEST:
			retries.append(packet.peer_id)
	assert(retries == [GUEST])
	host.steam.incoming.append({"remote_steam_id": GUEST, "data": delayed.data})
	host._read_packets(36201)
	assert(host.checkpoints.ready(36201))
	for step in range(4):
		pump_shops(sessions, 36202 + step * 1100)
	assert(views[HOST].waves.size() == 1)
	for member in sessions:
		var session: Node = sessions[member]
		assert(views[member].waves == views[HOST].waves)
		var local_state: Dictionary = session.checkpoints.store.load_local(views[member].waves[0])
		assert(Store.boundary_phase(local_state) == Store.WAVE and local_state.current_wave == encoded.current_wave + 1)
		assert(local_state.players_data[0].gold == member - HOST)
		session.clear_online_shop(views[member])
	if OS.get_cmdline_args().has("--disable-mods"):
		for session in sessions.values():
			assert(session.query_checkpoints(100))
		pump_shops(sessions, 101)
		pump_shops(sessions, 102)
		assert(adapter.restore_shared_boundary(host, 103))
		assert(test_enemy_stream(adapter, sessions, views[HOST].waves[0]))
	for session in sessions.values():
		session.shutdown()
		session.free()
	for view in views.values():
		view.free()
	print("NetPotatoProbe: eight simulated shops confirmed after lost and expired requests")
	print("NetPotatoProbe: eight simulated next-wave saves confirmed with delayed reply and targeted retry")
	print("NetPotatoProbe: eight simulated players restored individual V3 saves at the last matching barrier")
