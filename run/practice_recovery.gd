extends Reference

signal resume_failed(reason)

const Exchange = preload("checkpoint_exchange.gd")
const PracticeStore = preload("practice_store.gd")
const PACKET := "practice_checkpoint_v2"
const INTERVAL := 60

var exchange := Exchange.new()
var disk := PracticeStore.new()
var resuming := false
var notice := ""
var _request := ""
var _deadline := 0
var _epoch := 0
var _next_tick := 10
var _saved_tick := -1
var _retry_at := 0
var _pending := {}


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func configure(player: int, peers: Array, manifest: Dictionary, folder: String) -> bool:
	if folder.empty() or not disk.rules.load_rules():
		return false
	exchange.store = disk
	if not exchange.configure(PracticeStore.SLOT.sha256_text(), player, peers, manifest, folder):
		return false
	disk.team = [str(player)]
	for peer in peers:
		disk.team.append(str(peer))
	disk.team.sort()
	return true


func _broadcast(session: Node, packet: Dictionary) -> bool:
	var text := JSON.print(packet)
	for peer in exchange.peers:
		if not session.send_payload(peer, text):
			return false
	return true


func _cancel(reason: String) -> void:
	_request = ""
	if resuming:
		resuming = false
		emit_signal("resume_failed", reason)
	else:
		notice = reason


func begin(session: Node, now: int, resume: bool) -> bool:
	if not _request.empty():
		return false
	resuming = resume
	_epoch = 0 if resume else session.live.epoch
	var query: Dictionary = JSON.parse(exchange.query(now)).result
	_request = query.request
	_deadline = now + Exchange.TIMEOUT_MS
	_retry_at = now + 1000
	var packet := {"type": PACKET, "epoch": _epoch, "body": query}
	if not _broadcast(session, packet):
		_cancel("检查点请求未送达")
		return false
	return true


func _track_write(wave: Reference, request: String, checkpoint: String, tick: int, now: int) -> void:
	_saved_tick = tick
	_next_tick = _saved_tick + INTERVAL
	_pending = {"request": request, "id": checkpoint, "epoch": wave.epoch, "deadline": now + Exchange.TIMEOUT_MS, "waiting": exchange.peers.duplicate()}
	notice = "本机已保存 %d 秒" % int(_saved_tick / float(PracticeStore.Wave.HZ))


func _unconfirmed() -> void:
	_pending.clear()
	notice = "仅确认本机保存，续局可能回退"


func _receipt(kind: String, request: String, checkpoint: String, term: int) -> Dictionary:
	return {"type": PACKET, "epoch": term, "body": {"type": kind, "context": disk.context_id(), "request": request, "id": checkpoint}}


func _confirm(session: Node, sender: int, body: Dictionary, now: int) -> void:
	var wave: Reference = session.live
	if wave == null or _pending.empty() or _pending.epoch != wave.epoch or now >= _pending.deadline:
		return
	if body.request != _pending.request or body.get("id") != _pending.id or not session._roster_matches(exchange.peers):
		return
	if wave.player == wave.host:
		if not sender in _pending.waiting:
			return
		if body.type == "failed":
			_unconfirmed()
			return
		if body.type != "saved":
			return
		_pending.waiting.erase(sender)
		if not _pending.waiting.empty():
			return
		_broadcast(session, _receipt("shared", body.request, _pending.id, wave.epoch))
	elif str(sender) != wave.host or body.type != "shared":
		return
	_pending.clear()
	notice = "全员已确认 %d 秒" % int(_saved_tick / float(PracticeStore.Wave.HZ))


