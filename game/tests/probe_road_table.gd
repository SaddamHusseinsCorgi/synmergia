## probe_road_table -- the ROAD TABLE law: two cartways leave the village,
## each with its own surface, and the corridor probe answers the RIGHT one.
## Run: godot --headless --path . --script res://tests/probe_road_table.gd
extends SceneTree

const Gen = preload("res://scenes/worlds/terrain_gen.gd")

var _ok: bool = true


func _init() -> void:
	var seed_b: PackedByteArray = Gen.world_seed_bytes()
	var specs: Array = Gen.road_specs_cached(seed_b)

	_ok = _check("the table ships two roads", specs.size() == 2) and _ok
	var cobble = _spec(specs, "road_cobblestone")
	var trail = _spec(specs, "road_trail_dirt")
	_ok = _check("cobble road present", cobble != null) and _ok
	_ok = _check("trail road present", trail != null) and _ok
	if cobble == null or trail == null:
		quit(1)
		return
	_ok = _check("surfaces differ", cobble.kind != trail.kind) and _ok

	# BOTH leave the village (one town, two ways out).
	var village: Vector3 = Gen.village_harbor_dir()
	for s in specs:
		_ok = _check("%s starts at the village" % s.id, s.path.size() > 8 and s.path[0].angle_to(village) < 1e-4) and _ok

	# The mountain trail ends HIGH: it is the road toward the range, and the
	# bearing is derived from the ground, so this is the assertion that the
	# derivation actually found mountains.
	var village_h: float = Gen.terrain_height_carved(village, seed_b, "_noroad")
	var trail_end: Vector3 = trail.path[trail.path.size() - 1]
	var trail_h: float = trail.beds[trail.beds.size() - 1]
	_ok = _check("trail climbs (%.1f m -> %.1f m)" % [village_h, trail_h], trail_h > village_h + 5.0) and _ok
	_ok = _check("trail heads away from the village", trail_end.angle_to(village) > 0.02) and _ok

	# The corridor probe answers the surface underfoot, per road.
	var cm: Vector3 = cobble.path[cobble.path.size() / 2]
	var tm: Vector3 = trail.path[trail.path.size() / 2]
	_ok = _check("cobble midpoint reads COBBLE", Gen.road_kind_at(cm, seed_b) == Gen.RoadKind.COBBLE) and _ok
	_ok = _check("trail midpoint reads TRAIL", Gen.road_kind_at(tm, seed_b) == Gen.RoadKind.TRAIL) and _ok

	# Surfaces read apart: cobble is neutral stone, dirt is warm earth.
	var cob: Color = Gen.road_tint(Gen.RoadKind.COBBLE, 0.0)
	var dirt: Color = Gen.road_tint(Gen.RoadKind.TRAIL, 0.0)
	_ok = _check("cobble is grey (%.2f,%.2f,%.2f)" % [cob.r, cob.g, cob.b],
		absf(cob.r - cob.g) < 0.06 and absf(cob.g - cob.b) < 0.06) and _ok
	_ok = _check("dirt is brown (%.2f,%.2f,%.2f)" % [dirt.r, dirt.g, dirt.b], dirt.r > dirt.b + 0.15) and _ok

	# Both corridors keep beasts off (the respect belt covers the table, not
	# just the primary road).
	for s in specs:
		var m: Vector3 = s.path[s.path.size() / 2]
		_ok = _check("%s keeps beasts off" % s.id, Gen.road_clearance_at(m, seed_b) < 0.5) and _ok

	# NEGATIVE CONTROL: far from every road the probe must read OFF-ROAD.
	var off: Vector3 = village.rotated(Vector3(0, 1, 0), PI).normalized()
	var st: Vector3 = Gen.road_state_at(off, seed_b)
	_ok = _check("off-road reads zero weight", st.x <= 0.0) and _ok

	quit(0 if _ok else 1)


func _spec(specs: Array, id: String):
	for s in specs:
		if s.id == id:
			return s
	return null


func _check(label: String, cond: bool) -> bool:
	print(("  PASS " if cond else "  FAIL ") + label)
	return cond
