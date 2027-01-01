extends "live_wave_tests.gd"

const Recovery = preload("../run/practice_recovery.gd")
const FOLDER_ARG := "--netpotato-practice-dir="

var folder := ""
var reading := false


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func netp_run_tests() -> void:
	create_timer(30.0).connect("timeout", self, "quit", [1])
	var scene := Node.new()
	get_root().add_child(scene)
	set_current_scene(scene)
	yield(self, "idle_frame")
	assert(not Engine.has_singleton("Steam"))
	for argument in OS.get_cmdline_args():
		if argument.begins_with(FOLDER_ARG):
			var name: String = argument.substr(FOLDER_ARG.length())
			assert(name.begins_with(".tmp_") and name.ends_with("-practice") and name.is_valid_filename())
			folder = "res://" + name
		elif argument == "--netpotato-read-practice":
			reading = true
	if not folder.empty():
		assert(Directory.new().dir_exists(folder) == reading)
	for count in [2, 8]:
		if folder.empty():
			var peers := []
			for index in range(1, count):
				peers.append(FIRST + index)
			var preview := Recovery.new()
			assert(preview.configure(FIRST, peers, SessionTests.new().sample_manifest(), "res://"))
			print("NetPotatoProbe: practice context ", count, " ", preview.disk.context_id())
			continue
		netp_test_recovery(count)
		for member in members.duplicate():
			netp_drop(member)
	if not folder.empty():
		assert(completed == 2)
		print("NetPotatoProbe: simulated practice ", "restart passed" if reading else "disk writes passed")
	quit(0)


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_new_room(count: int, creator: int) -> void:
	for member in members.duplicate():
		netp_drop(member)
	metadata = {}
	owner = creator
	netp_add(creator)
	for index in range(count):
		if FIRST + index != creator:
			netp_add(FIRST + index)
	for client in clients.values():
		client.practice_folder = folder
	assert(not clients[owner].resume_practice(now))
	netp_pump(8)


func netp_test_receipts(coordinator: Node, count: int) -> bool:
	for _step in range(30):
		netp_pump(1)
		if coordinator.recovery != null and not coordinator.recovery._pending.empty():
			break
	var recovery: Reference = coordinator.recovery
	assert(JSON.parse(recovery.notice).result[0] == "NETP_SAVED_LOCAL")
	var pending: Dictionary = recovery._pending.duplicate(true)
	var last := FIRST + count - 1
	var guest: Node = clients[last]
	var incoming: Array = guest.steam.incoming
	var withheld := {}
	var write := {}
	for packet in incoming.duplicate():
		var payload := netp_decode(packet)
		if payload.type == Live.PACKET and payload.kind == "state":
			withheld = packet
			incoming.erase(packet)
		elif payload.type == Recovery.PACKET and payload.body.type == "write":
			write = payload.body
	assert(not withheld.empty() and not write.empty())
	assert(write.frame.tick == netp_decode(withheld).frame.tick and write.frame.tick > guest.live.frame.tick)
	var damaged: Dictionary = write.frame.duplicate(true)
	damaged.tick += 1
	assert(guest.recovery.disk.write_frame(write.sequence, write.base, write.run, damaged, write.id).empty())
	assert(not guest.recovery.disk.has_local_files())
	netp_pump(1)
	assert(guest.live.frame.tick < write.frame.tick and guest.recovery._saved_tick == write.frame.tick)
	assert(guest.recovery.disk.load_local(pending.id).frame.tick == write.frame.tick)
	var queue: Array = coordinator.steam.incoming
	var delayed := []
	for packet in queue.duplicate():
		if packet.remote_steam_id == last and packet.data.get_string_from_utf8().find('"type":"saved"') >= 0:
			delayed.append(packet)
			queue.erase(packet)
	assert(delayed.size() == 1)
	netp_pump(2)
	assert(guest.live.frame.tick > write.frame.tick)
	var latest: int = guest.live.frame.tick
	incoming.append(withheld)
	netp_pump(1)
	assert(guest.live.frame.tick >= latest)
	assert(recovery._pending.waiting == [last])
	var receipt: Dictionary = recovery._receipt("saved", pending.request, pending.id, pending.epoch)
	if count > 2:
		recovery.receive(coordinator, FIRST + 1, receipt, now)
	var stale: Dictionary = receipt.duplicate(true)
	stale.epoch -= 1
	recovery.receive(coordinator, last, stale, now)
	stale = receipt.duplicate(true)
	stale.body.request = "unrelated".sha256_text()
	recovery.receive(coordinator, last, stale, now)
	stale = receipt.duplicate(true)
	stale.body.id = "other slot".sha256_text()
	recovery.receive(coordinator, last, stale, now)
	recovery.receive(coordinator, last, receipt, pending.deadline)
	assert(recovery._pending.waiting == [last])
	for client in clients.values():
		assert(JSON.parse(client.recovery.notice).result[0] == "NETP_SAVED_LOCAL")
	queue.append(delayed[0])
	netp_pump(2)
	for client in clients.values():
		assert(JSON.parse(client.recovery.notice).result[0] == "NETP_SAVED_ALL")
		assert(not client.recovery.disk.load_local(pending.id).empty())
	print("NetPotatoProbe: lost and late frame, corrupt write and delayed receipts checked, seats=", count)
	return true


