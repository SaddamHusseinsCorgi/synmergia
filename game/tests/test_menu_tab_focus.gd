extends SceneTree

## test_menu_tab_focus - Tab in the out-of-game menus steps the A11yService
## ring exactly once.
##
## main_menu / login / lobby / character_select route Tab to
## A11yService.focus_next/prev (prd-accessibility.md sec 8). The handlers read
## `event.shift`, a Godot 3 property: every Tab press raised "Invalid access to
## property or key 'shift'" and the ring never ran; only the engine's own
## ui_focus_next moved focus. Once the ring runs, its step has to be consumed
## (the engine moves AGAIN after _input otherwise -- two stops per press, a
## no-op on a two-button menu), and a step the ring cannot make (a list's row
## handles resolve to the list node itself) must fall through to the engine
## instead of pinning focus on the list.
##
## Run: godot --headless --path . --script res://tests/test_menu_tab_focus.gd

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("menu_tab_focus: %d passed, %d failed" % [_pass, _fail])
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

func _tab(shift: bool = false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = KEY_TAB
	ev.physical_keycode = KEY_TAB
	ev.shift_pressed = shift
	ev.pressed = true
	return ev

## One full key press through the viewport, the way a keyboard delivers it.
func _press_tab(shift: bool = false) -> void:
	root.push_input(_tab(shift))
	var up := _tab(shift)
	up.pressed = false
	root.push_input(up)
	await process_frame

func _focus_name() -> String:
	var f := root.gui_get_focus_owner()
	return String(f.name) if f != null else "<none>"

func _run() -> void:
	_check(root.get_node_or_null("A11yService") != null, "A11yService is live")
	await _probe_main_menu()
	await _probe_login()

func _probe_main_menu() -> void:
	var menu: Control = load("res://ui/menus/main_menu.tscn").instantiate()
	root.add_child(menu)
	await _frames(2)
	var start: Button = menu.get_node("MenuButtons/StartButton")
	var quit_btn: Button = menu.get_node("MenuButtons/QuitButton")
	quit_btn.visible = true

	# The handler itself steps the ring (it raised before reaching it).
	start.grab_focus()
	menu._input(_tab())
	_check(quit_btn.has_focus(), "main menu: the Tab handler steps the A11yService ring (on %s)" % _focus_name())

	# A real press moves ONE stop each way, not two.
	start.grab_focus()
	await _press_tab()
	_check(quit_btn.has_focus(), "main menu: Tab moves Start -> Quit, one stop (on %s)" % _focus_name())
	await _press_tab(true)
	_check(start.has_focus(), "main menu: Shift+Tab moves Quit -> Start, one stop (on %s)" % _focus_name())

	# A list in the ring: its row handles resolve to the list node, so the
	# ring alone would pin focus there. Tab must still walk past it.
	var list := ItemList.new()
	list.name = "ProbeList"
	list.focus_mode = Control.FOCUS_ALL
	list.custom_minimum_size = Vector2(200, 60)
	list.add_item("Row one")
	list.add_item("Row two")
	var box: Node = menu.get_node("MenuButtons")
	box.add_child(list)
	box.move_child(list, 1)
	await _frames(2)
	start.grab_focus()
	await _press_tab()
	_check(list.has_focus(), "main menu: Tab reaches the list (on %s)" % _focus_name())
	await _press_tab()
	_check(quit_btn.has_focus(), "main menu: Tab leaves the list instead of pinning on it (on %s)" % _focus_name())
	await _press_tab(true)
	_check(list.has_focus(), "main menu: Shift+Tab returns to the list (on %s)" % _focus_name())

	menu.queue_free()
	await _frames(2)

func _probe_login() -> void:
	var login: Control = load("res://ui/menus/login.tscn").instantiate()
	root.add_child(login)
	await _frames(2)
	var user: LineEdit = login.get_node("Center/Panel/Form/UsernameField")
	var pass_field: LineEdit = login.get_node("Center/Panel/Form/PasswordField")
	user.grab_focus()
	await _press_tab()
	_check(pass_field.has_focus(), "login: Tab moves username -> password, one stop (on %s)" % _focus_name())
	await _press_tab(true)
	_check(user.has_focus(), "login: Shift+Tab moves password -> username (on %s)" % _focus_name())
	login.queue_free()
	await _frames(2)
