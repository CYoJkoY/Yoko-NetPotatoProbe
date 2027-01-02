extends Reference

signal avatar_ready(peer_id)

var steam: Object
var avatars := {}
var requested := {}
var supported := false


func bind(binding: Object) -> void:
	steam = binding
	supported = steam != null and steam.has_signal("avatar_loaded") and steam.has_method("getPlayerAvatar")
	if supported:
		steam.connect("avatar_loaded", self, "on_avatar_loaded")


func nickname(peer_id: int, fallback: String) -> String:
	if steam == null:
		return fallback
	var value := ""
	if peer_id == steam.getSteamID() and steam.has_method("getPersonaName"):
		value = str(steam.getPersonaName())
	elif steam.has_method("getFriendPersonaName"):
		value = str(steam.getFriendPersonaName(peer_id))
	value = value.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges().substr(0, 96)
	return fallback if value.empty() or value == "[unknown]" else value


func avatar(peer_id: int) -> Texture:
	if supported and not requested.has(peer_id):
		requested[peer_id] = true
		steam.getPlayerAvatar(2, peer_id)
	return avatars.get(peer_id)


func on_avatar_loaded(peer_id: int, side: int, pixels: PoolByteArray) -> void:
	if not requested.has(peer_id) or side <= 0 or side > 256 or pixels.size() != side * side * 4:
		return
	var image := Image.new()
	image.create_from_data(side, side, false, Image.FORMAT_RGBA8, pixels)
	var texture := ImageTexture.new()
	texture.create_from_image(image, Texture.FLAG_FILTER)
	avatars[peer_id] = texture
	emit_signal("avatar_ready", peer_id)
