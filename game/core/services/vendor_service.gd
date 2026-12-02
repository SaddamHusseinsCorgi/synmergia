## VendorService - Handles all NPC vendor buy/sell transactions.
##
## Players buy items from vendors and sell items back.
## Pricing: buy = item.buy_price * sell_multiplier * price_multiplier * location_mod
##           sell = item.sell_price * buy_multiplier * location_mod
##
## Stock is tracked in-memory per offering instance. Limited-stock vendors
## track remaining qty per item. Unlimited vendors skip tracking.
##
## Restock: triggered when player closes shop (restock_trigger == "close").
## Location modifiers come from NPCData.location_type.
extends Node

## Runtime autoload lookups (script-mode-safe; the bare identifiers
## fail compile when autoloads are absent -- test_islands).
func _data_svc() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("DataService")) if tree and tree.root else null

func _inv_svc() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("InventoryService")) if tree and tree.root else null

## Singleton instance
static var _instance = null
static func singleton():
	if _instance == null:
		_instance = load("res://core/services/vendor_service.gd").new()
		# No _ready() call: this script defines none (the old call crashed
		# every ShopUI open with "Nonexistent function '_ready'") and the
		# node is not in the tree, so _ready would not fire anyway. Stock
		# state is lazily built in ensure_stock().
		_instance._load_state()
	return _instance

const DictStore = preload("res://adapters/persistence/dict_store.gd")
const _kv_prefix := "vendor:"

const Item = preload("res://core/schemas/item.gd")
const NPCOffering = preload("res://core/schemas/npc_offering.gd")
const InventoryComponent = preload("res://core/components/inventory_component.gd")

## In-memory stock: offering_id -> {item_id -> qty}
var _stock: Dictionary = {}

## Buyback items: player_id -> [{item, qty, price}]
## Temporarily held items the player can buy back immediately after selling.
var _buyback: Dictionary = {}

## ============================================================================
## PUBLIC API
## ============================================================================

## Get the catalog of items a vendor sells to the player.
## Returns Array[Dictionary] with {item, price, stock_remaining}.
func get_catalog(offering, npc_data) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if offering.type != "vendor":
		return result

	var items := _resolve_catalog_items(offering, npc_data)
	for item_res in items:
		var item: Item = item_res
		if item == null:
			continue
		var price := _calculate_buy_price(item, offering, npc_data)
		var stock := _get_stock_remaining(offering, item.id)
		result.append({
			"item": item,
			"price": price,
			"stock": stock,
			"unlimited": offering.unlimited_stock,
			"currency": _entry_currency(item, offering)
		})
	return result


## Get the player's sellable items -- inventory filtered by what vendor buys.
func get_sellable_items(player_id: String, offering, npc_data) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if offering.type != "vendor":
		return result

	if not offering.buy_categories.is_empty():
		var inv: InventoryComponent = _get_player_inventory(player_id)
		if inv != null:
			# Walk the REAL bag slots: "slot" is what sell_item reads back
			# through get_item(). get_all_items() skips empty slots, so its
			# index drifts from the slot after any gap (the first sale
			# makes one) and every later sale refused "Item not in that slot".
			for i in range(inv.get_total_slots()):
				var item: Item = inv.get_item(i)
				if item == null:
					continue
				var qty: int = item.current_stack
				if qty <= 0:
					continue
				if offering.buy_categories.has(item.item_category):
					var price := _calculate_sell_price(item, offering, npc_data)
					result.append({
						"item": item,
						"quantity": qty,
						"price": price,
						"slot": i
					})
	return result


## The currency a catalog entry is priced in ("" = the default wallet
## / gold). The black-market ledger prices its wares in junker scrip
## and concord sigils; every other vendor keeps gold.
func _entry_currency(item: Item, offering) -> String:
	var cid := ""
	if "catalog_items" in offering and offering.catalog_items != null:
		for entry: Dictionary in offering.catalog_items:
			if str(entry.get("item_id", "")) == item.id:
				cid = str(entry.get("currency_id", ""))
				break
	return cid


