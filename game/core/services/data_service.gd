## DataService - Resource discovery and loading
## Scans data/ folder for .tres files and provides access by ID
extends Node


const SkillBook = preload("res://core/schemas/skill_book.gd")
const GameTier = preload("res://core/schemas/game_tier.gd")
const ActProfile = preload("res://core/schemas/act_profile.gd")
const MysteryData = preload("res://core/schemas/mystery_data.gd")
const Item = preload("res://core/schemas/item.gd")
const EnemyData = preload("res://core/schemas/enemy_data.gd")
const ModelData = preload("res://core/schemas/model_data.gd")
const BlackMarketData = preload("res://core/schemas/black_market_data.gd")
const StarterKitData = preload("res://core/schemas/starter_kit_data.gd")
const EquipmentCapacityData = preload("res://core/schemas/equipment_capacity_data.gd")
const EquipmentRuleData = preload("res://core/schemas/equipment_rule_data.gd")
const GateRuleData = preload("res://core/schemas/gate_rule_data.gd")
const AcademyBalanceData = preload("res://core/schemas/academy_balance_data.gd")
const HousingBalanceData = preload("res://core/schemas/housing_balance_data.gd")
const BoutRewardsData = preload("res://core/schemas/bout_rewards_data.gd")
const CombatBalanceData = preload("res://core/schemas/combat_balance_data.gd")
const BlessingBalanceData = preload("res://core/schemas/blessing_balance_data.gd")
const AgentSlotBalanceData = preload("res://core/schemas/agent_slot_balance_data.gd")
const CharacterClass = preload("res://core/schemas/character_class.gd")
const Species = preload("res://core/schemas/species.gd")
const Faction = preload("res://core/schemas/faction.gd")
const ZoneData = preload("res://core/schemas/zone_data.gd")
const TerritoryData = preload("res://core/schemas/territory_data.gd")
const EventData = preload("res://core/schemas/event_data.gd")
const FurnishingData = preload("res://core/schemas/furnishing_data.gd")
const NPCData = preload("res://core/schemas/npc_data.gd")
const StatusEffectData = preload("res://core/schemas/status_effect_data.gd")
const QuestData = preload("res://core/schemas/quest_data.gd")
const AchievementData = preload("res://core/schemas/achievement_data.gd")
const GatewayData = preload("res://core/schemas/gateway_data.gd")
const HordeData = preload("res://core/schemas/horde_data.gd")
const Skill = preload("res://core/combat/skill.gd")
var _skills: Dictionary = {}
var _items: Dictionary = {}

# Item subcategories
var _weapons: Dictionary = {}
var _armors: Dictionary = {}
var _accessories: Dictionary = {}
var _consumables: Dictionary = {}
var _resources: Dictionary = {}
var _misc: Dictionary = {}

var _enemies: Dictionary = {}
var _models: Dictionary = {}
## id -> balance record (data/balance/, per-domain schemas).
var _balance: Dictionary = {}
var _classes: Dictionary = {}
var _species: Dictionary = {}
var _factions: Dictionary = {}
var _zones: Dictionary = {}
var _territories: Dictionary = {}

var _currencies: Dictionary = {}
var _mounts: Dictionary = {}
var _vehicles: Dictionary = {}
var _movement_profiles: Dictionary = {}
var _hitbox_profiles: Dictionary = {}
## id -> LayerProfile (data/physics_layers/, named collision bits).
var _layer_profiles: Dictionary = {}
## id -> CalibrationTier (data/calibration/, the alignment substrate).
var _calibration: Dictionary = {}
var _signs: Dictionary = {}
var _acts: Dictionary = {}
var _mysteries: Dictionary = {}
var _events: Dictionary = {}
var _furnishings: Dictionary = {}
## id -> HouseData (data/houses/, the plot STRUCTURE tiers).
var _houses: Dictionary = {}
## id -> QualityProfile (data/quality/, the density band a weak client runs)
var _quality: Dictionary = {}
## Named places (the atlas). Identity only -- travel law lives in
## GatewayData, player pins in WaypointService.
var _landmarks: Dictionary = {}
## id -> WardGateData (data/gates/, the hard gate registry).
var _gates: Dictionary = {}
## id -> GateRuleData (data/security/gates/, the generic second gate).
var _security_gates: Dictionary = {}
var _npcs: Dictionary = {}
var _status_effects: Dictionary = {}
var _quests: Dictionary = {}
var _achievements: Dictionary = {}
var _gateways: Dictionary = {}
var _recipes: Dictionary = {}
var _titles: Dictionary = {}
var _hordes: Dictionary = {}
var _weather_events: Dictionary = {}
var _spawn_tables: Dictionary = {}


var _data_path: String = "res://data/"
var _loaded: bool = false

func _ready() -> void:
	load_all_data()

## Load all data from data/ folder
func load_all_data() -> void:
	if _loaded:
		return

	load_skills()
	load_items()
	load_enemies()
	load_models()
	load_balance()
	load_classes()
	load_species()
	load_factions()
	load_zones()
	load_territories()
	load_events()
	load_furnishings()
	load_houses()
	load_quality()
	load_landmarks()
	load_npcs()
	load_status_effects()
	load_quests()
	load_titles()
	load_achievements()
	load_gateways()
	load_hordes()
	load_weather_events()
	load_spawn_tables()
	load_currencies()
	load_mounts()
	load_vehicles()
	load_accessories()
	load_movement_profiles()
	load_hitbox_profiles()
	load_layer_profiles()
	load_signs()
	load_acts()
	load_gates()
	load_security_gates()
	load_mysteries()
	load_calibration()

	_loaded = true
	GameLog.info("DataService: Loaded all data")

