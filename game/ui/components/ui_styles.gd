## UIStyles - Common styling constants and factory methods for Synmergia UI
extends RefCounted
class_name UIStyles

## ============================================================================
## COLOR PALETTE
## ============================================================================

const COLORS := {
	"background": Color(0.1, 0.1, 0.15, 0.98),
	"background_dark": Color(0.08, 0.08, 0.1, 0.98),
	# The veil behind a modal is NOT a palette colour: one authored alpha
	# (`UIThemeData.scrim_alpha`) serves every scrim, read through
	# `UIStyles.scrim()`.
	# 0.42/0.42/0.5, not 0.3/0.3/0.4: the R38 WCAG audit measured the old
	# border at 2.10:1 on the panel background -- below 1.4.11's 3.0 for
	# component boundaries. The brightened slate is 3.33:1.
	"border": Color(0.42, 0.42, 0.5),
	"border_highlight": Color(0.5, 0.4, 0.3),
	"text_primary": Color(1, 1, 1),
	"text_secondary": Color(0.7, 0.7, 0.7),
	# 0.55, not 0.5: the R38 WCAG audit measured 0.5 at 4.35:1 on the
	# panel background -- below AA 4.5. Disabled states carry actionable
	# hints ("no mana", "locked"), so their text must stay readable.
	"text_disabled": Color(0.55, 0.55, 0.55),
	"accent": Color(0.6, 0.4, 0.2),
	"accent_gold": Color(1, 0.8, 0.2),
	# Synmergia brand green (the logo banner mint, play-test round 8):
	# the primary CTA color across the flow screens (Start, Enter World).
	"accent_green": Color(0.36, 0.78, 0.58),
	"accent_green_dark": Color(0.24, 0.58, 0.42),
	"accent_green_deep": Color(0.14, 0.36, 0.26),
	"success": Color(0.2, 0.8, 0.3),
	"error": Color(1, 0.3, 0.3),
	"warning": Color(1, 0.8, 0.2),
	"info": Color(0.3, 0.6, 1),
	"online": Color(0.3, 0.9, 0.3),
	"offline": Color(0.4, 0.4, 0.4),
	"focus_border": Color(1, 0.84, 0, 1),  # #FFD700 gold for focus
	"focus_bg": Color(0.2, 0.18, 0.25, 0.95),
}

## High Contrast Mode colors (WCAG 4.5:1 compliant)
const HIGH_CONTRAST_COLORS := {
	"background": Color(0.1, 0.1, 0.1, 1),        # #1A1A1A
	"background_dark": Color(0.05, 0.05, 0.05, 1),
	"border": Color(1, 1, 1, 1),                   # Pure white borders
	"border_highlight": Color(1, 1, 0, 1),         # Yellow highlight
	"text_primary": Color(1, 1, 1, 1),             # Pure white text
	"text_secondary": Color(1, 1, 0.8, 1),         # Bright yellow-white
	"text_disabled": Color(0.7, 0.7, 0.7, 1),
	"accent": Color(1, 1, 0, 1),                   # Yellow accent
	"accent_gold": Color(1, 1, 0, 1),              # Yellow gold
	"success": Color(0, 1, 0, 1),                  # Bright green
	"error": Color(1, 0.3, 0.3, 1),
	"warning": Color(1, 1, 0, 1),                  # Yellow warning
	"info": Color(0, 0.8, 1, 1),                   # Bright cyan
	"online": Color(0, 1, 0, 1),
	"offline": Color(0.7, 0.7, 0.7, 1),
	"focus_border": Color(1, 1, 0, 1),             # Yellow focus
	"focus_bg": Color(0, 0, 0, 1),
}

const GameTier = preload("res://core/schemas/game_tier.gd")

## Tier colours are THE canonical GameTier palette, keyed by rung name.
const RARITY_COLORS := GameTier.COLORS

## Skill Academy specific
const SKILL_COLORS := {
	"available_points": Color(0.3, 1.0, 0.5),  # Bright green for available
	"focal": Color(0.8, 0.8, 1.0),              # Light blue for focal indicator
	"tier_label": Color(0.6, 0.6, 0.6),          # Gray for tier labels
}

