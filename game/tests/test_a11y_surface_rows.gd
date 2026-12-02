## test_a11y_surface_rows - the whole surface, not just the focusables (#175).
##
## A11yService.snapshot() is the TAB ORDER: only what a user can act on. A
## screen reader reads more than that -- static labels, a health bar, a toast
## that speaks on its own -- so surface_rows() walks the same tree and keeps
## those too, as gamestruct SPEC N32 rows. AgentDriver.observe() serves them as
## `rows` beside the unchanged `actions`.
##
## Run: cd game && godot --headless --path . --script res://tests/test_a11y_surface_rows.gd
extends SceneTree

const UIStyles := preload("res://ui/components/ui_styles.gd")
const DriverPath := "res://core/services/agent_driver.gd"

var _pass := 0
var _fail := 0


func _initialize() -> void:
	await process_frame
	await _run()
	print("a11y_surface_rows: %d passed, %d failed" % [_pass, _fail])
	# A run that asserts nothing proves nothing.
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


func _by_id(list: Array) -> Dictionary:
	var out := {}
	for e in list:
		out[String(e.get("id", ""))] = e
	return out


func _run() -> void:
	var a11y := root.get_node_or_null("A11yService")
	_check(a11y != null and a11y.has_method("surface_rows"), "A11yService exposes surface_rows()")
	if a11y == null:
		return

	# --- a small surface: one of each kind of thing a screen reader reads ---
	var panel := VBoxContainer.new()
	panel.name = "SurfaceProbe"
	root.add_child(panel)
	var start := Button.new()
	start.name = "StartButton"
	start.text = "Start"
	panel.add_child(start)
	var field := LineEdit.new()
	field.name = "NameField"
	field.placeholder_text = "Character name"
	panel.add_child(field)
	var hp_text := Label.new()
	hp_text.name = "HealthText"
	hp_text.text = "Health 40 of 100"
	panel.add_child(hp_text)
	var bar := ProgressBar.new()
	bar.name = "HealthBar"
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.value = 40.0
	panel.add_child(bar)
	var shout := Label.new()
	shout.name = "CombatLine"
	shout.text = "full history that must not be read"
	shout.set("accessibility_name", "Wolf hits you for 12")
	UIStyles.set_live_region(shout, UIStyles.LIVE_ASSERTIVE)
	panel.add_child(shout)
	var empty := Label.new()
	empty.name = "Spacer"
	panel.add_child(empty)
	var hidden := Label.new()
	hidden.name = "HiddenHint"
	hidden.text = "You cannot see me"
	hidden.visible = false
	panel.add_child(hidden)
	var rich := RichTextLabel.new()
	rich.name = "Lore"
	rich.bbcode_enabled = true
	rich.text = "[b]The Spire[/b] stands"
	panel.add_child(rich)
	await process_frame

	var base := "ui:SurfaceProbe/"
	var snap: Dictionary = _by_id(a11y.snapshot())
	var rows_list: Array = a11y.surface_rows()
	var rows: Dictionary = _by_id(rows_list)

	# --- the tab order is untouched -----------------------------------------
	_check(snap.has(base + "StartButton") and snap.has(base + "NameField"),
		"snapshot() still lists the operable controls")
	_check(not snap.has(base + "HealthText") and not snap.has(base + "HealthBar")
		and not snap.has(base + "CombatLine") and not snap.has(base + "Lore"),
		"snapshot() still keeps static controls out of the tab order")

	# --- the surface keeps every focusable, verbatim handles ----------------
	var missing: Array = []
	for id in snap.keys():
		if String(id).begins_with("ui:") and not rows.has(id):
			missing.append(id)
	_check(missing.is_empty(), "every ui: snapshot handle is a surface row (missing %s)" % [missing])
	_check(rows_list.size() == rows.size(), "no handle is listed twice (%d rows)" % rows_list.size())

	var start_row: Dictionary = rows.get(base + "StartButton", {})
	_check(start_row.get("kind", "") == "button" and start_row.get("name", "") == "Start"
		and start_row.get("actions", []) == ["activate"] and not start_row.has("role"),
		"a button row carries its kind, its name and the activate verb (%s)" % [start_row])
	var field_row: Dictionary = rows.get(base + "NameField", {})
	_check(field_row.get("actions", []) == ["set_value"] and field_row.get("name", "") == "Character name",
		"a text field row advertises set_value, the verb the door writes with (%s)" % [field_row])

	# --- and the static surface a screen reader reads -----------------------
	var hp_row: Dictionary = rows.get(base + "HealthText", {})
	_check(hp_row.get("role", "") == "text" and hp_row.get("name", "") == "Health 40 of 100"
		and hp_row.get("actions", null) == [],
		"a label is a text row with no verbs (%s)" % [hp_row])
	var bar_row: Dictionary = rows.get(base + "HealthBar", {})
	_check(bar_row.get("role", "") == "progressbar" and float(bar_row.get("value", -1)) == 40.0
		and float(bar_row.get("min", -1)) == 0.0 and float(bar_row.get("max", -1)) == 100.0
		and bar_row.get("actions", null) == [],
		"a progress bar is a progressbar row with value/min/max (%s)" % [bar_row])
	var shout_row: Dictionary = rows.get(base + "CombatLine", {})
	_check(shout_row.get("role", "") == "alert" and bool(shout_row.get("live", false))
		and shout_row.get("name", "") == "Wolf hits you for 12",
		"an assertive live region is a live alert row named by its newest line (%s)" % [shout_row])
	var lore_row: Dictionary = rows.get(base + "Lore", {})
	_check(lore_row.get("role", "") == "text" and lore_row.get("name", "") == "The Spire stands",
		"a rich label speaks its parsed text, never its markup (%s)" % [lore_row])
	_check(not rows.has(base + "Spacer"), "an empty label is decoration, not a row")
	_check(not rows.has(base + "HiddenHint"), "a hidden label is not on the surface")
	_check(not rows.has("ui:SurfaceProbe"), "a bare container gets no row (the fold mints it from paths)")

	# --- tree order: the fold relies on it for sibling order ---------------
	var order: Array = []
	for r in rows_list:
		if String(r.get("id", "")).begins_with(base):
			order.append(String(r["id"]).trim_prefix(base))
	_check(order == ["StartButton", "NameField", "HealthText", "HealthBar", "CombatLine", "Lore"],
		"rows follow the tree order (%s)" % [order])

	# --- non-vacuity: the walk is live, not a cache ------------------------
	hp_text.hide()
	await process_frame
	_check(not _by_id(a11y.surface_rows()).has(base + "HealthText"), "hiding a label drops its row")
	hp_text.show()
	await process_frame

	# --- the driver serves rows beside the unchanged actions ---------------
	var drv := root.get_node_or_null("AgentDriver")
	if drv == null:
		var script = load(DriverPath)
		drv = script.new()
		root.add_child(drv)
		await process_frame
	_check(drv != null, "AgentDriver present")
	if drv == null:
		return
	var obs: Dictionary = drv.observe()
	_check(obs.has("rows") and obs["rows"] is Array, "observe() carries rows")
	var obs_rows: Dictionary = _by_id(obs.get("rows", []))
	var obs_actions: Dictionary = _by_id(obs.get("actions", []))
	_check(obs_rows.has(base + "HealthText") and not obs_actions.has(base + "HealthText"),
		"a label reaches observe().rows but not observe().actions")
	_check(obs_rows.has(base + "StartButton") and obs_actions.has(base + "StartButton"),
		"a button is in both")
	var obs_missing: Array = []
	for id in obs_actions.keys():
		if not obs_rows.has(id):
			obs_missing.append(id)
	_check(obs_missing.is_empty(), "every observe() action handle is also a row (missing %s)" % [obs_missing])
	# The rows survive the JSON wire unchanged (the door serializes observe()).
	var wire = JSON.parse_string(JSON.stringify(obs.get("rows", [])))
	_check(wire is Array and (wire as Array).size() == (obs.get("rows", []) as Array).size(),
		"rows round-trip through JSON")
	# One line a host can lift for an offline fold check (buildSurface).
	var probe_rows: Array = []
	for r in obs.get("rows", []):
		if String(r.get("id", "")).begins_with(base):
			probe_rows.append(r)
	print("[SURFACE_ROWS] ", JSON.stringify(probe_rows))

	panel.queue_free()
	await process_frame
