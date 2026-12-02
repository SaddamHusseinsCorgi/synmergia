## test_tooltip_surface - the inspect surface exists in BOTH modes.
##
## TooltipManager's five content builders (item / ability / npc / player /
## quest) shipped with zero call sites: nothing in the game could inspect an
## item's stats or an ability's cost. Hover is the only gesture a mouse has,
## and touch has no hover at all, so wiring hover alone is a desktop-only
## feature. `TooltipManager.attach()` installs hover AND long-press, both
## ending in the same show_*() call.
##
## This gate holds the four things that make the surface usable in either
## mode:
##   1. a hover shows it when there is a pointer that can hover;
##   2. a long press shows it when there is a finger, and a short tap does
##      NOT (the tap is the slot's own gesture: select / use);
##   3. the panel is anchored to the control, not to the mouse (there is no
##      mouse to follow on a phone, and the panel must not land under the
##      finger);
##   4. a touch outside dismisses it -- a long-pressed tooltip has no
##      mouse-exit to close it.
extends SceneTree

var _passed := 0
var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await _test_inspect_surface()
	print("test_tooltip_surface: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passed += 1
		print("  ok    %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])
	else:
		_failed += 1
		print("  FAIL  %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])


func _test_inspect_surface() -> void:
	var tm_script = load("res://ui/components/tooltip_manager.gd")
	var tm = tm_script.new()
	root.add_child(tm)
	await process_frame

	var host := Control.new()
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(host)
	var slot := Control.new()
	slot.name = "Slot"
	slot.position = Vector2(40, 40)
	slot.size = Vector2(64, 64)
	slot.mouse_filter = Control.MOUSE_FILTER_STOP
	host.add_child(slot)
	await process_frame

	var item := Item.new()
	item.display_name = "Iron Sword"
	item.rarity = Item.Rarity.RARE
	item.description = "A plain blade."
	item.stats = {"strength": 4}
	tm_script.attach(slot, func() -> Dictionary: return item.tooltip_data(), "item")

	# 1. Hover (mouse-capable).
	tm._pointer_override = true
	slot.mouse_entered.emit()
	await process_frame
	_check("hover shows the item tooltip", tm.visible)
	_check("the tooltip belongs to the slot", tm.is_visible_for(slot))

	# 3. Anchored to the control, not the mouse.
	var panel: Control = tm.get("_panel")
	var rect := slot.get_global_rect()
	var near: bool = absf(panel.global_position.x - rect.position.x) < 4.0
	_check("the panel is anchored to the slot's column, not the mouse",
			near, "panel.x=%.1f slot.x=%.1f" % [panel.global_position.x, rect.position.x])

	# 4. A press outside dismisses it.
	var outside := InputEventScreenTouch.new()
	outside.pressed = true
	outside.position = Vector2(900, 700)
	tm._input(outside)
	_check("a touch outside dismisses it", not tm.visible)

	# A press ON the owner is the control's own gesture: keep the tooltip.
	slot.mouse_entered.emit()
	await process_frame
	var on_owner := InputEventScreenTouch.new()
	on_owner.pressed = true
	on_owner.position = rect.get_center()
	tm._input(on_owner)
	_check("a tap on the owner does not dismiss it", tm.visible)
	tm.hide_tooltip()

	# 2a. Touch mode: hover must NOT show it (a phone has no hover, and a
	# phantom hover would fight the long press).
	tm._pointer_override = false
	slot.mouse_entered.emit()
	await process_frame
	_check("hover is inert in touch mode", not tm.visible)

	# 2b. Long press shows it; a short tap does not.
	var down := InputEventScreenTouch.new()
	down.pressed = true
	down.position = rect.get_center()
	slot.gui_input.emit(down)
	var timer: Timer = slot.get_meta(tm_script.META_TIMER, null)
	_check("a touch arms the long-press timer", timer != null and not timer.is_stopped())
	var up := InputEventScreenTouch.new()
	up.pressed = false
	up.position = rect.get_center()
	slot.gui_input.emit(up)
	_check("a short tap disarms it (the tap stays the slot's gesture)",
			timer != null and timer.is_stopped())
	_check("a short tap shows nothing", not tm.visible)

	slot.gui_input.emit(down)
	timer.timeout.emit()
	await process_frame
	_check("a long press shows the same tooltip", tm.visible and tm.is_visible_for(slot))

	# 2c. The provider is live: re-attaching a different item changes what
	# the gesture answers (a slot is reused for every item that lands in it).
	var other := Item.new()
	other.display_name = "Oak Shield"
	other.rarity = Item.Rarity.EPIC
	tm_script.attach(slot, func() -> Dictionary: return other.tooltip_data(), "item")
	tm.hide_tooltip()
	timer.timeout.emit()
	await process_frame
	var shown: Dictionary = tm.get("_data")
	_check("the provider is read at gesture time", String(shown.get("name", "")) == "Oak Shield",
			String(shown.get("name", "")))

	# An empty slot answers nothing (the provider is dropped on clear).
	slot.remove_meta(tm_script.META_PROVIDER)
	tm.hide_tooltip()
	timer.timeout.emit()
	await process_frame
	_check("an empty slot shows nothing", not tm.visible)

	# The item projection itself: one map, carrying what the panel renders.
	var data := item.tooltip_data()
	_check("item tooltip carries the name", String(data.get("name", "")) == "Iron Sword")
	_check("item tooltip carries the five-rung rarity name",
			String(data.get("rarity", "")) == "rare", String(data.get("rarity", "")))
	var stats: Array = data.get("stats", [])
	_check("item tooltip carries its stats", stats.size() == 1 and String(stats[0].get("name", "")) == "Strength",
			str(stats))

	# The mechanism is only worth anything if the surfaces use it: a slot that
	# never calls attach() is a slot you cannot inspect. (Source scan -- the
	# same shape test_skill_tier_parity uses for drift.)
	for path in ["res://ui/components/inventory_ui.gd", "res://ui/components/action_bar.gd"]:
		var src := FileAccess.get_file_as_string(path)
		_check("%s wires the inspect affordance" % path.get_file(),
				src.contains("TooltipManager.attach("))

	slot.remove_meta(tm_script.META_PROVIDER)
	host.free()
	tm.free()
