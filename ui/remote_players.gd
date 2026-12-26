extends YSort

const PLAYER_TEXTURE = preload("res://entities/units/player/potato.png")

var _stream: Reference
var _sprites := {}


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _process(_delta: float) -> void:
	if _stream == null:
		return
	var now := OS.get_ticks_msec()
	for peer_id in _sprites.keys():
		if not _stream.poses.has(peer_id):
			_sprites[peer_id].free()
			_sprites.erase(peer_id)
	for peer_id in _stream.poses:
		var position: Vector2 = _stream.render_position(peer_id, now)
		var sprite: Sprite = _sprites.get(peer_id)
		if sprite == null:
			sprite = Sprite.new()
			sprite.texture = PLAYER_TEXTURE
			sprite.modulate = Color("85e6f1c5")
			sprite.offset.y = -24.0
			add_child(sprite)
			_sprites[peer_id] = sprite
		sprite.global_position = position


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_bind(stream: Reference) -> void:
	_stream = stream
