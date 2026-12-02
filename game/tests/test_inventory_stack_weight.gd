## test_inventory_stack_weight.gd - the bag keeps every unit and its weight.
##
## InventoryComponent defects:
##  1. add_item's all-or-nothing pre-flight counts the free space of EVERY
##     partial stack, but placement topped up only the FIRST one. With a
##     full bag and two partial stacks, the rest of the quantity found no
##     empty slot and was silently dropped -- while add_item returned true.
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


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS: %s" % msg)
	else:
		_fail += 1
		print("  FAIL: %s" % msg)
