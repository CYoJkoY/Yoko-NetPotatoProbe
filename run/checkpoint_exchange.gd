extends Reference

const Store = preload("checkpoint_store.gd")
const REQUEST := "checkpoint_query"
const RESPONSE := "checkpoint_list"
const TIMEOUT_MS := 10000

var store := Store.new()
var peers := []
var shop_receipt := {}
var prepared_wave := ""
var finished_epoch := ""
var enemy_stream: Reference
var player_stream: Reference
var _request := ""
var _deadline := 0
var _reports := {}
var _prepared_peers := {}
var _local := []


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func configure(run_id: String, player: int, accepted: Array, manifest: Dictionary, folder: String) -> bool:
	var members := [str(player)]
	for peer_id in accepted:
		members.append(str(peer_id))
	if not store.configure(run_id, str(player), members, manifest, folder):
		return false
	peers = accepted.duplicate()
	return true


func cancel_transition() -> void:
	finished_epoch = ""
	prepared_wave = ""
	invalidate_query()


func invalidate_query() -> void:
	_request = ""
	_deadline = 0
	_reports.clear()
	_prepared_peers.clear()
	_local.clear()


func query(now: int, retry: bool = false) -> String:
	if not retry or _request.empty() or now >= _deadline:
		invalidate_query()
		_local = store.candidates()
		_request = Crypto.new().generate_random_bytes(32).hex_encode()
		_deadline = now + TIMEOUT_MS
	return JSON.print({"type": REQUEST, "context": store.context_id(), "request": _request})


func awaiting(peer_id: int) -> bool:
	return peer_id in peers and not _reports.has(peer_id)


func receive(peer_id: int, message: Dictionary, now: int) -> String:
	if not peer_id in peers or message.get("context") != store.context_id() or not Store.is_digest(message.get("request")):
		return ""
	if message.get("type") == REQUEST:
		var reply := {"type": RESPONSE, "context": store.context_id(), "request": message.request, "entries": store.candidates()}
		if not prepared_wave.empty():
			reply.prepared_wave = prepared_wave
		if not finished_epoch.empty():
			reply.finished_epoch = finished_epoch
		return JSON.print(reply)
	if message.get("type") != RESPONSE or message.request != _request or now >= _deadline or _reports.has(peer_id):
		return ""
	if not finished_epoch.empty() and prepared_wave.empty() and message.get("finished_epoch") != finished_epoch:
		return ""
	if not message.get("entries") is Array or message.entries.size() > 2:
		return ""
	var report := {}
	for entry in message.entries:
		if not entry is Dictionary or not Store.is_digest(entry.get("id")) or not Store.valid_number(entry.get("sequence"), 1):
			return ""
		if report.has(entry.id) or int(entry.sequence) in report.values():
			return ""
		report[entry.id] = int(entry.sequence)
	if not prepared_wave.empty() and message.get("prepared_wave") == prepared_wave and report.has(prepared_wave):
		_prepared_peers[peer_id] = prepared_wave
	_reports[peer_id] = report
	return ""


func ready(now: int) -> bool:
	return not _request.empty() and now < _deadline and _reports.size() == peers.size()


func everyone_prepared(checkpoint_id: String, now: int) -> bool:
	if checkpoint_id.empty() or prepared_wave != checkpoint_id or not ready(now):
		return false
	for peer_id in peers:
		if _prepared_peers.get(peer_id) != checkpoint_id:
			return false
	return common_candidate(now).get("id") == checkpoint_id


func next_sequence() -> int:
	var highest := 0
	for entry in _local:
		highest = int(max(highest, entry.sequence))
	for report in _reports.values():
		for sequence in report.values():
			highest = int(max(highest, sequence))
	return highest + 1


func common_candidate(now: int) -> Dictionary:
	if not ready(now):
		return {}
	var best := {}
	for entry in _local:
		var shared := true
		for peer_id in peers:
			if _reports[peer_id].get(entry.id) != entry.sequence:
				shared = false
				break
		if shared and entry.sequence > best.get("sequence", 0):
			best = entry
	if best.empty() or store.load_local(best.id).empty():
		return {}
	return best.duplicate()
