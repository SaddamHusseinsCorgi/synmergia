# test_trade_ledger.gd - the trade window is a LEDGER, not an escrow.
#
# TradeService.add_item only checks ownership and add_gold debits nothing;
# the coin and the goods stay in the purses until InventoryService
# .execute_trade moves them at completion. This receipt holds the three
# seams that broke that law:
#
#   A. PARTIAL STACK MOVE: transfer_item(from, to, item, n) with n under
#      the stack moved the REMAINDER to the receiver while the giver kept
#      it too (remove_item hands back the shrunken source instance), so a
#      1-of-10 trade minted 8. A 0 quantity moved the whole stack while
#      the giver kept it. A full destination put the remainder back on top
#      of itself.
#   B. CANCEL: _refund_trade_items "refunded" an offer that was never
#      taken -- it ADDED the offered gold (mint: offer 1000 you do not
#      have, cancel, keep 1000) and REMOVED the offered items.
#   C. SHORT PURSE AT COMPLETION: execute_trade moved one side's coin and
#      both sides' goods before discovering the other purse could not
#      cover its offer; the trade must refuse with nothing moved.
#   D. NO ROOM / SHORT OFFER: a buyer with a full bag paid and got nothing,
#      and an offer of 5 from a bag of 2 charged for 5 and moved 2, both
#      reported as success. Both must refuse with nothing moved.
extends SceneTree

const Item = preload("res://core/schemas/item.gd")
const InventoryComponent = preload("res://core/components/inventory_component.gd")

var _fails: int = 0
var _checks: int = 0
var _bodies: Array = []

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

func _stack_item(id: String, stack_size: int) -> Item:
	var it := Item.new()
	it.id = id
	it.display_name = id
	it.stack_size = stack_size
	it.current_stack = 1
	it.weight = 0.0
	return it

func _bag(svc, owner: String) -> InventoryComponent:
	var comp := InventoryComponent.new()
	comp.set_owner_id(owner)
	svc.register_inventory(owner, comp)
	return comp

## A minimal registered body so TradeService's range check sees both
## parties standing together (the unique-guard receipt's pattern).
func _body(es, owner: String) -> void:
	var ps := GDScript.new()
	ps.source_code = "extends Node3D\nvar entity_id: String = ''\nvar entity_type: int = 1\nvar display_name: String = ''\nvar seed: int = 0\n"
	ps.reload()
	var body = ps.new()
	body.entity_id = owner
	body.display_name = owner
	body.name = owner
	root.add_child(body)
	es.register_entity(body, null, owner)
	_bodies.append(body)

