## test_ui_theme - the UI token set and the theme it builds.
##
## The point of the theme is that a Control which styles NOTHING still looks
## like the game. These legs assert that inheritance, the state coverage, the
## two rules a designer can break from data (a scale that does not climb, a
## malformed record), and that the player's reduce-motion toggle is honoured.
##
## Inheritance is asserted AFTER a frame inside the real tree: a Control's
## theme lookup is only resolved once the tree has entered, so asserting it in
## `_init()` reads the engine default and passes for the wrong reason.
extends SceneTree

const UIStyles = preload("res://ui/components/ui_styles.gd")
# UITheme and UIThemeData are global class_names; a same-named const here
# would shadow them and the parser could not resolve their members.

var _passed := 0
var _failed := 0

func _init() -> void:
	_test_schema_defaults()
	_test_scale_is_a_ladder()
	_test_bad_record_is_refused()
	_test_button_states()
	_test_variations_exist()
	_test_text_resolves()
	_test_factories_read_the_tokens()
	_test_spacing_ladder()

	# --- inside the tree ------------------------------------------------
	var host := Control.new()
	host.theme = UITheme.build()
	get_root().add_child(host)
	var label := Label.new()
	host.add_child(label)
	var button := Button.new()
	host.add_child(button)
	var caption := Label.new()
	caption.theme_type_variation = "CaptionLabel"
	host.add_child(caption)
	var panel := PanelContainer.new()
	panel.theme_type_variation = "CardPanel"
	host.add_child(panel)
	await process_frame

	_test_inheritance(label, button, caption, panel)
	_test_ensure_theme()
	_test_reduce_motion()
	_test_scrim()
	_test_panel_surface()
	host.queue_free()

	print("test_ui_theme: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)

func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		_passed += 1
		print("  ok    %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])
	else:
		_failed += 1
		print("  FAIL  %s%s" % [name, ("  (" + detail + ")") if detail != "" else ""])

func _test_schema_defaults() -> void:
	var data = UIThemeData.new()
	_check("schema defaults validate", data.validate().is_empty(), ", ".join(data.validate()))
	_check("six rungs, low to high", data.font_steps() == [10, 12, 14, 16, 18, 24], str(data.font_steps()))
	_check("unknown step falls back to body", data.font_size("nope") == data.font_body)
	_check("unknown space falls back to md", data.space("nope") == data.space_md)

func _test_scale_is_a_ladder() -> void:
	var data = UIThemeData.new()
	data.font_title = 11
	var problems: PackedStringArray = data.validate()
	_check("a scale that does not climb is refused", not problems.is_empty(),
		problems[0] if problems.size() > 0 else "no problem reported")
	var zeroed = UIThemeData.new()
	zeroed.font_body = 0
	_check("a zero size is refused", not zeroed.validate().is_empty())

func _test_bad_record_is_refused() -> void:
	var broken = UIThemeData.new()
	broken.font_display = 2
	var theme: Theme = UITheme.build(broken)
	_check("a refused record builds the schema defaults",
		theme.get_font_size("font_size", "Label") == UIThemeData.new().font_body,
		str(theme.get_font_size("font_size", "Label")))

func _test_button_states() -> void:
	var data = UIThemeData.new()
	var theme: Theme = UITheme.build(data)
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var box := theme.get_stylebox(state, "Button")
		_check("Button.%s is styled" % state, box is StyleBoxFlat, box.get_class() if box else "null")
	var normal: StyleBoxFlat = theme.get_stylebox("normal", "Button") as StyleBoxFlat
	_check("Button inherits the md radius", normal.corner_radius_top_left == data.radius_md,
		str(normal.corner_radius_top_left))
	_check("Button text is the label rung",
		theme.get_font_size("font_size", "Button") == data.font_size("label"))

func _test_variations_exist() -> void:
	var theme: Theme = UITheme.build(UIThemeData.new())
	for type_name in UITheme.BUTTON_VARIATIONS:
		_check("%s is a Button variation" % type_name,
			theme.get_type_variation_base(type_name) == "Button", theme.get_type_variation_base(type_name))
	for type_name in UITheme.LABEL_VARIATIONS:
		_check("%s is a Label variation" % type_name,
			theme.get_type_variation_base(type_name) == "Label", theme.get_type_variation_base(type_name))
	for type_name in UITheme.PANEL_VARIATIONS:
		_check("%s is a PanelContainer variation" % type_name,
			theme.get_type_variation_base(type_name) == "PanelContainer", theme.get_type_variation_base(type_name))
	var primary: StyleBoxFlat = theme.get_stylebox("normal", "PrimaryButton") as StyleBoxFlat
	_check("PrimaryButton carries the brand green", primary.bg_color == UIStyles.COLORS.accent_green)

func _test_text_resolves() -> void:
	var theme: Theme = UITheme.build(UIThemeData.new())
	var data = UIThemeData.new()
	_check("TooltipLabel uses the small rung",
		theme.get_font_size("font_size", "TooltipLabel") == data.font_size("small"))
	_check("LineEdit uses the body rung",
		theme.get_font_size("font_size", "LineEdit") == data.font_size("body"))
	_check("TitleLabel uses the title rung",
		theme.get_font_size("font_size", "TitleLabel") == data.font_size("title"))

## The factories used to carry their own radius/padding literals while the
## theme carried a second copy, so a menu button and a HUD button disagreed.
## Both read the token record now, and the CTA is a variation.
func _test_factories_read_the_tokens() -> void:
	var data = UIThemeData.new()
	var panel := UIStyles.create_panel_style()
	_check("the panel factory uses the lg radius", panel.corner_radius_top_left == data.radius_lg,
		str(panel.corner_radius_top_left))
	_check("the panel factory pads by the lg space",
		int(panel.content_margin_left) == data.space_lg,
		str(panel.content_margin_left))
	var chip := UIStyles.create_overlay_button_style()
	_check("the chip factory uses the sm radius", chip.corner_radius_top_left == data.radius_sm,
		str(chip.corner_radius_top_left))
	_check("the chip factory is translucent at the authored alpha",
		absf(chip.bg_color.a - data.overlay_alpha) < 0.001, "a=%.2f" % chip.bg_color.a)

	var cta := Button.new()
	UIStyles.apply_cta_button(cta)
	_check("the CTA is the PrimaryButton variation, not a private stylebox",
		cta.theme_type_variation == "PrimaryButton", cta.theme_type_variation)
	_check("the CTA no longer carries a hand-built normal stylebox",
		not cta.has_theme_stylebox_override("normal"))
	cta.free()

## A screen built before the HUD must still get the one theme.
func _test_ensure_theme() -> void:
	var host := Control.new()
	get_root().add_child(host)
	var saved: Theme = get_root().theme
	get_root().theme = null
	UIStyles.ensure_theme(host)
	_check("ensure_theme attaches the one theme to a bare root", get_root().theme != null)
	get_root().theme = saved
	host.queue_free()

func _test_inheritance(label: Label, button: Button, caption: Label, panel: PanelContainer) -> void:
	var data = UIThemeData.new()
	_check("a bare Label inherits the body rung",
		label.get_theme_font_size("font_size") == data.font_body,
		str(label.get_theme_font_size("font_size")))
	_check("a bare Button inherits the label rung",
		button.get_theme_font_size("font_size") == data.font_size("label"),
		str(button.get_theme_font_size("font_size")))
	_check("a bare Button inherits a stylebox", button.get_theme_stylebox("normal") is StyleBoxFlat)
	_check("CaptionLabel resolves to the caption rung",
		caption.get_theme_font_size("font_size") == data.font_size("caption"),
		str(caption.get_theme_font_size("font_size")))
	_check("CardPanel inherits the panel stylebox", panel.get_theme_stylebox("panel") is StyleBoxFlat)

func _test_reduce_motion() -> void:
	# The settings panel's toggle writes this account setting; before the fix
	# nothing read it and every tween animated anyway.
	var config = get_root().get_node_or_null("PlayerConfig")
	if config == null:
		print("  skip  reduce-motion toggle (no PlayerConfig in this context)")
		return
	var previous = config.get_account_setting("reduce_motion", false)
	config.set_account_setting("reduce_motion", true, false)
	_check("the player's reduce-motion toggle is honoured", UIStyles.is_reduce_motion_enabled())
	_check("reduce motion collapses an animation to zero",
		UIStyles.get_animation_duration(0.3) == 0.0,
		str(UIStyles.get_animation_duration(0.3)))
	var node := Node.new()
	get_root().add_child(node)
	var tween: Tween = UIStyles.create_accessible_tween(node, 0.3)
	_check("the reduce-motion tween is flagged to skip", tween.get_meta("ui_reduce_motion", false) == true)
	tween.kill()
	node.queue_free()
	config.set_account_setting("reduce_motion", previous, false)
	_check("the toggle restores", UIStyles.get_animation_duration(0.3) == 0.3 or previous == true)

## One authored alpha is the only veil the game owns. A site that wants a
## softer one derives it with a weight (a bar's trough is half a scrim); a
## site that wants a darker one gets high contrast. Nothing else authors a
## black-with-alpha rectangle.
func _test_scrim() -> void:
	var data: UIThemeData = UIThemeData.new()
	_check("the schema authors one scrim alpha in (0, 1]",
		data.scrim_alpha > 0.0 and data.scrim_alpha <= 1.0, str(data.scrim_alpha))
	var opaque: UIThemeData = UIThemeData.new()
	opaque.scrim_alpha = 1.5
	_check("a scrim alpha above 1 is refused", not opaque.validate().is_empty())
	var clear: UIThemeData = UIThemeData.new()
	clear.scrim_alpha = 0.0
	_check("a zero scrim is refused (an invisible veil is a bug, not a choice)",
		not clear.validate().is_empty())

	var authored: float = UIStyles._tokens().scrim_alpha
	var veil: Color = UIStyles.scrim()
	_check("scrim() is black at the authored alpha",
		veil.r == 0.0 and veil.g == 0.0 and veil.b == 0.0 and is_equal_approx(veil.a, authored),
		str(veil.a))
	_check("a weight derives a softer veil from the SAME alpha (a bar's trough is half)",
		is_equal_approx(UIStyles.scrim(0.5).a, authored * 0.5), str(UIStyles.scrim(0.5).a))

	var config = get_root().get_node_or_null("PlayerConfig")
	if config == null:
		print("  skip  the high-contrast veil (no PlayerConfig in this context)")
	else:
		var previous = config.get_account_setting("high_contrast", false)
		config.set_account_setting("high_contrast", true, false)
		_check("the player's high-contrast toggle is honoured", UIStyles.is_high_contrast_enabled())
		_check("high contrast deepens the veil by the authored gain",
			is_equal_approx(UIStyles.scrim().a,
				minf(1.0, authored * UIStyles.SCRIM_HIGH_CONTRAST_GAIN)),
			str(UIStyles.scrim().a))
		config.set_account_setting("high_contrast", previous, false)
		_check("the high-contrast toggle restores",
			is_equal_approx(UIStyles.scrim().a, authored) or previous == true)

	# The scanner must still see a hand-set veil before its verdict is trusted.
	_check("the veil scanner detects a hand-set dim",
		_scrim_literals("dim.color = Color(0, 0, 0, 0.55)").size() == 1)
	_check("a text outline is not a veil",
		_scrim_literals('label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))').is_empty())

	var offenders: Array[String] = []
	for path in _walk("res://ui", ".gd"):
		if path.get_file() == "ui_styles.gd":
			continue
		for px in _scrim_literals(_read(path)):
			offenders.append("%s (%s)" % [path.get_file(), px])
	_check("no ui script hand-authors a veil", offenders.is_empty(), str(offenders))

## The panel surface: one stylebox factory that pads, one heading variation,
## and one header row. A panel that copies any of them is the drift.
func _test_panel_surface() -> void:
	var data = UIThemeData.new()

	var panel_style: StyleBoxFlat = UIStyles.create_panel_style()
	_check("a panel is padded by the token, not flush against its border",
		int(panel_style.content_margin_left) == data.space_lg,
		str(panel_style.content_margin_left))
	_check("a panel inherits the lg radius",
		panel_style.corner_radius_top_left == data.radius_lg,
		str(panel_style.corner_radius_top_left))

	var tight: StyleBoxFlat = UIStyles.create_panel_style(
		UIStyles.COLORS.background_dark, UIStyles.COLORS.border, 1, "sm", "xs")
	_check("a tighter panel says a rung, not a pixel",
		tight.corner_radius_top_left == data.radius_sm
			and int(tight.content_margin_left) == data.space_xs,
		"%d / %d" % [tight.corner_radius_top_left, int(tight.content_margin_left)])

	var theme := UITheme.build()
	_check("a panel heading is the TitleLabel variation",
		theme.get_font_size("font_size", "TitleLabel") == data.font_size("title"))
	_check("a panel heading is the accent, so gold is not re-invented per panel",
		theme.get_color("font_color", "TitleLabel") == UIStyles.COLORS.accent_gold)

	var surface := UIPanel.new()
	var row := surface.create_header_row("Guild Management")
	var title := row.get_node_or_null("Title") as Label
	var close_btn := row.get_node_or_null("CloseButton") as Button
	_check("the header row carries a Title label", title != null)
	_check("the header title takes the variation and paints nothing itself",
		title != null and title.theme_type_variation == "TitleLabel"
			and not title.has_theme_font_size_override("font_size")
			and not title.has_theme_color_override("font_color"),
		title.theme_type_variation if title else "no title")
	_check("the header close button is the accessible one, not a bare Button",
		close_btn != null and close_btn.tooltip_text != ""
			and close_btn.custom_minimum_size == Vector2(36, 36))
	surface.free()

	# One box per panel: the content helper hands back the SAME Main the header
	# pass fills, instead of adding a sibling "Content" box beside it.
	var boxed := UIPanel.new()
	boxed.name = "BoxProbe"
	var panel_node := boxed._setup_base_panel()
	var main_node := panel_node.get_node_or_null("Main")
	var content_node := boxed.add_content_to_panel(panel_node)
	_check("add_content_to_panel returns the panel's Main",
			content_node != null and content_node == main_node,
			content_node.name if content_node else "null")
	_check("the content helper adds no second box",
			panel_node.get_node_or_null("Content") == null
					and panel_node.get_child_count() == 1,
			str(panel_node.get_child_count()))
	_check("get_content reads the same box", boxed.get_content() == main_node)
	boxed.free()

	# The scanner must see a hand-built header before its verdict is trusted.
	_check("the header scanner detects a hand-built row",
		_hand_built_headers("var header := HBoxContainer.new()\n\theader.name = \"Header\"\n") == 1)
	_check("the header scanner accepts the shared row",
		_hand_built_headers("var header := create_header_row(\"Trade\")\n") == 0)

	var offenders: Array[String] = []
	for path in _walk("res://ui", ".gd"):
		if not _read(path).contains('extends "res://ui/components/ui_panel.gd"'):
			continue
		var n := _hand_built_headers(_read(path))
		if n > 0:
			offenders.append("%s (%d)" % [path.get_file(), n])
	_check("no UIPanel subclass builds its own header row", offenders.is_empty(), str(offenders))

## The spacing ladder: the same leak the type gate closed, one axis over. The
## token record owns five steps; a layout that needs a gap reads
## `UIStyles.space()` instead of writing the pixel, and the scan fails on the
## literal. Comment lines are skipped: a doc naming the old number is history.
func _test_spacing_ladder() -> void:
	var data = UIThemeData.new()
	var steps: Array[int] = data.space_steps()
	_check("the spacing ladder has five steps", steps.size() == 5, str(steps))
	var climbs := true
	for i in range(1, steps.size()):
		if steps[i] <= steps[i - 1]:
			climbs = false
	_check("the spacing ladder climbs", climbs, str(steps))
	_check("space() reads the authored record", UIStyles.space("lg") == data.space_lg,
			str(UIStyles.space("lg")))
	_check("an unknown space falls back to md", UIStyles.space("nope") == data.space_md)
	_check("snap_space() ties climb, so a snapped gap is never tighter",
			UIStyles.snap_space(6) == data.space_sm and UIStyles.snap_space(10) == data.space_md
					and UIStyles.snap_space(1) == data.space_xs,
			"%d/%d/%d" % [UIStyles.snap_space(6), UIStyles.snap_space(10), UIStyles.snap_space(1)])

	# The scanner must see a literal gap before its verdict is trusted.
	_check("the gap scanner detects a literal separation",
			_gap_literals("box.add_theme_constant_override(\"separation\", 10)\n") == 1)
	_check("the gap scanner accepts a rung",
			_gap_literals("box.add_theme_constant_override(\"separation\", UIStyles.space(\"md\"))\n") == 0)
	_check("the gap scanner ignores a comment",
			_gap_literals("# a separation of 10 was the old way\n") == 0)

	var offenders: Array[String] = []
	for root in ["res://ui", "res://core"]:
		for path in _walk(root, ".gd"):
			var n := _gap_literals(_read(path))
			if n > 0:
				offenders.append("%s (%d)" % [path.get_file(), n])
	_check("every gap in the UI is a rung", offenders.is_empty(), str(offenders))


## A `separation`/`margin_*` theme constant set to a literal that is not a rung.
func _gap_literals(text: String) -> int:
	var rungs: Array[int] = UIThemeData.new().space_steps()
	var rx := RegEx.new()
	rx.compile("add_theme_constant_override\\(\"(?:separation|margin_[a-z]+)\",\\s*(\\d+)\\)")
	var n := 0
	for m in rx.search_all(text):
		var line_start := text.rfind("\n", m.get_start()) + 1
		var line := text.substr(line_start, m.get_start() - line_start)
		if line.strip_edges().begins_with("#"):
			continue
		if not rungs.has(int(m.get_string(1))):
			n += 1
	return n


## A `HBoxContainer` that becomes the "Header" node: the copy-paste that gave
## eleven panels a plain Button for the X.
func _hand_built_headers(text: String) -> int:
	var rx := RegEx.new()
	rx.compile("HBoxContainer\\.new\\(\\)\\s*\\n\\s*\\w+\\.name = \"Header\"")
	return rx.search_all(text).size()

func _scrim_literals(text: String) -> Array[String]:
	var out: Array[String] = []
	var rx := RegEx.new()
	rx.compile("Color\\(\\s*0(?:\\.0)?,\\s*0(?:\\.0)?,\\s*0(?:\\.0)?,\\s*(0\\.\\d+)\\s*\\)")
	for m in rx.search_all(text):
		var line_start := text.rfind("\n", m.get_start()) + 1
		var line_end := text.find("\n", m.get_start())
		var line := text.substr(line_start, (line_end if line_end >= 0 else text.length()) - line_start)
		if line.contains("outline") or line.contains("shadow"):
			continue
		out.append(m.get_string(1))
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
