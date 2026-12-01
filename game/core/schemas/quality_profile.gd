## QualityProfile - how much authored world density a client can afford.
##
## The prop layer's densities are AUTHORED (TerrainProvider's per-biome
## tables); this record is the multiplier band a weak client scales them by.
## It exists because the same .tres has to serve a desktop GPU and a phone
## browser: the terrain, biomes and prop KINDS stay identical, only the
## amount changes. One multiplier per batched/near family, all >= 0, 1.0 =
## the authored band.
##
## Tiers ship as data (data/quality/q_low|q_medium|q_high.tres). Nothing in
## code names a tier's numbers; QualityTier reads whichever record is
## installed, and a missing install means every multiplier is 1.0 (the
## authored world), so a data mistake costs density, never correctness.
extends Resource
class_name QualityProfile

@export var id: String = ""
## Grass carpet: the batched near-field cover (one MultiMesh per chunk).
@export_range(0.0, 2.0, 0.05) var grass_density_mult: float = 1.0
## Discrete detail props (flowers, mushrooms, bushes, ore, ...).
@export_range(0.0, 2.0, 0.05) var detail_density_mult: float = 1.0
## Trees (nodes near, batched far).
@export_range(0.0, 2.0, 0.05) var tree_density_mult: float = 1.0
## The batched loose-stone layer.
@export_range(0.0, 2.0, 0.05) var stone_density_mult: float = 1.0
## Notes for a human reading the record in the inspector.
@export_multiline var notes: String = ""
