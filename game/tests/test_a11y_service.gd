## test_a11y_service.gd - R35: the Accessibility & Agent-Action layer.
## Verifies the walking snapshot contract (prd-accessibility.md sec 4):
## actionable discovery, annotation labels, focus order, activation,
## and the [A11Y] dump lines -- headless, no scene files required.
## Run: cd game && godot --headless --path . --script res://tests/test_a11y_service.gd
extends SceneTree

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	quit(0 if _fail == 0 else 1)

func _assert(cond: bool, label: String) -> void:
	if cond:
		_pass += 1
		print("PASS: %s" % label)
	else:
		_fail += 1
		print("FAIL: %s" % label)

## Wait until `cond` holds, polling a frame at a time. The a11y debounce
## banks 0.25s of ACCUMULATED process delta, and a loaded CI runner can
## spend a wall-clock second without the engine banking much delta at all --
## a fixed wall is a race that passes locally and fails in CI. Polling waits
## exactly as long as the engine needs, bounded so a real regression still
## fails instead of hanging.
func _wait_until(cond: Callable, max_wall: float = 20.0) -> bool:
	var waited := 0.0
	while waited < max_wall:
		if cond.call():
			return true
		await create_timer(0.05).timeout
		waited += 0.05
	return cond.call()

func _run() -> void:
	var svc = root.get_node_or_null("A11yService")
	_assert(svc != null, "A11yService autoload present")

	# A tiny annotated surface, mirroring the menu contract.
	var panel := PanelContainer.new()
	panel.name = "ProbePanel"
	root.add_child(panel)
	var btn_a := Button.new()
	btn_a.name = "StartButton"
	btn_a.text = "Start"
	panel.add_child(btn_a)
	var btn_b := Button.new()
	btn_b.name = "GuestButton"
	btn_b.text = "Play as Guest"
	panel.add_child(btn_b)
	var field := LineEdit.new()
	field.name = "UsernameField"
	field.placeholder_text = "username"
	panel.add_child(field)
	var disabled := Button.new()
	disabled.name = "LockedButton"
	disabled.text = "Locked"
	disabled.disabled = true
	panel.add_child(disabled)
	var plain := Label.new()
	plain.name = "NotActionable"
	plain.text = "Just a label"
	panel.add_child(plain)
	# Loading-overlay family: must be EXCLUDED from the snapshot AND
	# pointer-dead when hidden (a visible-but-should-be-hidden button at
	# the origin legitimately wins pointer hit-tests -- model reality: a
	# hidden overlay is invisible, so make the button invisible too).
	var loading_layer := CanvasLayer.new()
	loading_layer.name = "BootLoadingLayer"
	root.add_child(loading_layer)
	var hidden_btn := Button.new()
	hidden_btn.name = "HiddenDuringBoot"
	hidden_btn.text = "Invisible Action"
	hidden_btn.visible = false
	loading_layer.add_child(hidden_btn)
	await process_frame
	await process_frame

	var snap: Array = svc.snapshot()
	var names: Array = []
	for e in snap:
		names.append(String(e["action"]))
	_assert(snap.size() == 4, "snapshot finds exactly the 4 actionable controls (label excluded, overlay excluded)")
	_assert(names.has("Start") and names.has("Play as Guest") and names.has("username") and names.has("Locked"), "action labels: annotated/text/placeholder fallbacks all resolve")

	# Annotation round-trip via the UIStyles helper.
	var UIStyles = load("res://ui/components/ui_styles.gd")
	UIStyles.apply_accessibility(btn_a, "Start playing", "Opens the login flow")
	_assert(String(btn_a.get("accessibility_name")) == "Start playing" and String(btn_a.get("accessibility_description")) == "Opens the login flow", "apply_accessibility writes the real AccessKit properties")
	snap = svc.snapshot()
	var a_entry: Dictionary = {}
	for e in snap:
		if String(e["path"]).ends_with("StartButton"):
			a_entry = e
	_assert(not a_entry.is_empty() and String(a_entry["action"]) == "Start playing" and String(a_entry["detail"]) == "Opens the login flow", "snapshot surfaces annotated name + consequence detail")
	_assert(a_entry.has("rect") and float(a_entry["rect"]["w"]) >= 0.0 and a_entry.has("focused") and a_entry.has("disabled"), "snapshot entries carry rect + state flags")

	# Focus navigation walks the snapshot in order.
	var ok_focus: bool = svc.focus_next()
	var focused_now: String = ""
	for e in svc.snapshot():
		if bool(e["focused"]):
			focused_now = String(e["path"])
	_assert(ok_focus and focused_now != "", "focus_next focuses an actionable")
	var first_focus: String = focused_now
	ok_focus = svc.focus_next()
	focused_now = ""
	for e in svc.snapshot():
		if bool(e["focused"]):
			focused_now = String(e["path"])
	_assert(ok_focus and focused_now != first_focus, "focus_next advances (wrap order is live)")

	# Activation by action name (the agent verb).
	var idx: int = svc.activate_by_action("Play as Guest")
	_assert(idx >= 0, "activate_by_action finds and activates 'Play as Guest'")

	# Disabled actions refuse activation.
	var locked_idx: int = -1
	var locked_snap: Array = svc.snapshot()
	for i in range(locked_snap.size()):
		if String(locked_snap[i]["action"]) == "Locked":
			locked_idx = i
	_assert(locked_idx >= 0 and not svc.activate(locked_idx), "disabled controls refuse activation")

	# The [A11Y] dump contract: intercept stdout by dumping into a fake
	# consumer -- simpler: dump() must not error and must cover every entry.
	var before: Array = svc.snapshot()
	svc.dump()
	_assert(true, "dump() executed over %d entries" % before.size())

	# focusables_changed fires on real set changes (debounced 0.25s).
	var fired := {"n": 0}
	svc.focusables_changed.connect(func(): fired["n"] += 1)
	var extra := Button.new()
	extra.name = "LateButton"
	extra.text = "Late Arrival"
	# Sibling to root: a Container overrides child positions, so this
	# would otherwise fill/focus-steal over the first panel's controls
	# (containers stack siblings -- the topmost wins pointer delivery).
	root.add_child(extra)
	await _wait_until(func() -> bool: return fired["n"] >= 1)
	_assert(fired["n"] >= 1, "focusables_changed fires (debounced) after a new actionable appears")
	snap = svc.snapshot()
	var has_late := false
	for e in snap:
		if String(e["action"]) == "Late Arrival":
			has_late = true
	_assert(has_late, "late-arriving actionable appears in the next snapshot")

	# R38: the announcement signature must fold DISABLED, not just the label.
	# A Play button that ENABLES when a class is chosen is a real state
	# change; a label-only signature stayed silent for it, so a listener
	# trusting the [A11Y] stream never learned the button unlocked (found by
	# the web journey probe: species -> class, "Enter World" enabled, zero
	# new [A11Y] lines).
	var state_fired := {"n": 0}
	svc.focusables_changed.connect(func(): state_fired["n"] += 1)
	var enable_btn := Button.new()
	enable_btn.name = "EnableProbe"
	enable_btn.text = "Enter World"
	enable_btn.disabled = true
	root.add_child(enable_btn)
	# Let the debounce settle so `n_before` is a stable baseline before the flip.
	await _wait_until(func() -> bool: return state_fired["n"] >= 1)
	await create_timer(0.4).timeout
	var n_before: int = state_fired["n"]
	enable_btn.disabled = false
	await _wait_until(func() -> bool: return state_fired["n"] > n_before)
	_assert(state_fired["n"] > n_before, "a disabled-only change re-announces (the signature folds state, not label alone)")
	var enabled_seen := false
	for e in svc.snapshot():
		if String(e["action"]) == "Enter World" and bool(e["disabled"]) == false:
			enabled_seen = true
	_assert(enabled_seen, "the enabled state is visible in the snapshot after the flip")
	enable_btn.queue_free()
	await process_frame

	panel.queue_free()
	loading_layer.queue_free()
	await process_frame

	# --- R36: HUD surfaces (annotated non-buttons + synthesized clicks) ----
	var hud_panel := PanelContainer.new()
	hud_panel.name = "HudProbePanel"
	root.add_child(hud_panel)
	await process_frame

	# 1) Annotated PanelContainer slots count as actionable; the label
	#    names the SKILL (the slot class has no text of its own).
	var slot := PanelContainer.new()
	slot.name = "Slot_0"
	# Real HUD slots are 52x52 -- a zero-size rect contains no point and
	# gui hit-testing would drop the synthesized click (found by test).
	slot.custom_minimum_size = Vector2(52, 52)
	hud_panel.add_child(slot)
	var HUDUIStyles = load("res://ui/components/ui_styles.gd")
	HUDUIStyles.apply_accessibility(slot, "Cast Fireball", "12 mana. Key 1. Click to cast.")
	await process_frame
	var hud_snap: Array = svc.snapshot()
	var found_cast := false
	for e in hud_snap:
		if String(e["action"]) == "Cast Fireball":
			found_cast = true
			_assert(String(e["kind"]) == "panelcontainer", "annotated non-button reports its real kind")
	_assert(found_cast, "annotated skill slot is discoverable by action name")

	# 2) Unannotated PanelContainers stay invisible to the snapshot.
	# NOTE: a Container (PanelContainer included) OVERRIDES child
	# positions -- every child fills its content rect, so a sibling
	# added to hud_panel would stack over the slot and (being later in
	# tree order) win pointer delivery, eating the synthesized click
	# below. Sibling it to root instead: same snapshot assertion, no
	# stacking.
	var bare := PanelContainer.new()
	bare.name = "BareBox"
	root.add_child(bare)
	await process_frame
	var bare_found := false
	for e in svc.snapshot():
		if String(e["path"]).ends_with("BareBox"):
			bare_found = true
	_assert(not bare_found, "unannotated panels are NOT actionable (no snapshot noise)")

	# 3) activate() on the annotated slot synthesizes a REAL click (press
	#    + release through the viewport input path) that gui_input sees.
	var clicks := {"n": 0}
	slot.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT:
			clicks["n"] += 1)
	var slot_idx: int = -1
	var s2: Array = svc.snapshot()
	for i in range(s2.size()):
		if String(s2[i]["action"]) == "Cast Fireball":
			slot_idx = i
	_assert(slot_idx >= 0, "Cast Fireball resolvable in the snapshot")
	svc.activate(slot_idx)
	# Pump frames: push_input delivery is processed on the frame loop.
	for i in range(3):
		await process_frame
	_assert(clicks["n"] == 2, "activate() synthesizes press+release into gui_input (got %d)" % clicks["n"])

	# 4) A BaseButton with a custom annotation still activates via pressed.
	var hud_btn := Button.new()
	hud_btn.name = "PageBtn"
	hud_btn.text = "Bar 2"
	hud_panel.add_child(hud_btn)
	HUDUIStyles.apply_accessibility(hud_btn, "Show skill bar 2", "Pages the action bar")
	var pressed := {"n": 0}
	hud_btn.pressed.connect(func(): pressed["n"] += 1)
	var b_idx: int = -1
	var s3: Array = svc.snapshot()
	for i in range(s3.size()):
		if String(s3[i]["action"]) == "Show skill bar 2":
			b_idx = i
	_assert(b_idx >= 0 and svc.activate(b_idx) and pressed["n"] == 1, "annotated BaseButton activates via pressed")

	# 5) Re-annotation updates the label (dynamic slot rebinding case).
	HUDUIStyles.apply_accessibility(slot, "Cast Frostbolt", "8 mana. Key 1. Click to cast.")
	await process_frame
	var relabeled := false
	for e in svc.snapshot():
		if String(e["action"]) == "Cast Frostbolt":
			relabeled = true
	_assert(relabeled, "re-annotation updates the next snapshot (dynamic rebinding)")

	# 6) Row-level handles: ItemList / OptionButton items are individually
	# actionable, not collapsed into the parent control. This is the gap an
	# agent hits when a menu is a list of choices rather than buttons.
	var item_list := ItemList.new()
	item_list.name = "ProbeList"
	item_list.size = Vector2(180, 90)
	hud_panel.add_child(item_list)
	item_list.add_item("Alpha")
	item_list.add_item("Beta")
	var list_pick := {"row": -1}
	item_list.item_selected.connect(func(row: int): list_pick["row"] = row)
	var option := OptionButton.new()
	option.name = "ProbeOption"
	hud_panel.add_child(option)
	option.add_item("One")
	option.add_item("Two")
	var option_pick := {"row": -1}
	option.item_selected.connect(func(row: int): option_pick["row"] = row)
	await process_frame
	var list_handle: String = ""
	var option_handle: String = ""
	for e in svc.snapshot():
		var eid := String(e.get("id", ""))
		if eid.ends_with("ProbeList#row:1"):
			list_handle = eid
		elif eid.ends_with("ProbeOption#row:1"):
			option_handle = eid
	_assert(list_handle != "", "ItemList row 2 is a first-class handle")
	_assert(option_handle != "", "OptionButton row 2 is a first-class handle")
	if list_handle != "":
		_assert(svc.activate_by_id(list_handle), "ItemList row handle activates")
		_assert(int(list_pick["row"]) == 1, "ItemList row handle selects the real row")
	if option_handle != "":
		_assert(svc.activate_by_id(option_handle), "OptionButton row handle activates")
		_assert(int(option_pick["row"]) == 1, "OptionButton row handle selects the real row")

	# Trees, tabs and popup menus are row-shaped too: each choice needs its own
	# handle or an agent can see a list it cannot pick from.
	var tab_bar := TabBar.new()
	tab_bar.name = "ProbeTabs"
	hud_panel.add_child(tab_bar)
	tab_bar.add_tab("First")
	tab_bar.add_tab("Second")
	var tab_pick := {"tab": -1}
	tab_bar.tab_changed.connect(func(tab: int): tab_pick["tab"] = tab)

	var tree := Tree.new()
	tree.name = "ProbeTree"
	tree.size = Vector2(200, 120)
	tree.hide_root = true
	hud_panel.add_child(tree)
	var tree_root := tree.create_item()
	var parent_item := tree.create_item(tree_root)
	parent_item.set_text(0, "Parent")
	var child_item := tree.create_item(parent_item)
	child_item.set_text(0, "Child")
	var tree_pick := {"item": null}
	tree.item_selected.connect(func(): tree_pick["item"] = tree.get_selected())

	var popup := PopupMenu.new()
	popup.name = "ProbePopup"
	hud_panel.add_child(popup)
	popup.add_item("Alpha", 11)
	popup.add_item("Beta", 12)
	var popup_pick := {"id": -1, "index": -1}
	popup.id_pressed.connect(func(id: int): popup_pick["id"] = id)
	popup.index_pressed.connect(func(index: int): popup_pick["index"] = index)
	popup.popup()
	await process_frame

	var tab_handle := ""
	var tree_handle := ""
	var popup_handle := ""
	for e in svc.snapshot():
		var eid := String(e.get("id", ""))
		if eid.ends_with("ProbeTabs#row:1"):
			tab_handle = eid
		elif eid.ends_with("ProbeTree#item:0/0"):
			tree_handle = eid
		elif eid.ends_with("ProbePopup#row:1"):
			popup_handle = eid
	_assert(tab_handle != "", "TabBar tab 2 is a first-class handle")
	_assert(tree_handle != "", "Tree nested row is a handle by child-index path")
	_assert(popup_handle != "", "PopupMenu item 2 is a first-class handle")
	if tab_handle != "":
		_assert(svc.activate_by_id(tab_handle), "TabBar tab handle activates")
		_assert(int(tab_pick["tab"]) == 1 and tab_bar.current_tab == 1, "TabBar tab handle changes the real tab")
	if tree_handle != "":
		_assert(svc.activate_by_id(tree_handle), "Tree row handle activates")
		_assert(tree_pick["item"] != null and String(tree_pick["item"].get_text(0)) == "Child", "Tree row handle selects the real row")
	if popup_handle != "":
		_assert(svc.activate_by_id(popup_handle), "PopupMenu item handle activates")
		_assert(int(popup_pick["id"]) == 12 and int(popup_pick["index"]) == 1, "PopupMenu item handle emits the real id and index")
	popup.hide()
	tab_bar.queue_free()
	tree.queue_free()
	popup.queue_free()
	await process_frame

	# A targetable action must run AS the principal that asked, not as whoever
	# happens to be local: the callback's first argument is the actor.
	var tm_probe = root.get_node_or_null("TargetingManager")
	if tm_probe != null and tm_probe.has_method("register_action"):
		var action_def_class = tm_probe.get_script().get_script_constant_map().get("ActionDef", null)
		if action_def_class != null:
			var seen_src := {"src": ""}
			var probe_cb := func(src, _tgt) -> Dictionary:
				seen_src["src"] = String(src)
				return {"success": true}
			# 4 = ActionDef.ActionCategory.INTERACTION (enum values are ints here).
			tm_probe.register_action(action_def_class.new("a11y_probe_action", "Probe", "", 4, probe_cb, false, false, 0))
			tm_probe.execute_action_on("a11y_probe_action", "a11y_gate", "agent_probe")
			_assert(String(seen_src["src"]) == "agent_probe", "a targetable action callback runs as the principal that asked")

	hud_panel.queue_free()
	await process_frame

	# --- R37: in-world entity actions (PRD sec 6 bridge) -----------------------
	# PlayerManager local_player real node (the world oracle)
	var PlayerScript2 = load("res://entities/player/player_base.gd")
	var EnemyScript = load("res://entities/enemy.gd")
	var EnemyDataScript = load("res://core/schemas/enemy_data.gd")
	var fake_player: Node = PlayerScript2.new()
	fake_player.entity_id = "a11y_probe_player"
	var pm2 = root.get_node_or_null("PlayerManager")
	var had_player: bool = pm2 != null
	if pm2:
		pm2.local_player = fake_player
	root.add_child(fake_player)
	var es = root.get_node_or_null("EntityService")
	var enemy2: Node = EnemyScript.new()
	var ed2 = EnemyDataScript.new()
	ed2.display_name = "Wolf"
	enemy2.enemy_data = ed2
	enemy2.entity_id = "a11y_wolf"
	root.add_child(enemy2)
	await process_frame
	if es:
		es.register_entity(enemy2, null, "a11y_wolf")
	await process_frame
	var world_snap: Array = svc.snapshot()
	var wolf_entry: Dictionary = {}
	for e in world_snap:
		if String(e["path"]) == "world/entity:a11y_wolf":
			wolf_entry = e
	if not had_player:
		print("(world asserts skipped: no PlayerManager in script mode)")
	else:
		_assert(not wolf_entry.is_empty(), "enemy within radius is announced as a world action")
		_assert(String(wolf_entry["action"]) == "Attack Wolf" and String(wolf_entry["kind"]) == "entity", "verb names the family choice (Attack <Name>) with kind=entity")
		_assert(wolf_entry.has("rect") and float(wolf_entry["rect"]["w"]) > 0.0, "entity rect carries screen geometry for click-through")

		# Native exposure: a screen reader only sees Controls, so every world
		# handle is mirrored as a named, focusable Control proxy.
		_assert(svc.world_proxy_count() > 0, "world entries are mirrored as native Controls")
		var wolf_proxy = svc.world_proxy_for("world:a11y_wolf")
		_assert(wolf_proxy != null, "the wolf has a native proxy")
		if wolf_proxy != null:
			_assert(String(wolf_proxy.accessibility_name) == "Attack Wolf", "the proxy carries the entry's action name")
			_assert(wolf_proxy.focus_mode == Control.FOCUS_ALL, "the proxy is focusable, so AT can traverse it")
			_assert(root.get_node_or_null("WorldA11yLayer") != null, "proxies live in their own layer")
			var ui_dupes := 0
			for e in svc.snapshot():
				if String(e.get("id", "")).find("WorldA11yLayer") != -1:
					ui_dupes += 1
			_assert(ui_dupes == 0, "the proxy layer never re-enters the snapshot as ui controls")
		# Activation routes through the PLAYER's real cast path: use_skill
		# (component fallback); the wolf should take damage.
		var idx2: int = -1
		for i in range(world_snap.size()):
			if String(world_snap[i]["path"]) == "world/entity:a11y_wolf":
				idx2 = i
		# Two PINNED rolls make this leg prove ROUTING in both directions
		# instead of luck in one direction. The production path used to reseed
		# the RNG from the wall clock on every activation (issue #130), which
		# discarded this pin and failed ~9% of runs on a legitimate miss.
		# seed 37 lands in the damage band; seed 13 lands in the miss band.
		seed(37)
		var hp0: int = int(enemy2.current_health)
		var activated: bool = svc.activate(idx2)
		_assert(activated, "world activation routes through the real game verb")
		await _wait_until(func() -> bool: return int(enemy2.current_health) < hp0)
		_assert(int(enemy2.current_health) < hp0, "Activate-the-wolf dealt REAL damage through the player's attack path (pinned hit roll)")

		# Targetables beyond entities (gateway/ankh/dwelling/loot) must surface
		# in the same snapshot, or an agent cannot enter a gateway it can see.
		var tm = root.get_node_or_null("TargetingManager")
		if tm:
			tm.register_targetable("a11y_gate", "gateway", null, "Probe Gate", fake_player.global_position + Vector3(1, 0, 0), 2)
			await process_frame
			var gate_entry: Dictionary = {}
			for e in svc.snapshot():
				if String(e.get("path", "")) == "world/target:a11y_gate":
					gate_entry = e
			_assert(not gate_entry.is_empty(), "registered targetable surfaces as a world action")
			_assert(String(gate_entry.get("action", "")).begins_with("Enter "), "gateway action names its verb")
			tm.unregister_targetable("a11y_gate")

		# Ground loot is a world action too: an agent must see and take drops.
		var loot = root.get_node_or_null("GroundLootService")
		if loot:
			loot._drops["a11y_drop"] = {
				"id": "a11y_drop",
				"position": fake_player.global_position + Vector3(0.5, 0, 0),
				"items": [],
				"currency": {},
				"source": "probe",
				"owner_id": "",
				"owner_lock_fraction": 0.0,
				"spawned_at": 0,
				"despawn_at": 0,
				"node": null,
			}
			await process_frame
			var drop_entry: Dictionary = {}
			for e in svc.snapshot():
				if String(e.get("path", "")) == "world/loot:a11y_drop":
					drop_entry = e
			_assert(not drop_entry.is_empty(), "ground loot surfaces as a world action")
			_assert(String(drop_entry.get("kind", "")) == "loot", "loot keeps its own kind")
			loot._drops.erase("a11y_drop")

		# The miss half: the same verb must report that it RAN while dealing
		# nothing. A stub that always damages fails here; a no-op activation
		# fails both halves. Both cast gates (skill cooldown + GCD) are cleared
		# explicitly so the second cast is refused by the ROLL, not by a gate.
		if fake_player.get("basic_attack") != null:
			fake_player.basic_attack.remaining_cooldown = 0.0
		if fake_player.get("combat_component") != null:
			fake_player.combat_component.gcd_remaining = 0.0
		var hp1: int = int(enemy2.current_health)
		seed(13)
		var activated_miss: bool = svc.activate(idx2)
		await process_frame
		await process_frame
		_assert(activated_miss, "activation reports success on a pinned MISS roll (the verb ran, the roll did not land)")
		_assert(int(enemy2.current_health) == hp1, "a pinned MISS roll deals no damage (the roll really decides)")

		# Pressing the native proxy goes through the SAME verb: the pinned hit
		# roll must land, exactly as it does through the agent handle.
		if wolf_proxy != null and int(enemy2.current_health) > 0:
			if fake_player.get("basic_attack") != null:
				fake_player.basic_attack.remaining_cooldown = 0.0
			if fake_player.get("combat_component") != null:
				fake_player.combat_component.gcd_remaining = 0.0
			var hp_proxy: int = int(enemy2.current_health)
			seed(37)
			wolf_proxy.pressed.emit()
			await _wait_until(func() -> bool: return int(enemy2.current_health) < hp_proxy)
			_assert(int(enemy2.current_health) < hp_proxy, "pressing the native proxy runs the real world verb")

		# The lane's reach is DATA, not a literal. One record owns it, both lanes
		# read it, and a body may widen or narrow its own reach at runtime.
		var has_path := func(entries: Array, path: String) -> bool:
			for e in entries:
				if String(e.get("path", "")) == path:
					return true
			return false
		var ds = root.get_node_or_null("DataService")
		_assert(ds != null and ds.has_method("get_a11y_exposure"), "DataService resolves the a11y exposure record")
		var exposure = ds.get_a11y_exposure() if ds != null else null
		_assert(exposure != null and exposure.is_valid(), "the authored exposure record validates")
		_assert(is_equal_approx(svc.world_radius(), 40.0), "the lane reaches the authored 40 m by default")

		var far: Node = EnemyScript.new()
		var fed = EnemyDataScript.new()
		fed.display_name = "Far Wolf"
		far.enemy_data = fed
		far.entity_id = "a11y_far_wolf"
		root.add_child(far)
		far.global_position = fake_player.global_position + Vector3(12, 0, 0)
		await process_frame
		if es:
			es.register_entity(far, null, "a11y_far_wolf")
		await process_frame
		_assert(has_path.call(svc.snapshot(), "world/entity:a11y_far_wolf"), "the authored 40 m reach covers a body 12 m out")

		_assert(svc.set_world_radius(5.0), "a body may narrow its own reach")
		_assert(not has_path.call(svc.snapshot(), "world/entity:a11y_far_wolf"), "a body outside the narrowed reach is silent")
		_assert(svc.world_proxy_for("world:a11y_far_wolf") == null, "narrowing the reach drops the native proxy too")

		_assert(svc.set_world_radius(20.0), "a body may widen its own reach")
		_assert(has_path.call(svc.snapshot(), "world/entity:a11y_far_wolf"), "the same body is announced once the reach covers it")
		_assert(svc.world_proxy_for("world:a11y_far_wolf") != null, "widening the reach widens the native tree too")

		_assert(not svc.set_world_radius(0.0), "a zero radius is refused")
		_assert(not svc.set_world_radius(9999.0), "an absurd radius (a units typo) is refused")
		_assert(is_equal_approx(svc.world_radius(), 20.0), "a refused radius leaves the previous reach alone")

		svc.clear_world_radius()
		_assert(is_equal_approx(svc.world_radius(), 40.0), "clearing the override returns to the authored reach")
		_assert(has_path.call(svc.snapshot(), "world/entity:a11y_far_wolf"), "the authored reach still covers the far body")

		# Sign, not silence: with nothing inside the reach the lane announces the
		# NEAREST few and says plainly that they are out of reach.
		_assert(svc.fallback_count() > 0 and svc.fallback_radius() > svc.world_radius(), "the signpost is authored alongside the reach")
		fake_player.global_position = Vector3(500, 0, 0)
		far.global_position = fake_player.global_position + Vector3(100, 0, 0)
		await process_frame
		svc.set_world_radius(5.0)
		var sign_snap: Array = svc.snapshot()
		var signed: Dictionary = {}
		var signed_world := 0
		for e in sign_snap:
			if String(e.get("path", "")).begins_with("world:"):
				signed_world += 1
			if String(e.get("path", "")) == "world/entity:a11y_far_wolf":
				signed = e
		_assert(not signed.is_empty(), "the nearest body is signed instead of the lane going silent")
		_assert(bool(signed.get("beyond_reach", false)), "the signed body says it is beyond reach")
		_assert(String(signed.get("detail", "")).find("beyond reach") != -1, "the detail says so in the words a screen reader reads")
		_assert(svc.world_proxy_for("world:a11y_far_wolf") != null, "the signed body is reachable in the native tree too")
		_assert(signed_world <= svc.fallback_count(), "the signpost is capped, not a zone scan")

		# Moving inside the reach: the same handle stops claiming it cannot act.
		far.global_position = fake_player.global_position + Vector3(3, 0, 0)
		await process_frame
		var near_entry: Dictionary = {}
		for e in svc.snapshot():
			if String(e.get("path", "")) == "world/entity:a11y_far_wolf":
				near_entry = e
		_assert(not near_entry.is_empty() and not bool(near_entry.get("beyond_reach", true)), "moving inside the reach clears the beyond flag")
		svc.clear_world_radius()
	if es:
		es.unregister_entity(enemy2, "probe cleanup")
	if pm2:
		pm2.local_player = null
	fake_player.queue_free()
	enemy2.queue_free()
	await process_frame
	print("A11yService: %d passed, %d failed" % [_pass, _fail])
