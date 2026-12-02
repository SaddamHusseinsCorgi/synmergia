## PointerLaw - one answer to "what is this event, really?"
##
## Godot's two pointing emulations manufacture events for the other device:
## `emulate_mouse_from_touch` (a finger also emits mouse events) and
## `emulate_touch_from_mouse` (a mouse also emits touch events). Every ghost
## they make carries `device == InputEvent.DEVICE_ID_EMULATION` (-1).
##
## A handler that acts on a ghost acts twice on one gesture: a drag scrolls
## twice, a finger that is scrolling also "hovers" and pops a tooltip, a hold
## fires in the middle of a drag. The law is: act on the REAL event, ignore
## the ghost.
##
##     if PointerLaw.is_ghost(event): return      # a copy of another device
##     PointerLaw.is_finger(event)                # a real touch (device >= 0)
##     PointerLaw.is_pointer(event)               # a real mouse (device >= 0)
##     PointerLaw.last_is_finger()                # what last really happened
##
## `note()` must be fed every event by something that sees them all
## (TooltipManager is an autoload). Until it has, `last_known()` is false and
## callers keep their own hardware probe as the fallback.
##
## Emulation itself is not the enemy: `emulate_mouse_from_touch` is what makes
## a mouse-only Button work under a finger. The law only says a gesture is
## driven by the device that really made it.
extends RefCounted
class_name PointerLaw

enum Device { UNKNOWN, POINTER, FINGER }

## How far a press may travel and still be a press. Beyond this a hold is a
## drag: the long-press timers cancel, and the drag laws begin.
const DRAG_SLOP := 10.0

static var _last: Device = Device.UNKNOWN


## True when `event` was manufactured by an emulation, i.e. it is the shadow
## of an event the other device really sent.
static func is_ghost(event: InputEvent) -> bool:
	return event != null and event.device == InputEvent.DEVICE_ID_EMULATION


static func is_pointer(event: InputEvent) -> bool:
	return event is InputEventMouse and not is_ghost(event)


static func is_finger(event: InputEvent) -> bool:
	var touch := event is InputEventScreenTouch or event is InputEventScreenDrag
	return touch and not is_ghost(event)


static func note(event: InputEvent) -> void:
	if is_finger(event):
		_last = Device.FINGER
	elif is_pointer(event):
		_last = Device.POINTER


static func last_known() -> bool:
	return _last != Device.UNKNOWN


static func last_is_finger() -> bool:
	return _last == Device.FINGER


## Test seam: a headless run never sees a real device.
static func reset() -> void:
	_last = Device.UNKNOWN
