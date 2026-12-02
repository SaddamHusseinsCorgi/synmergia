## DragScroll - the ONE drag-scroll law for every menu body.
##
## A scroll body must move under a mouse drag AND under a finger. Godot's
## ScrollContainer answers the wheel and its scrollbars; a script `_gui_input`
## on the body replaces its native mouse-drag handling, so this file owns the
## gesture surface and both devices go through it.
##
##   var scroll := DragScroll_script.new()   # = preload of this file
##   scroll.set_content(my_vbox)             # add_child also fine
##
##   - finger: ScreenTouch arms, ScreenDrag scrolls by its own delta, release
##     ends it. The drag survives leaving the rect: the finger is still down.
##   - pointer: press anywhere on the body and drag (MMO convention), released
##     on lift, cancelled if the pointer leaves the body.
##   - one driver per gesture. Godot's `emulate_mouse_from_touch` also emits a
##     mouse press/motion for every finger, and that phantom used to drive the
##     body alongside (or instead of) the real touch, which is why phone
##     scrolling was unreliable. Ghosts are dropped (PointerLaw.is_ghost) and
##     the pointer path stays out of the way while a finger is down.
##   - wheel + arrows: untouched (ScrollContainer owns them)
##
## Clicks still land on buttons: a press that ALSO lands on a Button child is
## not swallowed (the button consumes it in its own gui_input pass first; the
## drag law only reacts to events the container itself receives).
extends ScrollContainer

const PointerLaw = preload("res://core/input/pointer_law.gd")

var _mouse_dragging: bool = false
var _drag_start: Vector2 = Vector2.ZERO
var _drag_scroll_at: float = 0.0

var _touch_dragging: bool = false
var _touch_index: int = -1
var _touch_scroll_at: float = 0.0


func _ready() -> void:
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_exited.connect(_exit_drag)


## The doc'd drop-in idiom: hand over the body like ScrollFrame does.
## The content expands horizontally so labels/lists span the panel;
## vertical sizing stays content-driven so the scroll law engages.
func set_content(content: Control) -> void:
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(content)


## THE NO-GHOST-DRAG LAW: a pointer drag that ends OUTSIDE the body (the
## pointer slid past the edge before the lift) would otherwise leave
## _mouse_dragging armed and later hover-motion would scroll the panel on its
## own. A FINGER is different: it stays down outside the rect, so its drag
## survives and only the release ends it.
func _exit_drag() -> void:
	_mouse_dragging = false


func _gui_input(event: InputEvent) -> void:
	if PointerLaw.is_ghost(event):
		# Swallow it: the real event already drove the body, and an unhandled
		# phantom falls through to ScrollContainer's own mouse drag (measured:
		# a ghost press+motion pair scrolls the body 80px on its own).
		accept_event()
		return
	if event is InputEventScreenTouch:
		accept_event()
		if event.pressed:
			_touch_dragging = true
			_touch_index = event.index
			_drag_start = event.position
			_touch_scroll_at = scroll_vertical
			_mouse_dragging = false
		elif event.index == _touch_index:
			_touch_dragging = false
			_touch_index = -1
		return
	if event is InputEventScreenDrag:
		if _touch_dragging and event.index == _touch_index:
			scroll_vertical = int(_touch_scroll_at - (event.position.y - _drag_start.y))
		accept_event()
		return
	if _touch_dragging:
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			if event.pressed:
				_mouse_dragging = true
				_drag_start = event.position
				_drag_scroll_at = scroll_vertical
			else:
				_mouse_dragging = false
	elif event is InputEventMouseMotion and _mouse_dragging:
		var dy: float = event.position.y - _drag_start.y
		scroll_vertical = int(_drag_scroll_at - dy)
		accept_event()
