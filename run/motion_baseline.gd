extends Reference

const Store = preload("checkpoint_store.gd")

var sequence := -1
var _rows := {}
var _birth := 0
var _horizontal := 0


func _init(birth: int, horizontal: int) -> void:
	_birth = birth
	_horizontal = horizontal


func remember(stamp: int, rows: Array) -> void:
	sequence = stamp
	_rows.clear()
	for row in rows:
		_rows[int(row[_birth])] = row.duplicate()


func encode(rows: Array) -> Array:
	var result := []
	for row in rows:
		var identity := int(row[_birth])
		var previous = _rows.get(identity)
		if previous == null:
			result.append(row)
			continue
		var motion := true
		for index in range(row.size()):
			if index != _horizontal and index != _horizontal + 1 and row[index] != previous[index]:
				motion = false
				break
		if not motion:
			result.append(row)
		elif row[_horizontal] == previous[_horizontal] and row[_horizontal + 1] == previous[_horizontal + 1]:
			result.append(identity)
		else:
			result.append([identity, row[_horizontal], row[_horizontal + 1]])
	return result


func expand(stamp, rows, limit: int):
	if sequence < 0 or not Store.valid_number(stamp, 0) or stamp != sequence or not rows is Array or rows.size() > limit:
		return null
	var result := []
	for entry in rows:
		if entry is Array and entry.size() != 3:
			result.append(entry)
			continue
		var identity = entry[0] if entry is Array else entry
		if not Store.valid_number(identity, 1) or not _rows.has(int(identity)):
			return null
		var row: Array = _rows[int(identity)].duplicate()
		if entry is Array:
			row[_horizontal] = entry[1]
			row[_horizontal + 1] = entry[2]
		result.append(row)
	return result
