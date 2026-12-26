extends SceneTree

const PROBE := "res://mods-unpacked/Yoko-NetPotatoProbe/verification/NetPotatoAssemblyProbe"
const ARCHIVE := "--netpotato-zip="
const HASH := "--netpotato-sha256="


func _init() -> void:
	OS.exit_code = 1
	call_deferred("netp_run_probe")


func netp_run_probe() -> void:
	create_timer(25.0).connect("timeout", self, "netp_fail", ["Assembly test timed out"])
	var arguments := OS.get_cmdline_args()
	var archive := ""
	var expected := ""
	for argument in arguments:
		if argument.begins_with(ARCHIVE):
			archive = argument.substr(ARCHIVE.length())
		elif argument.begins_with(HASH):
			expected = argument.substr(HASH.length()).to_lower()
	if OS.has_feature("editor") or not Engine.has_singleton("Steam") or not arguments.has("--disable-mods"):
		netp_fail("Requires the Steam export with other Mods disabled")
		return
	var file := File.new()
	if not archive.is_abs_path() or expected.length() != 64 or file.get_sha256(archive) != expected:
		netp_fail("Expected the verified local assembly test archive")
		return
	var analytics := get_root().get_node_or_null("Analytics")
	if analytics == null or not analytics.has_method("is_csharp_available") or not analytics.is_csharp_available():
		netp_fail("Built-in C# control unavailable")
		return
	print("NetPotatoProbe: built-in C# control passed")
	if file.file_exists(PROBE + ".cs") or file.file_exists(PROBE + ".dll") or not ProjectSettings.load_resource_pack(archive, false):
		netp_fail("Expected a fresh assembly test mount")
		return
	if not file.file_exists(PROBE + ".cs") or not file.file_exists(PROBE + ".dll"):
		netp_fail("Missing C# or compiled assembly in test archive")
		return
	print("NetPotatoProbe: standalone DLL and script mounted")
	var script = load(PROBE + ".cs")
	if script == null or not script.can_instance():
		netp_fail("Mounted C# script cannot be instantiated by the game resource loader")
		return
	var instance = script.new()
	if instance == null or not instance.has_method("IdentifyAssembly") or instance.IdentifyAssembly() != "NetPotatoAssemblyProbe":
		netp_fail("Could not verify execution from the separate assembly")
		return
	print("NetPotatoProbe: PASS: standalone NetPotatoAssemblyProbe assembly executed")
	quit(0)


func netp_fail(reason: String) -> void:
	print("NetPotatoProbe: FAIL: ", reason)
	quit(1)
