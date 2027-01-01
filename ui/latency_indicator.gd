extends HBoxContainer

const I18n = preload("../translations/catalog.gd")

const ATLAS_PATH := "res://mods-unpacked/Yoko-NetPotatoProbe/ui/icons/signal_states.png"
const ROUTES := {"unknown": "NETP_ROUTE_UNKNOWN", "relay": "NETP_ROUTE_RELAY", "direct": "NETP_ROUTE_DIRECT", "lan": "NETP_ROUTE_LAN", "nat": "NETP_ROUTE_NAT"}
const COLORS := [Color("5bda80"), Color("f6ca4f"), Color("f25c63"), Color("f25c63"), Color("a8abb2")]
const PENDING := 4

var session: Node
var target := ""
var compact := false
var state := PENDING
var _refresh_at := 0
var _icon: TextureRect
var _value: Label
var _target: Label
var _textures := []


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _init() -> void:
	pause_mode = Node.PAUSE_MODE_PROCESS
	mouse_filter = Control.MOUSE_FILTER_PASS
	add_constant_override("separation", 8)
	_target = Label.new()
	_target.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_target)
	_icon = TextureRect.new()
	_icon.name = "Signal"
	_icon.rect_min_size = Vector2(32, 32)
	_icon.expand = true
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_icon)
	_value = Label.new()
	_value.name = "Milliseconds"
	_value.rect_min_size = Vector2(110, 32)
	_value.valign = Label.VALIGN_CENTER
	_value.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_value)
	var source: Script = get_script()
	if not source.has_meta("netp_signal_atlas"):
		var image := Image.new()
		var result: int = image.load(ATLAS_PATH)
		if result != OK:
			push_error("NetPotatoProbe: cannot load signal atlas (%d)" % result)
		var atlas := ImageTexture.new()
		if result == OK:
			atlas.create_from_image(image, Texture.FLAG_FILTER)
		source.set_meta("netp_signal_atlas", atlas)
	for index in range(5):
		var texture := AtlasTexture.new()
		texture.atlas = source.get_meta("netp_signal_atlas")
		texture.region = Rect2(index * 64, 0, 64, 64)
		texture.filter_clip = true
		_textures.append(texture)
	set_reading(-1)


func _process(_delta: float) -> void:
	if session == null or not is_visible_in_tree() or OS.get_ticks_msec() < _refresh_at:
		return
	_refresh_at = OS.get_ticks_msec() + 250
	refresh_host()


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func signal_state(rtt_ms: int, timed_out: bool = false) -> int:
	if timed_out:
		return 3
	if rtt_ms < 0:
		return PENDING
	if rtt_ms <= 50:
		return 0
	if rtt_ms <= 100:
		return 1
	if rtt_ms <= 200:
		return 2
	return 3


func set_reading(rtt_ms: int, timed_out: bool = false, ready: bool = true) -> void:
	state = signal_state(rtt_ms if ready else -1, timed_out)
	_icon.texture = _textures[state]
	_target.text = target
	_target.visible = not compact and not target.empty()
	_value.text = I18n.text("NETP_MS_UNKNOWN") if timed_out or not ready or rtt_ms < 0 else I18n.text("NETP_MS") % rtt_ms
	_value.add_color_override("font_color", COLORS[state])
	hint_tooltip = I18n.text("NETP_RTT_TIMEOUT") if timed_out else (I18n.text("NETP_RTT_PENDING") if state == PENDING else I18n.text("NETP_RTT_VALUE") % rtt_ms)


func set_quality(quality: Dictionary) -> void:
	if quality.empty():
		return
	if quality.switching:
		hint_tooltip += "\n" + I18n.text("NETP_RTT_SWITCH")
	if quality.samples > 0:
		hint_tooltip += "\n" + I18n.text("NETP_RTT_SAMPLES") % [quality.samples, quality.misses]
	if quality.jitter >= 0:
		hint_tooltip += "\n" + I18n.text("NETP_RTT_JITTER") % quality.jitter


func bind_session(lobby: Node) -> void:
	session = lobby
	target = I18n.text("NETP_HOST")
	_refresh_at = OS.get_ticks_msec() + 250
	refresh_host()


func refresh_host() -> void:
	if not is_instance_valid(session) or not session.initialized:
		hide()
		return
	var host := 0
	target = I18n.text("NETP_HOST")
	if session.reconnecting_lan():
		show()
		set_reading(-1)
		hint_tooltip = I18n.text("NETP_LAN_RECONNECT")
		return
	if session.live != null:
		host = int(session.live.host)
	elif session.checkpoints != null and session.checkpoints.enemy_stream != null:
		host = session.checkpoints.enemy_stream.host
	elif session.lobby_id > 0:
		host = session.room_owner_id()
	var status: Dictionary = session.room_status(host)
	visible = status.phase == "lobby"
	if not visible:
		set_reading(-1)
		return
	if host <= 0:
		set_reading(-1, true)
		return
	if host == status.local_id:
		set_reading(0)
		hint_tooltip = I18n.text("NETP_RTT_LOCAL_HOST")
		return
	for member in status.members:
		if member.id == host:
			if member.ready:
				target += " · " + I18n.text(ROUTES[member.get("route", "unknown")])
			set_reading(member.rtt_ms, member.timeout, member.ready)
			set_quality(member.get("quality", {}))
			return
	set_reading(-1, true)
