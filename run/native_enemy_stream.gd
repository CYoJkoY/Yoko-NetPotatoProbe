extends Reference

signal frame_received
signal damage_requested(enemy, damage)
signal damage_recorded(peer_id, amount)
signal contact_confirmed(damage)
signal wave_clock(remaining_ms, crossed_halfway)
signal materials_received(position, base_value, spread, guaranteed)
signal consumables_received(position, consumable_id)
signal wave_finished(epoch)
signal closed

const Store = preload("checkpoint_store.gd")
const Timeline = preload("enemy_timeline.gd")
const Bullets = preload("native_bullets.gd")
const MotionBaseline = preload("motion_baseline.gd")
const PACKET := "netpotato_enemies_v8"
const HIT_PACKET := "netpotato_hits_v1"
const FINISH_PACKET := "netpotato_wave_finish_v4"
const REFRESH_PACKET := "netpotato_enemy_refresh_v1"
const REFRESH_MS := 500
const REFRESH_FRAMES := 10
const CONTACT_MAX_AGE_MS := 250
const MAX_MATERIAL_VALUE := 256
const MAX_HITS := 128
const MAX_DAMAGE := 1000000
const INTERVAL_MS := Timeline.INTERVAL_MS
const INITIAL_TIMEOUT_MS := 10000
const SILENCE_TIMEOUT_MS := 10000
const TIMEOUT_MS := 2000
const MAX_COUNT := 512
const MAX_COORD := 1000000
enum { BIRTH, KIND, POS_X, POS_Y, HEALTH, MAX_HEALTH, FLAGS, CONTACT, FIELDS }

var host := 0
var local_peer := 0
var timeline := Timeline.new()
var _motion := MotionBaseline.new(BIRTH, POS_X)
var wave_timer: Timer
var halfway := false
var checkpoint := ""
var sequence := 0
var _last_event_frame := 0
var enemies := {}
var bullets := {}
var bullet_source := Bullets.new()
var scenes := []
var _catalog := ""
var _source: WeakRef
var _births := {}
var _serial := 0
var _next_sample := 0
var _expires := 0
var _kinds := {}
var _epoch := ""
var _targets := {}
var _hit_sequences := {}
var _pending_hits := []
var _hit_sequence := 0
var _pending_drops := []
var _drop_count := 0
var _received_births := {}
var _pending_consumables := []
var _consumable_count := 0
var _consumable_serial := 0
var _received_consumable_serials := {}
var _seen_consumables := {}
var _finished := false
var finish_summary := {}
var _damage_peer := 0
var _damage_sources := []
var _drop_error := false
var _pending_contacts := {}
var _contact_serial := 0
var _received_contact_serial := 0
var _refresh_epoch := ""
var _next_refresh := 0
var _next_forced_refresh := 0
var _force_refresh := false
var refresh_requests := 0
var refresh_responses := 0


func configure(identity: String, authority: int, wave: Resource, spawner: Node, now: int, shared_scenes: Array = []) -> bool:
	if not checkpoint.empty() or not Store.is_digest(identity) or authority <= 0 or wave == null:
		return false
	var paths := []
	var catalog := []
	var candidates := shared_scenes.duplicate()
	for group in wave.groups_data:
		for unit in group.wave_units_data:
			if unit.type in [1, 4] and unit.unit_scene != null:
				candidates.append(unit.unit_scene)
	var resources := {}
	for candidate in candidates:
		if candidate is PackedScene and not candidate.resource_path.empty():
			resources[candidate.resource_path] = candidate
	paths = resources.keys()
	paths.sort()
	for path in paths:
		catalog.append(resources[path])
	if paths.empty() or "" in paths:
		return false
	if spawner != null:
		if not spawner.is_inside_tree() or not spawner.enemies.empty() or not spawner.bosses.empty():
			return false
		if spawner.connect("enemy_respawned", self, "on_enemy_respawned") != OK:
			return false
		_source = weakref(spawner)
		_epoch = Crypto.new().generate_random_bytes(32).hex_encode()
	scenes = catalog
	for index in range(scenes.size()):
		_kinds[scenes[index].get_instance_id()] = index
	_catalog = JSON.print(paths).sha256_text()
	checkpoint = identity
	host = authority
	_expires = now + INITIAL_TIMEOUT_MS
	return true


