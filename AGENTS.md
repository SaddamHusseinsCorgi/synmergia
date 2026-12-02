# Synmergia - Developer Notes for AI Agents

> **Purpose:** This file is a **stable reference** for AI agents
> working on Synmergia. It documents code conventions, architecture,
> and patterns that don't change frequently.
>
> **What this file is NOT:** An operational log, debugging status,
> or session history. (Session notes go in `labs/TASKS.md`.)

> **Root docs:** [README.md](./README.md) (product + architecture) ·
> [CONTRIBUTING.md](./CONTRIBUTING.md) (setup, tests, PRs) ·
> [DEVCODE.md](./DEVCODE.md) (dev environment) · [DEPLOY.md](./DEPLOY.md)
> (server) · [DEPLOY_WEB.md](./DEPLOY_WEB.md) (web) ·
> [DEPLOY-GPU.md](./DEPLOY-GPU.md) (3D pipeline) ·
> [labs/prd-db.md](./labs/prd-db.md) (storage spec) ·
> [labs/prd-ui.md](./labs/prd-ui.md) (UI tokens + theme) ·
> [srv/README.md](./srv/README.md) (sidecars + operations) ·
> [SECURITY.md](./SECURITY.md) · [CREDITS.md](./CREDITS.md) ·
> [TRADEMARK.md](./TRADEMARK.md) · [LICENSE](./LICENSE).

## Recent rounds -- moved to `labs/AGENTS_LOG.md`

This file is a stable reference. The dated round logs that used to sit at the
top (91 entries, 2026-10-28 .. 2026-11-16) now live verbatim in
[`labs/AGENTS_LOG.md`](./labs/AGENTS_LOG.md). Read it when you need the WHY
behind a subsystem; [`labs/TASKS.md`](./labs/TASKS.md) carries the current
session board.

Six facts from that log that still shape every round:

- **Godot 4.7.2 is pinned.** A freshly pulled tree or a new worktree has NO
  `.godot` class cache -- run `godot --headless --path game --import` once
  BEFORE trusting a test result, or every `class_name` looks undeclared and
  a suite can exit 0 while compiling half the project.
- **One test runner:** `scripts/godot_test_runner.sh` (`-j N`, `--all`,
  `--resume`). Timing-sensitive movement/terrain probes are pinned to a
  serial phase ahead of the parallel swarm.
- **A pinned tool is a claim, so test the claim.** `TRESRIDGE_VERSION` pins the
  linter, but a pin can point at a build that passes everything: the lane
  looked green while the pin reported "0 edges inferred, exit 0" over a root it
  could not judge. The `Pin canary` step in `tres-ci.yml` now asserts the
  pinned linter still refuses a wrong root before any verdict is trusted. When
  you add a pinned external tool, pin it AND assert one behaviour that must
  fail.
- **A pinned lane must not need a secret.** `tresridge` is public on npm, so the pin
  is fetched anonymously and a fork's PR runs the same lane as `main`. A gate
  behind a secret silently skips on every fork. (When tresridge was private the
  lane needed a PAT; the `x-access-token:<token>@` URL shape rejects a
  fine-grained PAT, so the bare `https://<token>@github.com/...` form was the
  only one that worked.)
- **tresridge is on npm (`1.2.0`), and npm IS the pin.** CI installs
  `tresridge@1.2.0` exactly (no `^`, no `~`) and runs `bin/cli.mjs` from
  `node_modules`, so the gate judges the tree with the same artifact any host
  installs -- with provenance, from a tag, not from a bare SHA. Locally,
  `TRESRIDGE=node_modules/tresridge/bin/cli.mjs scripts/gen-relations.mjs`
  reproduces the whole relation gate. The pin moved off a commit (`0057c57`)
  once the standard was published; the version pin is strictly stronger,
  because a published tarball is immutable and its tag names the release.
  Two traps: `gen-relations.mjs` exits 0 and writes nothing when `TRESRIDGE`
  is unset, so an un-exported run looks like a clean reproducibility check
  while having done nothing (always confirm the CLI path is set and the output
  file is non-empty); and `/tmp` does not survive between sessions, so a `/tmp`
  install is gone on the next round -- reinstall rather than assuming a stale
  path still resolves.
- **The clipmap is the sole terrain renderer.** `LODManager` and the legacy
  `globe_terrain_streamer` are retired; the one idea that survived (Markov
  prefetch) is `PropLayer.enable_prefetch`.
- **One tier scale:** `GameTier` is the single source for skill tiers, item
  rarity, titles and achievements. `UNCOMMON` is retired.
- **Admin keys are gated:** `WardGateService` + `data/gates/` hold role 0 and
  the Skywarden token, fail-closed on every leg -- keep that gate closed.
- **Crowd control is flags, not labels.** A skill-authored stun/root/slow only
  works because the builders set `can_move`/`can_cast`/`can_attack`; consumers
  gate by duck-type, so a missing flag is an inert buff-bar icon. A slow is a
  negative `movement_speed_multiplier` delta from the entry's authored `value`.
- **A control is a property of the EFFECT, not of its name.** `ControlFlags`
  (`core/combat/control_flags.gd`) resolves `effect_id -> record` and reads
  `effect_type == CONTROL` / `control_type` / `is_taunt`. Do not classify an
  effect by id prefix: the prefix scan missed nine authored controls
  (`debuff_stun`, `debuff_void_snare`, `debuff_time_stop`, ...) whose names did
  not start with the magic words, so their skills never counted as carrying
  crowd control. `test_control_flags` pins both directions (no regression on
  the old names, no misses on the new ones, whole-catalog agreement).

## The ground seat contract: props ride the DRAWN surface, not the law

