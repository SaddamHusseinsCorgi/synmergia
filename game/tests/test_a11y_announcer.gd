## test_a11y_announcer - the service's own voice (#140 follow-up).
##
## A name is not an announcement, and the two surfaces that carry names (the
## combat log, toasts) are either hidden at boot or transient. A11yService owns
## two alternating live regions so any system can speak; this gate pins the
## queue law: coalescing by key, the repeat window, the queue cap, politeness,
## and the alternation that makes the SAME sentence announce twice.
##
## Run: cd game && godot --headless --path . --script res://tests/test_a11y_announcer.gd
extends SceneTree

const UIStyles := preload("res://ui/components/ui_styles.gd")

var _pass := 0
var _fail := 0
var _spoken: Array = []


func _initialize() -> void:
	await process_frame
	await _run()
	print("a11y_announcer: %d passed, %d failed" % [_pass, _fail])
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


## Poll a predicate instead of sleeping a fixed wall: the flush runs on
## ACCUMULATED process delta (0.4s), which a loaded runner can stretch.
func _wait_until(cond: Callable, max_wall: float = 10.0) -> bool:
	var waited := 0.0
	while waited < max_wall:
		if cond.call():
			return true
		await create_timer(0.02).timeout
		waited += 0.02
	return cond.call()


func _on_spoken(text: String, politeness: int) -> void:
	_spoken.append({"text": text, "politeness": politeness})


func _announcer(idx: int) -> Control:
	var a11y := root.get_node_or_null("A11yService")
	if a11y == null:
		return null
	return a11y.get_node_or_null("A11yAnnouncerLayer/A11yAnnouncer%d" % idx) as Control


