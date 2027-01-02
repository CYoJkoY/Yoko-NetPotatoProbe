extends Reference

const I18n = preload("../translations/catalog.gd")

const PROTOCOL_VERSION := 12
const ModState = preload("mod_state.gd")
const NETWORK_MOD_ID := "Yoko-NetPotatoProbe"


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func build(game_version: String, loader_version: String, mod_data: Dictionary, updates: Array, dlcs: Array) -> Dictionary:
	var mods := []
	var mod_ids := mod_data.keys()
	mod_ids.sort()
	for mod_id in mod_ids:
		var entry = mod_data[mod_id]
		if entry == null or not entry.is_active or not entry.is_loadable or entry.manifest == null:
			continue
		mods.append({
			"id": mod_id,
			"version": entry.manifest.version_number,
		})
	return {
		"protocol_version": PROTOCOL_VERSION,
		"game_version": game_version,
		"loader_version": loader_version,
		"updates": updates.duplicate(),
		"dlcs": dlcs.duplicate(),
		"mods": mods,
	}

static func mismatches(local: Dictionary, remote_manifest: Dictionary) -> PoolStringArray:
	var reasons := PoolStringArray()
	var channels = local.get("channels", {})
	var remote_channels = remote_manifest.get("channels", {})
	if not channels is Dictionary or not remote_channels is Dictionary or channels.size() > ModState.MAX_CHANNELS or channels.size() != remote_channels.size():
		reasons.append("NETP_COMPAT_CHANNELS")
	else:
		for channel in channels:
			if not ModState.valid_channel(channel, channels[channel]) or not ModState.valid_channel(channel, remote_channels.get(channel)) or channels[channel] != remote_channels[channel]:
				reasons.append(I18n.message("NETP_COMPAT_CHANNEL_VERSION", [str(channel)]))
	for key in ["protocol_version", "game_version", "loader_version"]:
		if not local.has(key) or not remote_manifest.has(key) or local[key] != remote_manifest[key]:
			reasons.append({"protocol_version": "NETP_COMPAT_PROTOCOL", "game_version": "NETP_COMPAT_GAME", "loader_version": "NETP_COMPAT_LOADER"}[key])
	for key in ["updates", "dlcs"]:
		var local_ids = normalize_ids(local.get(key))
		var remote_ids = normalize_ids(remote_manifest.get(key))
		if local_ids == null or remote_ids == null or local_ids != remote_ids:
			reasons.append("NETP_COMPAT_UPDATES" if key == "updates" else "NETP_COMPAT_DLC")
	if not local.has("mods") or not remote_manifest.has("mods"):
		reasons.append("NETP_COMPAT_MISSING")
		return reasons
	var local_mods = normalize_mods(local.mods)
	var remote_mods = normalize_mods(remote_manifest.mods)
	if local_mods == null or remote_mods == null:
		reasons.append("NETP_COMPAT_INVALID")
		return reasons
	for mod_id in local_mods:
		if not remote_mods.has(mod_id):
			reasons.append(I18n.message("NETP_COMPAT_ENABLED", [mod_id]))
		elif local_mods[mod_id].version != remote_mods[mod_id].version:
			reasons.append(I18n.message("NETP_COMPAT_VERSION", [mod_id, local_mods[mod_id].version, remote_mods[mod_id].version]))
		elif local_mods[mod_id].content != remote_mods[mod_id].content:
			reasons.append(I18n.message("NETP_COMPAT_FILES", [mod_id]))
	for mod_id in remote_mods:
		if not local_mods.has(mod_id):
			reasons.append(I18n.message("NETP_COMPAT_ENABLED", [mod_id]))
	return reasons

static func fingerprint(manifest: Dictionary) -> String:
	if manifest.get("protocol_version") != PROTOCOL_VERSION or not mismatches(manifest, manifest).empty():
		return ""
	for field in ["game_version", "loader_version"]:
		if not manifest[field] is String or manifest[field].empty():
			return ""
	var mods = normalize_mods(manifest.mods)
	var ids: Array = mods.keys()
	ids.sort()
	var entries := []
	for mod_id in ids:
		entries.append([mod_id, mods[mod_id].version, mods[mod_id].content])
	return JSON.print([PROTOCOL_VERSION, manifest.game_version, manifest.loader_version,
		Array(normalize_ids(manifest.updates)), Array(normalize_ids(manifest.dlcs)), entries, manifest.get("channels", {})], "", true).sha256_text()


static func lobby_stamp(manifest: Dictionary) -> String:
	var digest := fingerprint(manifest)
	if digest.empty():
		return ""
	return JSON.print([PROTOCOL_VERSION, manifest.game_version, manifest.loader_version, digest])


static func lobby_mismatch(manifest: Dictionary, stamp: String) -> String:
	if stamp.empty() or stamp.length() > 512:
		return "NETP_COMPAT_MISSING"
	var parsed := JSON.parse(stamp)
	if parsed.error != OK or not parsed.result is Array or parsed.result.size() != 4:
		return "NETP_COMPAT_INVALID"
	var fields: Array = parsed.result
	if fields[0] != PROTOCOL_VERSION:
		return "NETP_COMPAT_PROTOCOL"
	if fields[1] != manifest.get("game_version"):
		return "NETP_COMPAT_GAME"
	if fields[2] != manifest.get("loader_version"):
		return "NETP_COMPAT_LOADER"
	var digest := fingerprint(manifest)
	if digest.empty() or fields[3] != digest:
		return "NETP_ERR_COMPAT"
	return ""


static func normalize_ids(ids):
	if not ids is Array:
		return null
	var values := PoolStringArray()
	for value in ids:
		if not value is String or value.empty():
			return null
		values.append(value)
	values.sort()
	return values

static func normalize_mods(mods):
	if not mods is Array:
		return null
	var mods_by_id := {}
	for mod in mods:
		if not mod is Dictionary or not mod.get("id", null) is String or not mod.get("version", null) is String:
			return null
		var mod_id: String = mod.id
		if mod_id.strip_edges().empty() or mod.version.strip_edges().empty() or mods_by_id.has(mod_id):
			return null
		if not mod.get("content", null) is String or mod.content.length() != 64:
			return null
		for digit in mod.content:
			if not digit in "0123456789abcdef":
				return null
		mods_by_id[mod_id] = mod
	return mods_by_id
