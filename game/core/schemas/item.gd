## Item - Equipment and consumable definition
## Base schema for all items
extends Resource
class_name Item

const StatId = preload("res://core/schemas/stat_id.gd")
const WorldHazard = preload("res://core/schemas/world_hazard.gd")

enum ItemCategory {
	WEAPON,       # Swords, bows, staves, daggers
	ARMOR,        # Head, chest, legs, feet, gloves, shoulders
	ACCESSORY,    # Rings, necklaces, belts, cloaks
	CONSUMABLE,   # Potions, food, scrolls, reagents
	RESOURCE,     # Crafting materials, gathering
	GEM,          # Socketable gems, crafting ingredient
	EVENT,        # Limited time event items
	FURNISHING,     # Housing items, furniture, decorations
	MISC,          # Everything else (quest items, vanity, garbage loot)
	SKILL_BOOK,   # Skill book: consumes to upgrade a skill
	TABLET        # World-ward equipment (mitigates authored hazards)
}

enum WeaponType {
	NONE,
	SWORD,
	AXE,
	MACE,
	DAGGER,
	BOW,
	CROSSBOW,
	STAFF,
	WAND,
	SPEAR,
	SHIELD,
	## The long-blade family: 1H lances are the short couched variant,
	## 2H lances the reach/charge weapon. Spear remains the thrown/pike
	## family; keeping them separate lets each author its own identity.
	LANCE,
	## 2H reaping blade. No 1H variant by design (the off-hand belongs to
	## a dagger or focus in that posture).
	SCYTHE,
	## Healer focus: a 1H or 2H relic whose weapon band feeds healing
	## power instead of physical attack. The band is the healing min-max.
	RELIC
}

## What the weapon's authored band feeds. A physical weapon rolls into
## attack power; a magical staff/wand rolls into spell power; a relic rolls
## into healing power. This is how one Item field becomes the three lanes
## without a second damage table.
enum WeaponDamageType {
	PHYSICAL,
	MAGICAL,
	HEALING
}

## Shield families. A normal shield is the 1H weapon + shield posture;
## a wrist shield straps to the arm and is the only off-hand legal beside a
## two-handed weapon. The wrist family is deliberately lesser in play.
enum ShieldType {
	NONE,
	NORMAL,
	WRIST
}

enum ArmorType {
	NONE,
	CLOTH,
	LEATHER,
	MAIL,
	PLATE
}

enum AccessoryType {
	NONE,
	RING,
	NECKLACE,
	BRACELET,
	CLOAK,       ## capes ride this family; the slot's read name is CLOAK
	BELT,
	BREATHER,    ## S14.4: the water accessory class (air x N + grace +N m;
	## stats own speed is untouched -- gear owns air, the
	## MovementProfile owns speed, orthogonal or soup)
	UNDERWATER_HELM, ## sealed HEAD armor identity; a helm is not the air layer
	TABLET       ## world-ward equipment; equip_slot TABLET
}

## The one game-wide five-rung scale (GameTier). No `uncommon` -- that
## rung was removed so items, skills, titles, and achievements all use
## the same common/rare/epic/legendary/mythic ladder.
enum Rarity {
	COMMON,
	RARE,
	EPIC,
	LEGENDARY,
	MYTHIC
}

enum EquipSlot {
	NONE,
	HEAD,
	CHEST,
	LEGS,
	FEET,
	GLOVES,
	SHOULDERS,
	MAIN_HAND,
	OFF_HAND,
	RING_1,
	RING_2,
	NECKLACE,
	CLOAK,
	BELT,
	ARMS,        ## appended: bracers/armguards (SHOULDERS stays pauldrons)
	TABLET,      ## appended: the one tablet socket, item-driven world ward
	BREATHER,    ## appended: the air layer, separate from the HEAD helm
	RING_3,      ## appended capacity lanes; base ids stay RING_1/RING_2
	RING_4,
	RING_5,
	RING_6,
	RING_7,
	RING_8,
	RING_9,
	RING_10,
	NECKLACE_2,  ## amulet capacity lanes
	NECKLACE_3,
	BELT_2,
	BELT_3,
	CLOAK_2,
	CLOAK_3
}

