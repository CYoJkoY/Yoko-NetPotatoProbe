extends Reference

const Manifest = preload("../session/compatibility_manifest.gd")
const FORMAT := 1
const MAX_BYTES := 8388608
const ROOT := "user://Yoko-NetPotatoProbe/checkpoints"
const SHOP_COUNTERS := ["reroll_count", "paid_reroll_count", "initial_free_rerolls", "free_rerolls", "item_steals"]
const SHOP := "shop"
const WAVE := "wave"

var _folder := ""
var _player := ""
var _context := ""
var error := ""


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func is_digest(value) -> bool:
	if not value is String or value.length() != 64:
		return false
	for index in range(64):
		if not value[index] in "0123456789abcdef":
			return false
	return true


func configure(run_id: String, player: String, members: Array, manifest: Dictionary, folder: String = ROOT) -> bool:
	if not _context.empty() or not is_digest(run_id) or not player in members or members.size() < 2 or members.size() > 8:
		return false
	var fingerprint := Manifest.fingerprint(manifest)
	if fingerprint.empty():
		return false
	var roster := []
	for member in members:
		if not member is String or member.length() != 17 or not member.is_valid_integer() or str(int(member)) != member or int(member) <= 0 or member in roster:
			return false
		roster.append(member)
	roster.sort()
	_context = JSON.print([FORMAT, run_id, roster, fingerprint]).sha256_text()
	_folder = folder
	_player = player
	return true


func context_id() -> String:
	return _context


func _path(slot: int) -> String:
	return _folder.plus_file("%s_%s_%d.npc" % [_player, _context, slot])


func _summary(snapshot: Dictionary) -> Dictionary:
	var state: Dictionary = snapshot.state
	var identity := [_context, int(snapshot.sequence), snapshot.barrier, int(state.current_wave),
		int(state.current_zone), int(state.current_difficulty), state.is_endless_run, boundary_phase(state)]
	return {"sequence": int(snapshot.sequence), "id": JSON.print(identity).sha256_text()}


static func valid_number(value, minimum: int) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_REAL] and value >= minimum and value <= 2147483647 and int(value) == value


static func boundary_phase(state: Dictionary) -> String:
	var slots := -1
	for field in SHOP_COUNTERS:
		var counts = state.get(field)
		if not counts is Array or not counts.size() in [0, 1, 4]:
			return ""
		if slots != -1 and slots != counts.size():
			return ""
		slots = counts.size()
		for index in range(slots):
			if not valid_number(counts[index], 0) or (index > 0 and counts[index] != 0):
				return ""
	if slots == 0:
		for offers in state.shop_items:
			if not offers.empty():
				return ""
		return WAVE
	if state.shop_items.empty() or state.paid_reroll_count[0] > state.reroll_count[0]:
		return ""
	return SHOP


static func valid_solo(state) -> bool:
	if not state is Dictionary or state.get("has_run_state") != true or state.get("is_coop_run") != false or state.get("is_streamplay_run") != false:
		return false
	if not valid_number(state.get("current_wave"), 1) or not valid_number(state.get("current_zone"), 0) or not valid_number(state.get("current_difficulty"), 0):
		return false
	if state.get("play_mode") != 0 or not state.get("is_endless_run") is bool or not state.get("players_data") is Array or state.players_data.size() != 1:
		return false
	for key in ["shop_items", "locked_shop_items"]:
		if not state.get(key) is Array or state[key].size() > 4:
			return false
		for index in range(state[key].size()):
			if not state[key][index] is Array or (index > 0 and not state[key][index].empty()):
				return false
	return true


static func valid_run_fields(state: Dictionary) -> bool:
	if not state.get("enemy_scaling") is Dictionary or not state.get("time_shifter_wave_mapping", {}) is Dictionary or not state.get("shop_effects_checked") is bool:
		return false
	for key in ["nb_of_waves", "retries", "bonus_gold", "loot_aliens_killed_this_run", "max_endless_wave_record_beaten"]:
		if not valid_number(state.get(key), -1 if key == "max_endless_wave_record_beaten" else 0):
			return false
	for key in ["elites_spawn", "bosses_spawn", "elites_killed_this_run", "bosses_killed_this_run", "challenges_completed_this_run", "enabled_dlcs", "tracked_item_effects"]:
		if not state.get(key) is Array:
			return false
	for key in ["events_spawn", "events_fog_of_war", "events_bullet_hell", "active_update_data_ids", "active_dlc_stats"]:
		if not state.get(key, []) is Array:
			return false
	for elite in state.elites_spawn:
		if not elite is Array or elite.size() < 3:
			return false
	for effects in state.tracked_item_effects:
		if not effects is Dictionary:
			return false
	return true


