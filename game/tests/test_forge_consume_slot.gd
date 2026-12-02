# test_forge_consume_slot.gd - the forge burns the SACRIFICE, by its slot.
#
# BlacksmithService._consume_instance found the sacrifice's index in the
# null-skipping get_all_items() list and passed that index to
# remove_item(), which is slot-addressed. A live bag has empty slots (any
# item that ever left leaves one), so with a gap ahead of the sacrifice the
# forge removed whatever sat in the earlier slot -- here the upgrade TARGET
# itself -- and the sacrifice stayed in the bag to be fed again.
#
# The receipt: a bag in the tree (real slots), filler / target / sacrifice
# / ore, one empty slot ahead of them; one upgrade attempt (either outcome)
# must take exactly the sacrifice and one ore, and leave the target and
# the filler where they were.
extends SceneTree

const Item = preload("res://core/schemas/item.gd")
const InventoryComponent = preload("res://core/components/inventory_component.gd")

var _fails: int = 0
var _checks: int = 0

func _init() -> void:
	call_deferred("_run")

func _check(label: String, cond: bool) -> void:
	_checks += 1
	if cond:
		print("  PASS " + label)
	else:
		_fails += 1
		print("  FAIL " + label)

func _count(inv, id: String) -> int:
	var n := 0
	for i in range(inv.get_total_slots()):
		var it = inv.get_item(i)
		if it != null and it.id == id:
			n += maxi(1, int(it.current_stack))
	return n

func _weapon(id: String, dmg_max: int) -> Item:
	var it := Item.new()
	it.id = id
	it.display_name = id
	it.item_category = Item.ItemCategory.WEAPON
	it.rarity = 0
	it.stack_size = 1
	it.weapon_damage_min = 1
	it.weapon_damage_max = dmg_max
	return it

func _run() -> void:
	await process_frame
	var bs: Node = root.get_node_or_null("BlacksmithService")
	var ds: Node = root.get_node_or_null("DataService")
	var inv_svc: Node = root.get_node_or_null("InventoryService")
	_check("BlacksmithService/DataService/InventoryService present", bs != null and ds != null and inv_svc != null)
	if bs == null or ds == null or inv_svc == null:
		_finish()
		return
	var ore: Item = ds.get_item("res_iron_ore")
	_check("iron ore resolves", ore != null)
	if ore == null:
		_finish()
		return

	var pid := "forge_slot_probe"
	var bag := InventoryComponent.new()
	bag.set_owner_id(pid)
	root.add_child(bag)
	inv_svc.register_inventory(pid, bag)

	bag.add_item(_weapon("forge_slot_gone", 2), 1)       # slot 0, emptied below
	bag.add_item(_weapon("forge_slot_filler", 2), 1)     # slot 1
	bag.add_item(_weapon("forge_slot_target", 5), 1)     # slot 2
	bag.add_item(_weapon("forge_slot_sacrifice", 9), 1)  # slot 3
	bag.add_item(ore, 2)                                 # slot 4
	bag.remove_item(bag.find_item("forge_slot_gone"), -1)
	_check("slot 0 is empty ahead of the forge goods", bag.get_item(0) == null)

	var target: Item = bag.get_item(bag.find_item("forge_slot_target"))
	var sacrifice: Item = bag.get_item(bag.find_item("forge_slot_sacrifice"))
	var r: Dictionary = bs.attempt_upgrade(pid, bag, target, sacrifice, ore)
	_check("the attempt ran (ok or forge_ate_it: %s)" % str(r), \
		bool(r.get("ok", false)) or str(r.get("reason", "")) == "forge_ate_it")
	_check("the sacrifice left the bag (count %d)" % _count(bag, "forge_slot_sacrifice"), \
		_count(bag, "forge_slot_sacrifice") == 0)
	_check("the target is still in the bag (count %d)" % _count(bag, "forge_slot_target"), \
		_count(bag, "forge_slot_target") == 1)
	_check("the filler is untouched (count %d)" % _count(bag, "forge_slot_filler"), \
		_count(bag, "forge_slot_filler") == 1)
	_check("exactly one ore was burned (count %d)" % _count(bag, ore.id), _count(bag, ore.id) == 1)

	inv_svc.unregister_inventory(pid)
	inv_svc.persist_inventory(pid)
	bag.queue_free()
	_finish()

func _finish() -> void:
	print("--- FORGE CONSUME SLOT: %d passed, %d failed ---" % [_checks - _fails, _fails])
	quit(0 if _fails == 0 else 1)
