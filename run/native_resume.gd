extends Node

const Adapter = preload("solo_run_adapter.gd")
const Store = preload("checkpoint_store.gd")
const Vanilla = preload("vanilla_run_adapter.gd")
const TIMEOUT_MS := 30000
const RETRY_MS := 500

var _session: Node
var _exchange: Reference
var _branch: Reference
var _checkpoint := ""
var _deadline := 0
var _retry := 0
var _committed := false


func open_slot(session: Node, slot: int, create: bool, folder: String, reduced: bool = false, selected_run: String = "") -> String:
	if slot < 1 or slot > 99 or not ProgressData.has_method("netp_start_wave"):
		return "原版联机实验未启用。"
	if selected_run.empty() and (not OS.has_feature("editor") or not DebugService.disable_saving):
		return "请从房间的开始对局按钮选择角色和武器。"
	if not selected_run.empty() and (not ProgressData.netp_progress_isolated() or session.native_launch.get("id") != selected_run or session.native_launch.get("action") != "configure"):
		return "房间的对局设置已失效，请重新开始。"
	var previous := RunData.get_tree().current_scene
	if previous == null or previous is Main or previous.has_node("NetPotatoResume") or previous.is_queued_for_deletion() or not _safe_boundary():
		return "当前场景无法开始原版对局。"
	var identity := (("native-dev-v1:" + str(slot)) if selected_run.empty() else ("native-run-v1:" + selected_run)).sha256_text()
	if not session.open_checkpoints(identity, folder):
		return "请确认所有成员均已通过校验。"
	if selected_run.empty() and not ProgressData.netp_begin_isolation(previous):
		return "无法安全隔离原版进度，请先退出正在运行的联机局。"
	var store: Reference = session.checkpoints.store
	if reduced:
		if create or not session.begin_roster_recovery(OS.get_ticks_msec()):
			ProgressData.netp_end_isolation()
			return "减员续局需要原队伍中的至少两人和空白目标槽。"
		_branch = session.roster_recovery
	elif create:
		if store.has_local_files():
			ProgressData.netp_end_isolation()
			return "此槽已有本地进度，请继续对局或更换槽位。"
		if selected_run.empty():
			RunData.reset()
			RunData.current_wave = 1
			RunData.current_zone = 0
			RunData.add_character(load("res://items/characters/well_rounded/well_rounded_data.tres"), 0)
			RunData.add_weapon(load("res://weapons/ranged/pistol/1/pistol_data.tres"), 0, true)
			RunData.current_background = ItemService.backgrounds[0]
		if Adapter.save_wave_boundary(session, 1, identity, "").empty():
			ProgressData.netp_end_isolation()
			return "无法写入首波进度，请检查本地存档。"
	elif store.candidates().empty():
		ProgressData.netp_end_isolation()
		return "此槽没有可用进度，请核对成员、版本与槽位。"
	if begin(session):
		if not selected_run.empty():
			_deadline = OS.get_ticks_msec() + 180000
		return ""
	session.roster_recovery = null
	ProgressData.netp_end_isolation()
	return "当前场景无法继续原版对局。"


func begin(session: Node) -> bool:
	if _exchange != null or not _available(session):
		return false
	var previous := RunData.get_tree().current_scene
	if previous == null or previous is Main or previous.is_queued_for_deletion() or previous.has_node("NetPotatoResume"):
		return false
	_session = session
	_exchange = session.checkpoints
	_exchange.cancel_transition()
	_deadline = OS.get_ticks_msec() + TIMEOUT_MS
	name = "NetPotatoResume"
	previous.add_child(self)
	return true


func _available(session: Node) -> bool:
	if not ProgressData.has_method("netp_start_wave") or not ProgressData.netp_progress_isolated():
		return false
	if not is_instance_valid(session) or session.is_queued_for_deletion() or not session.can_use_run_checkpoints() or session.shop_barrier != null:
		return false
	return _safe_boundary()


