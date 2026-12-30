extends Reference

const MARKER := 92
const VERSION := 1
const MAX_BYTES := 262144
const MAX_ROWS := 512
const PACKET := "netpotato_enemies_v8"


static func encode(message: Dictionary) -> PoolByteArray:
	var prefix: PoolByteArray = encode_prefix(message)
	if prefix.empty():
		return PoolByteArray()
	return append_bullets(prefix, message.bullets)


static func encode_prefix(message: Dictionary) -> PoolByteArray:
	if not _valid_header(message) or not message.get("rows") is Array or message.rows.size() > MAX_ROWS or not message.get("bullets") is Array or message.bullets.size() > MAX_ROWS:
		return PoolByteArray()
	var header: Dictionary = message.duplicate()
	header.erase("rows")
	header.erase("bullets")
	var header_bytes: PoolByteArray = JSON.print(header).to_utf8()
	if header_bytes.empty() or header_bytes.size() > 65535:
		return PoolByteArray()
	var stream := StreamPeerBuffer.new()
	stream.big_endian = false
	stream.put_u8(MARKER)
	stream.put_u8(VERSION)
	stream.put_u16(header_bytes.size())
	stream.put_data(header_bytes)
	stream.put_u16(message.rows.size())
	for row in message.rows:
		if row is int:
			if not _valid_integer(row, 1):
				return PoolByteArray()
			stream.put_u8(0)
			_put_unsigned(stream, row)
		elif row is Array and row.size() == 3 and _valid_integer(row[0], 1) and _valid_integer(row[1], -2000000) and _valid_integer(row[2], -2000000) and row[1] <= 2000000 and row[2] <= 2000000:
			stream.put_u8(1)
			_put_unsigned(stream, row[0])
			_put_signed(stream, row[1])
			_put_signed(stream, row[2])
		elif row is Array and row.size() == 8 and _valid_row(row):
			stream.put_u8(2)
			for value in row:
				_put_signed(stream, value)
		else:
			return PoolByteArray()
	stream.put_u16(0)
	var result: PoolByteArray = stream.data_array
	return result if result.size() <= MAX_BYTES else PoolByteArray()


static func append_bullets(prefix: PoolByteArray, bullets: Array) -> PoolByteArray:
	if prefix.size() < 8 or prefix.size() > MAX_BYTES - 2 or prefix[0] != MARKER or prefix[1] != VERSION or bullets.size() > MAX_ROWS:
		return PoolByteArray()
	var stream := StreamPeerBuffer.new()
	stream.big_endian = false
	for bullet in bullets:
		if not _valid_bullet(bullet):
			return PoolByteArray()
		_put_unsigned(stream, bullet[0])
		_put_signed(stream, bullet[1])
		_put_signed(stream, bullet[2])
	var result := PoolByteArray()
	result.append_array(prefix)
	result[result.size() - 2] = bullets.size() & 255
	result[result.size() - 1] = (bullets.size() >> 8) & 255
	result.append_array(stream.data_array)
	return result if result.size() <= MAX_BYTES else PoolByteArray()


static func decode(packet: PoolByteArray):
	if packet.size() < 8 or packet.size() > MAX_BYTES or packet[0] != MARKER or packet[1] != VERSION:
		return null
	var stream := StreamPeerBuffer.new()
	stream.big_endian = false
	stream.data_array = packet
	stream.seek(2)
	var header_size: int = stream.get_u16()
	if header_size == 0 or header_size > stream.get_available_bytes() - 2:
		return null
	var header_result = JSON.parse(stream.get_data(header_size)[1].get_string_from_utf8())
	if header_result.error != OK or not header_result.result is Dictionary:
		return null
	var message: Dictionary = header_result.result
	if not _valid_header(message) or message.has("rows") or message.has("bullets") or stream.get_available_bytes() < 2:
		return null
	var count: int = stream.get_u16()
	if count > MAX_ROWS:
		return null
	var rows := []
	for _index in range(count):
		if stream.get_available_bytes() < 1:
			return null
		var kind: int = stream.get_u8()
		if kind == 0:
			var identity = _get_unsigned(stream)
			if identity == null or not _valid_integer(identity, 1):
				return null
			rows.append(identity)
		elif kind == 1:
			var delta_id = _get_unsigned(stream)
			var delta_x = _get_signed(stream)
			var delta_y = _get_signed(stream)
			if delta_id == null or delta_x == null or delta_y == null:
				return null
			if not _valid_integer(delta_id, 1) or abs(delta_x) > 2000000 or abs(delta_y) > 2000000:
				return null
			rows.append([delta_id, delta_x, delta_y])
		elif kind == 2:
			var row := []
			for _field in range(8):
				var value = _get_signed(stream)
				if value == null:
					return null
				row.append(value)
			if not _valid_row(row):
				return null
			rows.append(row)
		else:
			return null
	if stream.get_available_bytes() < 2:
		return null
	var bullet_count: int = stream.get_u16()
	if bullet_count > MAX_ROWS:
		return null
	var bullets := []
	for _index in range(bullet_count):
		var identity = _get_unsigned(stream)
		var horizontal = _get_signed(stream)
		var vertical = _get_signed(stream)
		if identity == null or horizontal == null or vertical == null:
			return null
		var bullet := [identity, horizontal, vertical]
		if not _valid_bullet(bullet):
			return null
		bullets.append(bullet)
	if stream.get_available_bytes() != 0:
		return null
	message.rows = rows
	message.bullets = bullets
	return message


static func _valid_header(message: Dictionary) -> bool:
	if message.get("type") != PACKET or not _valid_integer(message.get("anchor"), 0):
		return false
	for field in ["contacts", "drops", "consumables"]:
		if not message.get(field) is Array or not message[field].empty():
			return false
	return true


static func _valid_bullet(row) -> bool:
	return row is Array and row.size() == 3 and _valid_integer(row[0], 1) and _valid_integer(row[1], -1000000) and _valid_integer(row[2], -1000000) and abs(row[1]) <= 1000000 and abs(row[2]) <= 1000000


static func _valid_row(row: Array) -> bool:
	for index in range(row.size()):
		if not _valid_integer(row[index], -1000000 if index in [2, 3] else 0):
			return false
	return row[1] > 0 and abs(row[2]) <= 1000000 and abs(row[3]) <= 1000000


static func _valid_integer(value, minimum: int) -> bool:
	return typeof(value) in [TYPE_INT, TYPE_REAL] and not is_nan(value) and not is_inf(value) and value >= minimum and value <= 2147483647 and int(value) == value


static func _put_unsigned(stream: StreamPeerBuffer, value: int) -> void:
	while value >= 128:
		stream.put_u8((value & 127) | 128)
		value >>= 7
	stream.put_u8(value)


static func _put_signed(stream: StreamPeerBuffer, value: int) -> void:
	_put_unsigned(stream, (value << 1) ^ (value >> 31))


static func _get_unsigned(stream: StreamPeerBuffer):
	var value := 0
	for index in range(5):
		if stream.get_available_bytes() == 0:
			return null
		var byte: int = stream.get_u8()
		if index == 4 and byte > 15:
			return null
		value |= (byte & 127) << (index * 7)
		if byte < 128:
			if index > 0 and byte == 0:
				return null
			return value
	return null


static func _get_signed(stream: StreamPeerBuffer):
	var value = _get_unsigned(stream)
	return null if value == null else (value >> 1) ^ -(value & 1)
