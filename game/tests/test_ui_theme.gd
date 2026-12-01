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

## The hand-built factories used to carry their own radius/padding literals
## while the theme carried a second copy, so a menu button and a HUD button
## disagreed. Both read the token record now, and the CTA is a variation.
func _test_factories_read_the_tokens() -> void:
	var data = UIThemeData.new()
	var styles: Dictionary = UIStyles.create_button_style()
	var normal: StyleBoxFlat = styles["normal"]
	_check("a factory stylebox uses the md radius", normal.corner_radius_top_left == data.radius_md,
		str(normal.corner_radius_top_left))
	_check("a factory stylebox uses the md padding",
		int(normal.content_margin_left) == data.space_md,
		str(normal.content_margin_left))

	var cta := Button.new()
	UIStyles.apply_cta_button(cta, 30)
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
