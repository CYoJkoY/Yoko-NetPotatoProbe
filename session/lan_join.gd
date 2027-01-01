extends Reference

const Transport = preload("lan_transport.gd")
const ATTEMPT_MS := 1800
const TIMEOUT_MS := 18000
const MAX_ADDRESSES := 8

var active := false
var error := ""
var _addresses := []
var _attempted := []
var _connection: Reference
var _deadline := 0
var _attempt_deadline := 0
var _player := 0
var _secret := ""
var _manifest := {}


func open(addresses: Array, player: int, secret: String, manifest: Dictionary, now: int) -> void:
	close()
	active = true
	_player = player
	_secret = secret
	_manifest = manifest
	_deadline = now + TIMEOUT_MS
	error = ""
	for address in addresses:
		add_address(address)


func add_address(address: String) -> void:
	if Transport.private_address(address) and not address in _addresses and not address in _attempted and _addresses.size() + _attempted.size() < MAX_ADDRESSES:
		_addresses.append(address)


func poll(now: int) -> Reference:
	if not active:
		return null
	if _connection != null:
		_connection.poll(now)
		if _connection.local_id in _connection.members:
			var connected: Reference = _connection
			_connection = null
			close()
			return connected
		if now >= _attempt_deadline or not _connection.error.empty():
			_connection.close()
			_connection = null
	if now >= _deadline:
		close()
		error = "无法连接局域网房主。请确认处于同一网络，允许游戏通过防火墙，并关闭路由器的访客/无线隔离后重试。"
		return null
	if _connection == null and not _addresses.empty():
		var address: String = _addresses.pop_front()
		_attempted.append(address)
		_connection = Transport.new()
		if not _connection.open(address, _player, _secret, _manifest):
			_connection = null
		_attempt_deadline = now + ATTEMPT_MS
	return null


func close() -> void:
	if _connection != null:
		_connection.close()
	_connection = null
	active = false
	_addresses.clear()
	_attempted.clear()
	_secret = ""
	_manifest = {}
