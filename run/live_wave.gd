extends Reference

const Wave = preload("practice_wave.gd")
const Timeline = preload("enemy_timeline.gd")
const MotionBaseline = preload("motion_baseline.gd")
const Store = preload("checkpoint_store.gd")
const Prediction = preload("practice_prediction.gd")
const LinkProbe = preload("../session/link_probe.gd")
const KEY := "netpotato_wave_v1"
const PACKET := "practice_v3"
const STEP_MS := Prediction.STEP_MS
const INPUT_TIMEOUT := 500
const IDLE_HEARTBEAT_MS := 200
const STALL_MS := 3000

var rules := Wave.new()
var player := ""
var run_id := ""
var team := []
var host := ""
var epoch := 0
var frame := {}
var timeline := Timeline.new()
var _motion := MotionBaseline.new(Wave.BIRTH, Wave.POS_X)
var _key_players := {}
var _refresh_at := 0
var keyframe := false
var present := []
var phase := "waiting"
var movement := Vector2.ZERO
var _reports := {}
var _inputs := {}
var _applied := {}
var _prediction := Prediction.new()
var _ack := {}
var _baseline := ""
var _next_step := 0
var _next_send := 0
var _last_frame := -1
var _input_number := 0
var _stopped_at_input := 0
var _next_idle := 0
var _origin_epoch := 0
var _before_absence := ""


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func descriptor(identity: String, term: int, authority: String, members: Array) -> String:
	return JSON.print({"run": identity, "epoch": term, "host": authority, "team": members})


func accept(description: String, local_id: String, launching := false) -> bool:
	if description.empty() or description.length() > 512:
		return false
	var parsed := JSON.parse(description)
	if parsed.error != OK or not parsed.result is Dictionary:
		return false
	var data: Dictionary = parsed.result
	if not Store.is_digest(data.get("run")) or not Store.valid_number(data.get("epoch"), epoch + 1):
		return false
	if not data.get("team") is Array or data.team.size() < 2 or data.team.size() > 8 or not local_id in data.team or not data.get("host") in data.team:
		return false
	var previous := ""
	for member in data.team:
		if not member is String or member.length() != 17 or not member.is_valid_integer() or int(member) <= 0 or str(int(member)) != member or member <= previous:
			return false
		previous = member
	if epoch > 0 and (data.run != run_id or data.team != team):
		return false
	if launching and (epoch != 0 or data.epoch != 1 or data.host != local_id):
		return false
	if epoch == 0 and not rules.load_rules():
		return false
	var reattaching: bool = epoch == 0 and not launching and data.host == local_id
	player = local_id
	run_id = data.run
	team = data.team
	host = data.host
	epoch = int(data.epoch)
	timeline = Timeline.new()
	_motion = MotionBaseline.new(Wave.BIRTH, Wave.POS_X)
	_key_players = {}
	_refresh_at = 0
	keyframe = false
	phase = "reattaching" if reattaching else "collecting"
	_before_absence = ""
	_reports.clear()
	_inputs.clear()
	_applied.clear()
	_prediction.reset()
	_input_number = 0
	_stopped_at_input = 0
	_next_idle = 0
	_ack.clear()
	_baseline = ""
	_next_send = 0
	_last_frame = -1
	if launching:
		frame = rules.initial(team)
		_origin_epoch = epoch
	return true


func set_present(members: Array) -> void:
	present = members
	for member in team:
		if not member in present:
			_inputs.erase(member)
			_applied.erase(member)
			_ack.erase(member)
			_reports.erase(member)
	if not host in present and phase != "waiting":
		_prediction.reset()
		_before_absence = phase
		phase = "waiting"
	elif host in present and phase == "waiting" and not _before_absence.empty():
		phase = _before_absence
		_before_absence = ""


func _message(kind: String, payload: Dictionary) -> String:
	payload.type = PACKET
	payload.kind = kind
	payload.run = run_id
	payload.epoch = epoch
	return JSON.print(payload)


func _replica() -> Dictionary:
	return {"source": _origin_epoch, "frame": frame}


func _digest(snapshot: Dictionary) -> String:
	return JSON.print(snapshot, "", true).sha256_text()