## Tooltip specific
const TOOLTIP_COLORS := {
	"background": Color(0.15, 0.15, 0.2, 0.95),
}

## Text/label colors (reusable across UI)
const TEXT_COLORS := {
	"default": Color(0.7, 0.7, 0.7),      # Standard secondary text
	"info": Color(0.4, 0.7, 1.0),          # Info/links/stat values
	"success": Color(0.4, 0.9, 0.4),       # Positive values
	"default_bright": Color(0.9, 0.9, 1.0), # Toast background tint
	"toast_bg": Color(0.08, 0.08, 0.12, 0.92),
}

## ============================================================================
## STYLE FACTORIES
## ============================================================================

## The one panel surface. Radius and padding are RUNGS, never pixels: a panel
## that wants a tighter box says "sm", it does not say 4. Padding was missing
## entirely until 2026-12-01, so every panel's content sat against its own
## border.
## A radius rung, plus the two SHAPES that are not a scale value: "none" is a
## square block (a slot, a row tint, a bar trough) and "round" is a pill or a
## circle (a map, a drag handle). Everything else is a token.
static func _radius_px(step: String) -> int:
	if step == "none":
		return 0
	if step == "round":
		return 999
	return _tokens().radius(step)

static func create_panel_style(bg_color: Color = COLORS.background,
		border_color: Color = COLORS.border,
		border_width: int = 2,
		radius_step: String = "lg",
		pad_step: String = "lg") -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg_color
	style.border_color = border_color
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(_radius_px(radius_step))
	style.set_content_margin_all(_tokens().space(pad_step))
	return style

## A filled block: no border, no padding. A map marker, a compass tick, a row
## tint, a bar trough drawn as a Panel rather than a ProgressBar. A panel is
## the wrong factory for these -- a dot with 16px of panel padding is a blob.
static func create_solid_style(color: Color, radius_step: String = "sm") -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(_radius_px(radius_step))
	return style

## A HUD chip drawn ON TOP of the 3D world (a minimap toggle, a menu-bar stop,
## a tooltip action, a context row). It is not a themed Button: it needs a
## translucent surface so the world reads through, and an accent border so it
## is findable. One factory owns that shape; the alpha is authored once
## (`overlay_alpha`), the radius and padding are rungs.
static func create_overlay_button_style(accent: Color = COLORS.accent_gold,
		border_width: int = 1,
		radius_step: String = "sm",
		pad_step: String = "xs",
		high_contrast: bool = false) -> StyleBoxFlat:
	var palette := get_effective_colors(high_contrast)
	var style := StyleBoxFlat.new()
	var base: Color = palette.background_dark
	style.bg_color = Color(base.r, base.g, base.b, _tokens().overlay_alpha)
	style.border_color = accent
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(_radius_px(radius_step))
	style.set_content_margin_all(_tokens().space(pad_step))
	return style

## Install the four states of an overlay chip in one call. `pressed_fill` is
## the accent itself, so a toggle reads as ON without a second stylebox.
static func apply_overlay_button(btn: Button, accent: Color = COLORS.accent_gold,
		border_width: int = 1,
		radius_step: String = "sm",
		pad_step: String = "xs",
		high_contrast: bool = false) -> void:
	if btn == null:
		return
	var normal := create_overlay_button_style(accent, border_width, radius_step, pad_step, high_contrast)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(normal.bg_color.r, normal.bg_color.g, normal.bg_color.b,
			minf(1.0, normal.bg_color.a + 0.08))
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = accent.darkened(0.35)
	pressed.border_color = accent
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("focus", create_focus_style(_tokens().radius(radius_step), high_contrast))

## A bar's shape lives in the theme (`ProgressBar` background/fill), so an
## unstyled bar is already consistent. A site calls this only to say what the
## bar MEANS: the fill colour, and (rarely) a trough that must not be the
## panel surface -- a toast's lifetime bar sits on the toast itself.
static func apply_bar_styles(bar: Range, fill_color: Color = COLORS.accent_green,
		trough_color: Color = Color(0, 0, 0, 0),
		radius_step: String = "sm") -> void:
	if bar == null:
		return
	var radius := _radius_px(radius_step)
	var fill := StyleBoxFlat.new()
	fill.bg_color = fill_color
	fill.set_corner_radius_all(radius)
	bar.add_theme_stylebox_override("fill", fill)
	if trough_color.a > 0.0:
		var trough := StyleBoxFlat.new()
		trough.bg_color = trough_color
		trough.set_corner_radius_all(radius)
		bar.add_theme_stylebox_override("background", trough)

