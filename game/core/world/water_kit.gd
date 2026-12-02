## WaterKit -- the ONE localized-water builder (labs/prd-clipmap.md 11a:
## "props everywhere"; the render twin of OceanService).
##
## The swim PHYSICS is already one shared call: declare an `OceanVolume`
## (data/oceans/*.tres) and a body ticks through `OceanService.tick_swimmer`
## -- state, depth, band, current, breath, pressure, drowning, burn -- on any
## globe, in any instance. The RENDER was the part rebuilt by hand at every
## site: the underworld cistern disc, the lava lake melt, the moon crater
## shell. This kit is the render twin: given an `OceanVolume` and a seat, it
## builds the visible water body (a translucent / emissive disc at the
## declared surface) so a new pool, lake, or dish is a declaration + ONE call,
## never a bespoke mesh.
##
## Geometry class: RADIAL water (the moon crater's ocean cap, the main-world
## rivers) is the clipmap's own standing-water sheet -- a sphere-fitting surface
## clipped at the shore. This kit is for LOCALIZED discs: a dish of water at a
## point (the OceanVolume `floor_is_radial = false` local-pool model), where
## the clipmap's per-direction table cannot represent the body.
##
## Fairness law (mirrors InstancePropKit): the kit draws PAINT only -- never a
## collider. The swim law reads the OceanVolume; a second collision truth here
## would be a second law (the cistern/lake law: "no collider on the water").
##
## THE WORLD SEA (the whole-sphere body): a sea that wraps the entire globe is
## neither a local disc nor a per-direction sheet -- it is a SHELL at the
## waterline radius, far past the clipmap's drawn reach. `build_sea_shell` is
## that third builder, so every visible water body (local disc, per-direction
## sheet, global shell) reads the SAME `OceanVolume` declaration.
##
## Tabs, no class_name (instantiated by path, the InstancePropKit pattern).
extends RefCounted

## Build one localized water disc from a volume declaration. `water_center` is
## the disc's world-space center (the caller projects the declared
## `surface_height` into its own frame); `up` is the dish normal; `radius` the
## disc reach. `style` carries the look (see DEFAULT look keys). Returns the
## MeshInstance3D (its material cached for a caller's per-frame emission rider),
## or null when a radius/center is unusable.
##
## style keys (all optional):
##   name            String    node name (default "WaterDisc")
##   radius          float     top/bottom radius (default: given radius)
##   height          float     disc thickness (default 0.3)
##   y_offset        float     sink along `up` from water_center (default 0)
##   albedo          Color     base colour (default a cool sea blue)
##   roughness       float     (default 0.15)
##   metallic        float     (default 0.0)
##   alpha           float     < 1.0 turns on alpha transparency (default 1.0)
##   emission        Color     emission colour (default: none)
##   emission_energy float     emission multiplier (default 1.0)
##   cast_shadow     bool      (default false -- water casts no shadow here)
func build_pool(parent: Node3D, water_center: Vector3, up: Vector3,
		radius: float, style: Dictionary = {}) -> MeshInstance3D:
	if parent == null or radius <= 0.0:
		return null
	var u: Vector3 = up.normalized() if up.length_squared() > 0.000001 else Vector3.UP
	var r: float = float(style.get("radius", radius))
	var h: float = float(style.get("height", 0.3))
	var mi := MeshInstance3D.new()
	mi.name = str(style.get("name", "WaterDisc"))
	var cyl := CylinderMesh.new()
	cyl.top_radius = r
	cyl.bottom_radius = r
	cyl.height = h
	mi.mesh = cyl
	mi.position = water_center + u * float(style.get("y_offset", 0.0))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(style.get("cast_shadow", false)) \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	var alpha: float = float(style.get("alpha", 1.0))
	if alpha < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(style.get("albedo", Color(0.35, 0.40, 0.50)), alpha)
	else:
		mat.albedo_color = style.get("albedo", Color(0.35, 0.40, 0.50))
	mat.roughness = float(style.get("roughness", 0.15))
	mat.metallic = float(style.get("metallic", 0.0))
	if style.has("emission"):
		mat.emission_enabled = true
		mat.emission = style.get("emission")
		mat.emission_energy_multiplier = float(style.get("emission_energy", 1.0))
	cyl.material = mat
	# Lay the disc flat in the dish plane (its local +Y points along `up`).
	var hint := Vector3(0, 1, 0)
	if absf(u.dot(hint)) > 0.999:
		hint = Vector3(0, 0, -1)
	var east: Vector3 = (hint - u * hint.dot(u)).normalized()
	var north: Vector3 = east.cross(u)
	mi.basis = Basis(east, u, north)
	parent.add_child(mi)
	return mi


