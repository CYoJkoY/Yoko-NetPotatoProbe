extends Reference

const WIDTH := 2000
const HEIGHT := 1000
const HZ := 20
const MAX_HP := 10
const LIMIT := 100
const PLAYER_BOUNDS := [WIDTH, HEIGHT, MAX_HP, 600, 600, 10000, WIDTH, HEIGHT]
const BIRTH := 3
const ENEMY_BOUNDS := [WIDTH, HEIGHT, 10000, 3600 * HZ * LIMIT]
enum { POS_X, POS_Y, HP, RELOAD, IMMUNITY, MATERIALS, AIM_X, AIM_Y }

var duration := 0
var group: Resource
var unit: Resource
var pistol: Resource
var alien: Resource
var potato: Resource
var enemy_limit := 0
var reload_ticks := 0


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func load_rules() -> bool:
	var wave = load("res://zones/zone_1_crash/001/wave_1.tres")
	pistol = load("res://weapons/ranged/pistol/1/pistol_stats.tres")
	alien = load("res://entities/units/enemies/crash_zone/basic/baby_alien/baby_alien_stats.tres")
	potato = load("res://entities/units/player/player_stats.tres")
	if wave == null or pistol == null or alien == null or potato == null or wave.groups_data.empty():
		return false
	group = wave.groups_data[0]
	if group == null or group.wave_units_data.empty() or group.repeating_interval < 1:
		return false
	unit = group.wave_units_data[0]
	if unit == null or unit.unit_scene_name != "baby_alien.tscn" or unit.min_number < 1 or unit.max_number > LIMIT:
		return false
	duration = wave.wave_duration * HZ
	enemy_limit = int(clamp(wave.max_enemies, 1, LIMIT))
	reload_ticks = int(clamp(ceil(pistol.cooldown * HZ / 60.0), 1, 600))
	return duration > 0 and duration <= 3600 * HZ and alien.health > 0 and alien.health <= 10000


func initial(team: Array) -> Dictionary:
	var players := {}
	for index in range(team.size()):
		var angle: float = TAU * index / team.size()
		players[team[index]] = [1000 + int(180 * cos(angle)), 500 + int(180 * sin(angle)), MAX_HP, 0, 0, 0, 0, 0]
	return {"tick": 0, "players": players, "enemies": [], "lost": false}


static func bounded(value, maximum: int) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_REAL] and value >= 0 and value <= maximum and int(value) == value


static func _valid_row(row, bounds: Array) -> bool:
	if not row is Array or row.size() != bounds.size():
		return false
	for index in range(bounds.size()):
		if not bounded(row[index], bounds[index]):
			return false
		row[index] = int(row[index])
	return true


func valid(frame, team: Array) -> bool:
	if not frame is Dictionary or frame.size() != 4 or not bounded(frame.get("tick"), duration) or not frame.get("lost") is bool:
		return false
	if not frame.get("players") is Dictionary or frame.players.size() != team.size() or not frame.get("enemies") is Array or frame.enemies.size() > enemy_limit:
		return false
	for player in team:
		if not _valid_row(frame.players.get(player), PLAYER_BOUNDS):
			return false
	var births := {}
	for enemy in frame.enemies:
		if not _valid_row(enemy, ENEMY_BOUNDS) or enemy[BIRTH] <= 0 or enemy[BIRTH] > frame.tick * LIMIT or births.has(enemy[BIRTH]):
			return false
		births[enemy[BIRTH]] = true
	frame.tick = int(frame.tick)
	return true


func finished(frame: Dictionary) -> bool:
	return not frame.empty() and (frame.lost or frame.tick >= duration)


func _spawn(frame: Dictionary, run_id: String, count: int) -> void:
	var elapsed: int = frame.tick - group.spawn_timing * HZ
	if elapsed < 0 or elapsed % (group.repeating_interval * HZ) != 0:
		return
	var random := RandomNumberGenerator.new()
	random.seed = (run_id + ":" + str(frame.tick)).hash()
	var amount: int = random.randi_range(unit.min_number, unit.max_number) + count - 1
	for index in range(min(amount, enemy_limit - frame.enemies.size())):
		var horizontal := random.randi_range(0, WIDTH)
		var vertical := random.randi_range(0, HEIGHT)
		if random.randi_range(0, 1) == 0:
			horizontal = random.randi_range(0, 1) * WIDTH
		else:
			vertical = random.randi_range(0, 1) * HEIGHT
		var birth: int = (frame.tick - 1) * LIMIT + index + 1
		frame.enemies.append([horizontal, vertical, int(alien.health), birth])


static func position(row: Array) -> Vector2:
	return Vector2(row[POS_X], row[POS_Y])


static func _move(row: Array, offset: Vector2) -> void:
	var point := position(row) + offset
	row[POS_X] = int(clamp(round(point.x), 0, WIDTH))
	row[POS_Y] = int(clamp(round(point.y), 0, HEIGHT))


func move_player(row: Array, direction: Vector2) -> void:
	_move(row, direction.limit_length(1.0) * float(potato.speed) / HZ)


static func _nearest(origin: Array, targets: Array, distance: float) -> Array:
	var best := []
	for target in targets:
		if target[HP] <= 0:
			continue
		var separation := position(origin).distance_to(position(target))
		if separation <= distance:
			distance = separation
			best = target
	return best


func advance(frame: Dictionary, run_id: String, present: Array, movement: Dictionary) -> void:
	if finished(frame):
		return
	frame.tick += 1
	_spawn(frame, run_id, present.size())
	var active := []
	for member in present:
		var player: Array = frame.players[member]
		if player[HP] <= 0:
			continue
		active.append(player)
		var direction: Vector2 = movement.get(member, Vector2.ZERO)
		move_player(player, direction)
		player[IMMUNITY] = max(0, player[IMMUNITY] - 1)
		player[RELOAD] = max(0, player[RELOAD] - 1)
		if player[RELOAD] > 0:
			continue
		var target := _nearest(player, frame.enemies, pistol.max_range)
		if not target.empty():
			player[RELOAD] = reload_ticks
			player[AIM_X] = target[POS_X]
			player[AIM_Y] = target[POS_Y]
			target[HP] -= int(pistol.damage)
			if target[HP] <= 0:
				frame.enemies.erase(target)
				player[MATERIALS] += int(alien.value)
	for enemy in frame.enemies:
		var victim := _nearest(enemy, active, WIDTH + HEIGHT)
		if victim.empty():
			break
		var offset := position(victim) - position(enemy)
		_move(enemy, offset.limit_length(float(alien.speed) / HZ))
		if offset.length() < 60 and victim[IMMUNITY] == 0:
			victim[HP] = max(0, victim[HP] - int(alien.damage))
			victim[IMMUNITY] = int(clamp(ceil(alien.attack_cd * HZ / 60.0), 1, 600))
	frame.lost = _nearest([0, 0], active, WIDTH + HEIGHT).empty()
