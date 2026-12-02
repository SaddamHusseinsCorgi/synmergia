## UITheme - builds the one Theme every Control inherits.
##
## Why this exists: the game had a style GUIDE (`UIStyles`) but no style
## ENFORCEMENT. 205 `Button.new()` calls, 35 of which styled themselves; 16
## distinct font sizes; five different overlay alphas. A Control with no
## override fell back to Godot's stock theme, which is why half the UI read as
## prototype and the other half as product.
##
## A Theme attached to the Window is the one enforcement point Godot offers:
## every Control that does not override an item inherits it, in menus, HUD and
## dialogs alike. `UIStyles` keeps the palette and the factories; this turns
## the palette + the `UIThemeData` scale into states a Control can inherit.
##
## Vocabulary: buttons come in five kinds (default, PrimaryButton, DangerButton,
## GhostButton, TabButton), panels in two (default, CardPanel) and labels in
## four (CaptionLabel, TitleLabel, DisplayLabel, MutedLabel). Anything else is
## drift.
extends RefCounted
class_name UITheme

const UIStyles = preload("res://ui/components/ui_styles.gd")

const BUTTON_VARIATIONS := ["PrimaryButton", "DangerButton", "GhostButton", "TabButton"]
const LABEL_VARIATIONS := ["CaptionLabel", "TitleLabel", "DisplayLabel", "MutedLabel"]
const PANEL_VARIATIONS := ["CardPanel"]

