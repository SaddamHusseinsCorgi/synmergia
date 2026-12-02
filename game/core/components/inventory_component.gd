## InventoryComponent - Item management
## Attached to entities that can carry items
extends Node
class_name InventoryComponent
const Item = preload("res://core/schemas/item.gd")
# Entity is not an autoload (class_name only). `var entity: Entity`
# in _get_item_owner() needs Entity's class_name registered at parse
# time, so preload it here.
const Entity = preload("res://core/entities/entity.gd")
const StatId = preload("res://core/schemas/stat_id.gd")
const EquipmentCapacityData = preload("res://core/schemas/equipment_capacity_data.gd")
const EquipmentRuleData = preload("res://core/schemas/equipment_rule_data.gd")
const EquipmentSlots = preload("res://core/schemas/equipment_slots.gd")
const EquipmentLaw = preload("res://core/equipment/equipment_law.gd")
const EquipmentGate = preload("res://core/equipment/equipment_gate.gd")

## Capacity lanes. The canonical arrays live in EquipmentSlots; these aliases
## keep older callers/tests reading one vocabulary, not a copy.
const RING_SLOT_ORDER: Array = EquipmentSlots.RING_SLOT_ORDER
const AMULET_SLOT_ORDER: Array = EquipmentSlots.AMULET_SLOT_ORDER
const BELT_SLOT_ORDER: Array = EquipmentSlots.BELT_SLOT_ORDER
const CLOAK_SLOT_ORDER: Array = EquipmentSlots.CLOAK_SLOT_ORDER

## Dual wield is the no-shield one-hander posture: both hands carry a legal
## one-handed weapon. The trade is speed plus a small all-lane power lift,
## with the off hand adding half its band. Values live here as the one tuning
## surface; a later balance record can promote them without moving callers.
const DUAL_WIELD_ATTACK_SPEED_BONUS: float = 0.15
const DUAL_WIELD_POWER_BONUS: float = 0.06
const DUAL_WIELD_OFFHAND_DAMAGE_SCALE: float = 0.50


signal item_added(item: Item, slot: int)
signal item_removed(item: Item, slot: int)
signal item_swapped(slot1: int, slot2: int)
signal item_bound(item: Item, bind_type: String)	# Emitted when item becomes bound (bind_type: "pickup", "equip", "soulbound")
signal inventory_full()
signal gold_changed(amount: int)
signal item_equipped(item, equip_slot: String, equipped: bool)
## A live/loaded equip transition was refused. The verdict carries the rule
## code and suspicious flag; UI can show it, AntiCheat receives only the
## suspicious class.
signal equip_transition_rejected(verdict: Dictionary)
signal currency_changed(currency_id: String, amount: int)

# Weight / Encumbrance
signal weight_changed(current: float, max_weight: float, encumbered: bool)

@export var max_inventory_slots: int = GameConfig.Inventory.DEFAULT_SLOTS
@export var max_equipment_slots: int = GameConfig.Inventory.MAX_EQUIPMENT_SLOTS
## Optional local override (tests, creator previews). Production reads the
## data/balance/equipment_capacity.tres record through DataService.
@export var equipment_capacity_override: Resource = null
## Optional scenario/test/shard override. Production reads
## data/balance/equipment_rules.tres through DataService.
@export var equipment_rules_override: Resource = null

var _inventory: Array = []
var _equipment: Dictionary = {}	 # EquipSlot -> Item
## The equipment stat delta currently applied to the owner (stat -> amount).
## Tracked so _apply_equipment_stats subtracts the old delta before adding the
## new one -- add_stat has no inverse, so a plain re-add would stack bonuses.
var _applied_equipment_stats: Dictionary = {}
var _gold: int = 0
# Non-gold currency balances (currency_id -> int). Gold stays on _gold;
# everything else (FAVOR/TOKEN/EVENT kinds) rides this ledger.
var _currencies: Dictionary = {}

# Set by parent entity (Player/Enemy) so child methods know which
# owner to attribute actions to (e.g. security checks, chat).
var _owner_id: String = ""
## One stateful gate per bag. It owns hand-hotswap history and the reentrancy
## guard; EquipmentLaw owns the structural snapshot law.
var _equip_gate: EquipmentGate = null

## Set the owning player id (GroundLootService/InventoryService route
## by this). Separate setter so creation order never matters.
func set_owner_id(id: String) -> void:
	_owner_id = id
	if _equip_gate != null:
		_equip_gate.set_player_id(id)

func get_owner_id() -> String:
	return _owner_id

# Weight / Encumbrance
var _current_weight: float = 0.0
var _max_weight: float = GameConfig.Inventory.DEFAULT_MAX_WEIGHT	# Base carry capacity
var _encumbrance_penalty: float = GameConfig.Inventory.ENCUMBRANCE_PENALTY	# Speed reduction when over weight

func _ready() -> void:
	# Initialize inventory slots
	for i in max_inventory_slots:
		_inventory.append(null)
	_ensure_equip_gate()

func _init() -> void:
	_ensure_equip_gate()

func to_dict() -> Dictionary:
	var inv_array: Array = []
	for item in _inventory:
		if item is Item:
			inv_array.append(item.to_dict())
		else:
			inv_array.append(null)
	var equip_dict: Dictionary = {}
	for slot in _equipment.keys():
		var item: Item = _equipment[slot]
		if item is Item:
			equip_dict[str(slot)] = item.to_dict()
	return {
		"inventory": inv_array,
		"equipment": equip_dict,
		"gold": _gold,
		"currencies": _currencies,
		"owner_id": _owner_id
	}

static func from_dict(data: Dictionary) -> InventoryComponent:
	const __InventoryComponent__ = preload("res://core/components/inventory_component.gd")
	var comp: InventoryComponent = __InventoryComponent__.new()
	comp._owner_id = data.get("owner_id", "")
	comp._gold = int(data.get("gold", 0))
	comp._currencies = {}
	var saved_currencies = data.get("currencies", {})
	if saved_currencies is Dictionary:
		for currency_id in saved_currencies.keys():
			comp._currencies[str(currency_id)] = int(saved_currencies[currency_id])
	var inv_array: Array = data.get("inventory", [])
	comp._inventory = []
	for item_data in inv_array:
		if item_data is Dictionary and not item_data.is_empty():
			comp._inventory.append(Item.from_dict(item_data))
		else:
			comp._inventory.append(null)
	var equip_dict: Dictionary = data.get("equipment", {})
	comp._equipment = {}
	for slot_str in equip_dict.keys():
		var slot = int(slot_str)
		var item_data: Dictionary = equip_dict[slot_str]
		if item_data is Dictionary and not item_data.is_empty():
			comp._equipment[slot] = Item.from_dict(item_data)
	comp._ensure_equip_gate()
	comp._migrate_legacy_weapon_slot()
	comp._sanitize_equipment_slots()
	return comp

