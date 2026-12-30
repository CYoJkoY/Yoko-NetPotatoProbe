extends Reference

const FLAG := "--netpotato-managed-battle"
const EXECUTABLE := "NetPotato.Battle.exe"
const BUNDLED_SHA256 := ""
const BUNDLED_PATH := "res://mods-unpacked/Yoko-NetPotatoProbe/worker/NetPotato.Battle.exe"
const CACHE := "user://NetPotatoProbe/worker"
const DISABLE := "--netpotato-no-worker"
const DIGEST_ARG := "--netpotato-worker-sha256="
const ZIP_ARG := "--netpotato-zip="
const LIMIT := 262144
const MARKER := 90
const RESPONSE_MS := 50
const MIN_BYTES := 320
const MIN_SAVING_BYTES := 64
const RETRY_MS := 1000
const LATENCY_BUDGET_US := 20000
const LOOPBACK := "127.0.0.1"

var ready := false
var failed := false
var compressed := 0
var submitted := 0
var bypassed := 0
var _listener := TCP_Server.new()
var _socket: StreamPeerTCP
var _token := ""
var _deadline := 0
var _original := PoolByteArray()
var _incoming := PoolByteArray()
var _submitted_us := 0
var _discard_pending := false
var _cooldowns := {}
var _saved_bytes := 0
var _superseded := 0
var _last_ipc_us := 0
var _max_ipc_us := 0


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func unpack(packet: PoolByteArray) -> PoolByteArray:
	if packet.empty() or packet[0] != MARKER:
		return packet
	if packet.size() < 22 or packet.size() > LIMIT or packet[4] != 31 or packet[5] != 139:
		return PoolByteArray()
	var length := packet[1] | (packet[2] << 8) | (packet[3] << 16)
	if length > LIMIT or length <= packet.size():
		return PoolByteArray()
	var raw := packet.subarray(4, packet.size() - 1).decompress(length, File.COMPRESSION_GZIP)
	return raw if raw.size() == length else PoolByteArray()


static func requested() -> bool:
	var args := OS.get_cmdline_args()
	return OS.get_name() == "Windows" and not args.has(DISABLE) and (BUNDLED_SHA256.length() == 64 or args.has(FLAG))


static func stage_worker(source: String, digest: String, folder: String) -> String:
	var file := File.new()
	if digest.length() != 64 or not file.file_exists(source) or file.get_sha256(source) != digest:
		return ""
	var directory := Directory.new()
	if not directory.dir_exists(folder) and directory.make_dir_recursive(folder) != OK:
		return ""
	var path := folder.plus_file(digest + ".exe")
	if not file.file_exists(path):
		if file.open(source, File.READ) != OK:
			return ""
		var length := file.get_len()
		if length <= 0 or length > 1048576:
			file.close()
			return ""
		var data := file.get_buffer(length)
		file.close()
		if data.size() != length or file.open(path, File.WRITE) != OK:
			return ""
		file.store_buffer(data)
		file.close()
		if file.get_sha256(path) != digest:
			directory.remove(path)
			return ""
	return ProjectSettings.globalize_path(path) if file.get_sha256(path) == digest else ""


func start() -> void:
	if not requested():
		_fallback()
		return
	var folder := OS.get_user_data_dir().plus_file("Yoko-NetPotatoProbe")
	var digest := ""
	for argument in OS.get_cmdline_args():
		if argument.begins_with(DIGEST_ARG):
			digest = argument.substr(DIGEST_ARG.length()).to_lower()
		elif argument.begins_with(ZIP_ARG):
			folder = argument.substr(ZIP_ARG.length()).get_base_dir()
	if OS.has_feature("editor"):
		folder = ProjectSettings.globalize_path("res://mods-unpacked/Yoko-NetPotatoProbe/dist")
	var path := folder.plus_file(EXECUTABLE)
	if not BUNDLED_SHA256.empty():
		digest = BUNDLED_SHA256
		path = stage_worker(BUNDLED_PATH, digest, CACHE)
	if not path.is_abs_path() or not File.new().file_exists(path):
		_fallback()
		return
	if digest.length() != 64 or File.new().get_sha256(path) != digest:
		_fallback()
		return
	_token = Crypto.new().generate_random_bytes(16).hex_encode()
	if _token.length() != 32:
		_fallback()
		return
	var port := 49152 + (int(_token.hash()) & 16383)
	if _listener.listen(port, LOOPBACK) != OK or OS.execute(path, [str(port), _token], false) <= 0:
		_fallback()
		return
	_deadline = OS.get_ticks_msec() + 3000


