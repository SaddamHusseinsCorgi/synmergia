extends SceneTree

## test_menu_back_stack - every MenuManager panel leaves the back stack when it
## closes itself, and the O key opens Settings ON the stack.
##
## MenuManager keeps the one stack of open panels: ESC / Android back / web
## back pop it, the HUD Back button shows while it is non-empty, and the touch
## HUD only re-arms once it is empty. A panel that closes itself (its X, its
## Save/Cancel) reports through panel_closed. Settings, Titles, the dialog and
## the shop never had that connection, so after closing one with its own X the
## stack kept a ghost entry: the Back button stayed up, the next ESC "closed"
## the already-hidden panel, and UIPanel.close saw a non-empty stack and left
## the touch controls dead. And the O hotkey toggled Settings directly, off the
## stack, so ESC with Settings open skipped it and asked "Leave the world?".
##
## Run: godot --headless --path . --script res://tests/test_menu_back_stack.gd

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("menu_back_stack: %d passed, %d failed" % [_pass, _fail])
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

func _press(keycode: int) -> void:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = true
	root.push_input(ev)
	var up := ev.duplicate()
	up.pressed = false
	root.push_input(up)
	await process_frame

func _run() -> void:
	var hud: Node = load("res://ui/hud/hud_layer.tscn").instantiate()
	root.add_child(hud)
	await _frames(4)
	var mm = hud.get_node_or_null("MenuManager")
	_check(mm != null, "the HUD carries a MenuManager")
	if mm == null:
		return
	var settings: Control = mm.get_panel_node("settings")
	_check(settings != null, "Settings is registered with MenuManager")
	if settings == null:
		return

	# A panel that closes itself leaves the stack (Settings, Titles, dialog,
	# shop -- the four with no panel_closed wiring).
	for id in ["settings", "titles", "dialog", "shop"]:
		var panel: Control = mm.get_panel_node(id)
		if panel == null:
			_check(false, "%s: MenuManager resolves the panel" % id)
			continue
		mm.open_menu(id)
		await process_frame
		_check(mm.get_open_panels().has(id), "%s: opening puts it on the stack" % id)
		panel.close()  # what its own X / Save / Cancel does
		await process_frame
		_check(not mm.get_open_panels().has(id),
			"%s: its own close takes it off the stack (%s)" % [id, str(mm.get_open_panels())])
	_check(mm.get_open_panels().is_empty(), "the stack is empty once every panel shut itself")
	var back: Button = mm.get("_back_button")
	_check(back != null and not back.visible, "the Back button hides with an empty stack")

	# A panel that was always wired (the bag): its X must drop the Back
	# button too, or the next tap on it asks to leave the world.
	var bag: Control = mm.get_panel_node("inventory")
	mm.open_menu("inventory")
	await process_frame
	_check(back.visible, "the Back button shows while the bag is open")
	bag.close()
	await process_frame
	_check(not back.visible, "closing the bag with its X hides the Back button")

	# O opens Settings on the stack; ESC then closes it instead of asking to
	# leave the world.
	settings.get_viewport().gui_release_focus()
	await _press(KEY_O)
	_check(settings.visible, "O opens Settings")
	_check(mm.get_open_panels().has("settings"),
		"O puts Settings on the stack (%s)" % str(mm.get_open_panels()))
	await _press(KEY_ESCAPE)
	_check(not settings.visible, "ESC closes Settings")
	var confirm = mm.get("_exit_confirm")
	_check(confirm == null or not is_instance_valid(confirm),
		"ESC with Settings open does not ask to leave the world")
	await _press(KEY_O)
	await _press(KEY_O)
	_check(not settings.visible and not mm.get_open_panels().has("settings"),
		"O twice opens then closes Settings, off the stack")

	hud.queue_free()
	await _frames(2)