func _safe_boundary() -> bool:
	return not ProgressData.netp_run_active() and not RunData.get_tree().paused and Vanilla.at_solo_boundary(RunData, true)


func _exit_tree() -> void:
	if is_instance_valid(_session) and _branch != null and _session.roster_recovery == _branch:
		_session.roster_recovery = null
	if not _committed and _exchange != null and _exchange.enemy_stream == null:
		_exchange.cancel_transition()
		ProgressData.call_deferred("netp_end_isolation")


func _fail(reason: String) -> void:
	set_process(false)
	queue_free()
	if is_instance_valid(_session) and _session.checkpoints == _exchange and _exchange.enemy_stream == null:
		_session.fail_wave(_exchange, reason)


func _process(_delta: float) -> void:
	var now := OS.get_ticks_msec()
	if not _available(_session) or _session.checkpoints != _exchange or get_parent() != get_tree().current_scene or get_parent().is_queued_for_deletion():
		_fail("续局已中断，房间成员或游戏场景发生变化。")
		return
	if now >= _deadline or (_branch != null and now >= _branch.deadline):
		_fail("核对共同进度超时，请确认所有队友都在续局。")
		return
	if _branch != null and _branch.saved.empty():
		_poll_branch(now)
		return
	if _exchange.ready(now):
		var shared: Dictionary = _session.shared_checkpoint(now)
		if _branch != null and shared.empty() and _checkpoint.empty():
			_exchange.invalidate_query()
			return
		if _branch != null and shared.get("id") != _branch.saved:
			_fail("减员续局的目标进度已变化。")
			return
		if shared.empty() or (not _checkpoint.empty() and shared.id != _checkpoint):
			_fail("未找到一致的共同进度，请检查队伍和存档。")
			return
		if _checkpoint.empty():
			var state := Adapter.restore(_exchange.store, shared.id)
			if not _supported(state):
				_fail("本地进度不可用或不支持此波次。")
				return
			if Store.boundary_phase(state) == Store.SHOP:
				var shop := Adapter.open_shared_shop(_session, now, get_parent())
				if shop == null:
					_fail("无法恢复共同商店进度。")
					return
				shop.connect("netp_wave_ready", ProgressData, "netp_on_wave_ready", [shop, weakref(get_parent())], CONNECT_ONESHOT)
				_session.native_source = _exchange
				_committed = true
				queue_free()
				return
			_checkpoint = shared.id
			_exchange.prepared_wave = _checkpoint
			_retry = now
		elif _exchange.everyone_prepared(_checkpoint, now):
			if not Adapter.restore_shared_boundary(_session, now):
				_fail("无法加载本地波次进度。")
				return
			_session.native_source = _exchange
			_committed = true
			queue_free()
			ProgressData.netp_start_wave(_session, _exchange, weakref(get_parent()), _checkpoint)
			return
		_exchange.invalidate_query()
	if now >= _retry:
		_retry = now + RETRY_MS
		_session.query_checkpoints(now, true)


func _poll_branch(now: int) -> void:
	if _branch != _session.roster_recovery or _branch.target != _exchange:
		_fail("减员续局已取消。")
		return
	if _branch.source.ready(now):
		var shared: Dictionary = _branch.source.common_candidate(now)
		if shared.empty() or not _supported(Adapter.restore(_branch.source.store, shared.id)) or not _branch.confirm(shared.id, now):
			_fail("无法核对或另存共同进度，请检查原存档和目标槽。")
			return
		if not _branch.saved.empty():
			_retry = now
			return
	if now >= _retry:
		_retry = now + RETRY_MS
		_branch.query(_session, now)


func _supported(state: Dictionary) -> bool:
	if state.empty() or not Vanilla.valid_native_state(state) or state.is_endless_run:
		return false
	var zone = ZoneService.get_zone_data(state.current_zone)
	return zone != null and state.current_wave <= state.nb_of_waves and state.current_wave <= zone.waves_data.size()
