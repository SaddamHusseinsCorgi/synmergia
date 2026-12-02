extends SceneTree

## test_follow_status_ui - the HUD's "Following: X" strip shows and works.
##
## FollowManager is scene-placed in hud_layer.tscn as a bare Control with the
## script and NO children, yet it reads Panel/VBox/TargetLabel, DistanceLabel,
## StateLabel and CancelButton through @onready get_node_or_null. Every one
## was null, so follow_started raised on `target_label.text` before the strip
## was shown: the player never saw who they followed, had no Cancel button,
## and every follow start/state change raised. The strip now builds its own
## rows when the scene carries none. The strip has NO F-to-stop key: F is
## HudHotkeys' friends key, and a strip handler in _input consumed it while
## following. Stop Following is the button.
##
## Run: godot --headless --path . --script res://tests/test_follow_status_ui.gd

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("follow_status_ui: %d passed, %d failed" % [_pass, _fail])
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

func _press_f() -> void:
	var ev := InputEventKey.new()
	ev.keycode = KEY_F
	ev.physical_keycode = KEY_F
	ev.unicode = "f".unicode_at(0)
	ev.pressed = true
	root.push_input(ev)
	await process_frame
	var up := ev.duplicate()
	up.pressed = false
	root.push_input(up)
	await process_frame

func _run() -> void:
	var pm := root.get_node_or_null("PlayerManager")
	var fs := root.get_node_or_null("FollowService")
	_check(pm != null and fs != null, "PlayerManager and FollowService are live")
	if pm == null or fs == null:
		return
	var body := GDScript.new()
	body.source_code = "extends Node3D\nvar entity_id: String = \"follow_probe_me\"\n"
	body.reload()
	var me := Node3D.new()
	me.set_script(body)
	root.add_child(me)
	var prev_local = pm.get("local_player")
	pm.set("local_player", me)

	# Scene-placed exactly like hud_layer.tscn: the script, no children.
	var hud: Node = load("res://ui/hud/hud_layer.tscn").instantiate()
	var strip: Control = hud.get_node_or_null("FollowManager")
	_check(strip != null, "hud_layer.tscn places a FollowManager")
	if strip == null:
		hud.free()
		return
	hud.remove_child(strip)
	hud.free()
	root.add_child(strip)
	await _frames(2)

	# A real follow record, so a stop actually ends it.
	fs._active_follows["follow_probe_me"] = {"target_id": "follow_probe_them"}
	fs.follow_started.emit("follow_probe_me", "follow_probe_them")
	await process_frame
	_check(strip.visible, "follow_started shows the strip")
	var target_label: Label = strip.get("target_label")
	_check(target_label != null and target_label.text.contains("follow_probe_them"),
		"the strip names who is followed")
	var cancel: Button = strip.get("cancel_btn")
	_check(cancel != null and cancel.is_visible_in_tree(), "the strip offers a Cancel button")
	fs.follow_state_changed.emit("follow_probe_me", 0, 1)
	await process_frame
	var state_label: Label = strip.get("state_label")
	_check(state_label != null and state_label.text != "", "a state change updates the status row")

	# An "f" typed into a text field is text, not the stop key.
	var field := LineEdit.new()
	root.add_child(field)
	await process_frame
	field.grab_focus()
	await _press_f()
	_check(field.text == "f", "the keystroke reaches the text field (%s)" % field.text)
	_check(bool(strip.call("is_following")), "typing f does not stop the follow")

	# F with nothing focused is the friends key: the strip neither stops the
	# follow nor consumes the key, so HudHotkeys (unhandled phase) still sees it.
	field.queue_free()
	await process_frame
	root.gui_release_focus()
	var sink := GDScript.new()
	sink.source_code = "extends Node\nvar seen := 0\nfunc _unhandled_input(e: InputEvent) -> void:\n\tif e is InputEventKey and e.pressed and e.keycode == KEY_F:\n\t\tseen += 1\n"
	sink.reload()
	var probe := Node.new()
	probe.set_script(sink)
	root.add_child(probe)
	await process_frame
	await _press_f()
	_check(bool(strip.call("is_following")), "F while following does not stop the follow")
	_check(int(probe.get("seen")) == 1, "F while following still reaches the HUD hotkeys (%d)" % int(probe.get("seen")))
	probe.queue_free()

	# Stop Following is the way out.
	cancel.pressed.emit()
	await process_frame
	_check(not bool(strip.call("is_following")) and not strip.visible,
		"Stop Following ends the follow and hides the strip")

	fs._active_follows.erase("follow_probe_me")
	strip.queue_free()
	pm.set("local_player", prev_local)
	me.queue_free()
	await _frames(2)
