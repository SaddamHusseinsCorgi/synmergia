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
##
## And the wider door it opens: NO `StyleBoxFlat` is built anywhere in `ui/`
## outside `ui_styles.gd`. A hand-built box is a shape no other surface can
## see; the factory file is the one place shapes are authored. A bar is the
## other half of the surface -- its trough and fill are the theme's, and a
## site passes only the fill colour (`UIStyles.apply_bar_styles`).
extends SceneTree

const UI_ROOT := "res://ui"
const HELPER_FILE := "ui_styles.gd"
const MARKER := "ui-button-exempt"
const SURFACE_MARKER := "ui-surface-exempt"
const STYLEBOX := "StyleBoxFlat.new()"
const OVERRIDES := [
	"add_theme_stylebox_override(\"normal\"",
	"add_theme_stylebox_override(\"hover\"",
	"add_theme_stylebox_override(\"pressed\"",
]

var _passed := 0
var _failed := 0

func _init() -> void:
	_test_scanner()
	_test_stylebox_door()
	_test_variation_vocabulary()
	_test_tree()
	_test_no_hand_built_styleboxes()
	_test_live_chip()
	_test_tabs()
	await _test_live_category_row()
	_test_bars()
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
func _exempted(lines: PackedStringArray, index: int, marker: String = MARKER) -> bool:
	var at := index
	var looked := 0
	while at >= 0 and looked < 10:
		var line: String = lines[at]
		if line.strip_edges() == "" and at != index:
			return false
		var marker_at := line.find(marker)
		if marker_at != -1:
			var reason := line.substr(marker_at + marker.length()).strip_edges()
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

## The whole surface: a StyleBoxFlat built outside the factory file is a shape
## nobody else can reuse. Zero sites, and the scanner is self-tested first so a
## clean run means something.
func _test_stylebox_door() -> void:
	var hand := "var style := StyleBoxFlat.new()"
	_check("the stylebox scanner detects a hand-built box",
			_styleboxes(hand, "x.gd").size() == 1)
	_check("the stylebox scanner accepts the factory file",
			_styleboxes(hand, HELPER_FILE).is_empty())
	_check("a marked surface exemption is allowed",
			_styleboxes("# ui-surface-exempt: an engine-drawn ghost\n" + hand, "x.gd").is_empty())
	var reasonless := _styleboxes("# ui-surface-exempt\n" + hand, "x.gd")
	_check("a surface exemption with no reason is a violation",
			reasonless.size() == 1, "n=%d" % reasonless.size())

func _styleboxes(text: String, file: String) -> Array[String]:
	var out: Array[String] = []
	if file == HELPER_FILE:
		return out
	var lines := text.split("\n")
	for i in lines.size():
		if not lines[i].contains(STYLEBOX):
			continue
		if _exempted(lines, i, SURFACE_MARKER):
			continue
		out.append("line %d: %s" % [i + 1, lines[i].strip_edges()])
	return out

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

func _test_no_hand_built_styleboxes() -> void:
	var offenders: Array[String] = []
	for path in _walk(UI_ROOT, ".gd"):
		for hit in _styleboxes(_read(path), path.get_file()):
			offenders.append("%s %s" % [path.get_file(), hit])
	_check("no UI script builds a StyleBoxFlat outside the factory file",
			offenders.is_empty(), "" if offenders.is_empty() else ", ".join(offenders))

## One tab row: the buttons are the theme's TabButton, one ButtonGroup makes
## the selection exclusive, and no panel paints the active stop itself. Before
## this, every tab bar was hand-built and re-coloured the active tab, so the
## variation was registered but never used by a factory.
func _test_tabs() -> void:
	var styles = load("res://ui/components/ui_styles.gd")
	var btn: Button = styles.create_tab_button("Buy")
	_check("a tab is the TabButton variation", btn.theme_type_variation == "TabButton",
			str(btn.theme_type_variation))
	_check("a tab is a toggle with a hit-sized stop",
			btn.toggle_mode and btn.custom_minimum_size.x > 0,
			"min_x=%d" % int(btn.custom_minimum_size.x))
	_check("a tab paints no colour of its own (the variation does)",
			not btn.has_theme_color_override("font_color")
					and not btn.has_theme_color_override("font_pressed_color"))
	btn.free()

	var picked: Array = []
	var row: HBoxContainer = styles.create_tab_row([
		{"id": 7, "name": "One"},
		{"id": 9, "name": "Two"}
	], func(tab_id): picked.append(tab_id))
	var first := row.get_node("Tab0") as Button
	var second := row.get_node("Tab1") as Button
	_check("the row starts on the first tab",
			first.button_pressed and not second.button_pressed)
	_check("both tabs share one ButtonGroup, so two can never be lit",
			first.button_group != null and first.button_group == second.button_group)
	second.button_pressed = true
	_check("pressing a tab unpresses the other",
			second.button_pressed and not first.button_pressed)
	second.pressed.emit()
	_check("the row binds each tab's id", picked == [9], str(picked))
	row.free()

	# The scanner must see a private copy before its verdict is trusted.
	_check("the tab-factory scanner detects a private copy",
			_private_tab_factory("func _create_tab_button(text: String, id: int) -> Button:\n") == 1)
	_check("the tab-factory scanner accepts the shared factory",
			_private_tab_factory("var btn := UIStyles.create_tab_button(\"Buy\")\n") == 0)
	var offenders: Array[String] = []
	for path in _walk(UI_ROOT, ".gd"):
		if path.get_file() == HELPER_FILE:
			continue
		if _private_tab_factory(_read(path)) > 0:
			offenders.append(path.get_file())
	_check("no panel keeps a private tab factory", offenders.is_empty(), str(offenders))


