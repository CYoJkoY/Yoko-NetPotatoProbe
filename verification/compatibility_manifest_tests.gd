extends MainLoop

const CompatibilityManifest = preload("../session/compatibility_manifest.gd")
const CompatibilityHandshake = preload("../session/compatibility_handshake.gd")
const PrivateLobbySession = preload("../session/private_lobby_session.gd")
const ManifestScan = preload("../session/manifest_scan.gd")
const NetPotatoApi = preload("../session/netpotato_api.gd")
const I18n = preload("../translations/catalog.gd")
const MANIFEST_FIXTURE_FILES := {
	"manifest.json": "{}",
	"mod_main.gd": "extends Node\n",
	"nested/payload.gd": "extends Node\n",
	".metadata.gd": "metadata before",
	".azflow/state.json": "metadata before",
	"nested/.cache/state.json": "metadata before",
	"nested/.azflow/state.json": "metadata before"
}


class FakeModData:
	var is_active: bool
	var is_loadable: bool
	var manifest: Object


class FakeManifest:
	var version_number: String


# ══════════════════════════════════════════ Extensions ══════════════════════════════════════════ #

func _initialize() -> void:
	I18n.install()
	netp_test_matching_manifests_are_accepted()
	netp_test_game_version_mismatch_is_rejected()
	netp_test_protocol_version_mismatch_is_rejected()
	netp_test_mod_version_mismatch_is_rejected()
	netp_test_metadata_changes()
	netp_test_content_checks()
	netp_test_missing_or_invalid_mod_manifest_is_rejected()
	netp_test_inactive_mods_are_excluded()
	netp_test_handshake_accepts_matching_offer()
	netp_test_handshake_rejects_unsupported_offers()
	netp_test_handshake_round_trips_compatibility_decision()
	netp_test_handshake_rejects_invalid_decisions()
	netp_test_public_api_contract()
	assert(PrivateLobbySession != null)
	print("NetPotatoProbe: local compatibility tests complete")


func _idle(_delta: float) -> bool:
	return true


func netp_test_public_api_contract() -> void:
	assert(NetPotatoApi.api_version() == 1)
	var contract := NetPotatoApi.contract()
	assert(contract.get("protocol", "") == "mod_state_v2")
	assert(contract.get("max_players", 0) == PrivateLobbySession.MAX_PLAYERS)
	assert("lan" in contract.get("transports", []))
	assert(NetPotatoApi.session_info().get("state", "") == "offline")
	assert(PrivateLobbySession.NETWORK_TICK_MS == 20)


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_test_matching_manifests_are_accepted() -> void:
	var local := sample_manifest()
	var remote_manifest := sample_manifest()
	remote_manifest.mods = [
		{"id": "Yoko-Second", "version": "1.0.0", "content": "second".sha256_text()},
		local.mods[0].duplicate(),
	]
	local.mods.append(remote_manifest.mods[0].duplicate())
	assert(CompatibilityManifest.mismatches(local, remote_manifest).empty())
	var stamp := CompatibilityManifest.lobby_stamp(local)
	assert(not stamp.empty() and not "Yoko-Second" in stamp)
	assert(CompatibilityManifest.lobby_mismatch(remote_manifest, stamp).empty())
	assert(CompatibilityManifest.lobby_stamp({}).empty())
	assert(not CompatibilityManifest.lobby_mismatch(local, "[1,0,0,0]").empty())
	remote_manifest.dlcs.append("other_dlc")
	assert(not CompatibilityManifest.lobby_mismatch(remote_manifest, stamp).empty())


func netp_test_game_version_mismatch_is_rejected() -> void:
	var remote_manifest := sample_manifest()
	remote_manifest.game_version = "1.2.0.7"
	assert("NETP_COMPAT_GAME" in CompatibilityManifest.mismatches(sample_manifest(), remote_manifest))


func netp_test_protocol_version_mismatch_is_rejected() -> void:
	var remote_manifest := sample_manifest()
	remote_manifest.protocol_version = 2
	assert("NETP_COMPAT_PROTOCOL" in CompatibilityManifest.mismatches(sample_manifest(), remote_manifest))


func netp_test_mod_version_mismatch_is_rejected() -> void:
	var remote_manifest := sample_manifest()
	remote_manifest.mods[0].version = "2.1.0"
	assert(I18n.message("NETP_COMPAT_VERSION", ["Yoko-Active", "1.0.0", "2.1.0"]) in CompatibilityManifest.mismatches(sample_manifest(), remote_manifest))
	remote_manifest.mods[0].id = "Yoko-Other"
	var reasons := CompatibilityManifest.mismatches(sample_manifest(), remote_manifest)
	assert(I18n.message("NETP_COMPAT_ENABLED", ["Yoko-Active"]) in reasons)
	assert(I18n.message("NETP_COMPAT_ENABLED", ["Yoko-Other"]) in reasons)


