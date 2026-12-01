extends SceneTree

## ControlFlags -- control is a property of the authored effect, not of its name.
##
## The old classifier in `skill.gd` guessed from id prefixes (`stun*`, `root*`,
## `slow*`, `debuff_taunt`, `buff_aggro_horn`, `knockback*`, `debuff_silence`,
## `debuff_fear`). Nine records that ARE authored controls failed that guess
## (`debuff_stun`, `debuff_void_snare`, `debuff_time_stop`, ...), so their
## skills never counted as carrying crowd control and the banded sweep never
## fanned them. This test pins the fix in both directions:
##
##   - every record that declares itself a control IS one, whatever its name
##   - every record the prefix scan used to catch still is one (no regression)
##   - a record that declares nothing is not one, and an unknown id is not one
##   - the skill layer reads the same flags (`_has_cc_entry`, taunt wiring)
##
## Run: godot --headless --path . --script res://tests/test_control_flags.gd

const ControlFlags = preload("res://core/combat/control_flags.gd")
const CombatSkill = preload("res://core/combat/skill.gd")
const StatusEffectDataScript = preload("res://core/schemas/status_effect_data.gd")

## The nine authored controls the prefix scan could not see.
const MISSED_BY_PREFIX := [
	"debuff_arcane_slow",
	"debuff_desync",
	"debuff_full_stall",
	"debuff_stun",
	"debuff_time_slow",
	"debuff_time_stop",
	"debuff_time_warp_slow",
	"debuff_void_snare",
	"debuff_wall_block",
]

## Every id the prefix scan DID catch. Each must still classify, or the
## extraction silently un-taught combat a control it used to know.
const PREFIX_PARITY := [
	"stun_common",
	"root_common",
	"slow_common",
	"knockback_common",
	"debuff_silence",
]

const TAUNTS := ["debuff_taunt", "debuff_aggro_horn", "buff_aggro_horn"]

var _passed: int = 0
var _failed: int = 0

func _init() -> void:
	call_deferred("_run")

func _ok(msg: String) -> void:
	_passed += 1
	print("  [OK] ", msg)

func _fail(msg: String) -> void:
	_failed += 1
	print("  [FAIL] ", msg)

func _finish() -> void:
	print("--- CONTROL FLAGS: %d passed, %d failed ---" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)

func _run() -> void:
	# --- 1. The authored controls the prefix scan missed --------------------
	var missed := 0
	for id in MISSED_BY_PREFIX:
		if not ControlFlags.is_control(id):
			missed += 1
			print("     (not control: %s)" % id)
	if missed == 0:
		_ok("all %d controls the prefix scan missed are control now" % MISSED_BY_PREFIX.size())
	else:
		_fail("%d authored controls still classify as non-control" % missed)

	# --- 2. No regression on the ids the prefix scan caught -----------------
	var lost := 0
	for id in PREFIX_PARITY:
		if not ControlFlags.is_control(id):
			lost += 1
			print("     (lost: %s)" % id)
	if lost == 0:
		_ok("every id the prefix scan caught is still control (%d)" % PREFIX_PARITY.size())
	else:
		_fail("%d ids lost their control classification" % lost)

	# --- 3. Taunt is its own flag -------------------------------------------
	var taunt_bad := 0
	for id in TAUNTS:
		if not ControlFlags.is_taunt(id):
			taunt_bad += 1
	if taunt_bad == 0:
		_ok("the three aggro-control records declare is_taunt")
	else:
		_fail("%d aggro-control records lost their taunt flag" % taunt_bad)
	if not ControlFlags.is_taunt("stun_common") and not ControlFlags.is_taunt("buff_haste"):
		_ok("a stun and a haste are not taunts")
	else:
		_fail("a non-aggro effect reported as a taunt")

	# --- 4. A declared non-control is not a control --------------------------
	var clean := true
	for id in ["buff_haste", "buff_immortal_form", "stealth_deep", "buff_defensive_stance"]:
		if ControlFlags.is_control(id):
			clean = false
			print("     (false positive: %s)" % id)
	if clean:
		_ok("buff/stealth records that declare nothing are not control")
	else:
		_fail("a non-control record classified as control")

	# --- 5. Unknown ids are inert, not crashes ------------------------------
	ControlFlags.clear_cache()
	if not ControlFlags.is_control("no_such_effect") and not ControlFlags.is_taunt("no_such_effect"):
		_ok("an unknown effect id is not control and not a taunt")
	else:
		_fail("an unknown effect id classified as control")
	if not ControlFlags.known("no_such_effect") and ControlFlags.known("stun_common"):
		_ok("known() separates a typo from a real record")
	else:
		_fail("known() disagrees with the catalog")

	# --- 6. The whole catalog agrees with its own flags ---------------------
	# This is the gate that keeps the vocabulary single: a new control record
	# is a control the moment it is authored, and a record that authors
	# nothing is never swept.
	var disagree := 0
	var scanned := 0
	for path in _catalog():
		var record = load(path)
		if record == null:
			continue
		scanned += 1
		var declared: bool = (int(record.effect_type) == int(StatusEffectDataScript.EffectType.CONTROL)
				or int(record.control_type) != int(StatusEffectDataScript.ControlType.NONE))
		if declared != ControlFlags.is_control(str(record.id)):
			disagree += 1
			print("     (disagrees: %s declared=%s)" % [record.id, declared])
	if scanned > 50 and disagree == 0:
		_ok("all %d catalog records classify exactly as authored" % scanned)
	else:
		_fail("%d of %d catalog records disagree with their flags" % [disagree, scanned])

	# --- 7. knockback_common is a KNOCKBACK, not a snare --------------------
	var kb = load("res://data/status_effects/knockback_common.tres")
	if kb != null and int(kb.control_type) == int(StatusEffectDataScript.ControlType.KNOCKBACK):
		_ok("knockback_common is authored KNOCKBACK (it was a SNARE)")
	else:
		_fail("knockback_common is not authored KNOCKBACK")

	# --- 8. The skill layer reads the same flags ----------------------------
	var bash = load("res://data/skills/human_warrior/human_shield_bash.tres")
	if bash != null:
		var sk = CombatSkill.from_schema(bash)
		if sk._has_cc_entry():
			_ok("a skill carrying debuff_stun counts as carrying crowd control")
		else:
			_fail("a skill carrying debuff_stun is still invisible to the CC sweep")

	var taunt_schema = load("res://data/skills/tank/akkan_taunt.tres")
	if taunt_schema != null:
		var taunt_sk = CombatSkill.from_schema(taunt_schema)
		if taunt_sk.taunt_targets:
			_ok("a skill carrying an is_taunt record still flags taunt_targets")
		else:
			_fail("the taunt wiring broke")

	# A skill with no control entry stays a non-control (no blanket sweep).
	var plain = load("res://data/skills/general/general_rally.tres")
	if plain != null:
		var plain_sk = CombatSkill.from_schema(plain)
		if not plain_sk._has_cc_entry() and not plain_sk.taunt_targets:
			_ok("a rally carries no control payload")
		else:
			_fail("a non-control skill reported a control payload")

	_finish()

func _catalog() -> Array:
	var out: Array = []
	var dir := DirAccess.open("res://data/status_effects")
	if dir == null:
		return out
	for name in dir.get_files():
		if name.ends_with(".tres"):
			out.append("res://data/status_effects/" + name)
	return out
