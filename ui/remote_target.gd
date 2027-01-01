extends KinematicBody2D

signal died(entity, args)

const TARGET_LAYER := 1 << 19

var sprite := Sprite.new()
var _entity_spawner_ref: Node
var _stream: Reference
var _birth := 0
var _hurt := Area2D.new()
var _burning: BurningData


func netp_bind(view: Node, stream: Reference, birth: int) -> void:
	_entity_spawner_ref = view
	_stream = stream
	_birth = birth
	collision_mask = 0
	collision_layer = 0
	add_child(_circle(22.0, -3.0))
	_hurt.collision_layer = 0
	_hurt.collision_mask = 8
	_hurt.add_child(_circle(32.0, -9.0))
	_hurt.connect("area_entered", self, "netp_hit", [], CONNECT_DEFERRED)
	add_child(_hurt)
	sprite.offset.y = -24.0
	add_child(sprite)


func _circle(radius: float, offset: float) -> CollisionShape2D:
	var collision := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = radius
	collision.shape = circle
	collision.position.y = offset
	return collision


func netp_update(row: Dictionary, texture: Texture) -> void:
	var friendly: bool = (row.flags & 4) != 0
	collision_layer = 0 if friendly else TARGET_LAYER
	_hurt.monitoring = not friendly
	sprite.texture = texture
	sprite.modulate = Color("8ee6b6") if friendly else Color.white


func netp_disable() -> void:
	collision_layer = 0
	_hurt.monitoring = false


func netp_hit(hitbox: Area2D) -> void:
	if collision_layer == 0:
		return
	if not is_instance_valid(hitbox) or not hitbox is Hitbox or not hitbox.active or not hitbox.deals_damage or hitbox.is_healing or self in hitbox.ignored_objects:
		return
	if not is_instance_valid(hitbox.from) or not hitbox.from is Weapon or hitbox.from.player_index != 0:
		return
	if _stream.queue_hit(_birth, hitbox.damage):
		hitbox.hit_something(self, min(hitbox.damage, _stream.enemies[_birth].health))
