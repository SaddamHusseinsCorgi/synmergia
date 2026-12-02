## test_ui_type_scale - six type rungs, and nothing else.
##
## The audit that opened this lane found sixteen distinct hand-set font sizes
## (8..48) across the UI. The theme can only enforce a scale for Controls that
## do not override it, so the overrides are the leak. This gate closes it:
##
##   1. the six rungs come from `data/balance/ui_theme.tres` and climb;
##   2. `UIStyles.font_rung()` reads that same record (not a private copy);
##   3. `UIStyles.snap_font()` maps an off-ladder size up to a rung;
##   4. no `.gd` in the project overrides `font_size` with a non-rung literal;
##   5. no `.tscn` does either, except the one documented wordmark.
##
## The matcher is self-tested against a synthetic offender, so a scan that
## stops matching fails instead of reporting a clean tree.
##
## Run: cd game && godot --headless --path . --script res://tests/test_ui_type_scale.gd
extends SceneTree

const UIStyles = preload("res://ui/components/ui_styles.gd")
const THEME_TRES := "res://data/balance/ui_theme.tres"
## Brand type, not UI type: the main menu wordmark is display type at a display
## size and is allowed to leave the ladder. One node, named, on purpose.
const WORDMARK: Array[String] = ["res://ui/menus/main_menu.tscn"]

var _pass := 0
var _fail := 0

func _initialize() -> void:
	# DataService reads data/balance/ in its own `_ready`, which lands AFTER
	# SceneTree._initialize. Assert against the loaded record, not the
	# pre-load defaults that happen to carry the same numbers.
	await process_frame
	await process_frame
	_run()
	print("ui_type_scale: %d passed, %d failed" % [_pass, _fail])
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

func _run() -> void:
	var rungs := _tres_rungs()
	_check(rungs.size() == 6, "the token record carries six rungs (%d)" % rungs.size())
	var climbs := true
	for i in range(1, rungs.size()):
		if rungs[i] <= rungs[i - 1]:
			climbs = false
	_check(climbs, "the rungs climb (%s)" % str(rungs))

	_check(UIStyles.font_rung("display") == rungs[rungs.size() - 1],
		"font_rung() reads the authored record, not a private copy (%d)" % UIStyles.font_rung("display"))

	# Snapping never shrinks text: a tie climbs to the larger rung.
	_check(UIStyles.snap_font(13) == 14, "13 snaps up to body (14)")
	_check(UIStyles.snap_font(11) == 12, "11 snaps up to small (12)")
	_check(UIStyles.snap_font(8) == 10, "8 snaps up to caption (10)")
	_check(UIStyles.snap_font(19) == 18, "19 snaps down to title (18)")
	_check(UIStyles.snap_font(22) == 24, "22 snaps up to display (24)")

	# The matcher must still match before its verdict is trusted. All three
	# shapes the sweep had to catch: a bare literal, a literal under a scale
	# multiply, and a ternary whose branches are literals.
	var probe := 'label.add_theme_font_size_override("font_size", 13)'
	var found := _gd_base_sizes(probe)
	_check(found == [13], "the scanner detects a hand-set size (%s)" % str(found))
	var scaled := 'btn.add_theme_font_size_override("font_size", int(8 * scale))'
	_check(_gd_base_sizes(scaled) == [8], "the scanner sees a literal under a scale multiply")
	var ternary := 'btn.add_theme_font_size_override("font_size", 16 if w >= 72 else 13)'
	_check(_gd_base_sizes(ternary) == [16], "the scanner sees a ternary's literal branch")
	var derived := 'btn.add_theme_font_size_override("font_size", int(current_size * scale))'
	_check(_gd_base_sizes(derived).is_empty(), "a derived size is not a rung claim")
	var scene_probe := 'theme_override_font_sizes/font_size = 19'
	_check(_tscn_sizes(scene_probe) == [19], "the scanner reads a scene override")

	var gd_offenders: Array[String] = []
	var gd_calls := 0
	for path in _walk("res://", ".gd"):
		if path.begins_with("res://tests/"):
			continue
		var text := _read(path)
		gd_calls += text.count("font_rung(")
		for px in _gd_base_sizes(text):
			if not rungs.has(px):
				gd_offenders.append("%s (%d)" % [path.get_file(), px])
	_check(gd_offenders.is_empty(), "no .gd overrides font_size with a non-rung literal %s" % str(gd_offenders))
	_check(gd_calls >= 100, "the scan reads the real tree (%d rung calls found)" % gd_calls)

	var tscn_offenders: Array[String] = []
	var tscn_seen := 0
	for path in _walk("res://", ".tscn"):
		if WORDMARK.has(path):
			continue
		for px in _tscn_sizes(_read(path)):
			tscn_seen += 1
			if not rungs.has(px):
				tscn_offenders.append("%s (%d)" % [path.get_file(), px])
	_check(tscn_offenders.is_empty(), "no .tscn overrides font_size with a non-rung literal %s" % str(tscn_offenders))
	_check(tscn_seen >= 20, "the scene scan reads the menu scenes (%d overrides seen)" % tscn_seen)

	# The record DataService serves IS the authored file.
	var ds = root.get_node_or_null("DataService")
	if ds != null and ds.has_method("get_ui_theme"):
		var record = ds.get_ui_theme()
		_check(record != null and record.font_display == rungs[rungs.size() - 1],
			"DataService serves the authored record")

		# An autoload that builds a Control in its own `_ready` asks for a rung
		# before data/balance/ is read. That must not cache the defaults for the
		# session -- the authored record would then be inert forever.
		var saved_balance = ds.get("_balance")
		ds.set("_balance", {})
		UIStyles._tokens_cache = null
		var early := UIStyles.font_rung("display")
		_check(early == rungs[rungs.size() - 1],
			"a pre-load rung call answers with the schema default (%d)" % early)
		_check(UIStyles._tokens_cache == null,
			"a pre-load rung call does not cache the fallback")
		ds.set("_balance", saved_balance)
		UIStyles._tokens_cache = null
		_check(UIStyles.font_rung("display") == rungs[rungs.size() - 1],
			"the first post-load call resolves the authored record")
		_check(UIStyles._tokens_cache != null, "the authored record is then cached")
	else:
		print("SKIP: no DataService in this context")