func _collect() -> void:
	_reports[player] = _replica()
	var newest := {}
	for member in present:
		if not _reports.has(member):
			return
		var report: Dictionary = _reports[member]
		if report.frame.empty():
			continue
		if newest.empty() or report.source > newest.source or (report.source == newest.source and report.frame.tick > newest.frame.tick):
			newest = report
	if newest.empty():
		return
	_baseline = _digest(newest.frame)
	for member in present:
		var report: Dictionary = _reports[member]
		if report.source == newest.source and report.frame.tick == newest.frame.tick and _digest(report.frame) != _baseline:
			phase = "conflict"
			return
	frame = newest.frame
	_origin_epoch = epoch
	_reports.clear()
	phase = "confirming"
	_next_send = 0


func receive(sender: String, message: Dictionary, now: int, probe: Reference = null) -> void:
	if sender == player or not sender in present or message.get("run") != run_id or message.get("epoch") != epoch or phase in ["waiting", "conflict"]:
		return
	var kind = message.get("kind")
	if player != host:
		if sender == host and kind in ["base", "state"]:
			_receive_frame(message, now, probe)
		return
	if kind == "report" and phase == "collecting":
		var source = message.get("source")
		if not Wave.bounded(source, epoch - 1) or not message.get("frame") is Dictionary:
			return
		if source == 0:
			if not message.frame.empty():
				return
		elif not rules.valid(message.frame, team):
			return
		_reports[sender] = {"source": int(source), "frame": message.frame}
	elif kind == "ack" and phase == "confirming" and message.get("digest") == _baseline:
		_ack[sender] = true
	elif kind == "input" and phase == "running":
		if not Store.valid_number(message.get("number"), 1) or not Wave.bounded(message.get("horizontal"), 200) or not Wave.bounded(message.get("vertical"), 200):
			return
		if not LinkProbe.valid_stamp(message.get("sample_ms")) or (_inputs.has(sender) and message.number <= _inputs[sender].number):
			return
		var age: int = probe.packet_age(int(message.sample_ms), now) if probe != null else 0
		if age >= INPUT_TIMEOUT:
			return
		var direction := Vector2(message.horizontal - 100, message.vertical - 100) / 100.0
		_inputs[sender] = {"direction": direction, "at": now - age, "number": int(message.number)}
	elif kind == "report" and phase in ["running", "finished"]:
		_next_send = 0


func _remember(snapshot: Dictionary) -> void:
	_motion.remember(int(snapshot.tick), snapshot.enemies)
	_key_players = snapshot.players.duplicate(true)


func _state(now: int) -> String:
	keyframe = phase != "running" or now >= _refresh_at
	var data := {"frame": frame, "host_ms": now, "applied": _applied}
	if keyframe:
		if phase == "running":
			_remember(frame)
			_refresh_at = now + 1000
	else:
		data.anchor = _motion.sequence
		data.frame = frame.duplicate()
		data.frame.enemies = _motion.encode(frame.enemies)
		data.frame.players = {}
		for member in team:
			if frame.players[member] != _key_players[member]:
				data.frame.players[member] = frame.players[member]
	return _message("base" if phase == "confirming" else "state", data)