## A panel heading is the `TitleLabel` variation, which owns its size and
## colour. Clearing the overrides is the point: a panel that paints its own
## title is a second source for one heading.
static func apply_panel_title(label: Label) -> void:
	if label == null:
		return
	label.theme_type_variation = "TitleLabel"
	label.remove_theme_font_size_override("font_size")
	label.remove_theme_color_override("font_color")

## The authored token record (radius/space/type scale). Resolved through
## DataService and cached for the process.
##
## Only a REAL record is cached. An autoload that builds a Control in its own
## `_ready` runs before DataService has read `data/balance/`, and caching the
## schema defaults at that moment would make the authored record inert for the
## whole session -- the exact trap this guard exists to close.
static var _tokens_cache: UIThemeData = null

## High contrast multiplies the authored scrim by this: 0.6 x 1.5 = 0.9, the
## exact value the retired high-contrast palette entry held.
const SCRIM_HIGH_CONTRAST_GAIN := 1.5

static func _tokens() -> UIThemeData:
	if _tokens_cache != null:
		return _tokens_cache
	var ml := Engine.get_main_loop()
	if ml != null and (ml is SceneTree):
		var ds = (ml as SceneTree).root.get_node_or_null("DataService")
		if ds != null and ds.has_method("get_ui_theme"):
			var balance = ds.get("_balance")
			# DataService still loading: fall back without caching.
			if balance is Dictionary and not (balance as Dictionary).is_empty():
				var record = ds.get_ui_theme()
				if record is UIThemeData:
					_tokens_cache = record
					return _tokens_cache
	return UIThemeData.new()

## The six type rungs, low to high. A pixel size that is not one of these is
## drift: `test_ui_type_scale` fails on a `font_size` literal that is not a
## rung value, so a new panel cannot quietly add a seventh size.
static func font_rung(step: String) -> int:
	return _tokens().font_size(step)

## The nearest rung to an arbitrary pixel size. Ties climb, so snapping never
## makes text smaller than the site asked for.
static func snap_font(px: int) -> int:
	var best: int = -1
	for value in _tokens().font_steps():
		if best < 0 or abs(px - value) <= abs(px - best):
			best = value
	return best

## The spacing rung for a step name. A layout that needs a gap reads this: a
## literal in `add_theme_constant_override("separation", 10)` was the second
## leak, and `test_ui_theme` scans for it the way the type gate scans font
## sizes.
static func space(step: String) -> int:
	return _tokens().space(step)

## The nearest rung to an arbitrary pixel gap. Ties climb, mirroring
## `snap_font`: a snapped layout is never tighter than the site asked for.
static func snap_space(px: int) -> int:
	var best: int = -1
	for value in _tokens().space_steps():
		if best < 0 or abs(px - value) <= abs(px - best):
			best = value
	return best

## The one veil a modal puts between the world and itself. `weight` derives a
## softer one from the authored alpha (a track behind a bar is `scrim(0.5)`),
## so a site never authors a second dim level. High contrast deepens it.
static func scrim(weight: float = 1.0) -> Color:
	var alpha: float = _tokens().scrim_alpha * maxf(weight, 0.0)
	if is_high_contrast_enabled():
		alpha *= SCRIM_HIGH_CONTRAST_GAIN
	return Color(0, 0, 0, clampf(alpha, 0.0, 1.0))

static func apply_font_rung(control: Control, step: String) -> void:
	if control == null:
		return
	control.add_theme_font_size_override("font_size", font_rung(step))

