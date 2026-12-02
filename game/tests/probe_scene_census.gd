## probe_scene_census -- name the things you can see.
##
## "What IS that blocky circle?" and "what are those mint squares?" are
## answerable without walking: boot the world, then list every visible
## mesh near the player with its OWNER path, mesh class and material
## colour. Run:
##   godot --headless --path . --script res://tests/probe_scene_census.gd
extends SceneTree

const GLOBE_SCENE := "res://scenes/worlds/globe_world.tscn"
const NEAR_M: float = 1500.0
const LIMIT: int = 60

var _rows: Array = []


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var packed: PackedScene = load(GLOBE_SCENE)
	if packed == null:
		push_error("FAIL: globe scene did not load")
		quit(1)
		return
	var globe: Node3D = packed.instantiate()
	root.add_child(globe)
	for i in range(180):
		await root.get_tree().process_frame
	var player = globe.get("player")
	if player == null:
		push_error("FAIL: no player")
		quit(1)
		return
	var eye: Vector3 = player.global_position
	_scan(globe, eye)
	_rows.sort_custom(func(a, b): return a["d"] < b["d"])
	print("CENSUS within %.0f m of %s:" % [NEAR_M, str(eye)])
	var shown: int = 0
	for r in _rows:
		print("  %7.1f m  %-26s %-12s %s" % [r["d"], r["name"], r["mesh"], r["col"]])
		shown += 1
		if shown >= LIMIT:
			break
	print("CENSUS total meshes in range: %d" % _rows.size())
	# The unshaded census: billboards/quads are the usual "floating square".
	var unshaded: int = 0
	for r in _rows:
		if r["unshaded"]:
			unshaded += 1
	print("CENSUS unshaded (billboard-ish) meshes in range: %d" % unshaded)
	quit(0)


func _scan(n: Node, eye: Vector3) -> void:
	if n is MeshInstance3D and n.is_visible_in_tree():
		var mi: MeshInstance3D = n
		var gp: Vector3 = mi.global_position
		var d: float = gp.distance_to(eye)
		if d <= NEAR_M:
			var mesh: Mesh = mi.mesh
			var cls: String = mesh.get_class() if mesh != null else "none"
			var mat = mi.material_override
			if mat == null and mesh != null:
				mat = mi.get_surface_override_material(0)
			var col: String = "-"
			var unshaded: bool = false
			if mat is StandardMaterial3D:
				var c: Color = mat.albedo_color
				col = "(%.2f,%.2f,%.2f)" % [c.r, c.g, c.b]
				unshaded = mat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
			_rows.append({"d": d, "name": _owner_name(mi), "mesh": cls, "col": col, "unshaded": unshaded})
	for c in n.get_children():
		_scan(c, eye)


## The owner is the authored prop (three levels up from a part mesh), so the
## census names the THING, not "Mesh3".
func _owner_name(n: Node) -> String:
	var cur: Node = n
	for i in range(3):
		if cur.get_parent() == null:
			break
		cur = cur.get_parent()
	return "%s/%s" % [cur.name, n.name]
