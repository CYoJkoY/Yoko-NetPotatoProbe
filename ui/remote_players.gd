extends YSort

const PLAYER_TEXTURE = preload("res://entities/units/player/potato.png")
const Spectator = preload("spectator.gd")

var _stream: Reference
var _sprites := {}


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _process(_delta: float) -> void:
	if _stream == null:
		return
	var now := OS.get_ticks_msec()
	for peer_id in _sprites.keys():
		if not _stream.poses.has(peer_id) and not _stream.ghosts.has(peer_id):
			_sprites[peer_id].free()
			_sprites.erase(peer_id)
	for peer_id in _stream.poses:
		_place(peer_id, _stream.render_position(peer_id, now), Color("85e6f1c5"))
	for peer_id in _stream.ghosts:
		_place(peer_id, _stream.ghosts[peer_id].position, Spectator.TINT)


func _place(peer_id: int, point: Vector2, tint: Color) -> void:
	var sprite: Sprite = _sprites.get(peer_id)
	if sprite == null:
		sprite = Sprite.new()
		sprite.texture = PLAYER_TEXTURE
		sprite.offset.y = -24.0
		add_child(sprite)
		_sprites[peer_id] = sprite
	sprite.modulate = tint
	sprite.global_position = point


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_bind(stream: Reference) -> void:
	_stream = stream
