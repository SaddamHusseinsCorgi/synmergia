## test_input_parity - no affordance is desktop-only.
##
## Two gesture classes had a mouse path and nothing else:
##
##   * SECONDARY (right click): clear a skill slot, open the party/target
##     action menu, open the minimap context menu.
##   * WHEEL: minimap zoom, chat scrollback.
##
## A phone cannot right click and cannot wheel. The fixes are per-affordance
## (SecondaryGesture for the first, the zoom slider / drag for the second),
## and this gate holds the SHAPE of the fix:
##
##   1. SecondaryGesture fires on right click AND on long press;
##   2. a short tap stays the control's own gesture (target / use / drag);
##   3. INSPECT BEATS ACTION: a control that carries a tooltip provider does
##      not fire its secondary action on a held finger -- the panel carries
##      the action instead, so a destructive verb never rides inspection;
##   4. the tooltip panel's action button is a real touch target (44px) that
##      calls back and closes the panel;
##   5. the wheel-only sites have a touch path in source (chat drag, minimap
##      slider);
##   6. no file branches on MOUSE_BUTTON_RIGHT without a touch path.
extends SceneTree

const SECONDARY := "res://ui/components/secondary_gesture.gd"

var _passed := 0
var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await _test_secondary_gesture()
	await _test_tooltip_action()
	await _test_chat_scrollback()
	_test_wheel_paths()
	_test_no_desktop_only_branches()
	_test_pointer_law()
	_test_hold_cancels_on_drag()
	await _test_scroll_drag()
	await _test_slot_drag()
	await _test_bag_swap()
	print("test_input_parity: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passed += 1
		print("  ok    %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])
	else:
		_failed += 1
		print("  FAIL  %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])


func _make_control(host: Control) -> Control:
	var c := Control.new()
	c.position = Vector2(20, 20)
	c.size = Vector2(64, 64)
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	host.add_child(c)
	return c


func _right_click(at: Vector2) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_RIGHT
	e.pressed = true
	e.position = at
	return e


func _touch(at: Vector2, pressed: bool) -> InputEventScreenTouch:
	var e := InputEventScreenTouch.new()
	e.pressed = pressed
	e.position = at
	return e


func _drag(at: Vector2) -> InputEventScreenDrag:
	var e := InputEventScreenDrag.new()
	e.index = 0
	e.position = at
	return e


func _long_press(control: Control) -> void:
	var timer := control.get_node_or_null("SecondaryLongPress") as Timer
	if timer != null:
		timer.timeout.emit()


func _test_secondary_gesture() -> void:
	var sg = load(SECONDARY)
	var host := Control.new()
	root.add_child(host)

	var fired: Array = []
	var c := _make_control(host)
	sg.attach(c, func(pos: Vector2) -> void: fired.append(pos))

	# 1. A right click is the secondary gesture.
	c.gui_input.emit(_right_click(Vector2(8, 9)))
	_check("a right click fires the secondary action", fired.size() == 1, str(fired))
	_check("the handler gets the press position, not the mouse", fired.size() == 1 and fired[0] == Vector2(8, 9), str(fired))

	# 2. A held touch is the same gesture.
	fired.clear()
	c.gui_input.emit(_touch(Vector2(30, 30), true))
	var timer := c.get_node_or_null("SecondaryLongPress") as Timer
	_check("a touch arms the long-press timer", timer != null and not timer.is_stopped())
	c.gui_input.emit(_touch(Vector2(30, 30), false))
	_check("a short tap does NOT fire it (the tap is the control's own)",
			fired.is_empty() and timer.is_stopped(), str(fired))

	c.gui_input.emit(_touch(Vector2(30, 30), true))
	_long_press(c)
	_check("a long press fires it", fired.size() == 1, str(fired))
	_check("the long press reports the press position", fired.size() == 1 and fired[0] == Vector2(30, 30), str(fired))

	# 3. Inspect beats action.
	var tm_script = load("res://ui/components/tooltip_manager.gd")
	var tm = tm_script.new()
	root.add_child(tm)
	await process_frame
	var provider := func() -> Dictionary: return {"name": "Iron Sword", "rarity": "rare"}
	tm_script.attach(c, provider, "item", {"label": "Use", "callable": func() -> void: pass})
	fired.clear()
	c.gui_input.emit(_touch(Vector2(30, 30), true))
	_long_press(c)
	_check("a control with a tooltip does NOT fire its action on a held finger",
			fired.is_empty(), str(fired))
	c.gui_input.emit(_touch(Vector2(30, 30), false))
	c.remove_meta(tm_script.META_PROVIDER)
	c.remove_meta(tm_script.META_ACTION)
	c.gui_input.emit(_touch(Vector2(30, 30), true))
	_long_press(c)
	_check("dropping the provider re-arms the action", fired.size() == 1, str(fired))
	c.gui_input.emit(_touch(Vector2(30, 30), false))

	# Re-attach replaces the handler (a slot is reused).
	var second: Array = []
	sg.attach(c, func(_pos: Vector2) -> void: second.append(true))
	fired.clear()
	c.gui_input.emit(_right_click(Vector2(1, 1)))
	_check("re-attaching replaces the handler", second.size() == 1 and fired.is_empty())

	host.free()
	tm.free()


func _labels(tm) -> Array:
	var out: Array = []
	var content: Node = tm.get("_content")
	if content == null:
		return out
	for child in content.get_children():
		if child is Label:
			out.append(String((child as Label).text))
	return out


func _has_label(tm, needle: String) -> bool:
	for text in _labels(tm):
		if String(text).contains(needle):
			return true
	return false


func _test_tooltip_action() -> void:
	var tm_script = load("res://ui/components/tooltip_manager.gd")
	var tm = tm_script.new()
	root.add_child(tm)
	var host := Control.new()
	root.add_child(host)
	var slot := _make_control(host)
	await process_frame

	var hits: Array = []
	var item := Item.new()
	item.display_name = "Iron Sword"
	item.rarity = Item.Rarity.RARE
	tm_script.attach(slot, func() -> Dictionary: return item.tooltip_data(), "item",
			{"label": "Use", "callable": func() -> void: hits.append(true)})

	tm._pointer_override = true
	slot.mouse_entered.emit()
	await process_frame

	var btn: Button = null
	var content: Node = tm.get("_content")
	if content != null:
		for child in content.get_children():
			if child is Button:
				btn = child
				break
	_check("the panel carries the secondary action as a button", btn != null)
	if btn != null:
		_check("the button is a touch target", btn.custom_minimum_size.y >= 44.0,
				"h=%.0f" % btn.custom_minimum_size.y)
		_check("the button says what it does", btn.text == "Use", btn.text)
		btn.pressed.emit()
		await process_frame
		_check("pressing it calls back", hits.size() == 1, str(hits))
		_check("pressing it closes the panel", not tm.visible)

	# The panel is a live surface: a press ON it must not dismiss it before the
	# button can receive the click.
	slot.mouse_entered.emit()
	await process_frame
	var panel: Control = tm.get("_panel")
	var on_panel := _touch(panel.get_global_rect().get_center(), true)
	tm._input(on_panel)
	_check("a touch on the panel itself does not dismiss it", tm.visible)
	tm.hide_tooltip()

	# A provider that knows better than its attach site wins (target frame
	# holds an NPC or a player depending on what it is tracking).
	tm_script.attach(slot, func() -> Dictionary:
		return {"kind": "player", "name": "Aria", "level": 3, "class": "Ranger",
				"guild": "Knights", "health": 40, "max_health": 50}, "npc")
	slot.mouse_entered.emit()
	await process_frame
	_check("the provider's kind overrides the attach site's", _has_label(tm, "[Knights]"), str(_labels(tm)))
	_check("a player tooltip renders the class and level", _has_label(tm, "Level 3 Ranger"), str(_labels(tm)))
	_check("a player tooltip renders health", _has_label(tm, "Health: 40 / 50"), str(_labels(tm)))
	tm.hide_tooltip()

	tm_script.attach(slot, func() -> Dictionary: return {}, "item")
	slot.mouse_entered.emit()
	await process_frame
	_check("an empty provider shows nothing", not tm.visible)

	host.free()
	tm.free()


## Chat scrollback, exercised: a RichTextLabel does not drag, so without this
## handler a phone cannot read anything that scrolled out of view.
func _test_chat_scrollback() -> void:
	var chat = load("res://ui/components/chat_ui.gd").new()
	root.add_child(chat)
	await process_frame
	var history: RichTextLabel = chat.get("_chat_history")
	_check("the chat history exists", history != null)
	if history == null:
		chat.free()
		return
	for i in range(200):
		history.append_text("line %d\n" % i)
	await process_frame
	await process_frame

	var bar: VScrollBar = history.get_v_scroll_bar()
	_check("the history overflows (there is something to scroll back to)", bar.max_value > 60.0,
			"max=%.0f" % bar.max_value)

	bar.value = bar.max_value
	history.scroll_following = true
	var back := InputEventScreenDrag.new()
	back.relative = Vector2(0, 60)
	chat._on_history_gui_input(back)
	_check("dragging back scrolls up", bar.value < bar.max_value, "value=%.0f" % bar.value)
	_check("dragging back stops following the newest line", not history.scroll_following)

	var forward := InputEventScreenDrag.new()
	forward.relative = Vector2(0, -400)
	chat._on_history_gui_input(forward)
	_check("dragging to the bottom re-arms following", history.scroll_following,
			"value=%.0f max=%.0f" % [bar.value, bar.max_value])

	# The handler answers drags only: a click must reach the label itself.
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	chat._on_history_gui_input(click)
	_check("a click is not treated as a drag", history.scroll_following)
	chat.free()


func _test_wheel_paths() -> void:
	# Chat scrollback: a RichTextLabel does not drag, so the drag handler is
	# the only touch scrollback there is.
	var chat := FileAccess.get_file_as_string("res://ui/components/chat_ui.gd")
	_check("chat scrollback has a touch drag", chat.contains("InputEventScreenDrag"))
	_check("chat drag drives the history's own scroll bar", chat.contains("get_v_scroll_bar()"))

	# Minimap zoom: the wheel is a shortcut for the slider, which is the touch
	# control. The slider must exist and stay in the tree.
	var minimap := FileAccess.get_file_as_string("res://ui/components/minimap.gd")
	_check("minimap zoom has a slider", minimap.contains("ZoomSlider"))
	_check("the minimap slider is a real control", minimap.contains("_zoom_slider = HSlider.new()"))


## The drift gate: a right-click branch with no touch path is the exact bug
## this round fixed, so fail on a new one.
func _test_no_desktop_only_branches() -> void:
	var offenders: Array = []
	var scanned := 0
	for path in _gd_files("res://ui"):
		var src := FileAccess.get_file_as_string(path)
		if not src.contains("MOUSE_BUTTON_RIGHT"):
			continue
		scanned += 1
		var has_touch_path := src.contains("SecondaryGesture.attach(") or src.contains("\"callable\":")
		if not has_touch_path:
			offenders.append(path.get_file())
	_check("the scan found the right-click sites", scanned >= 5, "scanned=%d" % scanned)
	_check("every right-click branch has a touch path", offenders.is_empty(), str(offenders))

	# The inspect surface, per control. Each of these had a builder and no
	# caller at some point; the list is the contract, not a suggestion.
	var unwired: Array = []
	for name in ["inventory_ui", "action_bar", "quick_access_bar", "party_frames",
			"target_frame", "quest_ui"]:
		var src := FileAccess.get_file_as_string("res://ui/components/%s.gd" % name)
		if not src.contains("TooltipManager.attach("):
			unwired.append(name)
	_check("every inspectable control wires the tooltip", unwired.is_empty(), str(unwired))


## ---------------------------------------------------------------------------
## POINTER LAW: one gesture, one driver
## ---------------------------------------------------------------------------
##
## Godot's emulations make a second event for the other device, and every one
## of those ghosts carries device == -1. A handler that acts on a ghost acts
## twice on one gesture (a drag scrolls twice, a scrolling finger also "hovers"
## and pops a tooltip, a hold fires mid-drag).
func _test_pointer_law() -> void:
	var law = load("res://core/input/pointer_law.gd")

	var mouse := InputEventMouseButton.new()
	mouse.device = 32
	var ghost_mouse := InputEventMouseMotion.new()
	ghost_mouse.device = InputEvent.DEVICE_ID_EMULATION
	var finger := InputEventScreenTouch.new()
	finger.device = 0
	var ghost_finger := InputEventScreenDrag.new()
	ghost_finger.device = InputEvent.DEVICE_ID_EMULATION

	_check("a real mouse is a pointer", law.is_pointer(mouse) and not law.is_ghost(mouse))
	_check("a real touch is a finger", law.is_finger(finger) and not law.is_ghost(finger))
	_check("an emulated mouse event is a ghost", law.is_ghost(ghost_mouse) and not law.is_pointer(ghost_mouse))
	_check("an emulated touch event is a ghost", law.is_ghost(ghost_finger) and not law.is_finger(ghost_finger))

	law.reset()
	_check("no event yet means no answer", not law.last_known())
	law.note(finger)
	_check("a finger is the last real input", law.last_known() and law.last_is_finger())
	law.note(mouse)
	_check("a mouse takes the answer back", law.last_known() and not law.last_is_finger())
	law.note(ghost_finger)
	_check("a ghost does not change the answer", not law.last_is_finger())
	law.reset()


## A hold is a press that does NOT move: past the slop the finger is dragging
## (a scroll body, a slot reorder), so the inspect/action timer must cancel.
func _test_hold_cancels_on_drag() -> void:
	var sg = load(SECONDARY)
	var law = load("res://core/input/pointer_law.gd")
	var host := Control.new()
	root.add_child(host)

	var fired: Array = []
	var c := _make_control(host)
	sg.attach(c, func(pos: Vector2) -> void: fired.append(pos))
	var timer := c.get_node_or_null("SecondaryLongPress") as Timer

	# A ghost press must not arm the hold (it is the shadow of a real event).
	var ghost := _touch(Vector2(10, 10), true)
	ghost.device = InputEvent.DEVICE_ID_EMULATION
	c.gui_input.emit(ghost)
	_check("a ghost touch does not arm the hold", timer != null and timer.is_stopped())

	# A press that travels past the slop is a drag.
	c.gui_input.emit(_touch(Vector2(10, 10), true))
	_check("a real touch arms the hold", timer != null and not timer.is_stopped())
	c.gui_input.emit(_drag(Vector2(10 + law.DRAG_SLOP + 2.0, 10)))
	_check("moving past the slop cancels the hold", timer.is_stopped())

	# A press that only jitters stays a hold.
	c.gui_input.emit(_touch(Vector2(10, 10), true))
	c.gui_input.emit(_drag(Vector2(12, 11)))
	_check("a small jitter keeps the hold armed", not timer.is_stopped())
	_long_press(c)
	_check("the jittered hold still fires", fired.size() == 1, str(fired))
	c.gui_input.emit(_touch(Vector2(12, 11), false))

	host.free()


## ---------------------------------------------------------------------------
## DRAG SCROLL: a finger moves the body, a ghost does not, and one gesture
## never drives the body twice.
## ---------------------------------------------------------------------------
func _test_scroll_drag() -> void:
	var previous_size: Vector2i = root.size
	root.size = Vector2i(1280, 720)
	var law = load("res://core/input/pointer_law.gd")
	var body = load("res://ui/components/drag_scroll.gd").new()
	body.position = Vector2(200, 100)
	body.size = Vector2(300, 200)
	root.add_child(body)
	var content := VBoxContainer.new()
	for i in range(60):
		var l := Label.new()
		l.text = "row %d" % i
		l.custom_minimum_size.y = 20
		content.add_child(l)
	body.set_content(content)
	await process_frame
	await process_frame

	var bar: VScrollBar = body.get_v_scroll_bar()
	_check("the scroll body has a range", bar != null and bar.max_value > bar.page)

	# A finger drag: press, drag 80px up, release.
	bar.value = 500.0
	root.push_input(_touch(Vector2(350, 250), true))
	for i in range(4):
		var d := InputEventScreenDrag.new()
		d.index = 0
		d.position = Vector2(350, 230 - 20 * i)
		d.relative = Vector2(0, -20)
		root.push_input(d)
		await process_frame
	root.push_input(_touch(Vector2(350, 150), false))
	await process_frame
	_check("a finger drag scrolls the body", int(bar.value) == 580, "value=%.0f" % bar.value)

	# The same gesture as a ghost must move nothing: the real event drives.
	bar.value = 500.0
	var ghost_press := _touch(Vector2(350, 250), true)
	ghost_press.device = InputEvent.DEVICE_ID_EMULATION
	root.push_input(ghost_press)
	for i in range(4):
		var g := InputEventMouseMotion.new()
		g.device = InputEvent.DEVICE_ID_EMULATION
		g.position = Vector2(350, 230 - 20 * i)
		g.relative = Vector2(0, -20)
		g.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(g)
		await process_frame
	var ghost_up := InputEventMouseButton.new()
	ghost_up.device = InputEvent.DEVICE_ID_EMULATION
	ghost_up.button_index = MOUSE_BUTTON_LEFT
	ghost_up.pressed = false
	ghost_up.position = Vector2(350, 150)
	root.push_input(ghost_up)
	await process_frame
	_check("a ghost drag does not scroll", int(bar.value) == 500, "value=%.0f" % bar.value)

	# The other direction: `emulate_touch_from_mouse` makes a MOUSE drag emit
	# ghost touches. Those must not drive the body either -- that pair is what
	# double-scrolled a desktop drag when both devices were listened to.
	bar.value = 500.0
	var ghost_touch := _touch(Vector2(350, 250), true)
	ghost_touch.device = InputEvent.DEVICE_ID_EMULATION
	root.push_input(ghost_touch)
	for i in range(4):
		var gd := InputEventScreenDrag.new()
		gd.device = InputEvent.DEVICE_ID_EMULATION
		gd.index = 0
		gd.position = Vector2(350, 230 - 20 * i)
		gd.relative = Vector2(0, -20)
		root.push_input(gd)
		await process_frame
	var ghost_touch_up := _touch(Vector2(350, 150), false)
	ghost_touch_up.device = InputEvent.DEVICE_ID_EMULATION
	root.push_input(ghost_touch_up)
	await process_frame
	_check("a ghost touch drag does not scroll", int(bar.value) == 500, "value=%.0f" % bar.value)

	# A real mouse drag is ONE driver, not two (the body and the native
	# ScrollContainer drag used to fight over the same press).
	bar.value = 500.0
	var press := InputEventMouseButton.new()
	press.device = 32
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = Vector2(350, 250)
	root.push_input(press)
	for i in range(4):
		var m := InputEventMouseMotion.new()
		m.device = 32
		m.position = Vector2(350, 230 - 20 * i)
		m.relative = Vector2(0, -20)
		m.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(m)
		await process_frame
	var up := InputEventMouseButton.new()
	up.device = 32
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = Vector2(350, 150)
	root.push_input(up)
	await process_frame
	_check("a mouse drag scrolls exactly once", int(bar.value) == 580, "value=%.0f" % bar.value)

	body.queue_free()
	await process_frame
	root.size = previous_size
	law.reset()


## ---------------------------------------------------------------------------
## SLOT DRAG: the reorder works for a finger, the drop is the RELEASE point,
## and a tap/hold is never mistaken for a drag.
## ---------------------------------------------------------------------------
func _test_slot_drag() -> void:
	var slot_drag = load("res://ui/components/slot_drag.gd")
	var host := Control.new()
	host.position = Vector2(100, 100)
	root.add_child(host)
	var slots: Array = []
	for i in range(3):
		var s := PanelContainer.new()
		s.position = Vector2(i * 60, 0)
		s.size = Vector2(50, 50)
		s.mouse_filter = Control.MOUSE_FILTER_STOP
		host.add_child(s)
		slots.append(s)
	await process_frame

	var log: Array = []
	var handlers := {
		"can_drag": func(i: int) -> bool: return i != 2,
		"started": func(i: int, _at: Vector2) -> void: log.append(["start", i]),
		"moved": func(_at: Vector2) -> void: log.append(["move"]),
		"dropped": func(from: int, to: int) -> void: log.append(["drop", from, to]),
	}
	var state := {}

	# A tap is the slot's own gesture.
	var consumed_press: bool = slot_drag.feed(_touch(Vector2(10, 10), true), 0, slots, state, handlers)
	var consumed_release: bool = slot_drag.feed(_touch(Vector2(10, 10), false), 0, slots, state, handlers)
	_check("a tap on a filled slot is consumed by the drag law",
		consumed_press and consumed_release and log.is_empty(), str(log))

	# An empty slot leaves the press to its own handler (select / use).
	_check("an empty slot is not draggable",
		not slot_drag.feed(_touch(Vector2(10, 10), true), 2, slots, state, handlers))

	# A finger drag from slot 0 to slot 1: the release point decides the target.
	log.clear()
	slot_drag.feed(_touch(Vector2(10, 10), true), 0, slots, state, handlers)
	slot_drag.feed(_drag(Vector2(40, 10)), 0, slots, state, handlers)
	slot_drag.feed(_touch(Vector2(70, 10), false), 0, slots, state, handlers)
	_check("a finger drag reorders the slot under the release point",
		log == [["start", 0], ["move"], ["drop", 0, 1]], str(log))

	# A release over empty space cancels (never a silent move to slot 0).
	log.clear()
	slot_drag.feed(_touch(Vector2(10, 10), true), 0, slots, state, handlers)
	slot_drag.feed(_drag(Vector2(40, 10)), 0, slots, state, handlers)
	slot_drag.feed(_touch(Vector2(500, 400), false), 0, slots, state, handlers)
	_check("a release outside every slot cancels the drag",
		log == [["start", 0], ["move"], ["drop", 0, -1]], str(log))

	# Under the slop nothing starts, so a shaky tap stays a tap.
	log.clear()
	slot_drag.feed(_touch(Vector2(10, 10), true), 0, slots, state, handlers)
	slot_drag.feed(_drag(Vector2(14, 11)), 0, slots, state, handlers)
	slot_drag.feed(_touch(Vector2(14, 11), false), 0, slots, state, handlers)
	_check("a move under the slop starts no drag", log.is_empty(), str(log))

	# Ghosts are another device's shadow, not a second gesture.
	var ghost := _touch(Vector2(10, 10), true)
	ghost.device = InputEvent.DEVICE_ID_EMULATION
	_check("a ghost press is ignored",
		not slot_drag.feed(ghost, 0, slots, state, handlers))

	# Selection rides the same press: a grid selects on the event the drag
	# begins from, and a release/right-click/ghost is not that event.
	var right := InputEventMouseButton.new()
	right.device = 32
	right.button_index = MOUSE_BUTTON_RIGHT
	right.pressed = true
	var left := InputEventMouseButton.new()
	left.device = 32
	left.button_index = MOUSE_BUTTON_LEFT
	left.pressed = true
	var left_up := InputEventMouseButton.new()
	left_up.device = 32
	left_up.button_index = MOUSE_BUTTON_LEFT
	left_up.pressed = false
	_check("a left press is the select/drag press", slot_drag.is_press(left))
	_check("a left release is not", not slot_drag.is_press(left_up))
	_check("a right press is not", not slot_drag.is_press(right))
	_check("a finger press is", slot_drag.is_press(_touch(Vector2(1, 1), true)))
	_check("a finger release is not", not slot_drag.is_press(_touch(Vector2(1, 1), false)))
	_check("a ghost press is not", not slot_drag.is_press(ghost))

	host.free()

	# The drift this gate exists for: a drag surface growing its own
	# InputEventMouseMotion path again. Every drag surface routes through the
	# one law, and none of them branches on the mouse device itself.
	var unwired: Array = []
	for name in ["action_bar", "quick_access_bar", "inventory_ui"]:
		var src := FileAccess.get_file_as_string("res://ui/components/%s.gd" % name)
		if not src.contains("SlotDrag.feed(") or src.contains("InputEventMouseMotion"):
			unwired.append(name)
	_check("every drag surface routes through SlotDrag", unwired.is_empty(), str(unwired))

	var scroll_src := FileAccess.get_file_as_string("res://ui/components/drag_scroll.gd")
	_check("the scroll body has a finger path of its own",
		scroll_src.contains("InputEventScreenDrag") and scroll_src.contains("is_ghost"))


## The bag reorder a drag ends in: a pure slot swap, out-of-range refused.
func _test_bag_swap() -> void:
	var comp = load("res://core/components/inventory_component.gd").new()
	var a = load("res://core/schemas/item.gd").new()
	a.id = "item_a"
	var b = load("res://core/schemas/item.gd").new()
	b.id = "item_b"
	comp._inventory = [a, b, null]

	_check("a bag swap moves both entries", comp.swap_bag_slots(0, 1)
		and comp.get_item(0).id == "item_b" and comp.get_item(1).id == "item_a")
	_check("a swap onto itself is refused", not comp.swap_bag_slots(1, 1))
	_check("a swap out of range is refused", not comp.swap_bag_slots(0, 99))
	comp.free()


func _gd_files(dir_path: String) -> Array:
	var out: Array = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	for sub in dir.get_directories():
		out.append_array(_gd_files(dir_path.path_join(sub)))
	for f in dir.get_files():
		if f.ends_with(".gd"):
			out.append(dir_path.path_join(f))
	return out