func _run() -> void:
	await process_frame
	var inv_svc: Node = root.get_node_or_null("InventoryService")
	var trade: Node = root.get_node_or_null("TradeService")
	var es: Node = root.get_node_or_null("EntityService")
	_check("InventoryService/TradeService/EntityService present", inv_svc != null and trade != null and es != null)
	if inv_svc == null or trade == null or es == null:
		_finish()
		return

	# --- A. partial stack move
	var a := _bag(inv_svc, "ledger_a")
	var b := _bag(inv_svc, "ledger_b")
	a.add_item(_stack_item("ledger_ore", 20), 10)
	_check("giver starts with 10 ore", _count(a, "ledger_ore") == 10)
	var ok: bool = inv_svc.transfer_item("ledger_a", "ledger_b", a.get_item(a.find_item("ledger_ore")), 3)
	_check("partial transfer reports success", ok)
	_check("giver keeps exactly 7 (got %d)" % _count(a, "ledger_ore"), _count(a, "ledger_ore") == 7)
	_check("receiver gets exactly 3 (got %d)" % _count(b, "ledger_ore"), _count(b, "ledger_ore") == 3)

	ok = inv_svc.transfer_item("ledger_a", "ledger_b", a.get_item(a.find_item("ledger_ore")), 0)
	_check("a zero-quantity transfer refuses", not ok)
	_check("zero-quantity: giver still 7, receiver still 3 (got %d / %d)" % [_count(a, "ledger_ore"), _count(b, "ledger_ore")],
		_count(a, "ledger_ore") == 7 and _count(b, "ledger_ore") == 3)

	# Destination full: a one-slot bag already holding a different item.
	var full := _bag(inv_svc, "ledger_full")
	full.max_inventory_slots = 1
	full.add_item(_stack_item("ledger_rock", 1), 1)
	ok = inv_svc.transfer_item("ledger_a", "ledger_full", a.get_item(a.find_item("ledger_ore")), 2)
	_check("transfer into a full bag refuses", not ok)
	_check("full bag: giver still 7 (got %d)" % _count(a, "ledger_ore"), _count(a, "ledger_ore") == 7)
	_check("full bag: receiver got nothing", _count(full, "ledger_ore") == 0)

	ok = inv_svc.transfer_item("ledger_a", "ledger_b", a.get_item(a.find_item("ledger_ore")), -1)
	_check("whole-stack transfer moves all 7 (giver %d, receiver %d)" % [_count(a, "ledger_ore"), _count(b, "ledger_ore")],
		ok and _count(a, "ledger_ore") == 0 and _count(b, "ledger_ore") == 10)

	# --- B. cancel touches nothing
	var p1 := _bag(inv_svc, "ledger_p1")
	var p2 := _bag(inv_svc, "ledger_p2")
	_body(es, "ledger_p1")
	_body(es, "ledger_p2")
	p2.add_item(_stack_item("ledger_gem", 1), 1)
	_check("p1 starts broke", p1.get_gold() == 0)
	_check("trade request lands", trade.request_trade("ledger_p1", "ledger_p2"))
	var tid: String = trade.accept_trade("ledger_p2")
	_check("trade accepted", tid != "")
	_check("p1 offers 1000 gold it does not have", trade.add_gold(tid, "ledger_p1", 1000))
	_check("p2 offers its gem", trade.add_item(tid, "ledger_p2", "ledger_gem", 1))
	_check("cancel lands", trade.cancel_trade(tid, "ledger_p1"))
	_check("cancel minted no gold for p1 (gold %d)" % p1.get_gold(), p1.get_gold() == 0)
	_check("cancel left p2's gem in its bag (count %d)" % _count(p2, "ledger_gem"), _count(p2, "ledger_gem") == 1)

	# --- C. short purse at completion: nothing moves
	var cd: Node = root.get_node_or_null("CooldownService")
	if cd != null:
		cd.cancel_cooldown("ledger_p1", "trade")
	p2.add_gold(50)
	_check("second trade request lands", trade.request_trade("ledger_p1", "ledger_p2"))
	tid = trade.accept_trade("ledger_p2")
	_check("second trade accepted", tid != "")
	trade.add_gold(tid, "ledger_p1", 1000)
	trade.add_gold(tid, "ledger_p2", 50)
	trade.add_item(tid, "ledger_p2", "ledger_gem", 1)
	trade._complete_trade(tid)
	_check("short purse: p1 still broke (gold %d)" % p1.get_gold(), p1.get_gold() == 0)
	_check("short purse: p2 kept its 50 gold (gold %d)" % p2.get_gold(), p2.get_gold() == 50)
	_check("short purse: p2 kept its gem (count %d)" % _count(p2, "ledger_gem"), _count(p2, "ledger_gem") == 1)
	_check("short purse: p1 received no gem", _count(p1, "ledger_gem") == 0)

	# --- D. a receiver with no room, or an offer short of its quantity
	# The pre-flight only checked that the item id was in the bag, and the
	# item legs never failed the trade: a buyer with a full bag paid and got
	# nothing, and a 5-ore offer from a bag of 2 charged for 5 and moved 2,
	# both reported as success.
	var buyer := _bag(inv_svc, "ledger_buyer")
	var seller := _bag(inv_svc, "ledger_seller")
	buyer.max_inventory_slots = 1
	buyer.add_item(_stack_item("ledger_pebble", 1), 1)
	buyer.add_gold(100)
	seller.add_item(_stack_item("ledger_sword", 1), 1)
	var res: Dictionary = inv_svc.execute_trade("ledger_d1", "ledger_seller", "ledger_buyer",
		[{"item_id": "ledger_sword", "quantity": 1}], [], 0, 100)
	_check("full bag: the trade reports failure", not bool(res.get("success", true)))
	_check("full bag: the buyer kept its 100 gold (gold %d)" % buyer.get_gold(), buyer.get_gold() == 100)
	_check("full bag: the seller got no gold (gold %d)" % seller.get_gold(), seller.get_gold() == 0)
	_check("full bag: the seller kept the sword", _count(seller, "ledger_sword") == 1)

	var ore_seller := _bag(inv_svc, "ledger_oreseller")
	var ore_buyer := _bag(inv_svc, "ledger_orebuyer")
	ore_seller.add_item(_stack_item("ledger_ore2", 20), 2)
	ore_buyer.add_gold(50)
	res = inv_svc.execute_trade("ledger_d2", "ledger_oreseller", "ledger_orebuyer",
		[{"item_id": "ledger_ore2", "quantity": 5}], [], 0, 50)
	_check("short offer: the trade reports failure", not bool(res.get("success", true)))
	_check("short offer: the buyer kept its 50 gold (gold %d)" % ore_buyer.get_gold(), ore_buyer.get_gold() == 50)
	_check("short offer: the seller kept its 2 ore (count %d)" % _count(ore_seller, "ledger_ore2"),
		_count(ore_seller, "ledger_ore2") == 2 and _count(ore_buyer, "ledger_ore2") == 0)

	# The room check counts both directions: the full-bag buyer, as the
	# side whose goods leave first, can swap its pebble for the sword.
	res = inv_svc.execute_trade("ledger_d3", "ledger_buyer", "ledger_seller",
		[{"item_id": "ledger_pebble", "quantity": 1}], [{"item_id": "ledger_sword", "quantity": 1}], 0, 0)
	_check("swap into a full bag succeeds", bool(res.get("success", false)))
	_check("swap: buyer holds the sword, seller the pebble",
		_count(buyer, "ledger_sword") == 1 and _count(buyer, "ledger_pebble") == 0 \
		and _count(seller, "ledger_pebble") == 1 and _count(seller, "ledger_sword") == 0)

	for id in ["ledger_a", "ledger_b", "ledger_full", "ledger_p1", "ledger_p2",
			"ledger_buyer", "ledger_seller", "ledger_oreseller", "ledger_orebuyer"]:
		inv_svc.unregister_inventory(id)
		inv_svc.persist_inventory(id)
	for body in _bodies:
		es.unregister_entity(body, "test")
		body.queue_free()
	_finish()

func _finish() -> void:
	print("--- TRADE LEDGER: %d passed, %d failed ---" % [_checks - _fails, _fails])
	quit(0 if _fails == 0 else 1)