func _run() -> void:
	var a11y := root.get_node_or_null("A11yService")
	_check(a11y != null, "A11yService autoload present")
	if a11y == null:
		return
	_check(a11y.has_method("announce") and a11y.has_method("combat_delta"),
		"A11yService exposes announce()/combat_delta()")
	_check(a11y.has_method("current_announcement") and a11y.has_method("pending_announcements"),
		"A11yService exposes current_announcement()/pending_announcements()")

	# --- the voice exists and is silent until spoken to -------------------
	var a0 := _announcer(0)
	var a1 := _announcer(1)
	_check(a0 != null and a1 != null, "two announcer controls exist")
	_check(a0 != a1, "the announcers are distinct nodes (alternation needs two)")
	_check(a0 != null and a0.size.x <= 1.0 and a0.size.y <= 1.0,
		"the announcer paints nothing (size %s)" % (a0.size if a0 != null else Vector2.ZERO))
	_check(a0 != null and a0.focus_mode == Control.FOCUS_NONE,
		"the announcer is never a tab stop")
	_check(String(a11y.current_announcement()) == "", "nothing has been spoken yet")

	if not a11y.announcement_spoken.is_connected(_on_spoken):
		a11y.announcement_spoken.connect(_on_spoken)

	# --- one line goes out, politely, and reaches the live region --------
	a11y.announce("You entered the Gloamwood.")
	_check(int(a11y.pending_announcements()) == 1, "announce() queues one line")
	await _wait_until(func() -> bool: return String(a11y.current_announcement()) == "You entered the Gloamwood.")
	_check(String(a11y.current_announcement()) == "You entered the Gloamwood.",
		"the line reached the live region ('%s')" % String(a11y.current_announcement()))
	_check(int(a11y.pending_announcements()) == 0, "the queue drained")
	_check(_spoken.size() == 1 and String(_spoken[0].text) == "You entered the Gloamwood.",
		"announcement_spoken fired once with the text")
	_check(_spoken.size() > 0 and int(_spoken[0].politeness) == UIStyles.LIVE_POLITE,
		"a plain line is POLITE")

	# --- politeness is per line, and the region carries it ---------------
	a11y.announce("Your attack missed.", UIStyles.LIVE_ASSERTIVE)
	await _wait_until(func() -> bool: return String(a11y.current_announcement()) == "Your attack missed.")
	var regions: Array = a11y.live_regions()
	var politeness := -1
	for r in regions:
		if String(r.get("action", "")) == "Your attack missed.":
			politeness = int(r.get("politeness", -1))
	_check(politeness == UIStyles.LIVE_ASSERTIVE, "an assertive line reports politeness %d" % politeness)

	# --- combat coalesces into one sentence, and says the totals ---------
	var before_spoken := _spoken.size()
	a11y.combat_delta(10)
	a11y.combat_delta(9)
	a11y.combat_delta(0, 12)
	_check(int(a11y.pending_announcements()) == 1, "three beats collapse into one pending line")
	await _wait_until(func() -> bool: return _spoken.size() > before_spoken)
	var line := String(a11y.current_announcement())
	_check(line == "You dealt 19 and took 12 damage.", "the combat line sums both sides ('%s')" % line)
	var last: Dictionary = _spoken[_spoken.size() - 1]
	_check(int(last.politeness) == UIStyles.LIVE_ASSERTIVE,
		"damage TAKEN is assertive (the reader must not wait for it)")

	# --- a crit says so, and a clean swing stays polite ------------------
	a11y.combat_delta(24, 0, true)
	await _wait_until(func() -> bool: return String(a11y.current_announcement()).begins_with("Critical"))
	_check(String(a11y.current_announcement()) == "Critical hit. You dealt 24 damage.",
		"a crit line names the crit ('%s')" % String(a11y.current_announcement()))
	_check(int(_spoken[_spoken.size() - 1].politeness) == UIStyles.LIVE_POLITE,
		"damage DEALT alone is polite")

	# --- the same sentence twice is two events, not noise ---------------
	var before := _spoken.size()
	a11y.combat_delta(5)
	await _wait_until(func() -> bool: return _spoken.size() > before)
	var mid := _spoken.size()
	a11y.combat_delta(5)
	await _wait_until(func() -> bool: return _spoken.size() > mid)
	_check(_spoken.size() == mid + 1, "an identical keyed line still speaks (a hit is not noise)")

	# --- an unkeyed repeat inside the window is suppressed --------------
	var base := _spoken.size()
	a11y.announce("Waiting for a party member.")
	await _wait_until(func() -> bool: return _spoken.size() > base)
	var after_first := _spoken.size()
	a11y.announce("Waiting for a party member.")
	await create_timer(0.6).timeout
	_check(_spoken.size() == after_first, "the same unkeyed sentence inside the window is dropped")

	# --- the queue is bounded -------------------------------------------
	for i in 12:
		a11y.announce("Queue probe %d." % i)
	_check(int(a11y.pending_announcements()) <= 8,
		"the queue is capped at 8 (got %d)" % int(a11y.pending_announcements()))

	# --- alternation: the SAME text lands on a different node ----------
	# Drain the queue first so the next speak is ours.
	await _wait_until(func() -> bool: return int(a11y.pending_announcements()) == 0, 20.0)
	var holder_before := -1
	for i in 2:
		var ctrl := _announcer(i)
		if ctrl != null and int(ctrl.get("accessibility_live")) != 0:
			holder_before = i
	a11y.announce("Alternation probe.")
	await _wait_until(func() -> bool: return String(a11y.current_announcement()) == "Alternation probe.")
	var holder_after := -1
	for i in 2:
		var ctrl := _announcer(i)
		if ctrl != null and int(ctrl.get("accessibility_live")) != 0:
			holder_after = i
	_check(holder_after != holder_before and holder_after != -1,
		"the next line moves to the other announcer (%d -> %d)" % [holder_before, holder_after])

	# --- exactly one announcer is live, so the tree stays clean ---------
	var live_announcers := 0
	for i in 2:
		var ctrl := _announcer(i)
		if ctrl != null and int(ctrl.get("accessibility_live")) != 0:
			live_announcers += 1
	_check(live_announcers == 1, "exactly one announcer is a live region at a time")

	var snap: Array = a11y.snapshot()
	var offered := false
	for e in snap:
		if String(e.get("action", "")) == "Alternation probe.":
			offered = true
	_check(not offered, "the announcer is not offered as an action")

	# --- the combat bridge actually feeds this voice ---------------------
	# The bridge is the only in-world caller; a refactor that drops the call
	# leaves a silent HUD with every other gate still green, so pin the wiring.
	var bridge := FileAccess.get_file_as_string("res://ui/hud/combat_feedback_bridge.gd")
	_check(bridge.contains("combat_delta("), "the combat bridge feeds combat_delta()")
	_check(bridge.contains("_announce(\"Healed"), "the combat bridge announces heals")
	_check(bridge.contains("_announce(\"Picked up"), "the combat bridge announces loot")

	# --- the friendly-name pass: ONE renderer, two surfaces ----------------
	# The journal and the voice must not disagree about what an objective is
	# called, and no id may reach a reader. Both read QuestService.objective_text.
	var qs = load("res://core/services/quest_service.gd").new()
	_check(qs.objective_text(QuestData.ObjectiveType.KILL, "Wolf", 3, 10) == "Kill Wolf: 3/10",
		"the journal renders a slash count")
	_check(qs.objective_text(QuestData.ObjectiveType.KILL, "Wolf", 3, 10, true) == "Kill Wolf: 3 of 10",
		"the voice renders the SAME objective as a spoken count")
	var explore: String = qs.objective_text(QuestData.ObjectiveType.EXPLORE, "zone_deep_root_camp", 1, 3, true)
	_check(explore.find("_") < 0, "an EXPLORE id never reaches a reader raw ('%s')" % explore)
	var talk: String = qs.objective_text(QuestData.ObjectiveType.TALK, "npc_village_elder", 0, 1, true)
	_check(talk.find("_") < 0, "a TALK id never reaches a reader raw ('%s')" % talk)
	var ds := root.get_node_or_null("DataService")
	if ds != null and ds.has_method("get_zone"):
		var zone = ds.get_zone("zone_starter_plains")
		if zone != null and String(zone.display_name) != "":
			var zline: String = qs.objective_text(QuestData.ObjectiveType.EXPLORE, "zone_starter_plains", 1, 3, true)
			_check(zline == "Explore %s" % String(zone.display_name),
				"an EXPLORE id resolves through the catalog ('%s')" % zline)
	qs.free()

	# --- the combat log is a panel, and its toggle has a voice -------------
	var log = load("res://ui/components/combat_log.gd").new()
	root.add_child(log)
	await process_frame
	_check(log.is_visible_in_tree(), "the combat log boots visible (a HUD panel, not a debug drawer)")
	log.toggle_open()
	var went_quiet := await _wait_until(func() -> bool:
		return not log.is_visible_in_tree() and String(a11y.current_announcement()).find("Combat log hidden") >= 0)
	_check(went_quiet, "the toggle hides it AND announces the hide ('%s')" % String(a11y.current_announcement()))
	log.toggle_open()
	_check(log.is_visible_in_tree(), "toggling again shows it")
	var hotkeys := FileAccess.get_file_as_string("res://ui/hud/hud_hotkeys.gd")
	_check(hotkeys.contains("KEY_F8") and hotkeys.contains("_toggle_combat_log"),
		"F8 is bound to the combat log toggle")
	log.queue_free()
	await process_frame
