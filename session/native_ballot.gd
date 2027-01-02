extends Reference

const STAGES := {"character": ["character"], "map": ["zone"], "difficulty": ["difficulty"]}


static func create() -> Dictionary:
	var result := {}
	for stage in STAGES:
		result[stage] = {"votes": {}, "revisions": {}, "vetoes": {}, "decisions": {}, "result": {}, "deadline": 0, "closed": false}
	return result


static func valid_choice(stage: String, choice) -> bool:
	if not STAGES.has(stage) or not choice is Dictionary or choice.size() != STAGES[stage].size():
		return false
	for field in STAGES[stage]:
		if field == "character":
			if not choice.get(field) is String or not choice[field].begins_with("res://") or choice[field].length() > 256 or ".." in choice[field]:
				return false
		else:
			var value = choice.get(field)
			if not typeof(value) in [TYPE_INT, TYPE_REAL] or is_nan(value) or is_inf(value) or value != int(value) or value < 0 or value > (2147483647 if field == "zone" else 1024):
				return false
	return true


static func submit(state: Dictionary, stage: String, peer: int, choice: Dictionary) -> bool:
	if not valid_choice(stage, choice) or not state.has(stage) or state[stage].closed:
		return false
	state[stage].votes[str(peer)] = choice.duplicate()
	state[stage].revisions[str(peer)] = int(state[stage].revisions.get(str(peer), 0)) + 1
	return true


static func leaders(round_state: Dictionary, field: String) -> Array:
	if round_state.decisions.has(field):
		return [round_state.decisions[field]]
	var counts := {}
	for choice in round_state.votes.values():
		var value = choice[field]
		if not value in round_state.vetoes.get(field, []):
			counts[value] = counts.get(value, 0) + 1
	var result := []
	var best := 0
	for value in counts:
		if counts[value] > best:
			best = counts[value]
			result.clear()
		if counts[value] == best:
			result.append(value)
	return result


static func winner(round_state: Dictionary, field: String, _owner: int):
	var candidates := leaders(round_state, field)
	return null if candidates.empty() else candidates[0]


static func all_voted(round_state: Dictionary, roster: Array) -> bool:
	if roster.empty():
		return false
	for peer in roster:
		if not round_state.votes.has(str(peer)):
			return false
	return true


static func moderate(state: Dictionary, stage: String, field: String, owner: int, action: String) -> bool:
	if stage == "character" or not STAGES.has(stage) or not field in STAGES[stage] or state[stage].closed:
		return false
	var round_state: Dictionary = state[stage]
	if action == "confirm":
		var candidates := leaders(round_state, field)
		if candidates.empty():
			return false
		round_state.result[field] = candidates[randi() % candidates.size()]
		round_state.closed = true
	elif action == "decide":
		var value = round_state.votes.get(str(owner), {}).get(field)
		if value == null:
			return false
		round_state.decisions[field] = value
	elif action == "veto":
		var value = winner(round_state, field, owner)
		if value == null:
			return false
		if not round_state.vetoes.has(field):
			round_state.vetoes[field] = []
		if not value in round_state.vetoes[field]:
			round_state.vetoes[field].append(value)
		round_state.decisions.erase(field)
	else:
		return false
	return true


static func advance(state: Dictionary, stage: String, roster: Array, _owner: int, _now: int) -> bool:
	if stage != "character" or state[stage].closed or not all_voted(state[stage], roster):
		return false
	state[stage].closed = true
	return true


static func remove_peer(state: Dictionary, peer: int) -> void:
	for stage in STAGES:
		if state[stage].closed:
			continue
		state[stage].votes.erase(str(peer))
		state[stage].revisions.erase(str(peer))
