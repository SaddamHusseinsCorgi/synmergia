## EquipmentLaw - the pure structural law for one equipment snapshot.
##
## This file owns WHAT a legal equipment state is. It does not mutate, time,
## or report; EquipmentGate owns transition history and InventoryComponent
## owns the atomic swap. Keeping the law pure means the same validator can
## serve live equip, save sanitization, lockstep replays, and shard-side
## audit without a second copy.
##
## The hand state machine is the point:
##   unarmed / shield_only / one_handed / one_handed_wrist /
##   one_handed_shield / dual_wield / two_handed / two_handed_wrist
## A two-hander permits only an empty off hand or a wrist shield. A normal
## shield is legal only beside a one-hander (or alone). An off-hand weapon
## requires a one-handed main hand. No item can occupy two slots, and no
## unique id can be equipped twice.
extends RefCounted
class_name EquipmentLaw

const Item = preload("res://core/schemas/item.gd")
const Slots = preload("res://core/schemas/equipment_slots.gd")

const POSTURE_INVALID := "invalid"
const POSTURE_UNARMED := "unarmed"
const POSTURE_SHIELD_ONLY := "shield_only"
const POSTURE_ONE_HANDED := "one_handed"
const POSTURE_ONE_HANDED_WRIST := "one_handed_wrist"
const POSTURE_ONE_HANDED_SHIELD := "one_handed_shield"
const POSTURE_DUAL_WIELD := "dual_wield"
const POSTURE_TWO_HANDED := "two_handed"
const POSTURE_TWO_HANDED_WRIST := "two_handed_wrist"

## Suspicious codes are structural attempts a normal UI never produces:
## putting a breather in HEAD, a helm in BREATHER, one item in two slots,
## an unknown slot id, or a reentrant/timing burst. UI-legality refusals
## (e.g. full shield beside a two-hander) stay non-suspicious.
const SUSPICIOUS_CODES: Array = [
	"unknown_slot",
	"slot_identity",
	"head_identity",
	"breather_identity",
	"tablet_identity",
	"duplicate_instance",
	"duplicate_unique",
	"preexisting_invalid_state",
	"reentrant_transition",
	"hotswap_burst",
	"hotswap_hold",
]


