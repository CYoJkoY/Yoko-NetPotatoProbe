extends Reference

const PORT_LOW := 30000
const PORT_HIGH := 60000
const MAX_DATAGRAM := 1200
const DEFAULT_POLL_LIMIT := 32
const ATTEMPTS := 16
const ReceiveBudget = preload("../receive_budget.gd")

var socket: PacketPeerUDP
var port := 0
var bound := false
var error := ""
var _receive_budget := ReceiveBudget.new(DEFAULT_POLL_LIMIT)
var _frame_buffer := []
var _frame_count := 0


func open() -> bool:
	close()
	var crypto := Crypto.new()
	for _attempt in range(ATTEMPTS):
		var bytes: PoolByteArray = crypto.generate_random_bytes(2)
		if bytes.size() != 2:
			break
		var candidate := PORT_LOW + ((bytes[0] << 8) | bytes[1]) % (PORT_HIGH - PORT_LOW)
		var udp := PacketPeerUDP.new()
		if udp.listen(candidate, "0.0.0.0") == OK:
			socket = udp
			port = candidate
			bound = true
			error = ""
			return true
		udp.close()
	error = "NETP_ERR_UDP_BIND"
	return false


func close() -> void:
	if socket != null:
		socket.close()
	socket = null
	port = 0
	bound = false
	_frame_count = 0
	_frame_buffer.clear()


func send(address: String, target_port: int, bytes: PoolByteArray) -> bool:
	if socket == null or bytes.empty() or bytes.size() > MAX_DATAGRAM:
		return false
	if socket.set_dest_address(address, target_port) != OK:
		return false
	return socket.put_packet(bytes) == OK


func poll(limit := DEFAULT_POLL_LIMIT) -> Array:
	var frames := []
	var count: int = poll_into(limit)
	for index in range(count):
		frames.append(_frame_buffer[index].duplicate())
	return frames


func poll_into(limit := DEFAULT_POLL_LIMIT) -> int:
	_frame_count = 0
	if socket == null:
		return 0
	_receive_budget.begin()
	var remaining := min(min(limit, DEFAULT_POLL_LIMIT), socket.get_available_packet_count())
	while remaining > 0 and _receive_budget.allows():
		remaining -= 1
		var data := socket.get_packet()
		_receive_budget.record(data.size())
		if data.empty() or data.size() > MAX_DATAGRAM:
			continue
		_store_frame(socket.get_packet_ip(), socket.get_packet_port(), data)
	_receive_budget.finish(socket.get_available_packet_count() > 0)
	return _frame_count


func frame_at(index: int) -> Dictionary:
	if index < 0 or index >= _frame_count:
		return {}
	return _frame_buffer[index]


func _store_frame(address: String, source_port: int, data: PoolByteArray) -> void:
	if _frame_count >= DEFAULT_POLL_LIMIT:
		return
	if _frame_count == _frame_buffer.size():
		_frame_buffer.append({"address": address, "port": source_port, "data": data})
	else:
		var frame: Dictionary = _frame_buffer[_frame_count]
		frame.address = address
		frame.port = source_port
		frame.data = data
	_frame_count += 1