## Build the theme from a token record. A malformed record still yields a
## usable theme (the schema defaults), because a UI that refuses to render is
## worse than one that renders at the authored defaults.
static func build(data: UIThemeData = null) -> Theme:
	if data == null:
		data = UIThemeData.new()
	var problems := data.validate()
	if not problems.is_empty():
		push_warning("UITheme: token record refused (%s); using schema defaults" % ", ".join(problems))
		data = UIThemeData.new()

	var colors := UIStyles.COLORS
	var theme := Theme.new()
	theme.default_font_size = data.font_body
	_install_fonts(theme, data)

	var surface: Color = colors.background
	var border: Color = colors.border
	var text: Color = colors.text_primary
	var muted: Color = colors.text_secondary
	var radius := data.radius("md")
	var pad := data.space("md")

	var normal := _flat(surface.lightened(0.05), border, 1, radius)
	normal.set_content_margin_all(pad)
	var hover := _flat(surface.lightened(0.12), colors.border_highlight, 1, radius)
	hover.set_content_margin_all(pad)
	var pressed := _flat(surface.darkened(0.15), border, 1, radius)
	pressed.set_content_margin_all(pad)
	var disabled := _flat(surface.darkened(0.05), border.darkened(0.3), 1, radius)
	disabled.set_content_margin_all(pad)
	theme.set_stylebox("normal", "Button", normal)
	theme.set_stylebox("hover", "Button", hover)
	theme.set_stylebox("pressed", "Button", pressed)
	theme.set_stylebox("disabled", "Button", disabled)
	theme.set_stylebox("focus", "Button", UIStyles.create_focus_style(radius))
	theme.set_font_size("font_size", "Button", data.font_size("label"))
	theme.set_color("font_color", "Button", text)
	theme.set_color("font_hover_color", "Button", colors.accent_gold)
	theme.set_color("font_pressed_color", "Button", text)
	theme.set_color("font_disabled_color", "Button", colors.text_disabled)
	theme.set_constant("h_separation", "Button", data.space("sm"))

	# Primary: the one CTA per screen (brand green, dark text for contrast).
	_install_button_variation(theme, "PrimaryButton", colors.accent_green,
		colors.accent_green.darkened(0.12), colors.accent_green_dark,
		Color(0.05, 0.1, 0.08), data)
	# Danger: destructive actions only.
	_install_button_variation(theme, "DangerButton", colors.error,
		colors.error.darkened(0.12), colors.error.darkened(0.3),
		Color(0.12, 0.02, 0.02), data)
	# Ghost: secondary actions that must not compete with the CTA.
	theme.set_type_variation("GhostButton", "Button")
	var ghost := _flat(Color(0, 0, 0, 0), border, 1, radius)
	ghost.set_content_margin_all(pad)
	theme.set_stylebox("normal", "GhostButton", ghost)
	theme.set_stylebox("hover", "GhostButton", hover)
	theme.set_stylebox("pressed", "GhostButton", pressed)
	theme.set_stylebox("disabled", "GhostButton", disabled)
	theme.set_stylebox("focus", "GhostButton", UIStyles.create_focus_style(radius))
	theme.set_font_size("font_size", "GhostButton", data.font_size("label"))
	theme.set_color("font_color", "GhostButton", muted)
	theme.set_color("font_hover_color", "GhostButton", text)
	theme.set_color("font_pressed_color", "GhostButton", text)
	theme.set_color("font_disabled_color", "GhostButton", colors.text_disabled)

	# Tab: a bar of text stops, the selected one carries the accent.
	theme.set_type_variation("TabButton", "Button")
	var tab_off := _flat(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, radius)
	tab_off.set_content_margin_all(data.space("sm"))
	var tab_on := _flat(surface.lightened(0.08), colors.accent_gold, 1, radius)
	tab_on.border_width_bottom = 2
	tab_on.set_content_margin_all(data.space("sm"))
	theme.set_stylebox("normal", "TabButton", tab_off)
	theme.set_stylebox("hover", "TabButton", hover)
	theme.set_stylebox("pressed", "TabButton", tab_on)
	theme.set_stylebox("disabled", "TabButton", disabled)
	theme.set_stylebox("focus", "TabButton", UIStyles.create_focus_style(radius))
	theme.set_font_size("font_size", "TabButton", data.font_size("small"))
	theme.set_color("font_color", "TabButton", muted)
	theme.set_color("font_hover_color", "TabButton", text)
	theme.set_color("font_pressed_color", "TabButton", colors.accent_gold)
	theme.set_color("font_disabled_color", "TabButton", colors.text_disabled)

	# --- Panels ------------------------------------------------------------
	theme.set_type_variation("CardPanel", "PanelContainer")
	var card := _flat(surface, border, 1, data.radius("lg"))
	card.set_content_margin_all(data.space("lg"))
	theme.set_stylebox("panel", "PanelContainer", card)
	theme.set_stylebox("panel", "CardPanel", card)
	theme.set_stylebox("panel", "Panel", card)
	theme.set_stylebox("panel", "PopupPanel", card)
	var tooltip := _flat(UIStyles.TOOLTIP_COLORS.background, border, 1, data.radius("sm"))
	tooltip.set_content_margin_all(data.space("sm"))
	theme.set_stylebox("panel", "TooltipPanel", tooltip)
	theme.set_font_size("font_size", "TooltipLabel", data.font_size("small"))
	theme.set_color("font_color", "TooltipLabel", text)

	# --- Text --------------------------------------------------------------
	theme.set_font_size("font_size", "Label", data.font_size("body"))
	theme.set_color("font_color", "Label", text)
	_install_label_variation(theme, "CaptionLabel", data.font_size("caption"), muted)
	# A panel heading is the accent, the same colour the standard header has
	# always painted; `DisplayLabel` is the larger hero rung of the same accent.
	_install_label_variation(theme, "TitleLabel", data.font_size("title"), colors.accent_gold)
	_install_label_variation(theme, "DisplayLabel", data.font_size("display"), colors.accent_gold)
	_install_label_variation(theme, "MutedLabel", data.font_size("body"), muted)
	theme.set_font_size("normal_font_size", "RichTextLabel", data.font_size("body"))
	theme.set_color("default_color", "RichTextLabel", text)

	# --- Bars --------------------------------------------------------------
	# A bar is a trough and a fill of the SAME shape, and the bar's height IS
	# its padding, so neither carries content margins. Fifteen bars live in the
	# HUD; four were styled and eleven inherited Godot's stock grey/blue bar,
	# which is the "half prototype" tell. The theme owns the shape; a site
	# passes only its fill colour (`UIStyles.apply_bar_styles`).
	var bar_radius := data.radius("sm")
	var trough := _flat(surface.darkened(0.2), border, 1, bar_radius)
	var bar_fill := _flat(colors.accent_green, Color(0, 0, 0, 0), 0, bar_radius)
	theme.set_stylebox("background", "ProgressBar", trough)
	theme.set_stylebox("fill", "ProgressBar", bar_fill)
	theme.set_font_size("font_size", "ProgressBar", data.font_size("caption"))
	theme.set_color("font_color", "ProgressBar", text)

	# --- Input -------------------------------------------------------------
	var field := _flat(surface.darkened(0.2), border, 1, radius)
	field.set_content_margin_all(data.space("sm"))
	var field_focus := _flat(surface.darkened(0.2), colors.accent_gold, 1, radius)
	field_focus.set_content_margin_all(data.space("sm"))
	var field_read_only := _flat(surface.darkened(0.1), border.darkened(0.3), 1, radius)
	field_read_only.set_content_margin_all(data.space("sm"))
	theme.set_stylebox("normal", "LineEdit", field)
	theme.set_stylebox("focus", "LineEdit", field_focus)
	theme.set_stylebox("read_only", "LineEdit", field_read_only)
	theme.set_font_size("font_size", "LineEdit", data.font_size("body"))
	theme.set_color("font_color", "LineEdit", text)
	theme.set_color("font_placeholder_color", "LineEdit", colors.text_disabled)
	theme.set_color("caret_color", "LineEdit", colors.accent_gold)
	theme.set_color("selection_color", "LineEdit", colors.accent_green_deep)
	theme.set_stylebox("normal", "TextEdit", field)
	theme.set_stylebox("focus", "TextEdit", field_focus)
	theme.set_font_size("font_size", "TextEdit", data.font_size("body"))
	theme.set_color("font_color", "TextEdit", text)

	# --- Tabs --------------------------------------------------------------
	theme.set_stylebox("tab_unselected", "TabBar", tab_off)
	theme.set_stylebox("tab_hovered", "TabBar", hover)
	theme.set_stylebox("tab_selected", "TabBar", tab_on)
	theme.set_stylebox("tab_disabled", "TabBar", disabled)
	theme.set_font_size("font_size", "TabBar", data.font_size("small"))
	theme.set_color("font_unselected_color", "TabBar", muted)
	theme.set_color("font_hovered_color", "TabBar", text)
	theme.set_color("font_selected_color", "TabBar", colors.accent_gold)

	return theme

