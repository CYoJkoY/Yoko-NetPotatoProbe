extends SceneTree

const Interest = preload("../run/native_motion_interest.gd")
const Prediction = preload("../run/practice_prediction.gd")
const Wave = preload("../run/practice_wave.gd")


func _init() -> void:
	call_deferred("run_tests")


func run_tests() -> void:
	get_root().get_node("CursorManager").set_process(false)
	assert(test_interest())
	for fps in [30, 60, 144]:
		for delay in [40, 100, 220]:
			assert(test_prediction(fps, delay))
	quit()


func test_interest() -> bool:
	var interest := Interest.new()
	var original := {"anchor": 1, "rows": [1, [2, 50, 60]], "bullets": [[1, 0, 0], [2, 5000, 0], [3, 6000, 0]], "contacts": [], "drops": [], "consumables": []}
	var canonical := JSON.print(original, "", true)
	var near := {"position": Vector2.ZERO, "seen": 100}
	var far := {"position": Vector2(5000, 0), "seen": 100}
	interest.observe(original.bullets, 0)
	assert(interest.for_recipient(original, near, 0).bullets.size() == 3)
	interest.observe(original.bullets, 100)
	var first := interest.for_recipient(original, near, 100)
	var second := interest.for_recipient(original, far, 100)
	assert(first.bullets == [[1, 0, 0]] and second.bullets.size() == 2)
	assert(first.rows == original.rows and first.contacts.empty())
	assert(interest.for_recipient(original, {}, 100).bullets.size() == 3)
	assert(interest.for_recipient(original, near, 351).bullets.size() == 3)
	var refreshed: Dictionary = original.duplicate()
	refreshed.erase("anchor")
	assert(interest.for_recipient(refreshed, near, 100).bullets.size() == 3)
	var next: Dictionary = original.duplicate(true)
	next.bullets = [[1, 0, 0], [2, 1000, 0], [3, 5000, 0], [4, 8000, 0]]
	near.seen = 200
	interest.observe(next.bullets, 200)
	assert(interest.for_recipient(next, near, 200).bullets.size() == 4)
	assert(JSON.print(original, "", true) == canonical)
	assert(interest.omitted == 3)
	var boundary := Interest.new()
	var boundary_message := {"anchor": 1, "bullets": [[1, 1600, 0], [2, 1601, 0]]}
	boundary.observe(boundary_message.bullets, 0)
	boundary.observe(boundary_message.bullets, 100)
	var boundary_result := boundary.for_recipient(boundary_message, {"position": Vector2.ZERO, "seen": 100}, 100)
	assert(boundary_result.bullets == [[1, 1600, 0]])
	print("NetPotatoProbe: PASS recipient bullet culling, re-entry, fast/new/stale fallback, immutable enemy and event rows")
	return true


func test_prediction(fps: int, delay: int) -> bool:
	var rules := Wave.new()
	assert(rules.load_rules())
	var team := ["100", "200"]
	var confirmed: Array = rules.initial(team).players["200"]
	var host: Array = confirmed.duplicate()
	var prediction := Prediction.new()
	prediction.reconcile(rules, [], confirmed, 0, 0)
	var inbox := []
	var number := 0
	var next_input := 50
	var applied := 0
	var last_snapshot := 0
	var predicted_error := 0.0
	var plain_error := 0.0
	var samples := 0
	for frame in range(fps * 3):
		var now := int(frame * 1000.0 / fps)
		while next_input <= now:
			number += 1
			prediction.record(number, Vector2.RIGHT, next_input)
			rules.move_player(host, Vector2.RIGHT)
			if number % 2 == 0 and number % 14 != 0:
				var due := next_input + delay + (20 if number % 6 == 0 else 0)
				inbox.append({"due": due, "number": number, "row": host.duplicate()})
			next_input += 50
		while not inbox.empty() and inbox.front().due <= now:
			var packet: Dictionary = inbox.pop_front()
			if packet.number > last_snapshot:
				prediction.reconcile(rules, confirmed, packet.row, packet.number, now)
				confirmed = packet.row
				applied = packet.number
				last_snapshot = packet.number
		var canonical := confirmed.duplicate()
		var point := prediction.display(rules, confirmed, now)
		assert(point.x >= 0 and point.x <= Wave.WIDTH and point.y >= 0 and point.y <= Wave.HEIGHT)
		assert(confirmed == canonical)
		if now >= 500:
			predicted_error += point.distance_to(Wave.position(host))
			plain_error += Wave.position(confirmed).distance_to(Wave.position(host))
			samples += 1
	assert(applied > 0 and samples > 0)
	var measured: Dictionary = prediction.statistics()
	assert(measured.samples > 0 and measured.pending <= Prediction.MAX_STEPS)
	if delay <= 100:
		assert(predicted_error < plain_error)
	assert(prediction.display(rules, confirmed, 5000) == Wave.position(confirmed))
	var displaced := confirmed.duplicate()
	displaced[Wave.POS_Y] += 500
	prediction.reconcile(rules, confirmed, displaced, applied + 1, 3000)
	assert(prediction.display(rules, displaced, 3100) == Wave.position(displaced))
	prediction.reset()
	assert(prediction.statistics().samples == 0 and prediction.statistics().pending == 0)
	print("NetPotatoProbe: PASS prediction fps=%d snapshot_delay_ms=%d missed_every_7 mean_distance=%.2f plain=%.2f correction_p95=%.2f hard=%d" % [fps, delay, predicted_error / samples, plain_error / samples, measured.p95_distance, measured.hard_corrections])
	return true
