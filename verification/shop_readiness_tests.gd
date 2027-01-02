extends SceneTree

const Barrier = preload("../run/shop_barrier.gd")
const HOST := 101
const GUEST := 102
const THIRD := 103

class FakeStore:
	extends Reference
	var saves := 0
	func context_id() -> String:
		return "shop-readiness-test"
	func save_candidate(_sequence: int, _barrier: String, snapshot: Dictionary, _base: String) -> Dictionary:
		assert(not snapshot.empty())
		saves += 1
		return {"id": "ready-checkpoint".sha256_text()}
	func load_local(_checkpoint_id: String) -> Dictionary:
		return {"available": true}

class FakeExchange:
	extends Reference
	var store := FakeStore.new()
	var peers := []
	var shop_receipt := {}
	var prepared_wave := ""
	func common_candidate(_now: int) -> Dictionary:
		return {"id": "previous-shop".sha256_text()}
	func next_sequence() -> int:
		return 2
	func invalidate_query() -> void:
		pass

class ShopView:
	extends Control
	var barrier: Reference
	var local_id := 0
	var forced := 0
	var committed := 0
	func netp_force_ready() -> void:
		forced += 1
		if barrier.vote.empty():
			barrier.vote = str(local_id).sha256_text()
			barrier._snapshot = {"local_id": local_id}
	func netp_commit_ready(_checkpoint_id: String, _now: int) -> void:
		committed += 1
	func netp_commit_wave(_checkpoint_id: String) -> void:
		pass

class ShopSession:
	extends Node
	var checkpoints := FakeExchange.new()
	var shop_barrier: Reference
	var local_id := 0
	var packets := []
	var failures := []
	var active := true
	func is_room_owner() -> bool:
		return local_id == HOST
	func room_owner_id() -> int:
		return HOST
	func can_sync_shop() -> bool:
		return active
	func can_use_run_checkpoints() -> bool:
		return true
	func send_payload(peer_id: int, payload: String) -> void:
		packets.append({"peer": peer_id, "message": JSON.parse(payload).result})
	func fail_shop(reason: String) -> void:
		failures.append(reason)

var sessions := {}
var views := {}


func _init() -> void:
	call_deferred("run")


func setup() -> void:
	for local_id in [HOST, GUEST, THIRD]:
		var session := ShopSession.new()
		var view := ShopView.new()
		session.local_id = local_id
		view.local_id = local_id
		session.checkpoints.peers = [HOST, GUEST, THIRD]
		session.checkpoints.peers.erase(local_id)
		session.shop_barrier = Barrier.new()
		assert(session.shop_barrier.bind(view, session.checkpoints, 0))
		view.barrier = session.shop_barrier
		sessions[local_id] = session
		views[local_id] = view


func teardown() -> void:
	for local_id in sessions:
		assert(sessions[local_id].failures.empty())
		views[local_id].free()
		sessions[local_id].free()
	sessions.clear()
	views.clear()


func pump(now: int, drop_host_force: bool = false) -> void:
	for session in sessions.values():
		session.shop_barrier.poll(session, now)
	for _round_index in range(4):
		for session in sessions.values():
			var outgoing: Array = session.packets.duplicate()
			session.packets.clear()
			for packet in outgoing:
				if drop_host_force and session.local_id == HOST and packet.message.get("force", false) == true:
					continue
				var target: Node = sessions[packet.peer]
				if packet.message.type == Barrier.REQUEST:
					Barrier.reply_to_request(target, session.local_id, packet.message)
				else:
					target.shop_barrier.receive(target, session.local_id, packet.message, now)


func run() -> void:
	get_root().get_node("CursorManager").set_process(false)
	var online_shop: Script = load(get_script().resource_path.get_base_dir() + "/../ui/online_shop.gd")
	assert(online_shop != null)
	setup()
	pump(1)
	for session in sessions.values():
		assert(session.shop_barrier.ready_count() == 0)
		assert(session.checkpoints.store.saves == 0)
	views[GUEST].netp_force_ready()
	pump(1002)
	for session in sessions.values():
		assert(session.shop_barrier.ready_count() == 1)
		assert(session.checkpoints.store.saves == 0)
	views[HOST].netp_force_ready()
	pump(2003)
	pump(3004)
	for session in sessions.values():
		assert(session.shop_barrier.ready_count() == 2)
		assert(session.checkpoints.store.saves == 0)
	views[THIRD].netp_force_ready()
	for now in range(4005, 10020, 1002):
		pump(now)
	for local_id in sessions:
		assert(sessions[local_id].shop_barrier.ready_count() == 3)
		assert(sessions[local_id].checkpoints.store.saves == 1)
		assert(views[local_id].committed == 1)
	teardown()
	print("NetPotatoProbe: PASS shop readiness 0/3, 1/3, 2/3 and all-ready save barrier")
	setup()
	assert(not sessions[GUEST].shop_barrier.request_force(sessions[GUEST]))
	var forged := {"type": Barrier.REQUEST, "context": sessions[HOST].checkpoints.store.context_id(),
		"base": sessions[HOST].shop_barrier.base, "sequence": 2, "request": "forged".sha256_text(), "force": true}
	Barrier.reply_to_request(sessions[HOST], GUEST, forged)
	forged.base = "old-shop".sha256_text()
	Barrier.reply_to_request(sessions[GUEST], HOST, forged)
	yield(self, "idle_frame")
	assert(views[HOST].forced == 0 and views[GUEST].forced == 0)
	assert(not sessions[HOST].shop_barrier.request_force(sessions[HOST]))
	views[HOST].netp_force_ready()
	assert(sessions[HOST].shop_barrier.request_force(sessions[HOST]))
	assert(not sessions[HOST].shop_barrier.request_force(sessions[HOST]))
	yield(self, "idle_frame")
	pump(1, true)
	assert(views[GUEST].forced == 0 and views[THIRD].forced == 0)
	for now in range(1002, 10020, 1002):
		pump(now)
		yield(self, "idle_frame")
	for local_id in sessions:
		assert(views[local_id].forced == 1 and views[local_id].committed == 1)
		assert(sessions[local_id].checkpoints.store.saves == 1)
	assert(not sessions[HOST].shop_barrier.request_force(sessions[HOST]))
	teardown()
	print("NetPotatoProbe: PASS host-only force, stale request rejection and dropped-force retry")
	setup()
	views[GUEST].netp_force_ready()
	pump(1)
	sessions[HOST].checkpoints.peers.erase(GUEST)
	sessions[HOST].shop_barrier.roster_changed()
	assert(sessions[HOST].shop_barrier.ready_count() == 0)
	assert(sessions[HOST].shop_barrier.saved.empty())
	assert(views[HOST].committed == 0)
	teardown()
	print("NetPotatoProbe: PASS roster removal and fresh shop readiness reset")
	print("NetPotatoProbe: shop readiness and host force-start tests passed")
	quit()