## Scan directory for data resources. EXPORT-SAFE (S14-web): the
## exported pack converts .tres to .res + .tres.remap sidecars, so a
## by-extension scan finds NOTHING -- the boot showed "Loaded 0
## species" inside the web client. ResourceScan handles all forms
## and dedupes them; only the id extraction stays local.
const ResourceScan = preload("res://core/frame/srv/resource_scan.gd")

func _scan_directory(path: String, resource_type: String) -> Dictionary:
	var results := ResourceScan.load_dir(path, func(res: Resource, p: String):
		return _get_resource_id(res, p.get_file()))
	if results.is_empty() and DirAccess.open(path) == null:
		GameLog.warn("DataService: Cannot open directory: " + path)
	return results

## Load a single resource
func load_resource(path: String) -> Resource:
	var resource = load(path)
	if resource == null:
		GameLog.warn("DataService: Failed to load: " + path)
	return resource

## Extract ID from resource or filename
func _get_resource_id(resource: Resource, filename: String) -> String:
	if resource and resource.get("id") != null:
		return str(resource.get("id"))
	# Explicit if/else, NOT a ternary: GDScript binds
	# `base.length() - 5 if cond else 4` as `(base.length() - 5) if cond
	# else 4`, which silently returns literal 4 on the .res branch.
	var base: String = ResourceScan.resource_base(filename)
	return base.to_lower()

## Load skills + recipes (data/skills/, data/recipes/)
func load_skills() -> void:
	_skills = _scan_directory(_data_path + "skills", "skill")
	_recipes = _scan_directory(_data_path + "recipes", "recipe")
	GameLog.info("DataService: Loaded %d skills" % _skills.size())

## Load items from categorized subdirectories
func load_items() -> void:
	_items.clear()
	_weapons.clear()
	_armors.clear()
	_consumables.clear()
	_resources.clear()
	_misc.clear()

	var weapon_paths := _scan_directory(_data_path + "weapons", "item")
	_items.merge(weapon_paths)
	_weapons = weapon_paths
	var armor_paths := _scan_directory(_data_path + "armors", "item")
	_items.merge(armor_paths)
	_armors = armor_paths

	var consumable_paths := _scan_directory(_data_path + "consumables", "item")
	_items.merge(consumable_paths)
	_consumables = consumable_paths

	var resource_paths := _scan_directory(_data_path + "resources", "item")
	_items.merge(resource_paths)
	_resources = resource_paths

	# data/items/ holds every leftover item class: coins, quest tokens,
	# vanity, garbage loot. item_quest_* files are quest items (the
	# naming lint enforces their quest_id ref).
	var item_paths := _scan_directory(_data_path + "items", "item")
	_items.merge(item_paths)
	_misc = item_paths

	GameLog.info("DataService: Loaded %d items" % _items.size())

## Load enemies from data/enemies/
func load_enemies() -> void:
	_enemies = _scan_directory(_data_path + "enemies", "enemy")
	GameLog.info("DataService: Loaded %d enemies" % _enemies.size())

## Load model records from data/models/. ResourceScan is recursive, so
## the family directories are one registry; the .glb assets are not resources.
func load_models() -> void:
	_models = _scan_directory(_data_path + "models", "model")
	GameLog.info("DataService: Loaded %d models" % _models.size())

## Load balance records from data/balance/. Each record carries its own
## domain schema; the service consumes the record by id.
func load_balance() -> void:
	_balance = _scan_directory(_data_path + "balance", "balance")
	GameLog.info("DataService: Loaded %d balance records" % _balance.size())
	_install_scope_bands()

## Scope bands are read STATICALLY by combat (`ScopeBand` is autoload-free on
## purpose so script-mode probes resolve it), so the loader pushes the record
## into that cache here -- one install point. A missing or malformed record
## leaves the documented refusal band (single target, no sweep), never a
## partial ladder.
func _install_scope_bands() -> void:
	var record = _balance.get(ScopeBand.DATA_ID)
	if record is ScopeBandData and ScopeBand.install(record):
		GameLog.info("DataService: Installed scope band ladder (%d verbs)" % ScopeBandData.VERBS.size())
	else:
		GameLog.warn("DataService: scope band record missing or malformed; combat uses the single-target default band")

## How far the accessibility/agent world lane reaches (data/balance/a11y_exposure.tres).
## A missing or malformed record returns the schema default, never null: the
## bridge must keep working with its documented fallback reach.
func get_a11y_exposure() -> A11yExposureData:
	var record = _balance.get(A11yExposureData.DATA_ID)
	if record is A11yExposureData and record.is_valid():
		return record
	GameLog.warn("DataService: A11y exposure record missing or invalid; using the default reach")
	return A11yExposureData.new()

## The authored skill reach ladder (six verbs x six tiers).
func get_scope_bands() -> ScopeBandData:
	var record = _balance.get(ScopeBand.DATA_ID)
	if record is ScopeBandData:
		return record
	GameLog.warn("DataService: Scope band record not found")
	return null