func on_enemy_respawned(enemy: Node) -> void:
	_serial += 1
	_births[enemy.get_instance_id()] = _serial
	enemy.connect("died", self, "netp_enemy_died", [_serial], CONNECT_ONESHOT)
	if not enemy.is_connected("took_damage", self, "netp_enemy_damage"):
		enemy.connect("took_damage", self, "netp_enemy_damage")
		_damage_sources.append(weakref(enemy))


func netp_enemy_damage(_enemy: Node, value: int, _direction: Vector2, _critical: bool, dodge: bool, protected: bool, _armor: bool, args, _type: int, _one_shot: bool) -> void:
	if host > 0 and not _finished and not dodge and not protected and value > 0 and (_damage_peer > 0 or (args != null and args.player_index == 0)):
		emit_signal("damage_recorded", _damage_peer if _damage_peer > 0 else local_peer, value)


func netp_enemy_died(enemy: Node, args, birth: int) -> void:
	if _source == null or _finished or args.cleaning_up or not args.enemy_killed_by_player or not enemy.can_drop_loot or enemy._is_charmed:
		return
	var spawner = _source.get_ref()
	if not is_instance_valid(spawner) or spawner._cleaning_up or spawner._main._cleaning_up:
		return
	var value: int = enemy.get_stats_value()
	if value <= 0:
		return
	var drop := [birth, round(enemy.global_position.x), round(enemy.global_position.y), value, enemy.stats.gold_spread, enemy.stats.always_drop_consumables]
	if _pending_drops.size() >= MAX_COUNT or not _valid_drop(drop):
		_drop_error = true
		return
	_pending_drops.append(drop)
	_drop_count += 1


func _collect_consumables(spawner: Node) -> void:
	if _source == null or spawner == null:
		return
	var arena = spawner.get("_main")
	if not is_instance_valid(arena) or not arena.get("_consumables") is Array:
		return
	var active := {}
	for consumable in arena.get("_consumables"):
		if not is_instance_valid(consumable) or consumable.get("already_picked_up"):
			continue
		var data = consumable.get("consumable_data")
		var position = consumable.get("global_position")
		if data == null or not position is Vector2:
			continue
		var consumable_id = data.get("my_id_hash")
		if not consumable_id is int or consumable_id == 0:
			_drop_error = true
			continue
		var instance: int = consumable.get_instance_id()
		active[instance] = true
		if _seen_consumables.has(instance):
			continue
		_consumable_serial += 1
		var row := [_consumable_serial, round(position.x), round(position.y), consumable_id]
		if _pending_consumables.size() >= MAX_COUNT or not _valid_consumable(row):
			_drop_error = true
			continue
		_pending_consumables.append(row)
		_consumable_count += 1
	_seen_consumables = active


func _valid_drop(drop) -> bool:
	if not drop is Array or drop.size() != 6 or not Store.valid_number(drop[0], 1) or not drop[5] is bool:
		return false
	for index in [1, 2]:
		if not Store.valid_number(drop[index], -MAX_COORD) or drop[index] > MAX_COORD:
			return false
	return Store.valid_number(drop[3], 1) and drop[3] <= MAX_MATERIAL_VALUE and Store.valid_number(drop[4], 0) and drop[4] <= 200


func _valid_consumable(row) -> bool:
	if not row is Array or row.size() != 4 or not Store.valid_number(row[0], 1):
		return false
	for index in [1, 2]:
		if not Store.valid_number(row[index], -MAX_COORD) or row[index] > MAX_COORD:
			return false
	return typeof(row[3]) in [TYPE_INT, TYPE_REAL] and row[3] >= -2147483648 and row[3] <= 4294967295 and row[3] != 0 and int(row[3]) == row[3]