## Can this item legally occupy target_slot in this snapshot? The snapshot
## already contains every other occupied slot. require_usable is false on
## load so a broken-but-authoured item is preserved for repair instead of
## being treated as a cross-slot hack.
static func can_place(item: Item, target_slot: int, equipment: Dictionary, capacity: Resource, require_usable: bool = false) -> Dictionary:
	if item == null:
		return _deny("null_item", "no item", target_slot, "")
	if not Slots.is_known_slot(target_slot):
		return _deny("unknown_slot", "slot %d is outside the EquipSlot vocabulary" % target_slot, target_slot, "")
	if int(item.equip_slot) == int(Item.EquipSlot.NONE):
		return _deny("no_equip_slot", "%s has no authored equip slot" % item.id, target_slot, item.id)
	if require_usable and not item.can_equip():
		return _deny("unusable_item", "%s cannot be equipped in its current state" % item.id, target_slot, item.id)

	# Layer identity is hard law, even if a resource or save is hand-edited.
	if target_slot == Item.EquipSlot.HEAD and int(item.item_category) != int(Item.ItemCategory.ARMOR):
		return _deny("head_identity", "HEAD accepts armor only", target_slot, item.id, true)
	if target_slot == Item.EquipSlot.BREATHER and not item.is_breather():
		return _deny("breather_identity", "BREATHER accepts only a breather", target_slot, item.id, true)
	if target_slot == Item.EquipSlot.TABLET and not item.is_tablet():
		return _deny("tablet_identity", "TABLET accepts only a tablet", target_slot, item.id, true)
	# A two-hander attempted in the off hand is a hand-posture refusal, not a
	# suspicious cross-slot hack; classify it before the fixed-slot identity
	# check so a normal UI mis-target does not raise anti-cheat suspicion.
	if target_slot == Item.EquipSlot.OFF_HAND and item.is_two_handed:
		return _deny("two_handed_in_offhand", "a two-handed item cannot live in the off hand", target_slot, item.id)

	var base_family := Slots.family(int(item.equip_slot))
	if base_family.is_empty():
		# Fixed slots have no capacity count. A one-hander's authored base
		# is MAIN_HAND but the hand law may put it in OFF_HAND.
		if int(target_slot) != int(item.equip_slot):
			if not (int(target_slot) == int(Item.EquipSlot.OFF_HAND) and item.is_one_handed_weapon()):
				return _deny("slot_identity", "%s authors slot %d, not %d" % [item.id, int(item.equip_slot), target_slot], target_slot, item.id, true)
	else:
		if Slots.family(target_slot) != base_family:
			return _deny("slot_identity", "%s belongs to the %s family" % [item.id, base_family], target_slot, item.id, true)
		var lanes := Slots.slots_for_family(base_family)
		var count := Slots.capacity_for(capacity, base_family)
		var lane_index := lanes.find(int(target_slot))
		if count <= 0 or lane_index < 0 or lane_index >= count:
			return _deny("capacity_lane", "%s lane is outside the authored %s capacity" % [item.id, base_family], target_slot, item.id)
		var occupied := 0
		for i in range(count):
			if int(lanes[i]) == int(target_slot):
				continue
			if equipment.get(int(lanes[i])) != null:
				occupied += 1
		if occupied >= count:
			return _deny("capacity_full", capacity_message(base_family, count), target_slot, item.id)

	# Hand state machine. Every branch starts from the proposed snapshot, so
	# the caller cannot validate against a stale "before" hand.
	if target_slot == Item.EquipSlot.MAIN_HAND:
		var main_ok: bool = item.is_one_handed_weapon() or _is_two_handed_weapon(item)
		if not main_ok:
			return _deny("main_not_weapon", "%s is not a main-hand weapon" % item.id, target_slot, item.id)
		if _is_two_handed_weapon(item):
			var off = equipment.get(int(Item.EquipSlot.OFF_HAND))
			if off != null and not off.is_wrist_shield():
				return _deny("two_handed_offhand_conflict", "a two-hander permits only a wrist shield in the off hand", target_slot, item.id)
	elif target_slot == Item.EquipSlot.OFF_HAND:
		var main = equipment.get(int(Item.EquipSlot.MAIN_HAND))
		if item.is_one_handed_weapon():
			if main == null or not main.is_one_handed_weapon():
				return _deny("offhand_weapon_needs_one_hand_main", "an off-hand weapon requires a one-handed main hand", target_slot, item.id)
		elif item.is_shield():
			if main != null and _is_two_handed_weapon(main) and not item.is_wrist_shield():
				return _deny("two_handed_offhand_conflict", "only a wrist shield may ride beside a two-hander", target_slot, item.id)
		else:
			# The off hand is a weapon/shield lane. A future focus/orb family
			# must author its own posture and add it here; an arbitrary item
			# cannot ride in the hand because it happened to name slot 8.
			return _deny("offhand_not_weapon", "%s is not an off-hand weapon or shield" % item.id, target_slot, item.id)

	return {"ok": true, "code": "", "reason": "", "slot": target_slot, "item_id": item.id, "suspicious": false}


## Validate every slot in one snapshot. Violations are per-slot so the load
## sanitizer can bag exactly the illegal item and preserve the rest.
static func validate_state(equipment: Dictionary, capacity: Resource) -> Dictionary:
	var violations: Array = []
	var seen_instances: Dictionary = {}
	var seen_unique: Dictionary = {}
	for raw_slot in equipment.keys():
		var slot := int(raw_slot)
		var item = equipment.get(raw_slot)
		if item == null:
			continue
		if not Slots.is_known_slot(slot):
			violations.append(_deny("unknown_slot", "equipment key %d is outside the EquipSlot vocabulary" % slot, slot, str(item.id), true))
			continue
		var place := can_place(item, slot, equipment, capacity, false)
		if not place.get("ok", false):
			violations.append(place)
			continue
		var instance_key := str(item.get_instance_id())
		if seen_instances.has(instance_key):
			violations.append(_deny("duplicate_instance", "%s occupies more than one slot" % item.id, slot, item.id, true))
			continue
		seen_instances[instance_key] = slot
		if item.unique:
			var unique_key := str(item.id)
			if seen_unique.has(unique_key):
				violations.append(_deny("duplicate_unique", "unique item %s is equipped twice" % item.id, slot, item.id, true))
				continue
			seen_unique[unique_key] = slot

	var state := {
		"ok": violations.is_empty(),
		"violations": violations,
		"posture": posture_of(equipment),
		"hand_fingerprint": hand_fingerprint(equipment),
		"fingerprint": fingerprint(equipment),
	}
	return state


