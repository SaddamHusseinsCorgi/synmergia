## test_ui_buttons - the button law: one theme vocabulary, one HUD chip.
##
## The theme already knows five button kinds (default, PrimaryButton,
## DangerButton, GhostButton, TabButton). What kept breaking was the door: a
## script would build its own StyleBoxFlat and install it on a Button, so the
## same "red means destructive" idea was authored as a bg colour here and a
## border there. This gate makes the door the only way in.
##
## Two rules:
##   * an `add_theme_stylebox_override("normal"/"hover"/"pressed")` call in
##     `ui/` must pass a FACTORY (`UIStyles.create_*` / `UIStyles.apply_*`),
##     or carry a `# ui-button-exempt: <reason>` marker (a circular drag
##     handle is a touch target, not a button);
##   * every `theme_type_variation` string is one the theme registers -- a
##     typo there fails silently at runtime (the Control just keeps the
##     default look), which is exactly the drift this pass removes.
extends SceneTree

const UI_ROOT := "res://ui"
const HELPER_FILE := "ui_styles.gd"
const MARKER := "ui-button-exempt"
const OVERRIDES := [
	"add_theme_stylebox_override(\"normal\"",
	"add_theme_stylebox_override(\"hover\"",
	"add_theme_stylebox_override(\"pressed\"",
]

var _passed := 0
var _failed := 0

func _init() -> void:
	_test_scanner()
	_test_variation_vocabulary()
	_test_tree()
	_test_live_chip()
	print("test_ui_buttons: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)

func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passed += 1
		print("  ok    %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])
	else:
		_failed += 1
		print("  FAIL  %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])

## Every violation of the button law in `text`, as "line N: <line>".
func _hand_built_buttons(text: String, file: String) -> Array[String]:
	var out: Array[String] = []
	if file == HELPER_FILE:
		return out
	var lines := text.split("\n")
	for i in lines.size():
		var line: String = lines[i]
		var hit := false
		for needle in OVERRIDES:
			if line.contains(needle):
				hit = true
				break
		if not hit:
			continue
		if line.contains("UIStyles.create_") or line.contains("UIStyles.apply_"):
			continue
		if _exempted(lines, i):
			continue
		out.append("line %d: %s" % [i + 1, line.strip_edges()])
	return out

## The marker must carry a reason, and it exempts the contiguous block it
## starts: a chip installs normal/hover/pressed/focus in four adjacent lines,
## and stating the reason once above the block is the point of the block.
func _exempted(lines: PackedStringArray, index: int) -> bool:
	var at := index
	var looked := 0
	while at >= 0 and looked < 10:
		var line: String = lines[at]
		if line.strip_edges() == "" and at != index:
			return false
		var marker_at := line.find(MARKER)
		if marker_at != -1:
			var reason := line.substr(marker_at + MARKER.length()).strip_edges()
			reason = reason.trim_prefix(":").strip_edges()
			return reason != ""
		at -= 1
		looked += 1
	return false

func _test_scanner() -> void:
	var hand := "btn.add_theme_stylebox_override(\"normal\", style)"
	_check("the scanner detects a hand-built button stylebox",
			_hand_built_buttons(hand, "x.gd").size() == 1)
	_check("the scanner accepts the overlay chip factory",
			_hand_built_buttons("UIStyles.apply_overlay_button(btn)", "x.gd").is_empty())
	_check("the scanner accepts a panel factory on a caption",
			_hand_built_buttons("lbl.add_theme_stylebox_override(\"normal\", UIStyles.create_panel_style())", "x.gd").is_empty())
	_check("the scanner accepts a marked exemption",
			_hand_built_buttons("# ui-button-exempt: circular drag handle\n" + hand, "x.gd").is_empty())
	_check("an exemption with no reason is still a violation",
			_hand_built_buttons("# ui-button-exempt\n" + hand, "x.gd").size() == 1)
	_check("the scanner ignores the factory's own file",
			_hand_built_buttons(hand, HELPER_FILE).is_empty())

func _test_variation_vocabulary() -> void:
	var theme_script := load("res://core/ui/ui_theme.gd")
	var known: Array = []
	known.append_array(theme_script.BUTTON_VARIATIONS)
	known.append_array(theme_script.LABEL_VARIATIONS)
	known.append_array(theme_script.PANEL_VARIATIONS)
	var bad: Array[String] = []
	var used := 0
	for path in _walk(UI_ROOT, ".gd"):
		for name in _variations(_read(path)):
			used += 1
			if not known.has(name):
				bad.append("%s: %s" % [path.get_file(), name])
	_check("every theme_type_variation is one the theme registers",
			bad.is_empty(), "%d sites, %s" % [used, ", ".join(bad)] if not bad.is_empty() else "%d sites" % used)

func _variations(text: String) -> Array[String]:
	var out: Array[String] = []
	for line in text.split("\n"):
		var at := line.find("theme_type_variation = \"")
		if at == -1:
			continue
		var rest := line.substr(at + "theme_type_variation = \"".length())
		var close := rest.find("\"")
		if close > 0:
			out.append(rest.substr(0, close))
	return out

func _test_tree() -> void:
	var offenders: Array[String] = []
	for path in _walk(UI_ROOT, ".gd"):
		for hit in _hand_built_buttons(_read(path), path.get_file()):
			offenders.append("%s %s" % [path.get_file(), hit])
	_check("no UI script builds a button stylebox by hand",
			offenders.is_empty(), "" if offenders.is_empty() else ", ".join(offenders))

func _test_live_chip() -> void:
	var styles = load("res://ui/components/ui_styles.gd")
	var btn := Button.new()
	styles.apply_overlay_button(btn, styles.COLORS.accent_gold, 2, "sm", "xs")
	var normal := btn.get_theme_stylebox("normal") as StyleBoxFlat
	var hover := btn.get_theme_stylebox("hover") as StyleBoxFlat
	var pressed := btn.get_theme_stylebox("pressed") as StyleBoxFlat
	_check("the chip installs all four states",
			normal != null and hover != null and pressed != null
			and btn.get_theme_stylebox("focus") != null)
	_check("the chip is translucent at the authored alpha",
			normal != null and absf(normal.bg_color.a - styles._tokens().overlay_alpha) < 0.001,
			"a=%.2f" % (normal.bg_color.a if normal != null else -1.0))
	_check("the chip carries the accent border",
			normal != null and normal.border_color.is_equal_approx(styles.COLORS.accent_gold)
			and normal.border_width_left == 2)
	_check("hover is denser than rest, pressed is the accent",
			normal != null and hover != null and pressed != null
			and hover.bg_color.a > normal.bg_color.a
			and pressed.bg_color.is_equal_approx(styles.COLORS.accent_gold.darkened(0.35)))
	btn.free()

func _walk(dir: String, ext: String) -> Array[String]:
	var out: Array[String] = []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if name.begins_with("."):
			name = d.get_next()
			continue
		var path := dir.path_join(name)
		if d.current_is_dir():
			out.append_array(_walk(path, ext))
		elif name.ends_with(ext):
			out.append(path)
		name = d.get_next()
	d.list_dir_end()
	return out

func _read(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var text := f.get_as_text()
	f.close()
	return text
