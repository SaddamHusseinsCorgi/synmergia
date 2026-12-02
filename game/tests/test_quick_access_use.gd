extends SceneTree

## test_quick_access_use - F1..F6 drink from the local player's bag.
##
## QuickAccessBar.load_from_inventory asked InventoryService for the bag
## of player "" (never registered), so the bar never filled; and _use_slot
## only emitted item_used, which nothing listens to, so the key did
## nothing. The bar now resolves the local player's bag and drinks one
## charge through InventoryService.use_item.
##
## Run: godot --headless --path . --script res://tests/test_quick_access_use.gd

const EntityScript = preload("res://core/entities/entity.gd")

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("quick_access_use: %d passed, %d failed" % [_pass, _fail])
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

func _run() -> void:
	var ds := root.get_node_or_null("DataService")
	var svc := root.get_node_or_null("InventoryService")
	var pm := root.get_node_or_null("PlayerManager")
	_check(ds != null and svc != null and pm != null, "DataService, InventoryService, PlayerManager are live")
	if ds == null or svc == null or pm == null:
		return
	var pid := "quick_use_probe"
	var inv = load("res://core/components/inventory_component.gd").new()
	inv.name = "QuickUseProbeInventory"
	root.add_child(inv)
	svc.register_inventory(pid, inv)
	var body = EntityScript.new()
	body.entity_id = pid
	root.add_child(body)
	var prev_local = pm.local_player
	pm.local_player = body
	var prev_override = svc.get("_use_body_override")
	svc.set("_use_body_override", func(_p: String): return body)
	await _frames(2)

	inv.add_item(ds.get_item("potion_health_small").duplicate(), 3)

	var bar: Control = load("res://ui/components/quick_access_bar.gd").new()
	root.add_child(bar)
	await _frames(2)
	bar.load_from_inventory()
	_check(str(bar.get_slot_item(0).get("id", "")) == "potion_health_small",
		"the bar fills from the local player's bag (%s)" % str(bar.get_slot_item(0).get("id", "")))

	var used: Array = []
	var on_used := func(_p: String, it, _a: Array) -> void: used.append(it.id)
	svc.item_used.connect(on_used)
	bar._use_slot(0)
	await process_frame
	_check(used == ["potion_health_small"], "the key drinks through InventoryService.use_item (%s)" % str(used))
	_check(_count(inv, "potion_health_small") == 2,
		"one charge left the bag (%d left)" % _count(inv, "potion_health_small"))
	_check(int(bar.get_slot_item(0).get("quantity", 0)) == 2, "the slot shows the new count")
	_check(bar.is_slot_on_cooldown(0), "the slot shows the potion's cooldown")
	svc.item_used.disconnect(on_used)

	# A gap in the bag: slot 0 empty, slot 1 a sword, slot 2 potions x5.
	# The remaining count must scan slots, not the number of items (2),
	# or it never reaches slot 2 and the bar slot empties with 4 left.
	inv.clear_inventory()
	inv.add_item(ds.get_item("wep_iron_greatsword").duplicate(), 1)
	inv.add_item(ds.get_item("wep_iron_sword").duplicate(), 1)
	inv.add_item(ds.get_item("potion_health_small").duplicate(), 5)
	inv.remove_item(0)
	_check(inv.get_item(0) == null and inv.get_item(1) != null \
		and inv.get_item(1).id == "wep_iron_sword" \
		and inv.get_item(2) != null and int(inv.get_item(2).current_stack) == 5,
		"the bag holds [empty, sword, potion x5]")
	bar.clear_slots()
	bar.load_from_inventory()
	# Expire the first drink's cooldown (bar and service) for the second.
	bar.set_slot_cooldown(0, 0.0, 0.0)
	svc._use_cooldowns.erase(pid)
	_check(int(bar.get_slot_item(0).get("quantity", 0)) == 5, "the bar shows the five potions past the gap")
	bar._use_slot(0)
	await process_frame
	_check(_count(inv, "potion_health_small") == 4,
		"one charge left the stack past the gap (%d left)" % _count(inv, "potion_health_small"))
	_check(str(bar.get_slot_item(0).get("id", "")) == "potion_health_small" \
		and int(bar.get_slot_item(0).get("quantity", 0)) == 4,
		"the bar slot still shows the potion x4 (%s)" % str(bar.get_slot_item(0).get("quantity", 0)))

	bar.queue_free()
	pm.local_player = prev_local
	svc.set("_use_body_override", prev_override if prev_override != null else Callable())
	svc.unregister_inventory(pid)
	inv.queue_free()
	body.queue_free()
	await _frames(2)