## The in-game UI token set: type scale, spacing, radii, motion, font paths.
## A missing record is not an error -- the UI falls back to the schema
## defaults rather than rendering nothing -- but a malformed one is logged so
## a designer's typo is visible instead of silently ignored.
func get_ui_theme() -> UIThemeData:
	var record = _balance.get(UIThemeData.DATA_ID)
	if record is UIThemeData:
		var problems: PackedStringArray = record.validate()
		if not problems.is_empty():
			GameLog.warn("DataService: ui_theme record refused (%s); UI uses schema defaults" % ", ".join(problems))
			return UIThemeData.new()
		return record
	GameLog.warn("DataService: ui_theme record not found; UI uses schema defaults")
	return UIThemeData.new()

## The Fixer's roll board. The service owns the draw; this record owns tiers.
func get_black_market() -> BlackMarketData:
	var record = _balance.get("black_market")
	if record is BlackMarketData:
		return record
	GameLog.warn("DataService: Black market board not found")
	return null

## The role-keyed new-character grant tables.
func get_starter_kits() -> StarterKitData:
	var record = _balance.get("starter_kits")
	if record is StarterKitData:
		return record
	GameLog.warn("DataService: Starter kit tables not found")
	return null

## The data-authored accessory capacity table.
func get_equipment_capacity() -> EquipmentCapacityData:
	var record = _balance.get("equipment_capacity")
	if record is EquipmentCapacityData and record.is_valid():
		return record
	GameLog.warn("DataService: Equipment capacity record missing or invalid")
	return null

## The stateful equip gate's hotswap/report tuning. Structural identity
## remains code law; a missing record falls back to EquipmentRuleData defaults.
func get_equipment_rules() -> EquipmentRuleData:
	var record = _balance.get("equipment_rules")
	if record is EquipmentRuleData and record.is_valid():
		return record
	GameLog.warn("DataService: Equipment rules record missing or invalid; using defaults")
	return EquipmentRuleData.new()

## The Skill Academy price tables.
func get_academy_balance() -> AcademyBalanceData:
	var record = _balance.get("academy_balance")
	if record is AcademyBalanceData:
		return record
	GameLog.warn("DataService: Academy balance record not found")
	return null

## The housing economy price tables.
func get_housing_balance() -> HousingBalanceData:
	var record = _balance.get("housing_balance")
	if record is HousingBalanceData:
		return record
	GameLog.warn("DataService: Housing balance record not found")
	return null

## The bout/trial/royale payout table.
func get_bout_rewards() -> BoutRewardsData:
	var record = _balance.get("bout_rewards")
	if record is BoutRewardsData:
		return record
	GameLog.warn("DataService: Bout rewards record not found")
	return null

## The hit-table and baseline regen tuning.
func get_combat_balance() -> CombatBalanceData:
	var record = _balance.get("combat_balance")
	if record is CombatBalanceData and record.is_valid():
		return record
	GameLog.warn("DataService: Combat balance record not found or invalid")
	return null

## The Daily Class Blessing multipliers and effective-level bonus.
func get_blessing_balance() -> BlessingBalanceData:
	var record = _balance.get("blessing_balance")
	if record is BlessingBalanceData and record.is_valid():
		return record
	GameLog.warn("DataService: Blessing balance record not found or invalid")
	return null

## The agent slot sigil ladder.
func get_agent_slot_balance() -> AgentSlotBalanceData:
	var record = _balance.get("agent_slots")
	if record is AgentSlotBalanceData:
		return record
	GameLog.warn("DataService: Agent slot balance record not found")
	return null

## The shared payment provider SKU board.
func get_payment_sku_catalog() -> PaymentSkuCatalogData:
	var record = _balance.get("payment_skus")
	if record is PaymentSkuCatalogData:
		return record
	GameLog.warn("DataService: Payment SKU catalog not found")
	return null

## Load classes from data/classes/
func load_classes() -> void:
	_classes = _scan_directory(_data_path + "classes", "class")
	GameLog.info("DataService: Loaded %d classes" % _classes.size())

## Load species from data/species/
func load_species() -> void:
	_species = _scan_directory(_data_path + "species", "species")
	GameLog.info("DataService: Loaded %d species" % _species.size())

## Load factions from data/factions/
func load_factions() -> void:
	_factions = _scan_directory(_data_path + "factions", "faction")
	GameLog.info("DataService: Loaded %d factions" % _factions.size())

## Load zones from data/zones/
func load_zones() -> void:
	_zones = _scan_directory(_data_path + "zones", "zone")
	GameLog.info("DataService: Loaded %d zones" % _zones.size())

## Load territories from data/territories/. A territory groups zones and
## owns faction/guild control; ZoneData stays geography-only.
func load_territories() -> void:
	_territories = _scan_directory(_data_path + "territories", "territory")
	GameLog.info("DataService: Loaded %d territories" % _territories.size())

## Load events from data/events/
func load_events() -> void:
	_events = _scan_directory(_data_path + "events", "event")
	GameLog.info("DataService: Loaded %d events" % _events.size())

