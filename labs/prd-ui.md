# PRD - UI: one theme, one scale, one vocabulary

> **Status:** ACTIVE 2026-12-01. `UIThemeData` (tokens) + `UITheme` (the built
> `Theme`) are the enforcement point. `UIStyles` keeps the palette and the
> factory helpers; it is no longer the only thing standing between the game
> and Godot's stock theme.
>
> **Law it obeys:** [`AGENTS.md`](../AGENTS.md) law 1 (define from schema +
> data) and law 2 (one source per concept). The tokens are data; the theme is
> a service; a panel that hardcodes a corner radius is drift.

## 1. Why this exists

The UI had a style *guide* and no style *enforcement*. Measured on
2026-11-30 over `game/ui/` (86 files):

| Signal | Count | What it means |
|---|---|---|
| `Color(...)` literals | 331 | the palette is not the only source |
| `StyleBoxFlat.new()` sites | 68 | each one re-decides radius/border/padding |
| distinct corner radii | 2, 3, 4, 6, 8, 90 | six answers to "how round" |
| `Button.new()` sites | 205 | 35 of them style themselves |
| raw `create_tween()` | 25 | 4 use the accessible helper |
| panels hand-rolling a header | 31 | 31 title sizes |
| overlay dim alphas | 0.3, 0.55, 0.6, 0.7, 0.8, 0.9 | six answers to "how dark" |
| distinct font sizes | 8..48 | no scale |
| `gui/theme` in `project.godot` | none | every unstyled Control used the engine default |

A player reads that as "half of this is a product and half is a prototype",
because it is literally two visual languages on one screen. The fix is not a
repaint; it is an enforcement point that a Control cannot opt out of by
forgetting to call a helper.

## 2. The shape

```
game/data/balance/ui_theme.tres      <- the values (designer edits this)
game/core/schemas/ui_theme_data.gd   <- the shape + validate()
game/core/ui/ui_theme.gd             <- UITheme.build(): tokens -> Theme
game/ui/components/ui_styles.gd      <- the palette + factory helpers (kept)
```

`UITheme.apply_root(get_tree().root)` is called once per process, from the
HUD (`ui/hud/hud_layer.gd`) and the main menu (`ui/menus/main_menu.gd`). A
`Theme` on the `Window` is inherited by every `Control` below it, in menus,
HUD and dialogs alike, across scene changes.

### The token ladder

| Group | Steps | Default |
|---|---|---|
| type | caption / small / body / label / title / display | 10 / 12 / 14 / 16 / 18 / 24 |
| space | xs / sm / md / lg / xl | 4 / 8 / 12 / 16 / 24 |
| radius | sm / md / lg | 4 / 6 / 8 |
| motion | fast / base / slow | 0.12 / 0.20 / 0.32 |

`validate()` refuses a scale that does not climb, a zero size, a negative
space or radius, a non-positive motion, or a font path that does not resolve.
A refused record builds the schema defaults: a broken token file costs a
consistent look, never a blank screen.

### The vocabulary

| Kind | Type variation | Use |
|---|---|---|
| Button | (default) | ordinary action |
| Button | `PrimaryButton` | the one call to action on a screen |
| Button | `DangerButton` | destructive action |
| Button | `GhostButton` | secondary action that must not compete |
| Button | `TabButton` | a stop in a tab bar |
| PanelContainer | (default) / `CardPanel` | panel surface |
| Label | (default) | body text |
| Label | `CaptionLabel` | metadata, hints |
| Label | `TitleLabel` | panel heading |
| Label | `DisplayLabel` | hero / splash |
| Label | `MutedLabel` | de-emphasised body |

Anything outside this table is drift. A new visual kind is a new entry here
and in `UITheme`, not a private `StyleBoxFlat` in one panel.

## 3. Migration ladder (the polish lane)

The theme makes new work consistent by default. It does not retro-fix 331
literals. The order, highest visual return first:

1. **Buttons (205 sites).** Delete the hand-rolled stylebox where the default
   matches; set `theme_type_variation` where the button is primary, danger,
   ghost or tab. 170 unstyled buttons become consistent for free the moment
   the theme is applied; the 35 styled ones are the ones to convert.
2. **Panels (31 headers).** Replace the hand-rolled title row with a
   `TitleLabel` and the `PanelContainer` stylebox. `UIPanel` stays the base
   class for behaviour (close button, a11y state); it should read its sizes
   from the theme, not from its own constants.
3. **Font sizes (16 values).** Snap to the six rungs. A size that does not
   map to a rung is a missing rung, not an exception.
4. **Overlay dim (6 alphas).** One constant in `UIStyles`, derived from the
   tokens.
5. **Motion (25 raw tweens).** Route through `UIStyles.create_accessible_tween`
   so reduce motion actually applies (see section 5).