func _receive_frame(message: Dictionary, now: int, probe: Reference) -> void:
	if message.has("anchor"):
		if message.kind != "state" or phase != "running" or not message.get("frame") is Dictionary:
			return
		if not message.frame.get("players") is Dictionary or message.frame.players.size() > team.size():
			return
		var expanded = _motion.expand(message.anchor, message.frame.get("enemies"), rules.enemy_limit)
		if expanded == null:
			return
		message = message.duplicate()
		message.frame = message.frame.duplicate()
		message.frame.enemies = expanded
		message.frame.players = message.frame.players.duplicate()
		for member in _key_players:
			if not message.frame.players.has(member):
				message.frame.players[member] = _key_players[member].duplicate()
	if not timeline.accepts(message.get("host_ms")) or not rules.valid(message.get("frame"), team):
		return
	if not message.get("applied") is Dictionary or message.applied.size() > team.size() - 1:
		return
	for member in message.applied:
		if not member in team or member == host or not Store.valid_number(message.applied[member], 1):
			return
	if not frame.empty() and message.frame.tick < frame.tick:
		return
	if message.kind == "base":
		if not phase in ["collecting", "confirming"]:
			return
		_baseline = _digest(message.frame)
		phase = "confirming"
		_next_send = 0
	else:
		if phase == "running" and message.frame.tick == frame.tick:
			return
		if phase != "running" or stalled(now):
			_next_send = 0
			_stopped_at_input = 0
		phase = "finished" if rules.finished(message.frame) else "running"
		if phase == "running" and not message.has("anchor"):
			_remember(message.frame)
	if phase == "running":
		var previous: Array = frame.players[player] if not frame.empty() else []
		var applied := int(message.applied.get(player, 0))
		if _stopped_at_input > 0 and applied >= _stopped_at_input:
			_stopped_at_input = -1
		_input_number = int(max(_input_number, applied))
		if probe != null and probe.packet_age(int(message.host_ms), now) >= Prediction.HORIZON_MS:
			_prediction.reset()
		else:
			_prediction.reconcile(rules, previous, message.frame.players[player], applied, now)
	else:
		_prediction.reset()
	frame = message.frame
	_origin_epoch = epoch
	_last_frame = now
	var rows := {}
	for enemy in frame.enemies:
		rows[enemy[Wave.BIRTH]] = {"position": Wave.position(enemy)}
	for member in team:
		if member != player:
			rows[-int(member)] = {"position": Wave.position(frame.players[member])}
	timeline.probe = probe
	timeline.push(int(message.host_ms), now, rows)


func local_position(now: int) -> Vector2:
	var row: Array = frame.players[player]
	if player == host or phase != "running":
		return Wave.position(row)
	return _prediction.display(rules, row, now)


func prediction_statistics() -> Dictionary:
	return _prediction.statistics()


func _guest_message(now: int) -> String:
	if phase == "collecting":
		return _message("report", _replica())
	if phase == "confirming":
		return _message("ack", {"digest": _baseline})
	if phase != "running":
		return ""
	if now - _last_frame >= STALL_MS:
		return _message("report", _replica())
	var quantized := (movement.limit_length(1.0) * 100).round()
	if quantized != Vector2.ZERO:
		_stopped_at_input = 0
	elif _stopped_at_input < 0 and now < _next_idle:
		return ""
	elif _stopped_at_input == 0:
		_stopped_at_input = _input_number + 1
	_next_idle = now + IDLE_HEARTBEAT_MS
	_input_number += 1
	if frame.players[player][Wave.HP] > 0:
		_prediction.record(_input_number, quantized / 100.0, now)
	return _message("input", {"number": _input_number, "sample_ms": now, "horizontal": int(quantized.x) + 100, "vertical": int(quantized.y) + 100})


func stalled(now: int) -> bool:
	return player != host and phase == "running" and now - _last_frame >= STALL_MS


func step(now: int, accepted: Array) -> String:
	if not host in present or not player in present or phase in ["waiting", "conflict"]:
		return ""
	if player != host:
		if now < _next_send or not int(host) in accepted:
			return ""
		_next_send = Timeline.next_deadline(_next_send, now, STEP_MS if phase == "running" and not stalled(now) else 300)
		return _guest_message(now)
	if phase == "collecting":
		_collect()
	if phase == "confirming":
		var ready := true
		for member in present:
			if member != player and (not _ack.has(member) or not int(member) in accepted):
				ready = false
		if ready:
			phase = "running"
			_next_step = now + STEP_MS
			_next_send = 0
	if phase == "running" and now >= _next_step:
		var directions := {player: movement}
		for member in _inputs:
			if int(member) in accepted and now - _inputs[member].at < INPUT_TIMEOUT:
				directions[member] = _inputs[member].direction
				_applied[member] = _inputs[member].number
		_next_step = int(max(_next_step, now - STEP_MS * 2))
		while now >= _next_step:
			rules.advance(frame, run_id, present, directions)
			_next_step += STEP_MS
	if phase == "running" and rules.finished(frame):
		phase = "finished"
		_next_send = 0
	if now < _next_send or not phase in ["running", "confirming", "finished"]:
		return ""
	_next_send = Timeline.next_deadline(_next_send, now, Timeline.INTERVAL_MS if phase == "running" else 500)
	return _state(now)
