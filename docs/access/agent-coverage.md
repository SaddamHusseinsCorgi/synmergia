---
permalink: /access/agent-coverage/
layout: default
title: Agent and a11y coverage
description: The verbs, handles, world classes, and principal rules an agent or assistive surface can rely on today, plus the gaps left for the OOE handoff.
---

# Agent and a11y coverage

<p class="lede">This is the appendix map for the gamestruct third rail: what an agent or assistive surface can actually see and do in Synmergia today, and what is still deliberately out of scope.</p>

The transport is gamestruct 1.5.1 (pin `2816773`). The world side is the `A11yService` snapshot plus the `AgentDriver` verbs. Both lanes read the same stable handles and act through the same game code a person's input reaches.

## Receipts

| Receipt | Command | Current |
|---|---|---|
| Snapshot, rows, targetables, loot, world activation | `godot --headless --path game --script res://tests/test_a11y_service.gd` | 37 passed |
| Live driver, one-shot verbs, wire | `godot --headless --path game --script res://tests/test_agent_driver.gd` | 43 passed |
| Principal body over the door | `SYN_AGENT=1 godot --headless --path game --script res://tests/test_agent_body_door_spec.gd` | 34 passed |
| Lane import and embedded binding | `npm run verify:lane` | 22 passed |
| Embedded bundle pin | `npm run check:embedded` | in sync with 1.5.1 |
| Web agent facade | `npm run test:web-agent` | 16 passed |

## Agent verbs

`act(id, args)` accepts both a handle and a named verb. A handle is preferred; named verbs cover actions that have no stable UI node.

| Verb | Args | Route |
|---|---|---|
| `observe` | optional `principal` | Snapshot for that seat's body |
| `move` | `forward`, `right`, optional `sprint` | Body virtual input |
| `stop` | none | Zeroes the body stick |
| `look` | `yaw`, `pitch` | Body camera pivot for an agent; real mouse motion for the human |
| `jump` | none | Body-local one-shot queue |
| `crouch` | none | Body-local one-shot queue |
| `dodge` | none | Body-local one-shot queue |
| `dismount` | none | Body-local one-shot queue |
| `target_next` | none | Body target cycle |
| `target_previous` | none | Body target cycle, reverse |
| `target_nearest` | none | Body nearest-target choice |
| `target_self` | none | TargetingManager target set to this body |
| `clear_target` | none | Body target clear |
| `attack` | optional `target`, optional `skill` | Real combat path |
| `chat` | `text`, optional `channel` | ChatService |
| `wait_for` | `predicate`, `timeout_ms`, optional `principal` | Driver or door |

One-shot actions are queued on the body, not pressed on the global `Input` singleton. An agent's jump therefore cannot become the human's jump. The human path still reads the real action map.

## UI handles

Every actionable control keeps the `ui:<node path>` handle. In addition, list rows are individually addressable:

| Control | Row handle |
|---|---|
| `ItemList` | `ui:<path>#row:<index>` |
| `OptionButton` | `ui:<path>#row:<index>` |
| `TabBar` | `ui:<path>#row:<index>` |
| `PopupMenu` | `ui:<path>#row:<index>` (item id and disabled flag on the entry) |
| `Tree` | `ui:<path>#item:<child-index path>` (e.g. `0/2/1`) |

Activating a row handle selects that row through the control's real selection and emits the signal a click would: `item_selected` for lists and trees, `tab_changed` for a tab bar, `index_pressed` plus `id_pressed` for a popup item. The parent control remains available for opening the popup or list.

A tree row is addressed by its child-index path rather than a flat ordinal, so a re-render that relabels or reorders rows cannot silently point a stale handle at a different item.

## World handles

| Class | Handle (act by this) | Path (tree position) | Action |
|---|---|---|---|
| Enemy | `world:<id>` | `world/entity:<id>` | `Attack <name>` |
| NPC | `world:<id>` | `world/entity:<id>` | `Talk <name>` |
| Player | `world:<id>` | `world/entity:<id>` | `Inspect <name>` |
| Gateway | `world:<id>` | `world/target:<id>` | `Enter <name>` |
| Ankh | `world:<id>` | `world/target:<id>` | `Use <name>` |
| Dwelling | `world:<id>` | `world/target:<id>` | schema verb |
| Ground loot | `world:<id>` | `world/loot:<id>` | `Loot` / `Loot N items` |