func _valid(snapshot) -> bool:
	if not snapshot is Dictionary or snapshot.get("format") != FORMAT or snapshot.get("player") != _player or snapshot.get("context") != _context:
		return false
	if not valid_number(snapshot.get("sequence"), 1) or not is_digest(snapshot.get("barrier")) or not snapshot.get("state") is Dictionary:
		return false
	return _valid_state(snapshot.state, snapshot.barrier)


func _valid_state(state: Dictionary, _barrier: String) -> bool:
	if not valid_solo(state) or not valid_run_fields(state) or boundary_phase(state).empty():
		return false
	if not state.players_data[0] is Dictionary or not state.get("current_background") is String:
		return false
	var player: Dictionary = state.players_data[0]
	if not player.get("current_character") is String or not player.get("effects") is Dictionary or not player.get("active_sets") is Dictionary:
		return false
	if player.current_character.empty() or not player.has("selected_weapon"):
		return false
	for field in ["current_level", "current_xp", "gold", "chal_recycling_current", "consumables_picked_up_this_run"]:
		if not typeof(player.get(field)) in [TYPE_INT, TYPE_REAL]:
			return false
	for field in ["weapons", "items", "appearances", "unique_effects", "active_set_effects", "additional_weapon_effects", "tier_iv_weapon_effects", "tier_i_weapon_effects"]:
		if not player.get(field) is Array:
			return false
	for field in ["weapons", "items"]:
		for item in player[field]:
			if not item is Dictionary or not item.get("my_id") is String:
				return false
	for key in ["shop_items", "locked_shop_items"]:
		if state[key].size() != 4:
			return false
		for entry in state[key][0]:
			if not entry is Array or entry.size() != 2 or not entry[0] is Dictionary or not entry[0].get("my_id") is String:
				return false
	return true


func _read(path: String) -> Dictionary:
	var file := File.new()
	if file.open(path, File.READ) != OK:
		return {}
	var size := file.get_len()
	if size <= 65 or size > MAX_BYTES:
		file.close()
		return {}
	var text := file.get_buffer(size).get_string_from_utf8()
	file.close()
	var payload := text.substr(65)
	if text.substr(0, 65) != payload.sha256_text() + "\n":
		return {}
	var decoded := JSON.parse(payload)
	if decoded.error != OK or not _valid(decoded.result):
		return {}
	decoded.result.payload_hash = text.substr(0, 64)
	return decoded.result


func candidates() -> Array:
	var result := []
	if not _context.empty():
		for slot in range(2):
			var snapshot := _read(_path(slot))
			if not snapshot.empty():
				result.append(_summary(snapshot))
	return result


func has_local_files() -> bool:
	var directory := Directory.new()
	for slot in range(2):
		if directory.file_exists(_path(slot)) or directory.file_exists(_path(slot) + ".pending"):
			return true
	return false


func load_local(checkpoint_id: String) -> Dictionary:
	if not _context.empty() and is_digest(checkpoint_id):
		for slot in range(2):
			var snapshot := _read(_path(slot))
			if not snapshot.empty() and _summary(snapshot).id == checkpoint_id:
				return snapshot.state
	return {}


func save_candidate(sequence: int, barrier: String, state: Dictionary, shared_base: String) -> Dictionary:
	error = "Invalid checkpoint"
	var snapshot := {"format": FORMAT, "player": _player, "context": _context, "sequence": sequence, "barrier": barrier, "state": state}
	if _context.empty() or not _valid(snapshot):
		return {}
	var payload := JSON.print(snapshot)
	var digest := payload.sha256_text()
	var bytes := (digest + "\n" + payload).to_utf8()
	if bytes.size() > MAX_BYTES:
		error = "Checkpoint exceeds size limit"
		return {}
	var target := 0 if shared_base.empty() else -1
	for slot in range(2):
		var existing := _read(_path(slot))
		if existing.empty():
			continue
		if existing.payload_hash == digest:
			error = ""
			return _summary(existing)
		if shared_base.empty() or sequence <= existing.sequence or barrier == existing.barrier:
			error = "Conflicting or stale checkpoint"
			return {}
		if _summary(existing).id == shared_base:
			target = 1 - slot
	if target == -1:
		error = "Shared base unavailable"
		return {}
	var directory := Directory.new()
	error = "Checkpoint write failed"
	if not directory.dir_exists(_folder) and directory.make_dir_recursive(_folder) != OK:
		return {}
	var path := _path(target)
	var pending := path + ".pending"
	var file := File.new()
	if file.open(pending, File.WRITE) != OK:
		return {}
	file.store_buffer(bytes)
	file.close()
	var verified := _read(pending)
	if verified.empty() or verified.payload_hash != digest or _summary(verified).id != _summary(snapshot).id:
		return {}
	if directory.file_exists(path) and directory.remove(path) != OK:
		return {}
	if directory.rename(pending, path) != OK:
		return {}
	error = ""
	return _summary(verified)
