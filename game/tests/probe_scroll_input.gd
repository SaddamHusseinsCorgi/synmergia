## Temporary probe: how does a scroll body react to mouse vs touch events,
## with the project's current pointing emulation settings?
extends SceneTree

const DRAG_SCROLL := preload("res://ui/components/drag_scroll.gd")
const PointerLaw = preload("res://core/input/pointer_law.gd")

var _scroll
var _origin := Vector2(200, 100)


func _init() -> void:
	call_deferred("_go")


func _build() -> void:
	var body := DRAG_SCROLL.new()
	body.position = _origin
	body.size = Vector2(300, 200)
	root.add_child(body)
	var content := VBoxContainer.new()
	for i in range(60):
		var l := Label.new()
		l.text = "row %d" % i
		l.custom_minimum_size.y = 20
		content.add_child(l)
	body.set_content(content)
	body.gui_input.connect(func(e: InputEvent) -> void:
		print("    gui ev %s device=%d ghost=%s scroll=%.0f" % [e.get_class(), e.device, str(PointerLaw.is_ghost(e)), body.scroll_vertical]))
	_scroll = body


func _teardown() -> void:
	if _scroll != null and is_instance_valid(_scroll):
		_scroll.free()
	_scroll = null


func _go() -> void:
	root.size = Vector2i(1280, 720)
	print("PROBE viewport=", root.size)
	print("PROBE emulate_touch_from_mouse=", Input.emulate_touch_from_mouse)
	print("PROBE emulate_mouse_from_touch=", Input.emulate_mouse_from_touch)

	var btn := Button.new()
	btn.position = Vector2(600, 400)
	btn.size = Vector2(100, 40)
	var hit := [false]
	btn.pressed.connect(func() -> void: hit[0] = true)
	root.add_child(btn)
	await process_frame
	_push_mouse_press(Vector2(650, 420))
	_push_mouse_release(Vector2(650, 420))
	print("PROBE button received click=", hit[0])
	btn.free()

	await _run_case("mouse drag (emulation as configured)", true)
	Input.emulate_touch_from_mouse = false
	await _run_case("mouse drag (touch-from-mouse OFF)", true)
	Input.emulate_touch_from_mouse = true
	await _run_case("touch drag (raw push, no emulation)", false)
	await _run_case("touch drag (through Input, mouse-from-touch ON)", false, true)
	Input.emulate_mouse_from_touch = false
	await _run_case("touch drag (through Input, mouse-from-touch OFF)", false, true)
	Input.emulate_mouse_from_touch = true
	# A ghost must not drive the body: the same 80px as an emulated mouse
	# motion (device -1) must leave the scroll where it was.
	await _run_case("ghost mouse motion (device -1)", true, false, true)
	quit(0)


func _push_mouse_press(at: Vector2) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = true
	e.position = at
	e.global_position = at
	root.push_input(e)


func _push_mouse_release(at: Vector2) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = false
	e.position = at
	e.global_position = at
	root.push_input(e)


func _run_case(label: String, use_mouse: bool, via_input := false, ghost := false) -> void:
	_teardown()
	_build()
	await process_frame
	await process_frame
	var bar: VScrollBar = _scroll.get_v_scroll_bar()
	bar.value = 500.0
	print("PROBE [%s] start value=%.0f max=%.0f" % [label, bar.value, bar.max_value])
	var start := _origin + Vector2(150, 150)

	if use_mouse:
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = true
		press.position = start
		press.global_position = start
		if ghost:
			press.device = InputEvent.DEVICE_ID_EMULATION
		root.push_input(press)
		for i in range(4):
			var m := InputEventMouseMotion.new()
			m.position = start + Vector2(0, -20 * (i + 1))
			m.global_position = m.position
			m.relative = Vector2(0, -20)
			m.button_mask = MOUSE_BUTTON_MASK_LEFT
			if ghost:
				m.device = InputEvent.DEVICE_ID_EMULATION
			root.push_input(m)
			await process_frame
		var up := InputEventMouseButton.new()
		up.button_index = MOUSE_BUTTON_LEFT
		up.pressed = false
		up.position = start + Vector2(0, -80)
		up.global_position = up.position
		if ghost:
			up.device = InputEvent.DEVICE_ID_EMULATION
		root.push_input(up)
	else:
		var press := InputEventScreenTouch.new()
		press.pressed = true
		press.position = start
		_send(press, via_input)
		for i in range(4):
			var d := InputEventScreenDrag.new()
			d.position = start + Vector2(0, -20 * (i + 1))
			d.relative = Vector2(0, -20)
			d.index = 0
			_send(d, via_input)
			await process_frame
		var up := InputEventScreenTouch.new()
		up.pressed = false
		up.position = start + Vector2(0, -80)
		_send(up, via_input)
	await process_frame
	print("PROBE [%s] end value=%.0f (an 80px drag = 80 scroll units)" % [label, bar.value])


func _send(event: InputEvent, via_input: bool) -> void:
	if via_input:
		Input.parse_input_event(event)
		Input.flush_buffered_events()
	else:
		root.push_input(event)
