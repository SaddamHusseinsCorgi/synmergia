## test_zone_entry_detect -- ZoneManager's spatial zone-entry detector.
##
## Receipt for the perf/game-runtime round: the detector re-derived every
## zone's probe for every untracked entity on every physics tick, although a
## zone whose probe depth (its depth + 4, capped at MAX_DEPTH 16) is shallower
## than the zone can never hold a descendant -- and every shipped zone is
## (depths 19..23). The per-zone invariants are now hoisted and those zones are
## dropped once per tick. The claim law itself must not move:
##   Z1  a zone the probe CAN reach still claims an untracked entity
##   Z2  a shipped-depth zone alone claims nothing (as before)
##   Z3  every shipped zone is too deep for the probe (the reason for the drop)
## Run: godot --headless --path . --script res://tests/test_zone_entry_detect.gd
##
## NOTE: _initialize(), not _init() -- autoloads attach after _init.
extends SceneTree

const ZoneDataScript = preload("res://core/schemas/zone_data.gd")
const Entity = preload("res://core/entities/entity.gd")


class Walker extends Node3D:
	var entity_id: String = ""
	var entity_type: int = Entity.EntityType.NPC
	var display_name: String = "walker"
	var level: int = 10


var _fails: int = 0


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fails += 1
		print("[FAIL] ", label)
	else:
		print("[ok] ", label)


func _initialize() -> void:
	call_deferred("_run")


func _zone(id: String, radius: float) -> Resource:
	var z = ZoneDataScript.new()
	z.id = id
	z.zone_center = Vector3.ZERO
	z.zone_radius = radius
	z.level_requirement = 0
	return z


func _walker(id: String, pos: Vector3) -> Node3D:
	var w := Walker.new()
	w.entity_id = id
	root.add_child(w)
	w.global_position = pos
	return w


func _run() -> void:
	var zm = root.get_node_or_null("ZoneManager")
	if zm == null:
		push_error("FAIL: ZoneManager autoload missing")
		quit(1)
		return
	var sf = zm.get_spatial_fragmenter()

	# Z2 first, alone: a 150 m zone sits at depth 23, past the probe's reach.
	var deep = _zone("zone_test_detect_deep", 150.0)
	zm.register_zone(deep)
	var a := _walker("detect_walker_a", Vector3(40, 30, 20))
	zm._detect_zone_entries_spatial([a])
	_check("Z2 a shipped-depth zone claims nothing", zm.get_entity_zone_id(a) == "")

	# Z1: a 1200 m zone sits at depth 12; its depth-16 probe reaches it.
	var reach = _zone("zone_test_detect_reach", 1200.0)
	zm.register_zone(reach)
	zm._detect_zone_entries_spatial([a])
	_check("Z1 a reachable zone claims the untracked entity (got '%s')" % zm.get_entity_zone_id(a),
		zm.get_entity_zone_id(a) == "zone_test_detect_reach")

	# Z3: the shipped zone table is entirely too deep for the probe.
	var too_deep := 0
	var shipped := 0
	var ds = root.get_node_or_null("DataService")
	if ds != null and ds.has_method("get_all_zones"):
		for z in ds.get_all_zones():
			shipped += 1
			var depth: int = zm._compute_zone_depth(float(z.zone_radius))
			if mini(depth + 4, sf.MAX_DEPTH) < depth:
				too_deep += 1
	_check("Z3 every shipped zone is deeper than the probe (%d/%d)" % [too_deep, shipped],
		shipped > 0 and too_deep == shipped)

	print("[test_zone_entry_detect] %s (%d fails)" % ["ALL PASS" if _fails == 0 else "FAILURES", _fails])
	quit(0 if _fails == 0 else 1)
