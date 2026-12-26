extends "res://singletons/challenge_service.gd"


func register_jungle_kill(enemy_id: String) -> void:
	if not ProgressData.has_method("netp_progress_isolated") or not ProgressData.netp_progress_isolated():
		.register_jungle_kill(enemy_id)


func complete_challenge(chal_id: int, also_complete_platform_challenge: bool = true) -> void:
	if not ProgressData.has_method("netp_progress_isolated") or not ProgressData.netp_progress_isolated():
		.complete_challenge(chal_id, also_complete_platform_challenge)