func _valid_batch(message: Dictionary, alive: Dictionary) -> bool:
	var drops = message.get("drops")
	if not drops is Array or drops.size() > MAX_COUNT or message.get("drop_count") != _drop_count + drops.size():
		return false
	var births := {}
	for drop in drops:
		if not _valid_drop(drop):
			return false
		var birth := int(drop[0])
		if alive.has(birth) or births.has(birth) or _received_births.has(birth):
			return false
		births[birth] = true
	return true


func _valid_consumable_batch(message: Dictionary) -> bool:
	var consumables = message.get("consumables")
	if not consumables is Array or consumables.size() > MAX_COUNT or message.get("consumable_count") != _consumable_count + consumables.size():
		return false
	var serials := {}
	for row in consumables:
		if not _valid_consumable(row):
			return false
		var serial := int(row[0])
		if serials.has(serial) or _received_consumable_serials.has(serial):
			return false
		serials[serial] = true
	return true


func _apply_batch(drops: Array) -> void:
	_drop_count += drops.size()
	for drop in drops:
		_received_births[int(drop[0])] = true
		emit_signal("materials_received", Vector2(drop[1], drop[2]), int(drop[3]), int(drop[4]), drop[5])


func _apply_consumable_batch(consumables: Array) -> void:
	_consumable_count += consumables.size()
	for row in consumables:
		_received_consumable_serials[int(row[0])] = true
		emit_signal("consumables_received", Vector2(row[1], row[2]), int(row[3]))


func close() -> void:
	for source in _damage_sources:
		var enemy = source.get_ref()
		if is_instance_valid(enemy) and enemy.is_connected("took_damage", self, "netp_enemy_damage"):
			enemy.disconnect("took_damage", self, "netp_enemy_damage")
	_damage_sources.clear()
	var spawner = _source.get_ref() if _source != null else null
	if is_instance_valid(spawner) and spawner.is_connected("enemy_respawned", self, "on_enemy_respawned"):
		spawner.disconnect("enemy_respawned", self, "on_enemy_respawned")
	_source = null
	_refresh_epoch = ""
	_next_refresh = 0
	_next_forced_refresh = 0
	_force_refresh = false
	wave_timer = null
	timeline.frames.clear()
	timeline.probe = null
	enemies.clear()
	bullets.clear()
	bullet_source.close()
	_births.clear()
	_targets.clear()
	_hit_sequences.clear()
	_pending_hits.clear()
	_pending_drops.clear()
	_received_births.clear()
	_pending_consumables.clear()
	_received_consumable_serials.clear()
	_seen_consumables.clear()
	_pending_contacts.clear()
	host = 0
	emit_signal("closed")


func epoch() -> String:
	return _epoch


func expired(now: int) -> bool:
	if _source != null:
		var spawner = _source.get_ref()
		return not is_instance_valid(spawner) or not spawner.is_inside_tree() or spawner.is_queued_for_deletion()
	return now >= _expires


func finishing() -> bool:
	return _finished


func finish_message(now: int) -> Dictionary:
	if _source == null or host <= 0 or sequence < 1 or expired(now) or _drop_error or _finished:
		return {}
	_collect_consumables(_source.get_ref())
	return {"type": FINISH_PACKET, "checkpoint": checkpoint, "epoch": _epoch, "sequence": sequence, "after_event": _last_event_frame, "host_ms": now, "contacts": _pending_contacts.values(), "halfway": halfway, "drop_count": _drop_count, "drops": _pending_drops.duplicate(), "consumable_count": _consumable_count, "consumables": _pending_consumables.duplicate()}


