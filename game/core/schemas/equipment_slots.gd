## EquipmentSlots - the one equip-slot vocabulary.
##
## Slot families and their appended capacity lanes live here, not in the
## inventory component and not in a second rule table. The component, the
## pure EquipmentLaw, and preview/UI readers all resolve the same arrays.
extends RefCounted
class_name EquipmentSlots

const Item = preload("res://core/schemas/item.gd")

const RING_SLOT_ORDER: Array = [
	Item.EquipSlot.RING_1, Item.EquipSlot.RING_2, Item.EquipSlot.RING_3,
	Item.EquipSlot.RING_4, Item.EquipSlot.RING_5, Item.EquipSlot.RING_6,
	Item.EquipSlot.RING_7, Item.EquipSlot.RING_8, Item.EquipSlot.RING_9,
	Item.EquipSlot.RING_10
]
const AMULET_SLOT_ORDER: Array = [
	Item.EquipSlot.NECKLACE, Item.EquipSlot.NECKLACE_2, Item.EquipSlot.NECKLACE_3
]
const BELT_SLOT_ORDER: Array = [
	Item.EquipSlot.BELT, Item.EquipSlot.BELT_2, Item.EquipSlot.BELT_3
]
const CLOAK_SLOT_ORDER: Array = [
	Item.EquipSlot.CLOAK, Item.EquipSlot.CLOAK_2, Item.EquipSlot.CLOAK_3
]
const FAMILIES: Array = ["ring", "amulet", "belt", "cloak"]


## Which capacity family a slot belongs to. Fixed slots return "".
static func family(slot: int) -> String:
	slot = int(slot)
	if RING_SLOT_ORDER.has(slot):
		return "ring"
	if AMULET_SLOT_ORDER.has(slot):
		return "amulet"
	if BELT_SLOT_ORDER.has(slot):
		return "belt"
	if CLOAK_SLOT_ORDER.has(slot):
		return "cloak"
	return ""


## The appended lanes for a family, in fill order.
static func slots_for_family(family_name: String) -> Array:
	match family_name:
		"ring":
			return RING_SLOT_ORDER
		"amulet":
			return AMULET_SLOT_ORDER
		"belt":
			return BELT_SLOT_ORDER
		"cloak":
			return CLOAK_SLOT_ORDER
		_:
			return []


## Live count for one family, clamped to the authored lane ceiling. A data
## record that asks for more lanes than exist can never open a phantom slot.
static func capacity_for(record: Resource, family_name: String) -> int:
	var lanes := slots_for_family(family_name)
	if lanes.is_empty() or record == null:
		return 0
	if not record.has_method("capacity_for_family"):
		return 0
	return clampi(int(record.capacity_for_family(family_name)), 0, lanes.size())


static func is_known_slot(slot: int) -> bool:
	return int(slot) >= 0 and int(slot) < Item.EquipSlot.keys().size()


static func slot_name(slot: int) -> String:
	var names := Item.EquipSlot.keys()
	return str(names[slot]).to_lower() if is_known_slot(slot) else "slot_%d" % slot
