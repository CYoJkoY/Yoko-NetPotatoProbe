extends "checkpoint_store.gd"

const Wave = preload("practice_wave.gd")
const SLOT := "netpotato.practice.v1"

var rules := Wave.new()
var team := []


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _summary(snapshot: Dictionary) -> Dictionary:
	var sequence := int(snapshot.sequence)
	var identity := JSON.print([context_id(), sequence, snapshot.barrier])
	return {"sequence": sequence, "id": identity.sha256_text()}


func _valid_state(state: Dictionary, barrier: String) -> bool:
	if state.size() != 2 or not is_digest(state.get("run")) or not rules.valid(state.get("frame"), team):
		return false
	return JSON.print(state, "", true).sha256_text() == barrier


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func write_frame(sequence: int, base: String, run_id: String, frame: Dictionary) -> String:
	var state := {"run": run_id, "frame": frame.duplicate(true)}
	var digest := JSON.print(state, "", true).sha256_text()
	if base.empty():
		var latest := 0
		for entry in candidates():
			if entry.sequence > latest:
				latest = entry.sequence
				base = entry.id
	var saved := save_candidate(sequence, digest, state, base)
	if saved.empty() or load_local(saved.id).empty():
		return ""
	return saved.id
