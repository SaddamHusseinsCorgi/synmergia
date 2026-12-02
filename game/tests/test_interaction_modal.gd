## test_interaction_modal - the modal law on the canonical in-canvas modal.
##
## InteractionModal replaced the native AcceptDialog/ConfirmationDialog after
## round 9 (their close buttons never receive touches in the embedded web
## canvas, so the Add Friend dialog was unclosable). Touch was fixed; the
## keyboard and the reader were not:
##   * the X was FOCUS_NONE -- the only way out of the dialog could not be
##     reached by Tab at all;
##   * the buttons had no accessible names (a reader says "ex" for "X");
##   * the input field's only label was its placeholder, which vanishes on the
##     first keystroke;
##   * nothing was announced on open -- a modal is put over whatever the user
##     was reading, so it is never navigated to and never read;
##   * focus was not taken on open nor given back on close.
extends SceneTree

var _passed := 0
var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await _test_modal_law()
	print("test_interaction_modal: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passed += 1
		print("  ok    %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])
	else:
		_failed += 1
		print("  FAIL  %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])


func _named(control: Control) -> String:
	if "accessibility_name" in control:
		return String(control.get("accessibility_name"))
	return ""


func _test_modal_law() -> void:
	var lib = load("res://ui/components/interaction_modal.gd")

	var host := Control.new()
	host.name = "ModalHost"
	host.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(host)

	# An opener to prove focus comes back.
	var opener := Button.new()
	opener.name = "Opener"
	opener.text = "Remove"
	host.add_child(opener)
	await process_frame
	opener.grab_focus()
	await process_frame
	_check("the opener holds focus before the modal", root.gui_get_focus_owner() == opener)

	var got := [""]
	var modal = lib.show_modal(host, "Remove Friend", "Remove Bob from your friends?",
			"Remove", true, func(text: String) -> void: got[0] = text)
	await process_frame
	await process_frame

	_check("the modal is in the tree", modal != null and modal.is_inside_tree())

	var x_btn := _find_button(modal, "X")
	var cancel := _find_button(modal, "Cancel")
	var ok := _find_button(modal, "Remove")
	_check("the dialog has its three buttons", x_btn != null and cancel != null and ok != null)

	if x_btn != null:
		_check("the close X is reachable by keyboard",
				x_btn.focus_mode != Control.FOCUS_NONE)
		_check("the close X is not read as a letter",
				_named(x_btn) == "Close dialog", _named(x_btn))
	if cancel != null:
		_check("Cancel carries its name", _named(cancel) == "Cancel", _named(cancel))
	if ok != null:
		_check("the primary action carries the verb it performs",
				_named(ok) == "Remove", _named(ok))

	var field: LineEdit = modal.get("_input_field")
	_check("the input field exists", field != null)
	if field != null:
		_check("the input field is labelled, not just placeheld",
				_named(field) == "Player name", _named(field))
		_check("focus lands in the field", root.gui_get_focus_owner() == field)

	# Confirm: the callable gets the trimmed text, the modal closes, and
	# focus goes back to the opener.
	if field != null:
		field.text = "  Bob  "
	var closed := [false]
	modal.closed.connect(func() -> void: closed[0] = true)
	if ok != null:
		ok.pressed.emit()
	await process_frame
	await process_frame
	_check("confirm trims and passes the text", got[0] == "Bob", "'%s'" % got[0])
	_check("confirm closes the modal", closed[0] and not is_instance_valid(modal))
	_check("focus goes back to the opener", root.gui_get_focus_owner() == opener)

	# Cancel path: no confirm callable fires.
	got[0] = "untouched"
	var modal2 = lib.show_modal(host, "Delete", "Delete this item?", "Delete", false)
	await process_frame
	await process_frame
	var ok2 := _find_button(modal2, "Delete")
	_check("focus lands on the primary action when there is no field",
			ok2 != null and root.gui_get_focus_owner() == ok2)
	var cancel2 := _find_button(modal2, "Cancel")
	if cancel2 != null:
		cancel2.pressed.emit()
	await process_frame
	_check("cancel does not confirm", got[0] == "untouched", got[0])
	_check("cancel frees the modal", not is_instance_valid(modal2))

	host.queue_free()


func _find_button(node: Node, text: String) -> Button:
	for child in node.get_children():
		if child is Button and (child as Button).text == text:
			return child
		var found := _find_button(child, text)
		if found != null:
			return found
	return null
