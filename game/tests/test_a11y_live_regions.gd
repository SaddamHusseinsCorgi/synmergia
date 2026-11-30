## test_a11y_live_regions - a name is not an announcement (#140).
##
## A11yService.snapshot() hands a screen reader a name it reads only when the
## user navigates to it. The surfaces that must speak on their own -- the toast
## stack and the combat log's newest line -- carry accessibility_live instead,
## and AgentDriver.observe() reports how many are live (summary.live) so a
## client can tell an announcing surface from a silent one.
##
## Run: cd game && godot --headless --path . --script res://tests/test_a11y_live_regions.gd
extends SceneTree

const UIStyles := preload("res://ui/components/ui_styles.gd")
const ToastPath := "res://ui/components/notification_toast.gd"
const CombatLogPath := "res://ui/components/combat_log.gd"
const DriverPath := "res://core/services/agent_driver.gd"

var _pass := 0
var _fail := 0


func _initialize() -> void:
	await process_frame
	await _run()
	print("a11y_live_regions: %d passed, %d failed" % [_pass, _fail])
	# A run that asserts nothing proves nothing: a compile failure must not
	# read as a green gate.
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


func _spawn(path: String) -> Node:
	var script = load(path)
	if script == null:
		return null
	var node = script.new()
	root.add_child(node)
	await process_frame
	await process_frame
	return node


func _live_of(ctrl: Control) -> int:
	if ctrl == null or "accessibility_live" not in ctrl:
		return -1
	return int(ctrl.get("accessibility_live"))


func _name_of(ctrl: Control) -> String:
	if ctrl == null or "accessibility_name" not in ctrl:
		return ""
	var v = ctrl.get("accessibility_name")
	return "" if v == null else String(v)


func _run() -> void:
	# --- the constants must agree with the engine's own enum -------------
	var probe_ctrl := Control.new()
	var hint := ""
	for p in probe_ctrl.get_property_list():
		if String(p.name) == "accessibility_live":
			hint = String(p.hint_string)
	probe_ctrl.free()
	_check(hint == "Off,Polite,Assertive", "the engine's live enum is Off,Polite,Assertive ('%s')" % hint)
	_check(UIStyles.LIVE_OFF == 0 and UIStyles.LIVE_POLITE == 1 and UIStyles.LIVE_ASSERTIVE == 2,
		"UIStyles names the engine's values (0/1/2)")

	var probe := PanelContainer.new()
	UIStyles.set_live_region(probe, UIStyles.LIVE_ASSERTIVE)
	_check(_live_of(probe) == UIStyles.LIVE_ASSERTIVE, "set_live_region writes accessibility_live")
	probe.free()

	# --- the toast surface speaks on its own -----------------------------
	var toast := await _spawn(ToastPath)
	_check(toast != null, "notification_toast.gd loads")
	var toast_panel: Control = null
	if toast != null:
		toast.show_toast("Wolf hits you for 12", toast.ToastType.WARNING)
		await process_frame
		if toast._active_toasts.size() > 0:
			toast_panel = toast._active_toasts.back()
		_check(toast_panel != null, "a warning toast builds a panel")
		_check(_live_of(toast_panel) == UIStyles.LIVE_ASSERTIVE,
			"a warning toast is an ASSERTIVE live region (damage interrupts)")
		_check(_name_of(toast_panel) == "Wolf hits you for 12",
			"the toast speaks its message (name = '%s')" % _name_of(toast_panel))

		toast.show_toast("You found a Rusty Blade", toast.ToastType.LOOT, "Loot")
		await process_frame
		var loot_panel: Control = null
		if toast._active_toasts.size() > 0:
			loot_panel = toast._active_toasts.back()
		_check(loot_panel != null and loot_panel != toast_panel, "a second toast builds its own panel")
		_check(_live_of(loot_panel) == UIStyles.LIVE_POLITE,
			"a loot toast is POLITE (it waits its turn)")
		_check(_name_of(loot_panel) == "Loot. You found a Rusty Blade",
			"a titled toast speaks 'title. message' (name = '%s')" % _name_of(loot_panel))

	# --- the combat log's newest line ------------------------------------
	var log := await _spawn(CombatLogPath)
	_check(log != null, "combat_log.gd loads")
	if log != null:
		log.add_message("Wolf hits you for 12", log.EntryType.DAMAGE)
		await process_frame
		_check(_live_of(log._rich_label) == UIStyles.LIVE_ASSERTIVE,
			"the combat log is an ASSERTIVE live region")
		_check(_name_of(log._rich_label) == "Wolf hits you for 12",
			"the log's live name is the newest line (name = '%s')" % _name_of(log._rich_label))
		log.add_message("You hit the Wolf for 7", log.EntryType.DAMAGE)
		await process_frame
		_check(_name_of(log._rich_label) == "You hit the Wolf for 7",
			"the live name follows the newest line, not the history")

	# --- the service's walk agrees, and a hidden region cannot speak ------
	var a11y := root.get_node_or_null("A11yService")
	_check(a11y != null and a11y.has_method("count_live"), "A11yService exposes count_live()")
	if a11y != null:
		var regions: Array = a11y.live_regions()
		var toast_counted := false
		for r in regions:
			if String(r.get("action", "")) == "Wolf hits you for 12":
				toast_counted = true
				_check(int(r.get("politeness", 0)) == UIStyles.LIVE_ASSERTIVE,
					"the toast region reports its politeness")
		_check(toast_counted, "the visible toast is counted as a live region (%d found)" % regions.size())
		_check(a11y.count_live() == regions.size(),
			"count_live() is the size of the walk (%d)" % regions.size())
		_check(log.is_visible_in_tree(), "the combat log boots visible (a HUD panel, not a debug drawer)")
		log.hide()
		await process_frame
		var log_counted := false
		for r in a11y.live_regions():
			if String(r.get("action", "")) == "You hit the Wolf for 7":
				log_counted = true
		_check(not log_counted, "a hidden region is not counted (it cannot speak)")
		log.show()
		await process_frame
		var re_counted := false
		for r in a11y.live_regions():
			if String(r.get("action", "")) == "You hit the Wolf for 7":
				re_counted = true
		_check(re_counted, "re-showing the log re-counts its region (visibility gates, not a boot flag)")

		# negative control: an unmarked control is not an announcement
		var plain := PanelContainer.new()
		plain.name = "PlainPanel"
		root.add_child(plain)
		await process_frame
		_check(a11y.count_live() == regions.size(), "an unmarked panel adds no live region")
		plain.queue_free()
		await process_frame

		# an announcement is not an action (no tab stop for a toast)
		var toast_as_action := false
		for e in a11y.snapshot():
			if String(e.get("action", "")) == "Wolf hits you for 12":
				toast_as_action = true
		_check(not toast_as_action, "a live region is not offered as an action")

	# --- the driver reports the real count -------------------------------
	var drv := root.get_node_or_null("AgentDriver")
	if drv == null:
		drv = await _spawn(DriverPath)
	_check(drv != null, "AgentDriver present")
	if drv != null and a11y != null:
		var obs: Dictionary = drv.observe()
		var summary: Dictionary = obs.get("summary", {})
		_check(int(summary.get("live", -1)) == int(a11y.count_live()),
			"observe().summary.live is the live count (%d)" % int(summary.get("live", -1)))

		# non-vacuity: the count is measured, not a constant
		var before: int = int(a11y.count_live())
		if toast_panel != null:
			toast_panel.set("accessibility_live", UIStyles.LIVE_OFF)
		await process_frame
		_check(a11y.count_live() == before - 1,
			"clearing a region drops the count (%d -> %d)" % [before, a11y.count_live()])
