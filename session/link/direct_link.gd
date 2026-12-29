extends Reference

const RoomKey = preload("../room_key.gd")
const LinkProbe = preload("../link_probe.gd")

const STATE_IDLE := "idle"
const STATE_PUNCHING := "punching"
const STATE_READY := "ready"
const STATE_FAILED := "failed"
const PUNCH_INTERVAL_MS := 150
const PUNCH_TIMEOUT_MS := 5000
const VERSION := 1

var peer_id := 0
var address := ""
var port := 0
var kind := ""
var state := STATE_IDLE
var probe := LinkProbe.new()
var started_at := 0
var last_syn := 0


func configure(peer: int, endpoint_address: String, endpoint_port: int, link_kind: String, now: int) -> void:
	peer_id = peer
	address = endpoint_address
	port = endpoint_port
	kind = link_kind
	state = STATE_PUNCHING
	started_at = now
	last_syn = 0
	probe = LinkProbe.new()
	probe.observe_route(link_kind)


func ready() -> bool:
	return state == STATE_READY


func due(now: int) -> bool:
	return state == STATE_PUNCHING and (last_syn == 0 or now - last_syn >= PUNCH_INTERVAL_MS)


func expired(now: int) -> bool:
	return state == STATE_PUNCHING and now - started_at >= PUNCH_TIMEOUT_MS


func fail() -> void:
	state = STATE_FAILED


func syn_frame(secret: String, room: int, local_id: int, local_offer: String, remote_offer: String, now: int) -> String:
	last_syn = now
	return JSON.print({"type": "link_syn", "sender": str(local_id), "version": VERSION,
		"proof": RoomKey.link_frame_proof(secret, room, local_id, peer_id, "syn", local_offer, remote_offer)})


func accept_syn(frame: Dictionary, secret: String, room: int, local_id: int, local_offer: String, remote_offer: String) -> String:
	if not _valid(frame, secret, room, local_id, local_offer, remote_offer, "syn"):
		return ""
	return JSON.print({"type": "link_ack", "sender": str(local_id), "version": VERSION,
		"proof": RoomKey.link_frame_proof(secret, room, local_id, peer_id, "ack", local_offer, remote_offer)})


func accept_ack(frame: Dictionary, secret: String, room: int, local_id: int, local_offer: String, remote_offer: String) -> bool:
	if not _valid(frame, secret, room, local_id, local_offer, remote_offer, "ack"):
		return false
	state = STATE_READY
	return true


func _valid(frame: Dictionary, secret: String, room: int, local_id: int, local_offer: String, remote_offer: String, purpose: String) -> bool:
	if frame.get("version", -1) != VERSION:
		return false
	if frame.get("sender") != str(peer_id):
		return false
	return RoomKey.matches(RoomKey.link_frame_proof(secret, room, peer_id, local_id, purpose, remote_offer, local_offer), frame.get("proof", null))


func endpoint() -> String:
	return "%s:%d" % [address, port]
