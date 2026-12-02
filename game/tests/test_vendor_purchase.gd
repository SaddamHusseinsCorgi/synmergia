# test_vendor_purchase.gd - a vendor purchase delivers what it charges for.
#
# The shop's quantity spinner runs to the shelf's stock (9999 on an
# unlimited vendor). VendorService.buy_item charged price * qty, then built
# ONE instance with current_stack = min(qty, stack_size) and added it: a
# player buying 3 swords paid for 3 and got 1, buying 25 of a 20-stack paid
# for 25 and got 20. The add's own refusal (weight) was ignored, so the
# coin was taken and nothing arrived.
#
#   A. qty 3 of a non-stacking item -> 3 in the bag, 3x price paid.
#   B. qty 25 of a 20-stack item -> 25 in the bag (two slots), 25x paid.
#   C. a purchase the bag cannot hold (over the weight cap) refuses and
#      leaves the purse untouched.
#   D. the sell list's "slot" is the real bag slot. get_sellable_items
#      numbered the null-skipping get_all_items() list, so once any slot
#      ahead of an item was empty (the first sale makes one) sell_item
#      read the wrong slot and refused "Item not in that slot".
extends SceneTree

const Item = preload("res://core/schemas/item.gd")
const InventoryComponent = preload("res://core/components/inventory_component.gd")
const NPCOffering = preload("res://core/schemas/npc_offering.gd")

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

func _ware(id: String, stack_size: int, price: int, weight: float) -> Item:
	var it := Item.new()
	it.id = id
	it.display_name = id
	it.stack_size = stack_size
	it.current_stack = 1
	it.buy_price = price
	it.sell_price = maxi(1, price / 2)
	it.weight = weight
	return it

func _run() -> void:
	await process_frame
	var inv_svc: Node = root.get_node_or_null("InventoryService")
	var ds: Node = root.get_node_or_null("DataService")
	_check("InventoryService + DataService present", inv_svc != null and ds != null)
	if inv_svc == null or ds == null:
		_finish()
		return
	var vendor = load("res://core/services/vendor_service.gd").singleton()

	# The shelf: two synthetic wares registered in the item book (the
	# vendor resolves catalog ids through DataService.get_item).
	var sword := _ware("vendor_probe_sword", 1, 10, 1.0)
	var arrow := _ware("vendor_probe_arrow", 20, 2, 0.0)
	var anvil := _ware("vendor_probe_anvil", 1, 5, 500.0)
	ds._items[sword.id] = sword
	ds._items[arrow.id] = arrow
	ds._items[anvil.id] = anvil

	var shelf := NPCOffering.new()
	shelf.id = "vendor_probe_shelf"
	shelf.type = "vendor"
	shelf.stock_mode = "by_item_id"
	shelf.unlimited_stock = true
	shelf.catalog_items = [
		{"item_id": sword.id}, {"item_id": arrow.id}, {"item_id": anvil.id},
	]

	var pid := "vendor_probe_buyer"
	var bag := InventoryComponent.new()
	bag.set_owner_id(pid)
	# In the tree, as on a live body: _ready sizes the bag's slots (the
	# vendor's free-slot gate counts them).
	root.add_child(bag)
	inv_svc.register_inventory(pid, bag)
	bag.add_gold(1000)

	# --- A. three swords
	var r: Dictionary = vendor.buy_item(pid, shelf, null, sword.id, 3)
	_check("buying 3 swords succeeds", bool(r.get("success", false)))
	_check("3 swords cost 30 gold (purse %d)" % bag.get_gold(), bag.get_gold() == 970)
	_check("3 swords arrive (got %d)" % _count(bag, sword.id), _count(bag, sword.id) == 3)

	# --- B. 25 arrows on a 20-stack
	r = vendor.buy_item(pid, shelf, null, arrow.id, 25)
	_check("buying 25 arrows succeeds", bool(r.get("success", false)))
	_check("25 arrows cost 50 gold (purse %d)" % bag.get_gold(), bag.get_gold() == 920)
	_check("25 arrows arrive (got %d)" % _count(bag, arrow.id), _count(bag, arrow.id) == 25)

	# --- C. the bag cannot carry it: refuse, keep the coin
	bag.set_max_weight(10.0)
	r = vendor.buy_item(pid, shelf, null, anvil.id, 1)
	_check("an anvil over the weight cap is refused", not bool(r.get("success", true)))
	_check("the refused anvil costs nothing (purse %d)" % bag.get_gold(), bag.get_gold() == 920)
	_check("no anvil arrives", _count(bag, anvil.id) == 0)

	# --- D. sell after a gap: the listed slot must be the bag's slot
	var market := NPCOffering.new()
	market.id = "vendor_probe_market"
	market.type = "vendor"
	market.stock_mode = "by_item_id"
	market.buy_categories = [int(Item.ItemCategory.WEAPON)]
	var blade := _ware("vendor_probe_blade", 1, 40, 1.0)
	blade.item_category = Item.ItemCategory.WEAPON
	_check("the blade lands in the bag", bag.add_item(blade, 1))
	# Empty the first sword's slot: a gap ahead of the blade (what any
	# earlier sale leaves behind).
	bag.remove_item(bag.find_item(sword.id), -1)
	var blade_slot: int = bag.find_item("vendor_probe_blade")
	var listed := -1
	for entry: Dictionary in vendor.get_sellable_items(pid, market, null):
		if str(entry["item"].id) == "vendor_probe_blade":
			listed = int(entry["slot"])
	_check("the sell list names the blade's real slot (%d, listed %d)" % [blade_slot, listed], listed == blade_slot)
	var gold_before: int = bag.get_gold()
	r = vendor.sell_item(pid, market, null, "vendor_probe_blade", listed, 1)
	_check("selling from the listed slot succeeds (%s)" % str(r.get("message", "")), bool(r.get("success", false)))
	_check("the blade left the bag", bag.find_item("vendor_probe_blade") < 0)
	_check("the sale paid out", bag.get_gold() > gold_before)

	ds._items.erase(sword.id)
	ds._items.erase(arrow.id)
	ds._items.erase(anvil.id)
	inv_svc.unregister_inventory(pid)
	inv_svc.persist_inventory(pid)
	bag.queue_free()
	_finish()

func _finish() -> void:
	print("--- VENDOR PURCHASE: %d passed, %d failed ---" % [_checks - _fails, _fails])
	quit(0 if _fails == 0 else 1)
