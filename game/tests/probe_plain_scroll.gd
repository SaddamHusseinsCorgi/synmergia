## Temporary probe: does a plain ScrollContainer drag-scroll with the mouse?
extends SceneTree

var _scroll


func _init() -> void:
	call_deferred("_go")


func _go() -> void:
	root.size = Vector2i(1280, 720)
	var body := ScrollContainer.new()
	body.position = Vector2(200, 100)
	body.size = Vector2(300, 200)
	root.add_child(body)
	var content := VBoxContainer.new()
	for i in range(60):
		var l := Label.new()
		l.text = "row %d" % i
		l.custom_minimum_size.y = 20
		content.add_child(l)
	body.add_child(content)
	_scroll = body
	await process_frame
	await process_frame
	var bar: VScrollBar = body.get_v_scroll_bar()
	bar.value = 500.0
	print("PROBE plain ScrollContainer start=%.0f" % bar.value)
	var start := Vector2(350, 250)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = start
	press.global_position = start
	root.push_input(press)
	for i in range(4):
		var m := InputEventMouseMotion.new()
		m.position = start + Vector2(0, -20 * (i + 1))
		m.global_position = m.position
		m.relative = Vector2(0, -20)
		m.button_mask = MOUSE_BUTTON_MASK_LEFT
		root.push_input(m)
		await process_frame
	print("PROBE plain ScrollContainer after mouse drag=%.0f" % bar.value)
	quit(0)
