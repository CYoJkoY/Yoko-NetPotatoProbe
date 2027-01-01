extends Reference

const MAX_COMMANDS := 128
const WIRE_COMMANDS := 8
const MAX_COORD := 1000000.0
const MAX_GENERATION := 2147483647
const TELEPORT_DISTANCE := 256.0

var generation := 0
var sequence := 0
var acknowledged := 0
var rebases := 0
var corrections := 0
var replayed := 0
var origin := Vector2.ZERO
var _last := Vector2.ZERO
var _commands := []
var _head := 0
var _count := 0


static func coordinate(value) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_REAL] and not is_nan(value) and not is_inf(value) and abs(value) <= MAX_COORD


static func serial(value, minimum: int = 0) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_REAL] and value >= minimum and value <= MAX_GENERATION and int(value) == value


static func valid(message) -> bool:
	if not message is Dictionary or not serial(message.get("generation"), 1) or not serial(message.get("base")):
		return false
	if message.has("borders") and typeof(message.borders) != TYPE_BOOL:
		return false
	var anchor = message.get("origin")
	var commands = message.get("commands")
	if not anchor is Array or anchor.size() != 2 or not coordinate(anchor[0]) or not coordinate(anchor[1]) or not commands is Array or commands.size() > MAX_COMMANDS:
		return false
	var previous := int(message.base)
	var point := Vector2(anchor[0], anchor[1])
	for command in commands:
		if not command is Array or command.size() != 3 or not serial(command[0], previous + 1) or command[0] != previous + 1 or not coordinate(command[1]) or not coordinate(command[2]):
			return false
		point += Vector2(command[1], command[2])
		if not coordinate(point.x) or not coordinate(point.y):
			return false
		previous = int(command[0])
	return true


func reset(position: Vector2) -> void:
	generation += 1
	sequence = 0
	acknowledged = 0
	origin = position
	_last = position
	_commands.resize(MAX_COMMANDS)
	_head = 0
	_count = 0


func record(position: Vector2) -> void:
	if not coordinate(position.x) or not coordinate(position.y):
		return
	var travel := position - _last
	if generation == 0 or travel.length_squared() > TELEPORT_DISTANCE * TELEPORT_DISTANCE or _count == MAX_COMMANDS or sequence == MAX_GENERATION:
		if generation > 0:
			rebases += 1
		reset(position)
		return
	if travel == Vector2.ZERO:
		return
	sequence += 1
	_commands[(_head + _count) % MAX_COMMANDS] = [sequence, travel.x, travel.y]
	_count += 1
	_last = position


func packet(limit: int = MAX_COMMANDS) -> Dictionary:
	var commands := []
	for index in range(min(_count, clamp(limit, 0, MAX_COMMANDS))):
		commands.append(_commands[(_head + index) % MAX_COMMANDS])
	return {"generation": generation, "base": acknowledged, "origin": [origin.x, origin.y], "commands": commands}


func reconcile(ack: Dictionary, bounds: Rect2 = Rect2(), constrain: bool = false) -> bool:
	if ack.get("generation") != generation or not serial(ack.get("sequence"), acknowledged) or ack.sequence > sequence or not coordinate(ack.get("x")) or not coordinate(ack.get("y")):
		return false
	var point := Vector2(ack.x, ack.y)
	if ack.sequence == acknowledged and origin.is_equal_approx(point):
		return false
	while _count > 0 and _commands[_head][0] <= ack.sequence:
		_commands[_head] = null
		_head = (_head + 1) % MAX_COMMANDS
		_count -= 1
	acknowledged = int(ack.sequence)
	origin = point
	for index in range(_count):
		var command: Array = _commands[(_head + index) % MAX_COMMANDS]
		point += Vector2(command[1], command[2])
		if constrain:
			point.x = clamp(point.x, bounds.position.x, bounds.end.x)
			point.y = clamp(point.y, bounds.position.y, bounds.end.y)
	replayed += _count
	if not _last.is_equal_approx(point):
		corrections += 1
	_last = point
	return true


func position() -> Vector2:
	return _last


func pending_count() -> int:
	return _count


static func advance(previous: Dictionary, message: Dictionary, bounds: Rect2, constrain: bool) -> Dictionary:
	if not valid(message):
		return {}
	var state := previous
	if state.empty() or message.generation > state.generation:
		state = {"generation": int(message.generation), "sequence": int(message.base), "position": Vector2(message.origin[0], message.origin[1])}
	elif message.generation < state.generation or message.base > state.sequence:
		return {}
	var latest: int = message.base + message.commands.size()
	if latest < state.sequence:
		return {}
	var point: Vector2 = state.position
	var serial_number: int = state.sequence
	for command in message.commands:
		if command[0] <= serial_number:
			continue
		point += Vector2(command[1], command[2])
		if constrain:
			point.x = clamp(point.x, bounds.position.x, bounds.end.x)
			point.y = clamp(point.y, bounds.position.y, bounds.end.y)
		serial_number = int(command[0])
	if constrain:
		point.x = clamp(point.x, bounds.position.x, bounds.end.x)
		point.y = clamp(point.y, bounds.position.y, bounds.end.y)
	return {"generation": state.generation, "sequence": serial_number, "position": point}
