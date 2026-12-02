## probe_fluid_corridor -- the CORRIDOR shape on OceanVolume (rivers, lava
## runs). A corridor is a polyline + an angular half width; it claims the
## band around the path and nothing else, and `liquid` is the only thing
## that differs between a water river and a lava river.
## Run: godot --headless --path . --script res://tests/probe_fluid_corridor.gd
extends SceneTree

const OceanVolumeScript = preload("res://core/schemas/ocean_volume.gd")
const FluidCorridor = preload("res://core/world/fluid_corridor.gd")

var _ok: bool = true


func _init() -> void:
	var center: Vector3 = Vector3.ZERO
	# A river running along the equator: three nodes, 0.004 rad half width
	# (~80 m on the 20 km planet).
	var v = OceanVolumeScript.new()
	v.id = "river_probe"
	v.liquid = OceanVolumeScript.Liquid.WATER
	v.floor_is_radial = true
	v.floor_radius = 19970.0
	v.surface_radius = 20000.0
	v.corridor_half_width = 0.004
	v.corridor_path = PackedVector3Array([
		Vector3(1, 0, 0).normalized(),
		Vector3(1, 0, 0.5).normalized(),
		Vector3(1, 0, 1.0).normalized(),
	])
	v.current_direction = Vector3(0, 0, 1)
	v.current_strength = 0.8

	# ON the path, inside the water column: claimed.
	var on: Vector3 = Vector3(1, 0, 0.25).normalized() * 19990.0
	var got: bool = FluidCorridor.claims(v, on, center, 20000.0)
	_ok = _check("on-path point is claimed", got) and _ok

	# OFF the path (90 deg away): not claimed.
	var off: Vector3 = Vector3(0, 1, 0).normalized() * 19990.0
	_ok = _check("off-path point is NOT claimed", not FluidCorridor.claims(v, off, center, 20000.0)) and _ok

	# BELOW the rock: not claimed even on the path.
	var deep: Vector3 = Vector3(1, 0, 0.25).normalized() * 19900.0
	_ok = _check("below the bed is NOT claimed", not FluidCorridor.claims(v, deep, center, 20000.0)) and _ok

	# The half width is the boundary: just inside claims, just outside does not.
	var inside: Vector3 = Vector3(1, 0.003, 0.25).normalized() * 19990.0
	var outside: Vector3 = Vector3(1, 0.02, 0.25).normalized() * 19990.0
	_ok = _check("inside the half width claims", FluidCorridor.claims(v, inside, center, 20000.0)) and _ok
	_ok = _check("outside the half width does not", not FluidCorridor.claims(v, outside, center, 20000.0)) and _ok

	# LAVA is the same record with a different liquid: the corridor law does
	# not care, which is the whole point of the shape living on the volume.
	var lava = OceanVolumeScript.new()
	lava.id = "lava_probe"
	lava.liquid = OceanVolumeScript.Liquid.LAVA
	lava.burn_dps = 8.0
	lava.floor_is_radial = true
	lava.floor_radius = 19970.0
	lava.surface_radius = 20000.0
	lava.corridor_half_width = 0.004
	lava.corridor_path = PackedVector3Array([
		Vector3(1, 0, 0).normalized(),
		Vector3(1, 0, 1.0).normalized(),
	])
	_ok = _check("a LAVA corridor claims the same way", FluidCorridor.claims(lava, on, center, 20000.0)) and _ok

	# THE FALL: a river runs from the range (high) to the sea (low). One flat
	# radius cannot describe it, so the record carries per-node ladders and a
	# point is judged against the pair at ITS place along the path.
	var fall = OceanVolumeScript.new()
	fall.id = "river_fall"
	fall.floor_is_radial = true
	fall.corridor_half_width = 0.004
	fall.corridor_path = PackedVector3Array([
		Vector3(1, 0, 0).normalized(),
		Vector3(1, 0, 0.5).normalized(),
		Vector3(1, 0, 1.0).normalized(),
	])
	fall.corridor_bed = PackedFloat32Array([20090.0, 20050.0, 19990.0])
	fall.corridor_surface = PackedFloat32Array([20100.0, 20060.0, 20000.0])
	var upper: Vector3 = Vector3(1, 0, 0.02).normalized() * 20095.0
	var lower: Vector3 = Vector3(1, 0, 0.98).normalized() * 20095.0
	_ok = _check("high in the fall is claimed", FluidCorridor.claims(fall, upper, center, 20000.0)) and _ok
	_ok = _check("the same radius low down is NOT (it fell)", not FluidCorridor.claims(fall, lower, center, 20000.0)) and _ok
	var lower_wet: Vector3 = Vector3(1, 0, 0.98).normalized() * 19998.0
	_ok = _check("low down, in its own waterline, is claimed", FluidCorridor.claims(fall, lower_wet, center, 20000.0)) and _ok

	quit(0 if _ok else 1)


func _check(label: String, cond: bool) -> bool:
	print(("  PASS " if cond else "  FAIL ") + label)
	return cond
