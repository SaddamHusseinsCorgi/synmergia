extends SceneTree

## test_a11y_state_announce - the two silences #101 left open.
##
## 1. PAUSE. Escape freezes the world. Until now it froze it silently: the log
##    said "Game paused" and a screen-reader user heard nothing, with no way to
##    tell a paused game from a hung one. A11yService runs PROCESS_MODE_ALWAYS,
##    so the line is still spoken while the tree is paused -- that property is
##    asserted here too, because the fix is worthless without it.
##
## 2. WRITES. An agent (or a keyboard user) setting a field got `true` back and
##    no confirmation. A write nobody hears cannot be verified by the person who
##    asked for it, and a SECRET field must never speak its contents.
##
## The project boots its autoloads even under --script, so the LIVE service and
## the LIVE game manager are measured when they exist. A probe node of the same
## name is renamed by the engine and would measure a second, silent instance --
## which is exactly how this test first reported a false failure.
##
## Run: godot --headless --path . --script res://tests/test_a11y_state_announce.gd

const A11Y_PATH := "res://core/services/a11y_service.gd"
const GAME_MANAGER_PATH := "res://core/autoload/game_manager.gd"

var _pass := 0
var _fail := 0
var _svc: Node = null

func _initialize() -> void:
	await process_frame
	await _run()
	print("a11y_state_announce: %d passed, %d failed" % [_pass, _fail])
	if _pass == 0:
		print("FAIL: no assertions ran (script did not load or every check was skipped)")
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

## Speak everything queued, then read the last line. Polled, never a fixed
## wall: the announcer is throttled by accumulated process delta.
func _spoken() -> String:
	for i in range(240):
		await process_frame
		if _svc.pending_announcements() == 0:
			break
	return String(_svc.current_announcement())

func _run() -> void:
	var own_svc := false
	_svc = root.get_node_or_null("A11yService")
	if _svc == null:
		var svc_script = load(A11Y_PATH)
		_check(svc_script != null, "a11y_service.gd loads")
		if svc_script == null:
			return
		_svc = svc_script.new()
		_svc.name = "A11yService"
		root.add_child(_svc)
		own_svc = true
	_check(_svc != null and _svc.has_method("announce"), "an A11yService is live at /root/A11yService")
	await process_frame
	await process_frame

	# --- 0. The announcer must outlive a pause -----------------------------
	_check(_svc.process_mode == Node.PROCESS_MODE_ALWAYS,
		"A11yService processes while the tree is paused (or 'Paused' can never be spoken)")

	# --- 1. Pause and resume are spoken -----------------------------------
	var own_gm := false
	var gm = root.get_node_or_null("GameManager")
	if gm == null:
		var gm_script = load(GAME_MANAGER_PATH)
		_check(gm_script != null, "game_manager.gd loads")
		if gm_script != null:
			gm = gm_script.new()
			gm.name = "GameManager"
			root.add_child(gm)
			own_gm = true
			await process_frame
	if gm != null:
		gm.current_state = load(GAME_MANAGER_PATH).GameState.PLAYING

		gm.pause_game()
		var paused_line := await _spoken()
		_check(paused_line.findn("paused") >= 0,
			"pausing speaks 'Paused' (heard: '%s')" % paused_line)
		_check(bool(gm.is_paused), "the manager really paused (the announcement is not a false positive)")

		gm.resume_game()
		var resumed_line := await _spoken()
		_check(resumed_line.findn("resumed") >= 0,
			"resuming speaks 'Resumed' (heard: '%s')" % resumed_line)
		if own_gm:
			gm.queue_free()
			await process_frame

	# --- 2. A write is announced, with its label and value ----------------
	var field := LineEdit.new()
	field.name = "CharacterNameField"
	field.accessibility_name = "Character name"
	field.text = ""
	root.add_child(field)
	await process_frame

	var wrote: bool = _svc.set_control_value(_rel(field), "Aurelia")
	_check(wrote, "set_control_value writes the field")
	var line := await _spoken()
	_check(line.contains("Character name") and line.contains("Aurelia"),
		"the write is spoken as '<label>: <value>' (heard: '%s')" % line)

	# --- 3. A secret never speaks its contents ----------------------------
	var secret := LineEdit.new()
	secret.name = "PasswordField"
	secret.accessibility_name = "Password"
	secret.secret = true
	root.add_child(secret)
	await process_frame
	_svc.set_control_value(_rel(secret), "hunter2-do-not-say-this")
	var secret_line := await _spoken()
	_check(secret_line.findn("hunter2") == -1,
		"a secret field's contents never reach the announcement stream (heard: '%s')" % secret_line)
	_check(secret_line.contains("Password") and secret_line.contains("<set>"),
		"it still confirms the write happened (heard: '%s')" % secret_line)

	# --- 4. A numeric write is spoken as a number -------------------------
	var slider := HSlider.new()
	slider.name = "VolumeSlider"
	slider.accessibility_name = "Master volume"
	slider.min_value = 0.0
	slider.max_value = 1.0
	slider.step = 0.05
	root.add_child(slider)
	await process_frame
	_svc.set_control_value(_rel(slider), 0.5)
	var slider_line := await _spoken()
	_check(slider_line.contains("Master volume") and slider_line.contains("0.5"),
		"a slider write speaks its value (heard: '%s')" % slider_line)

	field.queue_free()
	secret.queue_free()
	slider.queue_free()
	if own_svc:
		_svc.queue_free()
	await process_frame

func _rel(ctrl: Control) -> String:
	return String(ctrl.get_path()).trim_prefix(String(root.get_path()) + "/")
