## THE FLUID CORRIDOR LAW (rivers, lava runs).
##
## A fluid body is usually a dish: a center, a floor and a waterline. A river
## is a PATH, so the corridor is a polyline plus an ANGULAR half width, and it
## claims the band around that polyline between its rock and its waterline.
##
## Pure and autoload-free on purpose: OceanService routes to it, and a
## script-mode probe pins it without booting the service (which cannot compile
## without the autoloads). The liquid is NOT this law's business -- water and
## lava differ only by `liquid`/`burn_dps` on the volume record.
extends RefCounted

## Angular distance (radians) from `up` to the nearest point of the polyline.
## EXACT against the great-circle arc, not sampled: a sampled segment leaves
## gaps wider than a tight corridor half width, so an on-path point could read
## as off-path -- a claim that under-reports is an inert law.
static func angle_to_path(up: Vector3, path: PackedVector3Array) -> float:
	var best: float = PI
	for i in range(path.size() - 1):
		var a: Vector3 = path[i].normalized()
		var b: Vector3 = path[i + 1].normalized()
		var n: Vector3 = a.cross(b)
		if n.length() < 1e-9:
			best = minf(best, up.angle_to(a))
			continue
		n = n.normalized()
		var proj: Vector3 = up - n * up.dot(n)
		if proj.length() < 1e-9:
			best = minf(best, up.angle_to(a))
			continue
		proj = proj.normalized()
		var span: float = a.angle_to(b)
		# On the arc iff the two sub-angles add up to the span.
		if absf(proj.angle_to(a) + proj.angle_to(b) - span) < 1e-4:
			best = minf(best, absf(asin(clampf(up.dot(n), -1.0, 1.0))))
		else:
			best = minf(best, minf(up.angle_to(a), up.angle_to(b)))
	return best


## Does the volume own this point? The caller passes the frame center and the
## fallback floor radius, so this law needs nothing from the service.
static func claims(v, pos: Vector3, center: Vector3, default_floor_radius: float) -> bool:
	if v == null or v.corridor_path.size() < 2 or float(v.corridor_half_width) <= 0.0:
		return false
	var up: Vector3 = (pos - center).normalized()
	if angle_to_path(up, v.corridor_path) > float(v.corridor_half_width):
		return false
	var d: float = pos.distance_to(center)
	var floor_r: float = float(v.floor_radius) if float(v.floor_radius) > 0.0 else default_floor_radius
	var top_r: float = float(v.surface_radius) if float(v.surface_radius) > 0.0 else floor_r + float(v.max_depth)
	return d >= floor_r and d <= top_r + 2.0