The `id` is the stable agent handle -- `act` takes exactly that string. `path` is where the entry sits in the snapshot tree; the native proxy is named from the handle (`WorldProxy_world_<id>`), so a screen reader and an agent are looking at the same thing.

World entries are radius-filtered around the acting body and carry distance, screen rect, schema id, target action, and the target's available action ids. Existing EntityService families and TargetingManager targetables are merged without duplicate ids.

Activation goes back through the real verbs: attack to combat, talk to `interact`, inspect to the targeting pool, loot to `GroundLootService.try_pickup`, gateway to `_activate_gateway_target`, ankh to `_handle_ankh_action`.

## Native exposure

A screen reader traverses Controls, and this engine gives `Node3D` no accessibility surface at all, so a world action that lived only as agent JSON was invisible to assistive technology. Every world entry is therefore ALSO mirrored as a transparent `Button` proxy in a dedicated `WorldA11yLayer`:

- `accessibility_name` is the entry's action (`Attack Wolf`, `Enter Haven Gate`, `Loot`), and `accessibility_description` is its detail.
- Each proxy is focusable (`FOCUS_ALL`), so it joins the native traversal and the keyboard cycle, and it is positioned over the entry's screen rect so order follows proximity.
- Pressing a proxy calls `activate_by_id()` -- the same verb a pointer or the agent door reaches -- so the native lane cannot drift from the agent lane.
- The proxy layer is skipped by the snapshot walk, so a world action is never announced twice (once as `world:` and once as `ui:`).

The layer lives at runtime only; it owns no state and is rebuilt from the snapshot.

### Reach

The radius is data, not a literal. `data/balance/a11y_exposure.tres` (schema `A11yExposureData`) owns `world_radius`, and both lanes read `A11yService.world_radius()` -- the snapshot and the proxy layer cannot disagree about how far "here" is.

- A missing or malformed record falls back to the documented 40 m rather than refusing the lane, and the value is clamped to the record's own bounds, so a units typo (400 for 40) cannot turn every snapshot into a zone walk.
- A body may widen or narrow its own reach with `set_world_radius(meters)`, which returns `false` and keeps the previous reach when the value is out of bounds; `clear_world_radius()` returns to the authored value.
- `world_proxy_count()` and `world_proxy_for(handle)` let a probe or client name the native node it will focus.

## Principals

A principal is a handle for an agent's own body, never an account switch.

- `observe(principal)` reports that body's player block and world projection.
- `act(handle, {"principal": handle})` refuses an unknown principal by name; it never falls back to the human.
- `wait_for(predicate, timeout_ms, principal)` evaluates against that body. The door forwards the principal; an unknown principal times out rather than watching the human.
- `target_self` targets the acting body, not the human.
- `TargetingManager.execute_action_on(action, target, principal)` runs the permission check AND the action callback as that principal; the world activation path forwards the acting body's id, so a schema action never executes as the human by accident.

## Remaining gaps

These are known and intentionally left for the next owner:

- **Pixels without a renderer.** `see()` answers the perception tree when the surface cannot render (below), but it cannot synthesize a frame: a client that needs the actual image must run with a renderer.

### Signpost when nothing is in reach

A body standing alone would otherwise get an empty tree -- a screen reader handed a void. The authored record carries `fallback_count` (3) and `fallback_radius` (160 m): when the in-reach set is empty, the lane announces the nearest few anyway, flags each `"beyond_reach": true`, and says `"100m away, beyond reach"` in its detail. The signpost is capped by the count (never a zone scan), the native proxies mirror it like any other world entry, and moving inside the reach clears the flag on the same handle -- so neither lane ever implies a verb it cannot land.

### Sight without a renderer

`see()` answers "what can I perceive right now". With a renderer it captures the frame (`mode: "image"`, path + `file://` url). Without one it answers the **perception tree** instead: `mode: "structure"`, `render: "none"`, a `reason`, up to twelve `world` and twelve `ui` entries carrying the same handles `act` takes, and `world_total` / `ui_total` so the truncation is visible. Both lanes record the same `see` event on the ring. A client must branch on `mode`: a structure report is never presented as a photograph.

## Adding a verb

1. Add the verb to `AgentDriver._act_verb` and resolve the acting body with `_body_for(principal)`.
2. Route it through a real body or service method; do not duplicate game rules in the driver.
3. Add a focused assertion to `test_agent_driver.gd` (and the door receipt when the wire shape changes).
4. If it creates a new world class, add it to `A11yService._append_targetables` or a sibling append function, with a stable `world/<kind>:<id>` path.
5. Update this table and the receipt count.
