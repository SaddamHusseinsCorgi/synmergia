## SecondaryGesture - one "secondary click" for a pointer and for a finger.
##
## A right click is how a mouse asks a control for its secondary action: clear
## a skill slot, open the party-member menu, drop a map pin. Touch has no right
## button, so every one of those affordances was desktop-only. This installs
## BOTH gestures on a control and calls ONE handler:
##
##     SecondaryGesture.attach(frame, _on_secondary)     # right click OR long press
##
## THE INSPECT LAW: a held finger on something with a tooltip means "tell me
## about this", not "change it". When the control carries a tooltip provider
## (TooltipManager.attach), the long press is left to the tooltip and the
## secondary action is offered INSIDE the panel instead
## (TooltipManager.attach(..., {"label": ..., "callable": ...})). A destructive
## action never rides the same gesture as inspection.
##
## `on_secondary` receives the position of the gesture in control-local space,
## so a caller can place a menu where the user pressed rather than where the
## mouse happened to be.
extends RefCounted
class_name SecondaryGesture

const PointerLaw = preload("res://core/input/pointer_law.gd")

const LONG_PRESS_SECONDS := 0.5
const META_TIMER := "secondary_timer"
const META_HANDLER := "secondary_handler"
const META_WIRED := "secondary_wired"
const META_PRESS := "secondary_press_pos"


## Arm `control`. Re-attaching replaces the handler; the wiring happens once.
static func attach(control: Control, on_secondary: Callable, allow_long_press: bool = true) -> void:
	if control == null or not is_instance_valid(control):
		return
	control.set_meta(META_HANDLER, on_secondary)
	control.set_meta("secondary_long_press", allow_long_press)
	if control.has_meta(META_WIRED):
		return
	control.set_meta(META_WIRED, true)
	control.gui_input.connect(_on_gui_input.bind(control))
	var timer := Timer.new()
	timer.name = "SecondaryLongPress"
	timer.one_shot = true
	timer.wait_time = LONG_PRESS_SECONDS
	timer.timeout.connect(_on_timeout.bind(control))
	control.add_child(timer)
	control.set_meta(META_TIMER, timer)


static func _on_gui_input(event: InputEvent, control: Control) -> void:
	if PointerLaw.is_ghost(event):
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			_fire(control, event.position)
			control.accept_event()
		return
	if event is InputEventScreenTouch:
		var timer := control.get_meta(META_TIMER, null) as Timer
		if timer == null:
			return
		if event.pressed:
			if not _long_press_allowed(control):
				return
			control.set_meta(META_PRESS, event.position)
			timer.start()
		else:
			# A short tap is the control's own gesture (target / use / drag).
			timer.stop()
		return
	if event is InputEventScreenDrag:
		# A hold is a press that does NOT move. Past the slop the finger is
		# dragging (a scroll body, a slot reorder), so the hold is off.
		var timer := control.get_meta(META_TIMER, null) as Timer
		if timer == null or timer.time_left <= 0.0:
			return
		var from: Vector2 = control.get_meta(META_PRESS, event.position)
		if from.distance_to(event.position) > PointerLaw.DRAG_SLOP:
			timer.stop()


static func _long_press_allowed(control: Control) -> bool:
	if not bool(control.get_meta("secondary_long_press", true)):
		return false
	# Inspection wins the held touch: the panel carries the action instead.
	return not control.has_meta(TooltipManager.META_PROVIDER)


static func _on_timeout(control: Control) -> void:
	if not is_instance_valid(control):
		return
	if not _long_press_allowed(control):
		return
	var pos: Vector2 = control.get_meta(META_PRESS, control.size * 0.5)
	_fire(control, pos)


static func _fire(control: Control, pos: Vector2) -> void:
	var handler: Callable = control.get_meta(META_HANDLER, Callable())
	if handler.is_valid():
		handler.call(pos)