func receive_finish(peer_id: int, message: Dictionary, now: int, path_probe: Reference = null) -> bool:
	if message.has("run_summary") and not message.run_summary is Dictionary:
		return false
	if _finished or host <= 0 or peer_id != host or sequence < 1 or expired(now) or message.get("type") != FINISH_PACKET:
		return false
	if message.get("checkpoint") != checkpoint or message.get("epoch") != _epoch or message.get("after_event") != _last_event_frame:
		return false
	if not Store.valid_number(message.get("sequence"), sequence) or (_source != null and message.sequence != sequence):
		return false
	if not message.get("halfway") is bool or (halfway and not message.halfway):
		return false
	if not Timeline.LinkProbe.valid_stamp(message.get("host_ms")):
		return false
	if path_probe == null:
		path_probe = timeline.probe
	if not timeline.frames.empty() and message.host_ms < timeline.frames.back().stamp:
		return false
	var contact := _contact_for_local(message.get("contacts"), int(message.host_ms), now, path_probe)
	if contact.empty():
		return false
	if _source == null and (not _valid_batch(message, {}) or not _valid_consumable_batch(message)):
		return false
	_finished = true
	finish_summary = message.get("run_summary", {}).duplicate(true)
	sequence = int(message.sequence)
	if _source == null:
		_apply_clock(0, message.halfway)
		_apply_batch(message.drops)
		_apply_consumable_batch(message.consumables)
		_apply_contact(contact)
	emit_signal("wave_finished", _epoch)
	return true


func _apply_clock(remaining_ms: int, reached_half: bool) -> void:
	var crossed := reached_half and not halfway
	halfway = reached_half
	emit_signal("wave_clock", remaining_ms, crossed)


static func has_events(frame: Dictionary) -> bool:
	return not frame.contacts.empty() or not frame.drops.empty() or not frame.consumables.empty()


static func replaceable(frame: Dictionary) -> bool:
	return (int(frame.sequence) - 1) % REFRESH_FRAMES != 0 and not has_events(frame)


func sample(now: int) -> Dictionary:
	if _source == null or now < _next_sample or _drop_error or _finished:
		return {}
	_next_sample = Timeline.next_deadline(_next_sample, now, INTERVAL_MS)
	var spawner = _source.get_ref()
	if not is_instance_valid(spawner) or not spawner.is_inside_tree() or spawner.is_queued_for_deletion() or spawner.get_tree().paused:
		return {}
	_collect_consumables(spawner)
	var rows := []
	var active := {}
	var targets := {}
	for enemy in spawner.enemies + spawner.bosses:
		if not is_instance_valid(enemy) or enemy.dead or enemy._pending_die or enemy.is_queued_for_deletion():
			continue
		var instance: int = enemy.get_instance_id()
		var birth: int = _births.get(instance, 0)
		var kind: int = _kinds.get(enemy.pool_id, -1)
		var flags := int(enemy._is_mutant) + 2 * int(enemy._is_meca) + 4 * int(enemy._is_charmed)
		var row := [birth, kind, round(enemy.global_position.x), round(enemy.global_position.y), enemy.current_stats.health, enemy.max_stats.health, flags, _contact_damage(enemy)]
		if active.has(instance) or rows.size() >= MAX_COUNT or not _valid_row(row):
			return {}
		active[instance] = birth
		targets[birth] = enemy
		rows.append(row)
	var shots := bullet_source.sample()
	if shots.size() > Bullets.MAX_BULLETS:
		return {}
	_births = active
	_targets = targets
	_expires = now + SILENCE_TIMEOUT_MS
	sequence += 1
	var drops := _pending_drops
	_pending_drops = []
	var consumables := _pending_consumables
	_pending_consumables = []
	var contacts := _pending_contacts.values()
	_pending_contacts.clear()
	var remaining := int(ceil(wave_timer.time_left * 1000.0)) if is_instance_valid(wave_timer) else 0
	var frame := {"type": PACKET, "checkpoint": checkpoint, "catalog": _catalog, "epoch": _epoch, "sequence": sequence, "after_event": _last_event_frame, "host_ms": now, "remaining_ms": remaining, "halfway": halfway,
		"rows": rows, "bullets": shots, "contacts": contacts, "drop_count": _drop_count, "drops": drops, "consumable_count": _consumable_count, "consumables": consumables}
	if has_events(frame):
		_last_event_frame = sequence
	return frame


