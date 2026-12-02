# PRD: The Clipmap Terrain Renderer (replacing the icosa face streamer)

> **Status:** v1 SHIPPED (2026-11-04) -- the clipmap is the default
> renderer. **v2 DESIGNED (2026-11-04): the prop layer + multi-world
> terrain (sections 9-13).** The clipmap draws the ground mesh and
> NOTHING else -- no trees, rocks, grass, or detail props (section 9.1),
> because every prop law still lives in the legacy streamer. This round
> designs the fix: a renderer-agnostic, **chunk-addressed** prop layer
> (9.2-9.6), a **per-world ground provider** so the underworld and the
> moon get real terrain (10), the streamer's retirement order (11), the
> scale law for an online MMO (12), and the build plan (13). Cold boot
> parallelised
> (2026-11-04, S6: ~3 s -> ~2 s, bit-identical; then the ground-law rounds
> 6c/6d took the cold build to **~780 ms**, 2.6x, still bit-identical).
> The default ground renderer is
> now the clipmap; the streamer is kept as a fallback. The world's
> *addressing* stays icosahedral (NSC-9, `IcosahedralFaces`, zone/waypoint
> math -- all of it is good and untouched). The world's *rendering* moved
> from the icosa face-patch LOD streamer
> (`globe_terrain_streamer.gd`, 3945 lines: 4 live faces, skirts, async
> derive lanes, hot-reload graft) to a **player-centred polar clipmap**
> (`globe_clipmap.gd`). The ground LAW is unchanged
> (`TerrainGen.terrain_height` + `splat_skin`); only the mesh that draws
> it changes. Where this doc and the code disagree, the code's constants
> win and this doc is the intent behind them.
>
> **Shipped:** `globe_clipmap.gd` + `probe_clipmap.gd` (6 gates green);
> `globe_world.terrain_render` default `clipmap`, scale-gated to
> planet scale (>= 1000 m). The floating-structure band-pop is closed.
> The streamer stays as a sub-planet / fallback path.
>
> Related: `prd-terrain.md` (the ground law itself), `prd-world.md` (the
> planet's topology), `prd-spherical-mvp.md` (the spherical execution
> record), `prd-geometry.md` (NSC-9 addressing), `prd-ground-sample.md`
> (the fused-sample refactor behind the section-8 slow systems).

## 1. Why replace the streamer

The streamer renders the planet as 20 spherical-triangle faces, 4 live at
once, each subdivided to a discrete LOD level (7 near, floor 5 far). Three
structural defects fall out of that shape:

1. **The float / band-pop.** Authored structures ride the *analytic* walk
   law; the drawn mesh is a *discrete sample* of the same law. Between
   samples a flat triangle sags below the law, so a structure seated on
   the law reads as floating above the drawn ground. Worse, the LOD flips
   in discrete bands (face rides level 7 near, level 5 far), so the gap
   *snaps* as you approach rather than gliding. This is inherent to
   discrete per-face LOD, not a bug in the law.
2. **Seam machinery.** Adjacent faces meet at different levels, so the
   streamer carries skirts, tapered skirt depths, edge-use counting, and a
   shared-corner quantization law -- a large fraction of its 3945 lines
   exists to hide seams a clipmap does not have.
3. **Cost shape.** Per-face mesh derive runs on worker lanes with a
   hot-reload graft so a level change does not rebuild props. The whole
   apparatus exists because a face is a coarse unit that swaps wholesale.

A clipmap has none of these problems by construction (section 3).

## 2. The hard constraint: the ground law is expensive

Measured this session with a COLD spread sample (`diag_law_cold`,
`diag_law_internals` -- Fibonacci-sphere directions rotated per bench so
every call is a fresh sector, no accidental cache hits):

| call | COLD cost | notes |
|---|---|---|
| `TerrainGen.terrain_height` | **245 µs** | the full carved+road+river law |
| `_terrain_height_base` (warm-cached read) | 27 µs | |
| `TerrainGen.splat_skin` (per-vertex color) | **674 µs** | dominates |
| `TerrainGen.vertex_color` | 720 µs | |
| `TerrainGen.climate_biome_id` | 318 µs | |
| `TerrainGen.water_table_raw` | 167 µs | |
| `TerrainGen.river_channel` | 111 µs | |
| sector-cache HIT (any of the above) | ~2 µs | |

> **Corrected.** An earlier note in this doc said 27 µs / 31 µs. Those
> were WARM (already-cached-sector) reads. The COLD rate is ~10-20x
> higher, and that changes the design: a fresh per-vertex sample is
> ~920 µs (height + splat color), so a 5.8k-vertex clipmap costs
> **~3 s COLD** to derive. A naive re-sample-everything renderer is not
> merely wasteful, it is impossible. The whole design follows.

**Four laws follow, and they are the whole design:**

- **L1 -- Hysteresis, not slide.** The lattice centre is quantized to a
  global arc grid and only re-centres when the player crosses
  `RE_CENTER_M` (150 m) from it. Between re-centres the mesh is RIGID;
  nothing is re-sampled. Vertices never slide through the heightfield
  (which would shimmer).