## Buy an item from the vendor.
## Returns {success: bool, message: String, item: Item}
func buy_item(player_id: String, offering, npc_data, item_id: String, qty: int) -> Dictionary:
	if offering.type != "vendor":
		return _fail("Not a vendor")

	if qty <= 0:
		return _fail("Invalid quantity")

	var item: Item = _find_item(item_id)
	if item == null:
		return _fail("Item not found: %s" % item_id)

	var price: int = _calculate_buy_price(item, offering, npc_data) * qty

	# Stock check for limited vendors
	if not offering.unlimited_stock:
		var remaining: int = _get_stock_remaining(offering, item_id)
		if remaining < qty:
			return _fail("Not enough stock (only %d remaining)" % remaining)

	# Currency + affordability: catalog entries carry their own purse
	# ("" = gold). The ONE ledger (InventoryComponent) owns every
	# balance either way; the gold path rides remove_gold, every other
	# currency rides remove_currency. The check-then-spend pair keeps
	# the afford message honest per currency.
	var cid: String = _entry_currency(item, offering)
	var inv_check: InventoryComponent = _get_player_inventory(player_id)
	var balance: int = inv_check.get_currency_amount(cid) if inv_check != null else 0
	var is_gold: bool = cid.is_empty() or cid == "currency_gold"
	if balance < price:
		if is_gold:
			return _fail("Not enough gold (need %d, have %d)" % [price, balance])
		var cd = _data_svc().get_currency(cid) if _data_svc() and _data_svc().has_method("get_currency") else null
		var label: String = str(cd.display_name) if cd != null and "display_name" in cd else cid
		return _fail("Not enough %s (need %d, have %d)" % [label, price, balance])

	# Verify player has inventory space
	var inv: InventoryComponent = _get_player_inventory(player_id)
	var empty_slots: int = _count_empty_slots(inv)
	if empty_slots < 1:
		return _fail("Inventory full")

	# Execute transaction
	if is_gold:
		_remove_player_gold(player_id, price)
	elif inv != null:
		if not inv.remove_currency(cid, price):
			return _fail("Could not take the payment (ledger refused)")
	# The bag's add is all-or-nothing (slots + weight); a refusal hands the
	# payment back instead of keeping coin for goods that never arrived.
	if not _add_item_to_player_inventory(player_id, item, qty):
		if is_gold:
			_add_player_gold(player_id, price)
		elif inv != null:
			inv.add_currency(cid, price)
		return _fail("Inventory full")

	# Decrement stock
	if not offering.unlimited_stock:
		_decrement_stock(offering, item_id, qty)

	return _ok("Purchased %s" % item.display_name, item)


## Sell an item to the vendor.
## Returns {success: bool, message: String, gold_earned: int}
func sell_item(player_id: String, offering, npc_data, item_id: String, slot_key: int, qty: int) -> Dictionary:
	if offering.type != "vendor":
		return _fail("Not a vendor")

	if qty <= 0:
		return _fail("Invalid quantity")

	# Find item in player inventory by slot index
	var inv: InventoryComponent = _get_player_inventory(player_id)
	if inv == null:
		return _fail("Cannot access inventory")

	var item: Item = inv.get_item(slot_key)
	if item == null or item.id != item_id:
		return _fail("Item not in that slot")

	# A soulbound item has no market copy. This is the starter tablet rule,
	# and it applies to every bound item the schema exposes.
	if item.is_loss_protected():
		return _fail("%s is soulbound and cannot be sold" % item.display_name)

	var owned_qty: int = item.current_stack
	if owned_qty < qty:
		return _fail("Not enough items to sell")

	# Check vendor buys this category
	if not offering.buy_categories.is_empty():
		if not offering.buy_categories.has(item.item_category):
			return _fail("This vendor does not buy %s items" % Item.ItemCategory.keys()[item.item_category])

	var sell_price: int = _calculate_sell_price(item, offering, npc_data) * qty

	# Execute transaction
	_remove_item_from_inventory(player_id, slot_key, qty)
	_add_player_gold(player_id, sell_price)

	# Add to buyback
	_add_buyback(player_id, item, qty, sell_price)

	return _ok_sell("Sold %s for %d gold" % [item.display_name, sell_price], sell_price)


