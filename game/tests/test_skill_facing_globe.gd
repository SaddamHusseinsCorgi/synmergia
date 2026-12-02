## test_skill_facing_globe.gd - "forward" for a blink or a target-less swing
## is the body's facing on its OWN ground plane.
##
## Skill.applyTeleport, CombatSystem._apply_teleport and the target-less
## hitbox in CombatSystem.create_hitbox all took forward as
## -global_transform.basis.z with the world Y component zeroed: the planar
## law. The globe body never rotates its root (only the camera pivot turns)
## and its up is the planet radial, so on the globe every blink and every
## target-less swing went toward world -Z whatever way the player faced --
## at the equator spawn (+X) a player looking north blinked west and swung
## at empty air. Forward now comes from the body's look law
## (get_look_direction) projected onto the plane of its up (up_direction).
##
##   cd game && godot --headless --path . --script res://tests/test_skill_facing_globe.gd
##
## Exit 0 = all pass.
extends SceneTree

const SkillScript = preload("res://core/combat/skill.gd")

var _pass := 0
var _fail := 0


## A globe-shaped body: up is the planet radial, the root never rotates,
## and the facing comes from the look law (like GlobeWorldPlayer).
class GlobeBody extends CharacterBody3D:
	var entity_id := "facing_probe"
	var level := 10
	var stats := {}
	var look := Vector3.ZERO
	func get_look_direction() -> Vector3:
		return look
	func get_attack_power() -> int:
		return 0
	func get_spell_power() -> int:
		return 0
	func get_healing_power() -> int:
		return 0


func _initialize() -> void:
	await process_frame
	await _run()
	print("SkillFacingGlobe: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 and _pass > 0 else 1)


func _run() -> void:
	var cs = root.get_node_or_null("CombatSystem")
	_assert(cs != null, "CombatSystem autoload present")
	var body := GlobeBody.new()
	root.add_child(body)
	await process_frame
	# The equator spawn: up is +X, the player looks north (+Y) with a
	# little camera pitch toward the ground.
	body.global_position = Vector3(100.0, 0.0, 0.0)
	body.up_direction = Vector3(1.0, 0.0, 0.0)
	body.look = Vector3(-0.2, 1.0, 0.0).normalized()

	# --- 1. A blink goes where the player looks, along the ground ---------
	var blink = SkillScript.new()
	blink.skill_id = "facing_probe_blink"
	blink.skill_type = SkillScript.SkillType.INSTANT
	blink.teleport_distance = 10.0
	blink.applyTeleport(body, Vector3.ZERO)
	var moved: Vector3 = body.global_position - Vector3(100.0, 0.0, 0.0)
	_assert(moved.distance_to(Vector3(0.0, 10.0, 0.0)) < 0.01,
		"looking north at the equator blinks 10 m north (moved %s)" % str(moved))
	_assert(absf(moved.dot(body.up_direction)) < 0.01, "the blink stays on the ground plane (no radial step)")

	# --- 2. The hitbox-family teleport rides the same law -----------------
	if cs != null:
		body.global_position = Vector3(100.0, 0.0, 0.0)
		cs._apply_teleport(body, null, blink)
		moved = body.global_position - Vector3(100.0, 0.0, 0.0)
		_assert(moved.distance_to(Vector3(0.0, 10.0, 0.0)) < 0.01,
			"CombatSystem's caster-side teleport also blinks north (moved %s)" % str(moved))

	# --- 3. A target-less swing lands in front of the player --------------
	if cs != null:
		body.global_position = Vector3(100.0, 0.0, 0.0)
		var strike = SkillScript.new()
		strike.skill_id = "facing_probe_strike"
		strike.skill_type = SkillScript.SkillType.MELEE
		var before: int = cs.active_hitboxes.size()
		cs.create_hitbox(body, strike, null, Vector3.ZERO)
		_assert(cs.active_hitboxes.size() == before + 1, "the swing makes a hitbox")
		if cs.active_hitboxes.size() > before:
			var hb = cs.active_hitboxes[cs.active_hitboxes.size() - 1]
			var off: Vector3 = hb.position - body.global_position
			_assert(off.distance_to(Vector3(0.0, strike.hitbox_offset.z, 0.0)) < 0.01,
				"the hitbox sits hitbox_offset.z in front, toward the look (offset %s)" % str(off))
			cs.active_hitboxes.erase(hb)

	# --- 4. The planar law is unchanged ----------------------------------
	body.global_position = Vector3.ZERO
	body.up_direction = Vector3.UP
	body.look = Vector3(0.0, -0.3, -1.0).normalized()
	blink.applyTeleport(body, Vector3.ZERO)
	_assert(body.global_position.distance_to(Vector3(0.0, 0.0, -10.0)) < 0.01,
		"planar: looking -Z blinks 10 m along -Z (at %s)" % str(body.global_position))

	body.queue_free()


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS: %s" % msg)
	else:
		_fail += 1
		print("  FAIL: %s" % msg)