## Load furnishings from data/furnishings/. Item-scripted furnishings (the
## placeable furniture: chairs, fireplaces, craft stations) MERGE into
## _items like accessories do -- the purse carries them as plain
## Items, so placeable stations are bought/held/crafted goods. Pure
## FurnishingData entries stay furnishing-only.
func load_furnishings() -> void:
	var furnishing_paths := _scan_directory(_data_path + "furnishings", "furnishing")
	_furnishings = furnishing_paths
	var furnishing_items := 0
	for id in furnishing_paths:
		var furn = furnishing_paths[id]
		if furn != null and furn.get_script() != null and furn is Item:
			_items.merge({str(id): furn})
			furnishing_items += 1
	GameLog.info("DataService: Loaded %d furnishings (%d purse-carried items)" % [_furnishings.size(), furnishing_items])

## Load house STRUCTURE tiers from data/houses/ (the plot buildings
## HousingService.build_house raises). Unlike furnishings these are pure
## HouseData resources, never merged into _items.
func load_houses() -> void:
	_houses = _scan_directory(_data_path + "houses", "house")
	GameLog.info("DataService: Loaded %d house tiers" % _houses.size())


## Load the density bands from data/quality/ and install the one this client
## should run. The tier is picked from the draw surface (pixels + the OS
## mobile hint), not from a hardcoded default, so a phone browser gets the
## authored world at a third of the ground cover and a desktop keeps 1.0.
## A headless run (tests, server) installs HIGH: nothing is drawn, so the
## authored band is the honest answer.
func load_quality() -> void:
	_quality = _scan_directory(_data_path + "quality", "quality")
	var tier: String = QualityTier.HIGH
	var reason: String = "headless"
	if DisplayServer.get_name() != "headless":
		var sz: Vector2i = DisplayServer.window_get_size()
		var mobile: bool = OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")
		tier = QualityTier.auto_select(sz.x, sz.y, mobile)
		reason = "%dx%d%s" % [sz.x, sz.y, " mobile" if mobile else ""]
	var rec = _quality.get(tier)
	if rec == null:
		# A missing band is a data mistake: run the authored world, never a
		# half-installed one.
		tier = QualityTier.HIGH
		rec = _quality.get(tier)
	var mults := {}
	if rec != null:
		mults = {
			"grass": rec.grass_density_mult,
			"detail": rec.detail_density_mult,
			"tree": rec.tree_density_mult,
			"stone": rec.stone_density_mult,
		}
	QualityTier.install(tier, mults, reason)
	GameLog.info("DataService: Loaded %d quality bands; running '%s' (%s)" % [_quality.size(), QualityTier.id(), reason])


func get_quality_profiles() -> Dictionary:
	return _quality


func get_quality_profile(id: String) -> Resource:
	if _quality.has(id):
		return _quality.get(id)
	return null

## Load named places from data/landmarks/.
## A landmark is identity (name, direction, kind, zone); it is never travel
## and never a player pin. A travel-capable landmark names its gateway.
func load_landmarks() -> void:
	_landmarks = _scan_directory(_data_path + "landmarks", "landmark")
	GameLog.info("DataService: Loaded %d landmarks" % _landmarks.size())

## Load NPCs from data/npc/
func load_npcs() -> void:
	_npcs = _scan_directory(_data_path + "npc", "npc")
	GameLog.info("DataService: Loaded %d NPCs" % _npcs.size())

## Load currencies from data/currencies/
func load_currencies() -> void:
	_currencies = _scan_directory(_data_path + "currencies", "currency")
	GameLog.info("DataService: Loaded %d currencies" % _currencies.size())

## Load mounts from data/mounts/ + data/gliders/ (S12.4: a sewn
## glider is a mount -- MountKind.GLIDER, movement_glider -- and the
## craft/ride/ledger paths resolve it through the same get_mount
## door; no second registry to drift).
func load_mounts() -> void:
	_mounts = _scan_directory(_data_path + "mounts", "mount")
	_mounts.merge(_scan_directory(_data_path + "gliders", "mount"))
	GameLog.info("DataService: Loaded %d mounts (incl. gliders)" % _mounts.size())

## Load ward gates from data/gates/ (the hard gate registry).
func load_gates() -> void:
	_gates = _scan_directory(_data_path + "gates", "gate")
	GameLog.info("DataService: Loaded %d ward gates" % _gates.size())

## Load generic security gates from data/security/gates/. This is a
## different registry from the WardGateData hard gates above; keeping the
## two families separate prevents an admin-keying record from ever being
## interpreted as a flood rule (or the reverse).
func load_security_gates() -> void:
	_security_gates = _scan_directory(_data_path + "security/gates", "gate_rule")
	GameLog.info("DataService: Loaded %d security gate rules" % _security_gates.size())

## Load vehicles from data/vehicles/
func load_vehicles() -> void:
	_vehicles = _scan_directory(_data_path + "vehicles", "vehicle")
	GameLog.info("DataService: Loaded %d vehicles" % _vehicles.size())

## Load accessories (rings, necklaces, cloaks, belts) from data/accessories/.
## Merged into _items so inventory/equip paths see them as plain Items.
func load_accessories() -> void:
	var acc_paths := _scan_directory(_data_path + "accessories", "item")
	_items.merge(acc_paths)
	GameLog.info("DataService: Loaded %d accessories" % acc_paths.size())

## Load movement profiles from data/movement_profiles/.
func load_movement_profiles() -> void:
	_movement_profiles = _scan_directory(_data_path + "movement_profiles", "movement")
	GameLog.info("DataService: Loaded %d movement profiles" % _movement_profiles.size())

