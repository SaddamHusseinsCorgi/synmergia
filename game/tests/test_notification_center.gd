extends SceneTree

## test_notification_center - the HUD's notification history panel works.
##
## NotificationToast keeps the last 100 toasts and shows them in a center the
## N key opens. Three defects made it useless:
##   * the history list looked its container up by a path of AUTO-named nodes
##     ("VBoxContainer/ScrollContainer/..."), which never resolves, so the
##     center always opened empty;
##   * the header's [X] was wired to close AND to wipe the history, and the
##     "Clear All" button was wired to nothing;
##   * the N handler ran in _input, ahead of the GUI, so typing an "n" into
##     chat (or any text field) flipped the center open and shut.
##
## Run: godot --headless --path . --script res://tests/test_notification_center.gd

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("notification_center: %d passed, %d failed" % [_pass, _fail])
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

func _press_n() -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_N
	ev.physical_keycode = KEY_N
	ev.unicode = "n".unicode_at(0)
	ev.pressed = true
	root.push_input(ev)
	var up := ev.duplicate()
	up.pressed = false
	root.push_input(up)
	await process_frame

func _buttons(node: Node, out: Array) -> void:
	for child in node.get_children():
		if child is Button:
			out.append(child)
		_buttons(child, out)

func _history_rows(center: Control) -> int:
	var rows := 0
	var stack: Array = [center]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for child in n.get_children():
			if child is PanelContainer and not child.is_queued_for_deletion():
				rows += 1
			stack.append(child)
	return rows

func _run() -> void:
	var toast: Control = load("res://ui/components/notification_toast.gd").new()
	root.add_child(toast)
	await _frames(2)
	toast.show_toast("first", 0, "One")
	toast.show_toast("second", 0, "Two")
	await process_frame

	var center: Control = toast.get("_notification_center")
	toast._toggle_notification_center()
	await process_frame
	_check(toast.is_center_visible(), "the center opens")
	_check(_history_rows(center) == 2,
		"the center lists the two toasts (%d rows)" % _history_rows(center))

	var buttons: Array = []
	_buttons(center, buttons)
	var close_btn: Button = null
	var clear_btn: Button = null
	for b in buttons:
		if (b as Button).text == "[X]" and close_btn == null:
			close_btn = b
		elif (b as Button).text == "Clear All":
			clear_btn = b
	_check(close_btn != null and clear_btn != null, "the header has [X] and Clear All")
	if close_btn == null or clear_btn == null:
		return

	close_btn.pressed.emit()
	await process_frame
	_check(not toast.is_center_visible(), "[X] closes the center")
	_check(toast.get_history().size() == 2,
		"[X] keeps the history (%d entries)" % toast.get_history().size())

	toast._toggle_notification_center()
	await process_frame
	clear_btn.pressed.emit()
	await process_frame
	_check(toast.get_history().is_empty(),
		"Clear All empties the history (%d entries)" % toast.get_history().size())
	toast._close_notification_center()

	# Typing an "n" into a text field is text, not the hotkey.
	var field := LineEdit.new()
	root.add_child(field)
	await process_frame
	field.grab_focus()
	await _press_n()
	_check(field.text == "n", "the keystroke reaches the text field (%s)" % field.text)
	_check(not toast.is_center_visible(), "typing n in a text field leaves the center shut")
	field.release_focus()
	await process_frame
	await _press_n()
	_check(toast.is_center_visible(), "N with no text focus still opens the center")

	field.queue_free()
	toast.queue_free()
	await _frames(2)