## Tablet focus. Every tablet carries the same baseline world ward; the
## focus adds its authored `tablet_domain_ward` on top for one hazard.
## WORLD is the generalist: its domain ward applies to every hazard.
enum TabletDomain {
	WORLD,
	HEAT,
	COLD,
	STORM,
	MIASMA,
	DEEP,
	VOID
}

@export var id: String = ""
@export var display_name: String = "Item"
@export var description: String = ""
@export var icon_path: String = ""

# Classification
@export var item_category: ItemCategory = ItemCategory.MISC
@export var rarity: Rarity = Rarity.COMMON
@export var equip_slot: EquipSlot = EquipSlot.NONE

# Subcategory (for organization)
@export var weapon_type: WeaponType = WeaponType.NONE
@export var armor_type: ArmorType = ArmorType.NONE
@export var accessory_type: AccessoryType = AccessoryType.NONE

## S14.4 BREATHER accessories only: the air-clock multiplier (breath
## x N) and the squeeze-line grace (meters the free-swim band deepens
## past the volume's natural 10). Both feed SwimState through
## OceanService.tick_swimmer's breather params; speed is untouched
## (the MovementProfile owns speed -- orthogonal systems or soup).
@export var breath_multiplier: float = 1.0
@export var squeeze_grace_m: float = 0.0
## S14.7: an aquatic grant, orthogonal to speed law: a breather that
## declares current_immune floats free of the volume's declared
## current drift (OceanService.effective_current zeroes the stamp --
## the same seam the water mounts ride). Air and depth ratings stay
## on the accessory; this only answers the water, never the swim.
@export var current_immune: bool = false

## TABLET equipment (item_category/accessory_type/equip_slot TABLET). Every
## tablet has a baseline world ward -- the core mitigation that makes it a
## tablet -- plus an optional focus ward for one hazard. The live consumer is
## the sea (deep pressure/drowning); future weather/traps read the same
## Item.get_world_ward() seam rather than inventing a second resist table.
@export var tablet_domain: TabletDomain = TabletDomain.WORLD
@export var tablet_world_ward: float = 0.02
@export var tablet_domain_ward: float = 0.0

# Stack & Trade
@export var stack_size: int = 1
@export var current_stack: int = 1  # Runtime quantity (for stacked items)
@export var is_bound: bool = false  # Binds on pickup (runtime state)
@export var bind_on_equip: bool = false
@export var bind_on_pickup: bool = false  # Auto-bind when picked up
@export var soulbound: bool = false  # Permanently bound to account/character
@export var unique: bool = false  # Only one can be owned

# Weight & Encumbrance
@export var weight: float = 0.0  # Weight per unit (ores heavier than leather)

# Quest item flags. Quest items never vendor, never drop on death, and
# (when flagged) stay on the character after turn-in as a memento.
@export var is_quest_item: bool = false
@export var quest_id: String = ""        # Owning quest (quest_ id form)
@export var keep_after_turn_in: bool = false  # Memento display case
@export var usable_during_quest_only: bool = false  # e.g. sealed writs

# Economy
@export var sell_price: int = 0
@export var buy_price: int = 0
@export var item_level: int = 1

# Requirements
@export var required_level: int = 1
@export var required_class: String = ""  # Empty = all classes
@export var required_strength: int = 0
@export var required_agility: int = 0
@export var required_intelligence: int = 0

# Stats (for equipment)
@export var stats: Dictionary = {
	# "strength": 10,
	# "agility": 5,
	# "health": 100,
	# "mana": 50
}

# Primary stats (main benefit)
@export var primary_stats: Dictionary = {}

# Secondary stats (bonus effects)
@export var secondary_stats: Dictionary = {}