func close() -> void:
	_listener.stop()
	if _socket != null:
		_socket.disconnect_from_host()
		_socket = null
	ready = false
	_token = ""
	_original = PoolByteArray()
	_incoming = PoolByteArray()
	_deadline = 0
	_discard_pending = false


func _fallback() -> PoolByteArray:
	var raw := PoolByteArray() if _discard_pending else _original
	close()
	failed = true
	print("NetPotatoProbe: managed battle unavailable; using original packets")
	return raw


func submit(raw: PoolByteArray) -> bool:
	if raw.size() < MIN_BYTES:
		bypassed += 1
		return false
	if OS.get_ticks_msec() < _cooldowns.get(_bucket(raw.size()), 0):
		bypassed += 1
		return false
	if not ready or not _original.empty() or raw.empty() or raw.size() > LIMIT:
		return false
	var frame := StreamPeerBuffer.new()
	frame.put_u32(raw.size())
	frame.put_data(raw)
	var sent := _socket.put_partial_data(frame.data_array)
	if sent[0] != OK or sent[1] != raw.size() + 4:
		_fallback()
		return false
	_original = raw
	_submitted_us = OS.get_ticks_usec()
	_discard_pending = false
	submitted += 1
	_deadline = OS.get_ticks_msec() + RESPONSE_MS
	return true


func poll(flush: bool = false) -> PoolByteArray:
	if failed or _deadline == 0:
		return PoolByteArray()
	if flush and ready and not _original.empty():
		_discard_pending = true
	if OS.get_ticks_msec() >= _deadline:
		return _fallback()
	if _socket == null:
		if not _listener.is_connection_available():
			return PoolByteArray()
		_socket = _listener.take_connection()
		_listener.stop()
		_socket.set_no_delay(true)
	if _socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return _fallback()
	var available := _socket.get_available_bytes()
	if available <= 0:
		return PoolByteArray()
	var limit := _original.size() if ready else 32
	if _incoming.size() + available > limit:
		return _fallback()
	var result := _socket.get_partial_data(available)
	if result[0] != OK:
		return _fallback()
	_incoming.append_array(result[1])
	if not ready:
		if _incoming.size() == 32:
			if _incoming.get_string_from_ascii() != _token:
				return _fallback()
			_token = ""
			_incoming = PoolByteArray()
			ready = true
			_deadline = 0
			print("NetPotatoProbe: managed battle connected")
		return PoolByteArray()
	if _incoming.size() < 4:
		return PoolByteArray()
	var size := _incoming[0] | (_incoming[1] << 8) | (_incoming[2] << 16) | (_incoming[3] << 24)
	if size + 4 > _original.size() or _incoming.size() > size + 4:
		return _fallback()
	if _incoming.size() < size + 4:
		return PoolByteArray()
	return _complete_response(size)


func _complete_response(size: int) -> PoolByteArray:
	_last_ipc_us = OS.get_ticks_usec() - _submitted_us
	_max_ipc_us = int(max(_max_ipc_us, _last_ipc_us))
	var packet := _original
	var useful := size > 0 and _original.size() - size - 4 >= max(MIN_SAVING_BYTES, int(_original.size() / 10))
	if not useful or _last_ipc_us > LATENCY_BUDGET_US:
		_cooldowns[_bucket(_original.size())] = OS.get_ticks_msec() + RETRY_MS
	if useful:
		packet = _incoming
		packet[0] = MARKER
		packet[1] = _original.size() & 255
		packet[2] = (_original.size() >> 8) & 255
		packet[3] = _original.size() >> 16
		compressed += 1
		if not _discard_pending:
			_saved_bytes += _original.size() - packet.size()
	if _discard_pending:
		packet = PoolByteArray()
		_superseded += 1
	_discard_pending = false
	_original = PoolByteArray()
	_incoming = PoolByteArray()
	_deadline = 0
	return packet


func _bucket(size: int) -> int:
	return 0 if size <= 1024 else (1 if size <= 16384 else 2)


func stats() -> Dictionary:
	return {"ready": ready, "failed": failed, "submitted": submitted, "compressed": compressed,
		"bypassed": bypassed, "superseded": _superseded, "saved_bytes": _saved_bytes,
		"last_ipc_us": _last_ipc_us, "max_ipc_us": _max_ipc_us}
