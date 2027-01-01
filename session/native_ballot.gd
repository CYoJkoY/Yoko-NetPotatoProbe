extends Reference

const STAGES := {"character": ["character", "zone"], "difficulty": ["difficulty"]}
const GRACE_MS := 6000


static func create() -> Dictionary:
	var result := {}
	for stage in STAGES:
		result[stage] = {"votes": {}, "vetoes": {}, "decisions": {}, "result": {}, "deadline": 0}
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
			if not typeof(value) in [TYPE_INT, TYPE_REAL] or is_nan(value) or is_inf(value) or value != int(value) or value < 0 or value > 1024:
				return false
	return true


static func submit(state: Dictionary, stage: String, peer: int, choice: Dictionary) -> bool:
	if not valid_choice(stage, choice) or not state.has(stage) or not state[stage].result.empty():
		return false
	var previous = state[stage].votes.get(str(peer))
	if previous != null:
		var same := true
		for field in STAGES[stage]:
			if previous[field] != choice[field]:
				same = false
		if same:
			return false
	state[stage].votes[str(peer)] = choice.duplicate()
	state[stage].deadline = 0
	return true


static func winner(round_state: Dictionary, field: String, owner: int):
	if round_state.decisions.has(field):
		return round_state.decisions[field]
	var counts := {}
	for choice in round_state.votes.values():
		var value = choice[field]
		if value in round_state.vetoes.get(field, []):
			continue
		counts[value] = counts.get(value, 0) + 1
	var best = null
	var count := 0
	var owner_value = round_state.votes.get(str(owner), {}).get(field)
	for value in counts:
		if counts[value] > count or (counts[value] == count and (value == owner_value or (best != owner_value and str(value) < str(best)))):
			best = value
			count = counts[value]
	return best


static func moderate(state: Dictionary, stage: String, field: String, owner: int, action: String) -> bool:
	if not STAGES.has(stage) or not field in STAGES[stage] or not state[stage].result.empty():
		return false
	var round_state: Dictionary = state[stage]
	if action == "decide":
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
	round_state.deadline = 0
	return true


static func advance(state: Dictionary, stage: String, roster: Array, owner: int, now: int) -> bool:
	var round_state: Dictionary = state[stage]
	if not round_state.result.empty():
		return false
	if round_state.decisions.size() < STAGES[stage].size():
		for peer in roster:
			if not round_state.votes.has(str(peer)):
				round_state.deadline = 0
				return false
	var result := {}
	for field in STAGES[stage]:
		var value = winner(round_state, field, owner)
		if value == null:
			round_state.deadline = 0
			return false
		result[field] = value
	if round_state.deadline == 0:
		round_state.deadline = now + GRACE_MS
		return true
	if now < round_state.deadline:
		return false
	round_state.result = result
	return true
