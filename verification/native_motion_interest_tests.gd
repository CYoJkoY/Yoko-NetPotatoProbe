extends SceneTree

const Interest = preload("../run/native_motion_interest.gd")

class LegacyInterest:
	extends Reference
	var previous := {}
	var margins := {}
	var sampled_at := -1
	var considered := 0
	var omitted := 0

	func observe(bullets: Array, now: int) -> void:
		var points := {}
		margins.clear()
		for row in bullets:
			var point := Vector2(row[1], row[2])
			points[int(row[0])] = point
			if sampled_at >= 0 and now > sampled_at and previous.has(int(row[0])):
				margins[int(row[0])] = point.distance_to(previous[int(row[0])]) * 350.0 / float(now - sampled_at)
		previous = points
		sampled_at = now

	func for_recipient(message: Dictionary, pose: Dictionary, now: int) -> Dictionary:
		if pose.empty() or not pose.get("position") is Vector2 or not pose.get("seen") is int or now < pose.seen or now - pose.seen > 250 or not message.has("anchor"):
			return message
		var rows := []
		for row in message.bullets:
			considered += 1
			var has_margin: bool = margins.has(int(row[0]))
			var limit: float = 1600.0 + float(margins.get(int(row[0]), 0.0))
			if not has_margin or Vector2(row[1], row[2]).distance_to(pose.position) <= limit:
				rows.append(row)
			else:
				omitted += 1
		if rows.size() == message.bullets.size():
			return message
		var result: Dictionary = message.duplicate()
		result.bullets = rows
		return result


func _init() -> void:
	call_deferred("run_tests")


func run_tests() -> void:
	get_root().get_node("CursorManager").set_process(false)
	if not _equivalence():
		return
	print("NetPotatoProbe: PASS native bullet interest exact legacy equivalence, boundaries, lifecycle, counters and immutable event rows")
	for count in [128, 512, 1024]:
		for peers in [1, 7]:
			_benchmark(count, peers)
	quit()


func _message(bullets: Array) -> Dictionary:
	return {"anchor": 1, "bullets": bullets, "rows": [[4, 120, 240]], "contacts": [[2, 3]], "drops": [[5, 6]], "consumables": [[7, 8]]}


func _bullets(count: int, frame: int) -> Array:
	var result := []
	for index in range(count):
		result.append([index + 1, (index % 32) * 500 - 8000 + (index % 5) * 10 * frame, int(index / 32) * 300 - 2400 + (index % 7) * 5 * frame])
	return result


func _poses(peers: int, now: int) -> Array:
	var result := []
	for peer in range(peers):
		result.append({"position": Vector2(peer * 350 - 1000, peer * 200 - 600), "seen": now})
	return result


func _compare(interest: Reference, legacy: Reference, message: Dictionary, pose: Dictionary, now: int, label: String) -> bool:
	var before: Dictionary = message.duplicate(true)
	var actual: Dictionary = interest.for_recipient(message, pose, now)
	var expected: Dictionary = legacy.for_recipient(message, pose, now)
	return _expect(JSON.print(actual) == JSON.print(expected) and JSON.print(message) == JSON.print(before) and interest.considered == legacy.considered and interest.omitted == legacy.omitted, label)


func _equivalence() -> bool:
	var interest := Interest.new()
	var legacy := LegacyInterest.new()
	var times := [0, 100, 100, 50, 200, 300, 400, 500, 600]
	for frame in range(times.size()):
		var now: int = times[frame]
		var bullets: Array = _bullets(512, frame)
		if frame == 5:
			bullets.clear()
		if frame == 6:
			bullets.append([9000, 50000, 50000])
		if frame == 7:
			bullets.append([1, 40000, 40000])
		interest.observe(bullets, now)
		legacy.observe(bullets, now)
		var message: Dictionary = _message(bullets)
		message.bullets.append([9999, 50000, 50000])
		var poses: Array = _poses(7, now)
		poses.append({})
		poses.append({"position": Vector2.ZERO, "seen": now - 250})
		poses.append({"position": Vector2.ZERO, "seen": now - 251})
		poses.append({"position": Vector2.ZERO})
		poses.append({"position": Vector2.ZERO, "seen": now + 100})
		for pose in poses:
			if not _compare(interest, legacy, message, pose, now, "frame %d pose %s" % [frame, str(pose)]):
				return false
		message.erase("anchor")
		if not _compare(interest, legacy, message, poses[0], now, "full refresh"):
			return false
	var boundaries := [[1, 1600, 0], [2, 1600, 0.4], [3, 1599.9999, 0], [4, 1600.0001, 0], [5, -1600, 0], [6, 0, 1600]]
	interest.observe(boundaries, 700)
	legacy.observe(boundaries, 700)
	interest.observe(boundaries, 800)
	legacy.observe(boundaries, 800)
	if not _compare(interest, legacy, _message(boundaries), {"position": Vector2.ZERO, "seen": 800}, 800, "stationary float boundary"):
		return false
	return true


func _timed_filter(interest: Reference, message: Dictionary, poses: Array, now: int) -> int:
	var started := OS.get_ticks_usec()
	for pose in poses:
		interest.for_recipient(message, pose, now)
	return OS.get_ticks_usec() - started


func _timed_observe(interest: Reference, bullets: Array, now: int) -> int:
	var started := OS.get_ticks_usec()
	interest.observe(bullets, now)
	return OS.get_ticks_usec() - started


func _benchmark(count: int, peers: int) -> void:
	var interest := Interest.new()
	var legacy := LegacyInterest.new()
	var frames := [_bullets(count, 0), _bullets(count, 1)]
	interest.observe(frames[1], 0)
	legacy.observe(frames[1], 0)
	var observations := [[], []]
	var filters := [[], []]
	var totals := [[], []]
	for sample in range(32):
		var now: int = (sample + 1) * 100
		var bullets: Array = frames[sample % 2]
		var message: Dictionary = _message(bullets)
		var poses: Array = _poses(peers, now)
		var engines: Array = [legacy, interest] if sample % 2 == 0 else [interest, legacy]
		for engine in engines:
			var observed: int = _timed_observe(engine, bullets, now)
			var filtered: int = _timed_filter(engine, message, poses, now)
			if sample < 4:
				continue
			var slot: int = 0 if engine == legacy else 1
			observations[slot].append(observed)
			filters[slot].append(filtered)
			totals[slot].append(observed + filtered)
	for values in observations + filters + totals:
		values.sort()
	print("NetPotatoProbe: BENCH native interest bullets=%d peers=%d median_us observe=%d/%d filter=%d/%d total=%d/%d p95_total=%d/%d legacy/optimized" % [count, peers, observations[0][14], observations[1][14], filters[0][14], filters[1][14], totals[0][14], totals[1][14], totals[0][26], totals[1][26]])


func _expect(condition: bool, message: String) -> bool:
	if condition:
		return true
	printerr("NetPotatoProbe: FAIL native bullet interest: " + message)
	quit(1)
	return false