## Old saves and old .tres both used off-hand (8) for every hand weapon. The
## canonical slot for a hand weapon is main-hand (7); shields stay off-hand.
## This one-way load migration moves a legacy non-shield weapon into the main
## hand (or back to the bag when the main hand is already occupied).
func _migrate_legacy_weapon_slot() -> void:
	var offhand: Item = _equipment.get(Item.EquipSlot.OFF_HAND)
	if offhand == null or int(offhand.weapon_type) == Item.WeaponType.SHIELD:
		return
	var main: Item = _equipment.get(Item.EquipSlot.MAIN_HAND)
	if main == null:
		offhand.equip_slot = Item.EquipSlot.MAIN_HAND
		_equipment[Item.EquipSlot.MAIN_HAND] = offhand
		_equipment.erase(Item.EquipSlot.OFF_HAND)
		return
	# Both hands hold a non-shield. A legal pair of one-handers is the
	# dual-wield posture, so the off-hand copy is NOT legacy there. Any other
	# pair is returned to the bag; a full bag leaves the save untouched
	# rather than deleting the item.
	if main.is_one_handed_weapon() and offhand.is_one_handed_weapon():
		return
	for i in range(_inventory.size()):
		if _inventory[i] == null:
			_inventory[i] = offhand
			_equipment.erase(Item.EquipSlot.OFF_HAND)
			return

## The gate owns transition history. It is created in _init so a detached
## bag still guards nested swaps; _ready refreshes it from DataService.
func _ensure_equip_gate() -> void:
	if _equip_gate == null:
		_equip_gate = EquipmentGate.new(_owner_id, get_equipment_rules())
	else:
		_equip_gate.set_player_id(_owner_id)
		_equip_gate.configure(get_equipment_rules())

func get_equipment_rules() -> EquipmentRuleData:
	var override = equipment_rules_override as EquipmentRuleData
	if override != null and override.is_valid():
		return override
	var data_service := _resolve_service("DataService")
	if data_service != null and data_service.has_method("get_equipment_rules"):
		var record = data_service.get_equipment_rules()
		if record is EquipmentRuleData:
			return record
	return EquipmentRuleData.new()

## The default hand for an item. A one-hander auto-fills the empty off hand
## when the main hand already holds a one-hander, which is the click a player
## makes to dual wield; an explicit target_slot still wins.
func _default_equip_slot(item: Item) -> int:
	return EquipmentLaw.default_slot(item, _equipment, get_equipment_capacity())

## Public legality read for UI/equip preview. The same pure law equip_item
## enforces, so the button and the mutation cannot disagree. target_slot is
## optional; -1 asks for the default hand (including the dual-wield off hand).
func can_equip_in_slot(item: Item, target_slot: int = -1) -> bool:
	if item == null or not item.can_equip():
		return false
	var slot := target_slot if target_slot >= 0 else _default_equip_slot(item)
	if slot == Item.EquipSlot.NONE:
		return false
	# Preview the WHOLE post-state, not just the item's own lane: a 2H main
	# is illegal while a normal shield is still in the off hand.
	var proposed := _equipment.duplicate()
	proposed[slot] = item
	var state := EquipmentLaw.validate_state(proposed, get_equipment_capacity())
	return bool(state.get("ok", false))

## Report a gate verdict to the local UI and, only for suspicious structural
## attempts, into AntiCheatService. Ordinary UI refusals stay quiet.
func _report_equip_verdict(verdict: Dictionary) -> void:
	equip_transition_rejected.emit(verdict)
	if _owner_id.is_empty() or not bool(verdict.get("suspicious", false)):
		return
	if not bool(get_equipment_rules().report_rejections):
		return
	var ac := _resolve_service("AntiCheatService")
	if ac != null and ac.has_method("record_equip_violation"):
		ac.record_equip_violation(_owner_id, verdict)

## Generic second gate for equipment transitions. EquipmentGate remains the
## structural law (cross-slot identity, hand posture, reentrancy, hotswap
## window); this book is the shared game-wide envelope that a future surface
## or a forged path cannot bypass by calling equipment directly. No owner
## (detached bag, script-mode receipt) means there is no subject to gate.
func _gate_equipment_transition(reason: String) -> Dictionary:
	if _owner_id.is_empty():
		return {"ok": true, "code": "gate_no_subject"}
	var gate := _resolve_service("GateService")
	if gate == null or not gate.has_method("admit"):
		return {"ok": true, "code": "gate_unavailable"}
	var verdict: Dictionary = gate.admit(_owner_id, "security", "equipment_transition", 1, -1, {"reason": reason})
	return verdict

func _record_equip_success(before: Dictionary, after: Dictionary, reason: String) -> void:
	if _owner_id.is_empty():
		return
	var ac := _resolve_service("AntiCheatService")
	if ac != null and ac.has_method("record_equip_transition"):
		ac.record_equip_transition(_owner_id, {
			"reason": reason,
			"before": EquipmentLaw.fingerprint(before),
			"after": EquipmentLaw.fingerprint(after),
			"posture": EquipmentLaw.posture_of(after),
		})

## Tree-safe autoload resolution: get_node_or_null("/root/X") hard-errors
## when this component is not inside the scene tree. Walking the main
## loop's root works in every mode (game, headless, --script tests).
func _resolve_service(service_name: String) -> Node:
	var ml := Engine.get_main_loop()
	if ml == null or not (ml is SceneTree):
		return null
	return (ml as SceneTree).root.get_node_or_null(service_name)

## The live capacity table. The record is the single tuning surface; the
## fallback mirrors the seed so script-mode/early-boot reads stay legal.
func get_equipment_capacity() -> EquipmentCapacityData:
	if equipment_capacity_override is EquipmentCapacityData \
			and equipment_capacity_override.is_valid():
		return equipment_capacity_override
	var data_service := _resolve_service("DataService")
	if data_service != null and data_service.has_method("get_equipment_capacity"):
		var record = data_service.get_equipment_capacity()
		if record is EquipmentCapacityData and record.is_valid():
			return record
	return EquipmentCapacityData.new()

## Put an item back in the first free bag slot. Returns false when the bag
## is full; callers preserve the item by appending it rather than deleting
## or leaving it in an illegal equipment lane.
func _return_to_bag(item: Item) -> bool:
	for i in range(_inventory.size()):
		if _inventory[i] == null:
			_inventory[i] = item
			return true
	return false

