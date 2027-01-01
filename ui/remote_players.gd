extends YSort

const PLAYER_TEXTURE = preload("res://entities/units/player/potato.png")
const Spectator = preload("spectator.gd")
const Appearance = preload("player_appearance.gd")
const DEFAULT_APPEARANCE := [["res://entities/units/player/potato.png", 0, 0, 1, 1, 0, -24, false, false, false]]

var _stream: Reference
var _sprites := {}
var _looks := {}
var _names := {}
var _expired := []


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _process(_delta: float) -> void:
	netp_render(OS.get_ticks_msec())

func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED:
		_names.clear()


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_render(now: int) -> void:
	if _stream == null:
		return
	for peer_id in _sprites:
		if not _stream.poses.has(peer_id) and not _stream.ghosts.has(peer_id):
			_sprites[peer_id].free()
			_expired.append(peer_id)
	for peer_id in _expired:
		_sprites.erase(peer_id)
		_looks.erase(peer_id)
		_names.erase(peer_id)
	_expired.clear()
	for peer_id in _stream.poses:
		_place(peer_id, _stream.render_position(peer_id, now), Color(1, 1, 1, 0.65), false)
	for peer_id in _stream.ghosts:
		_place(peer_id, _stream.ghosts[peer_id].position, Spectator.TINT, true)


func _place(peer_id: int, point: Vector2, tint: Color, dead: bool) -> void:
	var avatar: Node2D = _sprites.get(peer_id)
	if avatar == null:
		avatar = Node2D.new()
		add_child(avatar)
		_sprites[peer_id] = avatar
		var caption := Label.new()
		caption.name = "Character"
		caption.rect_position = Vector2(-110, -65)
		caption.rect_size.x = 220
		caption.align = Label.ALIGN_CENTER
		avatar.add_child(caption)
	var look: Array = _stream.appearances.get(peer_id, [])
	if dead or look.empty():
		look = DEFAULT_APPEARANCE
	if _looks.get(peer_id) != look:
		Appearance.apply(avatar, look)
		_looks[peer_id] = look
	var character: String = _stream.character_names.get(peer_id, "")
	if _names.get(peer_id) != character:
		avatar.get_node("Character").text = tr(character)
		_names[peer_id] = character
	avatar.modulate = tint
	avatar.global_position = point

func netp_bind(stream: Reference) -> void:
	_stream = stream
