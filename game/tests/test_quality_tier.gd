## test_quality_tier -- the density band a client runs (data/quality/).
##
##   A1  nothing installed -> every multiplier is 1.0 (the authored world)
##   A2  install() is what sets them; unknown families stay 1.0
##   A3  auto_select picks by draw surface (phone / window / desktop)
##   A4  the three shipped records load and carry their bands
##   A5  the prop layer actually derives fewer props on a lower band
##       (negative control: A6, the same derive on the high band is larger)
## Run: godot --headless --path . --script res://tests/test_quality_tier.gd
extends SceneTree

const QualityTier = preload("res://core/world/quality_tier.gd")
const PropLayer = preload("res://core/world/prop_layer.gd")
const PropChunk = preload("res://core/frame/geometry/prop_chunk.gd")
const GroundProvider = preload("res://core/world/ground_provider.gd")
const TerrainGen = preload("res://scenes/worlds/terrain_gen.gd")

const GROUND: float = 10.0

class StubProvider extends GroundProvider:
	func ground_height(_dir: Vector3) -> float:
		return GROUND

	func biome_id(_dir: Vector3) -> int:
		return TerrainGen.BiomeId.GRASSLAND

	func species_at(_dir: Vector3) -> int:
		return TerrainGen.TreeSpecies.CONIFER

	func sea_level() -> float:
		return -1.0e9

	func tree_density(_bid: int) -> float:
		return 60000.0

	func detail_density(_bid: int) -> float:
		return 4000.0

	func stone_density(_bid: int) -> float:
		return 6000.0

	func grass_density(_bid: int) -> float:
		return 100000.0

	func seed_bytes() -> PackedByteArray:
		return PackedByteArray([2, 4, 6, 8])

var _fails: int = 0


func _init() -> void:
	call_deferred("_run")


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fails += 1
		print("[FAIL] ", label)
	else:
		print("[ok] ", label)


func _run() -> void:
	# A1: the default is the authored world.
	_check("A1 no install -> 1.0", absf(QualityTier.mult("grass") - 1.0) < 0.0001
		and absf(QualityTier.mult("anything") - 1.0) < 0.0001)

	# A2: install sets the band; unlisted families stay authored.
	QualityTier.install("low", {"grass": 0.35, "tree": 0.6}, "test")
	_check("A2 install sets the band", absf(QualityTier.mult("grass") - 0.35) < 0.0001
		and absf(QualityTier.mult("tree") - 0.6) < 0.0001
		and absf(QualityTier.mult("stone") - 1.0) < 0.0001)

	# A3: the draw surface picks the tier.
	_check("A3 phone 390x844 -> low", QualityTier.auto_select(390, 844, true) == QualityTier.LOW)
	_check("A3 phone 1170x2532 -> medium (pixels, still mobile)",
		QualityTier.auto_select(1170, 2532, true) == QualityTier.MEDIUM)
	_check("A3 small window 800x600 -> low", QualityTier.auto_select(800, 600, false) == QualityTier.LOW)
	_check("A3 laptop 1280x720 -> medium", QualityTier.auto_select(1280, 720, false) == QualityTier.MEDIUM)
	_check("A3 desktop 2560x1440 -> high", QualityTier.auto_select(2560, 1440, false) == QualityTier.HIGH)

	# A4: the shipped records exist and carry the bands.
	var low = load("res://data/quality/q_low.tres")
	var high = load("res://data/quality/q_high.tres")
	_check("A4 the shipped records load",
		low != null and high != null and low.id == "q_low" and high.id == "q_high")
	_check("A4 the bands are ordered", low.grass_density_mult < high.grass_density_mult
		and low.detail_density_mult < high.detail_density_mult)

	# A5/A6: the prop layer derives fewer props on the low band -- the
	# multiplier is actually READ, not just stored.
	var layer = _make_layer()
	QualityTier.install("high", {"grass": 1.0, "detail": 1.0, "tree": 1.0, "stone": 1.0})
	var key: int = PropChunk.chunk_for_dir(TerrainGen.SPAWN_CENTER, 6)
	var hi: int = layer._derive_chunk(key)["instances"].size()
	var hi_stones: int = layer._derive_chunk(key)["stones"].size()
	layer._cache.clear()
	layer._cache_order.clear()
	QualityTier.install("low", {"grass": 0.2, "detail": 0.2, "tree": 0.2, "stone": 0.2})
	var lo: int = layer._derive_chunk(key)["instances"].size()
	var lo_stones: int = layer._derive_chunk(key)["stones"].size()
	_check("A5 the low band derives fewer props", lo < hi)
	_check("A5 the low band derives fewer stones", lo_stones < hi_stones)
	_check("A6 negative control: the high band derives some", hi > 0 and hi_stones > 0)

	QualityTier.install(QualityTier.HIGH, {}, "test-restore")
	print("[test_quality_tier] %s (%d fails)" % ["ALL PASS" if _fails == 0 else "FAILURES", _fails])
	quit(0 if _fails == 0 else 1)


func _make_layer():
	var holder := Node3D.new()
	get_root().add_child(holder)
	var layer = PropLayer.new()
	layer.configure(StubProvider.new(), 20000.0, holder)
	layer.chunk_depth = 6
	return layer
