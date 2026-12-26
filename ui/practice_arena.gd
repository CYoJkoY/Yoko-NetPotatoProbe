extends Control

const Wave = preload("../run/practice_wave.gd")
const MINT := Color("8ee6b6")
const AMBER := Color("ffcc70")

var live: Reference
var potato: Texture
var alien: Texture
var pistol: Texture


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _process(_delta: float) -> void:
	if not is_visible_in_tree() or live == null:
		return
	var buttons := Input.get_vector("button_move_left", "button_move_right", "button_move_up", "button_move_down")
	var analog := Input.get_vector("analog_move_left", "analog_move_right", "analog_move_up", "analog_move_down")
	live.movement = analog if analog.length_squared() > buttons.length_squared() else buttons
	if live.phase != "running" or not OS.is_window_focused():
		live.movement = Vector2.ZERO
	update()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, rect_size), Color("302b2c"))
	if live == null or live.frame.empty():
		return
	var scale_factor := rect_size / Vector2(Wave.WIDTH, Wave.HEIGHT)
	var now := OS.get_ticks_msec()
	var interpolate: bool = live.player != live.host and live.phase == "running" and live.timeline.playback(now) >= 0
	for enemy in live.frame.enemies:
		var position: Vector2 = live.timeline.position(enemy[Wave.BIRTH]) if interpolate else Wave.position(enemy)
		_icon(alien, position * scale_factor, 35, Color.white)
	for member in live.present:
		var player: Array = live.frame.players[member]
		var own: bool = member == live.player
		var point: Vector2 = live.local_position(now) if own else Wave.position(player)
		if interpolate and not own:
			point = live.timeline.position(-int(member))
		point *= scale_factor
		var alive: bool = player[Wave.HP] > 0
		if own:
			draw_arc(point, 27, 0, TAU, 32, MINT, 3, true)
		var tint := Color.white if alive else Color(1, 1, 1, 0.25)
		if player[Wave.IMMUNITY] > 0:
			tint = Color("ff8876")
		_icon(potato, point, 43, tint)
		if alive:
			var target := Vector2(player[Wave.AIM_X], player[Wave.AIM_Y]) * scale_factor
			if player[Wave.RELOAD] > live.rules.reload_ticks - 3:
				draw_line(point, target, AMBER, 2, true)
			_icon(pistol, point + Vector2(18, 5), 22, Color.white)


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func attach(wave: Reference) -> void:
	if live != null:
		live.movement = Vector2.ZERO
	live = wave
	if live != null and potato == null:
		potato = load("res://entities/units/player/potato.png")
		alien = load("res://entities/units/enemies/crash_zone/basic/baby_alien/baby_alien.png")
		pistol = load("res://weapons/ranged/pistol/pistol.png")
	update()


func _icon(texture: Texture, center: Vector2, size: float, tint: Color) -> void:
	if texture == null:
		return
	var extent := texture.get_size() * size / max(texture.get_width(), texture.get_height())
	var point := Vector2(clamp(center.x, 25, rect_size.x - 25), clamp(center.y, 25, rect_size.y - 25))
	draw_texture_rect(texture, Rect2(point - extent / 2, extent), false, tint)


func hud(now: int) -> String:
	if live == null or live.phase == "waiting":
		return "等待房间确认接替主机"
	if live.phase == "conflict":
		return "副本不一致，已暂停练习"
	if live.phase in ["reattaching", "collecting", "confirming"]:
		return "正在同步战场，等待成员确认"
	if live.stalled(now):
		return "正在等待主机响应，暂不切换主机"
	var player: Array = live.frame.players[live.player]
	var remaining: int = ceil((live.rules.duration - live.frame.tick) / float(Wave.HZ))
	var phase := "第 1 波   %d 秒" % remaining
	if live.phase == "finished":
		phase = "全员倒下" if live.frame.lost else "练习完成"
	elif player[Wave.HP] == 0:
		phase = "观战   %d 秒" % remaining
	return "%s     生命 %d / %d     材料 %d" % [phase, player[Wave.HP], Wave.MAX_HP, player[Wave.MATERIALS]]