## Attach the one theme to the window this control lives in, if nothing has
## done it yet. A screen built before the HUD (login, lobby, character select)
## is the case this exists for: those scenes must not depend on the HUD booting
## first to look like the rest of the game.
static func ensure_theme(control: Control) -> void:
	if control == null or not control.is_inside_tree():
		return
	var root := control.get_tree().root
	if root == null or root.theme != null:
		return
	var theme_script = load("res://core/ui/ui_theme.gd")
	if theme_script != null:
		theme_script.apply_root(root)

## ============================================================================
## RARITY HELPERS
## ============================================================================

static func get_rarity_color(rarity: String) -> Color:
	# `uncommon` is retired; map any legacy spelling onto the 5-rung scale.
	if rarity.to_lower() == "uncommon":
		return GameTier.color("common")
	return GameTier.color(rarity) if GameTier.is_valid(rarity) else COLORS.text_primary

static func get_rarity_display_name(rarity: String) -> String:
	if rarity.to_lower() == "uncommon":
		return "Common"
	var v := GameTier.value_of(rarity)
	return GameTier.display(v) if v >= 0 else rarity


## The primary call-to-action style (play-test round 8): Synmergia
## green fill, dark text, big hit target, generous font. Used by the
## splash Start and the character-select Enter World -- the two buttons
## that MOVE THE PLAYER FORWARD. Back/secondary buttons keep the
## standard neutral style so the hierarchy reads at a glance.
## The one call to action on a screen is a THEME variation, not a private
## green stylebox: the fill, the dark text and the bezel are authored once in
## UITheme (PrimaryButton) and every screen reads the same ones.
static func apply_cta_button(btn: Button, step: String = "display") -> void:
	if btn == null:
		return
	ensure_theme(btn)
	btn.theme_type_variation = "PrimaryButton"
	btn.add_theme_font_size_override("font_size", font_rung(step))

## ============================================================================
## WIDGET FACTORIES
## ============================================================================

static func create_header(title: String, show_close: bool = true, close_callback: Callable = Callable()) -> HBoxContainer:
	var header := HBoxContainer.new()

	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", font_rung("title"))
	label.add_theme_color_override("font_color", COLORS.text_primary)
	header.add_child(label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)

	if show_close:
		var close_btn := Button.new()
		close_btn.text = "X"
		close_btn.add_theme_color_override("font_color", COLORS.text_secondary)
		if close_callback.is_valid():
			close_btn.pressed.connect(close_callback)
		else:
			close_btn.pressed.connect(func(): pass)  # Placeholder
		header.add_child(close_btn)

	return header

## A tab: the theme's `TabButton` variation (flat when off, accent when on),
## a toggle, and no colour overrides -- the variation already paints the
## three states, so a panel that adds its own `font_color` is re-inventing it.
static func create_tab_button(text: String, icon: String = "") -> Button:
	var btn := Button.new()
	if icon != "":
		btn.text = "%s %s" % [icon, text]
	else:
		btn.text = text
	btn.theme_type_variation = "TabButton"
	btn.toggle_mode = true
	btn.button_pressed = false
	# A tab that hugs its text reads as one run of words ("Active Complete
	# Available" was a screenshot bug). The variation pads the text; this
	# guarantees a stop wide enough to hit.
	btn.custom_minimum_size.x = 100
	return btn


## A whole tab row: the buttons above, one `ButtonGroup` so two tabs can never
## be lit at once, the first tab on, and `on_select` bound to each tab's id.
## `tabs` entries are `{id, name, icon?}`; an entry without an id binds its
## index. Returns the row for the panel to add.
static func create_tab_row(tabs: Array, on_select: Callable = Callable()) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "TabBar"
	var group := ButtonGroup.new()
	for i in range(tabs.size()):
		var tab: Dictionary = tabs[i]
		var btn := create_tab_button(str(tab.get("name", "")), str(tab.get("icon", "")))
		btn.name = "Tab%d" % i
		btn.button_group = group
		btn.button_pressed = i == 0
		if on_select.is_valid():
			btn.pressed.connect(on_select.bind(tab.get("id", i)))
		row.add_child(btn)
	return row

static func create_list_item(text: String, subtext: String = "", icon: String = "") -> String:
	var display := text
	if icon != "":
		display = "%s %s" % [icon, text]
	if subtext != "":
		display += "\n  %s" % subtext
	return display

