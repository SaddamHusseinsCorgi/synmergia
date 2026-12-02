## test_ui_motion - every animation in the UI is either reduce-motion aware
## or says in one line why it must keep real time.
##
## `create_accessible_tween` collapses a one-shot animation to a single frame
## under the player's reduce-motion setting. It is the wrong tool for three
## things, and those are the only exemptions allowed here:
##
##   * a LOOPING pulse -- speeding it up only spins it, so it is never started;
##   * a DWELL -- how long a toast or a popup rests before it goes away is
##     reading time, not motion, and collapsing it would hide information;
##   * a TIMER or a READOUT -- a 50 ms scheduling tick, or a bar that reports
##     how much lifetime is left.
##
## The exemption is a `# ui-motion-exempt: <reason>` marker on the line or the
## two above it, so a new raw tween is a deliberate act with a stated reason.
extends SceneTree

const UIStyles = preload("res://ui/components/ui_styles.gd")
const UI_ROOT := "res://ui"
const HELPER_FILE := "ui_styles.gd"
const MARKER := "ui-motion-exempt"

var _passed := 0
var _failed := 0

func _init() -> void:
	_test_scanner()
	_test_tree()
	print("test_ui_motion: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)

func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passed += 1
		print("  ok    %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])
	else:
		_failed += 1
		print("  FAIL  %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])

## The matcher must see a violation before its "0 violations" verdict counts.
func _test_scanner() -> void:
	_check("the scanner detects a raw tween",
		_raw_tweens("var t := node.create_tween()", "x.gd").size() == 1)
	_check("the scanner accepts the accessible helper",
		_raw_tweens("var t := UIStyles.create_accessible_tween(node, 0.2)", "x.gd").is_empty())
	_check("the scanner accepts a marked exemption",
		_raw_tweens("# ui-motion-exempt: dwell\nvar t := node.create_tween()", "x.gd").is_empty())
	_check("an exemption with no reason is still a violation",
		_raw_tweens("# ui-motion-exempt\nvar t := node.create_tween()", "x.gd").size() == 1)
	_check("the scanner ignores the helper's own file",
		_raw_tweens("var t := node.create_tween()", HELPER_FILE).is_empty())

func _test_tree() -> void:
	var offenders: Array[String] = []
	var accessible := 0
	for path in _walk(UI_ROOT, ".gd"):
		var text := _read(path)
		var file := path.get_file()
		for hit in _raw_tweens(text, file):
			offenders.append(hit)
		accessible += text.count("create_accessible_tween(")
	_check("no ui script starts a raw tween without a stated reason",
		offenders.is_empty(), ", ".join(offenders))
	_check("the UI routes motion through the accessible helper",
		accessible >= 10, "%d call sites" % accessible)

## A raw `create_tween()` with no reasoned `ui-motion-exempt: ...` marker on
## its line or the two lines above it.
func _raw_tweens(text: String, file: String) -> Array[String]:
	var out: Array[String] = []
	if file == HELPER_FILE:
		return out
	var lines := text.split("\n")
	for i in lines.size():
		var line := lines[i]
		if not line.contains(".create_tween()") or line.contains("create_accessible_tween"):
			continue
		var marked := false
		for back in range(0, 3):
			if i - back >= 0 and _reasoned(lines[i - back]):
				marked = true
				break
		if not marked:
			out.append("%s:%d" % [file, i + 1])
	return out

## The marker only counts with a reason after the colon: a bare
## `ui-motion-exempt` is not a decision anybody can review.
func _reasoned(line: String) -> bool:
	var at := line.find(MARKER)
	if at < 0:
		return false
	return line.substr(at + MARKER.length()).strip_edges().begins_with(":")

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
