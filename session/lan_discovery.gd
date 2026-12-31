extends Reference

const RoomKey = preload("room_key.gd")
const Transport = preload("lan_transport.gd")
const PORT := 27463
const BROADCAST := "255.255.255.255"
const QUERY := "NPQ1"
const REPLY := "NPR1"
const RETRY_MS := 600
const ATTEMPTS := 4
const TIMEOUT_MS := RETRY_MS * ATTEMPTS + 600

var socket: PacketPeerUDP
var searching := false
var error := ""
var _nonce := ""
var _query := PoolByteArray()
var _expected := ""
var _deadline := 0
var _next := 0
var _remaining := 0
var _sent := false
var _loopback := false


func open(secret: String, guest: bool, now: int, loopback := false) -> bool:
	close()
	if not RoomKey.valid(secret):
		return false
	_loopback = loopback
	var udp := PacketPeerUDP.new()
	if udp.listen(0 if guest else PORT, "127.0.0.1" if loopback else "0.0.0.0", 8192) != OK:
		return false
	socket = udp
	searching = guest
	if guest:
		_nonce = RoomKey.generate()
		if not RoomKey.valid(_nonce):
			close()
			return false
		_query = proof(secret, QUERY, _nonce).to_ascii()
		_expected = proof(secret, REPLY, _nonce)
		_remaining = ATTEMPTS
		_sent = false
		_deadline = now + TIMEOUT_MS
		if not loopback:
			udp.set_broadcast_enabled(true)
		if udp.set_dest_address("127.0.0.1" if loopback else BROADCAST, PORT) != OK:
			close()
			return false
	return true


static func proof(secret: String, kind: String, nonce: String) -> String:
	return kind + nonce + RoomKey._tag(secret, "netpotato:discovery:" + kind + ":" + nonce)


func poll(secret: String, now: int) -> String:
	if socket == null:
		return ""
	if now < _next and (not searching or now < _deadline):
		return ""
	_next = now + 40
	for _index in range(min(8, socket.get_available_packet_count())):
		var packet := socket.get_packet()
		var address := socket.get_packet_ip().replace("::ffff:", "")
		var port := socket.get_packet_port()
		if packet.size() != 100 or not Transport.private_address(address) or (address == "127.0.0.1") != _loopback:
			continue
		var text := packet.get_string_from_ascii()
		if searching:
			if port == PORT and Crypto.new().constant_time_compare(_expected.to_ascii(), packet):
				return address
			continue
		var nonce := text.substr(4, 32)
		if not text.begins_with(QUERY) or not RoomKey.valid(nonce) or port <= 0:
			continue
		if Crypto.new().constant_time_compare(proof(secret, QUERY, nonce).to_ascii(), packet) and socket.set_dest_address(address, port) == OK:
			socket.put_packet(proof(secret, REPLY, nonce).to_ascii())
	if searching and now >= _deadline:
		error = "未找到局域网房主。请确认同一网络、口令及防火墙设置，或请房主另建 Steam 房间。" if _sent else "无法发送局域网请求，请检查网络和防火墙。"
	elif searching and _remaining > 0 and now >= _deadline - TIMEOUT_MS + (ATTEMPTS - _remaining) * RETRY_MS:
		_remaining -= 1
		if socket.put_packet(_query) == OK:
			_sent = true
	return ""


func close() -> void:
	if socket != null:
		socket.close()
		socket = null
	_nonce = ""
	_query = PoolByteArray()
	_expected = ""
	_next = 0
	searching = false
	error = ""
