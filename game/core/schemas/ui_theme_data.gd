## UIThemeData - the authored token set for the in-game UI.
##
## One record, read once at boot by `UITheme.build()`. A designer retunes the
## whole interface by editing `data/balance/ui_theme.tres`: the type scale, the
## spacing ladder, the corner radii, the motion durations and the font paths.
## None of it changes behaviour, so all of it is data.
##
## The rule this exists to enforce: a UI that looks like one product uses ONE
## scale. Six type rungs, five spacing steps, three radii, three durations.
## A seventh size is drift, and `validate()` refuses a scale that does not
## climb.
extends Resource
class_name UIThemeData

const DATA_ID := "ui_theme"

## The six rungs, low to high. Names are the vocabulary consumers use
## (`UITheme` type variations, `theme.font_size("title")`).
const STEPS := ["caption", "small", "body", "label", "title", "display"]

@export_group("Typography")
## Empty means the engine font. Point these at a .ttf to give the UI a voice
## without touching code.
@export var font_ui_path: String = ""
@export var font_display_path: String = ""
@export var font_caption: int = 10
@export var font_small: int = 12
@export var font_body: int = 14
@export var font_label: int = 16
@export var font_title: int = 18
@export var font_display: int = 24

@export_group("Spacing")
@export var space_xs: int = 4
@export var space_sm: int = 8
@export var space_md: int = 12
@export var space_lg: int = 16
@export var space_xl: int = 24

@export_group("Shape")
@export var radius_sm: int = 4
@export var radius_md: int = 6
@export var radius_lg: int = 8

@export_group("Motion")
## Reduce-motion collapses these to zero at the tween helper, so a duration
## here is the FULL-motion value.
@export var motion_fast: float = 0.12
@export var motion_base: float = 0.2
@export var motion_slow: float = 0.32

@export_group("Overlay")
## The veil a modal puts between the world and itself. ONE value for every
## scrim in the game: a site that needs a softer one passes a weight to
## `UIStyles.scrim()` instead of authoring a second alpha. High contrast
## deepens this by 1.5x, which is exactly the 0.9 the retired high-contrast
## palette entry held.
@export var scrim_alpha: float = 0.6

## How solid a HUD chip drawn OVER the world is: a minimap toggle, a menu-bar
## stop, a tooltip action. They are translucent so the world reads through, and
## one authored alpha keeps that one decision (0.75 / 0.8 / 0.9 / 1.0 were four
## answers to it). A widget that must be opaque is a panel, not a chip.
@export var overlay_alpha: float = 0.9

## The rung value for a step name. Unknown names fall back to body: a typo
## costs a consistent size, never a crash.
func font_size(step: String) -> int:
	var key := "font_" + step
	if key in self:
		return int(get(key))
	return font_body

## The ladder, low to high, in the order a heading hierarchy climbs.
func font_steps() -> Array[int]:
	var out: Array[int] = []
	for step in STEPS:
		out.append(font_size(step))
	return out

func space(step: String) -> int:
	var key := "space_" + step
	if key in self:
		return int(get(key))
	return space_md

## The spacing ladder, tight to loose. Names are the vocabulary consumers use
## (`UIStyles.space("md")`); a raw pixel gap in a layout is the leak.
const SPACE_STEPS := ["xs", "sm", "md", "lg", "xl"]

func space_steps() -> Array[int]:
	var out: Array[int] = []
	for step in SPACE_STEPS:
		out.append(space(step))
	return out

func radius(step: String) -> int:
	var key := "radius_" + step
	if key in self:
		return int(get(key))
	return radius_md

func motion(step: String) -> float:
	var key := "motion_" + step
	if key in self:
		return float(get(key))
	return motion_base

## Every reason this record cannot be used, or an empty array when it can.
## Refused whole: a half-applied scale is a UI nobody authored.
func validate() -> PackedStringArray:
	var problems := PackedStringArray()
	var previous := 0
	for step in STEPS:
		var size := font_size(step)
		if size <= 0:
			problems.append("font_%s must be positive (got %d)" % [step, size])
		elif size <= previous:
			problems.append("font_%s (%d) must be larger than the rung below (%d)" % [step, size, previous])
		previous = size
	for step in ["xs", "sm", "md", "lg", "xl"]:
		if space(step) < 0:
			problems.append("space_%s must not be negative (got %d)" % [step, space(step)])
	for step in ["sm", "md", "lg"]:
		if radius(step) < 0:
			problems.append("radius_%s must not be negative (got %d)" % [step, radius(step)])
	for step in ["fast", "base", "slow"]:
		if motion(step) <= 0.0:
			problems.append("motion_%s must be positive (got %f)" % [step, motion(step)])
	if scrim_alpha <= 0.0 or scrim_alpha > 1.0:
		problems.append("scrim_alpha must be in (0, 1] (got %f)" % scrim_alpha)
	if overlay_alpha <= 0.0 or overlay_alpha > 1.0:
		problems.append("overlay_alpha must be in (0, 1] (got %f)" % overlay_alpha)
	for path in [font_ui_path, font_display_path]:
		if not path.is_empty() and not ResourceLoader.exists(path):
			problems.append("font path does not resolve: " + path)
	return problems
