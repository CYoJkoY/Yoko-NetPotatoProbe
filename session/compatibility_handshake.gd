extends Reference

const CompatibilityManifest = preload("compatibility_manifest.gd")
const RoomKey = preload("room_key.gd")
const HANDSHAKE_VERSION := 2
const MAX_OFFER_BYTES := 262144


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

static func create_offer(manifest: Dictionary, challenge: String, request_offer: bool = false) -> String:
	return JSON.print({
		"type": "compatibility_offer",
		"challenge": challenge,
		"request_offer": request_offer,
		"handshake_version": HANDSHAKE_VERSION,
		"manifest": manifest,
	})


static func evaluate_offer(payload: String, local_manifest: Dictionary) -> Dictionary:
	var reasons := PoolStringArray()
	if payload.to_utf8().size() > MAX_OFFER_BYTES:
		reasons.append("compatibility offer is too large")
		return {"accepted": false, "reasons": reasons}
	var parsed := JSON.parse(payload)
	if parsed.error != OK or not parsed.result is Dictionary:
		reasons.append("invalid compatibility offer")
		return {"accepted": false, "reasons": reasons}
	var offer: Dictionary = parsed.result
	if offer.get("type", "") != "compatibility_offer" or offer.get("handshake_version", -1) != HANDSHAKE_VERSION:
		reasons.append("unsupported compatibility handshake")
		return {"accepted": false, "reasons": reasons}
	if not RoomKey.valid(offer.get("challenge")):
		return {"accepted": false, "reasons": PoolStringArray(["invalid challenge"])}
	if not offer.get("manifest", null) is Dictionary:
		reasons.append("missing compatibility manifest")
		return {"accepted": false, "reasons": reasons}
	reasons = CompatibilityManifest.mismatches(local_manifest, offer.manifest)
	return {"accepted": reasons.empty(), "reasons": reasons}


static func create_decision(accepted: bool, reasons: PoolStringArray, proof: String) -> String:
	return JSON.print({
		"type": "compatibility_decision",
		"proof": proof,
		"handshake_version": HANDSHAKE_VERSION,
		"accepted": accepted,
		"reasons": reasons,
	})


static func read_decision(payload: String) -> Dictionary:
	if payload.to_utf8().size() > MAX_OFFER_BYTES:
		return {"valid": false, "accepted": false, "reasons": PoolStringArray(["compatibility decision is too large"])}
	var parsed := JSON.parse(payload)
	if parsed.error != OK or not parsed.result is Dictionary:
		return {"valid": false, "accepted": false, "reasons": PoolStringArray(["invalid compatibility decision"])}
	var decision: Dictionary = parsed.result
	if decision.get("type", "") != "compatibility_decision" or decision.get("handshake_version", -1) != HANDSHAKE_VERSION:
		return {"valid": false, "accepted": false, "reasons": PoolStringArray(["unsupported compatibility decision"])}
	if not decision.get("accepted", null) is bool or not decision.get("reasons", null) is Array:
		return {"valid": false, "accepted": false, "reasons": PoolStringArray(["invalid compatibility decision fields"])}
	var reasons := PoolStringArray()
	for reason in decision.reasons:
		if not reason is String:
			return {"valid": false, "accepted": false, "reasons": PoolStringArray(["invalid compatibility decision fields"])}
		reasons.append(reason)
	return {"valid": true, "accepted": decision.accepted, "reasons": reasons, "proof": decision.get("proof")}
