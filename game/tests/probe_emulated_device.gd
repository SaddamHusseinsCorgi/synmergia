## Temporary probe: does an emulated (touch->mouse) event carry a marker?
extends SceneTree


func _init() -> void:
	call_deferred("_go")


func _go() -> void:
	root.size = Vector2i(1280, 720)
	Input.emulate_mouse_from_touch = true
	root.gui_embed_subwindows = true
	var log: Array = []
	root.connect("window_input", func(e: InputEvent) -> void:
		log.append("%s device=%d" % [e.get_class(), e.device]))

	var at := Vector2(400, 300)
	var press := InputEventScreenTouch.new()
	press.pressed = true
	press.position = at
	Input.parse_input_event(press)
	Input.flush_buffered_events()
	await process_frame
	var drag := InputEventScreenDrag.new()
	drag.position = at + Vector2(0, -10)
	drag.relative = Vector2(0, -10)
	Input.parse_input_event(drag)
	Input.flush_buffered_events()
	await process_frame
	var up := InputEventScreenTouch.new()
	up.pressed = false
	up.position = at + Vector2(0, -20)
	Input.parse_input_event(up)
	Input.flush_buffered_events()
	await process_frame

	var real := InputEventMouseButton.new()
	real.button_index = MOUSE_BUTTON_LEFT
	real.pressed = true
	real.position = at
	Input.parse_input_event(real)
	Input.flush_buffered_events()
	await process_frame

	for line in log:
		print("PROBE ", line)
	quit(0)