func receive(session: Node, sender: int, packet: Dictionary, now: int) -> void:
	var wave: Reference = session.live
	var term: int = 0 if wave == null else wave.epoch
	if not sender in exchange.peers or packet.get("epoch") != term or not packet.get("body") is Dictionary:
		return
	var body: Dictionary = packet.body
	if body.get("context") != disk.context_id() or not Exchange.Store.is_digest(body.get("request")):
		return
	if body.get("type") in ["saved", "failed", "shared"]:
		_confirm(session, sender, body, now)
		return
	var authority: int = session.room_owner_id() if wave == null else int(wave.host)
	if authority == session.local_player_id():
		if body.get("type") == Exchange.RESPONSE and body.request == _request:
			exchange.receive(sender, body, now)
		return
	if sender != authority:
		return
	if body.get("type") == Exchange.REQUEST:
		var reply := exchange.receive(sender, body, now)
		if reply.empty():
			return
		_epoch = term
		_request = body.request if wave != null else ""
		_deadline = now + Exchange.TIMEOUT_MS
		session.send_payload(sender, JSON.print({"type": PACKET, "epoch": term, "body": JSON.parse(reply).result}))
	elif body.get("type") == "write" and wave != null and _epoch == term and body.request == _request and now < _deadline:
		_request = ""
		if not Exchange.Store.valid_number(body.get("sequence"), 1) or not body.get("base") is String or not Exchange.Store.is_digest(body.get("id")):
			return
		_pending.clear()
		var saved := ""
		if body.get("run") == wave.run_id and body.get("frame") is Dictionary:
			saved = disk.write_frame(int(body.sequence), body.base, wave.run_id, body.frame, body.id)
		if saved == body.id:
			_track_write(wave, body.request, saved, int(body.frame.tick), now)
		else:
			notice = "本机保存失败"
		session.send_payload(sender, JSON.print(_receipt("saved" if saved == body.id else "failed", body.request, body.id, term)))


func needs_snapshot(wave: Reference) -> bool:
	return wave.frame.tick != _saved_tick and (wave.phase == "finished" or wave.frame.tick >= _next_tick)


func poll(session: Node, now: int, broadcast: bool) -> void:
	var wave: Reference = session.live
	if not _pending.empty() and (wave == null or _pending.epoch != wave.epoch or now >= _pending.deadline or not session._roster_matches(exchange.peers)):
		_unconfirmed()
	if resuming:
		if wave != null or not session.is_room_owner() or not session._roster_matches(exchange.peers):
			_cancel("成员或权限已变更，请重新核对进度。")
		elif now >= _deadline:
			_cancel("核对超时，请全员确认连接后重试。")
		elif exchange.ready(now):
			_resume(session, now)
		return
	if wave == null or wave.player != wave.host or not wave.phase in ["running", "finished"]:
		return
	if not _request.empty() and (_epoch != wave.epoch or now >= _deadline):
		_cancel("检查点核对中断")
	if not broadcast or not needs_snapshot(wave):
		return
	if wave.team != disk.team or not session._roster_matches(exchange.peers):
		notice = "等待原班成员到齐再保存"
		return
	if _request.empty():
		if now >= _retry_at:
			begin(session, now, false)
		return
	if not exchange.ready(now):
		return
	var base: String = exchange.common_candidate(now).get("id", "")
	var sequence := exchange.next_sequence()
	var request := _request
	_request = ""
	_pending.clear()
	var saved := disk.write_frame(sequence, base, wave.run_id, wave.frame)
	if saved.empty():
		notice = "本机保存失败"
		return
	var write := {"type": "write", "request": request, "id": saved, "context": disk.context_id(), "sequence": sequence,
		"base": base, "run": wave.run_id, "frame": wave.frame}
	_track_write(wave, request, saved, wave.frame.tick, now)
	if not _broadcast(session, {"type": PACKET, "epoch": wave.epoch, "body": write}):
		_pending.clear()
		notice = "部分保存请求未送达"


func _resume(session: Node, now: int) -> void:
	var common := exchange.common_candidate(now)
	var state := disk.load_local(common.get("id", ""))
	if state.empty():
		_cancel("没有共同存档，请核对原成员、游戏版本和 Mod。")
	elif disk.rules.finished(state.frame):
		_cancel("上一局已结束，请开始新练习。")
	elif not session._launch_wave(state.run, disk.team, state.frame):
		_cancel("恢复失败，未开始新练习。")
	else:
		resuming = false
		_request = ""
		_saved_tick = state.frame.tick
		_next_tick = _saved_tick + INTERVAL
		notice = "已恢复至 %d 秒" % int(_saved_tick / float(PracticeStore.Wave.HZ))
