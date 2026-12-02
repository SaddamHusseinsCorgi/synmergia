# Data Authoring Baseline

This is the written baseline for authoring static content in Synmergia.
Static content lives as `.tres` resources under `game/data/<family>/`. If
you are an outside contributor adding a weapon, a potion, a quest, or a
gathering material, follow this document. Every rule here is checkable and
the gate at the end enforces most of it.

The Godot project root is `game/`. All paths below are relative to it
(`res://` == `game/`). The live world is the spherical globe
(`game/scenes/worlds/globe_world.gd`); the planar world is retired.

The world voice is the no-technology law: Synmergia is unpowered.
Everything is salvage, repair, or growth. Copy says woken, mended, grown,
salvaged. It never says tech, never says magic, and never names gods. See
`labs/prd-story.md`, `labs/prd-psy.md`, and the no-technology law in
`labs/prd-ancient-movers.md`.

## 0. The core / content boundary

The rule for every extraction pass: **`game/core/` owns how; `game/data/`
owns what.**

| Layer | Owns | Does not own |
|---|---|---|
| `game/core/` | schemas (`@export` shape, validation), services, loaders, algorithms, lifecycle | authored ids, prices, stats, spawn tables, clip maps, asset paths, catalogs |
| `game/data/` | `.tres` values, models, source art, brand, textures, shaders, catalogs, resolved paths | behavior, service logic, schema code |

A schema is not "definable content" in this sense. The `@export` surface stays
in `game/core/schemas/` so loaders and tools have a type to read; the record
that fills it lives in `game/data/`. Moving the schema into data would make
the loader depend on content, which is the boundary backwards.

The test for a new value: if a designer could change it without changing
behavior, it belongs in `game/data/`. If changing it changes an algorithm, a
protocol, or a security rule, it belongs in `game/core/`.

Current extraction:

- Gameplay values and catalogs are `.tres` records under `game/data/`; services
  resolve them through `DataService`, never through a second literal table.
- Models, brand, textures, and shaders live under `game/data/` and load from
  `res://data/...`. Every model is a `ModelData` record; actor data uses
  `model_id` and `DataService` resolves the asset (`labs/prd-models.md`).
- Balance records live under `game/data/balance/`; the service owns the math
  and reads the record. The running extraction ledger is
  [`labs/data-engine-separation.md`](./data-engine-separation.md).
- Security gate policy lives under `game/data/security/gates/` as
  `GateRuleData` records. They own the window, cap, interval, cost, block and
  observe flags, audit/escalation flags, QoS priority and role floors;
  `GateKeeper` and `GateService` own the admission math and reporting.
- `game/assets/` and `game/models/` are retired. Do not add a path, generator
  output, or doc reference that recreates them.
- The repo-root `/data` split is deferred. Until it happens, `game/data` is the
  single authored root, not a staging copy.

This boundary is what keeps the frame extractable: services and schemas can
ship without the game's content, and content can be re-authored without
rewriting a service.

---

## 1. The file skeleton

Every `.tres` in `game/data/` has the same three-part shape: a header
line, one `[ext_resource]` line binding the schema, then one `[resource]`
block.

```
[gd_resource type="Resource" script_class="Item" load_steps=2 format=3]

[ext_resource type="Script" path="res://core/schemas/item.gd" id="1"]

[resource]
script = ExtResource("1")
id = "res_iron_ore"
display_name = "Iron Ore"
description = "Raw iron, veined with rust. The forge wants it."
icon_path = "res://icons/resources/ore_iron.png"
item_category = 4
rarity = 0
stack_size = 100
sell_price = 2
buy_price = 6
weight = 0.5
```

Rules for the skeleton:

- The header is `[gd_resource type="Resource" script_class="<Schema>"
  load_steps=2 format=3]`. `script_class` names the schema's `class_name`.
- `script = ExtResource("1")` is the **first field** in `[resource]`.
- Use **4-space indentation**, never tabs. Tabs are for `.gd` source only.
  A `.tres` with tabs still parses, but it breaks the house style and this
  corpus is uniform.
- ASCII only. No smart quotes (`'` U+2019), no em-dashes (`-` U+2014), no
  emoji. They cause Godot import failures.
- `load_steps` counts the `[ext_resource]` entries plus one. One schema
  binding is always `load_steps=2`.
- Do not put blank lines inside the `[resource]` body.
- LF line endings.

