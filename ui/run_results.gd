extends CanvasLayer

const I18n = preload("../translations/catalog.gd")
const FONT = preload("res://resources/fonts/actual/base/font_22.tres")
var summary := {}
var session: Node


func _ready() -> void:
	layer = 110
	pause_mode = Node.PAUSE_MODE_PROCESS
	var background := ColorRect.new()
	background.color = Color(0.08, 0.07, 0.06, 0.97)
	background.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	add_child(background)
	var center := CenterContainer.new()
	center.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	background.add_child(center)
	var rows := VBoxContainer.new()
	rows.add_constant_override("separation", 16)
	center.add_child(rows)
	var title := Label.new()
	title.add_font_override("font", FONT)
	title.text = I18n.text("NETP_RESULT_WON" if summary.outcome == "won" else "NETP_RESULT_LOST")
	title.align = Label.ALIGN_CENTER
	rows.add_child(title)
	var columns := GridContainer.new()
	columns.columns = 3
	columns.add_constant_override("hseparation", 28)
	rows.add_child(columns)
	for key in ["NETP_RESULT_PLAYER", "NETP_RESULT_DAMAGE", "NETP_RESULT_DEATHS"]:
		_cell(columns, I18n.text(key))
	for peer in summary.members:
		var name := str(peer)
		if is_instance_valid(session) and is_instance_valid(session.steam) and session.steam.has_method("getFriendPersonaName"):
			var person = session.steam.call("getFriendPersonaName", int(peer))
			if person is String and not person.empty():
				name = person
		_cell(columns, name.substr(0, 40))
		_cell(columns, str(summary.totals[str(peer)].damage))
		_cell(columns, str(summary.totals[str(peer)].deaths))
	var done := Button.new()
	done.add_font_override("font", FONT)
	done.text = I18n.text("NETP_RESULT_RETURN")
	done.connect("pressed", self, "_return_to_room")
	rows.add_child(done)


func _cell(parent: Control, value: String) -> void:
	var label := Label.new()
	label.add_font_override("font", FONT)
	label.text = value
	parent.add_child(label)


func _return_to_room() -> void:
	queue_free()