## ============================================================================
## NOTIFICATION HELPERS
## ============================================================================

static func show_notification(message: String, success: bool = true, duration: float = 3.0) -> void:
	var notif := Label.new()
	notif.text = message
	notif.add_theme_color_override("font_color", COLORS.success if success else COLORS.error)
	notif.z_index = 1000
	notif.global_position = Vector2(100, 100)

	var root: Window = Engine.get_main_loop().root
	root.add_child(notif)

	# ui-motion-exempt: the notification's dwell, then free
	var tween := notif.create_tween()
	tween.tween_interval(duration)
	tween.tween_callback(notif.queue_free)

## ============================================================================
## FORMATTING HELPERS
## ============================================================================

static func format_time_ago(unix_time: float) -> String:
	var elapsed := Time.get_unix_time_from_system() - unix_time

	if elapsed < 60:
		return "just now"
	elif elapsed < 3600:
		var mins := int(elapsed / 60)
		return "%d min ago" % mins
	elif elapsed < 86400:
		var hours := int(elapsed / 3600)
		return "%d hour%s ago" % [hours, "s" if hours != 1 else ""]
	else:
		var days := int(elapsed / 86400)
		return "%d day%s ago" % [days, "s" if days != 1 else ""]

static func format_time_remaining(seconds: float) -> String:
	if seconds <= 0:
		return "expired"

	var hours := int(seconds / 3600)
	var mins := int(int(seconds) % 3600 / 60)
	var secs := int(seconds) % 60

	if hours > 0:
		return "%dh %dm" % [hours, mins]
	elif mins > 0:
		return "%dm %ds" % [mins, secs]
	else:
		return "%ds" % secs

static func format_online_status(online: bool, zone: String = "") -> String:
	if online:
		if zone != "":
			return "[color=#3ce54a]Online[/color] in %s" % zone
		return "[color=#3ce54a]Online[/color]"
	else:
		return "[color=#666666]Offline[/color]"

static func get_damage_font() -> Font:
	# Returns null to use default theme font
	# Can be overridden to return a custom damage number font
	return null


## ============================================================================
## ACCESSIBILITY HELPERS
## ============================================================================

## Get effective colors based on high contrast mode
static func get_effective_colors(high_contrast: bool = false) -> Dictionary:
	if high_contrast:
		return HIGH_CONTRAST_COLORS
	return COLORS

## Create focus stylebox with 3px gold border
static func create_focus_style(corner_radius: int = 6, high_contrast: bool = false) -> StyleBoxFlat:
	var colors := get_effective_colors(high_contrast)
	var style := StyleBoxFlat.new()
	style.bg_color = colors.focus_bg
	style.border_color = colors.focus_border
	style.border_width_left = 3
	style.border_width_right = 3
	style.border_width_top = 3
	style.border_width_bottom = 3
	style.corner_radius_top_left = corner_radius
	style.corner_radius_top_right = corner_radius
	style.corner_radius_bottom_left = corner_radius
	style.corner_radius_bottom_right = corner_radius
	return style

## Create high contrast panel style
## The high-contrast twin of create_panel_style: the same rungs and the same
## padding, a thicker border and the high-contrast palette.
static func create_high_contrast_panel_style(border_width: int = 3,
		radius_step: String = "lg", pad_step: String = "lg") -> StyleBoxFlat:
	var colors := HIGH_CONTRAST_COLORS
	var style := StyleBoxFlat.new()
	style.bg_color = colors.background
	style.border_color = colors.border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(_radius_px(radius_step))
	style.set_content_margin_all(_tokens().space(pad_step))
	return style

## Annotate a control for the Accessibility & Agent-Action layer
## (prd-accessibility.md). Godot 4.5+ ships AccessKit: these are REAL
## Control properties now (verified on 4.7.2 -- the old "do not exist"
## comment here predated that integration and sent earlier attempts
## down the wrong path). accessibility_name = the action from the
## user's side (imperative, English); accessibility_description = the
## consequence. One annotation set feeds desktop AT, web AT, agents
## (A11yService.snapshot), and the in-world extension.
static func apply_accessibility(control: Control, accessible_name: String = "", accessible_description: String = "", focus_mode: int = Control.FOCUS_ALL) -> void:
	control.focus_mode = focus_mode
	if accessible_name != "" and "accessibility_name" in control:
		control.set("accessibility_name", accessible_name)
	if accessible_description != "" and "accessibility_description" in control:
		control.set("accessibility_description", accessible_description)

