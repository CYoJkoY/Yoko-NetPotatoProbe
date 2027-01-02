extends Control

const Profiles = preload("steam_profiles.gd")
const UNKNOWN := "res://mods-unpacked/Yoko-NetPotatoProbe/ui/assets/unknown_avatar.svg"
const AvatarMask = preload("vote_avatar.shader")
var profiles := Profiles.new()
var _markers := {}
var _material: ShaderMaterial
var _fallback: Texture


func bind(shared_profiles: Reference) -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	profiles = shared_profiles
	profiles.connect("avatar_ready", self, "_avatar_ready")
	_material = ShaderMaterial.new()
	_material.shader = AvatarMask
	var image := Image.new()
	if image.load(UNKNOWN) == OK:
		var texture := ImageTexture.new()
		texture.create_from_image(image, Texture.FLAG_FILTER)
		_fallback = texture


func show_votes(votes: Dictionary, revisions: Dictionary, field: String, value, corner: bool = false) -> void:
	var active := {}
	for peer in votes:
		if votes[peer].get(field) != value:
			continue
		active[peer] = true
		if not _markers.has(peer):
			var icon := TextureRect.new()
			icon.expand = true
			icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon.mouse_filter = MOUSE_FILTER_IGNORE
			icon.material = _material
			icon.hint_tooltip = profiles.nickname(int(peer), str(peer)) if profiles.steam != null else str(peer)
			add_child(icon)
			_markers[peer] = icon
		var marker: TextureRect = _markers[peer]
		var side := min(28.0, min(rect_size.x, rect_size.y) * 0.45) if corner else 32.0
		marker.rect_size = Vector2(side, side)
		var room := Vector2(max(0.0, rect_size.x - side), max(0.0, rect_size.y - side))
		if corner:
			room *= 0.4
		var random := RandomNumberGenerator.new()
		random.seed = hash(str(peer) + ":" + str(revisions.get(peer, 0)))
		var offset := Vector2(random.randf(), random.randf()) * room
		marker.rect_position = rect_size - Vector2(side, side) - offset if corner else offset
		marker.texture = profiles.avatar(int(peer)) if profiles.steam != null else null
		if marker.texture == null:
			marker.texture = _fallback
	for peer in _markers.keys():
		if not active.has(peer):
			_markers[peer].free()
			_markers.erase(peer)


func _avatar_ready(peer: int) -> void:
	if _markers.has(str(peer)):
		_markers[str(peer)].texture = profiles.avatar(peer)