## A private copy of the tab factory: a `func ...tab_button(...)`. The one in
## `character_panel` is why that panel still painted its own tab colours after
## the variation existed -- a second copy of a thing that had a home.
func _private_tab_factory(text: String) -> int:
	var rx := RegEx.new()
	rx.compile("func [a-z_]*tab_button\\s*\\(")
	return rx.search_all(text).size()

## The achievement panel's filter bar is a row now. It used to leave EVERY
## pressed tab lit: the click handler refreshed the list and nothing un-pressed
## the previous category, so two categories stayed gold at once.
func _test_live_category_row() -> void:
	var panel = load("res://ui/social/achievement_ui.gd").new()
	get_root().add_child(panel)
	await process_frame
	var bar: Node = panel.find_child("FilterBar", true, false)
	if bar == null:
		_check("the achievement panel builds its filter bar", false, "no FilterBar")
		panel.queue_free()
		return
	var buttons: Array[Button] = []
	for child in bar.find_children("*", "Button", true, false):
		buttons.append(child as Button)
	_check("the achievement filter bar is a row of tabs",
			buttons.size() >= 2 and buttons[0].theme_type_variation == "TabButton",
			"%d buttons, %s" % [buttons.size(), buttons[0].theme_type_variation if buttons.size() > 0 else "-"])
	_check("one group owns the selection",
			buttons.size() >= 2 and buttons[0].button_group != null
					and buttons[0].button_group == buttons[1].button_group)
	var lit := 0
	for b in buttons:
		if b.button_pressed:
			lit += 1
	_check("exactly one category starts lit", lit == 1, str(lit))
	buttons[1].button_pressed = true
	lit = 0
	for b in buttons:
		if b.button_pressed:
			lit += 1
	_check("picking another category unpresses the first", lit == 1, str(lit))
	panel.queue_free()


## A bar's shape is the theme's, so an unstyled bar is already consistent --
## eleven of the fifteen HUD bars used to inherit Godot's stock grey/blue.
func _test_bars() -> void:
	var theme_script := load("res://core/ui/ui_theme.gd")
	var data = load("res://core/schemas/ui_theme_data.gd").new()
	var theme: Theme = theme_script.build(data)
	var trough := theme.get_stylebox("background", "ProgressBar") as StyleBoxFlat
	var fill := theme.get_stylebox("fill", "ProgressBar") as StyleBoxFlat
	_check("the theme styles a bar's trough and fill",
			trough != null and fill != null)
	_check("both carry the sm radius",
			trough != null and fill != null
			and trough.corner_radius_top_left == data.radius_sm
			and fill.corner_radius_top_left == data.radius_sm,
			str(trough.corner_radius_top_left if trough != null else -1))

	var styles = load("res://ui/components/ui_styles.gd")
	var bar := ProgressBar.new()
	styles.apply_bar_styles(bar, styles.COLORS.error)
	var got := bar.get_theme_stylebox("fill") as StyleBoxFlat
	_check("apply_bar_styles sets the fill colour",
			got != null and got.bg_color.is_equal_approx(styles.COLORS.error))
	_check("apply_bar_styles leaves the themed trough alone",
			not bar.has_theme_stylebox_override("background"))
	styles.apply_bar_styles(bar, styles.COLORS.info, Color(0, 0, 0, 0.5))
	_check("a bar that needs its own trough overrides it",
			bar.has_theme_stylebox_override("background"))
	bar.free()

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
