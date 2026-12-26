extends YSort

const RemoteTarget = preload("remote_target.gd")
const BULLET_TEXTURE = preload("res://projectiles/bullet_enemy/bullet_enemy.png")

var _stream: Reference
var _textures := {}
var _targets := {}
var _bullets := {}


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _process(_delta: float) -> void:
	netp_advance(OS.get_ticks_msec())


func _exit_tree() -> void:
	if _stream != null:
		_stream.disconnect("frame_received", self, "netp_on_frame")
		_stream.disconnect("closed", self, "netp_on_close")
		_stream = null


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_bind(stream: Reference) -> bool:
	if _stream != null or stream == null or stream.host <= 0:
		return false
	for scene in stream.scenes:
		var state: SceneState = scene.get_state()
		for index in range(state.get_node_property_count(0)):
			if state.get_node_property_name(0, index) == "stats":
				var stats = state.get_node_property_value(0, index)
				if stats is Resource and stats.get("icon") is Texture:
					_textures[scene] = stats.icon
		if not _textures.has(scene):
			return false
	_stream = stream
	_stream.connect("frame_received", self, "netp_on_frame")
	_stream.connect("closed", self, "netp_on_close")
	set_process(false)
	return true


func netp_advance(now: int) -> void:
	if _stream == null:
		return
	var timeline: Reference = _stream.timeline
	timeline.playback(now)
	for birth in _bullets:
		_bullets[birth].global_position = timeline.position(-birth)
	for birth in _targets:
		var target: Node2D = _targets[birth]
		var point: Vector2 = timeline.position(birth, false)
		target.sprite.position = timeline.visual_offset(birth)
		if point.x != target.global_position.x:
			target.sprite.flip_h = point.x < target.global_position.x
		target.global_position = point
	if timeline.frames.size() <= 1 and not timeline.compensating:
		set_process(false)


func get_rand_enemy(ignore_unit: Node2D) -> Node2D:
	var candidates := []
	for target in _targets.values():
		if target != ignore_unit and target.collision_layer != 0:
			candidates.append(target)
	return null if candidates.empty() else candidates[randi() % candidates.size()]


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func netp_on_frame() -> void:
	for birth in _targets.keys():
		if not _stream.enemies.has(birth):
			_targets[birth].free()
			_targets.erase(birth)
	for birth in _stream.enemies:
		var row: Dictionary = _stream.enemies[birth]
		var target = _targets.get(birth)
		if target == null:
			target = RemoteTarget.new()
			target.netp_bind(self, _stream, birth)
			add_child(target)
			target.global_position = row.position
			_targets[birth] = target
		target.netp_update(row, _textures[row.scene])
	for birth in _bullets.keys():
		if not _stream.bullets.has(birth):
			_bullets[birth].free()
			_bullets.erase(birth)
	for birth in _stream.bullets:
		if not _bullets.has(birth):
			var sprite := Sprite.new()
			sprite.texture = BULLET_TEXTURE
			sprite.z_index = 1
			add_child(sprite)
			sprite.global_position = _stream.bullets[birth].position
			_bullets[birth] = sprite
	set_process((not _targets.empty() or not _bullets.empty()) and _stream.timeline.frames.size() > 1)


func netp_on_close() -> void:
	for target in _targets.values():
		target.netp_disable()
	hide()
	set_process(false)
	queue_free()
