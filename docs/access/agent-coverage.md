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

| Class | Handle | Action |
|---|---|---|
| Enemy | `world/entity:<id>` | `Attack <name>` |
| NPC | `world/entity:<id>` | `Talk <name>` |
| Player | `world/entity:<id>` | `Inspect <name>` |
| Gateway | `world/target:<id>` | `Enter <name>` |
| Ankh | `world/target:<id>` | `Use <name>` |
| Dwelling | `world/target:<id>` | schema verb |
| Ground loot | `world/loot:<id>` | `Loot` / `Loot N items` |

World entries are radius-filtered around the acting body and carry distance, screen rect, schema id, target action, and the target's available action ids. Existing EntityService families and TargetingManager targetables are merged without duplicate ids.

Activation goes back through the real verbs: attack to combat, talk to `interact`, inspect to the targeting pool, loot to `GroundLootService.try_pickup`, gateway to `_activate_gateway_target`, ankh to `_handle_ankh_action`.

## Principals

A principal is a handle for an agent's own body, never an account switch.

- `observe(principal)` reports that body's player block and world projection.
- `act(handle, {"principal": handle})` refuses an unknown principal by name; it never falls back to the human.
- `wait_for(predicate, timeout_ms, principal)` evaluates against that body. The door forwards the principal; an unknown principal times out rather than watching the human.
- `target_self` targets the acting body, not the human.
- `TargetingManager.execute_action_on(action, target, principal)` runs the permission check AND the action callback as that principal; the world activation path forwards the acting body's id, so a schema action never executes as the human by accident.

## Remaining gaps

These are known and intentionally left for the next owner:

- **Native AccessKit world tree.** World entries are agent/probe JSON. AccessKit does not yet expose 3D entities as native nodes, so a screen reader cannot traverse enemies, NPCs, gateways, or loot the way it traverses controls.
- **World radius.** The snapshot is bounded to 40 m. A body outside that radius sees no world handles until it moves closer.
- **`see()` on a headless surface.** The eyes verb refuses honestly when no renderer exists; it does not synthesize an image.

## Adding a verb

1. Add the verb to `AgentDriver._act_verb` and resolve the acting body with `_body_for(principal)`.
2. Route it through a real body or service method; do not duplicate game rules in the driver.
3. Add a focused assertion to `test_agent_driver.gd` (and the door receipt when the wire shape changes).
4. If it creates a new world class, add it to `A11yService._append_targetables` or a sibling append function, with a stable `world/<kind>:<id>` path.
5. Update this table and the receipt count.
