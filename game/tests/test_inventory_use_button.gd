extends SceneTree

## test_inventory_use_button - the bag's "Use" goes through the use door.
##
## InventoryUI._use_item (the Use button, a right-click on a slot, and the
## slot inspector's "Use" action) called InventoryComponent.remove_item(slot)
## with no quantity -- which takes the WHOLE stack -- and then emitted a signal
## nobody listens to. "Using" a stack of potions deleted every potion and
## healed nothing; "using" a sword deleted the sword. InventoryService.use_item
## is the door the consumables were authored for: consumables only, ONE
## charge, effects applied, cooldown booked, every refusal named.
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
	for i in range(inv.get_inventory_count()):
		var it = inv.get_item(i)
		if it != null and it.id == id:
			n += maxi(1, int(it.current_stack))
	return n

func _run() -> void:
	var ds := root.get_node_or_null("DataService")
	var svc := root.get_node_or_null("InventoryService")
	_check(ds != null and svc != null, "DataService and InventoryService are live")
	if ds == null or svc == null:
		return
	var pid := "bag_use_probe"
	var inv = load("res://core/components/inventory_component.gd").new()
	inv.name = "BagUseProbeInventory"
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
	svc.item_used.disconnect(on_used)

	bag.close()
	bag.queue_free()
	svc.set("_use_body_override", prev_override if prev_override != null else Callable())
	svc.unregister_inventory(pid)
	inv.queue_free()
	body.queue_free()
	await _frames(2)