func collect_contacts(now: int, poses: Dictionary) -> void:
	if _source == null or _finished:
		return
	var spawner = _source.get_ref()
	if not is_instance_valid(spawner) or not spawner.is_inside_tree() or spawner.is_queued_for_deletion() or spawner.get_tree().paused:
		return
	var active := {}
	for peer_id in poses:
		if not _pending_contacts.has(peer_id) and now < poses[peer_id].get("contact_until", 0):
			active[peer_id] = poses[peer_id]
	if active.empty():
		return
	var region := Rect2()
	var first := true
	for peer_id in active:
		var pose: Dictionary = active[peer_id]
		var radius: float = pose.circle.radius
		var bounds := Rect2(pose.transform.origin - Vector2.ONE * radius, Vector2.ONE * (2.0 * radius))
		region = bounds if first else region.merge(bounds)
		first = false
	var target_count := _pending_contacts.size() + active.size()
	for bullet in bullet_source.active():
		_collect_contacts(bullet._hitbox._collision, bullet_source.birth(bullet), 0, active, now, bullet, region)
		if _pending_contacts.size() == target_count:
			return
	for enemy in spawner.enemies + spawner.bosses:
		if not is_instance_valid(enemy) or enemy.dead or enemy._pending_die or enemy.is_queued_for_deletion():
			continue
		var birth: int = _births.get(enemy.get_instance_id(), 0)
		var damage := _contact_damage(enemy)
		if birth > 0 and damage > 0 and damage <= MAX_DAMAGE:
			_collect_contacts(enemy._hitbox._collision, birth, damage, active, now)
			if _pending_contacts.size() == target_count:
				return


func _collect_contacts(shape: CollisionShape2D, birth: int, damage: int, poses: Dictionary, now: int, bullet: Node = null, region = null) -> void:
	var transform := shape.global_transform
	var radius := -1.0
	if shape.shape is CircleShape2D:
		radius = shape.shape.radius * sqrt(transform.x.length_squared() + transform.y.length_squared())
	if bullet != null:
		if radius > 0.0 and region != null:
			var point := transform.origin
			var end: Vector2 = region.end
			if point.x + radius < region.position.x or point.y + radius < region.position.y or point.x - radius > end.x or point.y - radius > end.y:
				return
		damage = bullet.get_damage()
		if damage <= 0 or damage > MAX_DAMAGE:
			return
	for peer_id in poses:
		var pose: Dictionary = poses[peer_id]
		if _pending_contacts.has(peer_id) or now >= pose.get("contact_until", 0):
			continue
		if radius > 0.0:
			var reach: float = radius + pose.circle.radius
			if transform.origin.distance_squared_to(pose.transform.origin) > reach * reach:
				continue
		if shape.shape.collide(transform, pose.circle, pose.transform):
			_contact_serial += 1
			_pending_contacts[peer_id] = [str(peer_id), _contact_serial, birth, damage, now]
			if bullet != null:
				bullet.stop()
				return


func _contact_for_local(contacts, host_ms: int, now: int, path_probe: Reference = null) -> Dictionary:
	if path_probe == null:
		path_probe = timeline.probe
	if not contacts is Array or contacts.size() > 7:
		return {}
	var seen := {}
	var serials := {}
	var result := {"damage": 0, "serial": _received_contact_serial}
	for event in contacts:
		if not event is Array or event.size() != 5 or not event[0] is String or not event[0].is_valid_integer() or int(event[0]) <= 0 or seen.has(event[0]):
			return {}
		if not Store.valid_number(event[1], 1) or serials.has(event[1]) or not Store.valid_number(event[2], 1) or not Store.valid_number(event[3], 1) or event[3] > MAX_DAMAGE:
			return {}
		if not Timeline.LinkProbe.valid_stamp(event[4]) or event[4] > host_ms:
			return {}
		seen[event[0]] = true
		serials[event[1]] = true
		if event[0] == str(local_peer):
			result.serial = int(max(result.serial, event[1]))
			var age: int = max(host_ms - int(event[4]), path_probe.packet_age(int(event[4]), now) if path_probe != null else 0)
			if event[1] > _received_contact_serial and age < CONTACT_MAX_AGE_MS:
				result.damage = int(event[3])
	return result


