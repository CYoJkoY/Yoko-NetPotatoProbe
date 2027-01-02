extends PanelContainer

const I18n = preload("../translations/catalog.gd")
const Ballot = preload("../session/native_ballot.gd")
const Markers = preload("vote_markers.gd")
const THEME = preload("res://resources/themes/base_theme.tres")
const PANEL = preload("res://resources/themes/panel/panel_style.tres")
const FONT = preload("res://resources/fonts/actual/base/font_26.tres")
var _session: Node
var _stage := ""
var _rows := {}
var _character_paths := {}
var _status: Label
var _next_refresh := 0
var _scroll: ScrollContainer
var _choices: Container
var _confirm: Button
var _profiles := preload("steam_profiles.gd").new()


func bind(session: Node, stage: String, maps: Array = []) -> void:
	_session = session
	_stage = stage
	theme = THEME
	_profiles.bind(session.steam)
	add_font_override("font", FONT)
	if stage == "character":
		for character in ItemService.characters:
			_character_paths[character.my_id] = character.resource_path
		mouse_filter = MOUSE_FILTER_IGNORE
		var invisible := StyleBoxEmpty.new()
		add_stylebox_override("panel", invisible)
		return
	add_stylebox_override("panel", PANEL)
	var layout := VBoxContainer.new()
	layout.add_constant_override("separation", 10)
	add_child(layout)
	var heading := Label.new()
	heading.text = I18n.text("NETP_VOTE_ZONE" if stage == "map" else "NETP_VOTE_DIFFICULTY")
	heading.add_font_override("font", FONT)
	heading.align = Label.ALIGN_CENTER
	layout.add_child(heading)
	_status = Label.new()
	_status.add_font_override("font", FONT)
	_status.autowrap = true
	_status.rect_min_size.y = 40
	layout.add_child(_status)
	_scroll = ScrollContainer.new()
	_scroll.scroll_horizontal_enabled = false
	_scroll.size_flags_vertical = SIZE_EXPAND_FILL
	_scroll.rect_min_size.y = 100
	layout.add_child(_scroll)
	if stage == "map":
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_constant_override("hseparation", 16)
		grid.add_constant_override("vseparation", 16)
		_choices = grid
	else:
		_choices = VBoxContainer.new()
	_choices.size_flags_horizontal = SIZE_EXPAND_FILL
	_scroll.add_child(_choices)
	for identity in maps:
		_add_map(identity)
	var actions := HBoxContainer.new()
	layout.add_child(actions)
	for action in ["decide", "veto", "confirm"]:
		var button := Button.new()
		button.text = I18n.text({"decide": "NETP_VOTE_DECIDE", "veto": "NETP_VOTE_VETO", "confirm": "NETP_VOTE_CONFIRM"}[action])
		button.add_font_override("font", FONT)
		button.clip_text = true
		button.size_flags_horizontal = SIZE_EXPAND_FILL
		button.visible = session.is_room_owner()
		button.connect("pressed", self, "_moderate", ["zone" if stage == "map" else "difficulty", action])
		actions.add_child(button)
		if action == "confirm":
			_confirm = button
	if stage == "map":
		anchor_right = 1.0
		anchor_bottom = 1.0
		margin_left = 36
		margin_right = -36
		margin_top = 36
		margin_bottom = -36
	else:
		rect_min_size.y = 290
		size_flags_vertical = SIZE_FILL
	_refresh()


func _marker(parent: Control) -> Control:
	var marker := Markers.new()
	parent.add_child(marker)
	marker.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	marker.bind(_profiles)
	return marker


func _add_map(identity: int) -> void:
	var zone = ZoneService.get_zone_data(identity)
	if zone == null:
		return
	var button := Button.new()
	button.rect_min_size = Vector2(0, 220)
	button.size_flags_horizontal = SIZE_EXPAND_FILL
	button.connect("pressed", self, "_vote_map", [identity])
	_choices.add_child(button)
	var layout := VBoxContainer.new()
	button.add_child(layout)
	layout.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	layout.mouse_filter = MOUSE_FILTER_IGNORE
	var picture := TextureRect.new()
	picture.texture = zone.icon
	picture.expand = true
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.rect_min_size.y = 120
	picture.mouse_filter = MOUSE_FILTER_IGNORE
	layout.add_child(picture)
	var title := Label.new()
	title.text = tr(zone.name)
	title.hint_tooltip = title.text
	title.add_font_override("font", FONT)
	title.clip_text = true
	title.align = Label.ALIGN_CENTER
	title.mouse_filter = MOUSE_FILTER_IGNORE
	layout.add_child(title)
	var area := Control.new()
	area.rect_min_size.y = 54
	area.mouse_filter = MOUSE_FILTER_IGNORE
	layout.add_child(area)
	_rows[identity] = _marker(area)


func _vote_map(identity: int) -> void:
	_session.vote_native("map", {"zone": identity})
	_refresh()


func _process(_delta: float) -> void:
	if visible and OS.get_ticks_msec() >= _next_refresh:
		_next_refresh = OS.get_ticks_msec() + 100
		_refresh()


func _moderate(field: String, action: String) -> void:
	_session.moderate_native(_stage, field, action)
	_refresh()


func _refresh() -> void:
	if not is_instance_valid(_session):
		return
	var state: Dictionary = _session.native_ballots[_stage]
	if _stage == "character":
		for inventory in get_parent()._get_inventories():
			for element in inventory.get_children():
				if not element is InventoryElement or element.item == null or element.is_random:
					continue
				var path: String = _character_paths.get(element.item.my_id, "")
				if path.empty():
					continue
				var selected := false
				for choice in state.votes.values():
					if choice.character == path:
						selected = true
				if not selected and not _rows.has(path):
					continue
				if not _rows.has(path):
					_rows[path] = _marker(element)
				_rows[path].show_votes(state.votes, state.revisions, "character", path, true)
		return
	_status.text = I18n.text("NETP_VOTE_STATUS") % [state.votes.size(), _session.compatible_peers().size() + 1]
	if _stage == "difficulty":
		var selected := {}
		for choice in state.votes.values():
			selected[int(choice.difficulty)] = true
		for identity in _rows.keys():
			if not selected.has(identity):
				_rows[identity].get_parent().free()
				_rows.erase(identity)
		var identities := selected.keys()
		identities.sort()
		for identity in identities:
			if not _rows.has(identity):
				var row := HBoxContainer.new()
				row.rect_min_size.y = 42
				_choices.add_child(row)
				var label := Label.new()
				label.text = I18n.text("NETP_VOTE_DIFFICULTY") + " " + str(identity)
				label.add_font_override("font", FONT)
				label.clip_text = true
				label.rect_min_size.x = 150
				row.add_child(label)
				var markers := Markers.new()
				markers.size_flags_horizontal = SIZE_EXPAND_FILL
				row.add_child(markers)
				markers.bind(_profiles)
				_rows[identity] = markers
			_choices.move_child(_rows[identity].get_parent(), identities.find(identity))
	for identity in _rows:
		_rows[identity].show_votes(state.votes, state.revisions, "zone" if _stage == "map" else "difficulty", identity, _stage == "map")
	var roster: Array = _session.compatible_peers().duplicate()
	roster.append(_session.local_player_id())
	_confirm.disabled = state.votes.empty() or (_stage == "difficulty" and not Ballot.all_voted(state, roster))
	for button in _confirm.get_parent().get_children():
		button.visible = _session.is_room_owner()
