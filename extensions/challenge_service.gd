extends "res://singletons/challenge_service.gd"


func complete_challenge(chal_id: int, also_complete_platform_challenge: bool = true) -> void:
	if not ProgressData.has_method("netp_run_active") or not ProgressData.netp_run_active():
		.complete_challenge(chal_id, also_complete_platform_challenge)
