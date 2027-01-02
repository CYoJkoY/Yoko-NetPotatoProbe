extends Reference

const Store = preload("checkpoint_store.gd")
const REQUEST := "netpotato_shop_query_v1"
const RESPONSE := "netpotato_shop_reply_v1"
const RETRY_MS := 1000
const REPLY_MS := 10000

var exchange: Reference
var view: WeakRef
var base := ""
var sequence := 0
var vote := ""
var saved := ""
var confirmed := false
var force_requested := false
var wave_id := ""
var wave_confirmed := false
var wave_state := {}
var _snapshot := {}
var _request := ""
var _expires := 0
var _retry := 0
var _votes := {}
var _receipts := {}


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func bind(shop: Control, checkpoints: Reference, now: int) -> bool:
	var shared: Dictionary = checkpoints.common_candidate(now)
	if shared.empty() or not is_instance_valid(shop) or not shop.has_method("netp_commit_ready") or not shop.has_method("netp_commit_wave"):
		return false
	sequence = checkpoints.next_sequence()
	if not Store.valid_number(sequence, 1):
		return false
	view = weakref(shop)
	exchange = checkpoints
	exchange.prepared_wave = ""
	base = shared.id
	return true


func submit(snapshot: Dictionary) -> bool:
	if not vote.empty() or not Store.valid_solo(snapshot) or Store.boundary_phase(snapshot) != Store.SHOP or snapshot.get("shop_effects_checked") != true:
		return false
	_snapshot = snapshot.duplicate(true)
	vote = Crypto.new().generate_random_bytes(32).hex_encode()
	return true


func ready_count() -> int:
	return _votes.size() + int(not vote.empty())


func request_force(session: Node) -> bool:
	if not session.is_room_owner() or not session.can_sync_shop() or vote.empty() or not saved.empty() or force_requested:
		return false
	force_requested = true
	_retry = 0
	return true


func roster_changed() -> void:
	for peer_id in _votes.keys():
		if not peer_id in exchange.peers:
			_votes.erase(peer_id)
	for peer_id in _receipts.keys():
		if not peer_id in exchange.peers:
			_receipts.erase(peer_id)
	_request = ""
	_retry = 0


func poll(session: Node, now: int) -> void:
	if confirmed and not wave_id.empty() and not wave_confirmed:
		_poll_wave(session, now)
		return
	if confirmed or now < _retry:
		return
	if exchange.peers.empty():
		if vote.empty():
			return
		if saved.empty():
			if not _save_ready(session, now):
				return
		_confirm_ready(session, now)
		return
	if saved.empty() and not vote.empty() and _votes.size() == exchange.peers.size():
		if not _save_ready(session, now):
			return
	_retry = now + RETRY_MS
	if _request.empty() or now >= _expires:
		_request = Crypto.new().generate_random_bytes(32).hex_encode()
		_expires = now + REPLY_MS
		_receipts.clear()
	var query := JSON.print({"type": REQUEST, "context": exchange.store.context_id(), "base": base,
		"sequence": sequence, "request": _request, "force": force_requested and session.is_room_owner()})
	for peer_id in exchange.peers:
		if not _receipts.has(peer_id):
			session.send_payload(peer_id, query)


func begin_wave_check(checkpoint_id: String, state: Dictionary, now: int) -> void:
	wave_id = checkpoint_id
	wave_state = state
	exchange.finished_epoch = ""
	exchange.prepared_wave = checkpoint_id
	exchange.invalidate_query()
	_retry = now


func _poll_wave(session: Node, now: int) -> void:
	if view.get_ref().get_tree().paused:
		exchange.invalidate_query()
		return
	if exchange.ready(now):
		if exchange.everyone_prepared(wave_id, now):
			wave_confirmed = true
			view.get_ref().netp_commit_wave(wave_id)
			return
		exchange.invalidate_query()
	if now >= _retry:
		_retry = now + RETRY_MS
		session.query_checkpoints(now, true)


func _receipt() -> Dictionary:
	return {"type": RESPONSE, "context": exchange.store.context_id(), "base": base,
		"sequence": sequence, "vote": vote, "saved": saved}


static func reply_to_request(session: Node, peer_id: int, message: Dictionary) -> void:
	if not session.can_use_run_checkpoints() or not peer_id in session.checkpoints.peers or not Store.is_digest(message.get("request")):
		return
	if message.get("context") != session.checkpoints.store.context_id():
		return
	var receipt: Dictionary = session.checkpoints.shop_receipt
	var current: Reference = session.shop_barrier
	if current != null and current.base == message.get("base") and current.sequence == message.get("sequence"):
		if not session.can_sync_shop():
			return
		var shop: Control = current.view.get_ref()
		if current.vote.empty():
			if message.get("force", false) == true and peer_id == session.room_owner_id() and is_instance_valid(shop) and shop.has_method("netp_force_ready"):
				shop.call_deferred("netp_force_ready")
			return
		receipt = current._receipt()
	if receipt.empty() or receipt.base != message.get("base") or receipt.sequence != message.get("sequence"):
		return
	var reply := receipt.duplicate()
	reply.request = message.request
	session.send_payload(peer_id, JSON.print(reply))


func receive(session: Node, peer_id: int, message: Dictionary, now: int) -> void:
	if not peer_id in exchange.peers or message.get("context") != exchange.store.context_id() or message.get("base") != base:
		return
	if message.get("sequence") != sequence or not Store.is_digest(message.get("request")):
		return
	if confirmed or message.type != RESPONSE or now >= _expires or message.request != _request or not Store.is_digest(message.get("vote")):
		return
	if message.get("saved") != "" and not Store.is_digest(message.get("saved")):
		return
	if saved.empty():
		_votes[peer_id] = message.vote
		if vote.empty() or _votes.size() != exchange.peers.size():
			return
		_save_ready(session, now)
		return
	if _votes.get(peer_id) != message.vote or (message.saved != "" and message.saved != saved):
		session.fail_shop("NETP_ERR_SAVE_MISSING")
		return
	if message.saved == saved:
		_receipts[peer_id] = true
	if _receipts.size() == exchange.peers.size():
		_confirm_ready(session, now)


func _save_ready(session: Node, now: int) -> bool:
	var barrier := JSON.print([base, sequence, "shop_ready_v2"]).sha256_text()
	var candidate: Dictionary = exchange.store.save_candidate(sequence, barrier, _snapshot, base)
	if candidate.empty():
		session.fail_shop("NETP_ERR_SAVE_WRITE")
		return false
	saved = candidate.id
	exchange.invalidate_query()
	_request = ""
	_retry = now
	return true


func _confirm_ready(session: Node, now: int) -> void:
	if exchange.store.load_local(saved).empty():
		session.fail_shop("NETP_ERR_SHOP_LOAD")
		return
	confirmed = true
	exchange.shop_receipt = _receipt()
	view.get_ref().netp_commit_ready(saved, now)
