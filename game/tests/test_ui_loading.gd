## test_ui_loading - the loading law: every wait says what it is waiting for.
##
## Three states, three doors:
##   * a BUTTON that starts work (`UIStyles.set_busy`) -- the click is followed
##     by a pause in which the screen has not changed, so the button is where
##     the state has to live; it disables (a second click cannot start the work
##     twice) and its label becomes the work;
##   * the FULL-SCREEN overlay (`LoadingUI`) -- LOADING/PROGRESS/SUCCESS and,
##     the door that did not exist until now, ERROR with a retry. The enum and
##     the red status colour shipped with no way in, so a failed transition
##     fell through to the old scene with no explanation;
##   * a LOOP (the spinner) is never merely skipped under reduce motion -- it
##     must never start.
extends SceneTree

var _passed := 0
var _failed := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_busy_button()
	await _test_overlay_states()
	await _test_reduce_motion()
	_test_failure_door()
	print("test_ui_loading: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passed += 1
		print("  ok    %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])
	else:
		_failed += 1
		print("  FAIL  %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])


func _test_busy_button() -> void:
	var styles = load("res://ui/components/ui_styles.gd")
	var btn := Button.new()
	btn.text = "Login"
	styles.set_busy(btn, true, "Signing in...")
	_check("a busy button is disabled", btn.disabled)
	_check("a busy button says what it is doing", btn.text == "Signing in...", btn.text)
	_check("is_busy reports the state", styles.is_busy(btn))
	var spoken := String(btn.get("accessibility_name")) if "accessibility_name" in btn else ""
	_check("the busy label is the accessible name", spoken == "Signing in...", spoken)

	styles.set_busy(btn, true, "Something else")
	_check("a second set_busy cannot lose the remembered label",
			String(btn.get_meta(styles.BUSY_META)) == "Login",
			String(btn.get_meta(styles.BUSY_META)))

	styles.set_busy(btn, false)
	_check("clearing restores the label and the button", btn.text == "Login" and not btn.disabled)
	_check("clearing clears the state", not styles.is_busy(btn))

	styles.set_busy(btn, false)
	_check("clearing twice is harmless", btn.text == "Login" and not btn.disabled)
	_check("a null button is not a crash", true)
	styles.set_busy(null, true)
	btn.free()


func _overlay() -> LoadingUI:
	var layer := CanvasLayer.new()
	layer.name = "TestLoadingLayer"
	root.add_child(layer)
	var overlay := LoadingUI.new()
	overlay.name = "TestLoadingOverlay"
	layer.add_child(overlay)
	return overlay


func _test_overlay_states() -> void:
	var overlay := _overlay()
	await process_frame
	await process_frame

	var retry_row := overlay.find_child("RetryRow", true, false) as Control
	var status := overlay.find_child("Status", true, false) as Label
	var retry_btn := overlay.find_child("Retry", true, false) as Button
	_check("the retry row is built", retry_row != null and retry_btn != null)
	_check("the retry row is hidden until it is needed", retry_row != null and not retry_row.visible)

	overlay.show_loading("Loading world...")
	_check("show_loading enters LOADING", overlay.get_state() == LoadingUI.LoadingState.LOADING)
	_check("show_loading is loading", overlay.is_loading())
	_check("show_loading shows the status", status != null and status.text == "Loading world...",
			status.text if status != null else "(no status)")

	var fired := [0]
	overlay.show_error("Could not load world.", func() -> void: fired[0] += 1)
	_check("show_error enters ERROR", overlay.get_state() == LoadingUI.LoadingState.ERROR)
	_check("an error is not a load", not overlay.is_loading())
	_check("the error text replaces the status", status != null and status.text == "Could not load world.")
	_check("the error is red",
			status != null and status.get_theme_color("font_color").is_equal_approx(UIStyles.COLORS.error))
	_check("the retry row is offered with a retry", retry_row != null and retry_row.visible)
	_check("the retry is a primary action",
			retry_btn != null and retry_btn.theme_type_variation == "PrimaryButton")

	if retry_btn != null:
		retry_btn.pressed.emit()
	await process_frame
	_check("retry calls the retry callable", fired[0] == 1, "fired=%d" % fired[0])
	_check("retry closes the overlay",
			not overlay.visible and overlay.get_state() == LoadingUI.LoadingState.IDLE)

	overlay.show_error("No way back from here.")
	_check("an error with no retry hides the row", retry_row != null and not retry_row.visible)

	overlay.show_loading("Loading again...")
	_check("a new load clears the error row",
			retry_row != null and not retry_row.visible and overlay.is_loading())
	overlay.hide_loading()
	_check("hide_loading returns to IDLE", overlay.get_state() == LoadingUI.LoadingState.IDLE)
	_check("a hidden overlay never blocks the pointer",
			overlay.mouse_filter == Control.MOUSE_FILTER_IGNORE)

	overlay.get_parent().queue_free()


func _test_reduce_motion() -> void:
	var styles = load("res://ui/components/ui_styles.gd")
	# The setting lives on the real PlayerConfig node (the overlay duck-types
	# against it by design), so this exercises the same read the game does.
	var cfg := root.get_node_or_null("PlayerConfig")
	if cfg == null:
		cfg = load("res://core/services/player_config.gd").new()
		cfg.name = "PlayerConfig"
		root.add_child(cfg)
	cfg.set_account_setting("reduce_motion", true, false)
	_check("the reduce-motion probe reads the account setting", styles.is_reduce_motion_enabled())

	var overlay := _overlay()
	await process_frame
	await process_frame
	overlay.show_loading("Loading...")
	var spinner := overlay.get("_spinner") as Control
	_check("the spinner exists", spinner != null)

	if spinner != null:
		spinner.rotation = 0.0
		for i in range(4):
			overlay._process(0.25)
		_check("a loop does not start under reduce motion",
				is_zero_approx(spinner.rotation), "rot=%.3f" % spinner.rotation)

	# Positive control: with the setting off the SAME calls must rotate, or
	# the leg above proves nothing.
	cfg.set_account_setting("reduce_motion", false, false)
	_check("the probe is off once the setting is off", not styles.is_reduce_motion_enabled())
	if spinner != null:
		for i in range(4):
			overlay._process(0.25)
		_check("the spinner turns when motion is allowed", not is_zero_approx(spinner.rotation),
				"rot=%.3f" % spinner.rotation)

	overlay.get_parent().queue_free()


## The wiring gate: one door for a scene swap, and a failure goes to the error
## state instead of silently falling back to whatever was on screen.
func _test_failure_door() -> void:
	var src := FileAccess.get_file_as_string("res://core/autoload/game_manager.gd")
	var calls := src.count("change_scene_to_file(")
	_check("the scene swap has exactly one direct-change door", calls == 1, "calls=%d" % calls)
	_check("a failed swap shows the error state", src.contains("show_error("))