func netp_test_recovery(count: int) -> void:
	var other := FIRST + 1
	netp_new_room(count, other if reading else FIRST)
	var coordinator: Node = clients[owner]
	assert(not clients[members.back()].resume_practice(now))
	if not reading:
		assert(coordinator.resume_practice(now))
		netp_pump(6)
		assert(not coordinator.is_resuming() and coordinator.live == null)
		assert(coordinator.start_practice())
		assert(netp_test_receipts(coordinator, count))
		clients[other].live.movement = Vector2.LEFT
		netp_pump(85)
		for client in clients.values():
			assert(JSON.parse(client.recovery.notice).result[0] == "NETP_SAVED_ALL")
			var entries: Array = client.recovery.disk.candidates()
			assert(entries.size() == 2 and entries[0].sequence == 1 and entries[1].sequence == 2)
			assert(client.recovery.disk.load_local(entries[1].id).frame.tick > 60)
		print("NetPotatoProbe: saved two generations, seats=", count)
		completed += 1
		return
	assert(coordinator.resume_practice(now))
	assert(not coordinator.start_practice())
	var disk: Reference = coordinator.recovery.disk
	var entries: Array = disk.candidates()
	assert(entries.size() == 2)
	var expected: Dictionary = disk.load_local(entries[1 if count == 2 else 0].id)
	assert(not expected.empty())
	if count == 2:
		netp_add(FIRST + 2)
		netp_pump(8)
		assert(not coordinator.is_resuming() and coordinator.live == null)
		assert(JSON.print(disk.candidates()) == JSON.print(entries))
		netp_drop(FIRST + 2)
		netp_pump(8)
		assert(coordinator.resume_practice(now))
	else:
		netp_drop(FIRST + 7)
		netp_pump(8)
		assert(not coordinator.is_resuming() and coordinator.live == null)
		netp_add(FIRST + 7)
		clients[FIRST + 7].practice_folder = folder
		netp_pump(8)
		assert(coordinator.resume_practice(now))
	var incompatible := Recovery.new()
	var changed: Dictionary = SessionTests.new().sample_manifest()
	changed.mods[0].content = "changed".sha256_text()
	assert(incompatible.configure(owner, coordinator.compatible_peers(), changed, folder))
	assert(incompatible.disk.candidates().empty())
	if count == 8:
		assert(clients[FIRST]._prepare_recovery())
		var file := File.new()
		assert(file.open(clients[FIRST].recovery.disk._path(1), File.WRITE) == OK)
		file.store_string("incomplete")
		file.close()
	netp_pump(3, owner)
	now += 11000
	netp_pump(2)
	assert(not coordinator.is_resuming() and coordinator.live == null)
	assert(coordinator.resume_practice(now))
	netp_pump(3)
	assert(coordinator.live != null and coordinator.live.run_id == expected.run)
	assert(JSON.print(coordinator.live.frame, "", true) == JSON.print(expected.frame, "", true))
	netp_pump(22)
	for client in clients.values():
		assert(client.live.phase == "running" and client.live.frame.tick > expected.frame.tick)
	netp_drop(other)
	owner = FIRST
	netp_pump(16)
	assert(clients[FIRST].live.epoch == 2 and clients[FIRST].live.frame.tick > expected.frame.tick)
	netp_add(other)
	clients[other].practice_folder = folder
	netp_pump(45)
	assert(owner == other and clients[FIRST].live.host == str(FIRST))
	for client in clients.values():
		var saved: Array = client.recovery.disk.candidates()
		assert(saved.size() == 2 and max(saved[0].sequence, saved[1].sequence) >= 3)
		assert(JSON.parse(client.recovery.notice).result[0] == "NETP_SAVED_ALL")
	netp_pump(450)
	assert(clients[FIRST].live.phase == "finished")
	netp_new_room(count, FIRST)
	assert(clients[FIRST].resume_practice(now))
	netp_pump(10)
	assert(not clients[FIRST].is_resuming() and clients[FIRST].live == null)
	print("NetPotatoProbe: restart, migration, finish rejection seats=", count, " restored tick=", expected.frame.tick)
	completed += 1
