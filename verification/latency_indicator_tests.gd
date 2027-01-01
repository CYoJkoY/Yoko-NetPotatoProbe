extends SceneTree

const Indicator = preload("../ui/latency_indicator.gd")
const I18n = preload("../translations/catalog.gd")


class HostState:
	extends Reference
	var host = "2"


class CheckpointState:
	extends Reference
	var enemy_stream: Reference


class Lobby:
	extends Node
	var initialized := true
	var lobby_id := 700
	var live: Reference
	var checkpoints: Reference
	var owner_id := 2
	var status := {"phase": "lobby", "local_id": 1, "members": [
		{"id": 2, "ready": true, "timeout": false, "rtt_ms": 50},
		{"id": 3, "ready": true, "timeout": false, "rtt_ms": 101, "route": "relay"}]}

	func room_status(_only_peer_id: int = -1) -> Dictionary:
		return status

	func room_owner_id() -> int:
		return owner_id

	func reconnecting_lan() -> bool:
		return false


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _init() -> void:
	I18n.install()
	call_deferred("run_tests")


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func run_tests() -> void:
	get_root().get_node("CursorManager").set_process(false)
	create_timer(15.0).connect("timeout", self, "quit", [1])
	var widget := Indicator.new()
	get_root().add_child(widget)
	assert(widget.get_node("Signal").texture.atlas.get_size() == Vector2(320, 64))
	for row in [[-1, 4], [0, 0], [49, 0], [50, 0], [51, 1], [99, 1], [100, 1], [101, 2], [199, 2], [200, 2], [201, 3], [1234, 3]]:
		widget.set_reading(row[0])
		assert(widget.state == row[1])
		assert(widget.get_node("Signal").texture.region.position.x == row[1] * 64)
		assert(widget.get_node("Milliseconds").text == ("-- ms" if row[0] < 0 else "%d ms" % row[0]))
		assert(widget.get_node("Milliseconds").get_color("font_color") == Indicator.COLORS[row[1]])
	widget.set_reading(50, true)
	assert(widget.state == 3 and widget.get_node("Milliseconds").text == "-- ms")
	widget.set_quality({"switching": true, "samples": 4, "misses": 1, "jitter": 17})
	assert(I18n.text("NETP_RTT_JITTER") % 17 in widget.hint_tooltip)
	assert(I18n.text("NETP_RTT_SAMPLES") % [4, 1] in widget.hint_tooltip)
	assert(I18n.text("NETP_RTT_SWITCH") in widget.hint_tooltip)
	widget.set_reading(0, false, false)
	assert(not "17 ms" in widget.hint_tooltip)
	assert(widget.state == 4 and widget.get_node("Milliseconds").text == "-- ms")
	var lobby := Lobby.new()
	get_root().add_child(lobby)
	widget.bind_session(lobby)
	assert(widget.state == 0 and widget.get_node("Milliseconds").text == "50 ms")
	lobby.owner_id = 1
	widget.refresh_host()
	assert(widget.state == 0 and widget.get_node("Milliseconds").text == "0 ms")
	assert(widget.get_node("Signal").texture.region.position.x == 0)
	assert(widget.get_node("Milliseconds").get_color("font_color") == Indicator.COLORS[0])
	assert(widget.hint_tooltip == I18n.text("NETP_RTT_LOCAL_HOST"))
	lobby.live = HostState.new()
	lobby.live.host = "3"
	widget.refresh_host()
	assert(widget.state == 2 and widget.get_node("Milliseconds").text == "101 ms")
	assert(widget.target == I18n.text("NETP_HOST") + " · " + I18n.text("NETP_ROUTE_RELAY"))
	assert(widget.hint_tooltip != I18n.text("NETP_RTT_LOCAL_HOST"))
	lobby.owner_id = 2
	lobby.live.host = "1"
	widget.refresh_host()
	assert(widget.state == 0 and widget.get_node("Milliseconds").text == "0 ms")
	assert(widget.target == I18n.text("NETP_HOST"))
	lobby.live.host = "999"
	widget.refresh_host()
	assert(widget.state == 3 and widget.get_node("Milliseconds").text == "-- ms")
	lobby.live = null
	lobby.owner_id = 1
	lobby.checkpoints = CheckpointState.new()
	lobby.checkpoints.enemy_stream = HostState.new()
	lobby.checkpoints.enemy_stream.host = 3
	widget.refresh_host()
	assert(widget.state == 2)
	lobby.status.members[1].timeout = true
	widget.refresh_host()
	assert(widget.state == 3 and widget.get_node("Milliseconds").text == "-- ms")
	lobby.status.members[1].timeout = false
	lobby.status.members[1].rtt_ms = -1
	widget.refresh_host()
	assert(widget.state == 4 and widget.get_node("Milliseconds").text == "-- ms")
	lobby.checkpoints = null
	lobby.owner_id = 0
	lobby.status.local_id = 0
	widget.refresh_host()
	assert(widget.state == 3 and widget.get_node("Milliseconds").text == "-- ms")
	lobby.status.phase = "idle"
	widget.refresh_host()
	assert(not widget.visible)
	lobby.initialized = false
	widget.refresh_host()
	assert(not widget.visible)
	widget.free()
	lobby.free()
	print("NetPotatoProbe: PASS signal thresholds, atlas, host selection, migration, timeout and disconnect")
	var capture := OS.get_environment("NETPOTATO_SIGNAL_CAPTURE")
	if not capture.empty():
		var panel := PanelContainer.new()
		panel.theme = load("res://resources/themes/base_theme.tres")
		panel.rect_position = Vector2(40, 40)
		get_root().add_child(panel)
		var rows := VBoxContainer.new()
		panel.add_child(rows)
		for latency in [50, 100, 200, 201, -1]:
			var indicator := Indicator.new()
			indicator.target = I18n.text("NETP_HOST")
			rows.add_child(indicator)
			indicator.set_reading(latency)
		yield(self, "idle_frame")
		yield(self, "idle_frame")
		yield(VisualServer, "frame_post_draw")
		var image := get_root().get_texture().get_data()
		image.flip_y()
		assert(image.save_png(capture) == OK)
		panel.free()
	quit(0)
