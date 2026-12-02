## SlotDrag - one drag law for slot grids (action bar, quick access, inventory).
##
## A slot is rearranged by dragging it onto another slot. A mouse drag was the
## only way to do that: `InputEventMouseMotion` never fires for a finger, so a
## phone could inspect and clear a slot but never move it. This owns the whole
## gesture for both devices:
##
##     var _drag := {}
##     func _on_slot_input(index: int, event: InputEvent) -> void:
##         if SlotDrag.feed(event, index, _slots, _drag, {
##                 "can_drag": func(i): return not _slot_data.get(i, {}).is_empty(),
##                 "started": _on_drag_started,     # func(i, at_global)
##                 "moved": _on_drag_moved,         # func(at_global)
##                 "dropped": _on_drag_dropped,     # func(from_i, to_i)  (-1 = cancel)
##         }):
##             return
##         ...the slot's own click / secondary gesture...
##
## THE LAWS
## - A drag starts only after the press travels DRAG_SLOP, so a tap stays a tap
##   and a hold stays an inspect (TooltipManager / SecondaryGesture cancel their
##   timers at the same slop).
## - The drop is resolved at the RELEASE POINT against each slot's global rect.
##   Never from the mouse position: a finger does not move the mouse, so
##   `get_local_mouse_position()` points wherever the phantom cursor was.
## - Ghosts are ignored (PointerLaw.is_ghost): one gesture, one driver.
## - The press is consumed (accept_event) so an enclosing DragScroll does not
##   also arm and scroll the panel out from under the item.
extends RefCounted
class_name SlotDrag

const PointerLaw = preload("res://core/input/pointer_law.gd")

const META_DOWN := "slotdrag_down"
const META_INDEX := "slotdrag_index"
const META_FROM := "slotdrag_from"


## Feed one slot event. `state` is the caller's persistent Dictionary (one per
## grid). Returns true when the event belonged to the drag gesture.
static func feed(event: InputEvent, index: int, slots: Array, state: Dictionary,
		handlers: Dictionary = {}) -> bool:
	if PointerLaw.is_ghost(event):
		return false
	var slot: Control = _slot_at(slots, index)
	if slot == null:
		return false

	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if not _can_drag(handlers, index):
				return false
			state[META_DOWN] = _global_at(slot, event.position)
			state[META_INDEX] = index
			state[META_FROM] = -1
			slot.accept_event()
			return true
		if state.get(META_DOWN) == null:
			return false
		var from: int = int(state.get(META_FROM, -1))
		state[META_DOWN] = null
		state[META_FROM] = -1
		if from >= 0:
			_drop(from, _global_at(slot, event.position), slots, handlers)
		slot.accept_event()
		return true

	if event is InputEventScreenTouch:
		if event.pressed:
			if not _can_drag(handlers, index):
				return false
			state[META_DOWN] = _global_at(slot, event.position)
			state[META_INDEX] = index
			state[META_FROM] = -1
			slot.accept_event()
			return true
		if state.get(META_DOWN) == null:
			return false
		var from: int = int(state.get(META_FROM, -1))
		state[META_DOWN] = null
		state[META_FROM] = -1
		if from >= 0:
			_drop(from, _global_at(slot, event.position), slots, handlers)
		slot.accept_event()
		return true

	var at: Vector2 = _global_at(slot, event.position)
	if event is InputEventScreenDrag or event is InputEventMouseMotion:
		if state.get(META_DOWN) == null:
			return false
		var down: Vector2 = state[META_DOWN]
		var from: int = int(state.get(META_FROM, -1))
		if from < 0:
			if down.distance_to(at) <= PointerLaw.DRAG_SLOP:
				return true
			from = int(state.get(META_INDEX, index))
			state[META_FROM] = from
			_call(handlers, "started", [from, down])
		_call(handlers, "moved", [at])
		slot.accept_event()
		return true

	return false


## True for a press this law would begin a drag from (a real left press or a
## real finger press). A grid that selects on press reads this, so selection
## and the drag begin from the SAME event instead of racing for it.
static func is_press(event: InputEvent) -> bool:
	if PointerLaw.is_ghost(event):
		return false
	if event is InputEventMouseButton:
		return event.button_index == MOUSE_BUTTON_LEFT and event.pressed
	if event is InputEventScreenTouch:
		return event.pressed
	return false


static func _drop(from: int, at: Vector2, slots: Array, handlers: Dictionary) -> void:
	var to: int = index_at(at, slots)
	_call(handlers, "dropped", [from, to if to != from else -1])


## The slot under a GLOBAL point, or -1. Global rects, because the release
## point comes from a finger that has no cursor to read.
static func index_at(at: Vector2, slots: Array) -> int:
	for i in range(slots.size()):
		var slot := _slot_at(slots, i)
		if slot != null and slot.get_global_rect().has_point(at):
			return i
	return -1


static func _slot_at(slots: Array, index: int) -> Control:
	if index < 0 or index >= slots.size():
		return null
	var slot = slots[index]
	if slot == null or not is_instance_valid(slot):
		return null
	return slot as Control


static func _global_at(slot: Control, local: Vector2) -> Vector2:
	return slot.get_global_transform() * local


static func _can_drag(handlers: Dictionary, index: int) -> bool:
	var cb: Callable = handlers.get("can_drag", Callable())
	return not cb.is_valid() or bool(cb.call(index))


static func _call(handlers: Dictionary, key: String, args: Array) -> void:
	var cb: Callable = handlers.get(key, Callable())
	if cb.is_valid():
		cb.callv(args)
