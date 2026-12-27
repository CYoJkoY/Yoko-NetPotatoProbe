extends Reference

const Wave = preload("practice_wave.gd")
const STEP_MS := 1000 / Wave.HZ
const MAX_STEPS := 5
const HORIZON_MS := MAX_STEPS * STEP_MS
const CORRECTION_MS := 100

var _pending := []
var _correction := Vector2.ZERO
var _confirmed_at := -1
var _errors := []
var _hard_corrections := 0


func reset() -> void:
	_pending.clear()
	_correction = Vector2.ZERO
	_confirmed_at = -1
	_errors.clear()
	_hard_corrections = 0


func record(number: int, direction: Vector2, now: int) -> void:
	if _confirmed_at < 0 or now - _confirmed_at >= HORIZON_MS:
		return
	_pending.append({"number": number, "direction": direction, "at": now})
	if _pending.size() > MAX_STEPS:
		_pending.pop_front()


func reconcile(rules: Reference, previous: Array, confirmed: Array, applied: int, now: int) -> void:
	if confirmed[Wave.HP] <= 0:
		reset()
		return
	var smooth := _confirmed_at >= 0 and now - _confirmed_at < HORIZON_MS and not previous.empty()
	var before := display(rules, previous, now) if smooth else Vector2.ZERO
	while not _pending.empty() and (_pending.front().number <= applied or now - _pending.front().at >= HORIZON_MS):
		_pending.pop_front()
	if not smooth:
		_pending.clear()
	_confirmed_at = now
	_correction = Vector2.ZERO
	if smooth:
		var difference := before - display(rules, confirmed, now)
		_errors.append(difference.length())
		if _errors.size() > 128:
			_errors.pop_front()
		if difference.length() <= float(rules.potato.speed) * CORRECTION_MS / 1000.0:
			_correction = difference
		else:
			_hard_corrections += 1
			_pending.clear()


func statistics() -> Dictionary:
	var ordered: Array = _errors.duplicate()
	ordered.sort()
	var total := 0.0
	for value in ordered:
		total += value
	return {"samples": ordered.size(), "mean_distance": 0.0 if ordered.empty() else total / ordered.size(), "p95_distance": 0.0 if ordered.empty() else ordered[int(ceil(ordered.size() * 0.95)) - 1], "hard_corrections": _hard_corrections, "pending": _pending.size()}


func display(rules: Reference, confirmed: Array, now: int) -> Vector2:
	var origin := Wave.position(confirmed)
	if _confirmed_at < 0 or now - _confirmed_at >= HORIZON_MS + CORRECTION_MS:
		return origin
	var row := confirmed.duplicate()
	var point := origin
	for command in _pending:
		var start := point
		rules.move_player(row, command.direction)
		var progress := clamp(float(now - command.at) / STEP_MS, 0.0, 1.0)
		point = start.linear_interpolate(Wave.position(row), progress)
	var elapsed := now - _confirmed_at
	point += _correction * clamp(1.0 - float(elapsed) / CORRECTION_MS, 0.0, 1.0)
	point.x = clamp(point.x, 0, Wave.WIDTH)
	point.y = clamp(point.y, 0, Wave.HEIGHT)
	return point.linear_interpolate(origin, clamp(float(elapsed - HORIZON_MS) / CORRECTION_MS, 0.0, 1.0))