# Equipment-specific
@export var weapon_damage_min: int = 0
@export var weapon_damage_max: int = 0
## Which power lane the band feeds. Physical = attack power; magical =
## spell power (staff/wand); healing = healing power (relic). A magical or
## healing weapon's band is still a real min/max roll, just not a physical
## auto-attack band.
@export var weapon_damage_type: WeaponDamageType = WeaponDamageType.PHYSICAL
## A two-handed weapon occupies the main hand and forbids a normal off-hand
## shield; only a wrist shield may ride beside it. One-handed weapons and
## wands leave the off hand free for a normal shield or a second one-hander.
@export var is_two_handed: bool = false
## Only meaningful when weapon_type == SHIELD. NORMAL is the full shield;
## WRIST is the arm-strapped lesser family legal beside a two-handed weapon.
@export var shield_type: ShieldType = ShieldType.NORMAL
## Weapon cadence is a MULTIPLIER on the body's class/enemy attack speed:
## 1.0 rides the class default, 1.2 swings 20% faster, 0.8 swings slower.
@export var attack_speed: float = 1.0
## Weapon crit identity, added to the body's StatId crit delta. A rogue
## weapon authors more chance; a heavy weapon authors more crit damage.
@export var crit_chance: float = 0.0
@export var crit_damage: float = 0.0
## Per-school resistance fractions, authored as school -> fraction
## ({"fire": 0.2} = 20% fire resist). Shields and armor share this field.
@export var damage_resists: Dictionary = {}
@export var armor_value: int = 0
## Shield block rating. Only meaningful when the item is in the off-hand
## and its weapon_type is SHIELD; CombatMath reads it off the stat block.
@export var block_rating: float = 0.0

# Durability
@export var max_durability: int = 100  # 0 = indestructible
@export var current_durability: int = 100  # Runtime value (not exported, set on init)
@export var durability_loss_rate: float = 1.0  # Durability per minute of combat at rate 1.0
@export var can_repair: bool = true

# THE FORGE'S TALLY (prd-blacksmith sec 6, the RYL2 addendum): an
# item's upgrade level (+0 floor, hard cap from BalanceData) and its
# max endurance -- a FAILED forge can strip 1-10 max endurance AND
# downgrade one level. A sword that survives five failures is
# SCARRED, and scars are character. current_endurance is runtime.
@export var upgrade_level: int = 0
@export var max_endurance: int = 100
@export var current_endurance: int = 100

# Consumable-specific
@export var use_skill_id: String = ""  # Skill to execute on use
@export var cooldown: float = 0.0
@export var duration: float = 0.0  # For buffs that consume item

# Cosmetic
@export var model_path: String = ""
@export var color: Color = Color.WHITE

# Furnishing/Housing specific
@export var furnishing_category: String = ""  # furniture, decoration, lighting, storage, functional, etc.
@export var furnishing_size: Vector3 = Vector3.ONE  # Size in housing grid units
@export var is_placeable: bool = false
@export var placement_zones: Array[String] = []  # Where it can be placed

# PLACEABLE STATION law (the functional arm of furnishing placement):
# interaction + the provided function, readable by the placement
# service and the interaction resolver. "blacksmith" = the repair
# station; "crafting_forge"/"crafting_workbench"/"crafting_alchemy" =
# a RecipeData.Station host (HousingService.STATION_FUNCTIONS maps
# them; NPCData.get_crafting_station is the NPC arm).
@export var is_interactable: bool = false
@export var interaction_type: String = ""  # "craft", "blacksmith", "open_chest", "sit", "light_fire"...
@export var interaction_radius: float = 1.5
@export var provides_function: String = ""  # "crafting_forge", "blacksmith", "ambient_light", "storage_100"...
@export var function_capacity: int = 0
@export var tax_modifier: float = 0.0
@export var maintenance_cost: float = 0.0
@export var decay_time_days: float = 0.0
@export var allow_guild_access: bool = false
@export var allow_friends_access: bool = false
@export var allow_public_view: bool = false
@export var dyeable: bool = false
@export var dismantle_returns: Array[Dictionary] = []  # [{"id": "res_stone", "amount": 20, "type": "resource"}]

# Event specific
@export var event_id: String = ""  # Links to event_system event
@export var event_expires: bool = false
@export var event_end_date: String = ""  # ISO date when item expires

# Consumable effects (also used for self-rez)
@export var buff_effects: Array[Dictionary] = []  # Buffs granted by consumable

# Self-rez specific
@export var is_self_rez_item: bool = false  # This item can self-resurrect
@export var self_rez_health_percent: float = 0.5  # Health % restored on self-rez
@export var self_rez_mana_percent: float = 0.5  # Mana % restored on self-rez
@export var self_rez_cooldown: float = 300.0  # Cooldown before can use again

