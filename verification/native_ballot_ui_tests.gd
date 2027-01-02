extends SceneTree

const Ballot = preload("../session/native_ballot.gd")

class BallotSession:
	extends Node
	var steam = null
	var native_ballots := Ballot.create()
	var native_launch := {"id": "ballot-ui", "action": "open"}
	var host_side := true

	func local_player_id() -> int:
		return 1

	func compatible_peers() -> Array:
		return [2]

	func is_room_owner() -> bool:
		return host_side

	func can_open_checkpoints() -> bool:
		return true

	func vote_native(stage: String, choice: Dictionary) -> bool:
		return Ballot.submit(native_ballots, stage, 1, choice)

	func moderate_native(stage: String, field: String, action: String) -> bool:
		return Ballot.moderate(native_ballots, stage, field, 1, action)

	func advance_native_ballots(_now: int) -> void:
		Ballot.advance(native_ballots, "character", [1, 2], 1, 0)


func _init() -> void:
	call_deferred("run")


func settle() -> void:
	for _frame in range(4):
		yield(self, "idle_frame")


func run() -> void:
	create_timer(45).connect("timeout", self, "quit", [1])
	get_root().get_node("CursorManager").set_process(false)
	var progress := get_root().get_node("ProgressData")
	var data := get_root().get_node("RunData")
	var menu := get_root().get_node("MenuData")
	assert(progress.has_method("netp_setup_controller"))
	var previous := Node.new()
	var layout_viewport := Viewport.new()
	layout_viewport.size = Vector2(1280, 900)
	layout_viewport.usage = Viewport.USAGE_2D
	layout_viewport.render_target_update_mode = Viewport.UPDATE_ALWAYS
	get_root().add_child(layout_viewport)
	get_root().add_child(previous)
	set_current_scene(previous)
	assert(progress.netp_begin_isolation(previous))
	data.reset(false)
	data.is_coop_run = false
	data.play_mode = data.PlayMode.SOLO
	var session := BallotSession.new()
	get_root().add_child(session)
	var setup = load("res://mods-unpacked/Yoko-NetPotatoProbe/run/native_setup.gd").new()
	layout_viewport.add_child(setup)
	setup.set_process(false)
	setup._session = session
	setup._launch_id = session.native_launch.id
	setup._opened = true
	progress.netp_set_setup(setup)
	setup.change_selection(menu.character_selection_scene)
	yield(settle(), "completed")
	var character_menu: Control = setup._selection
	for size in [Vector2(800, 600), Vector2(1024, 720), Vector2(1920, 1080)]:
		layout_viewport.size = size
		yield(settle(), "completed")
		var character_scroll: ScrollContainer = character_menu.get_node("MarginContainer/OnlineSelectionScroll")
		assert(not character_scroll.scroll_horizontal_enabled)
		if character_scroll.get_child(0).rect_size.x > character_scroll.rect_size.x:
			printerr("Character layout overflow: ", size, " scroll=", character_scroll.rect_size, " content=", character_scroll.get_child(0).rect_size)
			for child in character_scroll.get_child(0).get_children():
				printerr(child.name, " minimum=", child.get_combined_minimum_size())
		assert(character_scroll.get_child(0).rect_size.x <= character_scroll.rect_size.x)
		if not Rect2(Vector2.ZERO, size).encloses(character_scroll.get_global_rect()):
			printerr("Character viewport overflow: viewport=", layout_viewport.size, " root=", character_menu.get_global_rect(), " scroll=", character_scroll.get_global_rect())
			layout_diagnostic(character_menu, size)
		assert(Rect2(Vector2.ZERO, size).encloses(character_scroll.get_global_rect()))
	var first = null
	var second = null
	for inventory in character_menu._get_inventories():
		for element in inventory.get_children():
			if not element is Control or element.item == null or element.is_random:
				continue
			if first == null:
				first = element
			elif element.item != first.item:
				second = element
				break
		if second != null:
			break
	assert(first != null and second != null)
	var first_path: String = character_menu.netp_character_vote_path(first.item)
	var second_path: String = character_menu.netp_character_vote_path(second.item)
	character_menu._player_characters[0] = first.item
	character_menu._on_selections_completed()
	assert(not character_menu._has_player_selected[0])
	assert(session.native_ballots.character.votes["1"].character == first_path)
	assert(Ballot.submit(session.native_ballots, "character", 2, {"character": second_path}))
	setup._ballot._refresh()
	yield(settle(), "completed")
	setup._ballot._refresh()
	var markers: Control = setup._ballot._rows[first_path]
	var icon: TextureRect = markers._markers["1"]
	var old_position := icon.rect_position
	assert(icon.texture != null and icon.material != null)
	character_menu._player_characters[0] = first.item
	character_menu._on_selections_completed()
	setup._ballot._refresh()
	assert(icon.rect_position != old_position)
	assert(markers.get_rect().encloses(icon.get_rect()))
	capture(layout_viewport, "character")
	setup.advance_setup()
	assert(setup._voting_stage == "map")
	assert(data.get_player_character(0).my_id == first.item.my_id)
	assert(session.native_ballots.character.votes["2"].character == second_path)
	print("NetPotatoProbe: PASS independent native characters, circular avatars and bounded reclick jitter")
	var map_ballot: Control = setup._ballot
	for _extra in range(10):
		map_ballot._add_map(setup._maps[0])
	for size in [Vector2(800, 600), Vector2(1024, 720), Vector2(1920, 1080)]:
		layout_viewport.size = size
		yield(settle(), "completed")
		assert(map_ballot._choices.columns == 2)
		assert(not map_ballot._scroll.scroll_horizontal_enabled)
		assert(Rect2(Vector2.ZERO, size).encloses(map_ballot.get_global_rect()))
		assert(map_ballot._scroll.rect_size.x <= map_ballot.rect_size.x)
		assert(map_ballot._scroll.get_v_scrollbar().visible)
	assert(session.vote_native("map", {"zone": setup._maps[0]}))
	map_ballot._refresh()
	var map_markers: Control = map_ballot._rows[setup._maps[0]]
	var map_icon: TextureRect = map_markers._markers["1"]
	assert(map_markers.get_rect().encloses(map_icon.get_rect()))
	assert(map_icon.rect_position.x >= (map_markers.rect_size.x - map_icon.rect_size.x) * 0.6)
	assert(map_icon.rect_position.y >= (map_markers.rect_size.y - map_icon.rect_size.y) * 0.6)
	Ballot.submit(session.native_ballots, "map", 2, {"zone": setup._maps[0]})
	map_ballot._refresh()
	yield(settle(), "completed")
	capture(layout_viewport, "map")
	setup.advance_setup()
	assert(setup._voting_stage == "map")
	assert(session.moderate_native("map", "zone", "confirm"))
	setup.advance_setup()
	assert(setup._selection.filename == menu.weapon_selection_scene)
	for size in [Vector2(800, 600), Vector2(1024, 720), Vector2(1920, 1080)]:
		layout_viewport.size = size
		yield(settle(), "completed")
		var weapon_scroll: ScrollContainer = setup._selection.get_node("MarginContainer/OnlineSelectionScroll")
		assert(not weapon_scroll.scroll_horizontal_enabled)
		assert(weapon_scroll.get_child(0).rect_size.x <= weapon_scroll.rect_size.x)
		assert(Rect2(Vector2.ZERO, size).encloses(weapon_scroll.get_global_rect()))
	setup._selection._player_weapons[0] = [load("res://weapons/ranged/pistol/1/pistol_data.tres")]
	setup._selection._on_selections_completed()
	assert(setup._voting_stage == "difficulty")
	assert(not session.native_ballots.difficulty.votes.has("2"))
	var difficulty_ballot: Control = setup._ballot
	assert(difficulty_ballot.get_parent().get_parent() is ScrollContainer)
	for identity in range(1, 9):
		Ballot.submit(session.native_ballots, "difficulty", identity, {"difficulty": identity * 2})
	difficulty_ballot._refresh()
	assert(difficulty_ballot._rows.size() == 8 and not difficulty_ballot._rows.has(0))
	for size in [Vector2(800, 600), Vector2(1024, 720), Vector2(1920, 1080)]:
		layout_viewport.size = size
		yield(settle(), "completed")
		var outer: ScrollContainer = difficulty_ballot.get_parent().get_parent()
		assert(not outer.scroll_horizontal_enabled)
		assert(Rect2(Vector2.ZERO, size).encloses(outer.get_global_rect()))
		assert(outer.scroll_vertical_enabled)
		assert(difficulty_ballot._scroll.get_v_scrollbar().visible)
		assert(difficulty_ballot.rect_size.x <= outer.rect_size.x)
		var native_scroll: ScrollContainer = difficulty_ballot.get_parent().get_node("ScrollContainer")
		assert(native_scroll.rect_size.y >= 160)
		assert(not outer.get_h_scrollbar().visible)
		assert(setup._selection._inventory1.is_visible_in_tree())
		assert(setup._selection._inventory1.get_child_count() > 0)
		assert(setup._selection._inventory1.rect_size.x <= native_scroll.rect_size.x)
		assert(difficulty_ballot.get_parent().get_node("DescriptionContainer").visible)
		assert(difficulty_ballot.get_parent().get_node("TitleContainer/Title").rect_size.x > 300)
		if size.x == 1920:
			capture(layout_viewport, "difficulty")
	Ballot.submit(session.native_ballots, "difficulty", 1, {"difficulty": 18})
	difficulty_ballot._refresh()
	assert(not difficulty_ballot._rows.has(2) and difficulty_ballot._rows.has(18))
	session.host_side = false
	difficulty_ballot._refresh()
	for button in difficulty_ballot._confirm.get_parent().get_children():
		assert(not button.visible)
	print("NetPotatoProbe: PASS host-confirmed two-column scrollable maps, independent weapons and voted-only native difficulty list")
	setup._opened = false
	progress.netp_set_setup(null)
	setup.free()
	session.free()
	progress.netp_end_isolation()
	previous.free()
	layout_viewport.free()
	quit(0)


func layout_diagnostic(node: Node, size: Vector2) -> void:
	if node is Control and node.is_visible_in_tree() and node.get_combined_minimum_size().x > size.x - 80:
		printerr(node.get_path(), " minimum=", node.get_combined_minimum_size(), " viewport=", node.get_viewport_rect())
	for child in node.get_children():
		layout_diagnostic(child, size)


func capture(viewport: Viewport, stage: String) -> void:
	var prefix := OS.get_environment("NETPOTATO_BALLOT_CAPTURE_PREFIX")
	if not prefix.empty():
		var image := viewport.get_texture().get_data()
		image.flip_y()
		assert(image.save_png(prefix + "-" + stage + ".png") == OK)