`GlobeClipmap` draws its mesh at `radius + draw_lift + ground_height(dir)`
(main world `TILE_LIFT` = 0.52 m). `PropLayer` used to seat every tree,
bush, flower and rock at `radius + ground_height(dir)`, i.e. 0.52 m UNDER
the mesh -- invisible on a trunk, decisive on a 0.55 m blade of grass, so
the ground read as bare ("I have not seen trees or rocks on the starter
plains"). The fix is a two-line contract, and it is the pattern for every
future renderer:

- The RENDERER owns `draw_lift` and pushes it: `_prop_layer.ground_lift =
  draw_lift` (`globe_clipmap.gd`).
- The PROP LAYER adds `ground_lift` at EVERY seat it computes and never
  guesses one. A renderer that does not wire it gets `0.0` (correct for a
  world whose geometry rides the base shell -- the underworld).
- Standing water above `WATER_MARGIN` refuses trunks/rocks/boulders;
  shallow-water plants stay legal.
- `test_prop_ground_agreement.gd` (in `DEFAULT_SET`) pins the clipmap's
  draw height, the prop's seat, both negative controls, and the wiring.

Two more laws learned with it:

- **Grass/tufts are one `MultiMesh` per chunk; details and trees are
  individual `MeshInstance3D` nodes (3-5 draws each).** Density of the
  unbatched families is bounded by DRAW CALLS, not triangles: on the
  wasm/SwiftShader client tripling `DETAIL_DENSITY_KM2` took a frame from
  ~1 s to >10 s, while tripling the batched grass was free. Raise grass
  density freely; raise detail/tree density only behind a batch.
- **The grass carpet is a viewer-centred async band** (`GRASS_NEAR_M` =
  260 m against the ~220 m nearest-chunk-centre distance at depth 6;
  `GRASS_KEEP_M` = 320). A narrower band silently excludes the chunk the
  viewer stands in -- the carpet vanished at spawn when it was 150 m.
- **`look` on a body must go through the body's own look law.** The globe
  body re-derives its pivot basis from `look_yaw`/`look_pitch` every
  physics frame, so `AgentDriver._orbit_body` calls `orbit_camera()` first
  (touch-HUD path), then the camera's `orbit()`, then a raw pivot turn. The
  old synthetic mouse-motion path was a silent no-op: an agent could move
  but never turn.

## The game OS: services + schemas, canonicalized (READ THIS BEFORE A SYSTEM)

Synmergia is not a pile of single-purpose static systems. It is a **game OS**:
a fluid lattice of **services** (`game/core/services/*.gd`, autoloaded) that
read **canonical definitions** (schemas in `game/core/schemas/*.gd`, data in
`game/data/**/*.tres`). The substrate is extractable -- the reusable frame is
the point, not a byproduct (see `labs/world-building-arch.md`).

Five laws. They are how we keep the OS fluid instead of accruing copies.

1. **Define from schema + data, not from code.** A new system's shape belongs
   in a `core/schemas/*.gd` `@export` surface and its values in a `.tres`. A
   service *consumes* a definition; it does not hardcode one. If you are
   writing a `match`/`if` ladder of literal values, that ladder is a schema
   asking to exist. `labs/data-authoring-baseline.md` is the authoring
   contract; `test_data_naming_lint.gd` is the gate.
2. **One source per concept -- canonicalize, never re-inline.** The recurring
   bug in this repo is a second copy of a thing that already had a home:
   `GameTier` (five rungs) re-inlined as a local dict; a stat key spelled by
   hand instead of `StatId`; `crit_chance` hand-copied in five spawn paths and
   dropped in three. When you need a value another system already owns, READ
   it (`GameTier.color(name)`, `StatId.is_valid(key)`,
   `EnemyData.apply_stats_to(...)`). If no single owner exists yet, make one --
   do not add a second copy.
3. **Services are shared, not per-site.** A behavior every caller needs (stat
   seeding, hit resolution, crit, cooldowns) is one service/helper the callers
   route through. Copy-paste-per-callsite is how the crit bug happened: five
   pipelines each remembered the primaries and three forgot the crit identity.
   When a second caller wants the same logic, extract the helper; the second
   call site is the signal, not the exception.
4. **Players, enemies, agents, NPCs are the same bodies.** An enemy uses
   skills, crit, and cooldowns through the SAME `CombatComponent` / hit table /
   `StatId` math a player does -- enemies are not a parallel implementation.
   Author a behavior once, on the shared body, and every actor gets it. This is
   the reuse rule (3) applied to actors.
5. **Bands and tiers are the FIVE rungs, always.** common / rare / epic /
   legendary / mythic, from `GameTier`. A local 4-rung ladder or a private
   palette is drift, and `test_skill_tier_parity.gd` exists to fail it.

### The core / data boundary

`game/core/` owns **how**: schemas (`@export` shape + validation), services,
loaders, algorithms, lifecycle. `game/data/` owns **what**: `.tres` values,
ids, prices, stat lines, spawn tables, clip maps, asset paths, catalogs, and
the model/art/brand/texture/shader assets themselves.

The `@export` surface stays in core; the record that fills it moves to
`game/data`. A service resolves the record through `DataService`; it does not
keep a literal copy. If a designer can change the value without changing
behavior, it is data. `game/assets/` and `game/models/` are retired.

Every runtime model has a `ModelData` record under `game/data/models/`. Actors
carry `model_id`; `DataService.get_model(model_id)` resolves `asset_path`,
scale, and clips. No actor carries a GLB path. The record and registry law is
`labs/prd-models.md`.

### The current use case: classes within species

Species are **bodies** (`core/schemas/species.gd`: stat deltas, relations,
hitbox fairness law). Classes are the **verbs** layered on a body
(`core/schemas/character_class.gd`: role, focal stats, resource type,
`starting_skills`). A playable identity is a **species x class** pair, and the
18 classes are distributed across the 3 species -- there is no separate
"species skill system"; species-skill work is the class layer that already
exists, authored per species.

- **Identity verbs are canonical and shared.** A class's FIRST
  `starting_skills` entry carries its family identity verb, read off `role`
  (TANK=control, BENDER=teleport, HEALER=heal, DD/MAGE/ROGUE=damage). The verb
  is a property of the LANE, so it is authored once and shared by every class
  in that lane -- not re-invented per class. Enforced by
  `test_data_naming_lint.gd` (see "The starter law").
- **The class field surface is the contract.** `crit_chance_bonus`,
  `crit_damage_bonus`, `attack_speed_bonus`, `focal_stat_1/2`,
  `resource_type`, `base_stats`/`stat_growth` are all DATA. A class's identity
  (a ranger crits harder, a rogue is faster) is authored in the `.tres`, not
  special-cased in a service. Prefer adding a field + data over a code branch.
- **Crit is one system on three AXES, and every class carries it.**
  `StatId.crit_axis_for` picks the axis off the skill: a magical skill crits off
  INT, a heal off WIS, anything else off agility. One formula
  (`StatId.crit_chance_on_axis`: base + axis_value * rate + the `crit_chance`
  delta) serves all three, so a mage/healer crit and a rogue crit are the same
  shape with a different per-point rate. Every playable class authors a positive
  `crit_chance_bonus` AND `crit_damage_bonus` in its `.tres` (TANK/DD/MAGE/
  ROGUE/BENDER/HEALER each a lane value); the ranger trio is the highest. A
  class left at the `0.0` default is a bug -- `test_crit_system` section 8 fails
  on it. Enforced by `test_crit_system.gd`.
- **When you extend this layer:** put the shape in the schema, the values in
  the `.tres`, the behavior in one shared service, and the vocabulary in
  `StatId` / `GameTier`. Then add the test that asserts it on the SPAWNED/
  built body, not just on the template (see the enemy-seeder note below).

## The in-game UI: one theme, one scale (READ BEFORE ANY PANEL)

The UI had a style guide (`ui/components/ui_styles.gd`) and no enforcement:
331 `Color()` literals, 68 `StyleBoxFlat.new()` sites, six corner radii,
205 `Button.new()` of which 35 styled themselves, and no `gui/theme` in
`project.godot` -- so every unstyled Control rendered in Godot's stock theme
next to a styled one. The audit and the migration ladder live in
[`labs/prd-ui.md`](./labs/prd-ui.md).

- **The enforcement point is a `Theme` on the `Window`.** `UITheme` (in
  `core/ui/ui_theme.gd`) builds it from `UIThemeData` (in
  `data/balance/ui_theme.tres`); `UITheme.apply_root(get_tree().root)` runs
  once from the HUD and the main menu. A Control that styles nothing inherits
  the type scale, the spacing, the radii and the button states.
- **Tokens are data.** Six type rungs (10/12/14/16/18/24), five spaces,
  three radii, three durations. `validate()` refuses a scale that does not
  climb. Retune the interface by editing the `.tres`, not by editing panels.
- **One vocabulary.** Buttons: default, `PrimaryButton`, `DangerButton`,
  `GhostButton`, `TabButton`. Panels: default, `CardPanel`. Labels: default,
  `CaptionLabel`, `TitleLabel`, `DisplayLabel`, `MutedLabel`. A new visual
  kind is a new variation in `UITheme`, not a private stylebox in a panel.
- **`UIStyles` keeps the palette and the factories.** The theme reads
  `UIStyles.COLORS`; do not introduce a second palette to "fix" a colour.
- **The player's settings are honoured, not just the OS.** `reduce_motion`
  was written by the settings panel and read by nobody;
  `is_reduce_motion_enabled()` now consults the account setting, and
  `create_accessible_tween` finishes on the first frame instead of calling
  `set_parallel(true)` (which skips nothing). Same defect class as
  `ui_text_scale`.
- **Theme lookup is only resolved once the tree enters.** A test that asserts
  inheritance must `await process_frame` first; in `_init()` every Control
  reads the engine default and the leg passes for the wrong reason.
- **Gate:** `test_ui_theme` (in DEFAULT_SET) asserts the tokens, the states,
  the variations, bare-Control inheritance and the reduce-motion toggle.
- **There is no hand-built button factory any more.** `create_button_style` /
  `apply_button_styles` / `_make_button_stylebox` were deleted once their last
  caller moved to a variation: keeping them meant a future caller could bypass
  the theme. `apply_cta_button` sets the `PrimaryButton` variation instead of
  building a private green stylebox; a tab stop is `TabButton` +
  `toggle_mode`, never a per-tab `normal` override.
  `UIStyles.ensure_theme(ctrl)` attaches the theme to whatever window a screen
  lands in, so login/lobby/character-select look finished without the HUD.
- **Six type rungs, and nothing else.** `caption/small/body/label/title/display`
  live in `data/balance/ui_theme.tres`; read one with `UIStyles.font_rung(step)`
  and snap an arbitrary size with `UIStyles.snap_font(px)` (ties climb, so
  snapping never shrinks text). A `font_size` literal that is not a rung fails
  `test_ui_type_scale`. The only exception is the main-menu wordmark, allowlisted
  by node path in that test. `UIStyles._tokens()` caches ONLY a real record: an
  autoload that builds UI in `_ready` runs before DataService reads
  `data/balance/`, and caching the defaults there would make the .tres inert.
- **Five spacing steps, and nothing else.** `xs/sm/md/lg/xl` (4/8/12/16/24)
  live in the same record; read one with `UIStyles.space(step)` and snap an
  arbitrary gap with `UIStyles.snap_space(px)` (ties climb, mirroring
  `snap_font`). A literal in `add_theme_constant_override("separation", N)` or
  a `margin_*` override that is not a rung fails `test_ui_theme`. `0` and
  `custom_minimum_size` are not gaps and are not gated.
- **One tab row.** `UIStyles.create_tab_row(tabs, on_select)` builds the bar:
  `TabButton` stops (the variation paints off/on -- a panel never adds
  `font_color`), one `ButtonGroup` so two tabs can never be lit, the first tab
  on, and `on_select` bound to each tab's id. `create_tab_button` is the single
  stop. A private `func ...tab_button(...)` outside `ui_styles.gd` fails
  `test_ui_buttons`; a per-channel palette (chat) is the documented exception.
- **One box per panel.** A `UIPanel` subclass builds into `Panel/Main` -- the
  same VBox the standard header pass fills. `add_content_to_panel(panel)` and
  `get_content()` return that box; they used to add a sibling `Content` VBox,
  which split the header from the body. `test_ui_theme` asserts it.
- **One veil, one alpha.** The black rectangle a modal puts between the world
  and itself reads `UIStyles.scrim()` -- authored once as
  `UIThemeData.scrim_alpha` (0.6). A site that wants a softer one passes a
  weight (`UIStyles.scrim(0.5)`, a bar's trough); a site that wants a darker
  one gets high contrast, which multiplies by `SCRIM_HIGH_CONTRAST_GAIN` (1.5,
  landing on the 0.9 the retired high-contrast palette entry held). Do NOT add
  a `background_overlay` palette colour back: that entry existed twice (0.7 and
  0.9) with no readers. A `Color(0, 0, 0, 0.x)` literal in `game/ui` fails
  `test_ui_theme` unless the line is a text outline.
- **`is_high_contrast_enabled()` reads the account setting.** It read only the
  OS feature, so the settings toggle was a dead write -- the same defect
  `is_reduce_motion_enabled()` had. Any new settings toggle needs its reader
  wired in the same change.
- **A panel is three one-liners, and `_setup_header` finally runs.** The box is
  `UIStyles.create_panel_style(bg, border, w, radius_step, pad_step)` -- radius
  and padding are RUNGS, and padding defaults to `lg` (16) so content is never
  flush against the border. The heading is the `TitleLabel` variation via
  `UIStyles.apply_panel_title` (it owns the size and the accent; a panel that
  paints its own title is a second source). The row is
  `UIPanel.create_header_row(title)`, which also writes `_panel_title` so the
  a11y label matches. `_setup_header()` is now called by `UIPanel._ready`
  BEFORE the standard pass; it previously had no caller, so eleven panels'
  authored titles never rendered and the node-name fallback showed instead.
  `test_ui_theme` fails a hand-built `Header` HBoxContainer in a UIPanel
  subclass.
- **A button is a variation, or a chip -- never a private stylebox.** Five
  kinds cover the semantics (default / `PrimaryButton` / `DangerButton` /
  `GhostButton` / `TabButton`); a control drawn ON the 3D world (minimap
  toggle, menu-bar stop, tooltip action, context row) is a chip:
  `UIStyles.apply_overlay_button(btn, accent, border_width, radius_step,
  pad_step)`. The chip's translucency is authored once as
  `UIThemeData.overlay_alpha` (0.9) and its pressed state fills with the
  accent, so a toggle reads ON without a second stylebox. `test_ui_buttons`
  fails an `add_theme_stylebox_override("normal"/"hover"/"pressed")` in `ui/`
  that does not pass a factory, and fails a `theme_type_variation` the theme
  does not register (a typo there is silent -- the Control keeps the default
  look). `virtual_joystick`'s circular drag handles are the one exemption,
  marked `# ui-button-exempt: <reason>`. High contrast is a PALETTE: re-run
  the factory with `high_contrast = true`, never rebuild the styleboxes.
- **Every box comes from `ui_styles.gd`.** No `StyleBoxFlat.new()` exists in
  `ui/` outside that file -- a panel is `create_panel_style`, a dot / tinted
  row / bar trough drawn as a Panel is `create_solid_style`, and radius takes a
  rung or one of two SHAPES: `"none"` (0 px, a slot) and `"round"` (999 px, a
  circle). A bar is not a box at all: the theme styles `ProgressBar`
  background + fill, and `UIStyles.apply_bar_styles(bar, fill_colour)` states
  only what the bar MEANS -- eleven of the fifteen HUD bars had no style and
  inherited Godot's stock grey/blue before that. `test_ui_buttons` fails a
  hand-built box anywhere under `ui/`.
- **A wait says what it is waiting for, in the place the user is looking.**
  Three doors: the screen is changing -> the full-screen `LoadingUI` overlay
  (threaded load, real progress, 700 ms minimum so it reads as intentional);
  the screen is NOT changing (a login, a save) -> `UIStyles.set_busy(button,
  true, "Signing in...")`, which disables the button so a second click cannot
  start the work twice; a panel filling in -> a status line. `LoadingUI`'s
  ERROR state is reachable only through `show_error(message, retry)` and every
  load failure in `GameManager` goes through `_direct_change_or_fail`, so a
  failed transition says so and offers "Try again" instead of falling back to
  the old screen silently. Two traps: a SYNCHRONOUS call that blocks (login is
  PBKDF2 + a rollup rebuild) must `await get_tree().process_frame` after
  setting the busy label or the label never paints; and a LOOPING animation
  (the spinner) cannot be "skipped" under reduce motion -- it must never
  start. `test_ui_loading` gates all of it.
- **Motion has a helper and three exemptions.** `UIStyles.create_accessible_tween`
  collapses a one-shot animation under the player's reduce-motion setting. It is
  the WRONG tool for a looping pulse (speeding it up only spins it -- gate the
  loop with `is_reduce_motion_enabled()` instead), for a dwell (a toast's hold is
  reading time, so collapse only the fade via `get_animation_duration()`), and
  for a timer/readout. A raw `create_tween()` in `game/ui` needs a
  `# ui-motion-exempt: <reason>` marker on its line or the two above it;
  `test_ui_motion` fails an unmarked one.
- **Chat is a bottom-left DOCK, collapsed by default.** The panel used to be a
  400x290 block at z 300 that covered the HUD. It is now one 28 px bar at the
  bottom-left (`Chat | <latest message>`, `Chat (N)` while unread) that expands
  on Enter/click and folds on Escape, a sent line, or a second click. Keep it in
  the MenuManager z-stack law (HUD 100 < chat 300 < menus 350 < panels 500).
  `test_chat_dock` is the gate.

## READ FIRST

Four things that have caused repeated agent damage in this
repo. If you only read one section of this file, read these:

1. **[Autoloads and class_name](#autoloads-and-class_name)** —
   the autoload identifier and `class_name` register different
   things. Putting them on the same script with the same name
   silently breaks code. Read this BEFORE adding any new
   autoload or class.
2. **[Tabs, not spaces](#indentation)** — once a `.gd` file uses
   tabs, every subsequent line must use tabs. Mixed indentation
   is a parse error in 4.7.2.
3. **[No UTF-8 in source](#code-standards)** — emoji, smart
   quotes, and non-ASCII characters cause Godot import failures.
   The existing codebase has 142 lines with emoji (mostly in
   `discord_webhook.gd` and `waypoint_service.gd`); don't
   add more.
4. **[There is ONE test runner](#testing)** — `scripts/godot_test_runner.sh`
   (parallel built in, `-j N`/JOBS default 4). It is LIVE and already
   parallel; run it freely. Do NOT write or repeat a "do not run the
   runners" note — that stale instruction has been purged many times and
   keeps creeping back from copied briefs. Never reintroduce it.

---

## Project Overview

Synmergia is a Godot 4.7.2 based MMORPG with an authoritative
server architecture. The architecture has four layers:
**Godot client → Multi-iso orchestrator → State tree
(content-hash) → Postgres + cache**. The orchestrator and
state tree are the **frame**; they live in `/game/core/frame/` and can
extract to their own project.

- **Language:** GDScript
- **Engine:** Godot 4.7.2
- **Architecture:** Client + Authoritative Server + Multi-iso orchestrator + State tree
- **Game root:** `game/` (open this in the Godot editor)
- **Frame root:** `/game/core/frame/` (in Godot project)
- **Persistence layer:** `game/adapters/` (Postgres, Redis, memory)
  — defined in `labs/prd-db.md`. Adapter layer is the official
  interface for all service-level storage.

---

## Code Style Conventions

### Indentation
- **GDScript files (.gd)**: Use **tabs** (not spaces)
- Tab width: 4 characters visually
- `.editorconfig` is configured for automatic enforcement

### Naming Conventions
- Files: `snake_case.gd`
- Classes: `PascalCase`
- Signals: `entity_spawned`, `player_joined`, `target_acquired`
- Enums: `PascalCase.VALUE` (e.g., `Entity.EntityType.PLAYER`)
- Constants: `SCREAMING_SNAKE_CASE`

### Code Patterns
- **Inner classes** for related utilities:
  - `SpawnMetadata`
  - `NotificationService.AlertScope`
  - `NotifKind`
  - `CommunityGovernance.Vote`
  - `CommunityGovernance.ModeratorProgression`
- **Signal naming:** verb past tense (`entity_spawned`, `player_left`)
- **Factory methods** for complex object creation
- **Service singletons** via autoload
- **Frame primitives** in `/game/core/frame/`: NO autoload, NO `class_name`, NO GameManager dependency

### Working with Code

**File Editing:**
- Shell commands and heredocs can be problematic to edit programmatically — prefer direct file edits when possible
- Pay close attention to indentation (GDScript uses tabs, not spaces)
- Always check for unclosed braces, parentheses, and quotes

**Code Standards:**
- Use **tabs** for indentation in GDScript files — `.editorconfig` enforces this
- **No UTF-8 special characters** in the codebase — they cause Godot import issues
- Use `TODO` comments for incomplete work or stubs
- Avoid legacy code, wrappers, and aliases — use current methods when available

**Implementation:**
- Wire and integrate features as you go — look for other code that could benefit from the same wiring
- **Work to completion** — avoid leaving code in a half-baked or non-functional state
- Use existing architecture, methodology, and systems — don't reinvent patterns or go rogue
- The system should function as a **cohesive unit**, not a scattered collection of unrelated pieces

---

---

## Autoloads and class_name

Autoloads are singleton services available globally. `class_name` registers a
script's type as a global identifier. **They look identical when you write
code but behave very differently.** Misuse causes silent runtime errors
(null instance, wrong method dispatch) that cascade through `_ready` and
look like parse errors elsewhere.

**The two rules:**

1. **Autoload name and `class_name` MUST NOT be the same string.** The
   autoload identifier shadows the class_name; you lose the ability to
   call `X.new()` or `extends X` reliably. One of them wins, the parser
   does not warn, and the loser silently does the wrong thing.

2. **Autoloads cannot be instantiated.** `X.new()` on an autoload
   identifier fails at runtime (autoloads are Nodes, not Scripts).
   To make a fresh instance, `load("res://path.gd").new()`.

### Naming

| Aspect | Rule | Example |
|--------|------|---------|
| Filename | `snake_case.gd` | `notification_service.gd` |
| Autoload name | `PascalCase` | `NotificationService` |
| `class_name` | Pick one of: omit it OR rename it differently from the autoload | `class_name NotifDispatcher` is OK; `class_name NotificationService` is NOT if `NotificationService` is also an autoload |

### When to add `class_name`

Add `class_name` when you need to:

- **Instantiate**: `var x := MyClass.new()` (the class is not an autoload)
- **Type-annotate a parameter or variable**: `func process(e: MyClass)`
- **Type-check at runtime**: `if node is MyClass`

Do **not** add `class_name` when the script is an autoload, unless you have
a concrete reason (see below). Autoloads are already globally accessible by
their autoload name; adding `class_name X` where X is also the autoload name
creates a shadow.

### The one case where `class_name` on an autoload is legitimate

If a file is an autoload AND is also extended by other classes (e.g.
`extends Entity` where `Entity` is an autoload), then `class_name Entity`
on the base script is needed so the parser can resolve the parent type
in the `extends` statement. But this is a **smell**: the script is doing
two things (base class + autoload singleton). If you find yourself here,
consider:

- **Option A**: Split. Make the base class its own file (no autoload),
  have the autoload be a small wrapper that `extends BaseClass` and adds
  the singleton state. Other code does `extends BaseClass` and
  `BaseClass.new()`. No shadow.
- **Option B**: Keep `class_name`, but use the autoload ONLY for the
  singleton globals (logger, registry, dispatcher) and never call
  `Entity.new()`. To spawn new entities, use a dedicated subclass
  (`class_name EnemyEntity extends Entity` in a separate file) or
  `load("res://core/entities/entity.gd").new()`.

The current code uses **Option A** for `Entity`: the base class
`res://core/entities/entity.gd` is **not** an autoload. The autoload
was removed from `project.godot` and the script now exposes only
`class_name Entity`. Spawning is done via `Entity.new()` (or
`load("res://core/entities/entity.gd").new()` from contexts that
should not depend on the global class registry). Subclasses
(`extends Entity`) live in `entities/enemy.gd`,
`core/entities/npc_entity.gd`, and `core/entities/skill_academy_npc.gd`.

The old `const Entity = preload("res://core/entities/entity.gd")`
workarounds in 27 callers were removed: they are no longer needed
since `class_name Entity` resolves cleanly without an autoload shadow.
The regression test `tests/test_entity_autoload.gd` covers the fix.

**Allowlist of intentional `class_name` + autoload collisions.** A
small number of autoloads keep both, and they are tracked in
`tests/test_autoload_audit.gd`:

- `QoSService` -- the script exposes static shim methods (e.g.
  `QoSService.rate_limit(...)`) that internally resolve the autoload
  at runtime. The static methods are convenience wrappers; the
  actual state lives in the autoload. The class_name also lets
  callers type-annotate `func (svc: QoSService)`. Do not add more
  entries to this allowlist without updating the audit test and
  this section.

### Accessing autoloads

```gdscript
# Correct: use the autoload name directly (it's already an instance)
NotificationService.notify(...)
QoSService.rate_limit(player_id, "combat")

# Correct: type-check via the autoload name (no class_name needed)
if node.get_parent() == GameManager:
    pass

# Correct: type-annotate a parameter using the autoload name
func process(svc: NotificationService) -> void:
    pass

# Wrong: trying to create a new instance of an autoload
var ns := NotificationService.new()  # FAILS at runtime

# Correct: instantiate a non-autoload class
var math := CombatMath.new()         # class_name CombatMath, no autoload
```

### Extending an autoload's script

```gdscript
# If the autoload file has class_name, this works:
extends Entity  # requires class_name Entity in entity.gd
class_name EnemyEntity

# If the autoload file does NOT have class_name, you must preload:
const EntityScript = preload("res://core/entities/entity.gd")
extends EntityScript
class_name EnemyEntity
```

Preload is more verbose but removes the shadowing risk. Prefer it when
the base script is an autoload.

### Autoload order

The autoload list in `project.godot` is the load and `_ready` order. Top
to bottom. If autoload A's `_ready` calls a method on autoload B, then
A must be listed **after** B. Get this wrong and you get:

```
Attempt to call function 'X' on a null instance
```

This error is misleading. It points to the *caller* (A) but the *cause*
is the *callee* (B) not being ready. Walking the call stack backward
often reveals the real problem.

To check autoload order:

```bash
awk '/^\[autoload\]/{flag=1; next} /^\[/{flag=0} flag' game/project.godot \
  | grep -oP '^\w+(?==)'
```

To detect forward references (autoload using another that comes later
in the list), scan each autoload's source for bare references to other
autoload names. A reference like `GameManager.foo` in `QoSService.gd`
is a forward reference if `GameManager` is listed after `QoSService`
in the autoload list.

### Cycles

Three flavors of cycle, all silent:

1. **`_ready` cycle**: A._ready() calls B.method(), B._ready() calls
   A.method(). Both fail with null instance. No "circular dependency"
   diagnostic. Fix: defer the cross-service calls with
   `call_deferred()` or `await get_tree().process_frame`.

2. **Preload cycle**: A preloads B, B preloads A. Parse error in both
   files. The error message names both, but the root cause is the
   cycle, not the parse error. Fix: extract a third file C that both A
   and B depend on, or use `load()` (runtime) instead of `preload()`
   (parse-time) for one of the references.

3. **Autoload name cycle**: A's autoload entry references B (via direct
   call in `_ready`), B's references A. Same null instance error as
   case 1. Fix: same as case 1.

### When you cannot `extends` an autoload

You cannot use an autoload as the parent class in `extends`. The autoload
is a singleton instance, not a script type. If you need to extend the
script that backs an autoload, you must give that script a `class_name`
(no name collision with the autoload) or preload it.

### Self-recovery playbook (when in a loop)

If the project won't load and you're seeing a cascade of errors:

1. **Stop and identify the FIRST parse error.** Godot reports many
   files failed; usually one is the root cause and the rest are
   downstream. Read the error list top to bottom.

2. **For each candidate root file, check**:
   - Does the file have `class_name X` where X is also an autoload?
     Remove the `class_name` or rename the autoload.
   - Is the file trying `X.new()` where X is an autoload? Use
     `load("res://path.gd").new()` or refactor to a subclass.
   - Does the file extend an autoload's script? Add `class_name` to
     the parent (no collision) or use `preload(...).new()`.
   - Does the file reference an autoload that comes LATER in
     `project.godot`? Move the reference to `call_deferred` or move
     the autoload up in the list.
   - Is the file using a reserved keyword as a variable name
     (`class_name`, `signal`, `func`)? Rename it.
   - Mixed indentation (tabs vs spaces)? Run `cat -A file.gd` to see
     the actual whitespace; pick one and stick to it.
   - `Resource.get("key", default)` parse error? In 4.7.2, default
     args to `Resource.get` were removed. Use `if resource.has(key)`
     guard or `resource.get(key, null)`.
   - Type inference on ternary (`var x := a if cond else b`)? Add
     explicit type: `var x: T = a if cond else b`.

3. **If the file itself is unrecoverable**, do NOT delete the
   business logic as a first resort. Instead:
   - `git stash` to save the working file
   - Reduce the file to: `## Header\nextends Node\nconst Deps = preload(...)`
   - Verify the rest of the project loads
   - Restore the file piece by piece (or use `git checkout HEAD~1 -- file`)
     to find which lines reintroduce the error

4. **Last resort: gut the file.** Only acceptable if (a) the file is
   not on the critical path for the boot sequence, (b) you've checked
   that no other file preloads it, and (c) you record the deletion
   in the commit message with `BREAKING:` so a future agent can
   restore it from history. The pattern:
   ```
   ## OldName - what it did
   ## One-line summary of what was lost
   extends Node
   const Dep = preload("res://path.gd")
   ```
   This is a 3-line stub that does not cascade.

5. **If a stub was created, file a follow-up** to restore the
   implementation. The git history (`git log --all -- path/to/file.gd`)
   has every prior version.

### Diagnostic commands

```bash
# List autoloads in order
awk '/^\[autoload\]/{flag=1; next} /^\[/{flag=0} flag' game/project.godot \
  | grep -oP '^\w+(?==)'

# Find class_name collisions with autoloads
awk '/^\[autoload\]/{flag=1; next} /^\[/{flag=0} flag' game/project.godot \
  | grep -oP '^\w+(?==)' | sort -u \
  | while read a; do
      grep -lP "^\s*class_name\s+${a}\s*$" game/ -r --include="*.gd"
    done

# Find .new() calls on autoload names
# (autoloads are PascalCase; bare class_names are also PascalCase; this
#  returns all .new() calls; manually filter for autoloads)
grep -rEn "\b[A-Z]\w+\.new\(\)" game/ --include="*.gd"

# Find tabs vs spaces in a file
cat -A game/path/to/file.gd | head -5  # ^I = tab, $ = end of line
```

## Architecture

### Core Services (Autoloaded)

A curated subset. For the full autoload list (50+ entries), see
`game/project.godot` `[autoload]` section. This table groups by
purpose; if a service is missing here, it doesn't mean it doesn't
exist.

| Service | Purpose |
|---------|---------|
| **Core base class** | |
| `Entity` | Base class for all entities (`class_name Entity`, NOT an autoload). Use `extends Entity` and `Entity.new()`. |
| **World building & frame** | |
| `FrameService` | Frame execution isolation, seed authority, and T3 state tree management (D030). |
| `ShardParameters` | Dynamic world/shard parameters with immediate or 5-min coalesced persistence (D033). |
| `OpenSeedRegistry` | Reconnect window TTL tracking (5-min default) and instance state finalization (D032). |
| **Storage / persistence** | |
| `AdapterRegistry` | Pluggable storage adapter registry. See `labs/prd-db.md` for the spec. |
| `BackendFactory` | Builds persistence + cache adapters from config. Used during boot. |
| **Event & notification** | |
| `EventHub` | Central event hub with unified entity signals (was named `EventBus` historically). |
| `NotificationService` | Player notifications and alerts. Use `notify()` not `send_to_player()`. |
| **Game state** | |
| `GameManager` | Overall game state, player management |
| `GameLog` | Centralized logger. Use `GameLog.info()` / `GameLog.warn()` / `GameLog.error()`. |
| `GameConfig` | Game-wide configuration access |
| `PlayerConfig` | Per-player config (loaded from disk) |
| **Entities & spawning** | |
| `EntityService` | Track all entities (players, enemies, NPCs) |
| `SpawnService` | Enemy/NPC spawning with metadata |
| `ZoneManager` | Zone transitions and state |
| **Networking** | |
| `NetworkManager` | Authoritative server transport, peer management |
| `PlayerManager` | Connected player state, peer ↔ player_id mapping |
| `InputManager` | Client-side input handling |
| `InteractionLayer` | Range-based interaction resolver |
| **Combat & targeting** | |
| `TargetingManager` | Unified targeting system |
| `CombatSystem` | Combat loop, ability resolution |
| `CombatMath` | Damage/effect calculations (NOT an autoload; a static utility class) |
| `AuraComponent` | (component) Buffs/debuffs |
| `AggroComponent` | (component) Threat/aggro management |
| **Player systems** | |
| `InventoryService` | Player inventory management |
| `TradeService` | Item trading |
| `PartyService` | Party/raid management |
| `GuildService` | Guild management |
| `LootService` | Loot distribution |
| `RespawnService` | Player respawn logic |
| `DeathFeatures` | Death screen, corpse, recovery options |
| `FactionManager` | Faction relationships and PvP modes |
| `TerritoryService` | Zone-group ownership, claims, war contests (`data/territories/`) |
| **Account & login** | |
| `AccountService` | Account creation, password reset |
| `LoginService` | Login + character selection |
| `FriendsService` | Friends list, requests, block/ignore |
| `SameAccountTransferService` | Cross-character transfer within one account |
| **World content** | |
| `DataService` | Static data loader (`.tres` files) |
| `WorldService` | World state, instances, save/load |
| `ShardManager` | Multi-shard routing |
| `ServerManager` | Per-server lifecycle |
| `DialogService` | NPC dialog trees |
| `QuestService` | Quest state and progress |
| `ActsService` | Concord Chronicle (acts/chapters on door_opened) + mystery ledger |
| `AudioService` | Round-robin WAV playback (play/play_world/play_ui); generated assets in `game/audio/` |
| `AchievementService` | Achievement tracking and unlocks |
| `TitleService` | Player titles, prefix/suffix display |
| `WaypointService` | Waypoint discovery, fast travel |
| `FollowService` | Player /party follow mode |
| `BlacksmithService` | Item crafting/upgrading |
| `SkillAcademyService` | Skill learning, training |
| `StarterKitService` | New character starting equipment |
| `VaultService` | Account-wide shared storage |
| `RespawnUIManager` | UI for respawn flow |
| **Moderation & safety** | |
| `AutoResponseService` | Admin alerts and moderation |
| `SecurityService` | Anti-cheat and rate limiting |
| `AppFirewall` | Tool-call firewall, depth limits, recursion guards |
| `SecurityMonitor` | Security event aggregation |
| `CommunityGovernance` | Voting, moderator progression |
| `PermissionManager` | RBAC for admin commands |
| `PlayerReporter` | Player report handling |
| `AdminCommands` | Admin command dispatcher |
| **Infrastructure** | |
| `QoSService` | Latency and rate limiting (also has `class_name`; no `.new()`) |
| `IDRegistry` | Stable ID generation for content |
| `PlayerLockService` | Per-player mutex to prevent race conditions |
| `CooldownService` | Cooldown tracking |
| `SlotService` | Data-driven item slots, no legacy fallbacks |
| **System** | |
| `RegisterTypes` | Type registry initialization (autoload before all services) |
| `DebugOverlay` | Debug HUD (autoload; F-key toggled) |
| `ScreenshotService` | Screenshot capture and storage |
| `WebhookManager` | Outbound webhook dispatch |
| `AntiCheatService` | Server-side anti-cheat detection |

> **Naming caveat:** `EventBus` may appear in comments or older
> code, but the autoload is `EventHub`. If you see `EventBus.X`,
> check whether it's a pre-rename reference (replace with
> `EventHub.X`) or the `class_name SpawnMetadata` (which is a
> bare global defined in `game/core/events/spawn_metadata.gd`).

### Components (Attached to Entities)

| Component | Purpose |
|-----------|---------|
| `HealthComponent` | Health, death, respawn |
| `CombatComponent` | Combat state, skills, damage |
| `AuraComponent` | Buffs/debuffs |
| `AggroComponent` | Threat/aggro management |
| `InventoryComponent` | Item storage and equipment |

### UI Components

| Component | Purpose |
|-----------|---------|
| `UIStyles` | Common styling, colors, fonts |
| `UIPanel` | Base panel class with overlay |
| `ActionMenu` | Context menus (mouse/touch) |
| `TooltipManager` | Unified tooltip system |
| `MenuManager` | HUD management |
| `InventoryUI` | Player inventory grid |
| `BuffBar` | Buff/debuff display |
| `GuildUI` | Guild management |
| `PartyUI` | Party management |
| `TradeUI` | Item trading interface |

---

## Event Patterns

**Unified entity events carry `SpawnMetadata`:**
```gdscript
# Signal signature:
entity_spawned.emit(entity: Entity, metadata: SpawnMetadata)

# Handler must match:
func _on_entity_spawned(entity: Entity, metadata: SpawnMetadata) -> void:
    pass
```

> **WARNING:** Mismatched signal handlers cause runtime errors. Always verify signatures.

---

## Common Operations

### Creating Spawn Metadata
```gdscript
var metadata := SpawnMetadata.world_boss("Dragon", "zone_1", position, 50)
```

### Accessing Enums
```gdscript
# SpawnMetadata types
var type := SpawnMetadata.SpawnType.BOSS
var priority := SpawnMetadata.NotificationPriority.CRITICAL

# Entity types
if target.entity_type == Entity.EntityType.PLAYER:
    pass

# Notification types
NotifKind.WARNING
NotifKind.ALERT
```

### Sending Notifications

Use the **typed-Kind pipeline** (`NotificationService.notify()`) for
all service-level toasts. The frame handles dedupe, type-mapping, and
priority automatically based on the kind.

```gdscript
const NotifKind = preload("res://core/notifications/notification_kind.gd").NotifKind

# To a specific player
NotificationService.notify(
    NotifKind.ITEM_ADDED,
    "Picked up Sword of Truth",
    "InventoryService",                       # source_service label
    "inv_add:%s:%s" % [player_id, item_id], # dedupe key (5s window)
    {"item_id": item_id, "rarity": "epic"},
    player_id                                 # recipient
)

# Server-wide / admin scope (recipient = "")
NotificationService.notify(
    NotifKind.ADMIN_ALERT,
    "RecursionGuard exceeded depth 16",
    "AppFirewall",
    "fw:%s" % message.hash(),
    {"context": "agent_tool_call", "depth": 16}
)
```

> **Don't** call `NotificationService.send_to_player()` directly for
> new code — that's the legacy path. Use `notify()` instead.

### Notification → Toast Pipeline
Every service-level event ends up in a toast panel in `HudLayer`:

```
Service → NotificationService.notify() → NotificationDispatcher → TooltipManager.show_toast()
```

When adding a new service:
- For **in-game state changes** (death, level-up, item equipped): emit a typed signal
- For **infrastructure events** (throttled, restricted, banned): call `notify()` so the player sees a toast

```gdscript
# GOOD (infrastructure): player must see the toast
NotificationService.notify(NotifKind.RATE_LIMITED, "You're casting too fast", "QoSService", ...)

# GOOD (in-game state): emit a signal
signal item_equipped(player_id: String, item_id: String)
item_equipped.emit(player_id, item_id)
```

### Range-Based Entity Queries
```gdscript
var nearby := EntityService.get_entities_in_radius(
    player.global_position,
    20.0,  # range
    Entity.EntityType.PLAYER
)
```

---

## File Organization

```
.
├── game/                          # the Godot 4.7.2 project
│   ├── adapters/                  # Storage adapter layer (Postgres, Redis, memory)
│   │   ├── persistence/           # PersistenceStore interface + impls
│   │   ├── cache/                 # CacheStore interface + impls
│   │   ├── memory_layer/          # In-memory state store
│   │   ├── registry.gd            # AdapterRegistry autoload
│   │   ├── backend_factory.gd     # BackendFactory autoload
│   │   └── README.md              # Adapter layer spec summary
│   ├── core/
│   │   ├── admin/                 # Admin shell, permission, reports
│   │   ├── ai/                    # NPC AI (decision trees, behaviors)
│   │   ├── autoload/              # Global singletons (~20)
│   │   ├── combat/                # Combat system, ability resolution
│   │   ├── community/             # Voting, moderator progression
│   │   ├── components/            # Entity components (health, combat, etc.)
│   │   ├── entities/              # Base entity classes (Entity, NPCEntity, ...)
│   │   ├── events/                # Event hubs + metadata types
│   │   ├── frame/                 # Frame primitives (moved from labs/)
│   │   │   ├── math/              # NSC-9, icosahedral
│   │   │   ├── kv/                # LRU, state_tree, T3
│   │   │   ├── srv/               # RulesEngine, ScopeEngine, Markov, LOD, Axis
│   │   │   └── db/                # snapshot_store
│   │   ├── input/                 # Interaction layer, input maps
│   │   ├── notifications/         # NotificationService + NotifKind enum
│   │   ├── schemas/               # Data schemas (Resource subclasses)
│   │   ├── services/              # Game services (30+)
│   │   ├── targeting/             # Targeting system
│   │   ├── ui/                    # Core UI base classes
│   │   └── utils/                 # Generic utilities (id_registry, app_firewall, ...)
│   ├── entities/                  # Concrete entity types (enemy, character, ...)
│   ├── scenes/                    # .tscn scenes (world, NPCs)
│   ├── connectors/                # AI agent connectors (discord, webhook, ...)
│   ├── data/                      # canonical content: .tres, models, art, brand, textures, shaders
│   ├── ui/                        # User interface (panels, dialogs, HUD)
│   └── tests/
│       ├── adapters/              # Adapter layer tests (unit + integration)
│       └── *.gd                   # Smoke tests (one per major system)
│
├── labs/                          # Frame + design docs
│   ├── prd.md                     # Product requirements
│   ├── prd-db.md                  # Storage adapter spec (authoritative)
│   ├── TASKS.md                   # Session log + open tasks
│   ├── world-building*.md         # World/architecture docs
│
├── srv/                           # Deployment configs (docker, certs)
├── AGENTS.md                      # This file
└── README.md                      # Project overview
```

The Godot project root is `game/`. The `labs/` directory is outside
the project so it doesn't taint the stable build with experimental work.

`game/data/` is the canonical content root (gameplay `.tres`, models, art,
brand, textures, shaders). `game/assets/` and `game/models/` are retired; do
not recreate them. Models are `ModelData` records (`labs/prd-models.md`).

`game/adapters/` is the **only** directory that services should use
for persistence. See `labs/prd-db.md` for the full spec.

---

## Scene & World Naming Conventions (spatial layer)

Decided 2026-09-30 after the globe rename. The DATA layer names by
category prefix (`world_`, `zone_`); the SCENE layer names by
containment relation so orbit/nesting is readable from the filename.

| Thing | Pattern | Example |
|-------|---------|---------|
| Generic globe scene (radius from `synmergia/world/planet_radius` -- boots AS Synmergia at 20 km, the prototype at 100 m) | `globe_world.gd/.tscn` | the S3 spherical scene root |
| A world's moon globe | `globe_<world>.gd/.tscn` | `globe_moon.gd` (the pale stone, dev target) |
| Future orbiting/nested bodies | `globe_<world>` | `globe_underworld` when S15 gets its own scene (today it reuses the generic globe via `world_underworld.tres` radius) |
| Runtime node names | `Globe<Scope>`, PascalCase | `GlobeWorld`, `GlobeMoon` (globe_driver waits on these names) |
| Player controller on any globe | `globe_player.gd` (`class_name GlobeWorldPlayer`) | scope-generic on purpose; one controller, every globe |
| World declarations (data) | `world_<id>.tres` | `world_main.tres` (Synmergia), `world_moon.tres` (the pale stone), `world_underworld.tres` (The Deep Root) |

Rules:
- Scene filenames never contain category words in REVERSE order
  (`moon_globe` was the inconsistency; fixed to `globe_moon`).
- The generic globe scene is NOT named after any one world -- it is
  the shape, and `world_<id>.tres` declarations give it identity
  (radius, gravity, orbit, lore). One scene, every planet.
- Canon display names live ONLY in the .tres (`display_name`,
  `lore`); code comments may use them, code identifiers may not.
  Canon today: planet = Synmergia, moon = the pale stone,
  underworld = The Deep Root.
- When renaming a scene, grep `globe_driver.gd` node-name waits and
  the `game/tests/probe_*` paths BEFORE committing; the runtime node
  name changes with the file (`.tscn` root `name=`).

## ID Naming Conventions (data ids)

Decided 2026-09-25 after the data/npc + data/npcs consolidation.
One id per entity, filename equals the id for prefixed categories,
and NO dual-format compatibility shims in code (no trim_prefix
fallbacks, no display-name OR id candidate loops). Quest bridges and
consumers read exactly one form.

| Category | Id style | Example | File |
|----------|----------|---------|------|
| NPCs | `npc_` prefix | `npc_village_elder` | `npc_village_elder.tres` |
| Quests | `quest_` prefix | `quest_wolves_hunt` | `quest_wolves_hunt.tres` |
| Zones | `zone_` prefix | `zone_starter_plains` | `zone_starter_plains.tres` |
| Factions | `faction_` prefix | `faction_human` | `faction_human.tres` |
| Items | kind prefix | `wep_iron_sword`, `potion_soul_gem`, `res_iron_ore` | filename == id |
| Misc items (data/items) | `item_` prefix | `item_ancient_coin` | filename == id |
| Quest items | `item_quest_` prefix | `item_quest_sealed_writ` | filename == id, `is_quest_item = true` |
| Status effects | `buff_` prefix | `buff_barrier_field` | filename == id |
| Loot tables | `loot_` prefix | `loot_wolf` | filename == id |
| Hitbox profiles | `hitbox_` prefix | `hitbox_beast_medium` | filename == id |
| Sky Signs | `sign_` prefix | `sign_the_awakening` | filename == id |
| Chronicle Acts | `act_` prefix | `act_1_the_first_vault` | filename == id; chapters are plain dicts (the QuestData pattern); no faith language in copy (prd-psy sec 4) |
| Mysteries | `mystery_` prefix | `mystery_the_first_vault` | filename == id; answers are DERIVED (never stored) -- SKY_CODE re-derives SignService.get_ancient_code(answer_day), OBSERVATION_TALLY from the live sign catalog; reward titles must exist in data/titles |
| Daily sky quest | `quest_watch_the_sky` | `quest_watch_the_sky.tres` | RECORD_INSIGHT objective targets the literal `sky_insight`; reset keys off SignService.current_day_index() |
| Ancient doors | bare id on the node | `AncientDoor` (entities/ancient_door.gd) | no .tres (door state is SignService unlock history) |
| Furnishings | `furn_` prefix | `furn_fireplace_stone` | filename == id |
| Currencies | `currency_` prefix | `currency_gold` | filename == id |
| Mounts | `mount_` prefix | `mount_plains_runner` | filename == id |
| Vehicles | `veh_` prefix | `veh_haven_ferry` | filename == id |
| Accessories (items) | `acc_` prefix | `acc_ring_first_light` | filename == id |
| Enemies | bare id | `wolf` | `enemy_wolf.tres` (file keeps prefix) |
| Dialogues | bare id | `village_elder_greeting` | filename == id |
| Offerings | bare filename key | `village_quests` | `village_quests.tres` |
| Species / titles / achievements / world bosses / targets | bare id | `human`, `slayer`, `first_blood` | filename == id or schema prefix |

Quest data contracts (single-form, no fallbacks):
- TALK objectives target the NPCData id verbatim (`npc_village_elder`).
- EXPLORE objectives target the ZoneData id verbatim (`zone_starter_plains`).
- KILL objectives target the enemy display_name ("Wolf") -- combat
  bridge credits display_name.
- COLLECT objectives target the item display_name ("Moonpetal Flower").
- Quest items (Item.is_quest_item) carry a resolvable `quest_id` and
  never vendor; the lint enforces the ref.

`game/tests/test_data_naming_lint.gd` enforces the prefixed styles,
filename==id, and cross-file references (zone_id, quest chains,
giver/turn_in, offering quest_ids, dialogue npc_id, zone rosters).
Run it after adding or renaming any data ids.

## Data Schemas

### TargetSchema (`data/targets/`)
- `target_player.tres`, `target_enemy.tres`, `target_npc.tres`
- `target_loot.tres`, `target_dwelling.tres`, `target_gateway.tres`

### EnemyData
- `enemy_type`: NORMAL, ELITE, BOSS, WORLD_BOSS
- `level`, `health`, `attack_power`, `defense`

### HouseData (`data/houses/`)
Plot STRUCTURE tiers a player raises with `/buildhouse [tier]`. Three
tiers (`house_claim` / `house_cottage` / `house_hall`) matching the canon
sheet (`labs/prompts/gemini_housing.md` sec. 1). Fields: `tier`, `cost`,
`footprint`, `wall_height`, `door_width`, `roof_pitch`, `wall_color`,
`roof_color`, `features[]`. Loaded by `DataService.load_houses()` (pure
`_houses` registry, never merged into `_items`) and read by
`HousingService.build_house` via `get_house`. NOT hardcoded: a new tier
ships as a `.tres`. An unknown tier is refused; there is no no-data
fallback house.

### Item
- `soulbound`, `bind_on_pickup`, `bind_on_equip`
- `unique`, `stack_size`, `rarity`

### GM Classes
Three admin-only classes hidden from normal character selection:
- `gm_akkan`, `gm_human`, `gm_synthetic`
- All have `role = 0` (Role.GM)

GM visibility: `[GM]` prefix in chat, gold name color, "GAME MASTER" badge in tooltip (no emoji; see the no-UTF-8 rule).

### Skill scope bands (`ScopeBand`)
A skill's reach is folded from the authored ladder in
`data/balance/scope_bands.tres` (schema: `core/schemas/scope_band_data.gd`),
keyed by upgrade level, one six-row table per verb. `ScopeBand` is the reader,
not the owner: it stays static/autoload-free (script-mode probes preload it),
and `DataService.load_balance()` pushes the validated record into it with
`ScopeBand.install()`. A missing or malformed record refuses WHOLE and leaves
`ScopeBand.DEFAULT_BAND` -- single target, no sweep -- so a data mistake costs
reach, never grants it. A designer changes reach by editing the `.tres`; adding
a VERB is the only thing that touches code. Opt in per verb:
- `scope_bands = true` -- the HEAL verb. Also gates the banded CONTROL fan-out
  (an AoE stun/slow/taunt hits every hostile in reach once a landed hit lands).
- `guard_band = true` -- the GUARD verb (shields/armor). Runs at cast, fans to
  allies from the epic band up. Separate from `scope_bands` so a self
  damage-buff is never fanned to the party.
- `rally_band = true` -- the RALLY verb (the DD's Charge: damage / cooldown /
  mana-regen buffs). Runs at cast like a guard, fans to the party from the epic
  band up, and its band's `duration_mult` lengthens the buffs (DD's reach verb).
  A rally also sunders the enemy ring with its `debuff` payload, in one cast.
- `blast_band = true` -- the BLAST verb (the mage's nuke: a `damage` skill). The
  fan-out is the CombatSystem HITBOX SWEEP (`create_hitbox` reads the band's
  `max_targets` into `HitboxData.max_hits`), not a per-verb helper: single-target
  through rare, a hostile ring from epic (cap 4), uncapped from legendary up. A
  skill that authors its own `aoe_radius` (Fireball, Frost Nova) is already a ring
  and is never capped down by the band. Only a skill that deals direct `damage`
  bands, so a ward/DoT authored with the flag set stays single-target.
The tank's identity is control/guard, so its control skills carry
`scope_bands` and its party-shield auras carry `guard_band`; the mage's identity
is the blast, so its damage skills carry `blast_band`. The DD's rally and
the Bender's amplify are class-agnostic verbs of the Concord (like
`general_shield` for the guard), so they are authored under `data/skills/general/`
and every class carries them (`general_rally`, `general_amplify`).

### Support-lane reach stats (`StatId`)
Two stat keys carry the support lanes' verbs, read off the caster's stat block
at cast and clamped by `StatId`:
- `effect_duration_mult` -- DD LENGTHENS. A delta on 1.0 (`0.25` = +25%) that
  scales every authored entry duration and the skill's own CC/shield duration.
- `effect_power_mult` -- Bender AMPLIFIES. A delta on 1.0 that scales outgoing
  heal and shield magnitudes and buff stat magnitudes.
- `cooldown_reduction` -- a flat fraction (`0.25` = 25% faster) applied at the
  one cooldown set point in `Skill.execute` (`remaining_cooldown = cooldown *
  (1 - cdr)`), clamped to `MAX_COOLDOWN_REDUCTION` so it never reaches zero.
A buff can grant any of these: author them in a `StatusEffectData`'s
`stat_multipliers` (`effect_duration_mult`, `effect_power_mult`,
`cooldown_reduction`), and `StatusEffectFactory` maps them onto the runtime stat
block. The authored key IS the `StatId` key, so the data vocabulary and the stat
vocabulary are one.

### The starter law
A class's FIRST `starting_skills` entry carries the family identity verb,
read off the class `role`: TANK=control, BENDER=teleport, HEALER=heal,
DD/MAGE/ROGUE=damage. The role -> verb map is
`CharacterClass.IDENTITY_VERB_BY_ROLE` (with `identity_verb(role)` as the
accessor) -- the SCHEMA owns the mapping, and `test_data_naming_lint.gd` loads
it and asserts every class's first starter carries its role's verb. Enforced by
`test_data_naming_lint.gd`; a new class cannot ship a starter that ignores its
lane. Do NOT re-inline the map in a consumer -- read the const.

---

## Labs Conventions

The `/labs/` directory is for experimental primitives that could
extract to the multi-iso frame. Different rules apply:

| Rule | Game (`game/`) | Frame (`labs/`) |
|------|-----------------|-----------------|
| Autoload | Yes (mind the rules) | No |
| `class_name` | Only when needed (see below) | No |
| GameManager dep | Allowed (singleton access) | No |
| Adapter layer | Yes (Postgres, Redis, memory) | No (pure functions) |
| Tests | Co-located in `game/tests/adapters/`, smoke tests in `game/tests/` | Co-located (`foo.gd` + `test_foo.gd`) |

> **`class_name` in `game/`:** add it ONLY when you need
> `X.new()`, type-annotation, or `is X` checks. Do not add it
> to autoloads (the autoload name is already a global
> identifier). Do not add it to scripts that are only ever
> used by `preload`. See [Autoloads and class_name](#autoloads-and-class_name)
> for the full rules.

### Frame Primitive Rules
1. Each primitive is its own `.gd` file
2. Tests are co-located: `nsc9.gd` + `test_nsc9.gd`
3. No autoload, no `class_name`, no GameManager dependency
4. New code goes here first. The game consumes from here.

### Frame Contents
| Subdirectory | Contains | Examples |
|--------------|----------|----------|
| `game/core/frame/math/` | Pure functions. No state. | NSC-9 encoding, icosahedral projection |
| `game/core/frame/geometry/` | Pure functions for spatial addressing | NSC-9 encoding, spatial fragmenter, bridge |
| `game/core/frame/kv/` | In-memory data structures | LRU cache, content-hash, state tree |
| `game/core/frame/srv/` | Service logic | RulesEngine, ScopeEngine, Markov, LOD, Axis |
| `game/core/frame/db/` | Database integration | snapshot_store, migrations |

See [`labs/README.md`](./labs/README.md) for the full conventions.

---

## Security: BBCode XSS

All `RichTextLabel` nodes have `bbcode_enabled = true`. User-supplied
strings embedded in BBCode format strings are a potential injection vector.

**Pattern to avoid:**
```gdscript
"[color=%s]%s[/color]" % [color, user_string]   # DANGEROUS
```

**The fix:** Replace `[` and `]` with full-width equivalents:
```gdscript
static func _esc(text: String) -> String:
    return text.replace("[", "［").replace("]", "］")
```

**Files with this pattern:**
- `core/services/chat_service.gd`
- `ui/components/combat_log.gd`
- `ui/components/chat_ui.gd`
- `ui/components/dialog_ui.gd`
- `ui/admin/admin_dashboard.gd`
- `core/admin/player_shell.gd`
- `core/autoload/logger.gd`
- `core/services/qos_service.gd`
- `core/services/security_service.gd`

When adding new `RichTextLabel` BBCode with user input, always pass it through `_esc()` first.

---

## Important Patterns

### Null Checks for Services
Always check if a service exists before using:
```gdscript
if NotificationService:
    NotificationService.send_to_player(player_id, message)
```

### Instance Validation
Always validate entities before use:
```gdscript
if is_instance_valid(entity) and entity.entity_id != sender_id:
    # safe to use
```

### Defensive Helper Pattern
When a helper bridges two services, prefer try-known-methods fallback:
```gdscript
func _get_peer_for_player(player_id: String) -> int:
    if PlayerManager == null:
        return -1
    for method_name in ["get_player_info", "get_player", "find_player"]:
        if PlayerManager.has_method(method_name):
            var result = PlayerManager.call(method_name, player_id)
            if result is Dictionary:
                var info: Dictionary = result
                var peer_id = info.get("peer_id", -1)
                if peer_id is int and peer_id > 0:
                    return peer_id
    return -1
```

### Godot GDScript Rules
- **`extends` must precede `class_name`** when both are present
- **Mixed indentation is fatal:** Once a file uses tabs, every subsequent line must use tabs
- **Inner class methods cannot call outer class methods** without qualification
- **`extends Control` for scene-instantiated UIs:** Use `extends Control` + manual stubs for UIPanel methods

### NPC Scene Pattern
NPC entities use `scene_path` in NPCData to specify their `.tscn`:
```gdscript
# NPCData schema
@export var scene_path: String = ""  # Path to NPC .tscn scene

# SpawnService loads the scene and configures it:
if npc_data.scene_path:
    var packed := load(npc_data.scene_path) as PackedScene
    var entity := packed.instantiate() as NPCEntity
```

### Player Spawn Signal
Use `GameManager.player_entered_world` to trigger services when a player enters:
```gdscript
# Connect in your service:
GameManager.player_entered_world.connect(_on_player_entered)

func _on_player_entered(player_id: String, character_data) -> void:
    # Give starter items, initialize player state, etc.
```

---

## Testing

Smoke tests live in `game/tests/`. Run with Godot headless:

```bash
cd game
godot --headless --path . --script res://tests/test_notification_toast.gd
godot --headless --path . --script res://tests/test_hud_integration.gd
godot --headless --path . --script res://tests/test_login_flow.gd
godot --headless --path . --script res://tests/test_auto_response_signals.gd
```

Or run the committed regression set (default: data-naming lint,
movement profiles, anticheat limits, blacksmith + wolf 3D probes;
`--all` = every `test_*.gd`). This is the ONE parallel runner -- boots
overlap `-j N`/`JOBS` at a time (default 4, capped at 2x cores and a RAM
budget), with timing-sensitive movement/terrain probes run ALONE (JOBS=1)
first so CPU contention cannot fake a result:

```bash
sh ./scripts/godot_test_runner.sh              # default set, parallel
sh ./scripts/godot_test_runner.sh --all        # every test_*.gd
JOBS=1 sh ./scripts/godot_test_runner.sh       # fully serial
sh ./scripts/godot_test_runner.sh test_foo     # one named test
```

Or run all tests via Docker (see [DEPLOY.md](./DEPLOY.md)):

```bash
docker run --rm -e START_MODE=test synmergia
```

| Test | Coverage |
|------|----------|
| `test_notification_frame.gd` | NotificationService frame (context, kind, dedupe) |
| `test_notification_toast.gd` | NotificationService → TooltipManager.show_toast() end-to-end |
| `test_hud_integration.gd` | HudIntegrator handlers, NotificationService → CombatLog |
| `test_login_flow.gd` | Account + login + character flow |
| `test_auto_response_signals.gd` | AutoResponseService signals and ActionType enum |
| `test_islands.gd` | Core island logic (island_poc.gd) |
| `test_e2e_flow.gd` | End-to-end account flow |
| `test_notif_migration_*.gd` | Notification migration tests |
| `test_acts_service.gd` | ActsService: door_opened consumer, gate/fill/fence logic, voice-law check, almanac watch button, Chronicle panel, DictStore round-trip (int keys normalized on load -- JSON stringifies them) |
| `test_mysteries.gd` | Chapter-gated mysteries: data shape, gate-before-answer ordering, derived sky-code + tally answers, per-player solved ledger + reboot round-trip, TitleService reward |
| `test_audio_service.gd` | AudioService: WAVs load, pool built, unknown names rejected, round-robin advances (structural only -- headless has no audio device) |
| `test_daily_quest.gd` | quest_watch_the_sky: RECORD_INSIGHT credit per player, turn-in, REWARDED-daily reset at the sky day boundary, full re-earn loop |
| `test_blessed_mark.gd` | Blessed-class motif: sigil truth (earn-gated), GM-gold distinctness, mote-ring visuals, transition toast, title composition order |

> **Note:** `--script` mode does not pre-load autoloads. Resolve them via
> `root.get_node_or_null("NotificationService")` rather than the bare identifier.

### Test structure

Tests live in two places:

- **`game/tests/`** — smoke tests for one system each
  (login flow, notification dispatch, etc.). These run the full
  game boot and exercise real autoloads.
- **`game/tests/adapters/`** — unit and integration tests for
  the storage adapter layer. Do not require the full game boot;
  instantiate `AdapterRegistry` and backends directly.

A typical test file uses the `SceneTree` pattern:

```gdscript
extends SceneTree

func _init() -> void:
    var ok := true
    if not _test_basic_crud():
        push_error("FAIL: basic_crud")
        ok = false
    quit(0 if ok else 1)

func _test_basic_crud() -> bool:
    var store := MemoryPersistenceStore.new()
    # ... actual test ...
    return true
```

Run with `godot --headless --path . --script res://tests/test_foo.gd`.
Exit code 0 = pass, 1 = fail.

For adapter tests, use the same pattern but reference backends
through the registry:

```gdscript
extends SceneTree

func _init() -> void:
    AdapterRegistry.register("default", MemoryPersistenceStore.new())
    var store: PersistenceStore = AdapterRegistry.get("default")
    # ... exercise store ...
    quit(0)
```

When adding a new adapter backend (e.g., a new database), add a
test in `game/tests/adapters/` that:
1. Constructs the backend
2. Runs CRUD against `MemoryPersistenceStore` (the reference)
3. Verifies the new backend returns the same results

Do not test against the live database in unit tests; spin up a
test container or use the memory backend as the oracle.

### Adapter layer overview

Services should NEVER touch Postgres, Redis, or any storage
backend directly. They go through `AdapterRegistry`:

```gdscript
# In a service:
var store: PersistenceStore = AdapterRegistry.get("accounts")
await store.put(player_id, account_data)
var data = await store.get(player_id)
```

The registry returns a `PersistenceStore` (memory, Postgres, or
any other impl) based on boot configuration. See
`labs/prd-db.md` §3-5 for the full spec.

---

## Key Godot Rules

1. **Entity autoload is REQUIRED:** `Entity` must be in the
   `[autoload]` section BEFORE `RegisterTypes`. The parser needs
   `Entity` to be a known type when RegisterTypes walks the type
   tree. (Same logic for `AdapterRegistry` and `BackendFactory`:
   they must come before any service that uses them in `_ready`.)

2. **`load()` vs `preload()` vs `class_name.new()`:** pick by use
   case, not by habit.

   ```gdscript
   # Use class_name + .new() when the class is registered globally
   # (preferred for non-autoload, frequently-instantiated types):
   class_name SkillBook          # in res://core/schemas/skill_book.gd
   var book := SkillBook.new()   # works at parse time

   # Use load() + .new() when you do NOT want class_name globally
   # registered (e.g., to avoid an autoload/class_name collision,
   # or to load lazily at runtime):
   var script := load("res://core/schemas/skill_book.gd")
   var book = script.new()

   # Use preload() + .new() only when the file is constant
   # (resource path hard-coded) AND has class_name. Otherwise
   # use load(). Mixing these causes "Identifier X not declared"
   # parse errors.
   ```

3. **`extends` must precede `class_name`** in any file that has
   both. The parser reads them in order; if `class_name` comes
   first, the parse fails.

4. **Tabs only, in GDScript files.** Once a line uses a tab, every
   line in that scope must use a tab. `.editorconfig` is supposed
   to enforce this, but copy-paste from the web and shell heredocs
   frequently introduce spaces. When in doubt, run
   `cat -A file.gd | head -20` — tabs render as `^I`, spaces as ` `.

---

## GDScript 4 Gotchas

Common mistakes agents make with GDScript 4.7.2:

```gdscript
# Scene instantiation — use instantiate(), NOT .instance()
var instance := preload("res://scene.tscn").instantiate()  # Godot 4
var instance := preload("res://scene.tscn").instance()     # Godot 3, breaks in 4

# Script instantiation — load() vs preload() vs class_name
# See "Key Godot Rules" #2 above for the full decision tree.
var book := SkillBook.new()                              # class_name registered
var book := load("res://schemas/SkillBook.gd").new()     # runtime, no class_name

# Node removal — use queue_free(), NOT free()
instance.queue_free()  # safe, deferred
instance.free()        # can break children cleanup

# Null checks — always validate with is_instance_valid()
if node != null and is_instance_valid(node):  # safe
if node != null:                              # can hold stale references

# String formatting — both work in 4.7.2; pick one and be consistent
var msg := f"Hello {name}"   # f-string (Godot 4+, recommended for new code)
var msg := "Hello %s" % name # old style, still works
var msg := "Hello {0}".format([name])  # also works, rarely used

# Reserved keywords — `class_name`, `signal`, `func`, etc. cannot
# be variable names. Use `char_class_name`, `signal_name`, etc.
var class_name := "warrior"   # PARSE ERROR
var char_class_name := "warrior"  # OK
```

### New 4.7.2 strictness (the things that broke during the parse-error cascade)

- `Resource.get(key, default)` default arg was removed. Use
  `if resource.has(key): resource.get(key)` or
  `resource.get(key, null)` then null-check.
- Type inference on ternary requires explicit type. Use
  `var x: T = a if cond else b` not `var x := a if cond else b`.
- `class_name`, `signal`, `func`, `var`, `const` are reserved
  variable names. Rename to `char_class_name` etc.
- `assert(cond, "msg")` in release builds compiles to no-op; use
  for invariants only. For runtime checks that must run in
  release, use explicit `if not cond: return` or push to a logger.
- `await get_tree().process_frame` in `_ready()` is a valid
  way to defer past the autoload order; cheaper than
  `call_deferred` for one-shot deferred work.
- **Don't grep the horcrux.** `horcrux/*.svg` stones are one ~800 KB
  line of base64 ciphertext; a ripgrep-style match echoes the whole
  wall and starves the search result budget. They are listed in the
  repo-root `.ignore` (which search tools honor and git does not --
  the stone stays tracked and committed). If you must inspect the
  stone, use `vant horcrux inspect horcrux/<file>.svg` or read the
  README, never text search.

## Session hygiene (the 2026-10-13 disk-full incident — read this)

### Push to GitHub early and often

One working-tree-only incident cost a full day of terrain law work:
the file existed ONLY in the sandbox when the disk filled, and
`git checkout HEAD` restored a much older era. The law now:
- If it has been **a couple of hours** since the last push, push.
- After any sizeable law/battery step goes green, **commit and push
  immediately** — don't batch three turns' work into one uncommitted
  wedge. The sandbox provides `GITHUB_TOKEN`; nothing manual is needed
  and running `git push` normally is the whole job. (Do NOT use
  `--no-verify` to get past a hook — if a hook fails, fix the cause;
  see the Git LFS note below.)
- **The repo is public (since 2026-11-14).** Actions minutes are free, so
  the old "staging saves the bill" rationale is gone; the staging-first flow
  stays because staging is the integration/review branch, and `main` is
  promoted from it.

  ### staging mirrors main automatically (learned 2026-11-27)

  - **`.github/workflows/staging-ff-sync.yml` fast-forwards staging to main**
    on every push to main, so a promotion no longer leaves staging one behind.
    Ported from tresridge, where the lane already did this; synmergia did not
    have it and staging had to be pushed by hand after each promote PR.
  - **A failed sync job is information, not noise.** The push is ff-only by
    refspec (`origin/main:refs/heads/staging`), so the job fails exactly when
    staging holds a commit main lacks. That is a real divergence - do not
    force-push it away; find the commit that landed on staging and promote or
    revert it.
  - **A promote PR's head IS staging**, so `gh pr merge --delete-branch`
    deletes the permanent branch. The workflow's `delete` trigger restores it
    at main, but the flag should still be omitted. Only a repo ruleset can
    actually prevent the delete.
  - **The lane needs the file on `main` to exist at all** - GitHub registers
    workflows from the default branch only. It does not appear in
    `gh workflow list` until it is promoted, which is why it must ride a
    promote PR rather than sit on staging.

### Bound the logs

Probe/test stdout goes to /tmp and is regenerable — but it must
never be allowed to pile up:
- The test runner caps any single log file at 256 MB (`ulimit -f`):
  a runaway logger dies with SIGXFSZ (the test fails visibly, the
  disk survives) instead of eating the workspace.
- The runner sweeps `syn_*` logs older than a day at startup.
- Probes log per-CHECK, never per-tick/per-frame. A frame-loop
  print inside a headless probe is a disk bomb.
- Before any multi-hundred-KB file REPLACEMENT, check `df -h`. A
  failed str_replace mid-write once truncated the source file the
  check-out later had to restore.
- **The CONVERSATION is the biggest log, and nothing here bounds it.**
  Every load writes a `full_state` snapshot of the whole agent config
  (~11.6 MB once this repo's skills are in it), so one 33-day thread
  reached 2.19 GB -- 86% of it those snapshots, written 324 times. That
  thread died over and over with "sandbox no longer available" and no
  error inside its own log, because the death is orchestrator-side. Keep
  a conversation per round and let this file carry the state.
- **`file_editor` echoes the WHOLE file back after every edit.** Editing
  a 1.8 MB board costs 1.8 MB of conversation per edit; 129 such edits
  put 52.5 MB into one thread. Append with a heredoc (`cat >>`) and keep
  `labs/TASKS.md` small -- the bulk belongs in `TASKS_ARCHIVE.md`.

### No Git LFS — and why (read before adding `.gitattributes`)

This repo does **not** use Git LFS, and must not. An early commit
(805317cd, 2026-09-16) added an LFS pattern for the Godot engine binary,
but that binary is gitignored under `tools/` and was never committed — no
LFS object ever existed. The pattern was inert but not harmless:
`git lfs install` writes pre-push/post-commit/post-checkout/post-merge
hooks that `exit 2` whenever `git-lfs` is absent from PATH. The agent
server runs with `PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:
/sbin:/bin` (no `~/.local/bin`), so those hooks made `git worktree add`
return non-zero — which is exactly how agent/subagent lanes get their
checkout, so subagent spawning failed outright. The vestige was removed
in `3b37efec` and `scripts/setup-dev.sh` now strips any git-lfs-written
hook on setup. If a tool ever asks for LFS, do NOT re-add it here: the
engine binary is provisioned by `scripts/setup-dev.sh`, not by LFS.


### Canon + surface facts learned in the Part C lore round (2026-11-13)

- **The Bloom woods are "Gloamwood"** (owner call 2026-11-13). Ids always
  read `gloam` (`enemy_gloamwood_stalker`, `quest_gloamwood_ledger`,
  `loot_gloam_*`, `res_gloam_spore`, `elixir_gloamward`); the DISPLAY strings
  had drifted to "Gloomwood". `test_data_naming_lint.gd` now has a gate that
  fails if `Gloomwood` reappears anywhere in `game/data` (recursive).
- **`game/data/signs/*.tres` is the SKY SIGN surface**, not an inscription
  surface. Signs are constellation glyphs (`WAKE`/`SUNKEN`/`GROVE`) picked by
  `(day, window)`; `SignService.get_ancient_code` derives the daily vault code
  and the Watcher's Tally reads the same feed. Do NOT author "roadside sign"
  text into that directory — it corrupts the puzzle. A place-inscription prop
  would be a new feature, not a data edit.
- **A day's sky code is FOUR glyphs** (`sign_service.gd`
  `WINDOWS_PER_DAY = 4`), from three signs — so "speak the four words" in
  `mystery_the_first_vault` is consistent; "the three signs' order" is not.
- **Weather band vocab has two sources.** `weather.gd` STATES =
  clear/cloudy/rain/storm/aurora (the ambience/climate names). `CosmicEntropy.
  WEATHER_BANDS` = calm/…/active/…/tempest (the kp→spark band names that
  `WeatherEventService.on_spark_band` matches `band_names` against). Both are
  valid trigger vocab; don't "fix" a `"active"` band name to a climate word.
- **Hordes stir only from specific weather events**: `storm_wolves` (storm
  spark) and `bloom_cull` (the Bloom Stirs, `"active"` band, gloam-scoped).
  The aurora window stirs none.
- **`src/data/godot_data.json` is generated** by `npm run sync:data`
  (`scripts/sync_godot_data.ts`). Never hand-edit it; regenerate after any
  `.tres` change and commit the regen. `npm install` creates an untracked
  `package-lock.json` — do NOT commit it (not tracked on staging).
- **Opening a PR when `create_pr` fails**: the sandbox has a git credential
  helper at `~/.openhands/git-credential-helper`; `printf 'protocol=https\n
  host=github.com\n\n' | <helper> github get` returns `password=<token>`.
  Use that token with `Authorization: token <token>` against
  `POST /repos/dhaupin/synmergia/pulls`. (`$GITHUB_TOKEN` may be empty in the
  shell even when git push works.)
- **Local clone lives at `/workspace/project/synmergia`** (NOT `/tmp`, which
  the sandbox wipes). A `/tmp/synmergia` symlink points at it for
  compatibility. Godot 4.7.2 at `~/godot-bin/godot`; run tests with
  `GODOT_BIN=~/godot-bin/godot scripts/godot_test_runner.sh`.

### A screen reader cannot run here, so test its INPUT (learned 2026-11-30)

- **You cannot install or hear a screen reader in this sandbox.** No root
  (`apt-get` fails on the dpkg lock), no `DISPLAY`, no `Xvfb`, no `/dev/snd`.
  Orca would have nothing to draw into and nothing to speak out of, so an
  "installed screen reader" would be a claim with no evidence behind it.
- **What a screen reader consumes IS testable: the computed accessibility
  tree.** `scripts/web_probe/a11y_tree.mjs` (`npm run a11y:tree`) drives the
  Chromium already on PATH over the DevTools Protocol -- Node 22+ has `fetch`
  and `WebSocket`, so this needs no puppeteer, no playwright, no npm install --
  and asserts on `Accessibility.getFullAXTree`: every interactive node has a
  name, exactly one `h1`, no skipped heading levels, a `main` landmark, named
  dialogs, and a Tab walk that never drops focus to `<body>`.
- **The AX tree catches what HTML cannot.** A `<div onClick>` is a control in
  the source and a `generic` in the tree; an icon-only button is fine markup
  and nameless to AT; an `aria-labelledby` that points at a missing id is a
  silent empty name. `a11y_pass.mjs` parses what we ship; `a11y_tree.mjs` reads
  what the browser computed. Keep both.
- **`--self-test` is the canary, and it runs in CI.** It loads a `data:` page
  built to fail (two `h1`s, a skipped level, an unnamed icon button, a fake
  button) and asserts the gate REPORTS those failures. Same law as the
  tresridge pin: a gate that cannot fail proves nothing.
- **The live pass needs the deployed site**, so it stays a manual/local run
  like `a11y:pass`; only the self-test is offline and safe for CI.

### Wall-clock waits in tests are a race (learned 2026-11-20)

- **`test_a11y_service` failed on CI's `default-set` job (199 passed, 1
  failed) while passing locally 3/3.** The test was not wrong about the
  service -- the WAIT was wrong. `A11yService._process` accumulates
  `_debounce += delta` and fires at `>= 0.25` of ACCUMULATED process delta,
  but the test waited a fixed **2.5s of WALL time**. A loaded CI runner can
  burn a wall-clock second without the engine banking much delta at all, so
  the wait expires before the debounce does. Same class hit the R38
  disabled-signature legs and the wolf-damage leg (`create_timer(0.3)`).
- **The fix is to poll a predicate, not to raise the constant.** A new
  `_wait_until(cond, max_wall := 20.0)` polls every 0.05s and is bounded so a
  real regression fails instead of hanging. For a "state changed since X"
  leg, take the baseline AFTER the debounce settles (`_wait_until(n >= 1)`
  then a short settle) -- otherwise the flip is measured against a moving
  count. Side benefit: 6s instead of 12s, because it no longer sleeps out
  walls it does not need.
- **Prove a polled wait is non-vacuous.** Stub the thing being waited on
  (here `_debounce >= 0.25` -> `>= 99999.0`) and confirm the legs FAIL. All
  three did. A poll that cannot fail is worse than the fixed wall it
  replaced.
- **You cannot read the failing assertion from CI**: the runner writes
  `/tmp/syn_<test>.log` on the RUNNER and `godot-ci.yml` uploads no artifact,
  so the summary line (`FAIL <test>`) is all you get. Reproduce under load
  locally, or reason from the test's own waits.

### A merged a11y PR is not a verified behaviour (learned 2026-11-30)

- **The source read passed; the deployed page failed.** `a11y_tree` against the
  staging PREVIEW of the merged #157 said `11 passed, 2 failed`: the modal
  focused its `tabindex=-1` container (the probe refuses `a === d` on purpose),
  and "focus is never dropped" fired on the 22nd of 25 presses because the page
  has 21 stops and Tab had left for the browser chrome. Both were real; one was
  the component, one was the check.
- **Cloudflare Pages publishes a preview per branch**, so a merged-but-not-
  promoted change is testable live: `https://staging.synmergia.pages.dev/`, and
  `https://<branch-slug>.synmergia.pages.dev/` for a PR. The slug is the branch
  name truncated to 28 characters, so a long branch name 404s under its full
  spelling -- check the alias before concluding the deploy is broken.
- **Run the probe against the deployed page before calling an a11y lane done.**
  Typecheck and `--self-test` prove the tool; only the live walk proves the
  page.
- **`npm install` is blocked in this sandbox** (`EALLOWGIT` on the `gamestruct`
  git dependency), so there is no local `tsc`/vite build. `npx --yes
  esbuild@0.24.2 <file> --bundle --external:react --external:lucide-react ...`
  parses TSX and resolves the local import graph (it caught a default-vs-named
  export), and `npx --yes tsx scripts/sync_godot_data.ts` works because that
  script imports only `fs`/`path`. CI runs the real typecheck.

### The web agent door is a derived artifact (learned 2026-11-20)

- **`web/shared/gamestruct-embedded.js` is GENERATED from the INSTALLED
  package**, not from source: `scripts/build_embedded_bundle.mjs` reads
  `node_modules/gamestruct` and stamps the version into the header
  (`// Source: gamestruct@<v> lib/bindings/embedded.mjs`). So a pin bump is a
  THREE-part change -- `package.json` + `bun.lock` + the regenerated bundle.
  Bumping the pin without reinstalling leaves the old bundle and the
  `check:embedded` drift gate fails (it compares the bundle to the installed
  version, so it cannot be satisfied by hand-editing).
- **The Web Lockfile Guard job runs three things that must all pass**:
  `bun install --frozen-lockfile` (package.json and bun.lock must agree),
  `bun run check:embedded` (bundle matches the installed gamestruct), and
  `bun run test:web-agent` (the in-page transport). Reproduce all three
  locally before pushing -- the job only fires on paths that can drift the
  lockfile, so a stale bundle otherwise surfaces at the Cloudflare build.
- **`bun` may not be installed and there is no root in this sandbox.**
  `apt-get` fails on the dpkg lock and `bun.sh/install` needs `unzip`. What
  works: download `bun-linux-x64.zip` from the oven-sh/bun releases, extract
  the `bun-linux-x64/bun` member with Python's `zipfile` (the archive has no
  `bin/` prefix), `chmod +x`, and put it in `~/.bun/bin`. `bun install`
  rewrites `bun.lock` -- commit it with the pin, never alone.

### `web/game.pck` is not in git, and the upload order is the invariant (2026-11-30)

- **Only `web/game.pck.hash` is tracked** (65 bytes). The pack is served from
  R2 by `functions/game/game.pck.js` (`R2_GAME_WASM` binding); committing it
  back added ~9 MB of history per content push. Do NOT re-add it to git or
  "restore" the commit-back step -- `DEPLOY_WEB.md` explains why.
- **CI uploads to R2 BEFORE it commits the hash**, and that order is
  load-bearing: the client appends `?v=<sha256>` and the cache law marks that
  URL immutable for a year, so a hash published before its object pins the OLD
  pack to the NEW url permanently. `web-ci.yml` fails loudly on `main` when
  `CLOUDFLARE_API_TOKEN` is missing rather than skipping the upload.
- **A local build still writes `web/game.pck`** (`scripts/pack_web.sh`,
  `scripts/export_clients.sh --web-only`); it is gitignored, which is why
  `npm run build` previews work without a bucket but a fresh clone has no pack.

### Flake + five-rung rarity parity (learned 2026-11-14)

- **`test_globe_input_parity` was flaky by design, not by timing.** Its
  attack leg can KILL the spawned dummy, and the later Tab leg asserted that
  `target_next` re-acquires a target -- but a dead enemy is not targetable and
  the `enemies` group is empty, so the leg passed only when the camera raycast
  happened to hit an unrelated registered prop (an NPC/ankh in view). Fix: the
  Tab leg spawns its OWN live dummy (high HP so the prior leg's still-live
  attack hitbox cannot one-shot it). A test that "passes on a lucky ray" is the
  flake -- instrument the failing assertion's world state before assuming
  timing.
- **`RARITY_COLORS` is `GameTier.COLORS`, keyed `legendary` -- NOT
  `rarity_legendary`.** `combat_log.gd` read `...RARITY_COLORS.rarity_legendary`
  / `...COLORS.rarity_legendary`; the throw aborted `_build_ui` mid-way, leaving
  `_rich_label` null and every later entry erroring `clear on a null value`. A
  UI script error that surfaces as "clear on a null value" usually means an
  earlier line in the same `_build_ui` threw.
- **The five-rung scale is game-wide: common/rare/epic/legendary/mythic**
  (`GameTier.NAMES`; `uncommon` retired). `ScopeBand` band tables are keyed by
  upgrade LEVEL (0 = base, 1..5 = the five rungs), so they are already
  canonical. Watch the WEB side: `src/lib/codex.ts` `RARITY` and
  `src/types.ts` `ItemRarity` still listed six rungs (with `Uncommon`), so
  `rarityLabel(i)` -- which indexes the game's int -- shifted every item/title
  label by one (epic -> "Rare"). Any "mirror the GDScript enums, by index" map
  on the web side must be re-checked whenever a game enum changes size.

### The five-rung ladder: one source, and a guard that keeps it that way (learned 2026-10-28)

- **A re-inlined rung ladder is the recurring parity bug.** `GameTier` is the
  one scale (common/rare/epic/legendary/mythic), but consumers kept copying it.
  Two shipped defects in one sweep: `notification_service.notify_item_loot`
  stopped its `match rarity` at `legendary`, so a mythic drop got no prefix and
  only HIGH priority; `notification_toast.show_loot` carried its own rarity
  palette whose `legendary`/`mythic` colours disagreed with `GameTier.COLORS`,
  so a loot toast did not match the inventory border. Fix the re-inline by
  reading the canonical map (`GameTier.COLORS`, `GameTier.color(name)`), never
  by copying the literals.
- **`test_skill_tier_parity` now scans for the drift.** It walks every shipped
  `.gd` for a dict literal keyed by rung names and fails if the dict omits a
  rung or paints a colour that disagrees with `GameTier.COLORS` (0.02 epsilon).
  A positive control (a temp dict missing `mythic`) makes it fail as intended.
  It reports "0 scanned" when nothing re-inlines -- which is the goal, not a
  broken check.
- **`ui_styles.get_rarity_color`/`get_rarity_display_name` keep an `uncommon`
  shim on purpose.** Legacy saves can carry the retired spelling; the shim maps
  it onto `common`. Do NOT "clean up" those `"uncommon"` checks -- they are a
  migration door, not stale data.
- **The generated fleet packs drift silently.** `scripts/gen_fleet_packs.mjs`
  derives `packs/public/*/main.mjs` from the runner's `DEFAULT_SET`. The
  checked-in packs were stale (they named `test_world_chunks`, a test that no
  longer ships). When you touch `DEFAULT_SET`, run
  `node scripts/gen_fleet_packs.mjs`; it is idempotent. A pack naming a test the
  runner does not carry is the exact violation packstruct exists to refuse.
- **Register new tests in `DEFAULT_SET` or they are dead weight.** `test_attack_speed`
  and `test_crit_system` shipped but were not in the runner block, so CI never
  ran them. Add the name, then regenerate the packs.

### Enemy spawn: one stat seeder (learned 2026-10-28)

- **Crit was authored but did not reach the entity on 3 of 5 spawn paths.**
  Five pipelines each hand-copied the primaries; only `spawn_enemy_direct` and
  the horde producer also copied `crit_chance`/`crit_damage`. `spawn_boss`,
  `_create_enemy` (spawn points) and the globe wildlife spawner dropped the
  crit identity, so all five crit-authoring bosses spawned with their authored
  `crit_chance = 0.20` discarded and fell back to agility-only crit (the Void
  Lord rolled 0.17 instead of 0.28). The crit *system* was fine; the *copy* was
  not.
- **`EnemyData.apply_stats_to(entity, level_override)` is THE one stat-copy
  path.** It seeds the primaries (+ optional level scaling) AND the crit
  identity. Every spawn pipeline routes through it, so a path cannot "forget" a
  field -- there is only one path. When you add a spawn route, call this; do NOT
  hand-copy `stats[...]` from a template.
- **Scaling differs by path, and the helper preserves it.** `level_override > 0`
  scales the primaries via `get_scaled_stat` (the horde path's behavior, and how
  level-raised direct spawns are meant to be tougher); otherwise raw primaries
  are copied (direct/boss/globe). `crit_chance`/`crit_damage` are a flat
  authored identity and are never level-scaled.
- **A test that checks the TEMPLATE is not a test that checks the SPAWN.**
  `test_crit_system` asserted `boss.get_stats_for_level()` authored crit -- which
  passed while the spawned entity got none. Assert on the spawned entity (or a
  live `spawn_boss` through `SpawnService`), not just the template. Negative
  control: deleting the seeder's crit lines must fail the test.

### Quest objective bridges + CI triggers (learned 2026-11-13)

- **Objective types and their bridges.** `quest_data.gd` `ObjectiveType`
  has 14 members; `quest_service.gd` bridges **8** of them (KILL, COLLECT,
  TALK, EXPLORE, RECORD_INSIGHT, SWIM, GLIDE, CRAFT). An authored objective
  type with no bridge is a **dead counter** the player can never advance.
  `game/tests/test_quest_bridge_coverage.gd` guards this: it parses the
  enum, scans `game/data/quests/*.tres` for authored `"type"` values, and
  requires data types is a subset of bridged types. It counts a "bridge"
  only as a QuestService reference to the enum member **before** the
  display-text switch (`match obj_type:`) -- the switch is presentation,
  so it cannot fake a bridge. Add a bridge by calling
  `update_quest_progress(player_id, ObjectiveType.X, target, amount)`
  from a signal handler; then add the type to the data.
  - Bridge targets are ONE id style, verbatim: TALK -> `npc_` id,
    EXPLORE -> `zone_` id, SWIM -> `ocean_` id, CRAFT -> `recipe_` id.
    No display-name fallback candidates.
  - Deferred connects (the signal owner is a LATER autoload than
    QuestService): insight (SignService), swim (OceanService), glide
    (ThermalService), craft (CraftingService). `has_signal` keeps each
    optional for old pack contexts.
- **The bridge tests must be in `DEFAULT_SET`.** `test_quest_lore_bridges`,
  `test_quest_explore_bridge`, `test_quest_swim_bridge`,
  `test_quest_glide_bridge` existed and passed for months but were NOT in
  the runner's DEFAULT_SET, so CI never ran them. When you add a test,
  register it in `scripts/godot_test_runner.sh` DEFAULT_SET or it is dead
  weight.
- **CI gates staging (updated 2026-11-14).** `godot-ci.yml` runs the
  `DEFAULT_SET` on PRs to `staging`/`main` and on staging pushes;
  `docs-ci.yml` checks relative Markdown links; `web-ci.yml` now includes
  `staging` in its triggers. The local runner is still the faster loop and
  the place to reproduce a red check, but a staging PR now has a real
  Godot + docs gate.
- **The default set is the gate.** It is green on current staging; a red
  default run is a regression, not a pre-existing floor. The full `--all`
  set still includes environment-only legs (agent driver, full boot, and
  web/UI probes); check the latest session notes before treating one as
  code drift.
- **Achievement triggers are the same dead-counter class.**
  `AchievementService.track/unlock_event` are keyed by a string
  `target_type` declared in `game/data/achievements/*.tres` and fed only
  by code. `game/tests/test_achievement_trigger_coverage.gd` asserts every
  authored `target_type` is fed by a real call site under `res://` (tests
  excluded). Producers are found by a paren-balanced scan -- a nested
  call like `track(pid, "glide_distance", int(float(x)))` must still be
  seen, so never match on "the last literal in the args". Fed-but-
  unauthored categories (raw stat names `distance`/`time`/`max_altitude`,
  the follow/waypoint convenience verbs) print as `[info]`, not failures.

### Canon gates in the naming lint (learned 2026-11-13, canon-gates round)

- **Objective integrity covers 8 types, now including CRAFT.** The lint's
  objective leg validates KILL(0)/COLLECT(1)/EXPLORE(4)/TALK(5)/
  RECORD_INSIGHT(11)/SWIM(12)/GLIDE(13)/**CRAFT(8)** targets against the
  SAME catalog their credit bridge reads (CRAFT -> `data/recipes` ids).
  When you wire a new objective bridge, add its type to this leg or the
  target goes unchecked.
- **The quest chain is bidirectional and gated.** Every `next_quest_id`
  link's target must name it back as `previous_quest_id`, and vice-versa
  (the `_first_unmet_prereq` reader). The lint checks both resolve AND
  symmetry -- a one-sided link is drift. (Fixed `quest_main_teachings`,
  which lacked its back-edge to the Awakening.)
- **Confirm a reader before you "wire up" a field.** Most per-category
  schema fields are unread: `MountData.source_ref` has ZERO readers, and
  `MountData.source` is consulted ONLY for the GM door (`source == GM` in
  `ride_service.gd` + `sigil_sink_service.gd`) -- so every other value
  (DROP/QUEST/EVENT/VENDOR/FACTION) is documentation, not an acquisition
  gate. The K3 baseline deliberately closed 43 phantom fields (see
  `labs/data-authoring-baseline.md` "Closed phantoms"). Do NOT add a
  reader just because data authors a field -- confirm intent first; and do
  NOT delete a field just because nothing reads it -- it may be a reserved
  door for content not yet built.
- **The sigil sink catalog is the live mount surface** (`sigil_sink_service
  .gd SINKS`). It prices five mounts the data marks `DROP`
  (lancer/wyrm/reef_glider/plains_runner) even though its own comment says
  "only VENDOR is sold here" -- a known inconsistency left for a deliberate
  call (re-source the mounts, or relax the comment), not a drive-by edit.

### The in-page agent door: two transports, ONE act fold (learned 2026-11-20)

- **The agent wire is the same protocol at two distances, and the fold is
  shared.** `AgentDriver.fold_act_body` is the ONLY place `{id, verb, value}`
  becomes `{id, args}`. The HTTP door (`agent_door.gd`) and the in-page hook
  (`web_input_bridge.gd`) both call it. A private copy per transport is how the
  in-page `set_value` silently degraded to an ACTIVATE: the page sent flat
  `{id, verb, value}` into a reader that only looked at `{id, args}`, so the
  verb was dropped and `_act_handle` treated the write as a click. A silent
  wrong-verb is worse than a refusal -- pin the fold, and pin that BOTH call
  sites use it (`test_agent_web_hooks.gd`).
- **The wasm boundary does not return values.** A
  `JavaScriptBridge.create_callback` return value arrives in JS as null and a
  JS OBJECT argument arrives in GDScript as an opaque `JavaScriptObject`. The
  host therefore publishes each hook's JSON on `window.__synAgentResult` and the
  page reads it back in the SAME turn. That is gamestruct's embedded binding
  (SPEC N27); the client half is `createFacade({callbacks, read})`.
- **`web/` is loaded as plain `<script>` tags -- there is no bundler on that
  path.** gamestruct ships ESM, so the client half must be pre-bundled into a
  classic-script global. `scripts/build_embedded_bundle.mjs` DERIVES
  `web/shared/gamestruct-embedded.js` from the installed package and
  `--check` (npm `check:embedded`) fails on drift. Never hand-edit the bundle;
  regenerate after a gamestruct re-pin. The bundle must load BEFORE
  `agent-client.js` (it assigns `window.GamestructEmbedded`).
- **`see` is door-only.** A viewport capture writes a PNG into the wasm virtual
  filesystem, which the page cannot fetch back, so in-page `see()` refuses by
  name ("the in-page surface has no eyes") instead of returning a path that
  does not resolve. The facade reports a missing `see` callback the same way.
- **A step NAME is not a condition.** `web-ci.yml`'s "Sync art to R2 (push
  to main)" had that name and a comment saying it ran on push-to-main, but no
  `if:` at all -- so it ran on every PR and could overwrite the production R2
  assets (game.wasm / game.pck) with an unmerged branch's build. It surfaced
  only because a PR run hit a Cloudflare 500. The two sibling write-steps in
  the same job already carried `github.event_name == 'push' && github.ref ==
  'refs/heads/main'`; audit every write/publish step against its siblings
  rather than trusting its name.
- **`web/**` had no CI watcher.** `web-ci.yml` triggers on `game/**` only, so a
  change under `web/` ran nothing. `web-lockfile-guard.yml` now also triggers
  on `web/**` + `scripts/build_embedded_bundle.mjs` and runs the bundle-drift
  check and `npm run test:web-agent`. When you add a JS test, put it under
  `scripts/web_probe/` -- NOT `web/`, which the vite copy plugin ships verbatim
  to `dist/game/`.

### Look before you build (learned 2026-12-02)

- **Scan for the law before writing it.** A river was built from scratch --
  mountain bearing, village, capitol, its own path and its own fall -- while
  the terrain already owned rivers end to end: `river_springs` draws them,
  `river_path` walks each downhill, `terrain_height_carved` carves the
  channel, `RiverSpec.drops` tracks the waterfall seams, and the ROAD law
  already raises a bridge deck wherever a road crosses a channel. The new
  line was a second copy of a law that had a home, which is the exact
  re-inline law 2 forbids.
- **The scan is three greps, and it is cheaper than the rewrite.** The
  concept's own vocabulary (`river`, `channel`, `spring`, `bridge`,
  `estuary`, `delta`), the data folder (`data/<category>/`), and the schema
  surface (`core/schemas/`). A hit in any of them means you CONVERT what
  exists, not invent a parallel one.
- **"It does not exist" is a claim, so test it.** The first scan searched
  `core/ scenes/ entities/` for `river|estuary|delta` and reported nothing
  usable -- because the law is spelled `river_channel`, `river_springs` and
  `_river_spec_far`, and it lives in `scenes/worlds/terrain_gen.gd`, a file
  the concept name alone does not point at. Grep the STEM, and grep the
  whole project, before concluding a system is absent.
- **When the scan finds a half-built system, finish it -- do not wrap it.**
  The conversion (10 rivers on the test seed) was smaller than the invented
  river it replaced, and it inherited the carve, the drops and the bridges
  for free.