## The readable hand posture of a snapshot. Invalid structural states return
## "invalid"; validators should use validate_state for the reason.
static func posture_of(equipment: Dictionary) -> String:
	var main = equipment.get(int(Item.EquipSlot.MAIN_HAND))
	var off = equipment.get(int(Item.EquipSlot.OFF_HAND))
	if main == null:
		if off == null:
			return POSTURE_UNARMED
		if off.is_shield():
			return POSTURE_SHIELD_ONLY
		return POSTURE_INVALID
	if not (main.is_one_handed_weapon() or _is_two_handed_weapon(main)):
		return POSTURE_INVALID
	if _is_two_handed_weapon(main):
		if off == null:
			return POSTURE_TWO_HANDED
		if off.is_wrist_shield():
			return POSTURE_TWO_HANDED_WRIST
		return POSTURE_INVALID
	if off == null:
		return POSTURE_ONE_HANDED
	if off.is_one_handed_weapon():
		return POSTURE_DUAL_WIELD
	if off.is_wrist_shield():
		return POSTURE_ONE_HANDED_WRIST
	if off.is_shield():
		return POSTURE_ONE_HANDED_SHIELD
	return POSTURE_INVALID


## The hand-only identity used for hotswap detection: accessory churn is not a
## weapon swap, but replacing a main or off hand item is.
static func hand_fingerprint(equipment: Dictionary) -> String:
	return "%s|%s" % [
		_fingerprint_item(equipment.get(int(Item.EquipSlot.MAIN_HAND))),
		_fingerprint_item(equipment.get(int(Item.EquipSlot.OFF_HAND))),
	]


## Stable full-state fingerprint. Slot keys are sorted so dictionary order can
## never make the same state look different.
static func fingerprint(equipment: Dictionary) -> String:
	var keys: Array = equipment.keys()
	keys.sort()
	var parts: Array = []
	for raw_slot in keys:
		var item = equipment.get(raw_slot)
		if item != null:
			parts.append("%d=%s" % [int(raw_slot), _fingerprint_item(item)])
	return "|".join(parts)


## The default target for a bag item. Kept here so preview and live equip use
## one fill order: a second one-hander fills the empty off hand, otherwise a
## capacity family fills the first empty legal lane, then replaces lane one.
static func default_slot(item: Item, equipment: Dictionary, capacity: Resource) -> int:
	if item == null:
		return int(Item.EquipSlot.NONE)
	var slot := int(item.equip_slot)
	if slot == int(Item.EquipSlot.MAIN_HAND) and item.is_one_handed_weapon():
		var main = equipment.get(int(Item.EquipSlot.MAIN_HAND))
		var off = equipment.get(int(Item.EquipSlot.OFF_HAND))
		if main != null and off == null and main.is_one_handed_weapon():
			return int(Item.EquipSlot.OFF_HAND)
	var family_name := Slots.family(slot)
	if family_name.is_empty():
		return slot
	var count := Slots.capacity_for(capacity, family_name)
	if count <= 0:
		return int(Item.EquipSlot.NONE)
	var lanes := Slots.slots_for_family(family_name)
	for i in range(mini(count, lanes.size())):
		if equipment.get(int(lanes[i])) == null:
			return int(lanes[i])
	return int(lanes[0]) if not lanes.is_empty() else int(Item.EquipSlot.NONE)


static func is_suspicious_code(code: String) -> bool:
	return SUSPICIOUS_CODES.has(code)


static func _is_two_handed_weapon(item) -> bool:
	return item != null \
		and int(item.item_category) == int(Item.ItemCategory.WEAPON) \
		and int(item.weapon_type) != int(Item.WeaponType.NONE) \
		and int(item.weapon_type) != int(Item.WeaponType.SHIELD) \
		and bool(item.is_two_handed)

static func _fingerprint_item(item) -> String:
	if item == null:
		return "-"
	return "%s#%d" % [str(item.id), int(item.get_instance_id())]


static func _deny(code: String, reason: String, slot: int, item_id: String, suspicious: bool = false) -> Dictionary:
	return {
		"ok": false,
		"code": code,
		"reason": reason,
		"slot": slot,
		"item_id": item_id,
		"suspicious": suspicious or is_suspicious_code(code),
	}


static func capacity_message(family_name: String, count: int) -> String:
	return "%s capacity is full (%d)" % [family_name, count]
