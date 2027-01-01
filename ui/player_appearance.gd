extends Reference

const MAX_PARTS := 32
const DEFAULT_TEXTURE = preload("res://entities/units/player/potato.png")


static func capture(player: Node) -> Array:
	var parts := []
	var animation := player.get_node_or_null("Animation")
	if animation == null:
		return parts
	_capture_children(animation, player, parts)
	return parts


static func _capture_children(parent: Node2D, player: Node2D, parts: Array) -> void:
	for child in parent.get_children():
		if parts.size() >= MAX_PARTS:
			return
		if not child is Node2D or child.name in ["Shadow", "Highlight"] or not child.visible:
			continue
		if child is Sprite and child.texture != null and image_path(child.texture.resource_path):
			var relative: Transform2D = player.global_transform.affine_inverse() * child.global_transform
			var size := relative.get_scale()
			parts.append([child.texture.resource_path, relative.origin.x, relative.origin.y, size.x, size.y, child.offset.x, child.offset.y, child.flip_h, child.flip_v, child.show_behind_parent, relative.get_rotation()])
		_capture_children(child, player, parts)


static func valid(parts) -> bool:
	if not parts is Array or parts.empty() or parts.size() > MAX_PARTS:
		return false
	for part in parts:
		if not part is Array or not part.size() in [10, 11] or not part[0] is String or not image_path(part[0]):
			return false
		for index in range(1, 7):
			if not typeof(part[index]) in [TYPE_INT, TYPE_REAL] or is_nan(part[index]) or is_inf(part[index]) or abs(part[index]) > 512:
				return false
		for index in range(7, 10):
			if not part[index] is bool:
				return false
		if part.size() == 11:
			if not typeof(part[10]) in [TYPE_INT, TYPE_REAL] or is_nan(part[10]) or is_inf(part[10]) or abs(part[10]) > 7:
				return false
	return true


static func image_path(path: String) -> bool:
	return path.begins_with("res://") and path.length() <= 256 and not ".." in path and path.get_extension().to_lower() in ["png", "webp", "jpg", "jpeg", "stex"]


static func apply(target: Node2D, parts: Array) -> void:
	for child in target.get_children():
		if child is Sprite:
			target.remove_child(child)
			child.queue_free()
	var applied := false
	for part in parts:
		if not ResourceLoader.exists(part[0]):
			continue
		var texture = load(part[0])
		if not texture is Texture:
			continue
		var sprite := Sprite.new()
		sprite.texture = texture
		sprite.position = Vector2(part[1], part[2])
		sprite.scale = Vector2(part[3], part[4])
		sprite.offset = Vector2(part[5], part[6])
		sprite.flip_h = part[7]
		sprite.flip_v = part[8]
		sprite.show_behind_parent = part[9]
		if part.size() == 11:
			sprite.rotation = part[10]
		target.add_child(sprite)
		applied = true
	if not applied:
		var sprite := Sprite.new()
		sprite.texture = DEFAULT_TEXTURE
		sprite.offset = Vector2(0, -24)
		target.add_child(sprite)
