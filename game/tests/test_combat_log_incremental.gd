## test_combat_log_incremental - a new combat-log line is one append, not a rebuild.
##
## Every log_* call used to clear the RichTextLabel and re-append the whole
## history (up to 200 BBCode lines), so each hit in view re-parsed and
## re-shaped the log: ~1.8 ms a line on desktop before layout, ~11 ms with it.
## The contract now:
##
##   1. adding a line never runs the full rebuild (_refresh_display), except
##      when the entry it trims drew more than one paragraph (5);
##   2. the history still caps at _max_entries, and what stays drawn is
##      exactly the kept entries' paragraphs;
##   3. what is drawn equals what a full rebuild draws: same parsed text, same
##      line count, same content height, same paragraph offsets -- through
##      trimming, a type filter, a search filter and a clear;
##   4. filter and search changes still rebuild (that is their path);
##   5. trimming an entry that drew more than one paragraph rebuilds instead:
##      remove_paragraph(0) cannot drop a colour tag that spans a newline, so
##      a fast-path trim of log_system("a\nb") left an orphan empty paragraph
##      at the top, one per trim, without bound.
##
## Run: cd game && godot --headless --path . --script res://tests/test_combat_log_incremental.gd
extends SceneTree

const LOG_PATH := "res://ui/components/combat_log.gd"

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("combat_log_incremental: %d passed, %d failed" % [_pass, _fail])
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

## A counting subclass: the rebuild path is observable without timing.
func _counting_log() -> Control:
	var src := GDScript.new()
	src.source_code = "extends \"%s\"\nvar rebuilds := 0\nfunc _refresh_display() -> void:\n\trebuilds += 1\n\tsuper._refresh_display()\n" % LOG_PATH
	src.reload()
	return src.new()

func _feed(log: Control, i: int) -> void:
	match i % 5:
		0: log.log_damage("Wolf", i, "Physical", "Hero")
		1: log.log_heal("you", i, "Potion")
		2: log.log_critical("Boar", i)
		3: log.log_miss("Bandit")
		4: log.add_message("two-line note %d\nsecond line" % i, 2)

func _snapshot(rtl: RichTextLabel) -> Array:
	var offsets := []
	for p in range(rtl.get_paragraph_count()):
		offsets.append(rtl.get_paragraph_offset(p))
	return [rtl.get_parsed_text(), rtl.get_line_count(), rtl.get_content_height(), offsets]

## The drawn log must equal a from-scratch rebuild of the same entries.
func _matches_rebuild(log: Control, rtl: RichTextLabel) -> bool:
	var drawn := _snapshot(rtl)
	log._refresh_display()
	return drawn == _snapshot(rtl)

func _run() -> void:
	var log := _counting_log()
	root.add_child(log)
	await process_frame
	var rtl: RichTextLabel = log.get("_rich_label")
	var cap: int = int(log.get("_max_entries"))
	_check(rtl != null and cap > 0, "the log builds its RichTextLabel and a cap (%d)" % cap)

	# 1 + 2. Fill past the cap, laying out as a frame would every few lines.
	for i in range(cap + 75):
		_feed(log, i)
		if i % 9 == 0:
			rtl.get_line_count()
	# Only an aged-out multi-line entry rebuilds (contract 5): _feed draws a
	# two-line note every fifth line, so 15 of the 75 trimmed entries do.
	var multi_trimmed := 0
	for i in range(75):
		if i % 5 == 4:
			multi_trimmed += 1
	_check(int(log.get("rebuilds")) == multi_trimmed,
		"adding %d lines rebuilt only for the %d trimmed multi-line entries (rebuilds=%d)" \
			% [cap + 75, multi_trimmed, int(log.get("rebuilds"))])
	_check(log.get_message_count() == cap, "the history caps at %d entries" % cap)
	var expected_paras := 1
	for e in log.get("_entries"):
		expected_paras += int(e.get("paras", 0))
	_check(rtl.get_paragraph_count() == expected_paras,
		"trimming dropped exactly the trimmed entries' paragraphs (%d)" % rtl.get_paragraph_count())
	var drawn := rtl.get_parsed_text()
	_check(not drawn.contains("Hero hits Wolf for 0 Physical") \
			and drawn.contains("Hero hits Wolf for %d Physical" % (cap + 70)),
		"the oldest lines left the top and the newest is drawn")

	# 3. Parity with a full rebuild after trimming.
	_check(_matches_rebuild(log, rtl), "the incremental log draws exactly what a rebuild draws")

	# 3 + 4. Through a type filter.
	var before := int(log.get("rebuilds"))
	log.set_show_healing(false)
	_check(int(log.get("rebuilds")) > before, "a filter change still rebuilds the log")
	for i in range(cap + 10):
		_feed(log, i)
	_check(not rtl.get_parsed_text().contains(" healed "), "a filtered type is not drawn")
	_check(_matches_rebuild(log, rtl), "parity holds while a type filter hides lines")
	log.set_show_healing(true)

	# Through a search filter.
	log._on_search_changed("boar")
	for i in range(60):
		_feed(log, i)
	_check(_matches_rebuild(log, rtl), "parity holds under a search filter")
	log._on_search_changed("")

	# Through a clear.
	log.clear()
	for i in range(cap + 5):
		_feed(log, i)
	_check(_matches_rebuild(log, rtl), "parity holds after a clear and a refill")

	# 5. A multi-line entry whose colour tag spans its newline. ChatService
	# command output reaches log_system through NotificationService with
	# embedded newlines, so log_system("a\nb") draws "[color=..]a\nb[/color]".
	# remove_paragraph(0) on such an entry leaves an orphan empty paragraph at
	# the top, one per trim, and the log drifts from a rebuild.
	log.clear()
	var multi_rebuilds_before := int(log.get("rebuilds"))
	for i in range(240):
		if i % 2 == 0:
			log.log_system("sys %d first\nsys %d second" % [i, i])
		else:
			log.log_damage("Wolf", i, "Physical", "Hero")
		if i % 7 == 0:
			rtl.get_line_count()
	_check(log.get_message_count() == cap, "the multi-line history caps at %d entries" % cap)
	var multi_drawn := rtl.get_parsed_text()
	_check(not multi_drawn.begins_with("\n"),
		"trimming multi-line entries leaves no leading empty paragraph")
	_check(int(log.get("rebuilds")) - multi_rebuilds_before <= (240 - cap) / 2,
		"only a trimmed multi-line entry rebuilds (%d rebuilds for %d multi-line trims)" \
			% [int(log.get("rebuilds")) - multi_rebuilds_before, (240 - cap) / 2])
	log._refresh_display()
	var rebuilt := rtl.get_parsed_text()
	_check(multi_drawn == rebuilt,
		"multi-line trimming draws exactly what a rebuild draws (%d vs %d chars)" \
			% [multi_drawn.length(), rebuilt.length()])
	_check(rtl.get_paragraph_count() == 1 + 2 * (cap / 2) + cap / 2,
		"the rebuilt log holds exactly the capped entries' paragraphs (%d)" % rtl.get_paragraph_count())

	log.queue_free()
	await process_frame