func netp_test_metadata_changes() -> void:
	var folder := "user://netp-manifest-%s-%s" % [OS.get_process_id(), OS.get_ticks_usec()]
	if not OS.get_environment("NETPOTATO_TEST_MANIFEST_DIR").empty():
		folder = OS.get_environment("NETPOTATO_TEST_MANIFEST_DIR")
	var directory := Directory.new()
	assert(not directory.dir_exists(folder))
	var error := netp_check_manifest_metadata(folder)
	for relative in MANIFEST_FIXTURE_FILES:
		var path := folder.plus_file(relative)
		if directory.file_exists(path) and directory.remove(path) != OK:
			error += " Cannot remove fixture file: " + relative
	for relative in ["nested/.cache", "nested/.azflow", "nested", ".azflow", ""]:
		var path := folder.plus_file(relative)
		if directory.dir_exists(path) and directory.remove(path) != OK:
			error += " Cannot remove fixture directory: " + relative
	if not error.empty():
		printerr("Manifest metadata fixture failed: ", error)
	assert(error.empty())
	print("NetPotatoProbe: PASS root development metadata preserves digest; hidden and ordinary payload changes invalidate it")


func netp_check_manifest_metadata(folder: String) -> String:
	var directory := Directory.new()
	for relative in [".azflow", "nested/.cache", "nested/.azflow"]:
		if directory.make_dir_recursive(folder.plus_file(relative)) != OK:
			return "Cannot create fixture directory: " + relative
	for relative in MANIFEST_FIXTURE_FILES:
		if netp_write_manifest_fixture(folder.plus_file(relative), MANIFEST_FIXTURE_FILES[relative]) != OK:
			return "Cannot write fixture file: " + relative
	var baseline := netp_manifest_fixture_digest(folder)
	if not baseline.error.empty():
		return baseline.error
	for relative in [".azflow/state.json"]:
		if netp_write_manifest_fixture(folder.plus_file(relative), "metadata after") != OK:
			return "Cannot change fixture metadata: " + relative
	var metadata := netp_manifest_fixture_digest(folder)
	if not metadata.error.empty():
		return metadata.error
	if metadata.digest != baseline.digest:
		return "Metadata-only changes altered the content digest."
	for relative in [".metadata.gd", "nested/.cache/state.json", "nested/.azflow/state.json"]:
		if netp_write_manifest_fixture(folder.plus_file(relative), "hidden runtime content changed") != OK:
			return "Cannot change hidden runtime content: " + relative
		var hidden_runtime := netp_manifest_fixture_digest(folder)
		if not hidden_runtime.error.empty():
			return hidden_runtime.error
		if hidden_runtime.digest == baseline.digest:
			return "Hidden runtime payload changes did not alter the content digest: " + relative
		if netp_write_manifest_fixture(folder.plus_file(relative), MANIFEST_FIXTURE_FILES[relative]) != OK:
			return "Cannot restore hidden runtime content: " + relative
	if netp_write_manifest_fixture(folder.plus_file("nested/payload.gd"), "extends Reference\n") != OK:
		return "Cannot change fixture payload."
	var payload := netp_manifest_fixture_digest(folder)
	if not payload.error.empty():
		return payload.error
	return "Payload changes did not alter the content digest." if payload.digest == baseline.digest else ""


func netp_write_manifest_fixture(path: String, contents: String) -> int:
	var file := File.new()
	var error := file.open(path, File.WRITE)
	if error != OK:
		return error
	file.store_string(contents)
	error = file.get_error()
	file.close()
	return error


func netp_manifest_fixture_digest(folder: String) -> Dictionary:
	var scan := ManifestScan.new(sample_manifest(), {"Yoko-Active": {"dir_path": folder}})
	while not scan.advance():
		pass
	return {"error": scan.error, "digest": scan.manifest.mods[0].content}