const BUSY_META := "ui_busy_original_text"

## A button that starts work says so. The click that starts a login, a save or
## a purchase is followed by a pause in which the screen has NOT changed yet --
## the user's only feedback is the button, so the button is where the state
## belongs: it disables (a second click cannot start the work twice) and its
## label becomes the work ("Signing in..."). The original label is remembered
## in a meta, so clearing the state restores it and no caller holds a copy.
static func set_busy(button: Button, busy: bool, busy_text: String = "Please wait...") -> void:
	if button == null or not is_instance_valid(button):
		return
	if busy:
		if button.has_meta(BUSY_META):
			return
		button.set_meta(BUSY_META, button.text)
		button.text = busy_text
		button.disabled = true
		apply_accessibility(button, busy_text, busy_text, button.focus_mode)
		return
	if not button.has_meta(BUSY_META):
		return
	button.text = String(button.get_meta(BUSY_META))
	button.remove_meta(BUSY_META)
	button.disabled = false
	apply_accessibility(button, button.text, "", button.focus_mode)

static func is_busy(button: Button) -> bool:
	return button != null and is_instance_valid(button) and button.has_meta(BUSY_META)

## Live-region politeness. Godot's accessibility_live enum is
## Off/Polite/Assertive (0/1/2 -- the engine exposes the hint string but
## no named constants, so this is the one place we name the values).
const LIVE_OFF := 0
const LIVE_POLITE := 1
const LIVE_ASSERTIVE := 2

## Mark a control as a live region: AT announces it unprompted. A name is
## not an announcement -- a screen reader reads a name only when the user
## navigates to it, which is why the world HUD was silent while it was
## fully named (#140). Politeness is the urgency contract: POLITE waits for
## the reader to finish (loot, level-up), ASSERTIVE interrupts (damage
## taken, a refused action).
static func set_live_region(control: Control, politeness: int = LIVE_POLITE) -> void:
	if control == null or not is_instance_valid(control):
		return
	if "accessibility_live" in control:
		control.set("accessibility_live", politeness)

## Create accessible button with standard focus, tooltip, and
## AccessKit annotation (name defaults to the button text, detail to
## the tooltip when provided).
static func create_accessible_button(text: String, accessible_name: String = "", tooltip: String = "", high_contrast: bool = false) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.focus_mode = Control.FOCUS_ALL
	if tooltip != "":
		btn.tooltip_text = tooltip
	else:
		btn.tooltip_text = text
	apply_accessibility(btn, accessible_name if accessible_name != "" else text, tooltip)

	# Apply focus style
	btn.add_theme_stylebox_override("focus", create_focus_style(8, high_contrast))

	return btn

## Apply high contrast theme to a panel container
static func apply_high_contrast_to_panel(panel: PanelContainer) -> void:
	var style := create_high_contrast_panel_style()
	panel.add_theme_stylebox_override("panel", style)

## Apply text scaling to a control and its children
static func apply_text_scaling(control: Control, scale: float) -> void:
	# Play-day pass 2: the slider only resized Label/Button/RichText —
	# LineEdit/CheckBox/dropdown rows kept their size (the "doesn't size
	# all text" report). Add the common input controls; keep the
	# guard for controls with no explicit font size (they ride the
	# theme default, which we do not touch).
	if control is Label:
		var current_size := control.get_theme_font_size("font_size")
		if current_size > 0:
			control.add_theme_font_size_override("font_size", int(current_size * scale))
	elif control is RichTextLabel:
		var current_size := control.get_theme_font_size("default_font_size")
		if current_size > 0:
			control.add_theme_font_size_override("default_font_size", int(current_size * scale))
	elif control is Button:
		var current_size := control.get_theme_font_size("font_size")
		if current_size > 0:
			control.add_theme_font_size_override("font_size", int(current_size * scale))
	elif control is LineEdit or control is TextEdit:
		var current_size := control.get_theme_font_size("font_size")
		if current_size > 0:
			control.add_theme_font_size_override("font_size", int(current_size * scale))
	elif control is CheckBox or control is CheckButton:
		var current_size := control.get_theme_font_size("font_size")
		if current_size > 0:
			control.add_theme_font_size_override("font_size", int(current_size * scale))
	elif control is OptionButton:
		var current_size := control.get_theme_font_size("font_size")
		if current_size > 0:
			control.add_theme_font_size_override("font_size", int(current_size * scale))

	# Recursively apply to children
	for child in control.get_children():
		if child is Control:
			apply_text_scaling(child, scale)