6. **Focus.** `UIStyles.create_focus_style` is already used 107 times; the
   theme's `Button/focus` makes it automatic for buttons.

Each step is independently shippable and testable. Do not do all six in one
PR: a 331-literal sweep is unreviewable, and the theme means the sweep is no
longer urgent for new code.

### Status (2026-12-01)

| Step | State |
|---|---|
| Factories read the tokens | DONE. `UIStyles._make_button_stylebox` takes its radius (`md`) and padding (`md`) from `UIThemeData`; a literal there is now a bug. `create_focus_style` keeps its explicit radius argument. |
| CTA is a variation | DONE. `apply_cta_button` sets `PrimaryButton` and no longer builds a private green stylebox or hand-sets four font colours. |
| Menus on the theme | DONE. `main_menu` (quit), `login` (login/register), `lobby` (play/create/delete/logout) and `character_select` (back) dropped their `create_button_style()` copies; `UIStyles.ensure_theme()` attaches the theme to whichever window they land in, so a menu built before the HUD still looks finished. |
| Tab stops | DONE for `skill_academy_ui` (six tabs) and the chat channel bar: `TabButton` + `toggle_mode`/`button_pressed`, no per-tab `normal` override. |
| Font sizes | PARTIAL. The theme rungs cover every Control that does not override; the hand-set sizes inside panels remain (step 3). |
| Overlay dim | OPEN. |
| Motion | PARTIAL. Chat dock and the a11y helpers use `create_accessible_tween`; 24 raw tweens remain. |

## 3b. The chat dock (z-order and the "covers everything" complaint)

The chat was a 400x290 block pinned at the top-left with `z_index = 300` and
`visible = true`, so it covered the HUD and anything that loaded beside it.
It is now a **bottom-left dock with two states**:

- **Collapsed (default).** One 28 px bar at the bottom-left corner: `Chat |
  <latest message>`, with `Chat (N)` while unread lines accumulate. The body
  (tabs, history, input) is hidden, so the dock cannot cover the HUD.
- **Expanded.** The body appears above the bar at the same corner, still under
  menus (350) and panels (500) in the z-stack law.

Contract: Enter from anywhere in the HUD (`focus_input`) expands, Escape in
the input folds, a sent line folds, clicking the bar toggles. A collapsed
reply is not an unread message; only skipped *incoming* lines count. The bar
carries a speakable name (`Chat`) and a description with the unread count and
the latest line, and the preview is truncated to 44 characters with an
ellipsis so a wall of text cannot stretch it.

Gate: `test_chat_dock` (27 legs) asserts the default state, the slim height,
the bottom-left anchor, the preview/unread behaviour, Enter/Escape/submit,
truncation and the accessible name. Negative control: flipping the default
state to EXPANDED fails five legs.

## 4. What the theme does NOT do

- It does not replace `UIStyles.COLORS`. The palette stays one dict; the
  theme reads it. Two palettes would be the exact bug this PRD is about.
- It does not style in-world 3D UI (`Label3D`, projectors). Those are scene
  content, not Control surfaces.
- It does not change layout. Spacing tokens are for margins/padding that a
  panel already sets by hand; a full layout pass is a separate lane.
- It does not cover the web site (`src/`, `docs/`). That is the `a11y_tree`
  lane and its own design system.

## 5. The reduce-motion bug this closed

`settings_panel.gd` writes the account setting `reduce_motion`; nothing read
it. `UIStyles.is_reduce_motion_enabled()` consulted only
`OS.has_feature("reduce_motion")`, so a player who turned motion off still got
every tween. It now reads the account setting (OS feature still wins when
set). `create_accessible_tween` also stopped calling `set_parallel(true)` on
the reduce-motion branch -- that skips nothing, it only groups tweeners, so
"instant" still animated for the full duration. The tween now finishes on the
first frame and tags itself (`ui_reduce_motion`) so the behaviour is
observable.

## 6. Gate

`game/tests/test_ui_theme.gd`, registered in `scripts/godot_test_runner.sh`
DEFAULT_SET (and the fleet packs regenerated). It asserts:

- the schema defaults validate and the ladder climbs;
- a broken record is refused whole, not half-applied;
- every Button state (`normal`/`hover`/`pressed`/`disabled`/`focus`) is
  styled, and the radius/size come from the tokens;
- every documented variation is registered against its base type;
- a **bare** `Label`, `Button`, `Label`+`CaptionLabel` and
  `PanelContainer`+`CardPanel` inside the tree inherit the theme (asserted
  after a frame: before the tree enters, theme lookup reads the engine
  default and the leg would pass for the wrong reason);
- the player's reduce-motion toggle is honoured end to end.

Negative control performed 2026-12-01: reverting
`is_reduce_motion_enabled()` to the OS-only body fails three legs.
