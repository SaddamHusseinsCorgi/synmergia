extends SceneTree

## test_ui_signal_arity - every signal the HUD listens to can actually reach
## its handler.
##
## Godot does not check a connection's arity when it is made; a handler that
## takes fewer (or more required) arguments than the signal passes is simply
## never called, and every emit prints "Error calling from signal". Two HUD
## panels were wired that way: the smithy's inventory refresh took no args
## against item_added(item, slot) / gold_changed(amount), and the skill
## academy bound the service's signature_selected(player_id, signature_id,
## is_free) to its one-arg BUTTON handler. This audit walks every incoming
## connection on the live HUD (after the panels that bind on open have
## opened) and fails any handler that cannot accept what its signal emits.
##
## Run: godot --headless --path . --script res://tests/test_ui_signal_arity.gd

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("ui_signal_arity: %d passed, %d failed" % [_pass, _fail])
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

func _signal_arg_count(sig: Signal) -> int:
	var src: Object = sig.get_object()
	if src == null:
		return -1
	for info in src.get_signal_list():
		if StringName(info["name"]) == sig.get_name():
			return (info["args"] as Array).size()
	return -1

## [required, total] arguments the callable's target method takes, or [] when
## the target cannot be introspected (lambdas report their total only).
func _callable_range(c: Callable) -> Array:
	var obj: Object = c.get_object()
	if obj == null or obj.get_script() == null:
		return []
	var method := String(c.get_method())
	# Engine-internal wiring (callable_mp, "Class::method") is not ours.
	if method.contains("::"):
		return []
	for info in obj.get_method_list():
		if String(info["name"]) == method:
			var total: int = (info["args"] as Array).size()
			var defaults: int = (info["default_args"] as Array).size()
			return [total - defaults, total]
	if c.is_custom():
		var n := c.get_argument_count()
		return [n, n] if n >= 0 else []
	return []

func _audit(node: Node, seen: Dictionary, bad: Array) -> void:
	for conn in node.get_incoming_connections():
		var sig: Signal = conn["signal"]
		var c: Callable = conn["callable"]
		var key := "%s|%s|%s" % [str(sig.get_object_id()), String(sig.get_name()), str(c)]
		if seen.has(key):
			continue
		seen[key] = true
		var emitted := _signal_arg_count(sig)
		var rng := _callable_range(c)
		if emitted < 0 or rng.is_empty():
			continue
		var passed := emitted - c.get_unbound_arguments_count() + c.get_bound_arguments_count()
		if passed < int(rng[0]) or passed > int(rng[1]):
			bad.append("%s.%s(%d args) -> %s::%s takes %d..%d" % [
				sig.get_object().get_class() if sig.get_object() != null else "?",
				String(sig.get_name()), passed, node.name, String(c.get_method()),
				int(rng[0]), int(rng[1])])
	for child in node.get_children():
		_audit(child, seen, bad)

func _run() -> void:
	var inv_svc := root.get_node_or_null("InventoryService")
	_check(inv_svc != null, "InventoryService is live")
	if inv_svc == null:
		return
	var pid := "arity_probe"
	var inv = load("res://core/components/inventory_component.gd").new()
	inv.name = "ArityProbeInventory"
	root.add_child(inv)
	inv_svc.register_inventory(pid, inv)

	var hud: Node = load("res://ui/hud/hud_layer.tscn").instantiate()
	root.add_child(hud)
	await _frames(3)

	# Panels that bind their data sources on open: open them once.
	var smith: Control = load("res://ui/components/blacksmith_ui.gd").new()
	hud.add_child(smith)
	var academy: Control = load("res://ui/components/skill_academy_ui.gd").new()
	hud.add_child(academy)
	var bench: Control = load("res://ui/components/workbench_ui.gd").new()
	hud.add_child(bench)
	await _frames(2)
	smith.set_inventory(inv)
	smith.open_for_player(pid)
	academy.open(pid)
	bench.set_inventory(inv)
	bench.open_for_player(pid)
	await _frames(2)

	var bad: Array = []
	_audit(hud, {}, bad)
	for line in bad:
		print("  mismatch: %s" % line)
	_check(bad.is_empty(), "every HUD handler accepts what its signal emits (%d mismatches)" % bad.size())

	# The smithy's refresh is reachable: a purse change repaints the purse.
	inv.add_gold(321)
	await process_frame
	var gold_label: Label = smith.get("_gold_label")
	_check(gold_label != null and gold_label.text == str(inv.get_gold()),
		"a gold change repaints the smithy purse (%s vs %d)" % [
			gold_label.text if gold_label != null else "<none>", inv.get_gold()])

	smith.close()
	academy.close()
	bench.close()
	inv_svc.unregister_inventory(pid)
	hud.queue_free()
	inv.queue_free()
	await _frames(2)
