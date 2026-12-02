extends SceneTree

## test_blacksmith_repair_panel - the smithy panel lists and repairs what the
## BlacksmithService repairs.
##
## The panel kept a private copy of the repair law: it read a `durability`
## field Item does not have (Item carries current_durability), so every item
## looked whole and a worn blade never listed; it scanned the BAG while combat
## wears the EQUIPPED gear; its total was a different formula from what the
## service charges; Repair All asked PlayerManager for has_player()/get_player()
## and the service for repair_all(), none of which exist; and the purse label
## stayed "0". The panel now reads BlacksmithService.get_repair_preview and
## repairs through repair_all_equipped, so what it shows is what it charges.
##
## Run: godot --headless --path . --script res://tests/test_blacksmith_repair_panel.gd

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("blacksmith_repair_panel: %d passed, %d failed" % [_pass, _fail])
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

func _labels(node: Node, out: Array) -> void:
	for child in node.get_children():
		if child is Label and not child.is_queued_for_deletion():
			out.append(String((child as Label).text))
		if not child.is_queued_for_deletion():
			_labels(child, out)

func _run() -> void:
	var ds := root.get_node_or_null("DataService")
	var bs := root.get_node_or_null("BlacksmithService")
	_check(ds != null and bs != null, "DataService and BlacksmithService are live")
	if ds == null or bs == null:
		return
	var template = ds.get_item("wep_iron_sword")
	_check(template != null, "wep_iron_sword resolves")
	if template == null:
		return

	var inv = load("res://core/components/inventory_component.gd").new()
	inv.name = "SmithProbeInventory"
	root.add_child(inv)
	await process_frame
	inv.add_item(template.duplicate())
	var slot: int = inv.find_item("wep_iron_sword")
	_check(slot >= 0 and inv.equip_item(slot), "the sword is equipped")
	var sword = inv.get_equipped(int(template.equip_slot))
	if sword == null:
		return
	sword.current_durability = int(sword.max_durability / 2)
	inv.add_gold(5000)

	var preview: Dictionary = bs.get_repair_preview(inv, true)
	_check(int(preview.get("item_count", 0)) == 1, "the service sees one worn item")
	var expected_total: int = int(preview.get("total_cost", -1))

	var panel: Control = load("res://ui/components/blacksmith_ui.gd").new()
	root.add_child(panel)
	await _frames(2)
	panel.set_inventory(inv)
	panel.open_for_player("smith_probe")
	await _frames(2)

	var list: Node = panel.get("_item_list")
	var shown: Array = []
	_labels(list, shown)
	_check(shown.has(String(sword.display_name)),
		"the worn sword is listed (%s)" % ", ".join(shown))
	_check(shown.has("%d/%d" % [sword.current_durability, sword.max_durability]),
		"its durability reads current/max")
	var total_label: Label = panel.get("_total_label")
	_check(total_label.text == "%d g" % expected_total,
		"the total is what the service charges (%s vs %d g)" % [total_label.text, expected_total])
	var gold_label: Label = panel.get("_gold_label")
	_check(gold_label.text == str(inv.get_gold()),
		"the purse shows the player's gold (%s vs %d)" % [gold_label.text, inv.get_gold()])

	var gold_before: int = inv.get_gold()
	panel._on_repair_all_pressed()
	await _frames(2)
	_check(sword.current_durability == sword.max_durability, "Repair All repairs the sword")
	_check(inv.get_gold() == gold_before - expected_total,
		"Repair All charges the shown total (%d -> %d)" % [gold_before, inv.get_gold()])
	shown.clear()
	_labels(list, shown)
	_check(not shown.has(String(sword.display_name)), "the repaired sword leaves the list")
	_check(gold_label.text == str(inv.get_gold()), "the purse follows the charge")

	panel.close()
	panel.queue_free()
	inv.queue_free()
	await process_frame