func _apply_contact(contact: Dictionary) -> void:
	_received_contact_serial = contact.serial
	if contact.damage > 0:
		emit_signal("contact_confirmed", contact.damage)


func _contact_damage(enemy: Node) -> int:
	var hitbox = enemy._hitbox
	if enemy._is_charmed or enemy.current_stats.health <= 0 or not hitbox.active or not hitbox.deals_damage or hitbox.is_healing or hitbox.is_disabled():
		return 0
	if not hitbox.monitorable or (hitbox.collision_layer & 4) == 0:
		return 0
	return max(0, hitbox.damage) as int


func _valid_row(row) -> bool:
	if not row is Array or row.size() != FIELDS:
		return false
	for index in range(FIELDS):
		var minimum := -MAX_COORD if index in [POS_X, POS_Y] else 0
		if not Store.valid_number(row[index], minimum):
			return false
	if row[CONTACT] > MAX_DAMAGE or (row[CONTACT] > 0 and ((int(row[FLAGS]) & 4) != 0 or row[HEALTH] == 0)):
		return false
	return row[BIRTH] > 0 and row[KIND] < scenes.size() and row[POS_X] <= MAX_COORD and row[POS_Y] <= MAX_COORD and row[MAX_HEALTH] > 0 and row[HEALTH] <= row[MAX_HEALTH] and row[FLAGS] <= 7


func wire_frame(frame: Dictionary) -> Dictionary:
	if _force_refresh or not replaceable(frame) or _motion.sequence < 0:
		_force_refresh = false
		_motion.remember(int(frame.sequence), frame.rows)
		return frame
	var packet := frame.duplicate()
	packet.anchor = _motion.sequence
	packet.rows = _motion.encode(frame.rows)
	return packet


func take_refresh(now: int) -> Dictionary:
	if _refresh_epoch.empty() or now < _next_refresh or _finished:
		return {}
	_next_refresh = now + REFRESH_MS
	refresh_requests += 1
	return {"type": REFRESH_PACKET, "checkpoint": checkpoint, "epoch": _refresh_epoch,
		"after_event": _last_event_frame}


func request_refresh(message: Dictionary, now: int) -> bool:
	if _source == null or _source.get_ref() == null or _finished or now < _next_forced_refresh:
		return false
	if message.get("checkpoint") != checkpoint or message.get("epoch") != _epoch or message.get("after_event") != _last_event_frame:
		return false
	_force_refresh = true
	_next_forced_refresh = now + REFRESH_MS
	refresh_responses += 1
	return true


