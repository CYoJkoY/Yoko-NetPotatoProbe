extends Reference

const Exchange = preload("checkpoint_exchange.gd")
const PACKET := "native_roster_recovery_v1"
const TIMEOUT_MS := 30000

var source := Exchange.new()
var target: Reference
var deadline := 0
var saved := ""


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func eligible(previous: Reference, peers: Array) -> bool:
	if previous == null or peers.empty() or peers.size() >= previous.peers.size():
		return false
	for peer_id in peers:
		if not peer_id in previous.peers:
			return false
	return true


func configure(previous: Reference, destination: Reference, now: int) -> bool:
	if target != null or not eligible(previous, destination.peers) or destination.store.has_local_files():
		return false
	source.store = previous.store
	source.peers = destination.peers.duplicate()
	target = destination
	deadline = now + TIMEOUT_MS
	return true


func _wrap(payload: String) -> String:
	return JSON.print({"type": PACKET, "destination": target.store.context_id(), "body": JSON.parse(payload).result})


func receive(peer_id: int, message: Dictionary, now: int) -> String:
	if now >= deadline or message.get("destination") != target.store.context_id() or not message.get("body") is Dictionary:
		return ""
	var reply: String = source.receive(peer_id, message.body, now)
	return "" if reply.empty() else _wrap(reply)


func query(session: Node, now: int) -> void:
	if now >= deadline or not saved.empty():
		return
	var payload := _wrap(source.query(now, true))
	for peer_id in source.peers:
		if source.awaiting(peer_id):
			session.send_payload(peer_id, payload)


func confirm(checkpoint: String, now: int) -> bool:
	if now >= deadline or not saved.empty() or source.common_candidate(now).get("id") != checkpoint:
		return false
	if not source.prepared_wave.empty() and source.prepared_wave != checkpoint:
		return false
	if target.store.has_local_files():
		return false
	if source.everyone_prepared(checkpoint, now):
		var state: Dictionary = source.store.load_local(checkpoint)
		var result: Dictionary = target.store.save_candidate(1, checkpoint, state, "")
		if result.empty():
			return false
		saved = result.id
	source.prepared_wave = checkpoint
	source.invalidate_query()
	return true
