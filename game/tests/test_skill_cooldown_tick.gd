## test_skill_cooldown_tick.gd - a skill's cooldown runs out.
##
## Skill is a Resource, so the engine never calls its _physics_process.
## Skill.execute set remaining_cooldown and nothing ever lowered it again:
## can_cast refused forever, so every skill with a cooldown (the whole class
## kit, the enemy kits, the agent/a11y basic attack) could be cast exactly
## once per session. CombatSystem now ticks every cast skill until its
## cooldown expires. This pins both cast doors (Skill.execute for the
## instant family, CombatSystem.execute_skill for the hitbox family).
##
##   cd game && godot --headless --path . --script res://tests/test_skill_cooldown_tick.gd
##
## Exit 0 = all pass.
extends SceneTree

const SkillScript = preload("res://core/combat/skill.gd")

var _pass := 0
var _fail := 0


class Caster extends Node3D:
	var entity_id := "cooldown_probe_caster"
	var level := 10
	var stats := {}
	func get_attack_power() -> int:
		return 0
	func get_spell_power() -> int:
		return 0
	func get_healing_power() -> int:
		return 0


func _initialize() -> void:
	await process_frame
	await _run()
	print("SkillCooldownTick: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 and _pass > 0 else 1)


func _run() -> void:
	var cs = root.get_node_or_null("CombatSystem")
	_assert(cs != null, "CombatSystem autoload present")
	if cs == null:
		return
	var caster := Caster.new()
	root.add_child(caster)
	await process_frame

	# --- 1. Instant family: Skill.execute is the cooldown set point ---------
	var instant = SkillScript.new()
	instant.skill_id = "cooldown_probe_instant"
	instant.skill_type = SkillScript.SkillType.INSTANT
	instant.cooldown = 0.25
	_assert(instant.can_cast(caster), "a fresh skill is castable")
	var r: Dictionary = instant.execute(caster, null)
	_assert(bool(r.get("success", false)), "the first cast lands")
	var set_to: float = instant.remaining_cooldown
	_assert(set_to > 0.0, "the cast starts the cooldown (%.3f s)" % set_to)
	_assert(not instant.can_cast(caster), "the skill is refused while cooling")
	# physics_frame fires BEFORE the nodes' _physics_process, so the second
	# await is the first one that resumes after a CombatSystem tick.
	await physics_frame
	await physics_frame
	_assert(instant.remaining_cooldown > 0.0 and instant.remaining_cooldown < set_to,
		"a physics tick later the cooldown is lower but not done (%.3f s)" % instant.remaining_cooldown)
	_assert(await _wait_castable(instant, caster, 2.0), "the skill is castable again once its cooldown runs out")
	_assert(is_zero_approx(instant.remaining_cooldown), "remaining_cooldown reaches zero")

	# --- 2. Hitbox family: CombatSystem.execute_skill (the skillbar path) ----
	var strike = SkillScript.new()
	strike.skill_id = "cooldown_probe_strike"
	strike.skill_type = SkillScript.SkillType.MELEE
	strike.cooldown = 0.25
	strike.damage = 0
	var first: Dictionary = cs.execute_skill(caster, strike)
	_assert(bool(first.get("success", false)), "a hitbox cast through CombatSystem lands")
	var again: Dictionary = cs.execute_skill(caster, strike)
	_assert(str(again.get("reason", "")) == "cannot_cast", "an immediate recast is refused by the cooldown")
	_assert(await _wait_castable(strike, caster, 2.0), "the hitbox skill comes off cooldown")
	var third: Dictionary = cs.execute_skill(caster, strike)
	_assert(bool(third.get("success", false)), "the hitbox skill casts again after its cooldown")

	# --- 3. The tracker drops finished skills (no unbounded growth) ---------
	_assert(await _wait_castable(strike, caster, 2.0), "the recast cooldown also runs out")
	await physics_frame
	_assert(not cs._cooling_skills.has(strike) and not cs._cooling_skills.has(instant),
		"finished cooldowns leave the tracker")

	caster.queue_free()


## Poll physics frames until the skill can be cast or `limit_s` passes.
func _wait_castable(skill, caster, limit_s: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(limit_s * 1000.0):
		if skill.can_cast(caster):
			return true
		await physics_frame
	return skill.can_cast(caster)


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS: %s" % msg)
	else:
		_fail += 1
		print("  FAIL: %s" % msg)
