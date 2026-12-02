## THE FLUID CORRIDOR LAW (rivers, lava runs).
##
## A fluid body is usually a dish: a center, a floor and a waterline. A river
## is a PATH -- and, unlike a lake, its waterline FALLS, so one radius cannot
## describe it. The corridor therefore carries the same per-node bed/surface
## ladder the road corridor uses (RoadSpec.beds / .bridges), and a point is
## judged against the interpolated pair at its own place along the path.
##
## Pure and autoload-free on purpose: OceanService routes to it, and a
## script-mode probe pins it without booting the service (which cannot compile
## without the autoloads). The liquid is NOT this law's business -- water and
## lava differ only by `liquid`/`burn_dps` on the volume record.
extends RefCounted

## Nearest point of the polyline to `up`: the angular distance, the segment it
## fell on, and the fraction along that segment (0..1).
##
## EXACT against the great-circle arc, not sampled: a sampled segment leaves
## gaps wider than a tight corridor half width, so an on-path point could read
## as off-path, and a claim that under-reports is an inert law.
static func nearest(up: Vector3, path: PackedVector3Array) -> Dictionary:
	var best: Dictionary = {"angle": PI, "seg": 0, "frac": 0.0}
	if path.size() < 2:
		return best
	for i in range(path.size() - 1):
		var a: Vector3 = path[i].normalized()
		var b: Vector3 = path[i + 1].normalized()
		var span: float = a.angle_to(b)
		var n: Vector3 = a.cross(b)
		if span < 1e-9 or n.length() < 1e-9:
			_consider(best, up.angle_to(a), i, 0.0)
			continue
		n = n.normalized()
		var proj: Vector3 = up - n * up.dot(n)
		if proj.length() < 1e-9:
			_consider(best, up.angle_to(a), i, 0.0)
			continue
		proj = proj.normalized()
		# On the arc iff the two sub-angles add up to the span.
		var da: float = proj.angle_to(a)
		var db: float = proj.angle_to(b)
		if absf(da + db - span) < 1e-4:
			_consider(best, absf(asin(clampf(up.dot(n), -1.0, 1.0))), i, da / span)
		else:
			_consider(best, up.angle_to(a), i, 0.0)
			_consider(best, up.angle_to(b), i, 1.0)
	return best


static func _consider(best: Dictionary, angle: float, seg: int, frac: float) -> void:
	if angle < float(best["angle"]):
		best["angle"] = angle
		best["seg"] = seg
		best["frac"] = frac


## Angular distance (radians) from `up` to the nearest point of the polyline.
static func angle_to_path(up: Vector3, path: PackedVector3Array) -> float:
	return float(nearest(up, path)["angle"])


## The bed/surface radius at the nearest point, interpolated from the per-node
## ladder when the record authors one (a river falls), else the record's flat
## floor/surface (a lava run along a shelf, or a hand-built probe volume).
static func bed_and_surface(v, hit: Dictionary, default_floor_radius: float) -> Vector2:
	var flat_bed: float = float(v.floor_radius) if float(v.floor_radius) > 0.0 else default_floor_radius
	var flat_surf: float = float(v.surface_radius) if float(v.surface_radius) > 0.0 else flat_bed + float(v.max_depth)
	var bed: PackedFloat32Array = v.corridor_bed
	var surf: PackedFloat32Array = v.corridor_surface
	if bed.size() < 2 or surf.size() < 2:
		return Vector2(flat_bed, flat_surf)
	var i: int = int(hit["seg"])
	var f: float = clampf(float(hit["frac"]), 0.0, 1.0)
	var i2: int = mini(i + 1, bed.size() - 1)
	return Vector2(
		lerpf(bed[mini(i, bed.size() - 1)], bed[i2], f),
		lerpf(surf[mini(i, surf.size() - 1)], surf[i2], f))


## The polyline's bounding cap: [centre dir, angular radius]. Each segment is
## a minor arc, so all of it lies within half its span of its midpoint; the
## radius is the farthest (midpoint + half span) from the centre. By the
## triangle inequality a point farther than radius + d from the centre is
## farther than d from every point of the path. Cached per path CONTENT (a
## packed array keys a Dictionary by value), so an edited path re-derives.
static var _caps: Dictionary = {}
const _CAPS_MAX := 256
## Slack over the bound (radians, ~20 m at 20 km): covers nearest()'s 1e-4
## on-arc tolerance and float32 rounding, so the reject is never tighter
## than the exact test it skips.
const CAP_MARGIN: float = 0.001


static func bounding_cap(path: PackedVector3Array) -> Array:
	var hit = _caps.get(path)
	if hit != null:
		return hit
	var sum: Vector3 = Vector3.ZERO
	for p in path:
		sum += p.normalized()
	var c: Vector3 = sum.normalized() if sum.length() > 1e-6 else path[0].normalized()
	var r: float = 0.0
	for i in range(path.size() - 1):
		var a: Vector3 = path[i].normalized()
		var b: Vector3 = path[i + 1].normalized()
		var mid: Vector3 = a + b
		if mid.length() < 1e-6:
			r = PI  # antipodal pair: no useful bound
			break
		r = maxf(r, c.angle_to(mid.normalized()) + a.angle_to(b) * 0.5)
	var cap: Array = [c, r]
	if _caps.size() >= _CAPS_MAX:
		_caps.clear()
	_caps[path] = cap
	return cap


## Does the volume own this point? The caller passes the frame center and the
## fallback floor radius, so this law needs nothing from the service.
static func claims(v, pos: Vector3, center: Vector3, default_floor_radius: float) -> bool:
	if v == null or v.corridor_path.size() < 2 or float(v.corridor_half_width) <= 0.0:
		return false
	var up: Vector3 = (pos - center).normalized()
	# Cheap reject first: OceanService asks every corridor on every swim
	# tick, and almost every point is nowhere near almost every river.
	var cap: Array = bounding_cap(v.corridor_path)
	if up.angle_to(cap[0]) > float(cap[1]) + float(v.corridor_half_width) + CAP_MARGIN:
		return false
	var hit: Dictionary = nearest(up, v.corridor_path)
	if float(hit["angle"]) > float(v.corridor_half_width):
		return false
	var d: float = pos.distance_to(center)
	var bs: Vector2 = bed_and_surface(v, hit, default_floor_radius)
	# +2 m of wading reach above the waterline, the slack the dish law keeps.
	return d >= bs.x and d <= bs.y + 2.0