## Load hitbox profiles from data/hitbox_profiles/.
func load_hitbox_profiles() -> void:
	_hitbox_profiles = _scan_directory(_data_path + "hitbox_profiles", "hitbox")
	GameLog.info("DataService: Loaded %d hitbox profiles" % _hitbox_profiles.size())

## Load layer profiles from data/physics_layers/ (named collision bits).
func load_layer_profiles() -> void:
	_layer_profiles = _scan_directory(_data_path + "physics_layers", "physics")
	GameLog.info("DataService: Loaded %d layer profiles" % _layer_profiles.size())

func get_layer_profile(id: String) -> Resource:
	if _layer_profiles.has(id):
		return _layer_profiles.get(id)
	GameLog.warn("DataService: Layer profile not found: " + id)
	return null

func get_layer_profiles() -> Dictionary:
	return _layer_profiles

## Load calibration tiers from data/calibration/ (the alignment
## substrate, prd-industry-labs.md: time/space/state aligned to the
## Linux epoch, declared as data for the OSS frame).
func load_calibration() -> void:
	_calibration = _scan_directory(_data_path + "calibration", "calibration")
	GameLog.info("DataService: Loaded %d calibration tiers" % _calibration.size())

func get_calibration_tier(id: String) -> Resource:
	if _calibration.has(id):
		return _calibration.get(id)
	GameLog.warn("DataService: Calibration tier not found: " + id)
	return null

func get_calibration_tiers() -> Dictionary:
	return _calibration.duplicate()

## Load Sky Signs from data/signs/.
func load_signs() -> void:
	_signs = _scan_directory(_data_path + "signs", "sign")
	GameLog.info("DataService: Loaded %d signs" % _signs.size())

## Load Acts of the Concord Chronicle from data/acts/.
func load_acts() -> void:
	_acts = _scan_directory(_data_path + "acts", "act")
	GameLog.info("DataService: Loaded %d acts" % _acts.size())

## Load Chronicle mysteries from data/mysteries/.
func load_mysteries() -> void:
	_mysteries = _scan_directory(_data_path + "mysteries", "mystery")
	GameLog.info("DataService: Loaded %d mysteries" % _mysteries.size())

## Load status effects from data/status_effects/
func load_status_effects() -> void:
	_status_effects = _scan_directory(_data_path + "status_effects", "status_effect")
	GameLog.info("DataService: Loaded %d status effects" % _status_effects.size())

## Load quests from data/quests/
func load_quests() -> void:
	_quests = _scan_directory(_data_path + "quests", "quest")
	GameLog.info("DataService: Loaded %d quests" % _quests.size())

## Load titles from data/titles/
func load_titles() -> void:
	_titles = _scan_directory(_data_path + "titles", "title")
	GameLog.info("DataService: Loaded %d titles" % _titles.size())

## Load achievements from data/achievements/
func load_achievements() -> void:
	_achievements = _scan_directory(_data_path + "achievements", "achievement")
	GameLog.info("DataService: Loaded %d achievements" % _achievements.size())

## Load gateways from data/gateways/
func load_recipes() -> void:
	_recipes = _scan_directory(_data_path + "recipes", "recipe")
	GameLog.info("DataService: Loaded %d recipes" % _recipes.size())

## One recipe by id (data/recipes/*.tres, the catalog law). Typed
## loosely (the class_name registration is editor-side; script mode
## parses before globals register -- the RecipeData preloads fine).
func get_recipe(id: String):
	if _recipes.has(id):
		return _recipes.get(id)
	GameLog.warn("DataService: Recipe not found: " + id)
	return null

func get_all_recipes() -> Array:
	return _recipes.values()

func load_gateways() -> void:
	_gateways = _scan_directory(_data_path + "gateways", "gateway")
	GameLog.info("DataService: Loaded %d gateways" % _gateways.size())

## Load horde event configs from data/hordes/
func load_hordes() -> void:
	_hordes = _scan_directory(_data_path + "hordes", "horde")
	GameLog.info("DataService: Loaded %d horde configs" % _hordes.size())

## Load weather-triggered event configs from data/weather_events/
## (the WeatherEventData content pipeline — designers author the
## sun->sword law as .tres, not code). Catalog keys on the resource's
## id field, callers may pass the file-stem form (weather_<id>), same
## normalization as get_horde.
func load_weather_events() -> void:
	_weather_events = _scan_directory(_data_path + "weather_events", "weather")
	GameLog.info("DataService: Loaded %d weather event configs" % _weather_events.size())

## Load zone spawn tables from data/spawn_tables/ (the zone spawn rung:
## the authored enemy ladder's in-world placement). Keyed on the
## resource's id field, callers may pass the file-stem form
## (spawn_<id>), same normalization as get_horde.
func load_spawn_tables() -> void:
	_spawn_tables = _scan_directory(_data_path + "spawn_tables", "spawn")
	GameLog.info("DataService: Loaded %d spawn tables" % _spawn_tables.size())

## Get methods. Returns SkillSchema (the .tres class); the return type
## must be SkillSchema -- the global class_name Skill (combat) shadowed
## the intended annotation here, which made every actual load a
## runtime type error once this path was finally exercised.
func get_skill(id: String) -> SkillSchema:
	if _skills.has(id):
		return _skills.get(id)
	GameLog.warn("DataService: Skill not found: " + id)
	return null