## Convenience: build the disc for an `OceanVolume` declaration, reading its
## reach (`floor_radius`) and surface. `center_xz` is the dish's horizontal
## seat; the water plane sits at the volume's declared `surface_height` (the
## local-pool model). `style` overrides the look (the kit defaults fill the
## rest). This is the "declare a volume -> one call" seam.
func build_from_volume(parent: Node3D, volume, center_xz: Vector3,
		style: Dictionary = {}) -> MeshInstance3D:
	if volume == null or not ("floor_radius" in volume):
		return null
	var radius: float = float(volume.floor_radius)
	var water_center := Vector3(center_xz.x, float(volume.surface_height), center_xz.z)
	return build_pool(parent, water_center, Vector3.UP, radius, style)

## Build a CORRIDOR's water: a ribbon along `corridor_path` whose every node
## sits at its own `corridor_surface` radius, so a river that FALLS draws as a
## falling ribbon rather than a flat disc. The lateral half width is the
## record's ANGULAR half width, converted to meters at each node's radius --
## the same band `FluidCorridor.claims` swims in, so the drawn river and the
## swimmable river are one record (the shell law, applied to a path).
func build_corridor(parent: Node3D, volume, style: Dictionary = {}) -> MeshInstance3D:
	if parent == null or volume == null or volume.corridor_path.size() < 2:
		return null
	var path: PackedVector3Array = volume.corridor_path
	var surf: PackedFloat32Array = volume.corridor_surface
	var half_ang: float = float(volume.corridor_half_width)
	if half_ang <= 0.0:
		return null
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var n: int = path.size()
	for i in n:
		var dir: Vector3 = path[i].normalized()
		var radius: float = surf[i] if surf.size() == n else float(volume.surface_radius)
		var ahead: Vector3 = path[mini(i + 1, n - 1)].normalized()
		var behind: Vector3 = path[maxi(i - 1, 0)].normalized()
		var tangent: Vector3 = (ahead - behind)
		tangent = tangent - dir * tangent.dot(dir)
		if tangent.length() < 1e-6:
			tangent = dir.cross(Vector3.UP)
			if tangent.length() < 1e-6:
				tangent = dir.cross(Vector3.RIGHT)
		tangent = tangent.normalized()
		var side: Vector3 = dir.cross(tangent).normalized()
		var half_m: float = radius * half_ang
		# MOUTH FLARE: a river spreads as it meets standing water. Widening
		# over the last fifth is the delta, drawn from the same nodes the law
		# samples -- no second geometry, no second path.
		var flare: float = float(style.get("mouth_flare", 1.0))
		if flare > 1.0 and n > 4:
			var t: float = float(i) / float(n - 1)
			if t > 0.8:
				var k: float = (t - 0.8) / 0.2
				half_m *= 1.0 + (flare - 1.0) * k * k
		var center: Vector3 = dir * radius
		verts.append(center - side * half_m)
		verts.append(center + side * half_m)
		normals.append(dir)
		normals.append(dir)
		uvs.append(Vector2(0.0, float(i)))
		uvs.append(Vector2(1.0, float(i)))
		if i + 1 < n:
			var a: int = i * 2
			idx.append_array(PackedInt32Array([a, a + 1, a + 2, a + 1, a + 3, a + 2]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mi := MeshInstance3D.new()
	mi.name = str(style.get("name", "WaterCorridor"))
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if bool(style.get("shader", false)):
		mi.material_override = _corridor_shader(style)
		parent.add_child(mi)
		return mi
	var mat := StandardMaterial3D.new()
	var alpha: float = float(style.get("alpha", 0.75))
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(style.get("albedo", Color(0.30, 0.45, 0.60)), alpha)
	mat.roughness = float(style.get("roughness", 0.12))
	mat.metallic = float(style.get("metallic", 0.0))
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	if style.has("emission"):
		mat.emission_enabled = true
		mat.emission = style.get("emission")
		mat.emission_energy_multiplier = float(style.get("emission_energy", 1.0))
	mi.material_override = mat
	parent.add_child(mi)
	return mi


## Build the WORLD SEA as a sphere SHELL at `sea_radius` (the waterline radius
## the caller resolved from the seed's sea), painting the declaration's own
## surface look (`surface_color` / `surface_roughness` / `surface_metallic`).
## This is the render twin of the radial-waterline swim law: the drawn sea and
## the swimmable sea read ONE `OceanVolume`, so the shell can never paint a
## different waterline than the physics measures. The shell wraps the whole
## globe (a far-field body past the clipmap's drawn reach), so it is a shell,
## never a per-direction sheet. `style` may override the look (unused keys fall
## back to the declaration). Returns the MeshInstance3D, or null when the volume
## or radius is unusable.
func build_sea_shell(parent: Node3D, sea_radius: float, volume,
		style: Dictionary = {}) -> MeshInstance3D:
	if parent == null or volume == null or sea_radius <= 0.0:
		return null
	var mi := MeshInstance3D.new()
	mi.name = str(style.get("name", "SeaShell"))
	var sph := SphereMesh.new()
	sph.radius = sea_radius
	sph.height = sea_radius * 2.0
	sph.radial_segments = int(style.get("radial_segments", 96))
	sph.rings = int(style.get("rings", 48))
	var mat := StandardMaterial3D.new()
	var col: Color = style.get("albedo", volume.surface_color)
	if col.a < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = col
	mat.roughness = float(style.get("roughness", volume.surface_roughness))
	mat.metallic = float(style.get("metallic", volume.surface_metallic))
	sph.material = mat
	mi.mesh = sph
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


## The corridor's water SHADER: a moving surface. A flat albedo band reads as
## paint however well it is lit; two out-of-phase sine trains across UV.y (the
## path direction) tilt the normal, so the band catches light unevenly and
## moves. Cheap on purpose -- no texture, no noise, works in the wasm build.
func _corridor_shader(style: Dictionary) -> ShaderMaterial:
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never;

uniform vec4 water_color : source_color = vec4(0.20, 0.46, 0.62, 0.86);
uniform float flow_speed = 1.6;
uniform float ripple = 0.35;

void fragment() {
	float a = sin(UV.y * 22.0 + TIME * flow_speed);
	float b = sin(UV.y * 37.0 - TIME * flow_speed * 0.6);
	float c = sin(UV.x * 9.0 + TIME * 0.4);
	vec3 tilt = vec3((a + c) * 0.06 * ripple, 0.0, (b + c) * 0.05 * ripple);
	ALBEDO = water_color.rgb;
	ALPHA = water_color.a;
	NORMAL = normalize(NORMAL + tilt);
	ROUGHNESS = 0.08;
	METALLIC = 0.15;
	EMISSION = water_color.rgb * (0.10 + 0.05 * a) * ripple;
}
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	var col: Color = style.get("albedo", Color(0.20, 0.46, 0.62))
	m.set_shader_parameter("water_color", Color(col.r, col.g, col.b, float(style.get("alpha", 0.86))))
	m.set_shader_parameter("flow_speed", float(style.get("flow_speed", 1.6)))
	m.set_shader_parameter("ripple", float(style.get("ripple", 0.35)))
	return m
