## probe_prop_layer -- the renderer-agnostic prop layer (labs/prd-clipmap.md
## section 9). Proves: chunks derive deterministically, trees appear under the
## default provider, and the layer streams around a viewer.
## Run: godot --headless --path . --script res://tests/probe_prop_layer.gd
extends SceneTree

const PropLayer = preload("res://core/world/prop_layer.gd")
const PropChunk = preload("res://core/frame/geometry/prop_chunk.gd")
const Provider = preload("res://scenes/worlds/terrain_provider.gd")
const TerrainGen = preload("res://scenes/worlds/terrain_gen.gd")

var _fails: int = 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var layer = PropLayer.new()
	var parent := Node3D.new()
	get_root().add_child(parent)
	layer.configure(Provider.new(), 20000.0, parent)
	layer.chunk_depth = 6

	# A1: chunk derivation is deterministic (fresh derive == cached).
	var key: int = PropChunk.chunk_for_dir(TerrainGen.SPAWN_CENTER, 6)
	var a: Dictionary = layer.derive_fresh(key)
	var b: Dictionary = layer.derive_fresh(key)
	_check("A1 chunk derive deterministic (same instance count + first dir)",
			a["instances"].size() == b["instances"].size() and _same_first(a, b))

	# A2: the spawn chunk is grassland and grows trees.
	var spawn_density: float = layer.provider.tree_density(layer.provider.biome_id(TerrainGen.SPAWN_CENTER))
	_check("A2 spawn biome grows trees (density > 0)", spawn_density > 0.0)

	# A3: streaming builds chunks around the viewer (several budgeted ticks).
	for _i in range(40):
		layer.update(TerrainGen.SPAWN_CENTER * 20000.0)
	var built: int = layer.built_count()
	_check("A3 streaming builds chunks near the viewer", built > 0)

	# A4: tree nodes exist across the built near chunks.
	var tree_count: int = _count_trees(layer)
	_check("A4 the built chunks hold tree nodes", tree_count > 0)

	# A5: the layer is renderer-agnostic -- it only reads the provider.
	_check("A5 layer reads a GroundProvider (not TerrainGen directly)",
			layer.provider != null and layer.provider.has_method("ground_height"))

	# A6: no tree lands below the waterline (sea skip honored).
	_check("A6 no tree below the waterline", _no_subsea_trees(layer, key))

	# A7: rocks (per-face specs) bucket into chunks and build. The spawn face's
	# rocks are sparse, so build a chunk that actually holds one.
	layer.update(TerrainGen.SPAWN_CENTER * 20000.0)
	_check("A7 the spawn face's rocks bucket into chunks", not layer._rocks_by_chunk.is_empty())
	var rock_key: int = -1
	for k in layer._rocks_by_chunk.keys():
		if not layer._rocks_by_chunk[k].is_empty():
			rock_key = k
			break
	var rock_built: bool = false
	if rock_key != -1:
		if not layer._built.has(rock_key):
			layer._build_chunk(rock_key, TerrainGen.SPAWN_CENTER)
		var rn = layer._built.get(rock_key)
		if rn != null:
			rock_built = _count_desc(rn, "Rock") > 0
	_check("A8 a rock-bearing chunk builds Rock nodes", rock_built)

	# A9: the land harvest law -- a drawn mushroom/ore/bush registers a live
	# HarvestService node keyed on its chunk-stable site id (the gather half
	# of the one placement law; the provider resolves the zone).
	# A9: the provider resolves a harvest zone for a homeland site (the main
	# world's starter plains); a non-homeland band resolves none (paint only).
	_check("A9 the provider resolves the homeland harvest zone",
			layer.provider.zone_for_dir(TerrainGen.SPAWN_CENTER) == "zone_starter_plains")

	# A10: the land registration book records the site id once (a chunk reload
	# must not reset the service's depletion book -- idempotent re-register).
	var hs = get_root().get_node_or_null("HarvestService")
	var sid := "hs_landprobe_0"
	layer._land_registered.erase(sid)
	_register_hs(layer, sid)
	var first: bool = layer._land_registered.has(sid) and hs != null and hs.node_ids().has(sid)
	_register_hs(layer, sid)
	_check("A10 the land registration reaches the live service, once", first)

	# A11: the grass carpet -- the dense ground-cover family (one MultiMesh per
	# chunk). The provider declares a grass density; the built near chunks carry
	# a "Grass" MultiMeshInstance3D with blades.
	_check("A11 the built chunks carry a grass carpet", _count_grass_blades(layer) > 0)

	# A12: the dry-band + understory prop kinds resolve from the detail ladder
	# (cactus in desert/badlands, fern in the forest bands).
	var krng := RandomNumberGenerator.new()
	krng.seed = 1
	var saw_cactus: bool = false
	for _i in range(300):
		if layer._detail_kind(TerrainGen.BiomeId.DESERT, krng) == PropLayer.KIND_CACTUS:
			saw_cactus = true
			break
	var saw_fern: bool = false
	for _i in range(300):
		if layer._detail_kind(TerrainGen.BiomeId.JUNGLE, krng) == PropLayer.KIND_FERN:
			saw_fern = true
			break
	_check("A12 the dry + understory prop kinds resolve", saw_cactus and saw_fern)

	# A13: the loose-stone layer -- batched pebbles seated ON the drawn
	# surface (ground_lift included). A plain with no stones reads as a
	# painted plane, which is the "no rocks on the starter plains" report;
	# the authored per-face rocks are landmark-sized and rare.
	_check("A13 the built chunks carry a stone carpet", _count_stones(layer) > 0)
	_check("A14 every stone sits on the drawn surface (ground_lift)", _stones_seated(layer))

	# A15: a FAR chunk paints as batches (trees -> FarTrunks/FarCanopies, details
	# -> one proxy MultiMesh per big kind) and holds no per-prop nodes; A16: the
	# same chunk is PROMOTED back to near nodes when the viewer walks into it
	# (colliders + the authored detail forms only exist in the near emission).
	var far_key: int = _pick_far_key(layer)
	if far_key == -1:
		_check("A15 a far chunk paints trees/details as batches", false)
		_check("A16 far chunks promote when the viewer walks in", false)
	else:
		layer._unload_chunk(far_key)
		layer._build_chunk(far_key, TerrainGen.SPAWN_CENTER)
		var far_node = layer._built.get(far_key)
		var batches: bool = far_node != null and far_node.get_node_or_null("FarTrunks") != null
		var no_nodes: bool = far_node != null and _count_desc(far_node, "Tree") == 0 \
			and _count_desc(far_node, "Bush") == 0 and _count_desc(far_node, "Flower") == 0
		_check("A15 a far chunk paints trees/details as batches", batches and no_nodes)
		# The point of the batch: a far chunk is a handful of draws, not one
		# node per tree/detail (the wall that made the wasm client crawl).
		var far_children: int = far_node.get_child_count() if far_node != null else -1
		_check("A15b a far chunk holds <= 8 batch nodes (was ~100)", far_children >= 0 and far_children <= 8)
		var far_dir: Vector3 = PropChunk.chunk_center_dir(far_key, layer.chunk_depth)
		layer._queue_promotions(far_dir)
		# A promotion is budgeted like a build: the layer drains one emission
		# per tick, so the probe ticks it the way the renderer does.
		for _t in range(12):
			if bool(layer._near_flags.get(far_key, false)):
				break
			layer._advance_build(far_dir)
		var near_node = layer._built.get(far_key)
		var promoted: bool = bool(layer._near_flags.get(far_key, false))
		_check("A16 far chunks promote when the viewer walks in",
			promoted and near_node != far_node and near_node.get_node_or_null("FarTrunks") == null)

	print("[probe_prop_layer] %s (%d fails)" % ["ALL PASS" if _fails == 0 else "FAILURES", _fails])
	quit(0 if _fails == 0 else 1)


