extends SceneTree

const Appearance = preload("res://mods-unpacked/Yoko-NetPotatoProbe/ui/player_appearance.gd")
const POTATO = preload("res://entities/units/player/potato.png")
const RemotePlayers = preload("res://mods-unpacked/Yoko-NetPotatoProbe/ui/remote_players.gd")

class FakeStream extends Reference:
	var poses := {42: {"position": Vector2(40, 50)}}
	var ghosts := {}
	var appearances := {}
	var character_names := {42: "CHARACTER_GENERALIST"}

	func render_position(peer_id: int, _now: int) -> Vector2:
		return poses[peer_id].position


func _init() -> void:
	call_deferred("run_tests")


func run_tests() -> void:
	create_timer(10.0).connect("timeout", self, "quit", [1])
	get_root().get_node("CursorManager").set_process(false)
	var target := Node2D.new()
	get_root().add_child(target)
	var caption := Label.new()
	target.add_child(caption)
	var missing := ["res://mods-unpacked/Yoko-NetPotatoProbe/missing-outfit.png", 0, 0, 1, 1, 0, -24, false, false, false]
	var valid := [POTATO.resource_path, 12, 8, 1, 1, 0, -24, true, false, false, 0.25]
	for parts in [[missing], [], [valid], [missing, valid], [missing]]:
		var before := JSON.print(parts)
		Appearance.apply(target, parts)
		var sprites := []
		for child in target.get_children():
			if child is Sprite:
				sprites.append(child)
		if sprites.size() != 1 or sprites[0].texture != POTATO or caption.get_parent() != target or JSON.print(parts) != before:
			printerr("NetPotatoProbe: FAIL missing outfit must retain one visible potato and its caption")
			target.free()
			quit(1)
			return
		if valid in parts:
			assert(sprites[0].position == Vector2(12, 8) and sprites[0].flip_h and is_equal_approx(sprites[0].rotation, 0.25))
		else:
			assert(sprites[0].offset == Vector2(0, -24) and sprites[0].scale == Vector2.ONE)
	target.free()
	var stream := FakeStream.new()
	var renderer := RemotePlayers.new()
	get_root().add_child(renderer)
	renderer.set_process(false)
	renderer.netp_bind(stream)
	renderer.netp_render(OS.get_ticks_msec())
	var avatar: Node2D = renderer._sprites[42]
	var original_sprite: Sprite = avatar.get_child(1)
	for frame in range(1000):
		stream.poses[42].position.x = frame
		renderer.netp_render(OS.get_ticks_msec())
	assert(renderer._sprites[42] == avatar and avatar.get_child(1) == original_sprite and avatar.position.x == 999)
	assert(renderer._names[42] == stream.character_names[42] and renderer._expired.empty())
	renderer.notification(Node.NOTIFICATION_TRANSLATION_CHANGED)
	assert(renderer._names.empty())
	renderer.netp_render(OS.get_ticks_msec())
	assert(avatar.get_node("Character").text == renderer.tr(stream.character_names[42]))
	stream.ghosts[42] = stream.poses[42]
	stream.poses.clear()
	renderer.netp_render(OS.get_ticks_msec())
	assert(renderer._sprites[42] == avatar and avatar.modulate == renderer.Spectator.TINT)
	stream.ghosts.clear()
	renderer.netp_render(OS.get_ticks_msec())
	assert(renderer._sprites.empty() and renderer._names.empty() and renderer._looks.empty() and renderer._expired.empty())
	renderer.free()
	print("NetPotatoProbe: PASS missing, empty, mixed and replaced appearance; caption and input preserved")
	print("NetPotatoProbe: PASS 1000 unchanged render frames reuse avatars and outfits; translation, ghost and removal invalidate caches")
	quit(0)
