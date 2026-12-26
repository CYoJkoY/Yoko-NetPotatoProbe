extends Reference

const CompatibilityManifest = preload("compatibility_manifest.gd")


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func build_local_manifest(progress: Node, mods: Dictionary) -> Dictionary:
	return CompatibilityManifest.build(
		progress.VERSION,
		ModLoaderStore.MODLOADER_VERSION,
		mods,
		progress.active_update_data,
		progress.available_dlc_ids
	)