## Get the player's buyback list for a vendor session.
func get_buyback(player_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if _buyback.has(player_id):
		# _buyback[player_id] is an untyped Array; returning it directly from an
		# Array[Dictionary] function is a runtime conversion error, so copy
		# element-by-element into the typed result.
		for entry in _buyback[player_id]:
			result.append(entry)
	return result


## Clear buyback for a player.
func clear_buyback(player_id: String) -> void:
	_buyback.erase(player_id)
	_persist_buyback(player_id)


## Trigger restock for an offering. Called when shop closes.
func restock(offering) -> void:
	if offering.unlimited_stock:
		return
	if offering.restock_trigger == "close":
		_full_restock(offering)


## Initialize stock for an offering if not already initialized.
func ensure_stock(offering, npc_data) -> void:
	if offering.unlimited_stock:
		return
	var offering_id: String = offering.id
	if not _stock.has(offering_id):
		_initialize_stock(offering, npc_data)


## ============================================================================
## INTERNAL -- CATALOG RESOLUTION
## ============================================================================

func _resolve_catalog_items(offering, npc_data) -> Array:
	var items: Array = []
	match offering.stock_mode:
		"by_category":
			items = _get_items_by_categories(offering.sell_categories)
		"by_item_id":
			items = _get_items_by_id_list(offering.catalog_items)
		"mixed":
			var by_cat: Array = _get_items_by_categories(offering.sell_categories)
			var by_ids: Array = _get_items_by_id_list(offering.catalog_items)
			for itm in by_ids:
				if not items.has(itm):
					items.append(itm)
			for itm in by_cat:
				if not items.has(itm):
					items.append(itm)
	return items


func _get_items_by_categories(categories: Array[int]) -> Array:
	var result: Array = []
	var all_items: Array = _data_svc().get_all_items() if _data_svc() else []
	for item in all_items:
		if item != null and categories.has(item.item_category):
			result.append(item)
	return result


func _get_items_by_id_list(catalog_items: Array[Dictionary]) -> Array:
	var result: Array = []
	for entry: Dictionary in catalog_items:
		var item_id: String = entry.get("item_id", "")
		if item_id.is_empty():
			continue
		var item: Item = _data_svc().get_item(item_id) if _data_svc() else null
		if item != null:
			result.append(item)
	return result


## ============================================================================
## INTERNAL -- PRICING
## ============================================================================

func _calculate_buy_price(item: Item, offering, npc_data) -> int:
	var base: float = float(item.buy_price)
	if base <= 0:
		base = float(item.sell_price) * 2.0  # fallback

	var sell_mult: float = 1.0
	if npc_data and "sell_multiplier" in npc_data:
		sell_mult = npc_data.sell_multiplier

	var offering_mult: float = offering.price_multiplier if "price_multiplier" in offering else 1.0
	var location_mult: float = _get_location_multiplier(npc_data)

	var total := base * sell_mult * offering_mult * location_mult
	return maxi(1, int(total))


func _calculate_sell_price(item: Item, offering, npc_data) -> int:
	var base: float = float(item.sell_price)
	if base <= 0:
		base = 1.0

	var buy_mult: float = 0.5
	if npc_data and "buy_multiplier" in npc_data:
		buy_mult = npc_data.buy_multiplier

	var location_mult: float = _get_location_multiplier(npc_data)

	var total := base * buy_mult * location_mult
	return maxi(1, int(total))


func _get_location_multiplier(npc_data) -> float:
	if npc_data == null:
		return 1.0
	var loc_type: int = 0
	if "location_type" in npc_data:
		loc_type = npc_data.location_type
	# NPCData.LocationType enum: 0=TOWN, 1=OUTPOST, 2=VILLAGE, 3=DUNGEON, 4=CAPITAL
	match loc_type:
		0: return 1.0   # TOWN
		1: return 1.25  # OUTPOST
		2: return 0.9   # VILLAGE
		3: return 2.0   # DUNGEON
		4: return 1.5   # CAPITAL
	return 1.0


## ============================================================================
## INTERNAL -- STOCK
## ============================================================================

func _initialize_stock(offering, npc_data) -> void:
	var offering_id: String = offering.id
	_stock[offering_id] = {}

	if offering.stock_mode == "by_item_id" or offering.stock_mode == "mixed":
		for entry: Dictionary in offering.catalog_items:
			var item_id: String = entry.get("item_id", "")
			var qty: int = entry.get("qty", offering.stock_qty)
			if not item_id.is_empty():
				_stock[offering_id][item_id] = qty
	else:
		# BY_CATEGORY: initialize all matching items
		var items: Array = _resolve_catalog_items(offering, npc_data)
		for item_res in items:
			var item: Item = item_res
			if item != null:
				_stock[offering_id][item.id] = offering.stock_qty


func _get_stock_remaining(offering, item_id: String) -> int:
	if offering.unlimited_stock:
		return 9999
	var offering_id: String = offering.id
	if not _stock.has(offering_id):
		return offering.stock_qty
	return _stock[offering_id].get(item_id, 0)


func _decrement_stock(offering, item_id: String, qty: int) -> void:
	if offering.unlimited_stock:
		return
	var offering_id: String = offering.id
	if not _stock.has(offering_id):
		return
	var current: int = _stock[offering_id].get(item_id, 0)
	_stock[offering_id][item_id] = maxi(0, current - qty)


func _full_restock(offering) -> void:
	if offering.unlimited_stock:
		return
	var offering_id: String = offering.id
	if not _stock.has(offering_id):
		return
	for item_id in _stock[offering_id]:
		_stock[offering_id][item_id] = offering.stock_qty


## ============================================================================
## INTERNAL -- INVENTORY BRIDGE
## ============================================================================

func _get_player_inventory(player_id: String) -> InventoryComponent:
	if _inv_svc() == null:
		return null
	return _inv_svc().get_inventory(player_id)


func _get_player_gold(player_id: String) -> int:
	if _inv_svc() == null:
		return 0
	return _inv_svc().get_gold(player_id)


func _add_player_gold(player_id: String, amount: int) -> void:
	if _inv_svc() == null:
		return
	var inv: InventoryComponent = _inv_svc().get_inventory(player_id)
	if inv:
		inv.add_gold(amount)


func _remove_player_gold(player_id: String, amount: int) -> void:
	if _inv_svc() == null:
		return
	var inv: InventoryComponent = _inv_svc().get_inventory(player_id)
	if inv:
		inv.remove_gold(amount)


## Deliver exactly qty units (add_item spreads them over as many slots as
## the stack size needs). The old single instance clamped to stack_size,
## so 3 swords or 25 of a 20-stack were paid in full and arrived as 1 / 20.
func _add_item_to_player_inventory(player_id: String, item: Item, qty: int) -> bool:
	if _inv_svc() == null:
		return false
	var inv: InventoryComponent = _inv_svc().get_inventory(player_id)
	if inv == null:
		return false
	var instance := item.duplicate()
	instance.current_stack = 1
	return inv.add_item(instance, qty)


func _remove_item_from_inventory(player_id: String, slot: int, qty: int) -> void:
	if _inv_svc() == null:
		return
	var inv: InventoryComponent = _inv_svc().get_inventory(player_id)
	if inv:
		inv.remove_item(slot, qty)


func _count_empty_slots(inv: InventoryComponent) -> int:
	if inv == null:
		return 0
	return inv.get_free_slot_count()


func _find_item(item_id: String) -> Item:
	if _data_svc() and _data_svc().has_method("get_item"):
		return _data_svc().get_item(item_id)
	return null


## ============================================================================
## INTERNAL -- BUYBACK
## ============================================================================

func _add_buyback(player_id: String, item: Item, qty: int, price: int) -> void:
	if not _buyback.has(player_id):
		_buyback[player_id] = []
	# Keep last 10 buyback items
	if _buyback[player_id].size() >= 10:
		_buyback[player_id].pop_front()
	_buyback[player_id].append({
		"item": item,
		"quantity": qty,
		"price": price
	})
	_persist_buyback(player_id)


## ============================================================================
## INTERNAL -- RESULT HELPERS
## ============================================================================

func _ok(msg: String, item: Item = null) -> Dictionary:
	return {"success": true, "message": msg, "item": item}

func _ok_sell(msg: String, gold: int) -> Dictionary:
	return {"success": true, "message": msg, "gold_earned": gold}

func _fail(msg: String) -> Dictionary:
	return {"success": false, "message": msg, "item": null}

## == Persistence ============================================================

func _load_state() -> void:
	var store := DictStore.new()
	_buyback = {}
	for key in store.all_keys():
		if key.begins_with(_kv_prefix + "buyback:"):
			var player_id = key.substr(_kv_prefix.length() + 8)
			_buyback[player_id] = store.get_kv(key)

func _persist_buyback(player_id: String) -> void:
	var store := DictStore.new()
	if _buyback.has(player_id):
		store.set_kv(_kv_prefix + "buyback:" + player_id, _buyback[player_id])
	else:
		store.erase(_kv_prefix + "buyback:" + player_id)
