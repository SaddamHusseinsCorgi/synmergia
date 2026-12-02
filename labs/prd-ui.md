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

1. **Buttons (205 sites).** DONE -- see section 3g.
2. **Panels.** DONE -- see section 3f.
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
| Factories read the tokens | DONE. `create_panel_style` / `create_overlay_button_style` take radius and padding as RUNGS read from `UIThemeData`; a literal there is now a bug. `create_focus_style` keeps its explicit radius argument. The hand-built button factory (`create_button_style` / `apply_button_styles` / `_make_button_stylebox`) is DELETED -- its last caller moved to a variation, and a factory that builds a button stylebox invites the next caller to bypass the theme. |
| CTA is a variation | DONE. `apply_cta_button` sets `PrimaryButton` and no longer builds a private green stylebox or hand-sets four font colours. |
| Menus on the theme | DONE. `main_menu` (quit), `login` (login/register), `lobby` (play/create/delete/logout) and `character_select` (back) dropped their `create_button_style()` copies; `UIStyles.ensure_theme()` attaches the theme to whichever window they land in, so a menu built before the HUD still looks finished. |
| Tab stops | DONE for `skill_academy_ui` (six tabs) and the chat channel bar: `TabButton` + `toggle_mode`/`button_pressed`, no per-tab `normal` override. |
| Font sizes | DONE. 184 `.gd` literals and 28 `.tscn` overrides snapped to the six rungs; `test_ui_type_scale` fails on a seventh size (section 3c). |
| Overlay dim | DONE. One authored `scrim_alpha` (0.6); `UIStyles.scrim(weight)` for every veil; the dead `background_overlay` palette entry (0.7 / 0.9) is gone; high contrast multiplies by 1.5 and lands on the retired 0.9. |
| Motion | DONE. 16 call sites use `create_accessible_tween`; the 12 that must keep real time carry a reasoned `ui-motion-exempt` marker, and `test_ui_motion` fails an unmarked raw tween. |
| Inspect (tooltips) | DONE for all five kinds: item (inventory, quick access), ability (action bar), player (party frames), NPC/player (target frame), quest (quest list). `TooltipManager.attach()` installs hover AND long-press in one call, anchors the panel to the control, dismisses on an outside touch, and carries the control's secondary action as a 44px button. |
| Secondary actions | DONE. `SecondaryGesture` gives every right-click affordance a long press. Where the control is also inspectable the action moves INTO the tooltip panel (inspect beats action), so a destructive verb never rides the same gesture as inspection. |
| Wheel-only affordances | DONE. Minimap zoom is the ZoomSlider (wheel stays a shortcut); chat scrollback gained drag-to-scroll with re-armed follow at the bottom. |
| Modals | DONE for the canonical modal. One veil (`UIStyles.scrim()`, high-contrast aware), one door (`InteractionModal`), and a focus law: announced on open, focus taken (the field, else the primary), focus given BACK to the opener on close, and the X focusable and named "Close dialog". `test_interaction_modal` gates it. Native `AcceptDialog`/`ConfirmationDialog` remain in 9 files -- converting them is a follow-up, and new work must not add another. |
| Loading states | DONE. Three doors, one law: a wait that changes the screen is the full-screen overlay (LOADING/PROGRESS/SUCCESS/ERROR + retry, threaded load with real progress); a wait that does not change the screen is the button (`UIStyles.set_busy`, disabled + "Signing in..."); a wait inside a panel is a status line ("Charting the world..."). A spin never starts under reduce motion, every state change is announced, and a hidden overlay never takes the pointer. `test_ui_loading` gates all four. |
| The surface | DONE. Zero `StyleBoxFlat.new()` calls remain in `ui/` outside `ui_styles.gd`: a panel is `create_panel_style`, a dot/tint/fill is `create_solid_style`, a chip is `create_overlay_button_style`, a bar is the theme's `ProgressBar` pair + `apply_bar_styles(fill_colour)`. Radius takes a rung or one of two SHAPES ("none" = square, "round" = pill/circle). `test_ui_buttons` fails a hand-built box anywhere in `ui/`. |
| Buttons | DONE. The 14 hand-built button styleboxes are gone: a HUD chip is `UIStyles.apply_overlay_button` (one authored `overlay_alpha`, rung radius/padding), a context row and a menu row are `GhostButton`, the destructive actions (leave/disband/drop/abandon) are `DangerButton`, the report CTA is `PrimaryButton`. `test_ui_buttons` fails a hand-built `add_theme_stylebox_override` in `ui/` unless it passes a factory or carries a reasoned `ui-button-exempt` marker, and fails a `theme_type_variation` the theme does not register. |
| Panels | DONE. `create_panel_style` pads by the `lg` token and takes radius/pad RUNGS; `UIPanel.create_header_row` is the one title row (12 copies deleted); the `TitleLabel` variation is the heading and the accent is authored once; `_setup_header` is called (it had no caller, so eleven panels' authored titles never rendered); turning high contrast OFF no longer repaints a panel's own border. `test_ui_theme` fails a hand-built header row. |

## 3o. One box per panel: `Content` was a second Main

`UIPanel._setup_base_panel` gives every panel a `Main` VBox, and the standard
header pass fills it (`Header` at index 0, title, spacer, close X). But
`add_content_to_panel(panel)` -- the helper four panels call to get "the content
box" -- built a **sibling** VBox named `Content` beside `Main`. So the header
attached to one box and the body lived in the other, and a panel's height was
split between an expanding empty box and a minimum-height body
(`action_bar`, `quick_access_bar`, `action_menu`, `shop_ui`).

The helper now returns `Main` (creating it only if a subclass built a Panel
without one), and `get_content()` reads the same node. One box: the header and
the body are children of one container, and the panel's `SIZE_EXPAND_FILL`
applies to the content that needs it.

Gate: `test_ui_theme`'s panel-surface section builds a base panel, calls
`add_content_to_panel`, and asserts the returned node IS `Main`, that no
`Content` sibling was created (the panel still has exactly one child), and that
`get_content()` reads the same box. Reverting the helper to the sibling box
fails two legs.

## 3n. One tab row: the variation was registered, nobody used it

`TabButton` has been in the theme since it was written -- flat when off, accent
when on, `font_pressed_color` gold -- and §3g counted it among the five button
kinds. It had two users (`chat_ui`, `skill_academy_ui`) and one factory
(`UIStyles.create_tab_button`) that **never set the variation**, so every
caller of the factory got a plain Button and re-painted the states by hand:

    btn.button_pressed = (i == active_index)
    btn.add_theme_color_override("font_color",
            UIStyles.COLORS.accent_gold if active else UIStyles.COLORS.text_secondary)

Five panels carried that loop (`character_panel`, `quest_ui`, `bank_ui`,
`shop_ui`, and `character_panel` a second time inside a private
`_create_tab_button` copy of the factory). Two consequences, both real:

- **"Which tab is active" was a per-panel colour decision.** Four panels agreed
  by copy-paste, and nothing stopped a fifth from picking another gold.
- **Two tabs could be lit at once.** Each panel synced `button_pressed` by
  index; a `ButtonGroup` is what makes that impossible by construction.

The answers, in order:

- `UIStyles.create_tab_button` sets `theme_type_variation = "TabButton"`, keeps
  the 100 px stop (a tab that hugs its text reads as one run of words -- the
  round-12 screenshot), and paints nothing else.
- `UIStyles.create_tab_row(tabs, on_select)` builds the whole bar: buttons from
  the factory, one `ButtonGroup` (exclusive, `allow_unpress` off), the first tab
  on, and `on_select` bound to each tab's `id`. A panel adds the row and tracks
  the buttons only for keyboard shortcut switching.
- The five hand-painted loops are gone; a panel now sets `button_pressed` and
  lets the variation paint the stop.

Gate: `test_ui_buttons` `_test_tabs` -- the factory is the variation, is a
toggle with a hit-sized stop, and installs no colour override; the row is
exclusive (pressing the second unpresses the first) and binds the tab id; and a
scan fails any private `func ...tab_button(...)` outside `ui_styles.gd`, the
shape `character_panel` had. The scanner is self-tested against a synthetic
copy and against the shared call, so a scan that stops matching fails instead
of reporting clean.

### What is NOT a tab row, and why (checked, not assumed)

Three surfaces look like tab bars and are deliberately not one:

- **`chat_ui` channel tabs.** Per-channel hues are data (`{"id": SAY, "color":
  ...}`), so the row's palette is not the truth there. They also already own
  exclusivity correctly: `_set_active_channel` writes `button_pressed` for
  every channel, so two can never be lit. Migrating would trade a working
  loop for a `ButtonGroup` plus a per-item colour pass -- churn, not a fix.
- **`combat_log` filter buttons.** These are MULTI-select: damage and healing
  can both be on. A `ButtonGroup` is single-select by definition, so the row
  would be wrong here; each chip's `font_color` is its category colour
  (damage red, heal green), authored where the category is.
- **`buff_bar` / `settings_panel` toggles.** Same shape: independent toggles,
  not a selection.

The law is "a selection is a row"; a set of independent filters is not a
selection. If a future surface needs "one of N", it is `create_tab_row`.

## 3m. The spacing ladder: five steps, and a gate on the literal

The type scale had sixteen hand-set sizes; the spacing had the same disease one
axis over. `UIThemeData` has carried `space_xs/sm/md/lg/xl` (4/8/12/16/24) since
the token record landed, and layouts ignored it: `add_theme_constant_override(
"separation", 10)` was written 25 times across eleven files, in eight
different values (1, 2, 3, 6, 10, 14, 18, 20). A designer retuning the ladder moved
nothing, because the ladder was not what the panels read.

- **The vocabulary is the token record.** `UIStyles.space("md")` reads
  `space_md`; `UIStyles.snap_space(px)` maps an arbitrary gap to the nearest
  rung. Ties CLIMB, mirroring `snap_font`, so a snapped gap is never tighter
  than the site asked for (6 -> 8, 10 -> 12, 1/2/3 -> 4).
- **A gap is a rung or it is drift.** `test_ui_theme` section 3m scans every
  `.gd` under `ui/` and `core/` for
  `add_theme_constant_override("separation"|"margin_*", <int literal>)` and
  fails on a value that is not a rung. Comment lines are skipped (a doc naming
  the old number is history), and the matcher is self-tested against a
  synthetic offender, so a scan that stops matching fails instead of reporting
  a clean tree.
- **The migration is those 25 literals**, snapped to the nearest rung:
  `1/2/3 -> xs`, `6 -> sm`, `10 -> md`, `14/18 -> lg`, `20 -> xl`. Two of them
  are margins, not separations (`menu_manager`, `interaction_modal`), which is
  why the scan covers `margin_*` too.

What is deliberately NOT a rung: `custom_minimum_size` (a control's size is a
layout decision, not a gap), and `0` (no gap is the absence of the decision).
`space()` falls back to `md` on an unknown name, so a typo costs a consistent
gap rather than a crash.

## 3c. The six type rungs, enforced

The theme only governs a Control that does not override it, so the overrides
were the leak: the audit found sixteen sizes (8..48) hand-set across 51 files
plus 28 more in the six menu scenes. They are all on the ladder now.

- `UIStyles.font_rung(step)` returns the authored value for a rung name, read
  from `data/balance/ui_theme.tres` through `DataService`.
- `UIStyles.snap_font(px)` maps an arbitrary size to the nearest rung, and
  **ties climb** (13 -> 14, 15 -> 16, 17 -> 18) so snapping never makes text
  smaller than the site asked for.
- The sweep replaced `add_theme_font_size_override("font_size", 13)` with
  `... , UIStyles.font_rung("body"))` at every site; scene files took the
  snapped number because a `.tscn` cannot call a helper.

The one documented exception is brand type: the main menu wordmark
(`ui/menus/main_menu.tscn`, the `Title` node) stays at 72 px. It is display
type at a display size, not UI type, and the gate allowlists exactly that node
by path -- a second entry needs a deliberate edit to the test.

`UIStyles._tokens()` caches the record for the process, but it caches **only a
real record**. An autoload that builds a Control in its own `_ready` asks for a
rung before `DataService` has read `data/balance/`; caching the schema defaults
at that moment would make the authored `.tres` inert for the whole session.
The gate asserts the fallback is returned but NOT cached, then that the first
post-load call resolves and caches the authored record (negative control:
disabling the guard fails that leg).

Gate: `test_ui_type_scale` (in DEFAULT_SET) -- six rungs that climb, the
resolver reading the authored file, the snap rule, a self-tested matcher, zero
non-rung literals in `.gd`, zero in `.tscn` outside the wordmark, and the
pre-load cache guard.

## 3e. Motion: the helper, and the three things it must not touch

`create_accessible_tween(node, duration)` collapses a one-shot animation to a
single frame when the player asked for reduced motion (it tags the tween
`ui_reduce_motion` so the behaviour is observable). Routing every animation
through it was the wrong reading of the ladder: **speeding up the wrong tween
breaks it.** Three shapes must keep real time, and they are the only
exemptions:

| Shape | Why the helper is wrong | What the site does instead |
|---|---|---|
| looping pulse | `set_speed_scale(1e6)` on `set_loops()` spins forever | never started; `is_reduce_motion_enabled()` gates it |
| dwell | how long a toast rests is reading time; collapsing it hides the message | the fade is collapsed, the interval stays real |
| timer / readout | a 50 ms scheduling tick, or a bar reporting lifetime left | plain tween, no motion to collapse |

Two real bugs surfaced in the sweep. `party_frames`' low-HP pulse was the one
looping tween with **no** reduce-motion gate, so a reduced-motion player got a
flashing health bar -- the most motion-sensitive widget in the HUD. And
`tooltip_manager`'s toast was a single tween mixing a fade with a hold, so a
naive conversion would have made every toast flash and vanish; its fade now
reads `get_animation_duration()` while the hold keeps its authored seconds.

Exemption is an authored line, not a list in a test:
`# ui-motion-exempt: <reason>` on the tween's line or the two above it. A bare
marker with no reason does not count.

Gate: `test_ui_motion` (in DEFAULT_SET) self-tests its matcher (a synthetic raw
tween is caught, the helper and a reasoned marker are not, a reasonless marker
is caught), then requires zero unmarked raw tweens under `game/ui/` and at
least ten `create_accessible_tween` call sites. It caught one site the sweep
had missed while being written, which is the only evidence worth having.

## 3f. The panel surface: one box, one heading, one header row

A panel is three decisions, and each had several answers:

| Decision | The one answer | What was there |
|---|---|---|
| the box | `UIStyles.create_panel_style(...)` | radius was a raw int (8/12/6/4) and **padding did not exist**, so content sat on the border |
| the heading | `theme_type_variation = "TitleLabel"` via `UIStyles.apply_panel_title` | 13 panels hand-set a font size and a colour; 11 chose `text_primary`, 4 chose gold |
| the header row | `UIPanel.create_header_row(title)` | 12 byte-identical copies, each ending in a bare `Button.new()` X with no accessible name |

`create_panel_style(bg, border, border_width, radius_step, pad_step)` takes
RUNGS: `"lg"` is the panel, `"sm"`/`"xs"` are a slot or a row. Padding defaults
to `space_lg` (16), which is the fix for the reported "panels have no padding";
a tight surface says `"sm"`, it does not say 8.

`TitleLabel` is the accent (`accent_gold`) because that is what the standard
header has always painted, and gold is then authored once instead of four times
in four panels.

**Two dead-code findings, both live bugs.**

- `UIPanel._setup_header()` was a documented override with **no caller in
  eleven of twelve panels**, so every authored title in them (`Community
  Voting`, `The Workbench`, `Submit Report`) never rendered -- the panel showed
  the node-name fallback instead (`_display_title()` prettifies `GuildUi` to
  "Guild"). `_ready` now calls `_setup_header()` before the standard pass,
  which then only fills gaps; `create_header_row` also writes `_panel_title`,
  so the screen-reader label and the visible title are the same string.
- `_apply_high_contrast_to_panel`'s OFF branch repainted the generic stylebox
  over the panel, discarding a hand-picked border (the report dialog's warning
  red, chat's gold). It removes only the override it added, tracked by a
  `hc_style` meta.

Gate: `test_ui_theme` section 3f asserts the padded box, the rung arguments,
the accent heading, the header row's shape (variation + no overrides + an
accessible X), and scans every `UIPanel` subclass for a hand-built `Header`
`HBoxContainer` -- self-tested first (a synthetic copy is caught, the shared
row is not).

## 3l. The pointer law: one gesture, one driver

`core/input/pointer_law.gd` is the ONE answer to "what did the user just
really use". Three facts it encodes, each measured on 4.7.2:

1. **Emulated events are ghosts.** Every event the engine synthesises for
   the other device carries `device == InputEvent.DEVICE_ID_EMULATION`
   (-1). `PointerLaw.is_ghost(event)` is that test, and it is the only
   place the constant is compared.
2. **A ghost is a shadow, not a gesture.** A handler that acts on both
   devices acts TWICE on one gesture: a drag scrolled twice, a finger
   mid-scroll emitted a phantom hover and popped a tooltip, a hold fired
   while the finger was still travelling.
3. **`emulate_touch_from_mouse` is OFF** (`project.godot`,
   `input_devices`). It was ON, and that is why a mouse could drive a
   touch-only affordance while a real finger could not: every touch path
   was written against emulation and never saw the device it claimed to
   serve. With it off, `InputEventScreenTouch`/`ScreenDrag` are the real
   finger and `InputEventMouseButton`/`MouseMotion` are the real pointer,
   so a handler can honour both without guessing which one it got.

The four consumers, all routed through the law:

| Surface | File | What it owns |
|---|---|---|
| Drag scroll | `ui/components/drag_scroll.gd` | finger drag (ScreenDrag), mouse drag (motion + left button), ghost swallow so `ScrollContainer`'s own drag cannot double-apply |
| Slot drag | `ui/components/slot_drag.gd` | press -> slop -> drag -> drop-at-release, for skill / consumable / bag slots |
| Hold to inspect, hold to act | `ui/components/secondary_gesture.gd` | a press that does NOT travel; past `DRAG_SLOP` the timer cancels |
| Hover tooltip | `ui/components/tooltip_manager.gd` | the pointer path is gated by `pointer_is_mouse()`, which a real event outranks the hardware probe |

`TooltipManager._input` is also where `PointerLaw.note(event)` runs: it is
an autoload and sees every event, so `last_is_finger()` is always the
newest REAL input, never a ghost.

Three laws follow, and `test_input_parity.gd` holds them:

- **One gesture, one driver.** The real event drives; its ghost is
  swallowed (`accept_event()`), never handled.
- **The release point decides a drop.** A drag resolves its target at the
  RELEASE position, so a finger whose press belongs to one control still
  lands where it was lifted. A release outside every slot cancels
  (`dropped(from, -1)`), never a silent move to slot 0.
- **A tap is not a drag.** Under `DRAG_SLOP` (12px) nothing starts, so a
  shaky tap stays the control's own gesture (select / use / clear).

A slot's drag is also its "filled" test: `can_drag` answers false for an
empty slot, so the press is left to the slot's own handler and an empty
slot still selects/uses on a tap.

## 3k. Inspect: one gesture per mode, one surface

The inspect surface was **built and never wired**: `TooltipManager` had five
complete builders (item / ability / NPC / player / quest) and zero call sites,
so no player could read an item's stats or an ability's cost -- in either
mode. `InteractionLayer.should_show_tooltips()` (also dead) answered
`platform == DESKTOP`, and its platform probe classed every web client as
mobile, so a desktop browser would have answered "no tooltips" anyway.

The law now:

- **The gesture is per mode, the surface is shared.** `TooltipManager.attach(control, provider, "item")` installs hover where a pointer can hover and long-press where there is a finger; both end in the same `show_*()`. One call shape means a new slot cannot ship desktop-only.
- **"Can it hover?" is a hardware question, not a platform one.** The web build runs on phones and on desktops with a mouse. `pointer_is_mouse()` is the one probe (InputManager's mode first, then `is_touchscreen_available()`); `InteractionLayer` no longer answers it.
- **A tap stays the slot's gesture.** A short touch cancels the long-press timer, so select/use keeps working; only a held touch inspects.
- **Anchor to the control, never to the pointer.** The panel is placed next to its owner (`at_owner` used to be accepted and ignored), because on a phone there is no mouse to follow and the panel would land under the finger.
- **A long-pressed tooltip needs a way out.** A touch outside the owner dismisses it; a touch on the owner does not.
- **The content is announced.** The panel is drawn over the world and never focused, so `attach` sends name + description to `A11yService`.

`test_tooltip_surface` holds the gesture matrix (hover in/out, long press,
short tap, outside dismiss), the anchoring, and that `inventory_ui` and
`action_bar` actually call `attach`. `Item.tooltip_data()` is the single
item -> tooltip projection so two call sites cannot disagree on key names.

### 3k.1 Secondary actions: inspect beats action

A right click was the only way to reach six affordances (clear a skill slot,
clear a quick-access slot, use an inventory item, the party-member menu, the
target menu, the minimap context menu). Touch has no right button.

`SecondaryGesture.attach(control, handler)` arms both: right click fires
immediately, a 0.5s hold fires the same handler with the press position. A
short tap cancels the hold, so the control's own gesture (select / target /
drag) is untouched.

The one conflict is a control that is BOTH inspectable and has a secondary
action -- a skill slot: hold to read, right click to clear. The rule is
**inspect beats action**: when a control carries a tooltip provider the hold
is left to the tooltip, and the secondary action is offered as a button
INSIDE the panel:

```gdscript
TooltipManager.attach(slot, provider, "ability",
        {"label": "Clear slot", "callable": func() -> void: _clear_slot(i)})
```

So the destructive verb never shares a gesture with inspection, and touch
still reaches it. `ActionMenu`'s own long-press timer is retired: a menu does
not own the gesture that opens it (a menu-local timer reopens the menu on any
held touch); the control that owns the affordance arms it.

### 3k.2 Wheel-only affordances

Minimap zoom: the wheel is a shortcut for `ZoomSlider`, which is the touch
control -- no new gesture needed. Chat scrollback: a `RichTextLabel` does not
drag, so the history answers `InputEventScreenDrag` by driving its own
`get_v_scroll_bar()`; leaving the bottom turns `scroll_following` off (new
lines must not yank the view) and dragging back to the bottom turns it on.

`test_input_parity` holds all of it, including the drift gate: a `.gd` under
`res://ui` that branches on `MOUSE_BUTTON_RIGHT` without a touch path fails,
and every inspectable control must call `TooltipManager.attach`.

## 3j. Modals: one veil, one door, focus comes back

`UIStyles.scrim()` is the veil (one alpha token, a high-contrast gain). The
door is `InteractionModal`, which exists because the native
`AcceptDialog`/`ConfirmationDialog` close buttons never receive touches in the
embedded web canvas -- round 9's Add Friend dialog was unclosable and the only
way out was to exit the game.

Touch was fixed there. The keyboard and the reader were not:

| Was | Now |
|---|---|
| the X was `FOCUS_NONE` | focusable -- it is the only way out, so Tab must reach it |
| the X read as "X" | named "Close dialog" |
| the input's only label was its placeholder | named "Player name" (a placeholder vanishes on the first keystroke) |
| nothing said on open | `A11yService.announce(title. body, ASSERTIVE)` -- a modal is put OVER the page, never navigated to, so its name alone is never read |
| focus stayed on the page underneath | focus moves into the dialog (the field, else the primary action) and returns to the opener on close |

`test_interaction_modal` holds all of it, including that closing gives focus
back to the exact control that opened the dialog.

Nine files still build native `AcceptDialog`/`ConfirmationDialog` (they are
`await dialog.confirmed` shaped). They are reachable by mouse on desktop and
broken on web touch; converting them is a follow-up, and new work must use
`InteractionModal`.

## 3i. Loading states: three doors, one law

"Loading" is not one screen. It is three shapes, and each was broken in a
different way:

| The wait | The door | What was wrong |
|---|---|---|
| the SCREEN is changing (menu -> world) | `LoadingUI` overlay, full-rect, threaded load with real progress | the ERROR state and its red status colour shipped with **no way in**; a failed transition fell through to the old scene with no explanation |
| the SCREEN is not changing (login, register) | `UIStyles.set_busy(button, true, "Signing in...")` | nothing at all: `LoginService.login()` is synchronous (password derivation + a rollup rebuild), so the click froze the frame with no feedback -- which is what makes people click twice |
| the PANEL is filling in (the world map paints 48 chunked rows) | a status line, `"Charting the world..."` | a flat blue square with no caption reads as "the map is broken", not "the map is drawing" |

Four rules follow, and `test_ui_loading` holds them:

- **A loop never starts under reduce motion.** A one-shot animation can be
  skipped; a spin cannot, so the spinner does not start at all and the status
  text and progress bar carry the state. (Same class as the party-frame pulse:
  the check is on the loop, not on the frame.)
- **A state change is applied in the same frame** (`_update_display()` from
  every `show_*`), because the overlay is shown from a handler that then
  blocks or awaits -- waiting for the next `_process` can be a second of stale
  text.
- **A state change is announced.** A modal overlay is never navigated to, so
  its name is never read: `A11yService.announce()` with one coalescing key
  (`"loading"`) so forty progress ticks are one line, ASSERTIVE for an error.
- **A failure has a way out.** `show_error(message, retry)` shows the error,
  hides the spinner, and offers a primary "Try again" that re-runs the
  transition. `GameManager` routes every load-failure branch through one door
  (`_direct_change_or_fail`), and `test_ui_loading` asserts there is exactly
  one `change_scene_to_file` call site left.
- **A hidden overlay never wins a pointer.** `hide_loading` sets
  `MOUSE_FILTER_IGNORE` on itself and its backdrop -- a stale full-rect STOP
  silently ate agent/HUD clicks (R36 probe).

`UIPanel.create_loading_indicator()` was deleted: it returned a static "..."
label with no callers and a comment claiming it was an animated spinner.

## 3h. The surface: every box comes from one file

After the button pass, 46 `StyleBoxFlat.new()` calls remained in `ui/` -- and
they were not one thing either:

| What it is | The factory |
|---|---|
| a panel (tooltip, dialogue, toast, combat-log popup, expanded menu) | `create_panel_style(bg, border, width, radius_step, pad_step)` |
| a dot, a tinted row, a bar trough drawn as a Panel, a map marker | `create_solid_style(colour, radius_step)` |
| a chip over the world | `create_overlay_button_style(accent, ...)` |
| a bar's trough and fill | the theme's `ProgressBar` pair |
| a high-contrast panel | `create_high_contrast_panel_style(...)` |

Two shapes were being written as literals and are now rungs of their own:
`"none"` (0 px -- a slot, a row tint, a square preview) and `"round"`
(999 px -- the minimap circle, a joystick handle). A panel with 16 px of
padding around an 8 px dot is a blob, which is why a dot is not a panel.

**The bar was the biggest hole: eleven of fifteen were unstyled.** Four had
hand-built trough/fill pairs (boss HP, party HP, target cast, toast lifetime);
the other eleven -- breath, horde remaining, storm radius, target HP/MP, party
MP, achievement progress, the splash loader, `UIPanel.create_progress_bar` --
inherited Godot's stock grey/blue bar inside a themed panel, which is the
loudest "half prototype" tell in the HUD. Now:

- the theme owns `ProgressBar` background + fill (sm radius, no content
  margins -- a bar's height IS its padding), so an unstyled bar is already
  correct;
- `UIStyles.apply_bar_styles(bar, fill_colour, trough_colour)` states only what
  the bar MEANS. Green = health, blue = mana/breath/storm, red = boss HP and
  "clear the wave", gold = a cast in progress and achievement progress;
- `UIPanel.create_progress_bar` used to style the trough and leave the FILL to
  Godot's stock blue. It delegates now.

**`buff_bar`'s containers had a border and no background.** `StyleBoxFlat`
defaults `bg_color` to mid-grey, so the buff and debuff containers were opaque
grey boxes over the world. They are `create_panel_style(Color(0,0,0,0), success
/error, 1, "sm", "xs")` now: the border carries the meaning, the surface stays
transparent.

Gate: `test_ui_buttons` also fails any `StyleBoxFlat.new()` under `ui/` outside
the factory file (self-tested: a marked exemption is allowed, a reasonless one
is not), and asserts the theme styles both halves of a bar.

## 3g. Buttons: the five kinds, and the chip over the world

The theme knew five button kinds from the start (default, `PrimaryButton`,
`DangerButton`, `GhostButton`, `TabButton`) and the unstyled 170 inherited them
for free. What kept leaking was the door: a script built a `StyleBoxFlat` and
installed it on a `Button`, so "red means destructive" was a bg colour in one
file and a border in another.

The 14 remaining hand-built button styleboxes were **not** all drift. They were
two different things wearing one name:

| What it actually is | The one answer |
|---|---|
| a semantic kind (destructive, CTA, secondary, tab) | `theme_type_variation` |
| a HUD chip drawn ON the world (minimap toggle, menu-bar stop, tooltip action, context row) | `UIStyles.apply_overlay_button(btn, accent, border_width, radius_step, pad_step)` |

A chip is translucent so the world reads through, and it needs an accent border
to be findable; neither is a themed Button. `apply_overlay_button` installs all
four states from one stylebox and authors the alpha once (`overlay_alpha`, 0.9)
instead of 0.75 / 0.8 / 0.9 / 1.0 per widget. Its pressed state fills with the
accent, so a toggle reads as ON without a second stylebox -- the minimap layer
toggles previously filled with the layer colour while keeping the light text,
which was unreadable.

Converted: `minimap` (map button + layer toggles), `main_menu_bar` (three
top-bar stops + the expanded rows), `action_menu` (context rows),
`target_tooltip` (action chips), `admin_toolbar`, `boss_health_bar` (the
warning caption is a panel box, not a private stylebox). Semantics marked:
leave guild / leave party / disband / drop item / abandon quest are
`DangerButton`; the report CTA is `PrimaryButton`; menu rows are `GhostButton`.

`virtual_joystick` keeps its four hand-built styles on purpose: a circular
(radius 999) drag handle that follows the thumb is a touch target, not a
button, and it carries a `# ui-button-exempt: <reason>` marker.

`main_menu_bar._apply_high_contrast` rebuilt five styleboxes per button by hand
when high contrast was on. High contrast is a PALETTE, not a second style: the
block now re-runs the same factories with `high_contrast = true`.

Gate: `test_ui_buttons` fails any `add_theme_stylebox_override("normal"/"hover"/
"pressed")` in `ui/` that does not pass a factory (`UIStyles.create_*` /
`UIStyles.apply_*`) or carry a reasoned marker, and fails any
`theme_type_variation` string the theme does not register -- a typo there fails
silently at runtime, because the Control simply keeps the default look. The
scanner is self-tested (a synthetic hand-built stylebox is caught, a marked
one is not, a reasonless marker is still a violation).

## 3d. One veil, one alpha

The audit counted six dim alphas (0.3, 0.55, 0.6, 0.7, 0.8, 0.9). They were not
six answers to one question: three were a modal **scrim**, two were a dead
palette entry, one was a toast's progress **trough**, and two were **text
outlines**. Only the scrim was drift.

- `UIThemeData.scrim_alpha` (authored 0.6) is the one veil. `validate()`
  refuses `<= 0` (an invisible veil is a bug) and `> 1`.
- `UIStyles.scrim(weight = 1.0)` returns black at the authored alpha times the
  weight. A site that needs a softer one derives it -- `notification_toast`'s
  progress trough is `scrim(0.5)` = 0.30, exactly what it held before -- so a
  second dim level never gets authored.
- High contrast multiplies by `SCRIM_HIGH_CONTRAST_GAIN` (1.5): 0.6 -> 0.9, the
  value the retired `HIGH_CONTRAST_COLORS.background_overlay` held. That entry
  and its normal-mode twin (0.7) had **zero readers** and are deleted; a scrim
  is not a palette colour.
- Text outlines stay literals: a black outline at 0.9 is a contrast tool for
  text over the world, not a veil, and the gate's matcher says so by name.

The gate leg scans every `game/ui/**.gd` for a `Color(0, 0, 0, 0.x)` literal
outside `ui_styles.gd`, skipping a line that names an outline or shadow. It
self-tests the matcher first (a synthetic `dim.color = Color(0, 0, 0, 0.55)`
must be caught; an outline must not be), so "0 offenders" cannot be a scan
that found nothing.

### The second dead toggle

`UIStyles.is_high_contrast_enabled()` read only `OS.has_feature(...)` while
`settings_panel` wrote the account setting -- the identical dead-write bug
section 5 documents for `reduce_motion`. It reads `PlayerConfig` now, and
`scrim()` is its first real caller.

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

`game/tests/test_ui_buttons.gd` (also in DEFAULT_SET) is the button door: no
hand-built button stylebox in `ui/` without a factory or a reasoned
`ui-button-exempt` marker, and no `theme_type_variation` the theme does not
register. Negative control: the scan reported the five sibling lines of the
joystick's marked block before the marker was widened to cover a block, so a
clean run is not a vacuous one.
