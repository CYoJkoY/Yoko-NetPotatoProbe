extends Control

const I18n = preload("../translations/catalog.gd")

const Wave = preload("../run/practice_wave.gd")
const Spectator = preload("spectator.gd")
const WORLD := Rect2(0, 0, Wave.WIDTH, Wave.HEIGHT)
const MINT := Color("8ee6b6")
const AMBER := Color("ffcc70")

var live: Reference
var potato: Texture
var alien: Texture
var pistol: Texture
var ghost: Reference


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _process(delta: float) -> void:
	if not is_visible_in_tree() or live == null or live.frame.empty():
		return
	var input := Spectator.direction() if live.phase == "running" else Vector2.ZERO
	var local: Array = live.frame.players[live.player]
	if local[Wave.HP] <= 0:
		live.movement = Vector2.ZERO
		if ghost == null:
			ghost = Spectator.new()
			ghost.position = Wave.position(local)
		if ghost.target != null and _alive(ghost.target):
			ghost.position = Wave.position(live.frame.players[ghost.target])
		else:
			ghost.move(input, delta, WORLD)
	else:
		ghost = null
		live.movement = input
	update()


func _alive(member: String) -> bool:
	return member in live.present and live.frame.players.has(member) and live.frame.players[member][Wave.HP] > 0


func _unhandled_input(event: InputEvent) -> void:
	if ghost == null or not is_visible_in_tree() or not event is InputEventKey or not event.pressed or event.echo:
		return
	var candidates := []
	for member in live.present:
		if _alive(member):
			candidates.append(member)
	if ghost.select(event.scancode, candidates):
		get_tree().set_input_as_handled()


func camera_transform(focus: Vector2) -> Transform2D:
	var zoom := max(rect_size.x / 1350.0, rect_size.y / 800.0)
	var extent := rect_size * 0.5 / zoom
	var safe := extent - Vector2.ONE * (48.0 / zoom)
	var center := Vector2(clamp(focus.x, safe.x, Wave.WIDTH - safe.x), clamp(focus.y, safe.y, Wave.HEIGHT - safe.y))
	return Transform2D(Vector2.RIGHT * zoom, Vector2.DOWN * zoom, rect_size * 0.5 - center * zoom)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, rect_size), Color("302b2c"))
	if live == null or live.frame.empty():
		return
	var now := OS.get_ticks_msec()
	var interpolate: bool = live.player != live.host and live.phase == "running" and live.timeline.playback(now) >= 0
	var local: Vector2 = live.local_position(now) if ghost == null else ghost.position
	if ghost != null and ghost.target != null and interpolate and _alive(ghost.target):
		local = live.timeline.position(-int(ghost.target))
	var camera := camera_transform(local)
	for enemy in live.frame.enemies:
		var position: Vector2 = live.timeline.position(enemy[Wave.BIRTH]) if interpolate else Wave.position(enemy)
		_icon(alien, camera.xform(position), 35, Color.white)
	for member in live.present:
		var player: Array = live.frame.players[member]
		var own: bool = member == live.player
		var point: Vector2 = local if own else Wave.position(player)
		if interpolate and not own:
			point = live.timeline.position(-int(member))
		point = camera.xform(point)
		var alive: bool = player[Wave.HP] > 0
		if not alive:
			point.y -= 18.0 + 5.0 * sin(now * 0.003)
			if own and ghost != null and ghost.target != null:
				point.x += 36.0
		if own:
			draw_arc(point, 27, 0, TAU, 32, MINT, 3, true)
		var tint := Color.white if alive else Spectator.TINT
		if alive and player[Wave.IMMUNITY] > 0:
			tint = Color("ff8876")
		_icon(potato, point, 43, tint)
		if alive:
			var target: Vector2 = camera.xform(Vector2(player[Wave.AIM_X], player[Wave.AIM_Y]))
			if player[Wave.RELOAD] > live.rules.reload_ticks - 3:
				draw_line(point, target, AMBER, 2, true)
			_icon(pistol, point + Vector2(18, 5), 22, Color.white)


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func attach(wave: Reference) -> void:
	if live != null:
		live.movement = Vector2.ZERO
	live = wave
	ghost = null
	if live != null and potato == null:
		potato = load("res://entities/units/player/potato.png")
		alien = load("res://entities/units/enemies/crash_zone/basic/baby_alien/baby_alien.png")
		pistol = load("res://weapons/ranged/pistol/pistol.png")
	update()


func _icon(texture: Texture, center: Vector2, size: float, tint: Color) -> void:
	if texture == null:
		return
	var extent := texture.get_size() * size / max(texture.get_width(), texture.get_height())
	var bounds := Rect2(center - extent / 2, extent)
	if bounds.intersects(Rect2(Vector2.ZERO, rect_size)):
		draw_texture_rect(texture, bounds, false, tint)


func hud(now: int) -> String:
	if live == null or live.phase == "waiting":
		return I18n.text("NETP_PRACTICE_HOST")
	if live.phase == "conflict":
		return I18n.text("NETP_PRACTICE_CONFLICT")
	if live.phase in ["reattaching", "collecting", "confirming"]:
		return I18n.text("NETP_PRACTICE_SYNC")
	if live.stalled(now):
		return I18n.text("NETP_PRACTICE_STALLED")
	var player: Array = live.frame.players[live.player]
	var remaining: int = ceil((live.rules.duration - live.frame.tick) / float(Wave.HZ))
	var phase := I18n.text("NETP_PRACTICE_WAVE") % remaining
	if live.phase == "finished":
		phase = I18n.text("NETP_PRACTICE_LOST" if live.frame.lost else "NETP_PRACTICE_DONE")
	elif ghost != null:
		return I18n.text("NETP_PRACTICE_GHOST") % [ghost.caption(), remaining]
	return I18n.text("NETP_PRACTICE_HUD") % [phase, player[Wave.HP], Wave.MAX_HP, player[Wave.MATERIALS]]
