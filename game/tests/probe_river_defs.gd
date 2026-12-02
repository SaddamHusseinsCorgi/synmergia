## probe_river_defs -- the starter river: it must leave the RANGE, pass the
## VILLAGE, reach the SEA beside the CAPITOL, and FALL the whole way. A river
## that runs uphill, or ends inland, is a canal with a story.
## Run: godot --headless --path . --script res://tests/probe_river_defs.gd
extends SceneTree

const TerrainGen = preload("res://scenes/worlds/terrain_gen.gd")
const FluidCorridor = preload("res://core/world/fluid_corridor.gd")

var _ok: bool = true


func _init() -> void:
	var seed_bytes := PackedByteArray([7, 11, 13, 17])
	var defs: Array = TerrainGen.river_defs(seed_bytes)
	_ok = _check("one river ships", defs.size() == 1) and _ok
	if defs.is_empty():
		quit(1)
		return
	var rd: Dictionary = defs[0]
	var path: PackedVector3Array = rd["path"]
	var surf: PackedFloat32Array = rd["surface"]
	var bed: PackedFloat32Array = rd["bed"]
	var r: float = float(ProjectSettings.get_setting("synmergia/planet_radius", 20000.0))

	_ok = _check("path has the authored node count", path.size() == TerrainGen.RIVER_NODES + 1) and _ok
	_ok = _check("ladders match the path", surf.size() == path.size() and bed.size() == path.size()) and _ok

	var all_unit: bool = true
	for p in path:
		if absf(p.length() - 1.0) > 1e-3:
			all_unit = false
	_ok = _check("every node is a unit direction", all_unit) and _ok

	# SOURCE: high ground at the range bearing.
	var from_range: float = path[0].angle_to(TerrainGen.mountain_trail_dir(seed_bytes))
	_ok = _check("the source is at the range (%.3f rad)" % from_range, from_range < 0.02) and _ok
	_ok = _check("the source is above the sea (%.1f m)" % (surf[0] - r), surf[0] - r > 5.0) and _ok

	# MOUTH: at the capitol bearing, and AT sea level.
	var at_capitol: float = path[path.size() - 1].angle_to(TerrainGen.capitol_plaza_dir())
	_ok = _check("the mouth is at the capitol (%.3f rad)" % at_capitol, at_capitol < 0.02) and _ok
	_ok = _check("the mouth is at the sea (%.1f m)" % (surf[surf.size() - 1] - r), surf[surf.size() - 1] - r <= 0.5) and _ok

	# THE FALL: never uphill. A rise is allowed only as river noise, not a climb.
	var worst_rise: float = 0.0
	for i in range(1, surf.size()):
		worst_rise = maxf(worst_rise, surf[i] - surf[i - 1])
	_ok = _check("the water never climbs (worst rise %.2f m)" % worst_rise, worst_rise <= 0.5) and _ok
	_ok = _check("it drops meaningfully (%.1f m)" % (surf[0] - surf[surf.size() - 1]), surf[0] - surf[surf.size() - 1] > 5.0) and _ok

	# BED: always under its own waterline.
	var bed_ok: bool = true
	for i in bed.size():
		if bed[i] >= surf[i]:
			bed_ok = false
	_ok = _check("the bed is under the waterline everywhere", bed_ok) and _ok

	# PASSES THE VILLAGE: some node is within ~2.5 km of the village bearing.
	var near_village: float = 99.0
	for p in path:
		near_village = minf(near_village, p.angle_to(TerrainGen.village_harbor_dir()))
	_ok = _check("it passes the village (%.3f rad)" % near_village, near_village < 0.05) and _ok

	# THE LAW AGREES: a point on the surface mid-river is claimed; the same
	# radius well off the line is not.
	var vol = load("res://core/schemas/ocean_volume.gd").new()
	vol.id = rd["id"]
	vol.floor_is_radial = true
	vol.corridor_path = path
	vol.corridor_bed = bed
	vol.corridor_surface = surf
	vol.corridor_half_width = float(rd["half_width"])
	var mid_i: int = path.size() / 2
	var wet: Vector3 = path[mid_i] * (surf[mid_i] - 1.0)
	var dry: Vector3 = (path[mid_i] + Vector3(0, 0.05, 0)).normalized() * (surf[mid_i] - 1.0)
	_ok = _check("mid-river, in the water, is claimed", FluidCorridor.claims(vol, wet, Vector3.ZERO, r)) and _ok
	_ok = _check("off the line is not claimed", not FluidCorridor.claims(vol, dry, Vector3.ZERO, r)) and _ok

	quit(0 if _ok else 1)


func _check(label: String, cond: bool) -> bool:
	print(("  PASS " if cond else "  FAIL ") + label)
	return cond
