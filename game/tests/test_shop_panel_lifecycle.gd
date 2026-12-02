extends SceneTree

## test_shop_panel_lifecycle - one vendor visit, one shop panel.
##
## ShopUI.open_for_offering builds the panel on demand and parents it to the
## root Window; _on_close dropped the static handle without freeing the node,
## so every visit after the first built a NEW panel and the old one stayed in
## the root, hidden, for the rest of the session (a full panel per vendor
## visit). The handle's owner must free it on close. A ShopUI that is NOT the
## static handle (MenuManager's scene-placed one) must survive its own close.
##
## Run: godot --headless --path . --script res://tests/test_shop_panel_lifecycle.gd

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("shop_panel_lifecycle: %d passed, %d failed" % [_pass, _fail])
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

func _shops_in_root() -> int:
	var n := 0
	for child in root.get_children():
		var s = child.get_script()
		if s != null and String(s.resource_path).ends_with("ui/components/shop_ui.gd"):
			n += 1
	return n

func _run() -> void:
	var merchant = load("res://data/npc/npc_merchant_general.tres")
	var offering = merchant.get_vendor_offering() if merchant != null else null
	_check(offering != null, "the general merchant carries a vendor offering")
	if offering == null:
		return

	var before := _shops_in_root()
	for visit in range(3):
		ShopUI.open_for_offering("shop_probe", offering, merchant, Vector3.ZERO)
		await _frames(2)
		var shop = ShopUI.singleton()
		_check(shop != null and shop.visible, "visit %d: the shop opens" % (visit + 1))
		if shop == null:
			return
		# The Leave button and the overlay both close through close().
		shop.close()
		await _frames(2)
	_check(ShopUI.singleton() == null, "no live handle after the last close")
	_check(_shops_in_root() == before,
		"three visits leave no shop panels behind (%d before, %d after)" % [before, _shops_in_root()])

	# A ShopUI that is not the static handle is someone else's node.
	var placed: Control = load("res://ui/components/shop_ui.gd").new()
	root.add_child(placed)
	await _frames(2)
	placed.open("shop_probe")
	placed.close()
	await _frames(2)
	_check(is_instance_valid(placed) and placed.is_inside_tree(),
		"a scene-placed ShopUI survives its own close")
	if is_instance_valid(placed):
		placed.queue_free()
	await process_frame