func _init() -> void:
	if id == "":
		id = display_name.to_lower().replace(" ", "_")
	# Initialize durability for equipment
	if max_durability > 0 and current_durability == 0:
		current_durability = max_durability
	# Set default durability loss rate based on item type
	if durability_loss_rate == 1.0:  # Only if not explicitly set
		match item_category:
			ItemCategory.WEAPON:
				durability_loss_rate = 1.0  # Full rate
			ItemCategory.ARMOR:
				durability_loss_rate = 0.8  # Slower than weapons
			ItemCategory.ACCESSORY:
				durability_loss_rate = 0.5  # Accessories decay slowly
			ItemCategory.TABLET:
				durability_loss_rate = 0.25  # Tablets are carried, not battered

## Check if entity can use this item
func can_use(entity) -> bool:
	if entity.level < required_level:
		return false
	if required_class != "" and entity.character_class != required_class:
		return false
	if required_strength > 0 and entity.strength < required_strength:
		return false
	if required_agility > 0 and entity.agility < required_agility:
		return false
	if required_intelligence > 0 and entity.intelligence < required_intelligence:
		return false
	return true

## Get total stat contribution
func get_total_stats() -> Dictionary:
	var total: Dictionary = {}
	for key in stats:
		total[key] = stats[key]
	for key in primary_stats:
		if total.has(key):
			total[key] += primary_stats[key]
		else:
			total[key] = primary_stats[key]
	# Per-school resists are authored on their own field so a fire ward
	# cannot be mistaken for a primary or a rating. Fold them into the same
	# canonical keys the rest of the game reads.
	for school in damage_resists:
		var key := StatId.resist_key_for(str(school))
		if key != "":
			total[key] = float(total.get(key, 0.0)) + float(damage_resists[school])
	if block_rating != 0.0:
		total["block_rating"] = float(total.get("block_rating", 0.0)) + block_rating
	return total

## True when the item may not be transferred, sold, or dropped. The
## starter tablet's never-tabletless guarantee rides this predicate.
func is_loss_protected() -> bool:
	return soulbound or bind_on_pickup or is_bound

## A tablet is equipment in its own slot, not a stat-stick accessory.
func is_tablet() -> bool:
	return item_category == ItemCategory.TABLET \
		and accessory_type == AccessoryType.TABLET \
		and equip_slot == EquipSlot.TABLET

## The air layer is the BREATHER equip slot. A sealed underwater helm is
## HEAD armor with its own armor/stat line; it is active in water but never
## doubles as the breather layer.
func is_breather() -> bool:
	return accessory_type == AccessoryType.BREATHER \
		and equip_slot == EquipSlot.BREATHER

## The hazard key a tablet's focus guards. WORLD means every hazard (handled
## by get_world_ward's baseline-plus-domain path).
static func tablet_domain_key(domain: int) -> String:
	match domain:
		TabletDomain.HEAT:
			return "heat"
		TabletDomain.COLD:
			return "cold"
		TabletDomain.STORM:
			return "storm"
		TabletDomain.MIASMA:
			return "miasma"
		TabletDomain.DEEP:
			return "deep"
		TabletDomain.VOID:
			return "void"
		_:
			return "world"

## A tablet's mitigation for one hazard, as a 0.0..0.9 fraction. Every
## tablet applies its baseline; a focused tablet adds its domain ward when
## the hazard matches. Broken tablets contribute nothing.
func get_world_ward(hazard: String) -> float:
	if not is_tablet() or is_broken():
		return 0.0
	if not WorldHazard.is_hazard(hazard):
		return 0.0
	var key := WorldHazard.normalize(hazard)
	var ward := clampf(tablet_world_ward, 0.0, StatId.MAX_RESIST)
	if tablet_domain == TabletDomain.WORLD:
		ward += maxf(tablet_domain_ward, 0.0)
	elif tablet_domain_key(tablet_domain) == key:
		ward += maxf(tablet_domain_ward, 0.0)
	return clampf(ward, 0.0, StatId.MAX_RESIST)

## Get total weight for this stack
func get_total_weight() -> float:
	return weight * current_stack

## Get rarity color for UI (the canonical GameTier palette).
func get_rarity_color() -> Color:
	return GameTier.color_of(rarity)