---

## 2. The id / filename law

The id in the file is the file's basename without `.tres`. Filename == id,
always, for every prefixed family.

| Family dir (`game/data/`) | id prefix | Example |
|---|---|---|
| `resources/` | `res_` | `res_iron_ore` |
| `items/` | `item_` (misc) / `item_quest_` (quest tokens) | `item_ancient_coin` |
| `weapons/` | `wep_` | `wep_iron_axe` |
| `armors/` | `arm_` | `arm_iron_mail_chest` |
| `accessories/` | `acc_` | `acc_ring_first_light` |
| `consumables/` | `potion_` or a bare name | `potion_health_small`, `elixir_ironblood` |
| `recipes/` | `recipe_` | `recipe_iron_axe` |
| `loot_tables/` | `loot_` | `loot_wolf` |
| `quests/` | `quest_` | `quest_wolves_hunt` |
| `npc/` | `npc_` | `npc_blacksmith_village` |
| `zones/` | `zone_` | `zone_starter_plains` |
| `factions/` | `faction_` | `faction_human` |
| `territories/` | `terr_` | `terr_starter_plains` |
| `currencies/` | `currency_` | `currency_gold` |
| `mounts/` | `mount_` | `mount_plains_runner` |
| `vehicles/` | `veh_` | `veh_haven_ferry` |
| `content_packs/` | `pack_` | `pack_tide_season` |
| `hitbox_profiles/` | `hitbox_` | `hitbox_beast_medium` |
| `signs/` | `sign_` | `sign_the_awakening` |
| `acts/` | `act_` | `act_1_the_first_vault` |
| `mysteries/` | `mystery_` | `mystery_the_first_vault` |
| `gates/` | `gate_` | a ward gate |
| `security/gates/` | `gate_` | `gate_qos_chat` |
| `enemies/` | bare id, file keeps `enemy_` prefix | id `wolf` in `enemy_wolf.tres` |

Other families (dialogues, furnishings, biomes, oceans, thermals,
world_bosses, worlds, roads, targets, events, guards, hordes,
movement_profiles, status_effects, species, classes, titles,
achievements, npc_offerings, gateways, containers, roots) use bare or
schema-prefixed ids. When in doubt, copy a neighbour in the same folder.

Ids are unique across the whole repo. Grep before you name:

```
grep -rn 'id = "your_new_id"' game/data
```

---

## 3. Schemas

Each family binds one schema from `game/core/schemas/`. The schema's
`@export` list is the full set of fields the family may set. Fields are
written in the **same order** the schema exports them.

| Family | Schema |
|---|---|
| `resources/`, `items/`, `weapons/`, `armors/`, `accessories/`, `consumables/`, `furnishings/` | `item.gd` |
| `recipes/` | `recipe_data.gd` |
| `loot_tables/` | `loot_table.gd` |
| `quests/` | `quest_data.gd` |
| `npc/` | `npc_data.gd` |
| `npc_offerings/` | `npc_offering.gd` |
| `enemies/` | `enemy_data.gd` |
| `zones/` | `zone_data.gd` |
| `factions/` | `faction.gd` |
| `territories/` | `territory_data.gd` |
| `currencies/` | `currency_data.gd` |
| `mounts/`, `gliders/` | `mount_data.gd` |
| `vehicles/` | `vehicle_data.gd` |
| `content_packs/` | `content_pack_data.gd` |
| `balance/` | per-domain balance schemas (`ForgeBalanceData`, `BlackMarketData`) |
| `hitbox_profiles/` | `hitbox_profile.gd` |
| `signs/` | `sign_profile.gd` |
| `acts/` | `act_profile.gd` |
| `mysteries/` | `mystery_data.gd` |
| `status_effects/` | `status_effect_data.gd` |
| `dialogues/` | `dialogue_data.gd` |
| `biomes/` | `biome_band.gd` |
| `oceans/` | `ocean_volume.gd` |
| `thermals/` | `thermal_updraft.gd` |
| `weather_events/` | `weather_event_data.gd` |
| `world_bosses/` | `world_boss_data.gd` |
| `worlds/` | `world_data.gd` |
| `movement_profiles/` | `movement_profile.gd` |
| `targets/` | `target_schema.gd` |
| `roads/` | `road_data.gd` |
| `events/` | `event_data.gd` |
| `guards/` | `guard_data.gd` |
| `containers/` | `container_config_data.gd` |
| `security/gates/` | `gate_rule_data.gd` |