func netp_test_content_checks() -> void:
	var local := sample_manifest()
	var other := sample_manifest()
	other.updates.invert()
	assert(CompatibilityManifest.mismatches(local, other).empty())
	other.mods[0].content = "!" + local.mods[0].content.substr(1)
	assert(CompatibilityManifest.fingerprint(other).empty())
	assert(not CompatibilityManifest.mismatches(local, other).empty())
	other.mods[0].content = "changed".sha256_text()
	other.updates.clear()
	other.dlcs.append("dlc")
	var result := CompatibilityHandshake.evaluate_offer(CompatibilityHandshake.create_offer(other, PrivateLobbySession.RoomKey.generate()), local)
	assert(not result.accepted)
	assert(I18n.message("NETP_COMPAT_FILES", ["Yoko-Active"]) in result.reasons)
	assert("NETP_COMPAT_DLC" in result.reasons and "NETP_COMPAT_UPDATES" in result.reasons)
	var mod_data := {"Yoko-Active": {"dir_path": "res://mods-unpacked/Yoko-NetPotatoProbe"}}
	var listed := ManifestScan.new(local, mod_data)
	assert(listed._list_files(mod_data["Yoko-Active"].dir_path, ""))
	assert("manifest.json" in listed.pending and "session/" in listed.pending)
	for relative in listed.pending:
		assert(not relative in [".azflow/", ".git/"])
	var scan := ManifestScan.new(local, mod_data)
	while not scan.advance():
		pass
	assert(scan.error.empty() and scan.manifest.mods[0].content.length() == 64)
	assert(scan.manifest.mods[0].content != local.mods[0].content)
	mod_data["Yoko-Active"].dir_path += "/ui"
	var failed := ManifestScan.new(local, mod_data)
	while not failed.advance():
		pass
	assert(not failed.error.empty())


func netp_test_missing_or_invalid_mod_manifest_is_rejected() -> void:
	var missing := sample_manifest()
	missing.erase("mods")
	assert("NETP_COMPAT_MISSING" in CompatibilityManifest.mismatches(sample_manifest(), missing))
	var invalid := sample_manifest()
	invalid.mods = "not-an-array"
	assert("NETP_COMPAT_INVALID" in CompatibilityManifest.mismatches(sample_manifest(), invalid))
	var duplicate := sample_manifest()
	duplicate.mods.append(duplicate.mods[0].duplicate())
	assert("NETP_COMPAT_INVALID" in CompatibilityManifest.mismatches(sample_manifest(), duplicate))
	for key in ["id", "version", "content"]:
		var incomplete := sample_manifest()
		incomplete.mods[0].erase(key)
		assert("NETP_COMPAT_INVALID" in CompatibilityManifest.mismatches(sample_manifest(), incomplete))


func netp_test_inactive_mods_are_excluded() -> void:
	var active := fake_mod("Yoko-Active", "1.0.0", true)
	var disabled := fake_mod("Yoko-Disabled", "3.0.0", false)
	var manifest: Dictionary = CompatibilityManifest.build("1.2.0.8", "6.3.0", {
		"Yoko-Disabled": disabled,
		"Yoko-Active": active,
	}, [], [])
	assert(manifest.mods.size() == 1)
	assert(manifest.mods[0].id == "Yoko-Active")


func netp_test_handshake_accepts_matching_offer() -> void:
	var result := CompatibilityHandshake.evaluate_offer(
		CompatibilityHandshake.create_offer(sample_manifest(), PrivateLobbySession.RoomKey.generate()), sample_manifest()
	)
	assert(result.accepted)
	assert(result.reasons.empty())


func netp_test_handshake_rejects_unsupported_offers() -> void:
	var unsupported: Dictionary = JSON.parse(CompatibilityHandshake.create_offer(sample_manifest(), PrivateLobbySession.RoomKey.generate())).result
	unsupported.handshake_version = 1
	assert(not CompatibilityHandshake.evaluate_offer(JSON.print(unsupported), sample_manifest()).accepted)

func netp_test_handshake_round_trips_compatibility_decision() -> void:
	var reasons := PoolStringArray(["game_version mismatch"])
	var decision := CompatibilityHandshake.read_decision(CompatibilityHandshake.create_decision(false, reasons, "test"))
	assert(decision.valid)
	assert(not decision.accepted)
	assert(decision.reasons == reasons)
	assert(CompatibilityHandshake.read_decision(CompatibilityHandshake.create_decision(true, PoolStringArray(), "test")).accepted)


func netp_test_handshake_rejects_invalid_decisions() -> void:
	assert(not CompatibilityHandshake.read_decision("{}").valid)
	var invalid_reasons := {"type": "compatibility_decision", "handshake_version": 2, "accepted": true, "reasons": [42]}
	assert(not CompatibilityHandshake.read_decision(JSON.print(invalid_reasons)).valid)


func sample_manifest() -> Dictionary:
	return {
		"protocol_version": CompatibilityManifest.PROTOCOL_VERSION,
		"game_version": "1.2.0.8",
		"loader_version": "6.3.0",
		"updates": ["first", "second"],
		"dlcs": [],
		"mods": [{"id": "Yoko-Active", "version": "1.0.0", "content": "active".sha256_text()}],
	}


func fake_mod(_mod_id: String, version: String, active: bool) -> Object:
	var entry := FakeModData.new()
	entry.is_active = active
	entry.is_loadable = true
	entry.manifest = FakeManifest.new()
	entry.manifest.version_number = version
	return entry