## Reduce motion is on when the OS asks for it OR the player asked for it.
## The settings panel's toggle (account setting `reduce_motion`) was read by
## nobody -- this getter only consulted the OS feature -- so a player who
## turned motion off still got every tween. Same defect class as ui_text_scale.
static func is_reduce_motion_enabled() -> bool:
	if OS.has_feature("reduce_motion"):
		return true
	var ml := Engine.get_main_loop()
	if ml != null and (ml is SceneTree):
		var pc = (ml as SceneTree).root.get_node_or_null("PlayerConfig")
		if pc != null and pc.has_method("get_account_setting"):
			return bool(pc.get_account_setting("reduce_motion", false))
	return false

## Check if high contrast is enabled (reads from PlayerConfig or OS). It read
## only the OS feature until 2026-12-01, so the settings toggle was a dead
## write -- the same trap `is_reduce_motion_enabled` had.
static func is_high_contrast_enabled() -> bool:
	if OS.has_feature("high_contrast"):
		return true
	var ml := Engine.get_main_loop()
	if ml != null and (ml is SceneTree):
		var pc = (ml as SceneTree).root.get_node_or_null("PlayerConfig")
		if pc != null and pc.has_method("get_account_setting"):
			return bool(pc.get_account_setting("high_contrast", false))
	return false

## Get text scale (reads from PlayerConfig or OS)
static func get_text_scale() -> float:
	# Mobile bump (play-test round 6, item 8): everything read tiny on
	# phones. The canvas_items stretch scales layout but fonts stay at
	# their design size, so the text layer scales up on touch devices
	# -- same detection InputManager uses for the touch HUD (web +
	# touchscreen, or a native mobile OS). Desktop keeps 1.0. The HUD
	# widgets (buff bar, action bar, panels) already multiply their
	# fonts by this value.
	var base: float = 1.0
	if DisplayServer.is_touchscreen_available() \
			and (OS.has_feature("web") or OS.has_feature("mobile")):
		base = 1.3
	# Round 9: the settings panel's UI Text Scale slider (ui_text_scale)
	# previously went nowhere -- the broadcast had zero listeners and
	# this getter ignored it. Compose it in (0.8x - 1.5x). Resolved
	# through the root, not the bare autoload identifier, so --script
	# mode cannot abort compilation.
	var ml := Engine.get_main_loop()
	if ml != null and (ml is SceneTree):
		var pc = (ml as SceneTree).root.get_node_or_null("PlayerConfig")
		if pc != null:
			base *= clampf(float(pc.get_account_setting("ui_text_scale", 1.0)), 0.8, 1.5)
	return base

## Get animation duration (0 if reduce motion enabled)
static func get_animation_duration(default_duration: float) -> float:
	return 0.0 if is_reduce_motion_enabled() else default_duration

## Create a tween that honours reduce motion.
##
## The old body called `set_parallel(true)` on the reduce-motion branch, which
## skips nothing -- it only makes the next tweeners run together, so "reduce
## motion" still animated for the full duration. A speed scale finishes the
## tween on the first frame instead, which is what the setting promises.
static func create_accessible_tween(node: Node, duration: float = 0.3) -> Tween:
	var tween := node.create_tween()
	var skip := get_animation_duration(duration) <= 0.0
	if skip:
		tween.set_speed_scale(1000000.0)
	tween.set_meta("ui_reduce_motion", skip)
	return tween