## Attach the theme to a Window so every Control below inherits it. One call
## per process, not per panel: the Window theme survives scene changes.
static func apply_root(root: Window, data: UIThemeData = null) -> Theme:
	if root == null:
		return null
	var theme := build(data if data != null else resolve_data())
	root.theme = theme
	return theme

## The authored record, resolved through the root so `--script` mode cannot
## abort compilation on a bare autoload identifier. A DataService that has not
## read `data/balance/` yet yields the schema defaults WITHOUT a warning: that
## is a boot ordering fact, not a broken record.
static func resolve_data() -> UIThemeData:
	var ml := Engine.get_main_loop()
	if ml != null and (ml is SceneTree):
		var ds = (ml as SceneTree).root.get_node_or_null("DataService")
		if ds != null and ds.has_method("get_ui_theme"):
			var balance = ds.get("_balance")
			if balance is Dictionary and not (balance as Dictionary).is_empty():
				var record = ds.get_ui_theme()
				if record is UIThemeData:
					return record
	return UIThemeData.new()

static func _install_fonts(theme: Theme, data: UIThemeData) -> void:
	if not data.font_ui_path.is_empty() and ResourceLoader.exists(data.font_ui_path):
		var font = load(data.font_ui_path)
		if font is Font:
			theme.default_font = font

static func _install_button_variation(theme: Theme, type_name: String, bg: Color,
		hover_bg: Color, pressed_bg: Color, font_color: Color, data: UIThemeData) -> void:
	theme.set_type_variation(type_name, "Button")
	var radius := data.radius("md")
	var pad := data.space("md")
	var box := _flat(bg, bg.lightened(0.15), 1, radius)
	box.set_content_margin_all(pad)
	var hover := _flat(hover_bg, bg.lightened(0.3), 1, radius)
	hover.set_content_margin_all(pad)
	var down := _flat(pressed_bg, bg.darkened(0.2), 1, radius)
	down.set_content_margin_all(pad)
	theme.set_stylebox("normal", type_name, box)
	theme.set_stylebox("hover", type_name, hover)
	theme.set_stylebox("pressed", type_name, down)
	theme.set_stylebox("disabled", type_name, _flat(bg.darkened(0.35), bg.darkened(0.5), 1, radius))
	theme.set_stylebox("focus", type_name, UIStyles.create_focus_style(radius))
	theme.set_font_size("font_size", type_name, data.font_size("label"))
	theme.set_color("font_color", type_name, font_color)
	theme.set_color("font_hover_color", type_name, font_color)
	theme.set_color("font_pressed_color", type_name, font_color)
	theme.set_color("font_disabled_color", type_name, font_color.darkened(0.3))

static func _install_label_variation(theme: Theme, type_name: String, size: int, color: Color) -> void:
	theme.set_type_variation(type_name, "Label")
	theme.set_font_size("font_size", type_name, size)
	theme.set_color("font_color", type_name, color)

static func _flat(bg: Color, border: Color, border_width: int, radius: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = border
	box.set_border_width_all(border_width)
	box.set_corner_radius_all(radius)
	return box
