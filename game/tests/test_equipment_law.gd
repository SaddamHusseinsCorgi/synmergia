## test_equipment_law.gd - the general equipment slot/transition law.
##
## Covers the hand state machine, layer identity, capacity lanes, duplicate
## instance/unique checks, hotswap history, reentrancy, atomic component
## rollback, and the AntiCheat escalation seam.
extends SceneTree

const Inv = preload("res://core/components/inventory_component.gd")
const ItemScript = preload("res://core/schemas/item.gd")
const Law = preload("res://core/equipment/equipment_law.gd")
const Gate = preload("res://core/equipment/equipment_gate.gd")
const Capacity = preload("res://core/schemas/equipment_capacity_data.gd")
const Rules = preload("res://core/schemas/equipment_rule_data.gd")

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("--- EQUIPMENT LAW: %d passed, %d failed ---" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)

func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("  [FAIL] ", msg)

func _item(id: String, weapon_type: int = ItemScript.WeaponType.SWORD, two_handed: bool = false) -> Resource:
	var item = ItemScript.new()
	item.id = id
	item.display_name = id
	item.item_category = ItemScript.ItemCategory.WEAPON
	item.equip_slot = ItemScript.EquipSlot.MAIN_HAND
	item.weapon_type = weapon_type
	item.weapon_damage_min = 10
	item.weapon_damage_max = 20
	item.is_two_handed = two_handed
	item.max_durability = 100
	item.current_durability = 100
	return item

func _shield(id: String, wrist: bool = false) -> Resource:
	var item = ItemScript.new()
	item.id = id
	item.display_name = id
	item.item_category = ItemScript.ItemCategory.WEAPON
	item.equip_slot = ItemScript.EquipSlot.OFF_HAND
	item.weapon_type = ItemScript.WeaponType.SHIELD
	item.shield_type = ItemScript.ShieldType.WRIST if wrist else ItemScript.ShieldType.NORMAL
	item.max_durability = 100
	item.current_durability = 100
	return item

func _ring(id: String) -> Resource:
	var item = ItemScript.new()
	item.id = id
	item.display_name = id
	item.item_category = ItemScript.ItemCategory.ACCESSORY
	item.equip_slot = ItemScript.EquipSlot.RING_1
	item.accessory_type = ItemScript.AccessoryType.RING
	item.max_durability = 0
	item.current_durability = 0
	return item

func _codes(state: Dictionary) -> Array:
	var out: Array = []
	for violation in state.get("violations", []):
		out.append(str(violation.get("code", "")))
	return out

func _bag() -> InventoryComponent:
	var bag = Inv.new()
	bag.name = "LawBag"
	root.add_child(bag)
	return bag