## Load-time slot law. A save can only carry an item where live equip would
## accept it. Cross-slotted/illegal gear is moved to the bag, never equipped.
## Off-hand conflicts are repaired first so a two-hander keeps the main hand
## and the illegal off-hand shield/weapon is preserved in the bag.
func _sanitize_equipment_slots() -> void:
	_ensure_equip_gate()
	# Each repair erases exactly one equipment slot, so one pass per slot is
	# a complete bound; a fixed small guard could leave a heavily corrupted
	# save half-illegal.
	var guard := _equipment.size() + 1
	while guard > 0:
		guard -= 1
		var state := EquipmentLaw.validate_state(_equipment, get_equipment_capacity())
		if bool(state.get("ok", false)):
			break
		var violations: Array = state.get("violations", [])
		# null means "no key occupied"; an unknown slot can legitimately be a
		# negative key, so -1 cannot double as the not-found sentinel.
		var repair_slot = null
		for violation in violations:
			var candidate := int(violation.get("slot", -1))
			if candidate == int(Item.EquipSlot.OFF_HAND) and _equipment.get(candidate) != null:
				repair_slot = candidate
				break
		if repair_slot == null:
			for violation in violations:
				var candidate := int(violation.get("slot", -1))
				if _equipment.get(candidate) != null:
					repair_slot = candidate
					break
		if repair_slot == null:
			break
		var item: Item = _equipment.get(repair_slot)
		_equipment.erase(repair_slot)
		if not _return_to_bag(item):
			_inventory.append(item)
	_equip_gate.reset(_equipment)

func add_item(item: Item, quantity: int = 1) -> bool:
	# Security: Check for item duplication exploit. The component may
	# live outside the scene tree (pre-boot stubs, detached pickups), and
	# get_node_or_null with an absolute path HARD-ERRORS there instead of
	# returning null -- which silently failed every add. Resolve via the
	# main loop, which is null-safe in all modes.
	if item and item.id != "":
		var ss = _resolve_service("SecurityService")
		if ss:
			var exploit_detected: bool = ss.check_item_duplication(_owner_id, item.id, quantity)
			if exploit_detected:
				var gl = _resolve_service("GameLog")
				if gl:
					gl.warn("InventoryComponent: Item duplication detected for player %s" % _owner_id)
				return false

	# QUANTITY LAW (S16.7 wart, fixed): the old code stacked, then
	# placed ONE slot and silently dropped the remaining quantity --
	# and it placed the SHARED DataService instance, so later stack
	# adds mutated current_stack for every player holding the same
	# item id. Now: all-or-nothing pre-flight (stack space + empty
	# slots + weight must hold the FULL quantity), then place
	# per-slot DUPLICATES so no two bags share an Item instance.
	# An EXPLICIT quantity > 1 means "add N". The default call means
	# "take the stack the item carries" (ground-loot drops pass a stack
	# with current_stack already set -- stomping it to 1 destroyed the
	# drop's quantity).
	var want: int = quantity if quantity > 1 else maxi(1, int(item.current_stack))
	var stackable: bool = item.stack_size > 1

	# -- Pre-flight: can the bag hold ALL of it? (all-or-nothing) --
	var stack_space := 0
	if stackable:
		for i in range(_inventory.size()):
			var slot_item: Item = _inventory[i]
			if slot_item and slot_item.id == item.id:
				stack_space += maxi(0, slot_item.stack_size - slot_item.current_stack)
	var empty_count: int = maxi(0, max_inventory_slots - _inventory.size())
	for i in range(_inventory.size()):
		if _inventory[i] == null:
			empty_count += 1
	var per_slot: int = item.stack_size if stackable else 1
	var slot_capacity: int = stack_space + empty_count * per_slot
	if want > slot_capacity:
		inventory_full.emit()
		var hub := _resolve_service("EventHub")
		if hub:
			hub.emit_signal("inventory_full", get_parent())
		return false
	if _current_weight + float(want) * item.weight > _max_weight:
		return false

	# -- Place: stack first, then per-slot duplicates --
	var remaining: int = want
	if stackable:
		remaining -= _try_stack_item(item, remaining)
	while remaining > 0:
		var empty_slot: int = _find_empty_slot()
		if empty_slot < 0:
			break
		var placed: Item = _dup_item(item)
		var n: int = mini(remaining, per_slot)
		placed.current_stack = n
		_inventory[empty_slot] = placed
		item_added.emit(placed, empty_slot)
		var hub := _resolve_service("EventHub")
		if hub:
			hub.emit_signal("item_picked_up", get_parent(), placed)
		_update_weight(placed)
		remaining -= n
	return true

## Top up existing stacks of the item; returns how many units were stacked.
## Walks EVERY partial stack, matching add_item's pre-flight (which counts
## the free space of all of them): stopping at the first one left the rest
## of the quantity with no empty slot in a full bag, silently dropped.
func _try_stack_item(item: Item, quantity: int) -> int:
	var added := 0
	for i in range(_inventory.size()):
		if added >= quantity:
			break
		var slot_item: Item = _inventory[i]
		if slot_item and slot_item.id == item.id:
			var space: int = slot_item.stack_size - slot_item.current_stack
			if space > 0:
				var to_add: int = mini(space, quantity - added)
				var old_stack: int = slot_item.current_stack
				slot_item.current_stack += to_add
				# Update weight for stacked items (the export is `weight` --
				# this used to read weight_per_unit, a property that does
				# not exist on Item: every second add of a stackable item
				# crashed here and the caller got a silent refusal).
				_current_weight += (slot_item.current_stack - old_stack) * slot_item.weight
				weight_changed.emit(_current_weight, _max_weight, is_encumbered())
				added += to_add
	return added

## Find empty inventory slot
func _find_empty_slot() -> int:
	for i in range(_inventory.size()):
		if _inventory[i] == null:
			return i
	# Lazy sizing: components built via .new() (before _ready) or
	# from_dict() with a short save array have fewer slots than
	# max_inventory_slots -- grow instead of silently failing every
	# subsequent add until the node enters the tree.
	if _inventory.size() < max_inventory_slots:
		_inventory.append(null)
		return _inventory.size() - 1
	return -1

