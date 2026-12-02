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
