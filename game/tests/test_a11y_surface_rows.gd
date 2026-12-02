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


func _label(parent: Node, node_name: String, text: String) -> Label:
	var l := Label.new()
	if node_name != "":
		l.name = node_name
	l.text = text
	parent.add_child(l)
	return l


func _ids_with_prefix(list: Array, prefix: String) -> Array:
	var out: Array = []
	for r in list:
		var id := String(r.get("id", ""))
		if id.begins_with(prefix):
			out.append(id.trim_prefix(prefix))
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
	_label(panel, "HealthText", "Health 40 of 100")
	var bar := ProgressBar.new()
	bar.name = "HealthBar"
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.value = 40.0
	panel.add_child(bar)
	var mana := ProgressBar.new()
	mana.name = "ManaBar"
	mana.value = 25.0
	mana.set("accessibility_name", "Mana")
	panel.add_child(mana)
	var shout := Label.new()
	shout.name = "CombatLine"
	shout.text = "full history that must not be read"
	shout.set("accessibility_name", "Wolf hits you for 12")
	UIStyles.set_live_region(shout, UIStyles.LIVE_ASSERTIVE)
	panel.add_child(shout)
	_label(panel, "Spacer", "")
	var hidden := _label(panel, "HiddenHint", "You cannot see me")
	hidden.visible = false
	var rich := RichTextLabel.new()
	rich.name = "Lore"
	rich.bbcode_enabled = true
	rich.text = "[b]The Spire[/b] stands"
	panel.add_child(rich)
	# An action-bar slot: an ANNOTATED PanelContainer (action_bar.gd's shape).
	var slot := PanelContainer.new()
	slot.name = "Slot1"
	slot.set("accessibility_name", "Slot 1: Fireball")
	panel.add_child(slot)
	# Value controls.
	var vol := HSlider.new()
	vol.name = "Volume"
	vol.set("accessibility_name", "Volume")
	panel.add_child(vol)
	var qty := SpinBox.new()
	qty.name = "Quantity"
	qty.set("accessibility_name", "Quantity")
	panel.add_child(qty)
	# Choices inside one control.
	var classes := ItemList.new()
	classes.name = "Classes"
	classes.add_item("Warrior")
	classes.add_item("Mage")
	panel.add_child(classes)
	var picker := OptionButton.new()
	picker.name = "Region"
	# Annotated: an unannotated OptionButton names itself by its selected item,
	# which then duplicates that item's own row (gamestruct's audit flags it).
	picker.set("accessibility_name", "Region")
	picker.add_item("North")
	picker.add_item("South")
	panel.add_child(picker)
	var tabs := TabBar.new()
	tabs.name = "Tabs"
	tabs.add_tab("Bag")
	tabs.add_tab("Gear")
	tabs.current_tab = 1
	panel.add_child(tabs)
	# Noise: text an ancestor already speaks, an auto-named label, a history.
	var buy := Button.new()
	buy.name = "BuyButton"
	buy.set("accessibility_name", "Buy sword")
	panel.add_child(buy)
	_label(buy, "BuyText", "Buy sword")
	_label(buy, "PriceText", "100 gold")
	var toast := PanelContainer.new()
	toast.name = "Toast"
	toast.set("accessibility_name", "Loot. You found a Rusty Blade")
	UIStyles.set_live_region(toast, UIStyles.LIVE_POLITE)
	panel.add_child(toast)
	var toast_box := VBoxContainer.new()
	toast_box.name = "Box"
	toast.add_child(toast_box)
	_label(toast_box, "Title", "Loot")
	_label(toast_box, "Message", "You found a Rusty Blade")
	var anon := _label(panel, "", "Generated at runtime")
	var history := _label(panel, "ChatHistory", "x".repeat(1000))
	# A live actionable keeps its role.
	var ready_btn := Button.new()
	ready_btn.name = "ReadyButton"
	ready_btn.text = "Ready"
	UIStyles.set_live_region(ready_btn, UIStyles.LIVE_POLITE)
	panel.add_child(ready_btn)
	# A live display bar (a cast bar that announces itself).
	var cast := ProgressBar.new()
	cast.name = "CastBar"
	cast.value = 60.0
	UIStyles.set_live_region(cast, UIStyles.LIVE_POLITE)
	panel.add_child(cast)
	# Short text inside a longer name is its own information: a keybind, a
	# stack count, a slot number (action_bar.gd's shape).
	var fire := Button.new()
	fire.name = "FireSlot"
	fire.set("accessibility_name", "Cast Fireball")
	panel.add_child(fire)
	_label(fire, "Key", "E")
	_label(fire, "Spell", "fireball")
	var potion := Button.new()
	potion.name = "PotionSlot"
	potion.set("accessibility_name", "Use Healing Potion x12")
	panel.add_child(potion)
	_label(potion, "Key", "2")
	_label(potion, "Count", "1")
	_label(potion, "Stack", "12")
	var empty_slot := Button.new()
	empty_slot.name = "Slot10"
	empty_slot.set("accessibility_name", "Empty skill slot 10")
	panel.add_child(empty_slot)
	_label(empty_slot, "KeyA", "1")
	_label(empty_slot, "KeyB", "0")
	_label(empty_slot, "Num", "10")
	# Typographic punctuation splits words like its ASCII form (the escapes
	# keep this file ASCII): U+2019 is an apostrophe, U+00C9/U+00E9 are
	# letters.
	var rank := Button.new()
	rank.name = "RankSlot"
	rank.set("accessibility_name", "Cast Fireball\u2019s rank")
	panel.add_child(rank)
	_label(rank, "Spell", "Fireball")
	var cafe := Button.new()
	cafe.name = "CafeLink"
	cafe.set("accessibility_name", "Visit the CAF\u00c9 now")
	panel.add_child(cafe)
	_label(cafe, "Place", "Caf\u00e9")
	# A chat history: a RichTextLabel 100 lines long, newest at the bottom
	# (chat_ui.gd's shape).
	var chat := RichTextLabel.new()
	chat.name = "ChatLog"
	chat.bbcode_enabled = true
	chat.append_text("[b][System]:[/b] Chat loaded, the oldest line\n")
	for i in range(1, 99):
		chat.append_text("[b]Ana:[/b] message number %d about the northern caravan\n" % i)
	chat.append_text("[b]Bo:[/b] the newest line, meet at the gate\n")
	panel.add_child(chat)
	# A DialogUI-like structure: named panel -> UNNAMED runtime container ->
	# named labels and a button (dialog_ui.gd builds its body this way).
	var dialog := PanelContainer.new()
	dialog.name = "DialogProbe"
	root.add_child(dialog)
	var dialog_box := VBoxContainer.new()
	dialog.add_child(dialog_box)
	_label(dialog_box, "SpeakerName", "Elder Maren")
	var dialog_text := RichTextLabel.new()
	dialog_text.name = "DialogText"
	dialog_text.text = "The road north is closed until the bridge is mended."
	dialog_box.add_child(dialog_text)
	var cont := Button.new()
	cont.name = "ContinueButton"
	cont.text = "Continue"
	dialog_box.add_child(cont)
	# Layers the surface must never read.
	var boot := CanvasLayer.new()
	boot.name = "BootLoadingLayer"
	root.add_child(boot)
	_label(boot, "LoadingText", "Loading the world")
	var proxies := CanvasLayer.new()
	proxies.name = a11y.WORLD_PROXY_LAYER
	root.add_child(proxies)
	_label(proxies, "ProxyText", "Proxy speech")
	await process_frame

	var base := "ui:SurfaceProbe/"
	var snap: Dictionary = _by_id(a11y.snapshot())
	var rows_list: Array = a11y.surface_rows()
	var rows: Dictionary = _by_id(rows_list)

	# --- the tab order is untouched -----------------------------------------
	_check(snap.has(base + "StartButton") and snap.has(base + "NameField") and snap.has(base + "Slot1"),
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
	var roleless: Array = []
	for r in rows_list:
		if String(r.get("role", "")) == "":
			roleless.append(r.get("id", ""))
	_check(roleless.is_empty(), "every row carries an explicit role (missing on %s)" % [roleless])

	var start_row: Dictionary = rows.get(base + "StartButton", {})
	_check(start_row.get("role", "") == "button" and start_row.get("name", "") == "Start"
		and start_row.get("actions", []) == ["activate"],
		"a button row is a button with the activate verb (%s)" % [start_row])
	var field_row: Dictionary = rows.get(base + "NameField", {})
	_check(field_row.get("role", "") == "textbox" and field_row.get("actions", []) == ["set_value"]
		and field_row.get("name", "") == "Character name",
		"a text field is a textbox that advertises set_value (%s)" % [field_row])
	var slot_row: Dictionary = rows.get(base + "Slot1", {})
	_check(slot_row.get("kind", "") == "panelcontainer" and slot_row.get("role", "") == "button"
		and slot_row.get("actions", []) == ["activate"] and slot_row.get("name", "") == "Slot 1: Fireball",
		"an annotated PanelContainer slot is a button, not a group (%s)" % [slot_row])
	var vol_row: Dictionary = rows.get(base + "Volume", {})
	_check(vol_row.get("role", "") == "slider" and vol_row.get("actions", []) == ["set_value"]
		and vol_row.has("min") and vol_row.has("max"),
		"a slider is a slider with set_value and its bounds (%s)" % [vol_row])
	var qty_row: Dictionary = rows.get(base + "Quantity", {})
	_check(qty_row.get("role", "") == "slider" and qty_row.get("actions", []) == ["set_value"],
		"an annotated spin box is a settable slider row (%s)" % [qty_row])
	var ready_row: Dictionary = rows.get(base + "ReadyButton", {})
	_check(ready_row.get("role", "") == "button" and not ready_row.has("live")
		and int(ready_row.get("meta", {}).get("live", 0)) == UIStyles.LIVE_POLITE,
		"a live button stays a button; its politeness rides in meta.live (%s)" % [ready_row])

	# --- choices inside one control nest under it ---------------------------
	var cls0: Dictionary = rows.get(base + "Classes#row:0", {})
	_check(cls0.get("role", "") == "listitem" and cls0.get("parent", "") == base + "Classes"
		and cls0.get("name", "") == "Warrior" and cls0.get("actions", []) == ["activate"],
		"an ItemList row is a listitem parented to its list (%s)" % [cls0])
	_check(String(rows.get(base + "Classes", {}).get("role", "")) == "list", "the ItemList itself is a list")
	var opt1: Dictionary = rows.get(base + "Region#row:1", {})
	_check(opt1.get("role", "") == "option" and opt1.get("parent", "") == base + "Region",
		"an OptionButton item is an option parented to its picker (%s)" % [opt1])
	_check(String(rows.get(base + "Region", {}).get("value", "")) == "North",
		"an OptionButton's value is its selected item, not button_pressed (%s)" % [rows.get(base + "Region", {})])
	_check(String(rows.get(base + "Region", {}).get("role", "")) == "combobox", "the OptionButton is a combobox")
	var tab0: Dictionary = rows.get(base + "Tabs#row:0", {})
	var tab1: Dictionary = rows.get(base + "Tabs#row:1", {})
	_check(tab1.get("role", "") == "tab" and tab1.get("parent", "") == base + "Tabs"
		and bool(tab1.get("selected", false)) and not bool(tab0.get("selected", true)),
		"a TabBar tab is a tab parented to its bar, selection kept (%s)" % [tab1])

	# --- the static surface a screen reader reads ---------------------------
	var hp_row: Dictionary = rows.get(base + "HealthText", {})
	_check(hp_row.get("role", "") == "text" and hp_row.get("name", "") == "Health 40 of 100"
		and hp_row.get("actions", null) == [],
		"a label is a text row with no verbs (%s)" % [hp_row])
	var bar_row: Dictionary = rows.get(base + "HealthBar", {})
	_check(bar_row.get("role", "") == "progressbar" and float(bar_row.get("value", -1)) == 40.0
		and float(bar_row.get("min", -1)) == 0.0 and float(bar_row.get("max", -1)) == 100.0
		and bar_row.get("actions", null) == [],
		"a progress bar is a progressbar row with value/min/max (%s)" % [bar_row])
	_check(bar_row.get("name", "?") == "",
		"an unannotated bar stays unnamed, never its node name (name = '%s')" % bar_row.get("name", "?"))
	var mana_row: Dictionary = rows.get(base + "ManaBar", {})
	_check(snap.has(base + "ManaBar") and mana_row.get("role", "") == "progressbar"
		and mana_row.get("name", "") == "Mana" and mana_row.get("actions", null) == [],
		"an annotated bar is a named display bar, never a set_value target (%s)" % [mana_row])
	var shout_row: Dictionary = rows.get(base + "CombatLine", {})
	_check(shout_row.get("role", "") == "alert" and bool(shout_row.get("live", false))
		and shout_row.get("name", "") == "Wolf hits you for 12",
		"an assertive live region is a live alert row named by its newest line (%s)" % [shout_row])
	var toast_row: Dictionary = rows.get(base + "Toast", {})
	_check(toast_row.get("role", "") == "status" and bool(toast_row.get("live", false)),
		"a polite live panel is a live status row (%s)" % [toast_row])
	var lore_row: Dictionary = rows.get(base + "Lore", {})
	_check(lore_row.get("role", "") == "text" and lore_row.get("name", "") == "The Spire stands",
		"a rich label speaks its parsed text, never its markup (%s)" % [lore_row])
	_check(not rows.has(base + "Spacer"), "an empty label is decoration, not a row")
	_check(not rows.has(base + "HiddenHint"), "a hidden label is not on the surface")
	_check(not rows.has("ui:SurfaceProbe"), "a bare container gets no row (the fold mints it from paths)")

	# --- noise is skipped, real content is not ------------------------------
	_check(not rows.has(base + "BuyButton/BuyText"), "a label repeating its button's name is not read twice")
	_check(rows.has(base + "BuyButton/PriceText"), "a label inside a button that says something new is kept")
	_check(not rows.has(base + "Toast/Box/Title") and not rows.has(base + "Toast/Box/Message"),
		"a toast's title and message are not read again under their live panel")
	var anon_id := "ui:" + String(root.get_path_to(anon))
	var anon_row: Dictionary = rows.get(anon_id, {})
	_check(String(anon.name).begins_with("@") and anon_row.get("name", "") == "Generated at runtime"
		and bool(anon_row.get("meta", {}).get("unstableHandle", false)),
		"an auto-named label (%s) is KEPT, marked meta.unstableHandle (%s)" % [anon_id, anon_row])
	_check(not hp_row.has("meta"), "a stably named row carries no unstableHandle mark")
	_check(not hp_row.has("description") and not hp_row.has("disabled") and not hp_row.has("focused")
		and not bar_row.has("disabled") and not bar_row.has("focused"),
		"a static row leaves off the N32 defaults (description, disabled, focused) (%s)" % [hp_row])
	_check(start_row.has("disabled") and start_row.has("focused") and start_row.has("description"),
		"an actionable row keeps disabled, focused and description (%s)" % [start_row])

	# --- short text inside a longer name is not a repeat --------------------
	_check(rows.has(base + "FireSlot/Key"), "a keybind 'E' under 'Cast Fireball' is kept")
	_check(not rows.has(base + "FireSlot/Spell"), "a whole word 'fireball' under 'Cast Fireball' is skipped")
	_check(rows.has(base + "PotionSlot/Key") and rows.has(base + "PotionSlot/Count")
		and rows.has(base + "PotionSlot/Stack"),
		"'2', '1' and '12' under 'Use Healing Potion x12' are kept")
	_check(rows.has(base + "Slot10/KeyA") and rows.has(base + "Slot10/KeyB") and rows.has(base + "Slot10/Num"),
		"keybinds '1'/'0' and the number '10' under 'Empty skill slot 10' are kept")
	_check(not rows.has(base + "RankSlot/Spell"),
		"'Fireball' under 'Cast Fireball\u2019s rank' is skipped (a curly apostrophe splits words)")
	_check(not rows.has(base + "CafeLink/Place"),
		"'Caf\u00e9' under 'Visit the CAF\u00c9 now' is skipped (an accented letter is a letter)")
	_check(a11y._words("Wolf\u2014Bear\u2026 \u201cRun\u201d\u00a0now") == ["wolf", "bear", "run", "now"],
		"dashes, ellipses, curly quotes and a no-break space are separators (%s)"
		% [a11y._words("Wolf\u2014Bear\u2026 \u201cRun\u201d\u00a0now")])
	_check(not a11y._has_letter("\u2014\u2026\u2019\u00a0"), "typographic punctuation is not a letter")
	var cast_row: Dictionary = rows.get(base + "CastBar", {})
	_check(cast_row.get("role", "") == "progressbar" and not cast_row.has("live")
		and int(cast_row.get("meta", {}).get("live", 0)) == UIStyles.LIVE_POLITE,
		"a live bar stays a progressbar; its politeness rides in meta.live (%s)" % [cast_row])

	# --- DialogUI-like: named labels under an unnamed runtime container -----
	var dbase := "ui:" + String(root.get_path_to(dialog_box)) + "/"
	_check(dbase.contains("/@"), "the dialog body sits under an auto-named container (%s)" % dbase)
	var speaker_row: Dictionary = rows.get(dbase + "SpeakerName", {})
	var dtext_row: Dictionary = rows.get(dbase + "DialogText", {})
	_check(speaker_row.get("role", "") == "text" and speaker_row.get("name", "") == "Elder Maren",
		"the dialog speaker is read (%s)" % [speaker_row])
	_check(dtext_row.get("role", "") == "text"
		and dtext_row.get("name", "") == "The road north is closed until the bridge is mended.",
		"the dialog text is read (%s)" % [dtext_row])
	_check(bool(speaker_row.get("meta", {}).get("unstableHandle", false))
		and bool(rows.get(dbase + "ContinueButton", {}).get("meta", {}).get("unstableHandle", false)),
		"rows under the unnamed container are marked unstableHandle")
	_check(rows.get(dbase + "ContinueButton", {}).get("role", "") == "button", "the Continue button is still there")
	var hist_row: Dictionary = rows.get(base + "ChatHistory", {})
	_check(String(hist_row.get("name", "")).length() == a11y.SURFACE_NAME_CAP
		and String(hist_row.get("name", "")).ends_with("..."),
		"a long text is capped at %d chars (%d)" % [a11y.SURFACE_NAME_CAP, String(hist_row.get("name", "")).length()])
	_check(String(hist_row.get("name", "")).begins_with("xxx"), "a single-line label keeps its head")
	var chat_name := String(rows.get(base + "ChatLog", {}).get("name", ""))
	_check(chat_name.ends_with("the newest line, meet at the gate") and not chat_name.contains("oldest"),
		"a long rich text keeps its tail: the newest line survives, the oldest does not (%s)" % chat_name.right(60))
	_check(chat_name.length() <= a11y.SURFACE_NAME_CAP and chat_name.begins_with("...Ana: message number"),
		"the tail is capped and starts at a line boundary (%d: %s)" % [chat_name.length(), chat_name.left(40)])
	_check(not rows.has("ui:BootLoadingLayer/LoadingText"), "the boot loading overlay is not surface")
	var proxy_rows := _ids_with_prefix(rows_list, "ui:" + a11y.WORLD_PROXY_LAYER)
	_check(proxy_rows.is_empty(), "the world proxy layer is never read back as ui: rows (%s)" % [proxy_rows])
	_check(history != null, "fixture built")

	# --- tree order: the fold relies on it for sibling order ---------------
	var order: Array = []
	for id in _ids_with_prefix(rows_list, base):
		if not String(id).contains("/") and not String(id).contains("#"):
			order.append(id)
	_check(order.slice(0, 6) == ["StartButton", "NameField", "HealthText", "HealthBar", "ManaBar", "CombatLine"],
		"rows follow the tree order (%s)" % [order])

	# --- non-vacuity: the walk is live, not a cache ------------------------
	var hp_text: Control = panel.get_node("HealthText")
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

	# --- the world branch: the principal's world actions become rows -------
	# Headless there is no world, so feed the driver the actions list its
	# observe() would have projected from a body.
	var fake_actions: Array = [
		{"id": base + "StartButton", "kind": "button", "action": "Start", "detail": "", "focused": false, "disabled": false},
		{"id": "world:wolf_1", "kind": "entity", "action": "Attack Wolf", "detail": "5m away", "focused": false, "disabled": false},
		{"id": "world:loot_9", "kind": "loot", "action": "Pick up Rusty Blade", "detail": "2m away", "focused": false, "disabled": true},
	]
	var w_list: Array = drv._surface_rows(fake_actions)
	var w_rows: Dictionary = _by_id(w_list)
	var wolf: Dictionary = w_rows.get("world:wolf_1", {})
	_check(wolf.get("role", "") == "button" and wolf.get("actions", []) == ["activate"]
		and wolf.get("name", "") == "Attack Wolf" and wolf.get("description", "") == "5m away"
		and wolf.get("kind", "") == "entity",
		"a world action becomes an activatable button row (%s)" % [wolf])
	_check(bool(w_rows.get("world:loot_9", {}).get("disabled", false)), "a disabled world action stays disabled")
	var start_count := 0
	for r in w_list:
		if String(r.get("id", "")) == base + "StartButton":
			start_count += 1
	_check(start_count == 1, "a ui: action is not appended twice (it comes from the walk)")
	var world_ids := _ids_with_prefix(w_list, "world:")
	_check(world_ids == ["wolf_1", "loot_9"], "world rows follow the actions' proximity order (%s)" % [world_ids])
	var ghost: Dictionary = drv.observe("ghost_principal_none")
	_check(not bool(ghost.get("ok", true)) and not ghost.has("rows"),
		"an unknown principal gets a refusal, never the human's rows")

	# One line a host can lift for an offline fold check (buildSurface).
	var probe_rows: Array = []
	for r in w_list:
		var id := String(r.get("id", ""))
		if id.begins_with(base) or id.begins_with("world:") or id.begins_with("ui:DialogProbe/"):
			probe_rows.append(r)
	print("[SURFACE_ROWS] ", JSON.stringify(probe_rows))

	panel.queue_free()
	dialog.queue_free()
	boot.queue_free()
	proxies.queue_free()
	await process_frame
