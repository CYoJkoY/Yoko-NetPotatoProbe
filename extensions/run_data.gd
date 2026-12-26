extends "res://singletons/run_data.gd"


func add_item_to_item_count(item: ItemParentData):
	if not ProgressData.has_method("netp_progress_isolated") or not ProgressData.netp_progress_isolated():
		.add_item_to_item_count(item)


func lock_player_shop_item(item_data: ItemParentData, wave_value: int, player_index: int) -> void:
	if not ProgressData.has_method("netp_can_edit_locks") or ProgressData.netp_can_edit_locks(player_index):
		.lock_player_shop_item(item_data, wave_value, player_index)


func unlock_player_shop_item(item_data: ItemParentData, player_index: int) -> void:
	if not ProgressData.has_method("netp_can_edit_locks") or ProgressData.netp_can_edit_locks(player_index):
		.unlock_player_shop_item(item_data, player_index)