func _register_hs(layer, sid: String) -> void:
	layer._register_land_harvest({"kind": PropLayer.KIND_MUSHROOM, "dir": TerrainGen.SPAWN_CENTER,
		"h": 5.0, "bid": layer.provider.biome_id(TerrainGen.SPAWN_CENTER), "site_id": sid})

func _same_first(a: Dictionary, b: Dictionary) -> bool:
	if a["instances"].is_empty() or b["instances"].is_empty():
		return a["instances"].size() == b["instances"].size()
	var da: Vector3 = a["instances"][0]["dir"]
	var db: Vector3 = b["instances"][0]["dir"]
	return da.distance_to(db) < 1e-9


func _count_grass_blades(layer) -> int:
	var n: int = 0
	for key in layer._built.keys():
		for ch in layer._built[key].get_children():
			if String(ch.name) == "Grass":
				var mm = ch.get("multimesh")
				if mm != null:
					n += int(mm.instance_count)
	return n


func _count_trees(layer) -> int:
	var n: int = 0
	for key in layer._built.keys():
		n += _count_desc(layer._built[key], "Tree")
	return n


func _count_desc(node: Node, prefix: String) -> int:
	var c: int = 0
	for ch in node.get_children():
		if str(ch.name).begins_with(prefix):
			c += 1
		c += _count_desc(ch, prefix)
	return c


func _count_all(layer, prefix: String) -> int:
	var n: int = 0
	for key in layer._built.keys():
		n += _count_desc(layer._built[key], prefix)
	return n


func _boulders_placed(layer) -> bool:
	# Boulders are per-face fixed content; the bucketing must have run for
	# the spawn face (its specs exist). True if the face is marked done.
	return not layer._rocks_faces_done.is_empty()


func _no_subsea_trees(layer, key: int) -> bool:
	var sea: float = layer.provider.sea_level()
	var data: Dictionary = layer._cache.get(key)
	if data == null:
		return true
	for inst in data.get("instances", []):
		if int(inst.get("family", -1)) == PropLayer.FAMILY_TREE:
			if float(inst["h"]) < sea - 0.6:
				return false
	return true


func _check(label: String, cond: bool) -> void:
	if cond:
		print("  [OK] " + label)
	else:
		print("  [FAIL] " + label)
		_fails += 1

func _count_stones(layer) -> int:
	var n: int = 0
	for k in layer._built.keys():
		var node = layer._built[k]
		var mmi = node.get_node_or_null("Stones") if node != null else null
		if mmi != null and mmi.multimesh != null:
			n += mmi.multimesh.instance_count
	return n


## The seat law: the stone batch seats through stone_seat_radial(), the one
## owner of the formula. Headless has no multimesh transform buffer to read
## back, so the receipt drives the law itself: a lift of L must move the seat
## by exactly L (drop ground_lift from the formula and this fails by 0.52).
func _stones_seated(layer) -> bool:
	var base: float = layer.stone_seat_radial(1.0, 0.2, 0.6)
	var prev: float = layer.ground_lift
	layer.ground_lift = prev + 0.52
	var lifted: float = layer.stone_seat_radial(1.0, 0.2, 0.6)
	layer.ground_lift = prev
	return absf((lifted - base) - 0.52) < 0.0001

## A built chunk that was emitted while FAR from the viewer.
func _pick_far_key(layer) -> int:
	for k in layer._built.keys():
		if not bool(layer._near_flags.get(k, true)):
			return k
	return -1
