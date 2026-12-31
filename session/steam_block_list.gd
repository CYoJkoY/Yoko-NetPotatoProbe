extends Reference

var folder := "user://Yoko-NetPotatoProbe"
var account := 0
var names := {}
var readable := false


func select_account(player_id: int) -> void:
	account = player_id
	names.clear()
	readable = false
	if account <= 0:
		return
	var file := File.new()
	if not file.file_exists(_path()):
		readable = true
		return
	if file.open(_path(), File.READ) != OK:
		return
	var parsed := JSON.parse(file.get_as_text())
	file.close()
	if parsed.error != OK or not parsed.result is Dictionary:
		return
	for key in parsed.result:
		if not key.is_valid_integer() or int(key) <= 0 or str(int(key)) != key or not parsed.result[key] is String:
			return
	names = parsed.result
	readable = true


func contains(peer_id: int) -> bool:
	return names.has(str(peer_id))


func change(peer_id: int, blocked: bool, nickname := "") -> bool:
	if not readable or peer_id <= 0 or peer_id == account:
		return false
	var updated := names.duplicate()
	if blocked:
		updated[str(peer_id)] = nickname.substr(0, 100)
	else:
		updated.erase(str(peer_id))
	var directory := Directory.new()
	if not directory.dir_exists(folder) and directory.make_dir_recursive(folder) != OK:
		return false
	var file := File.new()
	var pending := _path() + ".new"
	if file.open(pending, File.WRITE) != OK:
		return false
	file.store_string(JSON.print(updated))
	file.flush()
	var written := file.get_error() == OK
	file.close()
	if not written or directory.rename(pending, _path()) != OK:
		directory.remove(pending)
		return false
	names = updated
	return true


func _path() -> String:
	return folder.plus_file("blocked-%s.json" % account)
