extends Node2D

signal revived

const Spectator = preload("spectator.gd")

var dead := false
var view := Spectator.new()
var _stream: Reference
var _player: WeakRef
var _camera: Camera2D
var _hint: Label
var _body := Node2D.new()
var _elapsed := 0.0


func start(player: Node2D, stream: Reference, camera: Camera2D, overlay: CanvasLayer) -> void:
	_player = weakref(player)
	_stream = stream
	_camera = camera
	view.position = player.global_position
	global_position = view.position
	add_child(_body)
	_body.modulate = Spectator.TINT
	var appearance := player.get_node_or_null("Animation")
	if appearance != null:
		_copy_sprites(appearance, player.global_transform.affine_inverse())
	if _body.get_child_count() == 0:
		var fallback := Sprite.new()
		fallback.texture = preload("res://entities/units/player/potato.png")
		fallback.offset.y = -24.0
		_body.add_child(fallback)
	_camera.targets = [self]
	stream.ghost_source = weakref(_body)
	_hint = Label.new()
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.add_font_override("font", preload("res://resources/fonts/actual/base/font_26.tres"))
	_hint.align = Label.ALIGN_CENTER
	_hint.text = view.caption()
	overlay.add_child(_hint)
	_hint.set_anchors_and_margins_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, 32)


func _copy_sprites(node: Node, inverse: Transform2D) -> void:
	if node is CanvasItem and not node.visible:
		return
	if node is Sprite and node.texture != null:
		var image := Sprite.new()
		image.texture = node.texture
		image.transform = inverse * node.global_transform
		image.offset = node.offset
		image.centered = node.centered
		image.flip_h = node.flip_h
		image.flip_v = node.flip_v
		image.region_enabled = node.region_enabled
		image.region_rect = node.region_rect
		image.hframes = node.hframes
		image.vframes = node.vframes
		image.frame = node.frame
		image.modulate = node.modulate * node.self_modulate
		image.z_index = node.z_index
		_body.add_child(image)
	for child in node.get_children():
		_copy_sprites(child, inverse)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and view.select(event.scancode, _stream.poses.keys()):
		_hint.text = view.caption()
		get_tree().set_input_as_handled()


func _physics_process(delta: float) -> void:
	advance(delta)


func advance(delta: float) -> void:
	var player = _player.get_ref()
	if is_instance_valid(player) and not player.dead:
		_camera.targets = [player]
		_stream.ghost_source = null
		emit_signal("revived")
		_hint.queue_free()
		queue_free()
		return
	if view.target != null and _stream.poses.has(view.target):
		view.position = _stream.render_position(view.target, OS.get_ticks_msec())
	else:
		var stopped_following: bool = view.target != null
		view.move(Spectator.direction(), delta, _camera._max_bounds)
		if stopped_following:
			_hint.text = view.caption()
	global_position = view.position
	_elapsed += delta
	_body.position = Vector2(0, -24) if view.target == null else Vector2(56, -60)
	_body.position.y += 6 * sin(_elapsed * 3)