## Create a copy with quantity
func create_instance(quantity: int = 1) -> Item:
	var instance := duplicate()
	instance.id = id + "_instance_%d" % [randi()]
	instance.current_stack = mini(quantity, stack_size)
	return instance

## Get display info for UI
func get_info() -> Dictionary:
	return {
		"id": id,
		"name": display_name,
		"rarity": Rarity.keys()[rarity],
		"rarity_color": get_rarity_color(),
		"item_type": ItemCategory.keys()[item_category],
		"stats": get_total_stats(),
		"required_level": required_level
	}

## Get durability percentage (0.0 to 1.0)
func get_durability_percent() -> float:
	if max_durability <= 0:
		return 1.0  # Indestructible
	return float(current_durability) / float(max_durability)

## Is item broken?
func is_broken() -> bool:
	if max_durability <= 0:
		return false  # Indestructible
	return current_durability <= 0

## Normalized damage bounds. Authored min/max can drift (a forge bug, a
## hand-edited resource); the runtime always treats the pair as a range
## with the lower number first, so a max below min can never invert a roll.
func get_damage_range() -> Vector2i:
	var a: int = maxi(weapon_damage_min, 0)
	var b: int = maxi(weapon_damage_max, 0)
	return Vector2i(mini(a, b), maxi(a, b))

## Get effective damage (0 if broken)
func get_effective_damage_min() -> int:
	if is_broken():
		return 0
	return get_damage_range().x

## Get effective damage (0 if broken)
func get_effective_damage_max() -> int:
	if is_broken():
		return 0
	return get_damage_range().y

## Weapon cadence multiplier (1.0 neutral, 0.1 floor).
func get_effective_attack_speed() -> float:
	if is_broken():
		return 1.0
	return maxf(0.1, attack_speed)

## Weapon crit deltas (0.0 when broken).
func get_effective_crit_chance() -> float:
	return 0.0 if is_broken() else crit_chance

func get_effective_crit_damage() -> float:
	return 0.0 if is_broken() else crit_damage

## Shield identity. Every shield carries weapon_type SHIELD; the family
## decides the legal hand posture and how much of the block lane it opens.
func is_shield() -> bool:
	return weapon_type == WeaponType.SHIELD

## A hand weapon that can live in either hand. Shields and two-handers
## are excluded; this is the one dual-wield eligibility predicate.
func is_one_handed_weapon() -> bool:
	return item_category == ItemCategory.WEAPON \
		and weapon_type != WeaponType.NONE \
		and weapon_type != WeaponType.SHIELD \
		and not is_two_handed

func is_wrist_shield() -> bool:
	return is_shield() and shield_type == ShieldType.WRIST

func get_shield_block_scale() -> float:
	if not is_shield():
		return 0.0
	return 0.40 if shield_type == ShieldType.WRIST else 1.0

## Get effective armor value (0 if broken)
func get_effective_armor_value() -> int:
	if is_broken():
		return 0
	return armor_value

## Get effective stat value (0 if broken)
func get_effective_stat(stat_name: String) -> int:
	if is_broken():
		return 0
	return stats.get(stat_name, 0)

## Get all effective stats (0 if broken)
func get_effective_stats() -> Dictionary:
	if is_broken():
		return {}
	return get_total_stats()

## Can item be equipped (not broken)?
func can_equip() -> bool:
	return equip_slot != EquipSlot.NONE and not is_broken()

## Apply durability loss from combat (returns actual amount lost)
func apply_combat_durability_loss(delta_minutes: float) -> int:
	if max_durability <= 0 or current_durability <= 0:
		return 0  # Indestructible or already broken

	var loss := int(delta_minutes * durability_loss_rate)
	if loss <= 0:
		return 0

	var old_durability := current_durability
	current_durability = maxi(0, current_durability - loss)
	return old_durability - current_durability

## Repair item to max durability
func repair() -> bool:
	if not can_repair:
		return false
	if max_durability <= 0:
		return false  # Indestructible
	current_durability = max_durability
	return true

## Repair item to specific amount
func repair_to(amount: int) -> bool:
	if not can_repair:
		return false
	if max_durability <= 0:
		return false
	current_durability = clampi(amount, 0, max_durability)
	return true

