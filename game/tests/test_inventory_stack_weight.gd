## test_inventory_stack_weight.gd - the bag keeps every unit and its weight.
##
## Two InventoryComponent defects:
##  1. add_item's all-or-nothing pre-flight counts the free space of EVERY
##     partial stack, but placement topped up only the FIRST one. With a
##     full bag and two partial stacks, the rest of the quantity found no
##     empty slot and was silently dropped -- while add_item returned true.
##  2. remove_item with a partial quantity lowered current_stack first and
##     then subtracted weight * the REMAINING stack, not the removed units:
##     taking 1 of 10 erased 9 units of weight, so carried weight drifted
##     toward 0 and the weight cap in add_item stopped holding.
##
##   cd game && godot --headless --path . --script res://tests/test_inventory_stack_weight.gd
##
## Exit 0 = all pass.
extends SceneTree

var _pass := 0
var _fail := 0


func _initialize() -> void:
	await process_frame
	_run()
	print("InventoryStackWeight: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 and _pass > 0 else 1)


func _make_item(id: String, stack_size: int, count: int, weight: float):
	var ItemScript = load("res://core/schemas/item.gd")
	var item = ItemScript.new()
	item.id = id
	item.display_name = id
	item.stack_size = stack_size
	item.current_stack = count
	item.weight = weight
	return item


func _count(bag, id: String) -> int:
	var n := 0
	for it in bag._inventory:
		if it != null and it.id == id:
			n += int(it.current_stack)
	return n


func _run() -> void:
	var InvScript = load("res://core/components/inventory_component.gd")

	# --- 1. Topping up several partial stacks in a full bag ---------------
	var bag = InvScript.new()
	bag.max_inventory_slots = 3
	_assert(bag.add_item(_make_item("isw_arrow", 20, 20, 0.0)), "stack one fills a slot")
	_assert(bag.add_item(_make_item("isw_arrow", 20, 20, 0.0)), "stack two fills a slot")
	_assert(bag.add_item(_make_item("isw_rock", 1, 1, 0.0)), "the last slot is taken")
	bag.remove_item(0, 5)
	bag.remove_item(1, 5)
	_assert(_count(bag, "isw_arrow") == 30, "two partial stacks of 15 (30 arrows)")
	var ok: bool = bag.add_item(_make_item("isw_arrow", 20, 8, 0.0))
	_assert(ok, "8 more arrows fit in the two stacks' 10 free units")
	_assert(_count(bag, "isw_arrow") == 38,
		"every added arrow is in the bag (expected 38, got %d)" % _count(bag, "isw_arrow"))
	bag.free()

	# --- 2. Weight follows a partial removal ------------------------------
	var bag2 = InvScript.new()
	bag2.max_inventory_slots = 4
	_assert(bag2.add_item(_make_item("isw_ore", 20, 10, 0.5)), "10 ore at 0.5 each")
	_assert(is_equal_approx(bag2.get_current_weight(), 5.0), "carried weight is 5.0 (got %.2f)" % bag2.get_current_weight())
	bag2.remove_item(0, 1)
	_assert(is_equal_approx(bag2.get_current_weight(), 4.5),
		"taking 1 of 10 leaves 4.5 (got %.2f)" % bag2.get_current_weight())
	bag2.remove_item(0, 3)
	_assert(is_equal_approx(bag2.get_current_weight(), 3.0),
		"taking 3 more leaves 3.0 (got %.2f)" % bag2.get_current_weight())
	bag2.remove_item(0)
	_assert(is_zero_approx(bag2.get_current_weight()), "emptying the slot leaves 0 (got %.2f)" % bag2.get_current_weight())
	bag2.free()


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS: %s" % msg)
	else:
		_fail += 1
		print("  FAIL: %s" % msg)