func get_item(id: String) -> Item:
	if _items.has(id):
		return _items.get(id)
	# Handle dynamically-generated SkillBook IDs (book_<skill_id>_<tier>)
	if id.begins_with("book_"):
		return _create_skill_book_from_id(id)
	GameLog.warn("DataService: Item not found: " + id)
	return null

func get_enemy(id: String) -> EnemyData:
	if _enemies.has(id):
		return _enemies.get(id)
	GameLog.warn("DataService: Enemy not found: " + id)
	return null

func get_model(id: String) -> ModelData:
	if _models.has(id):
		return _models.get(id)
	GameLog.warn("DataService: Model not found: " + id)
	return null

func get_all_models() -> Dictionary:
	return _models.duplicate()

func get_character_class(id: String) -> CharacterClass:
	if _classes.has(id):
		return _classes.get(id)
	GameLog.warn("DataService: CharacterClass not found: " + id)
	return null

func get_species(id: String) -> Species:
	if _species.has(id):
		return _species.get(id)
	GameLog.warn("DataService: Species not found: " + id)
	return null

func get_faction(id: String) -> Faction:
	if _factions.has(id):
		return _factions.get(id)
	GameLog.warn("DataService: Faction not found: " + id)
	return null

func get_currency(id: String) -> CurrencyData:
	if _currencies.has(id):
		return _currencies.get(id)
	GameLog.warn("DataService: Currency not found: " + id)
	return null

func get_all_currencies() -> Array:
	return _currencies.values()

func get_mount(id: String) -> MountData:
	if _mounts.has(id):
		return _mounts.get(id)
	GameLog.warn("DataService: Mount not found: " + id)
	return null

func get_gate(id: String) -> WardGateData:
	if _gates.has(id):
		return _gates.get(id)
	GameLog.warn("DataService: Ward gate not found: " + id)
	return null

func get_all_gates() -> Dictionary:
	return _gates

func get_security_gate_rule(id: String) -> GateRuleData:
	if _security_gates.has(id):
		return _security_gates.get(id)
	GameLog.warn("DataService: Security gate rule not found: " + id)
	return null

func get_security_gate_rules() -> Dictionary:
	return _security_gates

func get_all_mounts() -> Dictionary:
	return _mounts

func get_vehicle(id: String) -> VehicleData:
	if _vehicles.has(id):
		return _vehicles.get(id)
	GameLog.warn("DataService: Vehicle not found: " + id)
	return null

## All scheduled vehicles (the walk-up dock seam iterates ROUTES, not
## ids: a pin resolves to the boat whose route_gateways names it --
## no pin-to-boat lookup table to drift). S16.10.
func get_all_vehicles() -> Array:
	return _vehicles.values()

func get_movement_profile(id: String) -> MovementProfile:
	if _movement_profiles.has(id):
		return _movement_profiles.get(id)
	GameLog.warn("DataService: Movement profile not found: " + id)
	return null

func get_hitbox_profile(id: String) -> HitboxProfile:
	if _hitbox_profiles.has(id):
		return _hitbox_profiles.get(id)
	GameLog.warn("DataService: Hitbox profile not found: " + id)
	return null

func get_hitbox_profiles() -> Dictionary:
	return _hitbox_profiles

func get_sign(id: String) -> SignProfile:
	if _signs.has(id):
		return _signs.get(id)
	GameLog.warn("DataService: Sign not found: " + id)
	return null

func get_signs() -> Dictionary:
	return _signs

func get_act(id: String) -> ActProfile:
	if _acts.has(id):
		return _acts.get(id)
	GameLog.warn("DataService: Act not found: " + id)
	return null

## All authored acts sorted by id (act_1... -> act_2... -> act_3...):
## stable order for the almanac's Chronicle block.
func get_acts() -> Dictionary:
	return _acts

func get_mystery(id: String) -> MysteryData:
	if _mysteries.has(id):
		return _mysteries.get(id)
	GameLog.warn("DataService: Mystery not found: " + id)
	return null

func get_mysteries() -> Dictionary:
	return _mysteries


## Resolve the hitbox profile id for a playable character species.
## FAIRNESS RULE (species PvP): every playable species resolves to ONE
## shared profile so no species spawns with a bigger hitbox than
## another. Set `fair_ids` (ids already known to be fair, e.g. all
## species agreeing on hitbox_player) to assert consistency; a species
## deviating from the group logs a fairness error and falls back to the
## group's profile.
func resolve_player_hitbox_profile(species_id: String, fair_ids: Dictionary = {}) -> HitboxProfile:
	var profile_id := "hitbox_player"
	if fair_ids.has("__profile_id"):
		profile_id = str(fair_ids["__profile_id"])
	var sp = get_species(species_id)
	if sp != null:
		var requested = sp.get("hitbox_profile_id")
		if requested != null and not str(requested).is_empty():
			if not fair_ids.is_empty() and str(requested) != profile_id:
				GameLog.error("DataService: SPECIES HITBOX FAIRNESS VIOLATION: species '%s' requests '%s' but playable species share '%s' -- forcing shared profile" % [species_id, str(requested), profile_id])
			else:
				profile_id = str(requested)
	return get_hitbox_profile(profile_id)


