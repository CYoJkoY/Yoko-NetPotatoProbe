extends Reference

const PACKET := "native_run_rules_v1"
const REVIEW_MS := 3000
const Store = preload("checkpoint_store.gd")

var context := ""
var members := []
var votes := {}
var mode_decided := false
var endless := false
var review_at := 0
var totals := {}
var outcome := ""
var wave := 0
var final_wave := 20
var revision := 0
var _death_waves := {}


func configure(identity: String, roster: Array) -> bool:
	if not context.empty() or not Store.is_digest(identity) or roster.empty() or roster.size() > 8:
		return false
	for peer in roster:
		if not peer is int or peer <= 0 or peer in members:
			members.clear()
			return false
		members.append(peer)
	for peer in members:
		totals[str(peer)] = {"damage": 0, "deaths": 0}
	context = identity
	return true


static func defeat_result(current_wave: int, final_wave: int) -> String:
	return "won" if current_wave > final_wave else "lost"


static func completed_result(current_wave: int, final_wave: int, is_endless: bool, bosses_defeated: bool) -> String:
	if is_endless or current_wave < final_wave:
		return ""
	return "won" if bosses_defeated else "lost"


func vote(peer: int, choice: bool, active: Array, now: int, owner: int = 0) -> bool:
	if mode_decided or not peer in members or not peer in active:
		return false
	if votes.get(peer) != choice:
		votes[peer] = choice
		review_at = 0
	advance(active, now, owner)
	return true


func advance(active: Array, now: int, owner: int = 0) -> bool:
	if mode_decided or active.empty():
		return false
	var count := 0
	var ballots := 0
	for peer in active:
		if not peer in members:
			review_at = 0
			return false
		if not votes.has(peer):
			if peer == owner and active.size() > 1:
				continue
			review_at = 0
			return false
		ballots += 1
		if votes[peer]:
			count += 1
	if review_at == 0:
		review_at = now + REVIEW_MS
		return false
	if now < review_at:
		return false
	decide(count * 2 > ballots)
	return true


func decide(choice: bool) -> void:
	endless = choice
	mode_decided = true
	revision += 1


func snapshot() -> Dictionary:
	var choices := {}
	var identities := []
	for peer in members:
		identities.append(str(peer))
	for peer in votes:
		choices[str(peer)] = votes[peer]
	return {"context": context, "members": identities, "votes": choices, "decided": mode_decided, "death_waves": _death_waves.duplicate(),
		"endless": endless, "totals": totals.duplicate(true), "outcome": outcome, "wave": wave, "final_wave": final_wave, "revision": revision}


func accept(state: Dictionary) -> bool:
	if state.get("context") != context or state.get("members") != snapshot().members or not state.get("decided") is bool or not state.get("endless") is bool:
		return false
	if not Store.valid_number(state.get("revision"), revision) or not Store.valid_number(state.get("wave"), wave) or not state.get("outcome") in ["", "won", "lost"]:
		return false
	if not Store.valid_number(state.get("final_wave"), 1):
		return false
	if not state.get("totals") is Dictionary or not valid_totals(state.totals) or not state.get("votes") is Dictionary or state.votes.size() > members.size():
		return false
	if not state.get("death_waves") is Dictionary or state.death_waves.size() > members.size():
		return false
	for peer in state.death_waves:
		if not totals.has(peer) or not Store.valid_number(state.death_waves[peer], 1) or state.death_waves[peer] > state.wave or state.totals[peer].deaths < 1:
			return false
	for peer in _death_waves:
		if state.death_waves.get(peer, 0) < _death_waves[peer]:
			return false
	if (mode_decided and (not state.decided or state.endless != endless)) or (not outcome.empty() and state.outcome != outcome):
		return false
	var accepted := {}
	for peer in state.votes:
		if not peer is String or str(int(peer)) != peer or not int(peer) in members or not state.votes[peer] is bool:
			return false
		accepted[int(peer)] = state.votes[peer]
	for peer in totals:
		if state.totals[peer].damage < totals[peer].damage or state.totals[peer].deaths < totals[peer].deaths:
			return false
	votes = accepted
	totals = state.totals.duplicate(true)
	_death_waves = state.death_waves.duplicate()
	mode_decided = state.decided
	endless = state.endless
	outcome = state.outcome
	wave = int(state.wave)
	final_wave = int(state.final_wave)
	revision = int(state.revision)
	return true


func record_death(peer: int, current_wave: int) -> bool:
	if not peer in members or current_wave < 1:
		return false
	var key := str(peer)
	if _death_waves.get(key, 0) >= current_wave:
		return false
	_death_waves[key] = current_wave
	totals[str(peer)].deaths += 1
	return true


func add_damage(peer: int, amount: int) -> void:
	if peer in members and amount > 0:
		totals[str(peer)].damage = min(9007199254740991, totals[str(peer)].damage + amount)


func valid_totals(values: Dictionary) -> bool:
	if values.size() != members.size():
		return false
	for peer in values:
		if not peer is String or not peer.is_valid_integer() or not int(peer) in members or str(int(peer)) != peer:
			return false
		var row = values[peer]
		if not row is Dictionary or row.size() != 2 or not _counter(row.get("damage")) or not _counter(row.get("deaths")):
			return false
	return true


static func _counter(value) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_REAL] and not is_nan(float(value)) and not is_inf(float(value)) and value >= 0 and value <= 9007199254740991.0 and floor(float(value)) == float(value)