- **L2 -- Memoize every vertex.** Height and color read through a
  per-quantized-direction memo (the frame's `sector_cache`). A
  re-sampled direction seen before costs ~2 µs, not ~920 µs.
- **L3 -- Time-budget the rebuild.** A re-centre marks the rings dirty;
  the tick advances an incremental builder for at most `BUDGET_MS` (4 ms)
  per frame, near rings first, so no single frame pays the full ~3 s bill.
  Measured worst tick incl. a re-centre: **7 ms**.
- **L4 -- The memo is what makes it liveable.** Within the 150 m
  hysteresis window the player moves over ground the memo already holds
  (adjacent sectors overlap), so the steady state is cache hits. A
  re-centre derives ~1 new sector band; the budgeted builder spreads that
  over frames.

The heightfield is also smooth away from authored carve seams (measured
max 1 m second-difference near the apron seam, ~cm on open ground), so
small cells give small sag -- the fine inner rings make the drawn surface
*equal* the law underfoot.

## 3. The clipmap design

**Polar (radial) clipmap centred on the player.** Chosen over a square
tangent-plane clipmap because a square tangent grid diverges from a 20 km
sphere fast (a 4 km tangent square sags ~400 m from the surface); a polar
grid re-projects every vertex to the sphere, so vertices always lie on the
surface.

```
        level L covers radii [r0 * 2^L, r0 * 2^(L+1))
        SEG angular cells  (constant across levels -> seamless stitching)
        RSUB radial cells  (constant)
        centre cap: a fan from the player out to r0
```

- **Constant `SEG` (128) across levels** is what makes the rings stitch:
  level L's outer boundary and level L+1's inner boundary have the *same*
  angular vertex count, so they share vertices exactly -- **no seams, no
  skirts, no T-junctions.** This is the property the streamer spends
  hundreds of lines faking. Verified by `probe_clipmap` G3 (shared
  boundary directions == `SEG`).
- **Geometric rings** mean the triangle count is CONSTANT and independent
  of the visible range: `N_LEVELS * RSUB * SEG * 2` = 10,240 tris
  regardless of how far you can see. (Compare: the streamer's cost scales
  with face count × level.)
- **Vertex height = `TerrainGen.terrain_height(dir)`**, so the drawn
  surface near the player IS the law (L1-L4 keep it affordable).
- **Vertex color = `TerrainGen.splat_skin`**, riding the SAME shared splat
  shader the streamer used (`data/shaders/terrain_splat.gdshader`), so
  the look is unchanged.
- **The whole-planet horizon**: a coarse static sphere mesh sampled from
  the same law once at boot (the current `GlobeShell` visual, re-enabled
  and re-sampled), so the horizon and any from-space view stay coherent.
  The near clipmap draws over it.

### 3a. Why this fixes the float

The fine inner rings (smallest cells, ~8 m at R=20 km) cover the ground
under the player and the authored structures near the boot. The drawn
surface there is the law to within **0.52 m** (measured, `probe_clipmap`
G1), so a structure seated on the law sits flush, and because the rings
are geometric (continuous doubling, no discrete face-level flip) the
transition to coarser ground is smooth -- **no band pop.** The measured
float was **~400 m at the 1.8 km harbor dock** on the streamer (a coarse
face-level sample of a carved shoreline); on the clipmap the harbor is
beyond the fine rings but the coarse rings sample the SAME law, so the
gap is a smooth LOD error, not a snapped band.

### 3b. Scale gate

The ring ladder constants (inner radius fraction, 150 m hysteresis, ~8 m
innermost cell) are tuned for the canon **20 km** planet. Below
`PLANET_RENDER_MIN_R` (1000 m) -- e.g. the R=100 prototype bench sphere
that several probes boot -- the clipmap re-centres every step on a 628
m-circumference sphere, which the receipts (`probe_clipmap` +
`probe_stream_flow_100m` at R=100) proved still correct; there is no
fallback renderer anymore. This is the same planet-scale line the world's
other gates use.

## 4. Public surface (the renderer's API)

`globe_world` and the probes talk to the renderer through a small API:

| member | meaning on the clipmap |
|---|---|
| `configure(radius, target_edge, parent)` | build the ring ladder under `parent` |
| `terrain_on` / `terrain_on_flag()` | the law is active (always true at planet scale) |
| `world_seed` | the heightfield seed (same source as the streamer) |
| `update(player_pos) -> Dictionary` | hysteresis + budgeted build tick; returns `{face, loaded, unloaded, active, ms}` |
| `build_all() -> int` | synchronous full build (boot + probes); returns wall-clock ms |
| `walk_surface_h(dir)` | the walk law (law + rock caps) -- UNCHANGED, the ground truth |
| `terrain_h(dir)` | the bare heightfield |
| `is_loaded(face)` / `current_face` | the icosa face under the player (for the boot gate + truth line) |
| `active_faces()` | the icosa face the clipmap is centred on |
| `triangle_count()` / `patch_count()` / `visible_patch_count()` | clipmap tri/ring census |
| `pending_jobs()` / `mesh_pending()` / `prop_pending()` | the build queue depth (drain seams) |
| `lane_stats()` | `{pending, lanes}` (build-lane census) |
| `async_shutdown()` | clears the build queue (no worker lanes) |
| `face_changed`, `patch_loaded`, `patch_unloaded` | emitted on ring build / face change |

The **walk law is not touched**: the player, props, and structures keep
riding `TerrainGen` (probe_ground_law_audit pins it). The clipmap only
changes what is DRAWN.

## 5. The switch

`globe_world.terrain_render` (`"clipmap"`, read from
`synmergia/world/terrain_render`) selects the renderer in
`_setup_clipmap`. The clipmap is the SOLE terrain path: any other
value logs a warn and falls back to `"clipmap"`. The legacy
`globe_terrain_streamer.gd` was deleted once every probe read the
shared surface (section 11a).

Probes read only the shared surface (`update`, `build_all`,
`triangle_count`, `active_faces`, `ground_meshes`, `pending_jobs`,
`prop_layer`) against the clipmap.

## 6. Acceptance gates

`probe_clipmap` (exit 0, ALL PASS):

1. **G1** drawn-vs-law < 1 m in the fine rings (player + hall + 80/140 m
   out) -- measured **0.52 m**.
2. **G1b** far-field drawn-vs-law < 6 m (400 m / 1 km / 2.5 km) -- the
   coarse rings sample the same law.
3. **G2** triangle count constant across a 2.5 km walk -- **10,240**.
4. **G3** ring boundaries share `SEG` vertex directions (stitch).
5. **G4** walk law == terrain law at spawn (the law is untouched).
6. **G5** budgeted tick < 40 ms incl. a re-centre -- measured **7 ms**.

Plus: `probe_ground_law_audit` ALL PASS (walk law untouched);
`probe_starter_village`, `probe_world_shape_ground` ALL PASS;
`probe_globe_world` ALL PASS (scale gate routes the R=100 bench to the
streamer).

## 7. Open items

- Per-vertex color memo sizing (bound the sector cache for the clipmap).
- Whether the coarse horizon sphere needs its own LOD rings for the
  from-space view (currently one static sample).
- ~~Decommissioning the streamer + its skirt/hot-reload machinery once the
  clipmap is the only path (a later cleanup round).~~ **DONE** (11a steps
  4-5): every streamer-internal probe was retargeted and
  `globe_terrain_streamer.gd` is deleted. `terrain_render` is a
  compatibility read that warns + falls back to `"clipmap"`.
- The **ground-law cold cost** (section 8) is the real ceiling: at ~390 µs
  per fresh fused sample the clipmap's cold build is ~2 s even after the
  S6 parallel build. Caching + hysteresis hide it, but shrinking the law
  itself (prd-ground-sample.md) would help every consumer.
- The **cold build is parallel now** (S6): `build_all` derives the cap +
  rings on a bounded worker pool and installs meshes on the main thread.
  The incremental `update()` tick stays SERIAL on purpose -- it must run
  inside the frame budget (L3), and its rows are already chunked against
  the deadline (probe_clipmap G5 pins < 40 ms; it is now ~5 ms).

- **The zone spawn rung reads the clipmap's promise, not its internals.**
  Placement (prd-world.md sec. 2d) streams enemies by proximity on a
  throttled `reconcile`, reading only the shared `walk_surface_h`/
  `terrain_height` law -- so it is honest under either renderer and never
  assumes the fine ground extends past the player-centred rings. Spawn
  positions are deterministic (key-seeded scatter), so server and clients
  agree without sharing the clipmap's per-client LOD state.

## 8. Slow systems found this round (fix candidates)

The clipmap work measured the ground law directly and turned up several
systems whose cost is worth attacking. These are NOT required for the
clipmap to ship (it hides them behind the memo); they are listed here so
the next round can pick them up. None is a "big arch" change -- each is a
local fix -- but the user asked for anything slow to be recorded here.

| # | system | measured | why it is slow | fix candidate |
|---|---|---|---|---|
| S1 | `TerrainGen.splat_skin` | **674 µs** cold | re-derives `skin_classes` (which itself calls the biome law) AND `climate_temperature`, AND `hydro_water_surface`, AND `terrain_height`, AND `road_state_at` -- several of those overlap with what the caller already computed. | Let callers pass the already-known height/water-table in (the clipmap already has `h`); split the "cheap" limbs (snowline, road tint) from the "expensive" ones (water surface, crag noise) and cache each limb on its own quantized key. |
| S2 | `TerrainGen.climate_biome_id` | **318 µs** cold | calls `terrain_height` + `hydro_water_surface`, both of which re-enter the expensive water/climate stack. | Same pattern: compute once per sector and memoize the *pair* `(biome, water_surface)` together, since they share inputs. |
| S3 | `TerrainGen.water_table_raw` | **167 µs** cold | runs `_vnoise` twice + `climate_moisture` + `_terrain_height_base`; the moist/height inputs are re-derived by callers. | Memoize on the sector (already does) but ALSO expose a batch form so a mesh pass gets the whole row in one call (fewer per-call overheads). |
| S4 | `TerrainGen.river_channel` | **111 µs** cold | IS sector-cached (`_channel_cache`), so only the first call per sector pays; the cost is the inner loop -- every river spec × every segment × 3 slerp samples, no bounding early-out. | Add a coarse bounding test (skip specs whose nearest endpoint is > the river's angular radius away) before the segment loop. |
| S5 | The memo itself (`SectorCache`) | ~2 µs hit | fine, but the clipmap keys height and color separately, so a vertex costs two lookups. | One combined `(height, skin)` memo entry per quantized direction halves the lookups. |
| S6 | Cold boot derive | **~2.0 s** (was ~3 s) | the boot `build_all()` derives every ring vertex cold (no memo warm yet). | **SHIPPED**: (a) the vertex skin is resolved ONCE per distinct vertex, not once per emission (the ring quad pass emits each shared vertex up to 6x); (b) `build_all` fans the cap + each ring onto a bounded worker pool (cores-sized) and installs the meshes on the main thread (the streamer's derive/apply split; the law is thread-safe). Bit-identical geometry, 1.5x faster cold. Still ~2 s because the cold ground-sample (~390 us) IS the cost. |
| S7 | Streamer `_patches` machinery | 3945 lines | seams/skirts/hot-reload exist only because a face swaps wholesale. | **SHIPPED**: `globe_terrain_streamer.gd` deleted; the clipmap is the sole path (11a step 5). |

### 8b. Resolutions (2026-11-04)

The ground-law rounds (prd-ground-sample.md sections 6c/6d) resolved the
S1-S6 candidates below. Recorded here so the table is not re-worked:

| # | status | what closed it |
|---|---|---|
| S1 `splat_skin` | **RESOLVED** | `splat_skin_from(GroundSample, ...)` reads the precomputed sample (height, temperature, water surface, crag, road) instead of re-deriving; `splat_skin` is now a thin wrapper. Cold 674 -> ~226 us (most of the rest is the `waterfall_seam_at` scan, itself bounded in 6c). |
| S2 `climate_biome_id` | **RESOLVED** | folded into the fused `GroundSample` (`biome_id` is a field, computed once per sector); the public entry reads the memo. |
| S3 `water_table_raw` | **RESOLVED** | memoized on the sector AND its inputs (`climate_moisture`, `_terrain_height_base`) are the cached/memoized forms; a fresh sample now pays 2.14 calls / 1.15 hits (measured), down from the full re-derivation. |
| S4 `river_channel` | **RESOLVED** | `RiverSpec.bound_ang` + `_river_spec_far()` (a per-spec angular bound; 6c) and the same for `waterfall_seam_at` (`seam_bound_ang`). |
| S5 combined memo | **PARTIAL** | the fused `GroundSample` is ONE cache entry carrying height + skin, so a vertex no longer keys height and color separately (the S5 goal). The per-field caches remain for the non-fused public entry points. |
| S6 cold boot derive | **RESOLVED** | S6 parallel build PLUS the 6c/6d law shrinks: cold build 2004 -> ~780 ms (2.6x). The cold sample itself fell 389 -> ~290 us (`ground_sample` ~196 us + splat ~28 us + overhead). |
| S7 streamer `_patches` | open | decommission the streamer once the clipmap is the only path (section 7). |

**New (6d):** `road_height_override` was the LAST per-vertex scan without
a bound -- `RoadSpec.probe_pts` (the precomputed node + slerp-third set)
+ `bound_pts`/`bound_ang` (the checkpoint early-out) closed it: cold
81 -> 7 us. See prd-ground-sample.md section 6d.

**Measured redundancy (instrumented `SectorCache`, partial clipmap
build): 675,904 `get_value` calls at a 90.6% hit rate.** Nearly all of
those are the SAME quantized direction re-entering a different sub-law
within one vertex derive -- the dedup is real, but it is paid for one
key build + lock + LRU probe at a time. This is the number the
`GroundSample` refactor (`prd-ground-sample.md`) is meant to collapse.

**The big-arch question (SCOPED):** S1-S4 are all
the same shape -- a "derive the ground at a direction" law where each
public entry point re-runs its neighbours. The structural fix is a single
`GroundSample` struct computed once per quantized direction (height,
water table, biome, skin, road) and memoized together, with every public
function becoming a field read. That is a real refactor of `terrain_gen`,
so it is scoped in **`prd-ground-sample.md`** (design + a staged,
bit-identical plan) -- not done here.

## 9. The prop layer (v2 -- the world is bare without it)

### 9.1 The gap (measured)

> **RESOLVED (11a steps 1-5).** This section records the ORIGINAL gap; the
> port is shipped: `PropLayer` owns every prop family and the legacy
> streamer is deleted. The measurements below are the historical
> before/after, kept as the rationale for the chunk-addressed design.

The clipmap is the DEFAULT renderer (`synmergia/world/terrain_render`,
default `"clipmap"`; the world boots at 20 km so the scale gate never
fires). It draws the ground MESH and nothing else. **Every prop law
still lives in the legacy streamer** (`globe_terrain_streamer.gd`):
trees + species variants + vines (`_spawn_trees` / `_apply_tree_sites`),
rocks + scree collars (`_spawn_rocks`), climbable boulders
(`_spawn_boulders`), the nine detail kinds (`_spawn_detail_props`:
ore, cattail, bush, tuft, flower, mushroom, mycelium, shell, wrack),
and the grass field (`_spawn_grass_field`). The clipmap's `prop_pending()`
is a stub returning `0`.

Measured on the live globe (a full tree walk of `world_root`):
- **default (clipmap):** `{}` -- zero `Tree`/`Rock`/`Grass`/`Mushroom`
  nodes anywhere. The starter plains read as bare colored terrain.
- **streamer (pinned):** 229 trees, 49 rocks, 6 boulders, 2 grass fields,
  2120 detail instances.

The streamer was never ported because its prop laws are FACE-addressed
(20 icosa triangles, 4 live) and the clipmap is RING-addressed (polar
rings re-centred on the player). Porting the laws one-for-one into the
clipmap would be wrong twice over: the ring lattice moves under the
player (props would re-derive and pop on every re-centre), and the laws
would be trapped in the clipmap, unavailable to the underworld, the
moon, or any future renderer.

### 9.2 The design: a chunk-addressed `PropLayer` (renderer-agnostic)

Props become a THIRD system, independent of both renderers, addressed by
a stable **prop chunk** -- a quantized direction cell. A chunk is a PURE
FUNCTION of `(world_seed, chunk_key)`:

```
chunk_key  = a TERRAIN face (0..19, `IcosahedralFaces.face_for_direction`)
             + a barycentric subdivision cell at PROP_CHUNK_DEPTH -- the
             SAME addressing the streamer's site law already uses, so a
             chunk key is a stable integer with no float seam cracks.
             (NB the codebase's namespace note: `SpatialFragmenter`'s
             "vertex" field is the 0..11 icosa VERTEX, not the 0..19
             terrain face -- pick the right one; do not mix them.)
chunk_data = SeedChain.derive_seed([world_seed], "props/<ruleset>/<chunk_key>")
           -> the ordered prop instance list (kind, dir, scale, yaw, species...)
```

A chunk's content re-derives byte-identically on every machine and every
boot (the same content-hash discipline the terrain already uses). This
buys, for free, the four properties the prop system needs:

- **Independently derivable** -- no shared state, so a chunk derives on a
  worker thread (the clipmap's own S6 worker-pool law).
- **Cacheable** -- an LRU on `chunk_key` (the `SectorCache` pattern);
  overlapping re-derives hit at ~2 us.
- **Streamable** -- load chunks within `PROP_RADIUS` of the viewer,
  unload beyond `PROP_RADIUS + hysteresis`. Player-independent identity:
  two players near the same chunk share the derived content.
- **Renderer-agnostic** -- the clipmap, the streamer, the underworld, and
  the moon all consume the SAME layer; a renderer swap no longer touches
  props at all.

### 9.3 Why chunk-addressed (not face- or ring-addressed)

| addressing | owner today | why it is wrong for props |
|---|---|---|
| icosa FACE | streamer | coarse (20 faces, 4 live); props rebuild wholesale per face; LOD flips pop the whole face's scatter; tied to the icosa grid, awkward for polar rings. |
| polar RING | clipmap | rings RE-CENTRE on the player, so a prop's address changes as the player walks -- props would pop and re-derive on every re-centre. Fatal. |
| **CHUNK** | (new) | stable, player-independent, matches how an MMO streams content around many viewers at once; a chunk is the natural unit for caching, budgeted build, and (later) server authority. |

### 9.4 The density + LOD law (ported, data-driven)

- **Density per biome** -- port the `_DETAIL_BUDGETS` table, the tree
  count ladder (the band-scaled `rng.randi_range` asks), and the species
  gate (`TerrainGen.tree_species_at`). Density is DATA (per-band tables),
  not code, so the underworld/moon declare their own.
- **Distance LOD** -- near chunks: real `Node3D` props with colliders +
  harvest registration (the interactive band); far chunks: batched
  `MultiMesh` (trunks + canopies + tufts, the streamer's `BatchedTrunks`
  pattern); beyond `PROP_RADIUS`: not derived at all.
- **Budgeted build** -- the same L3 law the clipmap uses: a per-frame
  prop budget, near chunks first, chunked against an absolute deadline so
  no frame stalls.
- **The decorative salt** -- preserve the FIELD-2 split: decorative bands
  (canopies, grass) mix a session salt so nature recombines between days;
  anchored culture (harvest nodes, quest anchors) derives from the world
  seed alone so depletion/respawn ownership survives.

### 9.5 The prop taxonomy (the port surface)

One `PropLayer` with a per-kind builder registry (the `BiomeBand.Family`
enum becomes the real dispatch key -- see 10.3). Ports, keeping the
existing SHARED mesh registry (`_shared_prop_cyl` / `_shared_prop_sphere`,
the quantized-key dedup):

| family | kinds | collider | harvest |
|---|---|---|---|
| TREE | trunk + species canopy + vine hangs | trunk yes | no (vines pure paint) |
| ROCK | rock + scree collar | yes | no |
| BOULDER | climbable squat ellipsoid + rim collar | yes | no |
| DETAIL | ore, cattail, bush, tuft, flower, mushroom, mycelium, shell, wrack | ore yes | ore/kelp/pearl yes |
| GRASS | MultiMesh blade field | no | no |

### 9.6 Colliders, harvest, persistence

- Near props carry `PropCollider` (trunk bodies block + join the
  climbable group; canopies stay intangible).
- Harvest nodes register through `HarvestService.register_node` with
  STABLE ids: `hs_<chunk_key>_<idx>` (the streamer's `hs_<face>_<idx>`
  discipline, chunk-keyed instead of face-keyed) so a chunk reload
  re-claims the SAME node identity -- depletion/respawn ownership survives
  a re-stream.
- Prop IDENTITY is seed-derived (stable); harvest DEPLETION is
  service-side (already). No prop state enters the world save.

### 9.7 The seat contract: a renderer OWNS the drawn surface (2026-12-01)

Props were seated at `radius + ground_height(dir)` while the clipmap draws
its mesh at `radius + draw_lift + ground_height(dir)` (the main world's
0.52 m `TILE_LIFT`). A 0.5 m error is invisible on a trunk and decisive
for a blade of grass: the reported "I have not seen trees or rocks on the
starter plains" was, for the ground cover, every tuft and flower buried --
the trunk and bush bases sat under the mesh (the "layers collide" report).

THE CONTRACT, one owner per side:

- The RENDERER states where its surface is (`GlobeClipmap.draw_lift`) and
  pushes it into the prop layer (`_prop_layer.ground_lift = draw_lift`).
- The PROP LAYER adds `ground_lift` at every seat it computes, so a prop
  lands on the drawn surface, not on the bare law. The layer never guesses
  a lift; with no renderer wiring `ground_lift` stays 0 and it seats on the
  law (correct for a world whose geometry rides the base shell -- the
  underworld).
- A surface that is not walkable ground refuses ground cover: standing
  water above `WATER_MARGIN` (0.08 m) rejects trees, rocks and boulders
  (shallow-water plants stay legal). `test_prop_ground_agreement.gd` pins
  both sides plus negative controls.

A prop is now a thing ON the drawn ground; a tuft floating 0.5 m above it
is the same class of bug in the other direction.

### 9.8 The draw-call wall (2026-12-01)

A chunk's discrete props are individual `MeshInstance3D` nodes (3-5 per
tree, 2-3 per detail) while grass and tufts are one `MultiMesh` each.
Measured on the wasm/SwiftShader client: ~110 chunks x 9 details x ~3
meshes of unbuffered draws pushed a frame past 10 s, and tripling
`DETAIL_DENSITY_KM2` made the client unusable while tripling the *grass*
count over the same area cost nothing (one draw call per chunk). So:

- Detail/large-prop DENSITY is bounded by draw calls, not triangles, until
  those families are batched. Keep the authored detail bands as they are;
  raise them only with a batch behind them.
- Grass and tufts are batched already -- their density is cheap and is the
  right lever for "the ground is bare".
- The next structural win is a tree/detail `MultiMesh` batch per chunk
  (trunks + canopies as two buffered draws), which is what would let the
  near-field tree count rise without the wall.

The loose-stone family (2026-12-01) is the first family designed INSIDE the
law: `stone_density(biome)` (per km2, `TerrainProvider.STONE_DENSITY_KM2`)
derives into the chunk's `stones` list and builds ONE `MultiMesh` per chunk,
so the pebble/scree layer is cheap the way grass is. It exists because the
authored per-face rocks are landmark-sized (a handful per face) and never
show up on a plain -- "there are no rocks on the starter plains" was
literally true. Its seat goes through `PropLayer.stone_seat_radial()`, the
single owner of the formula (`radius + ground_lift + terrain h + half-bury`),
so the batch and the receipts cannot drift.

## 10. Multi-world terrain: the ground-provider seam (v2)

### 10.1 The coupling to break

`globe_clipmap.gd` hardcodes the main world's ground law: `preload(.../
terrain_gen.gd)` at line 38, `TerrainGen.terrain_height`, `TerrainGen.
SPAWN_CENTER`, `TerrainGen.rock_top_height`. The underworld
(`globe_underworld.gd`) and the moon (`globe_moon.gd`) do not use
`TerrainGen` at all -- each builds a bare `SphereMesh` + `SphereShape3D`
(a flat ball): no heightfield, no biomes, no water, no props. They are
globes with no terrain.

### 10.2 The design: a `GroundProvider` interface

Extract a small interface every world's ground law implements, and have
the clipmap take a PROVIDER in `configure()` instead of preloading
`TerrainGen`:

```
GroundProvider:
  ground_sample(dir)        -> {height, biome_id, biome_weights, ...}
  walk_height(dir)          -> float   # height + walk-over caps
  rock_top_height(dir, ...) -> float
  sea_level()               -> float
  water_surface(dir)        -> float   # -1e9 = none
  spawn_center()            -> Vector3
  biome_density(biome_id)   -> int     # the prop ask table
```

`TerrainGen` becomes the provider for `world_id = "main"` (its public
statics already ARE this interface -- the extraction is mostly a thin
adapter). The clipmap, the prop layer, the walk law, and the water law
all read the provider, so the SAME clipmap renders any globe.

### 10.3 The underworld + moon get real terrain

Both are 2 km / 1.2 km globes. They already have the pieces to become
real worlds:

- **The underworld already has a band system.** `BiomeBand`
  (`data/biomes/`, `world_id`-filtered) declares five bands with count,
  radii, palette, and a `Family` enum -- but `globe_underworld.gd`
  hardcodes five builders by band id and **never reads `.family`**. The
  provider's `biome_density` + the prop layer's family dispatch make
  `BiomeBand` the real data law it was written to be.
- **The moon declares a crater pool** (`data/oceans/
  ocean_lunar_crater.tres`, "The Builder's Pool") that `globe_moon.gd`
  never builds -- a data-vs-build gap the provider's `water_surface`
  closes.
- **Authored geography must move out of `TerrainGen`.** `SPAWN_CENTER`,
  `LAKE_CENTER`, `ISLAND_CENTER`, `SUN_PANS_*`, and the polar caps are
  main-world constants. Each globe's authored geography belongs in its
  `WorldData` (or its provider), so the moon's crater and the
  underworld's lava lake/cistern are declared per world, not inherited.

### 10.4 What stays main-world-only

The `terrain_backend_id` seam (`backend_sundered.gd` composes over
`TerrainGen._natural_raw`) stays as-is -- it is a MAIN-world authored
override. Other worlds get their own provider, not a backend over
`TerrainGen`.

## 11. The streamer's retirement order

Retiring the streamer FIRST would delete all flora (it holds the only
prop system) and strand 14 streamer-internal probes. The safe order:

1. **Extract** the prop laws into `PropLayer` (renderer-agnostic).
2. **Wire the clipmap** to consume `PropLayer` -- parity receipts.
3. **Migrate the underworld/moon** onto the provider + prop layer.
4. **Retarget the 14 streamer-internal probes** to the shared surface
   (`probe_prop_density`, `probe_biodiversity_v7`, the continent/flow
   probes) so they test the new layer, not the dead internals.
5. **Delete** `globe_terrain_streamer.gd` (3945 lines: skirts, seams,
   hot-reload graft -- all existence-proof of the face-swap model the
   clipmap retired).

Each step is independently shippable and gated; no step leaves the world
without flora.

### 11a. Progress (2026-11-04)
- **Step 3e (density + the grass carpet) -- DONE (2026-11-13).** The prop
  port shipped the FAMILIES but not the VOLUME: the scatter read sparse. Density
  is the one art knob and it is DATA (per biome, in the provider), so this round
  tuned it and added the missing family. `TREE_DENSITY_KM2` ~2.5x,
  `DETAIL_DENSITY_KM2` ~3x. NEW family: the GRASS CARPET -- a per-biome
  `GRASS_DENSITY_KM2` + a `grass_density(bid)` seam on `GroundProvider` (default
  0 = bare); `PropLayer._derive_grass` derives a dense blade field and
  `_build_grass_batch` paints it as ONE MultiMesh per chunk (the retired
  streamer's tuft law), session-salted (decorative, not anchored culture),
  bounded by `GRASS_PER_CHUNK_CAP`. The underworld glow meadow opts in; the moon
  stays pristine regolith. NEW prop kinds: `KIND_CACTUS` (dry bands) + `KIND_FERN`
  (wood bands). Instances: `InstancePropKit` ~2x + a flower kind. The
  spawn-plains census went trees 49 -> 76, detail 311 -> 869, grass 0 -> 13,627
  over the same 110 chunks. Receipts: `probe_prop_layer` (A11 grass carpet + A12
  kind ladder), `probe_prop_density`, `probe_instance_props`, `probe_perf_budget`.

- **Step 1 (extract) -- DONE.** `PropLayer` owns trees/rocks/boulders/details
  and now the DEEP family too: the Sundered Sea's kelp shelf + pearl trench
  (`GroundProvider.deep_beds()`, receipt `probe_deep_garden`).
- **Step 2 (wire clipmap) -- DONE.** The clipmap consumes `PropLayer`; the
  prop layer reads a `GroundProvider`, never `TerrainGen`.
- **Step 3 (underworld/moon) -- DONE.** `UnderworldProvider` +
  `MoonProvider` back the clipmap + prop layer; `BiomeBand.family` is the
  real dispatch (receipt `probe_conjured_ground`).
- **Step 3b (instances) -- DONE (option 2).** Instanced rooms do NOT boot a
  globe: `arena_instance.gd` builds a sealed flat room (a `PlaneMesh` floor +
  `BoxShape3D` slab) in its own local frame, so `PropLayer`'s globe-addressed
  chunks cannot ride it. Shipped the local-frame sibling instead:
  `core/world/instance_prop_kit.gd` -- a deterministic, seed-derived
  (`SeedChain`), mode-aware scatter of NON-COLLIDING decoration (tufts /
  bushes / stones) over the flat floor. It reads a room as a slice of its
  biome, keeps the bout center + every team spawn + the solid cover clear,
  and never touches the wall -- the fight is unchanged. The arena calls it
  at the end of `_build_room` (receipts `probe_instance_props` +
  `probe_arena_instance`). The provider-backed option (1) stays reserved for
  if instances ever become open terrain. Dungeons share the sealed-room
  shape (no dedicated room scene today); when one lands, it calls the same
  kit.
- **Step 3c (water + road deck + chart-LOD) -- DONE (2026-11-28).** The
  streamer's two remaining DRAWN laws are now the clipmap's: standing water
  above the sea line (a second mesh surface, `_add_water` / `_water_arrays_for`,
  provider `water_surface` + `water_tint`) and the raised road deck
  (`_build_deck`, provider `road_spec`), both culled to the drawn reach and
  rebuilt on re-centre. A sea-line guard stops the sheet double-drawing the
  WaterShell ocean (the streamer's sheet had this flaw; the opaque shell hid
  it). The Penrose chart-LOD overlay moved OUT of the streamer branch in
  `globe_world._setup_clipmap` and wired on the clipmap path too (the gate
  stayed OFF by default -- redundant decoration beside the Penrose ground
  backend). Receipts: `probe_clipmap` G6 (wet sheet builds / dry yields none)
  + G7 (deck quads > 0).
  **SUPERSEDED (2026-11-13): the chart-LOD overlay + the `backend_penrose`
  ground backend were REMOVED** (A4 -- no live consumer; see
  `labs/clipmap-fold-survey.md` A4). The `core/frame/math` Penrose/pentagrid
  math island stays.
- **Step 3d (water unification -- WaterKit) -- DONE (2026-11-29).** The
  PHYSICS of water was always shared (`OceanVolume` + `OceanService.tick_swimmer`),
  but the VISIBLE water was hand-rebuilt per site (crater disc, cistern disc,
  lava disc) and the moon never ticked swimmers. Two halves now match the
  one-sampler law: (1) `core/world/water_kit.gd` is the RENDER TWIN of
  `OceanService` (sibling of `instance_prop_kit.gd`) -- `build_pool` /
  `build_from_volume` read the SAME `OceanVolume` the swim law reads and draw
  the translucent disc (never a collider; the volume is the truth). The
  underworld cistern + lava lake call it. (2) RADIAL water: `ocean_volume.gd`
  gained `waterline_is_radial` + `surface_radius` + `pool_dir` +
  `pool_angular_radius` (the existing `floor_is_radial` handles the rock), so a
  big crater/river can be a bounded spherical sea; `OceanService.volume_at` /
  `sample_depth` read the bounded cap. The moon's Builder's Pool is now a
  GIGANTIC radial inland sea (radius 1188 about the moon's center, rock 980,
  208 m deep, a 0.305 rad shore) drawn by the SHARED clipmap standing-water
  sheet, and `globe_moon._process` ticks every visitor through the one
  sampler in the world-root-local frame. Receipts: `probe_ocean` 47,
  `probe_swim` 20, `probe_conjured_ground` 29, `probe_clipmap` G6.
- **Step 4 (retarget probes) -- DONE.** Every streamer-internal probe now
  reads the shared surface: `probe_prop_density` / `probe_biodiversity_v7` /
  `diag_detail_kinds` census the `PropLayer`, `probe_mesh_surface_enum` /
  `probe_perf_budget` read the clipmap ladder (`ground_meshes()` /
  `build_all()` / `update()`), `probe_world_boot_speed` dropped the
  streamer-internal PROMOTE leg for the clipmap build, and the historical
  `dev_temp` / `dev2` diagnostics (`field2_salt_probe`, `pans_render_probe`,
  `wildflower_drift_probe`, `budget_diag`) were retargeted to `PropLayer`.
  The world receipts now live in `game/tools/diagnostics/receipts/`.
- **Step 5 (delete streamer) -- DONE.** `globe_terrain_streamer.gd` (3945
  lines) is deleted; nothing references it. The clipmap is the SOLE terrain
  renderer.

## 12. The scale law (what an online MMO needs)

The chunk is not just a rendering convenience -- it is the unit the whole
online pipeline wants:

- **Determinism as the network law.** A chunk is a pure function of the
  seed, so the SERVER and every CLIENT derive identical props without
  shipping prop data. Authority over harvest/interaction rides the
  existing service path (HarvestService ids); the world ships only the
  seed.
- **Streaming around MANY viewers.** Unlike the streamer's single-viewer
  face LOD, chunks stream around every player independently; the LRU
  serves overlapping viewers from one derive.
- **Cost is bounded by radius, not by world size.** Derive + build cost
  scales with `PROP_RADIUS`/chunk, constant regardless of how large the
  planet is -- the property the clipmap already has for the mesh.
- **Batching is the draw-call law.** The mass of props is `MultiMesh`
  (one draw per kind per chunk); real nodes only for the interactive
  near band. `visibility_range` (Godot's built-in) can fade the far
  batches without a per-frame CPU pass.
- **The seed cache is shared with the ground.** Props read the same
  `GroundSample` / sector cache the mesh does, so a chunk's prop derive
  and its ground derive share memoized samples.

**Landed (2026-11-04): the chunk is now the multi-iso index's spatial
axis.** The Julia orchestrator (`srv/julia-bridge/`, reached by
`MultiIsoService`) indexed entities only at the coarse 0..11 icosahedral
VERTEX. It now also indexes the EXACT canonical chunk (`chunk_axis`,
`chunk_at`, `GET /chunk/:c`, `chunk_key` on `/register` + `/intersect`),
derived by the SAME `PropChunk.chunk_for_dir` the prop layer uses, so the
server holds the cell a client derives. `MultiIsoService.query_chunk` /
`query_chunk_at_dir` read it and admin `/chunk` prints the sender's
canonical cell + its occupants -- the index's read side, live and
speaking the canonical layer's addressing (`labs/prd-perf-bridges.md`
Facet 5).

**Landed (2026-11-17): a gameplay consumer.** The chunk read is wired
into gameplay interest through `ChunkInterest`
(`game/core/services/chunk_interest.gd`) and the player-facing `/nearby`
command: a body's canonical cell is derived with the SAME
`PropChunk.chunk_for_dir`, the index answer (server-side roster) is
reconciled against the local `EntityInterest` physics truth scoped to
the cell's angular radius, and the index degrades honestly when the
sidecar is down. Receipt: `game/tests/test_chunk_nearby.gd`.

## 13. Build plan (parallelisable across the existing lanes)

The work splits cleanly along the existing subagent-lane pattern
(`labs/lanes/`), with the parent owning the shared interfaces:

| lane | scope | touches |
|---|---|---|
| **PARENT** | `GroundProvider` interface + `PropLayer` skeleton + `PropChunk` addressing + the density/LOD law. The shared seam everything else consumes. | `globe_clipmap.gd`, new `prop_layer.gd`, `terrain_gen.gd` (adapter) |
| **LANE A** | Port the prop taxonomy (trees/species/vines, rocks/scree, boulders) from the streamer into `PropLayer` builders + the shared mesh registry. **DONE** (2026-11-04): trees/species/rocks/boulders were in the fold; the three residual v7 laws -- vine hangs (TREE, wet-band canopy), scree collars (ROCK, rocky bands), boulder rim collars -- landed in `prop_layer.gd` (`_scree_for` / `_collar_for` at bucket time, hangs built under the canopy). Receipt `probe_prop_port_laws` 11/0. | new prop builder files |
| **LANE B** | Port the detail kinds + grass field + harvest registration (stable chunk-keyed ids). | new prop builder files, `harvest_service.gd` |
| **LANE C** | `UnderworldProvider` + wire `BiomeBand.family` dispatch + the lava lake/cistern as declared geography. | `globe_underworld.gd`, `biome_band.gd` |
| **LANE D** | `MoonProvider` + build the declared crater pool + the moon's own biome bands. **DONE** (2026-11-29, 11a step 3d): the crater is a gigantic radial inland sea drawn by the shared clipmap sheet, the moon ticks swimmers through the one sampler, and `WaterKit` (`core/world/water_kit.gd`) is the shared visible-water builder. The moon's inline biome consts remain (no `data/biomes/moon_*` files yet). | `globe_moon.gd`, `moon_provider.gd`, `ocean_lunar_crater.tres`, new `core/world/water_kit.gd` |
| **PARENT** (last) | Retarget the streamer-internal probes; delete the streamer. **DONE** (11a steps 4-5). | `game/tests/`, `globe_terrain_streamer.gd` (deleted) |

Gates at every step: `probe_clipmap` ALL PASS; a NEW `probe_prop_layer`
(family counts, determinism, chunk-keyed harvest ids, LOD parity);
`probe_ground_law_audit` ALL PASS; the underworld/moon receipts
(`probe_underworld`, `wilds_probe`) green on the provider path; zero
SCRIPT ERROR; lint + naming clean.


### 9.9 Batching landed, and the winding bug that hid the ground (2026-12-01)

Two structural findings from the same pass. The first is the batching the
9.8 wall asked for; the second is the reason no amount of density ever
made the world look right in the web client.

**Far/near partition + far batching.** `PropLayer` now splits a chunk by
its angular distance from the viewer: inside `NEAR_RADIUS_M` (220 m) it
emits the authored forms (trunk bodies, canopies, detail meshes) so the
near field keeps its silhouettes and colliders; outside it emits ONE
`MultiMesh` proxy per big detail kind (`FarTrunks`, `FarCanopies`) and the
loose stones stay a single batch either way. `_near_flags` records the
partition, `_promote_queue` re-emits a far chunk as near nodes the moment
the viewer walks into it -- nearest-first, interleaved with the normal
build loop inside the same `BUILD_BUDGET_MS`, so a promotion never stalls
a frame. Receipts: `probe_prop_layer` A15 (a far chunk paints as batches
and holds <= 8 nodes), A15b (node count), A16 (a far chunk promotes when
the viewer walks in); both A15/A16 are proven non-vacuous by forcing
`near = true` and watching them fail.

**Density is now a data knob.** `game/data/quality/q_low|q_medium|q_high.tres`
(schema `core/schemas/quality_profile.gd`, reader
`core/world/quality_tier.gd`, loaded by `DataService.load_quality()`)
carry four multipliers -- grass / detail / tree / stone. `PropLayer`
applies them at derive time and `QualityTier.auto_select()` picks a
profile from the draw surface (a phone gets `low`, a 1280x720 canvas
`medium`, a large desktop `high`). `test_quality_tier` asserts the low
band derives fewer props/stones than high on the same chunk.

**Tree/detail density doubled** (`TREE_DENSITY_KM2` grassland 30 -> 60,
forest 92 -> 160; `DETAIL_DENSITY_KM2` grassland 165 -> 330) because the
far half is now two draws per chunk instead of 3-5 nodes per tree. A weak
client scales the same tables down through `data/quality/` rather than a
second set of numbers in code.

**THE WINDING BUG (what the ground was missing).** Godot front faces are
CLOCKWISE, so a front triangle's right-hand normal `(b-a)x(c-a)` points
INTO the body. That is the owner's rule (`IcosahedralFaces.front_facing`)
and it is anchored on the engine's own primitive: a stock `SphereMesh`,
visible from outside under `cull_back`, reads 1024/1024 triangles inward
(`test_icosahedral_faces` fails first if that ever changes).

The clipmap carried THREE hand-written orders encoding two different ideas
of "front", and the surface under the spawn was one of the wrong ones. The
CAP FAN -- the disc directly under the player -- and the raised ROAD DECK
were back-facing; the RING quads were already front-facing. Symptoms: sky
colour underfoot, props standing in mid-air, and a far hemisphere's inside
poking above the horizon; a `cull_disabled` magenta skin made the near
field appear, and putting ring-order back makes it vanish again. The
vertex-level gates (G1..G7) read positions, not winding, so none of them
could see it -- and neither could `probe_terrain_planet`, whose reference
walk ignored `ARRAY_INDEX` and compared against a vertex soup (88/88, mean
-0.0000: noise with an arbitrary sign).

Fix: every ground, water and deck triangle now goes through `_tri()` ->
`IcosahedralFaces.front_order()`, so no build site spells an order and the
surfaces cannot drift apart again. Gates: `probe_clipmap` **G8** (every
drawn triangle a front face, 10406 / 0 back, covering ground + standing
water + cap), **G7b** (the road deck, 136 / 0), and
`probe_terrain_planet`, which reads the reference sphere INDEX-AWARE and
proves the instrument before the verdict.

**The terrain skin was never textured.** `terrain_splat.gdshader` samples
five tiles (`tex_grass/dirt/rock/sand/snow`) and NOTHING ever bound them,
so every vertex fell back to the unbound-sampler white -- the ground read
as a pale sheet with the shape of a landscape. `_skin_material()` now
binds `data/textures/terrain/*.png` (a missing tile keeps its own slot
pale instead of failing the boot).
