extends PanelContainer

const I18n = preload("../translations/catalog.gd")
const Ballot = preload("../session/native_ballot.gd")
const FIELD_KEYS := {"character": "NETP_VOTE_CHARACTER", "zone": "NETP_VOTE_ZONE", "difficulty": "NETP_VOTE_DIFFICULTY"}

var _session: Node
var _stage := ""
var _rows := {}
var _status: Label
var _next_refresh := 0


func bind(session: Node, stage: String) -> void:
	_session = session
	_stage = stage
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 0.5
	anchor_bottom = 0.5
	rect_min_size = Vector2(640, 0)
	margin_left = -320
	margin_right = 320
	margin_top = -140
	var layout := VBoxContainer.new()
	layout.add_constant_override("separation", 12)
	add_child(layout)
	_status = Label.new()
	_status.autowrap = true
	_status.rect_min_size = Vector2(600, 72)
	layout.add_child(_status)
	for field in Ballot.STAGES[stage]:
		var row := HBoxContainer.new()
		layout.add_child(row)
		var label := Label.new()
		label.size_flags_horizontal = SIZE_EXPAND_FILL
		label.clip_text = true
		row.add_child(label)
		_rows[field] = label
		if session.is_room_owner():
			for action in ["decide", "veto"]:
				var button := Button.new()
				button.text = I18n.text("NETP_VOTE_DECIDE" if action == "decide" else "NETP_VOTE_VETO")
				button.connect("pressed", self, "_moderate", [field, action])
				row.add_child(button)
	var change := Button.new()
	change.text = I18n.text("NETP_VOTE_CHANGE")
	change.connect("pressed", self, "hide")
	layout.add_child(change)
	_refresh()


func _process(_delta: float) -> void:
	if visible and OS.get_ticks_msec() >= _next_refresh:
		_next_refresh = OS.get_ticks_msec() + 200
		_refresh()


func _moderate(field: String, action: String) -> void:
	_session.moderate_native(_stage, field, action)
	_refresh()


func _refresh() -> void:
	if not is_instance_valid(_session):
		return
	var state: Dictionary = _session.native_ballots[_stage]
	_status.text = I18n.text("NETP_VOTE_STATUS") % [state.votes.size(), _session.compatible_peers().size() + 1]
	for field in _rows:
		var value = Ballot.winner(state, field, _session.room_owner_id())
		var caption := I18n.text("NETP_VOTE_WAIT")
		if field == "character":
			for character in ItemService.characters:
				if character.resource_path == value:
					caption = tr(character.name)
		elif value != null:
			caption = str(int(value) + (1 if field == "zone" else 0))
		_rows[field].text = I18n.text(FIELD_KEYS[field]) + ": " + caption
