extends SceneTree

## test_hud_enter_key - Enter opens chat only when nothing else wants it.
##
## MenuManager turned every Enter press into "focus the chat input" from
## _input, i.e. BEFORE the GUI saw the key. A focused text field (the admin
## console, the chat's admin shell) lost its Enter: focus jumped to the chat
## input, which received the key instead, so the typed command was never
## submitted. A focused button lost Enter-to-activate the same way. Enter with
## nothing focused must still open the chat dock. A mouse-clicked button holds
## only HIDDEN focus and must not keep Enter: the chat opens instead of the
## button being pressed a second time.
##
## Run: godot --headless --path . --script res://tests/test_hud_enter_key.gd

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("hud_enter_key: %d passed, %d failed" % [_pass, _fail])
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

func _press_enter() -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_ENTER
	ev.physical_keycode = KEY_ENTER
	ev.pressed = true
	root.push_input(ev)
	await process_frame
	var up := ev.duplicate()
	up.pressed = false
	root.push_input(up)
	await process_frame

func _click(at: Vector2) -> void:
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.position = at
	down.global_position = at
	down.pressed = true
	root.push_input(down)
	await process_frame
	var up := down.duplicate()
	up.pressed = false
	root.push_input(up)
	await process_frame

func _run() -> void:
	# Headless boots a tiny window; give the click leg room to land.
	root.size = Vector2i(1280, 720)
	var hud: Node = load("res://ui/hud/hud_layer.tscn").instantiate()
	root.add_child(hud)
	await _frames(3)
	var mm = hud.get_node_or_null("MenuManager")
	var chat = mm.get_node_or_null("ChatUI") if mm != null else null
	_check(chat != null, "the HUD carries the chat dock")
	if chat == null:
		return
	var chat_input: LineEdit = chat.get("_chat_input")

	# A console-style field inside the HUD layer.
	var field := LineEdit.new()
	field.name = "ProbeConsole"
	mm.add_child(field)
	var submitted := [""]
	field.text_submitted.connect(func(t: String) -> void: submitted[0] = t)
	await process_frame
	field.grab_focus()
	field.text = "help"
	await _press_enter()
	_check(submitted[0] == "help", "Enter submits the focused text field (got '%s')" % submitted[0])
	_check(not chat_input.has_focus(), "the chat input does not steal the field's Enter")

	# A focused button activates on Enter.
	var btn := Button.new()
	btn.text = "Probe"
	mm.add_child(btn)
	var pressed := [0]
	btn.pressed.connect(func() -> void: pressed[0] += 1)
	await process_frame
	btn.grab_focus()
	await _press_enter()
	_check(pressed[0] == 1, "Enter activates the focused button (%d)" % pressed[0])

	# A mouse click gives a FOCUS_ALL button HIDDEN focus (action-bar page
	# buttons, the menu bar). The next Enter opens the chat; it must not
	# press the clicked button again.
	btn.focus_mode = Control.FOCUS_ALL
	btn.position = Vector2(40, 40)
	btn.size = Vector2(80, 30)
	root.gui_release_focus()
	chat.collapse_dock()
	await process_frame
	await _click(btn.get_global_rect().get_center())
	var clicks: int = pressed[0]
	_check(btn.has_focus() and not btn.has_focus(true),
		"a mouse click leaves the button with hidden focus")
	await _press_enter()
	_check(pressed[0] == clicks,
		"Enter does not re-press the mouse-clicked button (%d -> %d)" % [clicks, pressed[0]])
	_check(not chat.is_collapsed() and chat_input.has_focus(),
		"Enter after a mouse click opens the chat in its input")

	# Hidden focus grabbed in code behaves the same way.
	root.gui_release_focus()
	chat.collapse_dock()
	await process_frame
	btn.grab_focus(true)
	await _press_enter()
	_check(pressed[0] == clicks, "Enter does not press a hidden-focus button (%d)" % pressed[0])
	_check(not chat.is_collapsed() and chat_input.has_focus(),
		"Enter with a hidden-focus button opens the chat in its input")

	# Nothing focused: Enter opens the chat dock in the input.
	field.queue_free()
	btn.queue_free()
	await process_frame
	root.gui_release_focus()
	chat.collapse_dock()
	await process_frame
	await _press_enter()
	_check(not chat.is_collapsed() and chat_input.has_focus(),
		"Enter with nothing focused opens the chat in its input")

	hud.queue_free()
	await _frames(2)