## The ONE item -> tooltip projection. TooltipManager renders dictionaries,
## and every call site that built one by hand remembered a different subset of
## the keys (the recurring second-copy bug). The schema owns its own
## projection; a caller that wants a tooltip passes `item.tooltip_data()`.
func tooltip_data() -> Dictionary:
	var stat_lines: Array = []
	for key in stats.keys():
		stat_lines.append({"name": String(key).replace("_", " ").capitalize(), "value": int(stats[key])})
	var stack: int = current_stack if current_stack > 0 else stack_size
	return {
		"name": display_name,
		"rarity": GameTier.name_of(rarity),
		"type": String(ItemCategory.keys()[item_category]).capitalize(),
		"stats": stat_lines,
		"description": description,
		"soulbound": soulbound,
		"bind_on_pickup": bind_on_pickup or is_bound,
		"stack_size": stack,
		"item_level": item_level,
		"required_level": required_level,
	}

func to_dict() -> Dictionary:
	return {
		"id": id,
		"display_name": display_name,
		"description": description,
		"icon_path": icon_path,
		"item_category": item_category,
		"rarity": rarity,
		"equip_slot": equip_slot,
		"weapon_type": weapon_type,
		"armor_type": armor_type,
		"accessory_type": accessory_type,
		"current_immune": current_immune,
		"breath_multiplier": breath_multiplier,
		"squeeze_grace_m": squeeze_grace_m,
		"tablet_domain": tablet_domain,
		"tablet_world_ward": tablet_world_ward,
		"tablet_domain_ward": tablet_domain_ward,
		"stack_size": stack_size,
		"current_stack": current_stack,
		"is_bound": is_bound,
		"bind_on_equip": bind_on_equip,
		"bind_on_pickup": bind_on_pickup,
		"soulbound": soulbound,
		"unique": unique,
		"weight": weight,
		"sell_price": sell_price,
		"buy_price": buy_price,
		"item_level": item_level,
		"required_level": required_level,
		"required_class": required_class,
		"required_strength": required_strength,
		"required_agility": required_agility,
		"required_intelligence": required_intelligence,
		"stats": stats,
		"primary_stats": primary_stats,
		"secondary_stats": secondary_stats,
		"weapon_damage_min": weapon_damage_min,
		"weapon_damage_max": weapon_damage_max,
		"weapon_damage_type": weapon_damage_type,
		"is_two_handed": is_two_handed,
		"shield_type": shield_type,
		"attack_speed": attack_speed,
		"crit_chance": crit_chance,
		"crit_damage": crit_damage,
		"damage_resists": damage_resists,
		"armor_value": armor_value,
		"block_rating": block_rating,
		"max_durability": max_durability,
		"current_durability": current_durability,
		"durability_loss_rate": durability_loss_rate,
		"can_repair": can_repair,
		"use_skill_id": use_skill_id,
		"cooldown": cooldown,
		"duration": duration,
		"model_path": model_path,
		"color": color,
		"furnishing_category": furnishing_category,
		"furnishing_size": furnishing_size,
		"is_placeable": is_placeable,
		"placement_zones": placement_zones,
		"event_id": event_id,
		"event_expires": event_expires,
		"event_end_date": event_end_date,
		"buff_effects": buff_effects,
		"is_self_rez_item": is_self_rez_item,
		"self_rez_health_percent": self_rez_health_percent,
		"self_rez_mana_percent": self_rez_mana_percent,
		"self_rez_cooldown": self_rez_cooldown
	}