## Single resolution path for creature hitboxes: an explicit
## hitbox_profile_id on the data wins; otherwise EnemyData.animation_set
## hints the body plan (wolf -> quadruped beasts, slime -> spheres,
## dummies -> their own tiny profile) and humanoids fall back to
## hitbox_humanoid. No per-consumer fallback code anywhere else.
func get_creature_hitbox_profile(data) -> HitboxProfile:
	var explicit = data.get("hitbox_profile_id") if data != null else null
	if explicit != null and not str(explicit).is_empty():
		return get_hitbox_profile(str(explicit))
	var anim_set = data.get("animation_set") if data != null else null
	match str(anim_set):
		"wolf", "beast", "quadruped":
			return get_hitbox_profile("hitbox_beast_medium")
		"slime":
			return get_hitbox_profile("hitbox_blob")
		_:
			return get_hitbox_profile("hitbox_humanoid")

func get_movement_profiles() -> Dictionary:
	return _movement_profiles


## Single resolution path for rideable/driveable movement: an explicit
## movement_profile_id on the MountData/VehicleData wins; otherwise the
## mount's kind derives it (GROUND->quadruped, FLYING->aerial,
## AQUATIC->aquatic, GLIDER->glider) and vehicles fall back to
## movement_mechanical. No per-consumer fallback code anywhere else.
func get_mount_movement_profile(mount) -> MovementProfile:
	var explicit = mount.get("movement_profile_id") if mount != null else null
	if explicit != null and not str(explicit).is_empty():
		return get_movement_profile(str(explicit))
	if mount != null and mount.get("script") != null and str(mount.get("script").resource_path).ends_with("mount_data.gd"):
		var kind = mount.get("kind")
		var derived: String = "movement_quadruped"
		match int(kind):
			1: derived = "movement_aerial"    # MountKind.FLYING
			2: derived = "movement_aquatic"   # MountKind.AQUATIC
			3: derived = "movement_leviathan" # MountKind.SPACE (R44; movement_lunar is S16.4's Lunar Settler)
			4: derived = "movement_glider"    # MountKind.GLIDER (sewn wing)
			_: derived = "movement_quadruped" # MountKind.GROUND
		return get_movement_profile(derived)
	return get_movement_profile("movement_mechanical")

func get_zone(id: String) -> ZoneData:
	if _zones.has(id):
		return _zones.get(id)
	GameLog.warn("DataService: Zone not found: " + id)
	return null

func get_event(id: String) -> EventData:
	if _events.has(id):
		return _events.get(id)
	GameLog.warn("DataService: Event not found: " + id)
	return null

func get_furnishing(id: String) -> Resource:
	if _furnishings.has(id):
		return _furnishings.get(id)
	GameLog.warn("DataService: Furnishing not found: " + id)
	return null

func get_house(id: String) -> Resource:
	if _houses.has(id):
		return _houses.get(id)
	GameLog.warn("DataService: House not found: " + id)
	return null

func get_all_houses() -> Array:
	return _houses.values()

func get_landmark(id: String) -> Resource:
	if _landmarks.has(id):
		return _landmarks.get(id)
	GameLog.warn("DataService: Landmark not found: " + id)
	return null

func get_all_landmarks() -> Array:
	return _landmarks.values()

func get_npc(id: String) -> NPCData:
	if _npcs.has(id):
		return _npcs.get(id)
	GameLog.warn("DataService: NPC not found: " + id)
	return null

func get_status_effect(id: String) -> StatusEffectData:
	if _status_effects.has(id):
		return _status_effects.get(id)
	GameLog.warn("DataService: StatusEffect not found: " + id)
	return null

func get_quest(id: String) -> QuestData:
	if _quests.has(id):
		return _quests.get(id)
	GameLog.warn("DataService: Quest not found: " + id)
	return null

func get_gateway(id: String) -> GatewayData:
	if _gateways.has(id):
		return _gateways.get(id)
	GameLog.warn("DataService: Gateway not found: " + id)
	return null

## Horde event config lookup (data/hordes/*.tres). The HordeDataResolver
## probes for this hook after its convention paths, so catalog-driven
## consumers (and the /horde trigger command's listing) share one source.
## The catalog keys on the resource's id field ("vault_seal"), but
## callers may pass the file-stem form ("horde_vault_seal") -- the
## prefix is normalized away so both naming styles resolve.
func get_horde(id: String):
	var cid := id.strip_edges().trim_prefix("horde_")
	if _hordes.has(cid):
		return _hordes.get(cid)
	if _hordes.has("horde_" + cid):
		return _hordes.get("horde_" + cid)
	GameLog.warn("DataService: Horde config not found: " + id)
	return null

func get_all_hordes() -> Array:
	return _hordes.values()

func get_weather_event(id: String):
	var cid := id.strip_edges().trim_prefix("weather_")
	if _weather_events.has(cid):
		return _weather_events.get(cid)
	if _weather_events.has("weather_" + cid):
		return _weather_events.get("weather_" + cid)
	GameLog.warn("DataService: Weather event config not found: " + id)
	return null

func get_all_weather_events() -> Array:
	return _weather_events.values()

func get_spawn_table(id: String):
	var sid := id.strip_edges().trim_prefix("spawn_")
	if _spawn_tables.has(sid):
		return _spawn_tables.get(sid)
	if _spawn_tables.has("spawn_" + sid):
		return _spawn_tables.get("spawn_" + sid)
	GameLog.warn("DataService: Spawn table not found: " + id)
	return null

func get_all_spawn_tables() -> Array:
	return _spawn_tables.values()