## The BASE size a `.gd` override asks for: a bare literal, a literal inside
## `int(<literal> * scale)`, or the first branch of a ternary. A derived size
## (`int(current_size * scale)`, `int(size.y * 0.8)`) has no leading literal
## and is not a rung claim -- it scales whatever base the site already chose.
func _gd_base_sizes(text: String) -> Array[int]:
	var out: Array[int] = []
	var rx := RegEx.new()
	rx.compile("\"font_size\",\\s*(?:int\\(\\s*)?(\\d+)")
	for m in rx.search_all(text):
		out.append(int(m.get_string(1)))
	return out

## A `.tscn` writes the same thing as `theme_override_font_sizes/font_size = N`.
func _tscn_sizes(text: String) -> Array[int]:
	var out: Array[int] = []
	var rx := RegEx.new()
	rx.compile("(?m)^theme_override_font_sizes/font_size = (\\d+)")
	for m in rx.search_all(text):
		out.append(int(m.get_string(1)))
	return out

func _tres_rungs() -> Array[int]:
	var out: Array[int] = []
	var text := _read(THEME_TRES)
	var rx := RegEx.new()
	rx.compile("(?m)^font_(caption|small|body|label|title|display) = (\\d+)")
	for m in rx.search_all(text):
		out.append(int(m.get_string(2)))
	return out

func _read(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	return f.get_as_text() if f != null else ""

func _walk(root_path: String, suffix: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(root_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name.begins_with("."):
			name = dir.get_next()
			continue
		var full := root_path.path_join(name)
		if dir.current_is_dir():
			if name != "tests" and name != "addons":
				out.append_array(_walk(full, suffix))
		elif name.ends_with(suffix):
			out.append(full)
		name = dir.get_next()
	dir.list_dir_end()
	return out