The two gate families are deliberately separate. `gates/` is the
`WardGateData` admin-key registry (`key_role`, `key_mounts`, `key_items`,
`opens`). `security/gates/` is the generic `GateRuleData` flood/security
policy family. Do not put a WardGateData record in `security/gates/`, or a
GateRuleData record in `gates/`.

A field you set that the schema does not declare is a **phantom**: Godot
silently drops it on load (`resource.get("field")` returns `null`). A
field the schema declares that no file sets is **dead**. Both are bugs to
report; fix the phantom, and only set the dead field where it is clearly
meant to carry a value.

### Closed phantoms (do not re-add)

A baseline sweep removed the last phantom fields from `game/data/`. They
were written into `.tres` files but never declared on the bound schema, so
Godot dropped every one of them and no code read them. Do not add them
back; if you want the behavior they seem to imply, declare a real field on
the schema and wire a reader first.

| Field | Family | Why it went |
|---|---|---|
| `npc_type` | `npc/` | `npc_data.gd` declares no such field. NPC role is carried by the `includes` offering refs (a vendor NPC references a `vendor`/`service` offering), not by a numeric type. |
| `shop_title` | `npc/` | Never declared, never read. A vendor's storefront name lives on its offering's `display_name` (for example `vendor_smithy_iron.tres`). |
| `services` | `npc/` | Never declared. The nearest reader (the minimap's vendor marker) reads `services` off a dict, not off `NPCData`, and even then looks for the literal `vendor`/`merchant` tokens the old data never used. |
| `description` | `guards/` | `guard_data.gd` declares `display_name` and `greeting_text`, not `description`. Guards are not shown in an item/NPC tooltip, so there was nowhere to read it. |
| `expansion_tiers` | `containers/` | `container_config_data.gd` holds expansion costs as the `DEFAULT_EXPANSION_COSTS` constant plus `SLOTS_PER_TIER`; it has no `expansion_tiers` field. The `.tres` dict was inert. |


### Item families in detail (`item.gd`)

`item.gd` serves seven item families. The `item_category` field picks the
family's meaning:

```
ItemCategory: 0 WEAPON, 1 ARMOR, 2 ACCESSORY, 3 CONSUMABLE,
              4 RESOURCE, 5 GEM, 6 EVENT, 7 FURNISHING, 8 MISC,
              9 SKILL_BOOK, 10 TABLET
```

So a resource is `item_category = 4`, a consumable `= 3`, misc/quest
goods `= 8`, furnishings `= 7`. Set `is_quest_item = true` and a
resolvable `quest_id` on quest tokens.

Equipment slots (`EquipSlot`): `0 NONE, 1 HEAD, 2 CHEST, 3 LEGS, 4 FEET,
5 GLOVES, 6 SHOULDERS, 7 MAIN_HAND, 8 OFF_HAND, 9 RING_1, 10 RING_2,
11 NECKLACE, 12 CLOAK, 13 BELT, 14 ARMS, 15 TABLET, 16 BREATHER,
17 RING_3 ... 24 RING_10, 25 NECKLACE_2, 26 NECKLACE_3, 27 BELT_2,
28 BELT_3, 29 CLOAK_2, 30 CLOAK_3`. `ARMS` is the bracer/armguard slot
(SHOULDERS stays pauldrons). Base records still author the first lane
(`RING_1`, `NECKLACE`, `BELT`, `CLOAK`); the extra lanes are the data
ceiling.

Accessory types (`AccessoryType`): `0 NONE, 1 RING, 2 NECKLACE,
3 BRACELET, 4 CLOAK, 5 BELT, 6 BREATHER, 7 UNDERWATER_HELM, 8 TABLET`.
Capes use `CLOAK`. A sealed HEAD helm carries `UNDERWATER_HELM`; its air
layer is separate: `BREATHER` items author `equip_slot = 16` and only
they resolve as `is_breather()`. A diving helm is HEAD armor and never
supplies air.

Accessory capacity is authored in
`data/balance/equipment_capacity.tres` (`EquipmentCapacityData`):
`ring_slots`, `amulet_slots`, `belt_slots`, `cloak_slots`. The live seed
is 2 / 1 / 1 / 1. Designers can raise those counts up to the appended
ceilings (10 / 3 / 3 / 3) without code; lowering a count spills overflow
to the bag on load rather than deleting gear.

Weapon types (`WeaponType`): `0 NONE, 1 SWORD, 2 AXE, 3 MACE, 4 DAGGER,
5 BOW, 6 CROSSBOW, 7 STAFF, 8 WAND, 9 SPEAR, 10 SHIELD, 11 LANCE,
12 SCYTHE, 13 RELIC`. A weapon must set a non-zero `weapon_type`.

Armor types (`ArmorType`): `0 NONE, 1 CLOTH, 2 LEATHER, 3 MAIL, 4 PLATE`.
An armor must set a non-zero `armor_type`.

Rarity (`Rarity`, sourced from `GameTier`): `0 COMMON, 1 RARE, 2 EPIC,
3 LEGENDARY, 4 MYTHIC`. `UNCOMMON` is retired (2026-11-14) and the ladder
is five rungs everywhere -- skills, items, titles, achievements.

Tablets (`acc_tablet_*` in `data/accessories/`) are equipment, not
consumables: `item_category = 10`, `accessory_type = 8`, `equip_slot = 15`.
Every tablet must author a nonzero `tablet_world_ward` (the core baseline);
`tablet_domain` picks the focus (`0 WORLD` generalist, then `1 HEAT,
2 COLD, 3 STORM, 4 MIASMA, 5 DEEP, 6 VOID`) and `tablet_domain_ward` adds
the focus-specific mitigation. `WorldHazard` is the hazard-key authority;
the sea's `drowning` tag normalizes to `deep`.

The starter is `acc_tablet_wayfarer`: common, WORLD focus, 3% / 2%
wards, `max_durability = 0`, `durability_loss_rate = 0`,
`soulbound = true`, `unique = true`, `bind_on_pickup = true`. It is
listed in `starter_kits.tres` under `guaranteed_items` so every role gets
it; `StarterKitService` equips it directly into the tablet socket (a full
bag cannot block it) and restores it on world entry if a character has
none. Do not author a starter tablet as a role row or as a 0/0 purse.

Purse law for items: `sell_price >= 0`, `buy_price >= 0`, and when
`buy_price > 0` then `sell_price < buy_price`. A `0 / 0` purse is legal
only for a quest item. Stack law: weapons and armors stack 1; resources
and consumables stack 2 or more; misc is free. Requirements stay inside
the item: `required_level <= item_level`.

### The material ladder

Resources climb a fixed ladder. Reuse these ids rather than inventing new
rungs:

- iron: `res_iron_ore` -> `res_iron_ingot` (plus `res_iron_grit`)
- golden: `res_ore_golden` -> `res_golden_ingot`
- silver: `res_ore_silver` -> `res_silver_ingot` (plus `res_silver_dust`)
- mythril: `res_ore_mythril` -> `res_mythril_ingot` (plus
  `res_mythril_shard`)
- starmetal: `res_ore_starmetal` -> `res_starmetal_ingot`
- organics and salvage: `res_timber`, `res_stone`, `res_slag`,
  `res_kelp_fiber`, `res_hemp_cord`, `res_sinew_thread`,
  `res_scale_plate`, `res_salvage_plate`, `res_conduit_wire`,
  `res_gloam_spore`, `res_shoal_pearl`, `res_abyss_pearl`

Gear follows the same metal rungs: copper -> iron -> silver -> golden ->
mythril -> starmetal. A `wep_`/`arm_`/`acc_` id names its rung.

Above the mined resource ladder the FORGE tiers keep climbing, and a
`wep_`/`arm_`/`acc_` id still names its tier:

- sunforged (mid-high country, ~L42+)
- skyforged (the long ascent / outer air, ~L52+)
- zenithforged (the last rung, the level cap: item_level =
  required_level = 60)

Zenithforged is the CAPSTONE: one weapon per original `WeaponType` (1..10),
one piece for each original armor slot (HEAD..SHOULDERS), one per original
accessory family (types 1..5), sourced through
`loot_zenith_reach`. There is nothing above it while the cap is 60; a
future cap raise appends a rung, it does not renumber this one.

---

## 4. Cross-reference rules

Every reference you write must resolve to a real `.tres` id. The gate
checks these; so does `game/tests/test_item_catalog.gd`.

- **Recipe** (`recipe_data.gd`): `station` is `0 NONE` (hand-craft), `1
  FORGE`, `2 WORKBENCH`, `3 ALCHEMY`. Every `item_id` in `inputs`,
  `output`, and `byproducts` must resolve to an item id. A crafted mount
  (a glider) is a legal output: it resolves in `data/gliders/`.

```
inputs = [{"item_id": "res_iron_ingot", "qty": 3}, {"item_id": "res_timber", "qty": 1}]
output = {"item_id": "wep_iron_axe", "qty": 1}
byproducts = [{"item_id": "res_slag", "qty": 1}]
```

- **Loot table** (`loot_table.gd`): every `entries[].item_id` must
  resolve. Skill-book ids of the form `book_<skill_id>_<tier>` are legal
  even though no file exists: `GroundLootService` expands them at runtime.

- **Quest** (`quest_data.gd`): `giver_npc_id` and `turn_in_npc_id` must
  name a real `data/npc/` id. `next_quest_id`, `previous_quest_id`, and
  `required_quests[]` must name real quest ids. Each objective's `target`
  must resolve against the catalog its credit bridge reads:

  | Objective type | target resolves against |
  |---|---|
  | 0 `KILL` | an enemy `display_name` in `data/enemies/` |
  | 1 `COLLECT` | an item `display_name` |
  | 4 `EXPLORE` | a `data/zones/` id |
  | 5 `TALK` | a `data/npc/` id |
  | 11 `RECORD_INSIGHT` | the literal `sky_insight` |
  | 12 `SWIM` | a `data/oceans/` id |
  | 13 `GLIDE` | the literal `glide_distance` |

  Objective dicts are inline:

  ```
  objectives = [{"id": "kill_wolves", "type": 0, "target": "Wolf", "count": 5}]
  ```

  KILL targets a display name, not an id. Register the quest in the
  matching `data/npc_offerings/*.tres` by adding its id to that offering's
  `quest_ids` array, and reference that offering from the NPC's
  `includes[]` so the quest board can reach it.

- **Offering** (`npc_offering.gd`): `catalog_items[].item_id` and
  `quest_ids[]` must resolve.

---

## 5. The gate

Run the data-naming lint. It is the law.

```
export PATH=/workspace/.tools/godot:$PATH
cd game
godot --headless --path . --script res://tests/test_data_naming_lint.gd
```

It must print `DATA NAMING LINT: 30 passed, 0 failed` and exit 0. The
lint covers prefix + filename==id for the prefixed families, enemy id
style, NPC `zone_id` refs, quest chain + giver/turn_in refs, quest
objective catalogs, offering `quest_ids`, dialogue `npc_id` refs, zone
NPC rosters, gateway refs, currency/mount/vehicle/pack prefixes,
mount/vehicle currency+faction+route refs, quest-item `quest_id` refs,
misc `item_` prefix, `model_id`/`scene_path` refs, hitbox profile refs
and species fairness, sky signs, acts, mysteries, and class skill refs.

The second gate is the item catalog:

```
godot --headless --path . --script res://tests/test_item_catalog.gd
```

It must print `ITEM CATALOG: 10 passed, 0 failed`. It covers the five item
families' identity + prefix law, the authored-words law (every item has a
`display_name` and `description`), icon convention (`res://icons/...`),
the purse law, the stack law, and the recipe bill.

Run the ONE parallel runner for a full sweep: `sh scripts/godot_test_runner.sh`
(add `-j N` for a job count). It is live and consolidated (see 2026-11-08).

---

## 6. Interop with the web Codex

The web Codex reads a generated snapshot of `game/data/*`. Regenerate it
with:

```
npm run sync:data
```

The snapshot lands at `src/data/godot_data.json`. That file is generated;
do not hand-edit it and do not commit a local regeneration. New `.tres`
in a synced family appear in the Codex on the next sync, so keep
`display_name` and `description` clean: they are the public face of the
entry.

---

## 7. Checklist before you open a PR

1. Filename == id; the id carries the family prefix; the id is unique.
2. Header matches the skeleton; `script = ExtResource("1")` is first.
3. 4-space indent, ASCII only, no interior blank lines, LF endings.
4. Fields are in schema export order; no phantom fields.
5. Every cross-reference resolves (recipe items, loot entries, quest
   giver/turn_in/objectives, offering quest_ids).
6. Copy is in the no-technology voice.
7. `test_data_naming_lint.gd` is 30 / 0 and `test_item_catalog.gd` is
   10 / 0.
