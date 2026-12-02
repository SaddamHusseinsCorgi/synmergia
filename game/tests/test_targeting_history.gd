## test_targeting_history.gd - "restore previous target" restores the
## PREVIOUS target, not the oldest one.
##
## TargetingManager records history newest-first (_add_to_history pushes to
## the front and evicts from the back), but restore_previous popped the
## BACK: after targeting A, B, C it jumped to A (up to ten targets ago)
## instead of B. globe_player's Shift+Tab falls through to restore_previous
## once its own ring is empty.
##
##   cd game && godot --headless --path . --script res://tests/test_targeting_history.gd
##
## Exit 0 = all pass.
extends SceneTree

const Entity = preload("res://core/entities/entity.gd")

var _pass := 0
var _fail := 0


func _initialize() -> void:
	await process_frame
	_run()
	print("TargetingHistory: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 and _pass > 0 else 1)


func _run() -> void:
	var tm = root.get_node_or_null("TargetingManager")
	_assert(tm != null, "TargetingManager autoload present")
	if tm == null:
		return
	tm.clear_target()
	tm._target_history.clear()
	var enemy: int = Entity.EntityType.ENEMY
	tm.set_target("hist_a", "enemy", "A", Vector3.ZERO, null, enemy)
	tm.set_target("hist_b", "enemy", "B", Vector3.ZERO, null, enemy)
	tm.set_target("hist_c", "enemy", "C", Vector3.ZERO, null, enemy)
	_assert(tm.get_current_target().id == "hist_c", "the current target is C")

	_assert(tm.restore_previous(), "restore_previous reports a restore")
	_assert(tm.get_current_target().id == "hist_b",
		"A, B, C then restore -> B, the previous target (got %s)" % tm.get_current_target().id)

	# Restoring again toggles back to the target we just left.
	_assert(tm.restore_previous(), "a second restore succeeds")
	_assert(tm.get_current_target().id == "hist_c",
		"a second restore returns to C (got %s)" % tm.get_current_target().id)

	tm.clear_target()
	tm._target_history.clear()
	_assert(not tm.restore_previous(), "an empty history restores nothing")


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS: %s" % msg)
	else:
		_fail += 1
		print("  FAIL: %s" % msg)
