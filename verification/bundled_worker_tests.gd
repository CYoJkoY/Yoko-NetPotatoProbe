extends SceneTree

const ROOT := "res://mods-unpacked/Yoko-NetPotatoProbe/"


func _init() -> void:
	call_deferred("run")


func run() -> void:
	get_root().get_node("CursorManager").set_process(false)
	create_timer(10.0).connect("timeout", self, "quit", [1])
	var file := File.new()
	assert(file.open(ROOT + "manifest.json", File.READ) == OK)
	var manifest = JSON.parse(file.get_as_text()).result
	file.close()
	var archive := ProjectSettings.globalize_path(ROOT + "dist/Yoko-NetPotatoProbe-" + str(manifest.version_number) + "-test.zip")
	assert(ProjectSettings.load_resource_pack(archive, true))
	var backend = ResourceLoader.load(ROOT + "session/battle_backend.gd", "GDScript", true)
	assert(backend.requested() and backend.BUNDLED_SHA256.length() == 64)
	assert(backend.stage_worker(backend.BUNDLED_PATH, "0".repeat(64), backend.CACHE).empty())
	assert(backend.stage_worker(backend.BUNDLED_PATH + ".missing", backend.BUNDLED_SHA256, backend.CACHE).empty())
	var worker = backend.new()
	worker.start()
	while not worker.ready and not worker.failed:
		worker.poll()
		yield(self, "idle_frame")
	assert(worker.ready)
	worker.close()
	print("NetPotatoProbe: PASS mounted ZIP automatic worker handshake and rejected missing/wrong pin")
	quit(0)
