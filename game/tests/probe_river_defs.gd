## probe_river_defs -- the WATER on the terrain's own rivers.
##
## The terrain already draws and carves rivers (river_springs -> river_path ->
## terrain_height_carved). This probe pins the CONVERSION: every carved river
## becomes a water corridor whose surface is the channel RIM (uncarved ground)
## and whose bed is the channel FLOOR (carved ground), so the ocean law can
## sample it and the current law can push it.
## Run: godot --headless --path . --script res://tests/probe_river_defs.gd
extends SceneTree

const TerrainGen = preload("res://scenes/worlds/terrain_gen.gd")
const FluidCorridor = preload("res://core/world/fluid_corridor.gd")
const VolScript = preload("res://core/schemas/ocean_volume.gd")

var _ok: bool = true


func _init() -> void:
	var seed_bytes := PackedByteArray([7, 11, 13, 17])
	var defs: Array = TerrainGen.river_corridor_defs(seed_bytes)
	_ok = _check("the carved rivers become volumes (%d)" % defs.size(), defs.size() >= 1) and _ok
	if defs.is_empty():
		quit(1)
		return
	var r: float = float(ProjectSettings.get_setting("synmergia/planet_radius", 20000.0))

	var unit_ok: bool = true
	var parity_ok: bool = true
	var climb_worst: float = 0.0
	var bed_ok: bool = true
	var source_ok: bool = true
	var mouths_at_sea: int = 0
	for rd in defs:
		var path: PackedVector3Array = rd["path"]
		var surf: PackedFloat32Array = rd["surface"]
		var bed: PackedFloat32Array = rd["bed"]
		if surf.size() != path.size() or bed.size() != path.size():
			parity_ok = false
		for p in path:
			if absf(p.length() - 1.0) > 1e-3:
				unit_ok = false
		for i in range(1, surf.size()):
			climb_worst = maxf(climb_worst, surf[i] - surf[i - 1])
		for i in bed.size():
			if bed[i] >= surf[i]:
				bed_ok = false
		if surf[0] - r <= 0.0:
			source_ok = false
		# river_path ends at the SEA or a LAKE, so an inland mouth is lawful;
		# what must hold is that the network reaches the sea somewhere.
		if surf[surf.size() - 1] - r <= 2.0:
			mouths_at_sea += 1

	_ok = _check("every node is a unit direction", unit_ok) and _ok
	_ok = _check("bed/surface ladders match the path", parity_ok) and _ok
	_ok = _check("the bed is under the waterline everywhere", bed_ok) and _ok
	_ok = _check("every river starts above the sea", source_ok) and _ok
	_ok = _check("the network reaches the sea (%d mouths)" % mouths_at_sea, mouths_at_sea >= 1) and _ok
	# The carve already guarantees the fall; the rim ladder must not undo it.
	_ok = _check("the water never climbs (worst %.2f m)" % climb_worst, climb_worst <= 0.5) and _ok

	# THE LAW AGREES on a real converted river.
	var rd0: Dictionary = defs[0]
	var vol = VolScript.new()
	vol.id = str(rd0["id"])
	vol.floor_is_radial = true
	vol.corridor_path = rd0["path"]
	vol.corridor_bed = rd0["bed"]
	vol.corridor_surface = rd0["surface"]
	vol.corridor_half_width = float(rd0["half_width"])
	var p0: PackedVector3Array = rd0["path"]
	var s0: PackedFloat32Array = rd0["surface"]
	var mid_i: int = p0.size() / 2
	var wet: Vector3 = p0[mid_i] * (s0[mid_i] - 0.2)
	var dry: Vector3 = (p0[mid_i] + Vector3(0, 0.05, 0)).normalized() * (s0[mid_i] - 0.2)
	_ok = _check("mid-river, in the water, is claimed", FluidCorridor.claims(vol, wet, Vector3.ZERO, r)) and _ok
	_ok = _check("off the line is not claimed", not FluidCorridor.claims(vol, dry, Vector3.ZERO, r)) and _ok

	# THE RENDER TWIN: the ribbon must cover the SAME band the law claims, at
	# every node's own radius, so the drawn river cannot disagree with the
	# swimmable one (the shell law applied to a path).
	var kit = preload("res://core/world/water_kit.gd").new()
	var holder := Node3D.new()
	var ribbon: MeshInstance3D = kit.build_corridor(holder, vol, {})
	var n: int = p0.size()
	_ok = _check("a corridor ribbon is built", ribbon != null and ribbon.mesh != null) and _ok
	if ribbon != null and ribbon.mesh != null:
		var arrays: Array = ribbon.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var inds: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		_ok = _check("two vertices per node (%d)" % verts.size(), verts.size() == n * 2) and _ok
		_ok = _check("two triangles per segment (%d)" % inds.size(), inds.size() == (n - 1) * 6) and _ok
		var mid_v: Vector3 = (verts[mid_i * 2] + verts[mid_i * 2 + 1]) * 0.5
		_ok = _check("the ribbon sits at the node's waterline",
			absf(mid_v.length() - s0[mid_i]) < 0.01) and _ok
		var span: float = verts[mid_i * 2].distance_to(verts[mid_i * 2 + 1])
		var want: float = 2.0 * s0[mid_i] * float(rd0["half_width"])
		_ok = _check("the ribbon spans the claimed band (%.2f m)" % span,
			absf(span - want) < 0.05) and _ok
	holder.queue_free()

	# THE MOUTH + THE SURFACE: the delta fans out, and the drawn surface is a
	# SHADER (a moving normal), not a flat albedo band.
	var kit2 = preload("res://core/world/water_kit.gd").new()
	var holder2 := Node3D.new()
	var mouth: MeshInstance3D = kit2.build_corridor(holder2, vol, {"mouth_flare": 2.6, "shader": true})
	_ok = _check("a flared corridor is built", mouth != null and mouth.mesh != null) and _ok
	if mouth != null and mouth.mesh != null:
		var v2: PackedVector3Array = mouth.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
		var last: int = v2.size() - 2
		var span2: float = v2[last].distance_to(v2[last + 1])
		var base2: float = 2.0 * s0[s0.size() - 1] * float(rd0["half_width"])
		_ok = _check("the mouth fans out (%.1f m vs %.1f m)" % [span2, base2],
			span2 > base2 * 2.0) and _ok
		_ok = _check("the surface is a shader, not flat albedo",
			mouth.material_override is ShaderMaterial) and _ok
	holder2.queue_free()

	quit(0 if _ok else 1)


func _check(label: String, cond: bool) -> bool:
	print(("  PASS " if cond else "  FAIL ") + label)
	return cond