func _run() -> void:
	var cap = Capacity.new()

	# --- A. Hand state machine -------------------------------------------
	var sword = _item("law_sword")
	var dagger = _item("law_dagger", ItemScript.WeaponType.DAGGER)
	var axe = _item("law_axe", ItemScript.WeaponType.AXE)
	var greatsword = _item("law_greatsword", ItemScript.WeaponType.SWORD, true)
	var shield = _shield("law_shield")
	var wrist = _shield("law_wrist", true)

	var empty := Law.validate_state({}, cap)
	_check(empty.get("ok", false) and empty.get("posture") == Law.POSTURE_UNARMED,
		"an empty equipment state is legal and unarmed")

	var one := Law.validate_state({ItemScript.EquipSlot.MAIN_HAND: sword}, cap)
	_check(one.get("ok", false) and one.get("posture") == Law.POSTURE_ONE_HANDED,
		"one one-hander is the one_handed posture")

	var shielded := Law.validate_state({
		ItemScript.EquipSlot.MAIN_HAND: sword,
		ItemScript.EquipSlot.OFF_HAND: shield,
	}, cap)
	_check(shielded.get("ok", false) and shielded.get("posture") == Law.POSTURE_ONE_HANDED_SHIELD,
		"a one-hander plus a full shield is the one_handed_shield posture")

	var wrister := Law.validate_state({
		ItemScript.EquipSlot.MAIN_HAND: sword,
		ItemScript.EquipSlot.OFF_HAND: wrist,
	}, cap)
	_check(wrister.get("ok", false) and wrister.get("posture") == Law.POSTURE_ONE_HANDED_WRIST,
		"a one-hander plus a wrist shield is the one_handed_wrist posture")

	var dual := Law.validate_state({
		ItemScript.EquipSlot.MAIN_HAND: sword,
		ItemScript.EquipSlot.OFF_HAND: dagger,
	}, cap)
	_check(dual.get("ok", false) and dual.get("posture") == Law.POSTURE_DUAL_WIELD,
		"two one-handers are the dual_wield posture")

	var two := Law.validate_state({ItemScript.EquipSlot.MAIN_HAND: greatsword}, cap)
	_check(two.get("ok", false) and two.get("posture") == Law.POSTURE_TWO_HANDED,
		"a two-hander alone is the two_handed posture")

	var two_wrist := Law.validate_state({
		ItemScript.EquipSlot.MAIN_HAND: greatsword,
		ItemScript.EquipSlot.OFF_HAND: wrist,
	}, cap)
	_check(two_wrist.get("ok", false) and two_wrist.get("posture") == Law.POSTURE_TWO_HANDED_WRIST,
		"a two-hander plus a wrist shield is the two_handed_wrist posture")

	var two_shield := Law.validate_state({
		ItemScript.EquipSlot.MAIN_HAND: greatsword,
		ItemScript.EquipSlot.OFF_HAND: shield,
	}, cap)
	_check(not two_shield.get("ok", true) and _codes(two_shield).has("two_handed_offhand_conflict"),
		"a two-hander plus a full shield is structurally illegal")

	var lone_off := Law.validate_state({ItemScript.EquipSlot.OFF_HAND: dagger}, cap)
	_check(not lone_off.get("ok", true) and _codes(lone_off).has("offhand_weapon_needs_one_hand_main"),
		"an off-hand weapon cannot float without a one-handed main")

	var lone_shield := Law.validate_state({ItemScript.EquipSlot.OFF_HAND: shield}, cap)
	_check(lone_shield.get("ok", false) and lone_shield.get("posture") == Law.POSTURE_SHIELD_ONLY,
		"a shield alone is a legal shield_only posture")

	# --- B. Layer identity, capacity, duplicates -------------------------
	var helm = load("res://data/armors/arm_diving_helm.tres")
	var breather = load("res://data/accessories/acc_breather_reed.tres")
	var tablet = load("res://data/accessories/acc_tablet_wayfarer.tres")

	var bad_breather := Law.validate_state({ItemScript.EquipSlot.HEAD: breather}, cap)
	_check(not bad_breather.get("ok", true) and _codes(bad_breather).has("head_identity"),
		"a breather cannot occupy HEAD")
	var bad_helm := Law.validate_state({ItemScript.EquipSlot.BREATHER: helm}, cap)
	_check(not bad_helm.get("ok", true) and _codes(bad_helm).has("breather_identity"),
		"a helm cannot occupy BREATHER")
	var bad_tablet := Law.validate_state({ItemScript.EquipSlot.HEAD: tablet}, cap)
	_check(not bad_tablet.get("ok", true) and _codes(bad_tablet).has("head_identity"),
		"a tablet cannot occupy HEAD as armor")
	var helm_at_chest := Law.validate_state({ItemScript.EquipSlot.CHEST: helm}, cap)
	_check(not helm_at_chest.get("ok", true) and _codes(helm_at_chest).has("slot_identity"),
		"a HEAD helm cannot slide into the CHEST lane")
	var unknown_slot := Law.validate_state({99: _ring("law_unknown")}, cap)
	_check(not unknown_slot.get("ok", true) and _codes(unknown_slot).has("unknown_slot"),
		"an equipment key outside the vocabulary is rejected")

	var focus = ItemScript.new()
	focus.id = "law_focus"
	focus.display_name = "Law Focus"
	focus.item_category = ItemScript.ItemCategory.ACCESSORY
	focus.equip_slot = ItemScript.EquipSlot.OFF_HAND
	focus.max_durability = 0
	focus.current_durability = 0
	var off_hand_focus := Law.validate_state({
		ItemScript.EquipSlot.MAIN_HAND: sword,
		ItemScript.EquipSlot.OFF_HAND: focus,
	}, cap)
	_check(not off_hand_focus.get("ok", true) and _codes(off_hand_focus).has("offhand_not_weapon"),
		"the off hand rejects a non-weapon/non-shield item")
	var authored_off_two = _item("law_off_greatsword", ItemScript.WeaponType.SWORD, true)
	authored_off_two.equip_slot = ItemScript.EquipSlot.OFF_HAND
	var two_in_off := Law.validate_state({ItemScript.EquipSlot.OFF_HAND: authored_off_two}, cap)
	_check(not two_in_off.get("ok", true) and _codes(two_in_off).has("two_handed_in_offhand"),
		"a two-hander authored into the off hand is rejected")

	var two_rings := {
		ItemScript.EquipSlot.RING_1: _ring("law_ring_a"),
		ItemScript.EquipSlot.RING_2: _ring("law_ring_b"),
	}
	_check(Law.validate_state(two_rings, cap).get("ok", false),
		"two rings fit the authored 2-ring capacity")
	var three_rings := two_rings.duplicate()
	three_rings[ItemScript.EquipSlot.RING_3] = _ring("law_ring_c")
	_check(not Law.validate_state(three_rings, cap).get("ok", true),
		"a third ring is outside the authored capacity")

	var duplicate_item = _item("law_duplicate")
	var duplicate_state := {
		ItemScript.EquipSlot.MAIN_HAND: duplicate_item,
		ItemScript.EquipSlot.OFF_HAND: duplicate_item,
	}
	_check(not Law.validate_state(duplicate_state, cap).get("ok", true),
		"one item instance cannot occupy two slots")

	var unique_a = _ring("law_unique")
	unique_a.unique = true
	var unique_b = _ring("law_unique")
	unique_b.unique = true
	var unique_state := {
		ItemScript.EquipSlot.RING_1: unique_a,
		ItemScript.EquipSlot.RING_2: unique_b,
	}
	_check(not Law.validate_state(unique_state, cap).get("ok", true),
		"a unique item id cannot be equipped twice")

	# --- C. Default slot / preview ---------------------------------------
	var fill := Law.default_slot(axe, {ItemScript.EquipSlot.MAIN_HAND: sword}, cap)
	_check(fill == ItemScript.EquipSlot.OFF_HAND,
		"a second one-hander defaults to the empty off hand")
	var ring_fill := Law.default_slot(_ring("law_ring_d"), two_rings, cap)
	_check(ring_fill == ItemScript.EquipSlot.RING_1,
		"a full ring family replaces the primary lane")

	# --- D. Gate hotswap + reentrancy -----------------------------------
	var rules = Rules.new()
	rules.max_hand_swaps = 2
	rules.hand_window_ms = 10000
	var gate = Gate.new("law_gate", rules)
	var start := {}
	var hand_one := {ItemScript.EquipSlot.MAIN_HAND: sword}
	var v1 := gate.evaluate(start, hand_one, cap)
	_check(v1.get("ok", false), "the first hand change passes the gate")
	gate.commit(start, hand_one)
	var hand_two := {ItemScript.EquipSlot.MAIN_HAND: dagger}
	var v2 := gate.evaluate(hand_one, hand_two, cap)
	_check(v2.get("ok", false), "the second hand change passes the gate")
	gate.commit(hand_one, hand_two)
	var hand_three := {ItemScript.EquipSlot.MAIN_HAND: axe}
	var v3 := gate.evaluate(hand_two, hand_three, cap)
	_check(not v3.get("ok", true) and v3.get("code") == "hotswap_burst" and v3.get("suspicious", false),
		"the third hand change inside the window is a hotswap burst")

	gate.begin_mutation()
	var reentrant := gate.evaluate(hand_three, hand_one, cap)
	_check(not reentrant.get("ok", true) and reentrant.get("code") == "reentrant_transition",
		"a nested equip transition is rejected")
	gate.end_mutation()

	var glitched_before := {
		ItemScript.EquipSlot.MAIN_HAND: greatsword,
		ItemScript.EquipSlot.OFF_HAND: shield,
	}
	var laundered := gate.evaluate(glitched_before, hand_one, cap)
	_check(not laundered.get("ok", true)
		and laundered.get("code") == "preexisting_invalid_state"
		and laundered.get("suspicious", false),
		"an already-illegal prior hand state cannot be laundered by a new equip")

	var churn_gate = Gate.new("law_churn", rules)
	churn_gate.commit({}, hand_one)
	var ring_before := {ItemScript.EquipSlot.MAIN_HAND: sword}
	var ring_after := {
		ItemScript.EquipSlot.MAIN_HAND: sword,
		ItemScript.EquipSlot.RING_1: _ring("law_churn_ring"),
	}
	_check(churn_gate.evaluate(ring_before, ring_after, cap).get("ok", false),
		"accessory churn is legal between hand changes")
	churn_gate.commit(ring_before, ring_after)
	_check(churn_gate.history().size() == 1,
		"accessory churn does not consume the hand-hotswap budget")

	# --- E. Atomic component rollback ------------------------------------
	var bag = _bag()
	bag.add_item(sword)
	bag.add_item(shield)
	bag.add_item(greatsword)
	_check(bag.equip_item(bag.find_item("law_sword")), "the 1H sword equips")
	_check(bag.equip_item(bag.find_item("law_shield")), "the full shield equips beside it")
	var before_two_hand := bag.get_all_equipment()
	var greatsword_slot := bag.find_item("law_greatsword")
	_check(not bag.equip_item(greatsword_slot, ItemScript.EquipSlot.MAIN_HAND),
		"a 2H main cannot replace a 1H main while a full shield is equipped")
	_check(bag.get_equipped(ItemScript.EquipSlot.MAIN_HAND) == before_two_hand[ItemScript.EquipSlot.MAIN_HAND]
		and bag.get_equipped(ItemScript.EquipSlot.OFF_HAND) == before_two_hand[ItemScript.EquipSlot.OFF_HAND]
		and bag.find_item("law_greatsword") >= 0,
		"a refused 2H swap leaves both hands and the bag unchanged")

	var law_bag = _bag()
	law_bag.add_item(sword)
	law_bag.add_item(dagger)
	_check(law_bag.equip_item(law_bag.find_item("law_sword")), "the main sword equips for the unequip law")
	_check(law_bag.equip_item(law_bag.find_item("law_dagger")), "the off-hand dagger equips")
	_check(not law_bag.unequip_item(ItemScript.EquipSlot.MAIN_HAND),
		"removing the main hand is refused while a one-handed off-hand weapon remains")
	_check(law_bag.get_equipped(ItemScript.EquipSlot.MAIN_HAND) != null
		and law_bag.get_equipped(ItemScript.EquipSlot.OFF_HAND) != null,
		"the refused unequip leaves the dual-wield pair intact")

	var two_bag = _bag()
	two_bag.add_item(greatsword)
	two_bag.add_item(wrist)
	_check(two_bag.equip_item(two_bag.find_item("law_greatsword")), "the 2H main equips")
	_check(two_bag.equip_item(two_bag.find_item("law_wrist")), "the wrist shield equips beside the 2H")
	_check(two_bag.get_equipped(ItemScript.EquipSlot.OFF_HAND) != null,
		"the 2H + wrist posture survives the live gate")

	# The component reads the same data record. A shard can lower the window
	# without touching code, and the gate must obey it.
	var hot_rules = Rules.new()
	hot_rules.max_hand_swaps = 2
	hot_rules.hand_window_ms = 10000
	var hot_bag = Inv.new()
	hot_bag.name = "HotBag"
	hot_bag.equipment_rules_override = hot_rules
	root.add_child(hot_bag)
	hot_bag.add_item(_item("hot_sword"))
	hot_bag.add_item(_item("hot_dagger", ItemScript.WeaponType.DAGGER))
	hot_bag.add_item(_item("hot_axe", ItemScript.WeaponType.AXE))
	_check(hot_bag.equip_item(hot_bag.find_item("hot_sword")), "the first hand item passes the component gate")
	_check(hot_bag.equip_item(hot_bag.find_item("hot_dagger")), "the second hand item passes the component gate")
	_check(not hot_bag.equip_item(hot_bag.find_item("hot_axe")),
		"the configured third hand change is refused by the component gate")
	_check(hot_bag.find_item("hot_axe") >= 0
		and hot_bag.get_equipped(ItemScript.EquipSlot.MAIN_HAND) != null
		and hot_bag.get_equipped(ItemScript.EquipSlot.OFF_HAND) != null,
		"a hotswap refusal leaves the bag and both hands intact")

	# A full-loot strip is one atomic state move. Protected gear stays on
	# the body; the returned drop list contains each unprotected item once.
	var loot_bag = _bag()
	loot_bag.add_item(_item("loot_sword"))
	_check(loot_bag.equip_item(loot_bag.find_item("loot_sword")), "the loot sword equips")
	var protected_tablet = tablet.duplicate()
	protected_tablet.soulbound = true
	_check(loot_bag.equip_direct(protected_tablet, ItemScript.EquipSlot.TABLET),
		"the soulbound tablet equips in its own layer")
	var stripped: Array = loot_bag.strip_equipment_for_loot()
	_check(stripped.size() == 1 and str(stripped[0].id) == "loot_sword",
		"the full-loot strip returns the unprotected item exactly once")
	_check(loot_bag.get_equipped(ItemScript.EquipSlot.MAIN_HAND) == null
		and loot_bag.get_equipped(ItemScript.EquipSlot.TABLET) != null,
		"the full-loot strip leaves protected gear equipped and the hands empty")

	# --- F. Suspicious cross-slot reaches AntiCheat ----------------------
	var ac = root.get_node_or_null("AntiCheatService")
	if ac == null:
		_check(false, "AntiCheatService autoload is present")
	else:
		var probe = _bag()
		probe.set_owner_id("law_probe")
		var prior := float(ac.get_suspicion("law_probe"))
		_check(not probe.equip_direct(breather.duplicate(), ItemScript.EquipSlot.HEAD),
			"a breather re-authored into HEAD is refused live")
		_check(float(ac.get_suspicion("law_probe")) > prior,
			"a suspicious cross-slot attempt reaches AntiCheatService")
		ac.unregister_player("law_probe")

	print("--- EQUIPMENT LAW DONE ---")
