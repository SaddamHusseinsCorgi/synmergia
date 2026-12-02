## test_grass_carpet_settles -- a chunk's grass carpet is derived ONCE and
## replaced in place, never stacked.
##
## Receipt for the perf/game-runtime round: the carpet installs a partial
## MultiMesh named "Grass" mid-derive, then replaces it with the finished one.
## The replacement queue_free()d the partial and added the new node in the
## same frame, so the name was still taken and the finished carpet was renamed
## ("@MultiMeshInstance3D@..."). The band looked up "Grass", found nothing once
## the partial was freed, and re-enqueued the chunk: every near chunk re-derived
## its carpet forever (the 3 ms grass budget spent on every physics tick) and
## kept a duplicate full carpet each cycle (the live spawn grew to 27 carpets /
## 351k blades in one minute for 4 chunks).
##   G1  replacing a carpet leaves exactly one grass node, named "Grass"
##   G2  streaming a viewer drains the grass jobs (the carpet is not re-derived)
##   G3  every near chunk holds at most one grass MultiMesh after streaming
## Run: godot --headless --path . --script res://tests/test_grass_carpet_settles.gd
extends SceneTree

const PropLayer = preload("res://core/world/prop_layer.gd")
const PropChunk = preload("res://core/frame/geometry/prop_chunk.gd")
const GroundProvider = preload("res://core/world/ground_provider.gd")
const TerrainGen = preload("res://scenes/worlds/terrain_gen.gd")

const RADIUS: float = 20000.0
## Blades per km2: ~5k blades per depth-6 chunk, so a carpet needs several
## 3 ms slices and always takes the partial -> finished replacement path.
const GRASS_KM2: float = 90000.0
const MAX_TICKS: int = 900
const SETTLE_TICKS: int = 60


class StubProvider extends GroundProvider:
	func ground_height(_dir: Vector3) -> float:
		return 10.0

	func biome_id(_dir: Vector3) -> int:
		return TerrainGen.BiomeId.GRASSLAND

	func sea_level() -> float:
		return -1.0e9

	func tree_density(_bid: int) -> float:
		return 0.0

	func detail_density(_bid: int) -> float:
		return 0.0

	func grass_density(_bid: int) -> float:
		return GRASS_KM2

	func seed_bytes() -> PackedByteArray:
		return PackedByteArray([7, 3, 5, 9])


var _fails: int = 0


func _init() -> void:
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fails += 1
		print("[FAIL] ", label)
	else:
		print("[ok] ", label)


func _grass_nodes(chunk: Node, layer) -> Array:
	var out: Array = []
	for c in chunk.get_children():
		if c is MultiMeshInstance3D and c.material_override == layer._grass_material():
			out.append(c)
	return out


func _run() -> void:
	var provider := StubProvider.new()

	# G1: the partial -> finished replacement, deterministically.
	var layer = _make_layer(provider)
	var chunk := Node3D.new()
	get_root().add_child(chunk)
	var blade := {"dir": TerrainGen.SPAWN_CENTER, "h": 10.0, "scale": 1.0, "yaw": 0.0}
	layer._build_grass_batch([blade], chunk)
	layer._build_grass_batch([blade, blade], chunk)
	await process_frame
	var g1: Array = _grass_nodes(chunk, layer)
	_check("G1 one grass node after a replacement (got %d)" % g1.size(), g1.size() == 1)
	_check("G1 the surviving node is the finished carpet, named Grass",
		g1.size() == 1 and String(g1[0].name) == "Grass" and g1[0].multimesh.instance_count == 2)

	# G2/G3: stream a stationary viewer the way the clipmap does (one update
	# per physics tick) until the carpet band settles.
	var stream = _make_layer(provider)
	var viewer: Vector3 = TerrainGen.SPAWN_CENTER * RADIUS
	var ticks: int = 0
	var drained_at: int = -1
	while ticks < MAX_TICKS:
		stream.update(viewer)
		await physics_frame
		ticks += 1
		if ticks > 2 and stream._grass_jobs.is_empty() and stream.pending_build() == 0:
			drained_at = ticks
			break
	var requeued: int = 0
	for i in range(SETTLE_TICKS):
		stream.update(viewer)
		await physics_frame
		requeued = maxi(requeued, stream._grass_jobs.size())
	_check("G2 the grass jobs drain (ticks=%d)" % drained_at, drained_at > 0)
	_check("G2 a finished carpet is not re-derived (max jobs after drain=%d)" % requeued, requeued == 0)
	var carpets: int = 0
	var worst: int = 0
	for k in stream._built.keys():
		var n: int = _grass_nodes(stream._built[k], stream).size()
		if n > 0:
			carpets += 1
		worst = maxi(worst, n)
	_check("G3 the near band holds carpets (got %d chunks)" % carpets, carpets > 0)
	_check("G3 no chunk stacks carpets (max per chunk=%d)" % worst, worst == 1)

	print("[test_grass_carpet_settles] %s (%d fails)" % ["ALL PASS" if _fails == 0 else "FAILURES", _fails])
	quit(0 if _fails == 0 else 1)


func _make_layer(provider):
	var layer = PropLayer.new()
	var parent := Node3D.new()
	get_root().add_child(parent)
	layer.configure(provider, RADIUS, parent, 6)
	return layer
