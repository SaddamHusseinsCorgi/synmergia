## test_enemy_patrol_globe.gd - an enemy's patrol point lies on its own
## ground plane, so a patrolling enemy on the globe can reach it.
##
## EnemyAI._set_new_patrol_target offset the spawn by
## Vector3(cos, 0, sin) * dist: the planar law. On the globe "up" is the
## planet radial, so at the equator spawn (+X) the cos term pointed straight
## up/down into the sky or the ground. The patrol step is the tangent part of
## the direction (EnemyAI._tangent), so the enemy could never close the radial
## gap: dist stayed >= |cos| * 5..15 m, the < 1 m "reached" test never fired,
## and the enemy jittered on the spot forever instead of wandering.
##
##   cd game && godot --headless --path . --script res://tests/test_enemy_patrol_globe.gd
##
## Exit 0 = all pass.
extends SceneTree

# Loaded at run time (Entity names autoloads, which a script-mode
# preload cannot resolve at parse time).
var EnemyAIScript: GDScript
var EntityScript: GDScript

const PLANET_RADIUS := 2000.0

var _pass := 0
var _fail := 0


class PlanetProbe extends Node3D:
	var planet_center := Vector3.ZERO
	var display_name := "PatrolProbe"


func _initialize() -> void:
	await process_frame
	await _run()
	print("EnemyPatrolGlobe: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 and _pass > 0 else 1)


func _assert(cond: bool, label: String) -> void:
	if cond:
		_pass += 1
		print("[OK] " + label)
	else:
		_fail += 1
		push_error("FAIL: " + label)


func _run() -> void:
	seed(4242)
	EnemyAIScript = load("res://core/ai/enemy_ai.gd")
	EntityScript = load("res://core/entities/entity.gd")
	_assert(EnemyAIScript != null and EntityScript != null, "EnemyAI + Entity load")
	if EnemyAIScript == null or EntityScript == null:
		return
	var pm: Node = root.get_node_or_null("PlayerManager")
	_assert(pm != null and pm.has_method("set_local_player"), "PlayerManager present")
	if pm == null:
		return

	var enemy: Node3D = EntityScript.new()
	root.add_child(enemy)
	var ai: Node = EnemyAIScript.new()

	# --- Planar leg first: no planet frame, the old XZ ring is unchanged.
	pm.set_local_player(null)
	enemy.global_position = Vector3(3.0, 1.0, -2.0)
	enemy.add_child(ai)
	await process_frame
	var spawn: Vector3 = ai.get("_spawn_position")
	var planar_ok := true
	for i in range(32):
		ai._set_new_patrol_target()
		var off: Vector3 = ai.get("_patrol_target") - spawn
		if absf(off.y) > 0.0001 or off.length() < 4.999 or off.length() > 15.001:
			planar_ok = false
	_assert(planar_ok, "planar: patrol points stay on the XZ ring 5..15 m from spawn")

	# --- Globe leg: the planet center sits at the origin's -X side, so the
	# enemy at the equator spawn has up = +X.
	var probe := PlanetProbe.new()
	root.add_child(probe)
	probe.planet_center = Vector3(-PLANET_RADIUS, 0.0, 0.0)
	pm.set_local_player(probe)
	enemy.global_position = Vector3.ZERO
	ai.set("_spawn_position", Vector3.ZERO)
	var up := Vector3(1.0, 0.0, 0.0)

	var tangent_ok := true
	var worst_radial := 0.0
	for i in range(32):
		ai._set_new_patrol_target()
		var off: Vector3 = ai.get("_patrol_target")
		worst_radial = maxf(worst_radial, absf(off.dot(up)))
		if absf(off.dot(up)) > 0.01 or off.length() < 4.999 or off.length() > 15.001:
			tangent_ok = false
	_assert(tangent_ok, "globe: patrol points lie on the spawn's ground plane (worst radial offset %.2f m)" % worst_radial)

	# Walk it: the patrol step (the tangent part of the direction), held on the
	# sphere, must reach each patrol point (< 1 m), not stall at the radial gap.
	var reached := 0
	var legs := 8
	for leg in range(legs):
		enemy.global_position = Vector3.ZERO
		ai._set_new_patrol_target()
		var goal: Vector3 = ai.get("_patrol_target")
		var ok := false
		for step in range(400):
			if enemy.global_position.distance_to(goal) < 1.0:
				ok = true
				break
			var dir: Vector3 = (goal - enemy.global_position).normalized()
			var p: Vector3 = enemy.global_position + EnemyAIScript._tangent(enemy, dir) * 0.1
			var rel: Vector3 = p - probe.planet_center
			enemy.global_position = probe.planet_center + rel.normalized() * PLANET_RADIUS
		if ok:
			reached += 1
	_assert(reached == legs, "globe: a patrolling enemy reaches its patrol point (%d/%d legs)" % [reached, legs])

	pm.set_local_player(null)
	probe.queue_free()
	enemy.queue_free()
	await process_frame
