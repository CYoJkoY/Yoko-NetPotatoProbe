extends Reference

const PORT_LOW := 30000
const PORT_HIGH := 60000
const MAX_DATAGRAM := 1200
const DEFAULT_POLL_LIMIT := 32
const ATTEMPTS := 16

var socket: PacketPeerUDP
var port := 0
var bound := false
var error := ""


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
	error = "无法绑定本地 UDP 端口"
	return false


func close() -> void:
	if socket != null:
		socket.close()
	socket = null
	port = 0
	bound = false


func send(address: String, target_port: int, bytes: PoolByteArray) -> bool:
	if socket == null or bytes.empty() or bytes.size() > MAX_DATAGRAM:
		return false
	if socket.set_dest_address(address, target_port) != OK:
		return false
	return socket.put_packet(bytes) == OK


func poll(limit := DEFAULT_POLL_LIMIT) -> Array:
	var frames := []
	if socket == null:
		return frames
	for _index in range(min(limit, socket.get_available_packet_count())):
		var data := socket.get_packet()
		if data.empty() or data.size() > MAX_DATAGRAM:
			continue
		frames.append({"address": socket.get_packet_ip(), "port": socket.get_packet_port(), "data": data})
	return frames