static func from_dict(data: Dictionary) -> Item:
	const __Item__ = preload("res://core/schemas/item.gd")
	var item: Item = __Item__.new()
	item.id = data.get("id", "")
	item.display_name = data.get("display_name", "Item")
	item.description = data.get("description", "")
	item.icon_path = data.get("icon_path", "")
	item.item_category = data.get("item_category", ItemCategory.MISC)
	item.rarity = data.get("rarity", Rarity.COMMON)
	item.equip_slot = data.get("equip_slot", EquipSlot.NONE)
	item.weapon_type = data.get("weapon_type", WeaponType.NONE)
	item.armor_type = data.get("armor_type", ArmorType.NONE)
	item.accessory_type = data.get("accessory_type", AccessoryType.NONE)
	item.current_immune = bool(data.get("current_immune", false))
	item.breath_multiplier = float(data.get("breath_multiplier", 1.0))
	item.squeeze_grace_m = float(data.get("squeeze_grace_m", 0.0))
	item.tablet_domain = int(data.get("tablet_domain", TabletDomain.WORLD))
	item.tablet_world_ward = float(data.get("tablet_world_ward", 0.02))
	item.tablet_domain_ward = float(data.get("tablet_domain_ward", 0.0))
	item.stack_size = int(data.get("stack_size", 1))
	item.current_stack = int(data.get("current_stack", 1))
	item.is_bound = data.get("is_bound", false)
	item.bind_on_equip = data.get("bind_on_equip", false)
	item.bind_on_pickup = data.get("bind_on_pickup", false)
	item.soulbound = data.get("soulbound", false)
	item.unique = data.get("unique", false)
	# The placeable-station law rides to_dict/from_dict too, so a
	# placed-then-loaded station keeps its interaction law.
	item.is_placeable = bool(data.get("is_placeable", false))
	item.weight = float(data.get("weight", 0.0))
	item.sell_price = int(data.get("sell_price", 0))
	item.buy_price = int(data.get("buy_price", 0))
	item.item_level = int(data.get("item_level", 1))
	item.required_level = int(data.get("required_level", 1))
	item.required_class = data.get("required_class", "")
	item.required_strength = int(data.get("required_strength", 0))
	item.required_agility = int(data.get("required_agility", 0))
	item.required_intelligence = int(data.get("required_intelligence", 0))
	item.stats = data.get("stats", {})
	item.primary_stats = data.get("primary_stats", {})
	item.secondary_stats = data.get("secondary_stats", {})
	item.weapon_damage_min = int(data.get("weapon_damage_min", 0))
	item.weapon_damage_max = int(data.get("weapon_damage_max", 0))
	item.weapon_damage_type = int(data.get("weapon_damage_type", WeaponDamageType.PHYSICAL))
	item.is_two_handed = bool(data.get("is_two_handed", false))
	item.shield_type = int(data.get("shield_type", ShieldType.NORMAL))
	item.attack_speed = float(data.get("attack_speed", 1.0))
	item.crit_chance = float(data.get("crit_chance", 0.0))
	item.crit_damage = float(data.get("crit_damage", 0.0))
	item.damage_resists = data.get("damage_resists", {})
	item.armor_value = int(data.get("armor_value", 0))
	item.block_rating = float(data.get("block_rating", 0.0))
	item.max_durability = int(data.get("max_durability", 100))
	item.current_durability = int(data.get("current_durability", 100))
	item.durability_loss_rate = float(data.get("durability_loss_rate", 1.0))
	item.can_repair = data.get("can_repair", true)
	item.use_skill_id = data.get("use_skill_id", "")
	item.cooldown = float(data.get("cooldown", 0.0))
	item.duration = float(data.get("duration", 0.0))
	item.model_path = data.get("model_path", "")
	item.color = data.get("color", Color.WHITE)
	item.furnishing_category = data.get("furnishing_category", "")
	item.furnishing_size = data.get("furnishing_size", Vector3.ONE)
	item.is_placeable = data.get("is_placeable", false)
	# placement_zones is Array[String]; assigning an untyped JSON array fails
	# the typed-property check and aborts the whole load (which also drops the
	# rest of the item's fields). Convert through a typed array.
	var zones: Array[String] = []
	for zone_id in data.get("placement_zones", []):
		zones.append(str(zone_id))
	item.placement_zones = zones
	item.event_id = data.get("event_id", "")
	item.event_expires = data.get("event_expires", false)
	item.event_end_date = data.get("event_end_date", "")
	# buff_effects is Array[Dictionary]; an untyped JSON array would abort the
	# load on the typed assignment.
	var buffs: Array[Dictionary] = []
	for buff in data.get("buff_effects", []):
		if buff is Dictionary:
			buffs.append(buff)
	item.buff_effects = buffs
	item.is_self_rez_item = data.get("is_self_rez_item", false)
	item.self_rez_health_percent = float(data.get("self_rez_health_percent", 0.5))
	item.self_rez_mana_percent = float(data.get("self_rez_mana_percent", 0.5))
	item.self_rez_cooldown = float(data.get("self_rez_cooldown", 300.0))
	return item
