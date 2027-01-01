extends Reference

const MAGIC := 0x2112A442
const DEFAULT_SERVERS := [["stun.l.google.com", 19302], ["stun1.l.google.com", 19302], ["stun.cloudflare.com", 3478]]
const TIMEOUT_MS := 2000
const MAX_ENDPOINTS := 4

var endpoints := []
var symmetric := false
var error := ""
var done := false
var _socket: PacketPeerUDP
var _queries := {}
var _resolve := {}
var _servers := []
var _started_at := 0


func close() -> void:
	for queue_id in _resolve:
		IP.erase_resolve_item(queue_id)
	_resolve.clear()
	_queries.clear()
	_socket = null
	done = true


func begin(socket: PacketPeerUDP, now: int, servers := []) -> void:
	close()
	_socket = socket
	_started_at = now
	done = false
	endpoints = []
	symmetric = false
	error = ""
	_queries.clear()
	_resolve.clear()
	_servers = []
	var list: Array = servers if not servers.empty() else DEFAULT_SERVERS
	for server in list:
		if _servers.size() >= MAX_ENDPOINTS:
			break
		if not server is Array or server.size() != 2 or not server[0] is String:
			continue
		if not (typeof(server[1]) in [TYPE_INT, TYPE_REAL]):
			continue
		var host: String = server[0]
		var port := int(server[1])
		if host.empty() or port <= 0 or port > 65535:
			continue
		_servers.append([host, port])
	if _servers.empty():
		done = true
		error = "NETP_ERR_STUN_CONFIG"
		return
	for server in _servers:
		var queue_id: int = IP.resolve_hostname_queue_item(server[0], IP.TYPE_IPV4)
		if queue_id >= 0:
			_resolve[queue_id] = server
	if _resolve.empty():
		done = true
		error = "NETP_ERR_STUN_DNS"


func poll(now: int) -> bool:
	if done:
		return true
	for queue_id in _resolve.keys():
		var status: int = IP.get_resolve_item_status(queue_id)
		if status == IP.RESOLVER_STATUS_DONE:
			var server: Array = _resolve[queue_id]
			_resolve.erase(queue_id)
			var address: String = IP.get_resolve_item_address(queue_id)
			IP.erase_resolve_item(queue_id)
			if not address.empty():
				_send(address, int(server[1]), now)
		elif status != IP.RESOLVER_STATUS_WAITING:
			IP.erase_resolve_item(queue_id)
			_resolve.erase(queue_id)
	if _resolve.empty() and _queries.empty():
		done = true
		if endpoints.empty():
			error = "NETP_ERR_STUN_ADDRESS"
		return true
	if now - _started_at >= TIMEOUT_MS:
		close()
		if endpoints.empty():
			error = "NETP_ERR_STUN_TIMEOUT"
	return done


func receive(bytes: PoolByteArray, address: String, port: int) -> void:
	for key in _queries.keys():
		var query: Dictionary = _queries[key]
		if query.address != address or query.port != port:
			continue
		var parsed := parse_response(bytes, query.id)
		if parsed.empty():
			continue
		_queries.erase(key)
		var endpoint := {"address": parsed.address, "port": int(parsed.port)}
		for known in endpoints:
			if known.address == endpoint.address and known.port == endpoint.port:
				return
		if endpoints.size() < MAX_ENDPOINTS:
			endpoints.append(endpoint)
		_refresh_symmetry()
		return


func _refresh_symmetry() -> void:
	for first in endpoints:
		for second in endpoints:
			if first.address == second.address and first.port != second.port:
				symmetric = true
				return


func _send(address: String, port: int, now: int) -> void:
	if _socket == null:
		return
	var id: PoolByteArray = Crypto.new().generate_random_bytes(12)
	if id.size() != 12:
		return
	if _socket.set_dest_address(address, port) != OK:
		return
	if _socket.put_packet(binding_request(id)) != OK:
		return
	_queries["%s:%d" % [address, port]] = {"id": id, "at": now, "address": address, "port": port}


static func looks_like_response(bytes: PoolByteArray) -> bool:
	if bytes.size() < 20 or bytes[0] != 0x01 or bytes[1] != 0x01:
		return false
	return ((bytes[4] << 24) | (bytes[5] << 16) | (bytes[6] << 8) | bytes[7]) == MAGIC


static func binding_request(id: PoolByteArray) -> PoolByteArray:
	var bytes := PoolByteArray()
	if id.size() != 12:
		return bytes
	bytes.resize(20)
	bytes[0] = 0x00
	bytes[1] = 0x01
	bytes[2] = 0x00
	bytes[3] = 0x00
	for index in range(4):
		bytes[4 + index] = (MAGIC >> (24 - 8 * index)) & 0xFF
	for index in range(12):
		bytes[8 + index] = id[index]
	return bytes


static func parse_response(bytes: PoolByteArray, id: PoolByteArray) -> Dictionary:
	if bytes.size() < 20 or id.size() != 12:
		return {}
	if not looks_like_response(bytes):
		return {}
	var length := (bytes[2] << 8) | bytes[3]
	if bytes.size() != 20 + length or length % 4 != 0:
		return {}
	for index in range(12):
		if bytes[8 + index] != id[index]:
			return {}
	var offset := 20
	var end := 20 + length
	while offset + 4 <= end:
		var type := (bytes[offset] << 8) | bytes[offset + 1]
		var size := (bytes[offset + 2] << 8) | bytes[offset + 3]
		offset += 4
		if offset + size > end:
			return {}
		if size == 8 and bytes[offset + 1] == 0x01:
			if type == 0x0020:
				var port := ((bytes[offset + 2] << 8) | bytes[offset + 3]) ^ 0x2112
				var octets := []
				for index in range(4):
					octets.append(bytes[offset + 4 + index] ^ ((MAGIC >> (24 - 8 * index)) & 0xFF))
				return {"address": "%d.%d.%d.%d" % octets, "port": port}
			if type == 0x0001:
				return {"address": "%d.%d.%d.%d" % [bytes[offset + 4], bytes[offset + 5], bytes[offset + 6], bytes[offset + 7]],
					"port": (bytes[offset + 2] << 8) | bytes[offset + 3]}
		offset += size + ((4 - size % 4) % 4)
	return {}