## Get all of a type
func get_all_skills() -> Array:
	return _skills.values()

## Every class-agnostic "general" skill (required_class == ""), id-sorted
## for a deterministic skillbar. These are the shared verbs every class
## starts with, ahead of its own kit.
func get_general_skills() -> Array:
	var out: Array = []
	for sk in _skills.values():
		if str(sk.required_class) == "":
			out.append(sk)
	out.sort_custom(func(a, b): return str(a.id) < str(b.id))
	return out

func get_all_items() -> Array:
	return _items.values()

func get_all_enemies() -> Array:
	return _enemies.values()

func get_all_classes() -> Array:
	return _classes.values()

func get_all_species() -> Array:
	return _species.values()

func get_all_factions() -> Array:
	return _factions.values()

func get_all_zones() -> Array:
	return _zones.values()

func get_territory(id: String) -> Resource:
	if _territories.has(id):
		return _territories.get(id)
	GameLog.warn("DataService: Territory not found: " + id)
	return null

func get_all_territories() -> Array:
	return _territories.values()

func get_all_events() -> Array:
	return _events.values()

func get_all_furnishings() -> Array:
	return _furnishings.values()

func get_all_npcs() -> Array:
	return _npcs.values()

func get_all_status_effects() -> Array:
	return _status_effects.values()

func get_all_quests() -> Array:
	return _quests.values()

func get_achievement(id: String) -> AchievementData:
	if _achievements.has(id):
		return _achievements.get(id)
	GameLog.warn("DataService: Achievement not found: " + id)
	return null

func get_all_titles() -> Array:
	return _titles.values()


func get_all_achievements() -> Array:
	return _achievements.values()

func get_all_gateways() -> Array:
	return _gateways.values()

## Reload data (for development)
func reload_all() -> void:
	_loaded = false
	_skills.clear()
	_items.clear()
	_weapons.clear()
	_armors.clear()
	_consumables.clear()
	_resources.clear()
	_misc.clear()
	_enemies.clear()
	_models.clear()
	_balance.clear()
	_classes.clear()
	_species.clear()
	_factions.clear()
	_zones.clear()
	_territories.clear()
	_events.clear()
	_furnishings.clear()
	_npcs.clear()
	_status_effects.clear()
	_quests.clear()
	_achievements.clear()
	_gateways.clear()
	_titles.clear()
	_security_gates.clear()
	load_all_data()

## Reload specific category
func reload_category(category: String) -> void:
	match category:
		"skills":
			_skills.clear()
			load_skills()
		"items":
			_items.clear()
			_weapons.clear()
			_armors.clear()
			_consumables.clear()
			_resources.clear()
			_misc.clear()
			load_items()
		"enemies":
			_enemies.clear()
			load_enemies()
		"models":
			_models.clear()
			load_models()
		"balance":
			_balance.clear()
			load_balance()
		"classes":
			_classes.clear()
			load_classes()
		"species":
			_species.clear()
			load_species()
		"factions":
			_factions.clear()
			load_factions()
		"currencies":
			_currencies.clear()
			load_currencies()
		"mounts":
			_mounts.clear()
			load_mounts()
		"vehicles":
			_vehicles.clear()
			load_vehicles()
		"zones":
			_zones.clear()
			load_zones()
		"territories":
			_territories.clear()
			load_territories()
		"npcs":
			_npcs.clear()
			load_npcs()
		"status_effects":
			_status_effects.clear()
			load_status_effects()
		"quests":
			_quests.clear()
			load_quests()
		"achievements":
			_achievements.clear()
			load_achievements()
		"gateways":
			_gateways.clear()
			load_gateways()
		"security_gates":
			_security_gates.clear()
			load_security_gates()
		_:
			GameLog.warn("DataService: Unknown category: " + category)

## Get counts
func get_counts() -> Dictionary:
	return {
		"skills": _skills.size(),
		"items": _items.size(),
		"enemies": _enemies.size(),
		"models": _models.size(),
		"balance": _balance.size(),
		"classes": _classes.size(),
		"species": _species.size(),
		"factions": _factions.size(),
		"zones": _zones.size(),
		"npcs": _npcs.size(),
		"currencies": _currencies.size(),
		"mounts": _mounts.size(),
		"vehicles": _vehicles.size(),
		"status_effects": _status_effects.size(),
		"quests": _quests.size(),
		"achievements": _achievements.size(),
		"gateways": _gateways.size(),
		"security_gates": _security_gates.size()
	}

## Construct a SkillBook from a loot-table item_id string (book_<skill_id>_<tier>).
## tier names: common/rare/epic/legendary/mythic -> upgrade_level 1..5.
func _create_skill_book_from_id(item_id: String) -> Item:
	var parts := item_id.split("_")
	if parts.size() < 3:
		return null
	var tier_str := parts[parts.size() - 1]
	var skill_id := "_".join(parts.slice(1, parts.size() - 1))
	if not GameTier.is_valid(tier_str):
		return null
	var upgrade_level: int = GameTier.level_of(tier_str)

	# Mirror SkillAcademyService's catalog gate: a book only exists for an
	# UPGRADABLE skill, so a signature id resolves to no item at all.
	var skill: SkillSchema = _skills.get(skill_id)
	if skill == null or not skill.upgradable:
		return null
	var display_name: String = skill.display_name

	return SkillBook.create(skill_id, upgrade_level, display_name)
