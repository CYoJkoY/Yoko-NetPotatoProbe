extends Node

class AimPoint:
	extends Node2D
	signal died(entity, args)
	var dead := true


var _spawner: Node
var _poses: Reference
var _targets := {}
var _fallback: Node2D


# ══════════════════════════════════════════ Methods ══════════════════════════════════════════ #

func netp_bind(spawner: Node, poses: Reference) -> void:
	_spawner = spawner
	_poses = poses
	_poses.connect("pose_changed", self, "netp_pose_changed")
	_spawner.connect("enemy_respawned", self, "netp_choose_target")


func _add_target() -> Node2D:
	var target := AimPoint.new()
	add_child(target)
	_spawner.targetable_pets.append(target)
	return target


func _refresh() -> void:
	if _fallback != null:
		_fallback.dead = not _poses.poses.empty()
	for enemy in _spawner.enemies:
		netp_choose_target(enemy)


# ══════════════════════════════════════════ Signals ══════════════════════════════════════════ #

func netp_choose_target(enemy: Node) -> void:
	if not enemy.dead and not enemy._is_charmed and not enemy._pending_die:
		enemy.update_target()


func netp_pose_changed(peer_id: int) -> void:
	if not _targets.has(peer_id):
		_targets[peer_id] = _add_target()
	var target: Node2D = _targets[peer_id]
	var was_dead: bool = target.dead
	target.dead = not _poses.poses.has(peer_id)
	if not target.dead:
		target.global_position = _poses.poses[peer_id].position
	if was_dead != target.dead:
		_refresh()


func netp_local_defeated(player: Node2D) -> void:
	_fallback = _add_target()
	_fallback.global_position = player.global_position
	_refresh()


func netp_local_revived() -> void:
	if _fallback != null:
		_spawner.targetable_pets.erase(_fallback)
		_fallback.dead = true
		_fallback.queue_free()
		_fallback = null
		_refresh()
