extends Reference

const Store = preload("checkpoint_store.gd")
const SCENE := "res://projectiles/bullet_enemy/enemy_projectile.tscn"
const MAX_BULLETS := 512
const MAX_COORD := 1000000

var container: Node
var _births := {}
var _serial := 0
var _sampled_through := 0
var _retired := []


func active() -> Array:
	var result := []
	if not is_instance_valid(container) or not container.is_inside_tree():
		return result
	for bullet in container.get_children():
		if bullet.filename != SCENE or bullet.is_queued_for_deletion() or not bullet.has_meta("pool_id"):
			continue
		var box = bullet._hitbox
		if not box.active or not box.monitorable or box.collision_layer != 16 or box.is_disabled() or not box.deals_damage or box.is_healing:
			continue
		if bullet.evolution_puddle_type != 0 or bullet._has_custom_material or (is_instance_valid(box.from) and box.from.get("_is_charmed")):
			continue
		if not _births.has(bullet):
			_serial += 1
			_births[bullet] = _serial
			bullet.connect("tree_exiting", self, "netp_retire", [bullet], Object.CONNECT_ONESHOT)
		result.append(bullet)
	return result


func birth(bullet: Node) -> int:
	return _births[bullet]


func sample() -> Array:
	var rows := []
	for bullet in active():
		var point: Vector2 = bullet.global_position.round()
		rows.append([birth(bullet), point.x, point.y])
	if rows.size() > MAX_BULLETS:
		return rows
	_sampled_through = _serial
	for row in _retired:
		if rows.size() >= MAX_BULLETS:
			break
		rows.append(row)
	_retired.clear()
	return rows


static func decode(rows, result: Dictionary) -> bool:
	if not rows is Array or rows.size() > MAX_BULLETS:
		return false
	for row in rows:
		if not row is Array or row.size() != 3 or not Store.valid_number(row[0], 1) or result.has(int(row[0])):
			return false
		for index in [1, 2]:
			if not Store.valid_number(row[index], -MAX_COORD) or row[index] > MAX_COORD:
				return false
		result[int(row[0])] = {"position": Vector2(row[1], row[2])}
	return true


func close() -> void:
	for bullet in _births:
		bullet.disconnect("tree_exiting", self, "netp_retire")
	_births.clear()
	_retired.clear()
	container = null


func netp_retire(bullet: Node) -> void:
	var serial := birth(bullet)
	if serial > _sampled_through and _retired.size() < MAX_BULLETS:
		var point: Vector2 = bullet.global_position.round()
		if abs(point.x) <= MAX_COORD and abs(point.y) <= MAX_COORD:
			_retired.append([serial, point.x, point.y])
	_births.erase(bullet)
