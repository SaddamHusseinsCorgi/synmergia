extends SceneTree

## test_inventory_use_button - the bag's "Use" goes through the use door.
##
## InventoryUI._use_item (the Use button, a right-click on a slot, and the
## slot inspector's "Use" action) called InventoryComponent.remove_item(slot)
## with no quantity -- which takes the WHOLE stack -- and then emitted a signal
## nobody listens to. "Using" a stack of potions deleted every potion and
## healed nothing; "using" a sword deleted the sword. InventoryService.use_item
## is the door the consumables were authored for: consumables only, ONE
## charge, effects applied, cooldown booked, every refusal named. Grid cell i
## is bag slot i, so a bag with a gap shows every item in its own cell and
## Use on a cell consumes that cell's item.
##
## Run: godot --headless --path . --script res://tests/test_inventory_use_button.gd

const EntityScript = preload("res://core/entities/entity.gd")

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("inventory_use_button: %d passed, %d failed" % [_pass, _fail])
	if _pass == 0:
		print("FAIL: no assertions ran")
		quit(1)
		return
	quit(0 if _fail == 0 else 1)

func _check(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
		print("PASS: %s" % what)
	else:
		_fail += 1
		print("FAIL: %s" % what)

func _frames(n: int) -> void:
	for i in range(n):
		await process_frame

func _count(inv, id: String) -> int:
	var n := 0
	for i in range(inv.get_total_slots()):
		var it = inv.get_item(i)
		if it != null and it.id == id:
			n += maxi(1, int(it.current_stack))
	return n

## Grid cells that draw an item icon.
func _shown(bag) -> int:
	var n := 0
	for slot in bag.get("_slots"):
		if _has_icon(slot):
			n += 1
	return n

func _has_icon(slot: Control) -> bool:
	var icon: TextureRect = slot.get_node_or_null("Icon")
	return icon != null and icon.texture != null

func _cell_with_count(bag, text: String) -> int:
	var slots: Array = bag.get("_slots")
	for i in range(slots.size()):
		var lbl: Label = slots[i].get_node_or_null("Count")
		if lbl != null and lbl.visible and lbl.text == text:
			return i
	return -1

func _run() -> void:
	var ds := root.get_node_or_null("DataService")
	var svc := root.get_node_or_null("InventoryService")
	_check(ds != null and svc != null, "DataService and InventoryService are live")
	if ds == null or svc == null:
		return
	var pid := "bag_use_probe"
	var inv = load("res://core/components/inventory_component.gd").new()
	inv.name = "BagUseProbeInventory"
	# Larger than the 30-cell default grid, so a trailing slot is tested too.
	inv.max_inventory_slots = 32
	root.add_child(inv)
	svc.register_inventory(pid, inv)
	var body = EntityScript.new()
	body.entity_id = pid
	root.add_child(body)
	var prev_override = svc.get("_use_body_override")
	svc.set("_use_body_override", func(_p: String): return body)
	await _frames(2)

	inv.add_item(ds.get_item("potion_health_small").duplicate(), 3)
	inv.add_item(ds.get_item("wep_iron_sword").duplicate())
	_check(_count(inv, "potion_health_small") == 3, "the bag holds three small potions")

	var bag: Control = load("res://ui/components/inventory_ui.gd").new()
	root.add_child(bag)
	await _frames(2)
	bag.open(pid)
	await process_frame

	var used: Array = []
	var on_used := func(_p: String, it, _a: Array) -> void: used.append(it.id)
	svc.item_used.connect(on_used)
	bag._use_item(inv.find_item("potion_health_small"))
	await process_frame
	_check(_count(inv, "potion_health_small") == 2,
		"Use drinks ONE potion, not the stack (%d left)" % _count(inv, "potion_health_small"))

	bag._use_item(inv.find_item("wep_iron_sword"))
	await process_frame
	_check(_count(inv, "wep_iron_sword") == 1, "Use on a sword does not destroy it")
	_check(used == ["potion_health_small"],
		"the potion went through InventoryService.use_item, the sword was refused (%s)" % str(used))

	# A bag with a gap: [empty, sword, potion x3, ...]. Grid cell i must BE
	# bag slot i: packing the items left cell 1 showing the potion while Use
	# drank slot 1 (the sword, refused), and reading get_inventory_count()
	# (an item count, 2) slots hid the potion in slot 2 altogether.
	bag.close()
	inv.clear_inventory()
	inv.add_item(ds.get_item("wep_iron_greatsword").duplicate())
	inv.add_item(ds.get_item("wep_iron_sword").duplicate())
	inv.add_item(ds.get_item("potion_health_small").duplicate(), 3)
	inv.remove_item(0)
	_check(inv.get_item(0) == null and inv.get_item(1) != null and inv.get_item(2) != null \
		and inv.get_item(2).id == "potion_health_small",
		"the bag holds [empty, sword, potion x3]")
	svc._use_cooldowns.erase(pid)
	bag.open(pid)
	await process_frame
	_check(_shown(bag) == 2, "every item is visible in the grid (%d of 2 cells filled)" % _shown(bag))
	var cell := _cell_with_count(bag, "3")
	_check(cell == 2, "the potion stack shows in its own slot's cell (cell %d)" % cell)
	used.clear()
	if cell >= 0:
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = true
		bag._on_slot_input(cell, press)
		var release := press.duplicate()
		release.pressed = false
		bag._on_slot_input(cell, release)
		bag._on_use_item()
		await process_frame
	_check(used == ["potion_health_small"] and _count(inv, "potion_health_small") == 2,
		"Use on the potion's cell drinks one potion (%s, %d left)" % [str(used), _count(inv, "potion_health_small")])
	_check(_count(inv, "wep_iron_sword") == 1, "the sword next to the gap is untouched")

	# A slot past the 30-cell default grid is still drawn, at its own cell.
	bag.close()
	inv.swap_bag_slots(1, 31)
	bag.open(pid)
	await process_frame
	var slots: Array = bag.get("_slots")
	_check(slots.size() >= 32 and _has_icon(slots[31]),
		"the sword in slot 31 shows in cell 31 (%d cells)" % slots.size())
	svc.item_used.disconnect(on_used)

	bag.close()
	bag.queue_free()
	svc.set("_use_body_override", prev_override if prev_override != null else Callable())
	svc.unregister_inventory(pid)
	inv.queue_free()
	body.queue_free()
	await _frames(2)
