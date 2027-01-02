extends Reference

const Router = preload("link/link_router.gd")

const MARKER := 93
const VERSION := 1
const HEADER := 14
const DATAGRAM_BYTES := Router.MAX_DIRECT_BYTES
const MAX_BYTES := 262144
const MAX_PEERS := 7
const MAX_PACKETS := 28
const MAX_SEND_BYTES := 32768
const MAX_SEND_US := 1500
const TTL_MS := 500

var outgoing := {}
var incoming := {}
var completed := {}
var _serial := 0
var _cursor := 0
var sent_bytes := 0
var sent_packets := 0
var superseded := 0
var expired := 0


func clear() -> void:
	outgoing.clear()
	incoming.clear()
	completed.clear()
	_cursor = 0


func forget(peer: int) -> void:
	outgoing.erase(peer)
	incoming.erase(peer)
	completed.erase(peer)


func enqueue(peer: int, bytes: PoolByteArray, now: int) -> bool:
	if bytes.empty() or bytes.size() > MAX_BYTES or (not outgoing.has(peer) and outgoing.size() >= MAX_PEERS) or _serial >= 4294967295:
		return false
	_serial += 1
	var frame := {"bytes": bytes, "serial": _serial, "offset": 0, "born": now}
	if not outgoing.has(peer):
		outgoing[peer] = {"active": frame, "latest": {}}
	else:
		var entry: Dictionary = outgoing[peer]
		if not entry.latest.empty():
			superseded += 1
		entry.latest = frame
	return true


func pump(session, prefix: PoolByteArray, now: int) -> void:
	prune(now)
	var peers := outgoing.keys()
	if peers.empty():
		return
	var capacity := DATAGRAM_BYTES - prefix.size() - HEADER
	if capacity <= 0:
		return
	var started := OS.get_ticks_usec()
	var packets := 0
	var byte_count := 0
	while packets < MAX_PACKETS and not outgoing.empty() and not peers.empty():
		if packets > 0 and OS.get_ticks_usec() - started >= MAX_SEND_US:
			break
		_cursor %= peers.size()
		var peer: int = peers[_cursor]
		_cursor += 1
		if not outgoing.has(peer):
			peers.erase(peer)
			continue
		var entry: Dictionary = outgoing[peer]
		var frame: Dictionary = entry.active
		var length: int = min(capacity, frame.bytes.size() - frame.offset)
		if byte_count + prefix.size() + HEADER + length > MAX_SEND_BYTES:
			break
		var stream := StreamPeerBuffer.new()
		stream.put_u8(MARKER)
		stream.put_u8(VERSION)
		stream.put_u32(frame.serial)
		stream.put_u16(int(frame.offset / capacity))
		stream.put_u16(int(ceil(float(frame.bytes.size()) / capacity)))
		stream.put_u32(frame.bytes.size())
		stream.put_data(frame.bytes.subarray(frame.offset, frame.offset + length - 1))
		var packet := prefix
		packet.append_array(stream.data_array)
		packets += 1
		byte_count += packet.size()
		if not session._send_bytes(peer, packet, session.P2P_SEND_UNRELIABLE_NO_DELAY):
			session._motion_probe(peer).motion_result(false, now)
			outgoing.erase(peer)
			continue
		frame.offset += length
		if frame.offset >= frame.bytes.size():
			if entry.latest.empty() or now - entry.latest.born >= TTL_MS:
				outgoing.erase(peer)
			else:
				entry.active = entry.latest
				entry.latest = {}
	sent_bytes += byte_count
	sent_packets += packets


func receive(peer: int, bytes: PoolByteArray, prefix_size: int, now: int) -> PoolByteArray:
	prune(now)
	if bytes.size() <= HEADER or bytes.size() + prefix_size > DATAGRAM_BYTES or bytes[0] != MARKER or bytes[1] != VERSION:
		return PoolByteArray()
	var stream := StreamPeerBuffer.new()
	stream.data_array = bytes
	stream.seek(2)
	var serial := stream.get_u32()
	var index := stream.get_u16()
	var count := stream.get_u16()
	var total := stream.get_u32()
	var capacity := DATAGRAM_BYTES - prefix_size - HEADER
	if capacity <= 0 or serial <= int(completed.get(peer, 0)) or total <= DATAGRAM_BYTES or total > MAX_BYTES or count != int(ceil(float(total) / capacity)) or index >= count:
		return PoolByteArray()
	var expected: int = min(capacity, total - index * capacity)
	if bytes.size() != HEADER + expected:
		return PoolByteArray()
	var entry: Dictionary = incoming.get(peer, {})
	if not entry.empty() and serial < entry.serial:
		return PoolByteArray()
	if entry.empty() or serial > entry.serial:
		if entry.empty() and incoming.size() >= MAX_PEERS:
			return PoolByteArray()
		entry = {"serial": serial, "total": total, "count": count, "parts": {}, "born": now}
		incoming[peer] = entry
	if entry.total != total or entry.count != count or entry.parts.has(index):
		return PoolByteArray()
	entry.parts[index] = bytes.subarray(HEADER, bytes.size() - 1)
	if entry.parts.size() != count:
		return PoolByteArray()
	var result := PoolByteArray()
	for part in range(count):
		result.append_array(entry.parts[part])
	incoming.erase(peer)
	completed[peer] = serial
	return result


func prune(now: int) -> void:
	for peer in incoming.keys():
		if now - incoming[peer].born >= TTL_MS:
			completed[peer] = int(max(int(completed.get(peer, 0)), incoming[peer].serial))
			incoming.erase(peer)
			expired += 1
	for peer in outgoing.keys():
		var entry: Dictionary = outgoing[peer]
		if now - entry.active.born < TTL_MS:
			continue
		expired += 1
		if not entry.latest.empty() and now - entry.latest.born < TTL_MS:
			entry.active = entry.latest
			entry.latest = {}
		else:
			outgoing.erase(peer)


func stats() -> Dictionary:
	return {"queued_peers": outgoing.size(), "assemblies": incoming.size(), "sent_packets": sent_packets,
		"sent_bytes": sent_bytes, "superseded": superseded, "expired": expired}