func receive(peer_id: int, message: Dictionary, now: int, path_probe: Reference = null) -> bool:
	if _finished or _source != null or host <= 0 or peer_id != host or message.get("type") != PACKET or message.get("checkpoint") != checkpoint or message.get("catalog") != _catalog:
		return false
	if expired(now) or not Store.is_digest(message.get("epoch")) or (not _epoch.empty() and _epoch != message.epoch):
		return false
	if message.get("after_event") != _last_event_frame:
		return false
	if not Store.valid_number(message.get("sequence"), sequence + 1) or not timeline.accepts(message.get("host_ms")) or not message.get("rows") is Array or message.rows.size() > MAX_COUNT:
		return false
	if not Store.valid_number(message.get("remaining_ms"), 0) or not message.get("halfway") is bool or (halfway and not message.halfway):
		return false
	if path_probe == null:
		path_probe = timeline.probe
	var age: int = path_probe.packet_age(int(message.host_ms), now) if path_probe != null else 0
	if age >= TIMEOUT_MS:
		return false
	var shots := {}
	if not Bullets.decode(message.get("bullets"), shots):
		return false
	var rows: Array = message.rows
	if message.has("anchor"):
		var expanded = _motion.expand(message.anchor, rows, MAX_COUNT)
		if expanded == null:
			_refresh_epoch = message.epoch
			return false
		rows = expanded
	var next := {}
	for row in rows:
		if not _valid_row(row) or next.has(int(row[BIRTH])):
			return false
		next[int(row[BIRTH])] = {"scene": scenes[int(row[KIND])], "position": Vector2(row[POS_X], row[POS_Y]),
			"health": int(row[HEALTH]), "max_health": int(row[MAX_HEALTH]), "flags": int(row[FLAGS]), "contact": int(row[CONTACT])}
	var contact := _contact_for_local(message.get("contacts"), int(message.host_ms), now, path_probe)
	if contact.empty() or not _valid_batch(message, next) or not _valid_consumable_batch(message):
		return false
	if message.has("anchor"):
		if not replaceable(message):
			return false
	else:
		_motion.remember(int(message.sequence), rows)
		_refresh_epoch = ""
	enemies = next
	bullets = shots
	var positions := next if shots.empty() else next.duplicate()
	for birth in shots:
		positions[-birth] = shots[birth]
	timeline.probe = path_probe
	timeline.push(int(message.host_ms), now, positions)
	_epoch = message.epoch
	_expires = now + SILENCE_TIMEOUT_MS
	sequence = int(message.sequence)
	if has_events(message):
		_last_event_frame = sequence
	_apply_clock(int(max(0, message.remaining_ms - age)), message.halfway)
	_apply_batch(message.drops)
	_apply_consumable_batch(message.consumables)
	_apply_contact(contact)
	emit_signal("frame_received")
	return true


func queue_hit(birth: int, damage: int) -> bool:
	if _source != null or host <= 0 or not enemies.has(birth) or _pending_hits.size() >= MAX_HITS:
		return false
	var enemy: Dictionary = enemies[birth]
	if enemy.health <= 0 or (enemy.flags & 4) != 0 or damage <= 0 or damage > MAX_DAMAGE:
		return false
	_pending_hits.append([birth, damage])
	return true


func take_hits() -> Dictionary:
	if _pending_hits.empty():
		return {}
	_hit_sequence += 1
	var hits := _pending_hits
	_pending_hits = []
	return {"type": HIT_PACKET, "checkpoint": checkpoint, "epoch": _epoch, "sequence": _hit_sequence, "hits": hits}


func receive_hits(peer_id: int, message: Dictionary, now: int) -> bool:
	if _source == null or expired(now) or message.get("type") != HIT_PACKET or message.get("checkpoint") != checkpoint or message.get("epoch") != _epoch:
		return false
	if not Store.valid_number(message.get("sequence"), _hit_sequences.get(peer_id, 0) + 1):
		return false
	if not message.get("hits") is Array or message.hits.empty() or message.hits.size() > MAX_HITS:
		return false
	for hit in message.hits:
		if not hit is Array or hit.size() != 2 or not Store.valid_number(hit[0], 1) or not Store.valid_number(hit[1], 1) or hit[1] > MAX_DAMAGE:
			return false
	var spawner = _source.get_ref()
	if not is_instance_valid(spawner) or not spawner.is_inside_tree() or spawner.is_queued_for_deletion() or spawner.get_tree().paused:
		return false
	_hit_sequences[peer_id] = int(message.sequence)
	for hit in message.hits:
		var birth := int(hit[0])
		var enemy = _targets.get(birth)
		if not is_instance_valid(enemy) or not enemy.is_inside_tree() or enemy.is_queued_for_deletion() or enemy.dead or enemy._pending_die or enemy._is_charmed:
			continue
		if _births.get(enemy.get_instance_id()) == birth:
			_damage_peer = peer_id
			emit_signal("damage_requested", enemy, int(hit[1]))
			_damage_peer = 0
	return true