## Remove item from inventory
## Duplicate an Item PRESERVING plain script variables. Resource
## .duplicate() copies only exported properties in 4.7: a runtime
## SkillBook's book_skill_id/book_upgrade_level (plain vars) came
## back empty, so the placed copy was an unidentifiable husk. This
## re-copies every script variable after the engine duplicate.
func _dup_item(src: Item) -> Item:
	var dup: Item = src.duplicate() as Item
	if dup != null:
		for prop in src.get_property_list():
			var pname: String = str(prop.get("name", ""))
			var usage: int = int(prop.get("usage", 0))
			if pname != "" and pname != "script" and (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0:
				dup.set(pname, src.get(pname))
	return dup


## Remove by ID: stack-aware consume of `quantity` of item_id. Returns
## true when ALL were consumed (refuses with NOTHING eaten when the
## purse holds less -- the same no-partial-consumes law the crafting
## gate uses). The by-id seam HousingService.place_station pays
## stations through.
func remove_item_by_id(item_id: String, quantity: int = 1) -> bool:
	if item_id.is_empty() or quantity <= 0:
		return false
	# Count first (no partial eats).
	var have := 0
	for slot_item in _inventory:
		if slot_item != null and slot_item.id == item_id:
			have += maxi(1, int(slot_item.current_stack))
	if have < quantity:
		return false
	var left := quantity
	for i in range(_inventory.size()):
		if left <= 0:
			break
		var slot_item: Item = _inventory[i]
		if slot_item == null or slot_item.id != item_id:
			continue
		var stack: int = maxi(1, int(slot_item.current_stack))
		var take: int = mini(left, stack)
		remove_item(i, take)
		# The take is ALWAYS accounted: a partially-eaten stack (take <
		# stack) leaves the remainder in the slot AND pays its share of
		# the quantity. The old continue-when-remainder keep the loop
		# honest only for a full-slot consume: on a stacked item the
		# left counter never moved and the call returned false WITH one
		# unit already eaten (the double-charge bug the skiff ticket
		# redemption tripped: the purse lost a chit AND the gold).
		left -= take
	return left <= 0

func remove_item(slot: int, quantity: int = -1) -> Item:
	if slot < 0 or slot >= _inventory.size():
		return null

	var item: Item = _inventory[slot]
	if item == null:
		return null

	if quantity < 0 or quantity >= item.current_stack:
		_inventory[slot] = null
		item_removed.emit(item, slot)
		var hub := _resolve_service("EventHub")
		if hub:
			hub.emit_signal("item_dropped", get_parent(), item)
		_update_weight(item, -1)
	else:
		item.current_stack -= quantity
		if item.current_stack <= 0:
			_inventory[slot] = null
			item_removed.emit(item, slot)
		# Only the removed units leave: _update_weight reads current_stack,
		# which now holds the REMAINDER (taking 1 of 10 used to erase 9).
		_current_weight = maxf(0.0, _current_weight - item.weight * quantity)
		weight_changed.emit(_current_weight, _max_weight, is_encumbered())
	return item

## Get item at slot
func get_item(slot: int) -> Item:
	if slot < 0 or slot >= _inventory.size():
		return null
	return _inventory[slot]


## Bag reorder, i.e. a drag in the inventory grid. A pure slot swap: no
## stacking, no merge, no equip gate -- both indices are bag slots, so the
## equipment law is untouched.
func swap_bag_slots(slot_a: int, slot_b: int) -> bool:
	if slot_a == slot_b:
		return false
	if slot_a < 0 or slot_b < 0:
		return false
	if slot_a >= _inventory.size() or slot_b >= _inventory.size():
		return false
	var a = _inventory[slot_a]
	_inventory[slot_a] = _inventory[slot_b]
	_inventory[slot_b] = a
	item_swapped.emit(slot_a, slot_b)
	return true

## Equip item. target_slot = -1 uses the item's default hand, which for a
## second one-hander is the off hand (dual wield). An explicit target lets a
## caller replace the main hand even while the off hand is occupied.
func equip_item(inventory_slot: int, target_slot: int = -1) -> bool:
	var item: Item = get_item(inventory_slot)
	if item == null or not item.can_equip():
		return false
	_ensure_equip_gate()

	var equip_slot: int = target_slot if target_slot >= 0 else _default_equip_slot(item)
	if equip_slot == Item.EquipSlot.NONE:
		return false

	var before := _equipment.duplicate()
	var proposed := before.duplicate()
	proposed[equip_slot] = item
	var verdict := _equip_gate.evaluate(before, proposed, get_equipment_capacity(), "equip")
	if not bool(verdict.get("ok", false)):
		_report_equip_verdict(verdict)
		return false
	var generic_gate := _gate_equipment_transition("equip")
	if not bool(generic_gate.get("ok", true)):
		equip_transition_rejected.emit(generic_gate)
		return false

	var old_item: Item = before.get(equip_slot)
	_equip_gate.begin_mutation()
	# Free the bag slot before returning the old item, so the old copy can
	# land in this exact slot instead of stacking onto the item being moved.
	_inventory[inventory_slot] = null
	if old_item != null and not add_item(old_item):
		_inventory[inventory_slot] = item
		_equip_gate.end_mutation()
		return false

	_equipment = proposed
	_equip_gate.commit(before, proposed, "equip")
	_record_equip_success(before, proposed, "equip")

	item_swapped.emit(inventory_slot, equip_slot)

	# The equip voice: the catalog ghost item_equipped earns its emit
	# here, on the real equip endpoints (hud rows read it).
	item_equipped.emit(item, _equip_slot_name(equip_slot), true)

	# Apply equipment stats
	_apply_equipment_stats()
	_equip_gate.end_mutation()

	return true

## Equip an item that did not come from a bag slot (starter grants, GM
## repair). The same gate applies. A replaced item goes back to the bag, and
## a failed swap leaves the old state untouched.
func equip_direct(item: Item, target_slot: int) -> bool:
	if item == null or not item.can_equip() or target_slot == Item.EquipSlot.NONE:
		return false
	_ensure_equip_gate()

	var before := _equipment.duplicate()
	var proposed := before.duplicate()
	proposed[target_slot] = item
	var verdict := _equip_gate.evaluate(before, proposed, get_equipment_capacity(), "grant")
	if not bool(verdict.get("ok", false)):
		_report_equip_verdict(verdict)
		return false
	var generic_gate := _gate_equipment_transition("grant")
	if not bool(generic_gate.get("ok", true)):
		equip_transition_rejected.emit(generic_gate)
		return false

	var old_item: Item = before.get(target_slot)
	_equip_gate.begin_mutation()
	if old_item != null and not add_item(old_item):
		_equip_gate.end_mutation()
		return false

	_equipment = proposed
	_equip_gate.commit(before, proposed, "grant")
	_record_equip_success(before, proposed, "grant")
	item_equipped.emit(item, _equip_slot_name(target_slot), true)
	_apply_equipment_stats()
	_equip_gate.end_mutation()
	return true

## Unequip item to inventory. The proposed state is validated, not just the
## slot: removing a main hand while a one-handed off-hand weapon remains is
## illegal and is refused before the bag moves.
func unequip_item(equip_slot: int) -> bool:
	var item: Item = _equipment.get(equip_slot)
	if item == null:
		return false
	_ensure_equip_gate()

	var before := _equipment.duplicate()
	var proposed := before.duplicate()
	proposed.erase(equip_slot)
	var verdict := _equip_gate.evaluate(before, proposed, get_equipment_capacity(), "unequip")
	if not bool(verdict.get("ok", false)):
		_report_equip_verdict(verdict)
		return false
	var generic_gate := _gate_equipment_transition("unequip")
	if not bool(generic_gate.get("ok", true)):
		equip_transition_rejected.emit(generic_gate)
		return false

	_equip_gate.begin_mutation()
	if not add_item(item):
		_equip_gate.end_mutation()
		return false

	_equipment = proposed
	_equip_gate.commit(before, proposed, "unequip")
	_record_equip_success(before, proposed, "unequip")
	item_equipped.emit(item, _equip_slot_name(equip_slot), false)
	_apply_equipment_stats()
	_equip_gate.end_mutation()
	return true

## Get equipped item
func get_equipped(equip_slot: int) -> Item:
	return _equipment.get(equip_slot)

## Get all equipment
func get_all_equipment() -> Dictionary:
	return _equipment.duplicate()

## Clear an equipment slot without routing the item back to the bag
## (used by full-loot drops where the ground copy is the only copy).
func clear_equipment_slot(equip_slot: int) -> void:
	if _equipment.has(equip_slot) and _equipment[equip_slot] != null:
		_ensure_equip_gate()
		_equip_gate.begin_mutation()
		var lost_item: Item = _equipment[equip_slot]
		_equipment.erase(equip_slot)
		# A full-loot strip is still an unequip the player should see.
		item_equipped.emit(lost_item, _equip_slot_name(equip_slot), false)
		_apply_equipment_stats()
		# A forced strip cannot leave a half-legal hand posture behind. Any
		# now-invalid off-hand piece is bagged, never silently left live in
		# the equipment dictionary.
		_sanitize_equipment_slots()
		_equip_gate.end_mutation()

## One atomic full-loot strip. The caller gets the dropped equipment list
## once; the component has already emptied every unprotected slot, so a
## stale per-slot snapshot can never append the same item twice. Protected
## gear stays on the body (or is bagged by the sanitizer if the strip leaves
## an illegal hand posture).
func strip_equipment_for_loot() -> Array:
	_ensure_equip_gate()
	_equip_gate.begin_mutation()
	var removed: Array = []
	for slot in _equipment.keys():
		var item: Item = _equipment.get(slot)
		if item == null or item.is_loss_protected():
			continue
		_equipment.erase(slot)
		item_equipped.emit(item, _equip_slot_name(int(slot)), false)
		removed.append(item)
	if not removed.is_empty():
		_apply_equipment_stats()
	_equip_gate.commit_forced(_equipment, "full_loot")
	_sanitize_equipment_slots()
	_equip_gate.end_mutation()
	return removed

## Display name for an EquipSlot enum value (signal payloads carry the
## readable slot, not the ordinal -- rows and consumers never decode).
func _equip_slot_name(slot: int) -> String:
	return EquipmentSlots.slot_name(slot)

## Get all equipped items as array
func get_all_equipped_items() -> Array:
	var items: Array = []
	for item in _equipment.values():
		if item:
			items.append(item)
	return items

## Get equipped items with low durability (below threshold)
func get_low_durability_items(threshold: float = 0.2) -> Array:
	var items: Array = []
	for item in _equipment.values():
		if item and item.max_durability > 0 and item.get_durability_percent() < threshold:
			items.append(item)
	return items


## Apply a percentage-based durability loss to every item (death
## penalty). Equipped items degrade first, then bag items; indestructible
## (max_durability 0) and already-broken items are skipped. Returns the
## total durability POINTS lost -- DeathFeatures records it in penalties.
func apply_durability_loss(loss_percent: float) -> float:
	if loss_percent <= 0.0:
		return 0.0
	var total_loss := 0
	for item: Item in get_all_equipped_items() + get_all_items():
		if item == null or item.max_durability <= 0 or item.current_durability <= 0:
			continue
		# Ceil so small items still lose at least 1 point per hit.
		var loss := int(ceil(item.max_durability * loss_percent / 100.0))
		if loss <= 0:
			continue
		var old := item.current_durability
		item.current_durability = maxi(0, item.current_durability - loss)
		total_loss += old - item.current_durability
	return float(total_loss)

## Repair all equipped items (costs gold)
func repair_all_equipped(gold_per_durability: float = 1.0) -> int:
	var total_cost: int = 0

	for item in _equipment.values():
		if item and item.max_durability > 0 and item.can_repair:
			var missing: int = item.max_durability - item.current_durability
			if missing > 0:
				var cost: int = int(missing * gold_per_durability)
				total_cost += cost
				item.repair()

	return total_cost

## Repair specific equipped item
func repair_equipped_item(equip_slot: int, gold_per_durability: float = 1.0) -> int:
	var item: Item = _equipment.get(equip_slot)
	if not item or item.max_durability <= 0 or not item.can_repair:
		return 0

	var missing: int = item.max_durability - item.current_durability
	if missing <= 0:
		return 0

	var cost: int = int(missing * gold_per_durability)
	item.repair()
	return cost
## Add gold
func add_gold(amount: int) -> void:
	# SECURITY: Reject negative or zero amounts
	if amount <= 0:
		return
	_gold += amount
	gold_changed.emit(amount)
	var hub := _resolve_service("EventHub")
	if hub:
		hub.emit_signal("gold_changed", get_parent(), amount)

## Remove gold
func remove_gold(amount: int) -> bool:
	if _gold < amount:
		return false
	_gold -= amount
	gold_changed.emit(-amount)
	var hub := _resolve_service("EventHub")
	if hub:
		hub.emit_signal("gold_changed", get_parent(), -amount)
	return true

## Get gold
func get_gold() -> int:
	return _gold

## Set gold (for loading saves)
func set_gold(amount: int) -> void:
	_gold = max(0, amount)


# ---------------------------------------------------------------------
# Currency ledger (R46, unified) -- the ONE purse. CurrencyData has
# promised "wallets reference CurrencyData.id" since S14; gold was the
# only wallet that existed. Gold rides _gold (the vendor chain's own
# store), every other currency rides _currencies -- and the THREE
# accessors below understand BOTH: "" and "currency_gold" are the
# default wallet and route through the honest gold legs, everything
# else rides the ledger with the catalog gate + caps. Callers get one
# surface; the split is storage, never semantics.
# ---------------------------------------------------------------------

const GOLD_CURRENCY_ID := "currency_gold"

## Add units of a non-gold currency. Amounts <= 0 are refused (the
## ledger never invents money); an id the catalog does not know is
## refused when a catalog exists (DataService truth); the wallet cap
## from the currency's data is a hard ceiling.
func add_currency(currency_id: String, amount: int) -> bool:
	if currency_id.is_empty() or currency_id == GOLD_CURRENCY_ID:
		add_gold(amount)
		return true
	if amount <= 0:
		return false
	var ds: Node = _resolve_service("DataService")
	var cap := 0
	if ds != null:
		var cd = ds.get_currency(currency_id)
		if cd == null:
			return false
		cap = int(cd.wallet_cap)
	if cap > 0 and int(_currencies.get(currency_id, 0)) + amount > cap:
		return false
	_currencies[currency_id] = int(_currencies.get(currency_id, 0)) + amount
	currency_changed.emit(currency_id, amount)
	return true

## Spend units of a non-gold currency. Refused when the purse is
## short -- the vendor chains roll back on false, exactly like gold.
func remove_currency(currency_id: String, amount: int) -> bool:
	if currency_id.is_empty() or currency_id == GOLD_CURRENCY_ID:
		return remove_gold(amount)
	if amount <= 0:
		return false
	var have := int(_currencies.get(currency_id, 0))
	if have < amount:
		return false
	_currencies[currency_id] = have - amount
	currency_changed.emit(currency_id, -amount)
	return true

## Balance of a non-gold currency (0 when never held).
func get_currency_amount(currency_id: String) -> int:
	if currency_id.is_empty() or currency_id == GOLD_CURRENCY_ID:
		return _gold
	return int(_currencies.get(currency_id, 0))

## Currency ids the ledger actually holds (UI ledger rows iterate this;
## gold is not listed -- it has its own label).
func get_currency_ids() -> Array:
	return _currencies.keys()

## Get total stat contribution from equipment
func get_equipment_stats() -> Dictionary:
	var stats: Dictionary = {}

	for item in _equipment.values():
		if item == null:
			continue

		# Use effective stats (0 if broken)
		var effective_stats: Dictionary = item.get_effective_stats()

		for stat in effective_stats:
			if not stats.has(stat):
				stats[stat] = 0
			stats[stat] += effective_stats[stat]

	return stats

## The equipped tablet's world ward for one hazard (0 when none/broken).
## This is the one equipment read the world-hazard damage law uses; a
## tablet never leaks its ward into the combat school-resist lane.
func get_world_ward(hazard: String) -> float:
	var tablet: Item = _equipment.get(Item.EquipSlot.TABLET)
	if tablet == null or not tablet.is_tablet() or tablet.is_broken():
		return 0.0
	return tablet.get_world_ward(hazard)

## The equipped breather. The air layer is its own BREATHER slot; a HEAD
## helm is separate armor and never doubles as a tank. No other slot is
## read, so a breather moved to NECKLACE/HEAD can never supply air.
func get_equipped_breather() -> Item:
	var item: Item = _equipment.get(Item.EquipSlot.BREATHER)
	if item == null or not item.is_breather() or item.is_broken():
		return null
	return item

## True when a tablet is equipped or held in the bag. StarterKitService uses
## this as the never-tabletless backstop.
func has_tablet() -> bool:
	var equipped: Item = _equipment.get(Item.EquipSlot.TABLET)
	if equipped != null and equipped.is_tablet():
		return true
	for item in _inventory:
		if item is Item and item.is_tablet():
			return true
	return false

## First bag slot holding a tablet, or -1.
func find_tablet_slot() -> int:
	for i in range(_inventory.size()):
		var item = _inventory[i]
		if item is Item and item.is_tablet():
			return i
	return -1

func get_equipped_tablet() -> Item:
	return _equipment.get(Item.EquipSlot.TABLET)

## Get total armor from equipment (0 if broken)
func get_equipment_armor() -> int:
	var total := 0
	for item in _equipment.values():
		if item:
			total += item.get_effective_armor_value()
	return total

## Get main hand weapon damage range (0 if broken)
func get_main_hand_damage() -> Dictionary:
	var min_dmg := 0
	var max_dmg := 0
	var weapon: Item = _equipment.get(Item.EquipSlot.MAIN_HAND)
	if weapon:
		min_dmg = weapon.get_effective_damage_min()
		max_dmg = weapon.get_effective_damage_max()
	return {"min": min_dmg, "max": max_dmg}

## One per-swing roll inside the main-hand band. The item normalizes an
## inverted authored pair, so the roll can never escape lower..higher. A
## damage_lane (Item.WeaponDamageType) filters a magical/healing band out of
## the physical lane; -1 keeps the legacy any-lane roll.
func get_main_hand_damage_roll(damage_lane: int = -1) -> int:
	var weapon: Item = _equipment.get(Item.EquipSlot.MAIN_HAND)
	if weapon == null:
		return 0
	if damage_lane >= 0 and int(weapon.weapon_damage_type) != damage_lane:
		return 0
	var damage := get_main_hand_damage()
	var lo: int = int(damage.get("min", 0))
	var hi: int = int(damage.get("max", 0))
	if hi <= 0:
		return 0
	return randi_range(maxi(lo, 0), maxi(hi, 0))

## The off-hand weapon, or null when the off hand holds a shield/focus or is
## empty. Dual wield is both hands carrying legal one-handed weapons.
func get_offhand_weapon() -> Item:
	var off: Item = _equipment.get(Item.EquipSlot.OFF_HAND)
	if off == null or not off.is_one_handed_weapon():
		return null
	return off

func is_dual_wielding() -> bool:
	if EquipmentLaw.posture_of(_equipment) != EquipmentLaw.POSTURE_DUAL_WIELD:
		return false
	var main: Item = _equipment.get(Item.EquipSlot.MAIN_HAND)
	var off := get_offhand_weapon()
	return main != null and not main.is_broken() and off != null and not off.is_broken()

func get_dual_wield_power_multiplier() -> float:
	return 1.0 + DUAL_WIELD_POWER_BONUS if is_dual_wielding() else 1.0

func get_dual_wield_attack_speed_multiplier() -> float:
	return 1.0 + DUAL_WIELD_ATTACK_SPEED_BONUS if is_dual_wielding() else 1.0

## The off-hand band contribution. It is rolled separately from the main hand
## and deliberately scaled below 1.0 so dual wield is speed + reach, not two
## full swings. A lane filter keeps a physical main hand from borrowing a
## magical off hand (and vice versa).
func get_offhand_damage_roll(damage_lane: int = -1) -> int:
	var off := get_offhand_weapon()
	if off == null or not is_dual_wielding():
		return 0
	if damage_lane >= 0 and int(off.weapon_damage_type) != damage_lane:
		return 0
	var lo: int = off.get_effective_damage_min()
	var hi: int = off.get_effective_damage_max()
	if hi <= 0:
		return 0
	return randi_range(maxi(lo, 0), maxi(hi, 0))

func get_offhand_crit_chance() -> float:
	var off := get_offhand_weapon()
	return off.get_effective_crit_chance() if off != null and is_dual_wielding() else 0.0

func get_offhand_crit_damage() -> float:
	var off := get_offhand_weapon()
	return off.get_effective_crit_damage() if off != null and is_dual_wielding() else 0.0

## Main-hand identity read by every body (player, enemy, future actor).
func get_main_hand_attack_speed() -> float:
	var weapon: Item = _equipment.get(Item.EquipSlot.MAIN_HAND)
	return weapon.get_effective_attack_speed() if weapon != null else 1.0

func get_main_hand_crit_chance() -> float:
	var weapon: Item = _equipment.get(Item.EquipSlot.MAIN_HAND)
	return weapon.get_effective_crit_chance() if weapon != null else 0.0

func get_main_hand_crit_damage() -> float:
	var weapon: Item = _equipment.get(Item.EquipSlot.MAIN_HAND)
	return weapon.get_effective_crit_damage() if weapon != null else 0.0

## The off-hand block scale the hit table multiplies into block chance and
## block value. A normal shield is 1.0, a wrist shield 0.4, broken/absent 0.
func get_offhand_block_scale() -> float:
	# The law owns the shield postures; a corrupt hand state cannot keep the
	# block lane alive just because slot 8 still holds a shield-shaped item.
	var posture := EquipmentLaw.posture_of(_equipment)
	if posture != EquipmentLaw.POSTURE_ONE_HANDED_SHIELD \
			and posture != EquipmentLaw.POSTURE_ONE_HANDED_WRIST \
			and posture != EquipmentLaw.POSTURE_TWO_HANDED_WRIST \
			and posture != EquipmentLaw.POSTURE_SHIELD_ONLY:
		return 0.0
	var off: Item = _equipment.get(Item.EquipSlot.OFF_HAND)
	if off == null or not off.is_shield() or off.is_broken():
		return 0.0
	return off.get_shield_block_scale()

## Get inventory count
func get_inventory_count() -> int:
	var count: int = 0
	for item in _inventory:
		if item != null:
			count += 1
	return count

## Get free slot count
func get_free_slot_count() -> int:
	var count: int = 0
	for slot in _inventory:
		if slot == null:
			count += 1
	return count

## Find item in inventory
func find_item(item_id: String) -> int:
	for i in range(_inventory.size()):
		if _inventory[i] and _inventory[i].id == item_id:
			return i
	return -1

## Units of item_id across every bag slot (a gap does not end the scan:
## get_inventory_count() counts items, not slots).
func count_item(item_id: String) -> int:
	var total := 0
	for it in _inventory:
		if it != null and it.id == item_id:
			total += maxi(1, int(it.current_stack))
	return total

## Get all items
func get_all_items() -> Array:
	var items: Array = []
	for item in _inventory:
		if item:
			items.append(item)
	return items

## Clear inventory
func clear_inventory() -> void:
	_inventory.clear()
	for i in max_inventory_slots:
		_inventory.append(null)

## Clear equipment (administrative/GM wipe). Forced, so it bypasses the
## hotswap budget, but it still resets the gate baseline: a later equip must
## never be judged against a pre-wipe hand snapshot.
func clear_equipment() -> void:
	_ensure_equip_gate()
	_equip_gate.begin_mutation()
	_equipment.clear()
	_apply_equipment_stats()
	_equip_gate.commit_forced(_equipment, "clear_equipment")
	_equip_gate.end_mutation()

## Apply equipment stats to entity
func _apply_equipment_stats() -> void:
	# The owner may be a player body (extends CharacterBody3D) or an Entity
	# subclass (Enemy/NPC). Reading the parent as the typed `Entity` was a
	# RUNTIME TYPE-ASSIGNMENT error for the player -- "Trying to assign value of
	# type 'player_controller.gd' to a variable of type 'entity.gd'" -- which
	# aborted this function before the first stat applied, so equipping gear
	# never moved the player's attributes. Read it untyped and duck-type the
	# stat surface the player and Entity both expose.
	var entity = get_parent()
	if entity == null:
		return
	if not entity.has_method("get_stat") or not entity.has_method("set_stat"):
		return

	# Equipment bonuses are applied as a DELTA and the previous delta is
	# subtracted first. add_stat accumulates with no inverse, so a plain
	# re-add on every equip/unequip/clear would stack forever (equip, unequip,
	# re-equip doubles the bonus); the stored _applied_equipment_stats makes
	# each application idempotent.
	var equipment_stats := get_equipment_stats()
	var touched := {}
	for stat_name in _applied_equipment_stats:
		touched[stat_name] = true
	for stat_name in equipment_stats:
		touched[stat_name] = true
	for stat_name in touched:
		var prev: float = float(_applied_equipment_stats.get(stat_name, 0.0))
		var now: float = float(equipment_stats.get(stat_name, 0.0))
		var delta: float = now - prev
		if delta == 0.0:
			continue
		# Primaries are flat ints on the get_stat/set_stat pair (the player
		# and Entity share that surface). Combat modifiers (damage_reduction,
		# multipliers, regen) are floats the pair would truncate, so they land
		# straight on the stats block.
		if StatId.is_primary(stat_name):
			entity.set_stat(stat_name, entity.get_stat(stat_name) + int(delta))
		elif "stats" in entity:
			entity.stats[stat_name] = float(entity.stats.get(stat_name, 0.0)) + delta
	_applied_equipment_stats = equipment_stats.duplicate()

# ============ WEIGHT / ENCUMBRANCE ============

## Get current weight
func get_current_weight() -> float:
	return _current_weight

## Get max weight
func get_max_weight() -> float:
	return _max_weight

## Get encumbrance percentage (0.0 to 1.0+)
func get_encumbrance() -> float:
	if _max_weight <= 0:
		return 0.0
	return _current_weight / _max_weight

## Check if encumbered (over weight limit)
func is_encumbered() -> bool:
	return _current_weight > _max_weight

## Get speed penalty based on encumbrance
func get_speed_penalty() -> float:
	if not is_encumbered():
		return 1.0
	var over := _current_weight - _max_weight
	var penalty := over / _max_weight * _encumbrance_penalty
	return max(0.1, 1.0 - penalty)

## Set max weight (e.g., from strength stat or upgrades)
func set_max_weight(max_w: float) -> void:
	_max_weight = max_w
	weight_changed.emit(_current_weight, _max_weight, is_encumbered())

## Can carry item? (check weight)
func can_carry(item: Item) -> bool:
	var new_weight := item.weight * item.current_stack
	return _current_weight + new_weight <= _max_weight

## Get remaining carry capacity
func get_remaining_capacity() -> float:
	return max(0.0, _max_weight - _current_weight)

## Update weight tracking
func _update_weight(item: Item, direction: int = 1) -> void:
	if direction > 0:
		_current_weight += item.weight * item.current_stack
	else:
		_current_weight -= item.weight * item.current_stack
		_current_weight = max(0.0, _current_weight)
	weight_changed.emit(_current_weight, _max_weight, is_encumbered())

## Recalculate total weight from all items
func recalculate_weight() -> void:
	_current_weight = 0.0

	for item in _inventory:
		if item:
			_current_weight += item.weight * item.current_stack

	for item in _equipment.values():
		if item:
			_current_weight += item.weight * item.current_stack

	weight_changed.emit(_current_weight, _max_weight, is_encumbered())

# ============ BAG EXPANSION ============

# Extra bag slots (can be unlocked)
var _extra_bags: Array[Array] = []
var _unlocked_bags: int = 0
const MAX_BAGS: int = GameConfig.Inventory.MAX_BAGS
const BAG_SIZE: int = GameConfig.Inventory.BAG_SIZE

signal bag_expanded(bag_index: int, new_size: int)
signal bag_locked(bag_index: int)

## Expand inventory with a new bag
func expand_inventory() -> bool:
	if _unlocked_bags >= MAX_BAGS:
		return false

	var new_bag: Array = []
	for i in BAG_SIZE:
		new_bag.append(null)
	_extra_bags.append(new_bag)
	_unlocked_bags += 1

	bag_expanded.emit(_unlocked_bags - 1, BAG_SIZE)
	var gl = _resolve_service("GameLog")
	if gl:
		gl.info("InventoryComponent: Expanded inventory with bag %d" % (_unlocked_bags - 1))
	return true

## Get total inventory slots (base + bags)
func get_total_slots() -> int:
	return max_inventory_slots + (_unlocked_bags * BAG_SIZE)

## Get items from a specific bag
func get_bag_items(bag_index: int) -> Array:
	if bag_index < 0 or bag_index >= _extra_bags.size():
		return []
	return _extra_bags[bag_index]

## Add item to bag
func add_item_to_bag(bag_index: int, item: Item, slot: int = -1) -> bool:
	if bag_index < 0 or bag_index >= _extra_bags.size():
		return false

	var bag: Array = _extra_bags[bag_index]

	if slot < 0:
		slot = _find_empty_slot_in_bag(bag)

	if slot < 0 or slot >= bag.size():
		return false

	bag[slot] = item
	return true

## Find empty slot in bag
func _find_empty_slot_in_bag(bag: Array) -> int:
	for i in range(bag.size()):
		if bag[i] == null:
			return i
	return -1

## Is bag unlocked?
func is_bag_unlocked(bag_index: int) -> bool:
	return bag_index < _unlocked_bags

## Get unlocked bag count
func get_unlocked_bag_count() -> int:
	return _unlocked_bags

# ============ BANK / STORAGE ============

var _bank: Array = []
var _bank_size: int = 98
var _bank_expansion_count: int = 0
const MAX_BANK_EXPANSIONS: int = GameConfig.Inventory.MAX_BANK_EXPANSIONS
const BANK_EXPANSION_SIZE: int = 98

signal bank_item_added(item: Item, slot: int)
signal bank_item_removed(item: Item, slot: int)
signal bank_expanded(new_size: int)

## Initialize bank
func init_bank() -> void:
	if _bank.is_empty():
		for i in _bank_size:
			_bank.append(null)

## Add item to bank
func add_to_bank(item: Item, slot: int = -1) -> bool:
	init_bank()

	if item.stack_size > 1:
		var stacked := _try_stack_in_bank(item)
		if stacked >= 1:
			return true

	if slot < 0:
		slot = _find_empty_bank_slot()

	if slot < 0:
		return false

	_bank[slot] = item
	bank_item_added.emit(item, slot)
	return true

## Try to stack item in bank
func _try_stack_in_bank(item: Item) -> int:
	for i in range(_bank.size()):
		var bank_item: Item = _bank[i]
		if bank_item and bank_item.id == item.id:
			var space := bank_item.stack_size - bank_item.current_stack
			if space > 0:
				var to_add: int = mini(space, item.current_stack)
				bank_item.current_stack += to_add
				item.current_stack -= to_add
				return to_add
	return 0

## Find empty bank slot
func _find_empty_bank_slot() -> int:
	for i in range(_bank.size()):
		if _bank[i] == null:
			return i
	return -1

## Remove item from bank
func remove_from_bank(slot: int) -> Item:
	init_bank()
	if slot < 0 or slot >= _bank.size():
		return null

	var item: Item = _bank[slot]
	_bank[slot] = null
	if item:
		bank_item_removed.emit(item, slot)
	return item

## Get bank item
func get_bank_item(slot: int) -> Item:
	init_bank()
	if slot < 0 or slot >= _bank.size():
		return null
	return _bank[slot]

## Get bank size
func get_bank_size() -> int:
	return _bank_size

## Expand bank
func expand_bank() -> bool:
	if _bank_expansion_count >= MAX_BANK_EXPANSIONS:
		return false

	for i in range(BANK_EXPANSION_SIZE):
		_bank.append(null)

	_bank_size += BANK_EXPANSION_SIZE
	_bank_expansion_count += 1

	bank_expanded.emit(_bank_size)
	var gl = _resolve_service("GameLog")
	if gl:
		gl.info("InventoryComponent: Bank expanded to %d slots" % _bank_size)
	return true

## Get all bank items
func get_all_bank_items() -> Array:
	init_bank()
	var items: Array = []
	for item in _bank:
		if item:
			items.append(item)
	return items

## Move item from inventory to bank
func move_to_bank(inv_slot: int, bank_slot: int = -1) -> bool:
	var item: Item = remove_item(inv_slot)
	if not item:
		return false

	if not add_to_bank(item, bank_slot):
		add_item(item)
		return false

	return true

## Move item from bank to inventory
func move_to_inventory(bank_slot: int, inv_slot: int = -1) -> bool:
	var item: Item = remove_from_bank(bank_slot)
	if not item:
		return false

	if inv_slot >= 0:
		var existing: Item = _inventory[inv_slot] if inv_slot < _inventory.size() else null
		_inventory[inv_slot] = item
		if existing:
			add_to_bank(existing)
	else:
		if not add_item(item):
			add_to_bank(item)
			return false

	return true

# ============ ITEM DESTRUCTION / SELLING ============

var _sell_price_multiplier: float = 0.5

signal item_sold(item: Item, gold_amount: int)
signal item_destroyed(item: Item)

## Sell item (removes and gives gold)
func sell_item(slot: int, quantity: int = -1) -> int:
	var item: Item = _inventory[slot]
	if not item:
		return 0

	var price := _calculate_sell_price(item, quantity)

	if quantity < 0 or quantity >= item.current_stack:
		_inventory[slot] = null
		item_removed.emit(item, slot)
	else:
		item.current_stack -= quantity

	add_gold(price)
	item_sold.emit(item, price)
	var gl_sold = _resolve_service("GameLog")
	if gl_sold:
		gl_sold.info("InventoryComponent: Sold %s for %d gold" % [item.display_name, price])

	return price

## Calculate sell price
func _calculate_sell_price(item: Item, quantity: int = -1) -> int:
	var price = item.get("vendor_price")
	var base_price: int = price if price else 1
	if quantity < 0:
		quantity = item.current_stack
	return int(base_price * _sell_price_multiplier * quantity)

func _gl_destroyed(msg: String) -> void:
	var gl = _resolve_service("GameLog")
	if gl:
		gl.info("InventoryComponent: Destroyed " + msg)

## Destroy item (removes without gold)
func destroy_item(slot: int, quantity: int = -1) -> bool:
	var item: Item = _inventory[slot]
	if not item:
		return false

	if quantity < 0 or quantity >= item.current_stack:
		_inventory[slot] = null
		item_removed.emit(item, slot)
		_gl_destroyed("%s" % item.display_name)
	else:
		item.current_stack -= quantity
		_gl_destroyed("%d x %s" % [quantity, item.display_name])

	item_destroyed.emit(item)
	return true

## Set sell price multiplier
func set_sell_price_multiplier(multiplier: float) -> void:
	_sell_price_multiplier = clamp(multiplier, 0.0, 1.0)

## Get item value
func get_item_value(item: Item) -> int:
	return item.get("vendor_price") if item.get("vendor_price") else 1 * _sell_price_multiplier

## Sell all items of type
func sell_all_of_type(item_id: String) -> int:
	var total := 0
	for i in range(_inventory.size()):
		var item: Item = _inventory[i]
		if item and item.id == item_id:
			total += sell_item(i)
	return total

## Destroy all items of type
func destroy_all_of_type(item_id: String) -> int:
	var count: int = 0
	for i in range(_inventory.size()):
		var item: Item = _inventory[i]
		if item and item.id == item_id:
			destroy_item(i)
			count += 1
	return count
