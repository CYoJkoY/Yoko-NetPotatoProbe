extends SceneTree

const Rules = preload("../run/native_run_rules.gd")
const HOST := 76561198000000001
const GUEST := 76561198000000002


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	get_root().get_node("CursorManager").set_process(false)
	yield(self, "idle_frame")
	yield(self, "idle_frame")
	for current in [1, 19, 20]:
		assert(Rules.defeat_result(current, 20) == "lost")
	for current in [21, 30, 100]:
		assert(Rules.defeat_result(current, 20) == "won")
	assert(Rules.completed_result(19, 20, false, true).empty())
	assert(Rules.completed_result(20, 20, false, true) == "won")
	assert(Rules.completed_result(20, 20, false, false) == "lost")
	assert(Rules.completed_result(20, 20, true, true).empty())
	var rules := Rules.new()
	assert(rules.configure("rules".sha256_text(), [HOST, GUEST]))
	assert(not rules.vote(123, true, [HOST, GUEST], 100))
	assert(rules.vote(HOST, true, [HOST, GUEST], 100))
	assert(not rules.advance([HOST, GUEST], 60000))
	assert(rules.vote(GUEST, true, [HOST, GUEST], 60000))
	assert(not rules.advance([HOST, GUEST], 62999))
	assert(rules.advance([HOST, GUEST], 63000))
	assert(rules.mode_decided and rules.endless)
	assert(not rules.vote(GUEST, false, [HOST, GUEST], 63001))
	rules.add_damage(HOST, 321)
	rules.wave = 20
	assert(rules.record_death(GUEST, 19))
	assert(not rules.record_death(GUEST, 19))
	assert(rules.record_death(GUEST, 20))
	var replica := Rules.new()
	assert(replica.configure("rules".sha256_text(), [HOST, GUEST]))
	var wire: Dictionary = JSON.parse(JSON.print(rules.snapshot())).result
	assert(replica.accept(wire))
	assert(replica.totals[str(HOST)].damage == 321)
	assert(replica.totals[str(GUEST)].deaths == 2)
	assert(not replica.record_death(GUEST, 20))
	assert(not replica.record_death(GUEST, 19))
	assert(replica.snapshot().members == [str(HOST), str(GUEST)])
	wire.totals[str(HOST)].damage = 0
	assert(not replica.accept(wire))
	wire = rules.snapshot()
	wire.outcome = "anything"
	assert(not replica.accept(wire))
	wire = rules.snapshot()
	wire.death_waves[str(GUEST)] = 21
	assert(not replica.accept(wire))
	wire = rules.snapshot()
	wire.death_waves[str(GUEST)] = 0
	assert(not replica.accept(wire))
	var tie := Rules.new()
	assert(tie.configure("tie".sha256_text(), [HOST, GUEST]))
	assert(tie.vote(HOST, true, [HOST, GUEST], 100))
	assert(tie.vote(GUEST, false, [HOST, GUEST], 100))
	assert(tie.advance([HOST, GUEST], 3100) and not tie.endless)
	var abstaining := Rules.new()
	assert(abstaining.configure("abstaining".sha256_text(), [HOST, GUEST]))
	assert(abstaining.vote(GUEST, true, [HOST, GUEST], 100, HOST))
	assert(not abstaining.advance([HOST, GUEST], 3099, HOST))
	assert(abstaining.advance([HOST, GUEST], 3100, HOST) and abstaining.endless)
	var waiting := Rules.new()
	assert(waiting.configure("waiting".sha256_text(), [HOST, GUEST]))
	assert(waiting.vote(HOST, true, [HOST, GUEST], 100, HOST))
	assert(not waiting.advance([HOST, GUEST], 999999, HOST))
	print("NetPotatoProbe: native run outcomes, mode voting, statistics and exact Steam identities passed")
	quit()
