---
permalink: /access/gamestruct/
layout: default
title: gamestruct
description: The shared accessibility and agent contract, the pinned Synmergia carrier, and the boundary between the world and the protocol.
---

# gamestruct, the common carrier

<p class="lede">gamestruct is the shared contract between a surface and two audiences: a person using assistive technology and a machine agent. Synmergia implements the world side; gamestruct owns the generic tree, lanes, and transport projections.</p>

## What it owns

| Piece | What it carries |
|---|---|
| **Primitives** | `observe`, `act`, `wait_for`, `events`, plus the optional `see` |
| **Tree** | Stable handles, parent/child order, roles, names, values, descriptions, and actions |
| **Human lane** | Render, focus order, the flat a11y dump, and the CI audit |
| **Agent lane** | The MCP tool catalog, affordances, and dispatch |
| **HTTP binding** | `/observe`, `/act`, `/wait_for`, `/events`, `/see`, `/health` |
| **MCP binding** | JSON-RPC 2.0 `initialize`, `tools/list`, `tools/call`, plus direct `observe`, `events`, and `see` |
| **Embedded binding** | The third rail: same-page/process doors behind a language boundary (`createDoor` host, `createFacade` client) |
| **Adapters** | Synmergia (world), Vant (brain), a plain web form, and a live DOM subtree |

The contract is small on purpose. A surface describes its state once as a semantic tree; the human lane and agent lane are two readings of that tree, and both act through the same `act()`.

## What Synmergia owns

- The door routes and the game verbs behind them.
- The seats, accounts, and characters.
- The in-world action bridge and the `ui:` / `world:` handle set.
- The coordinator and its sign-off gate.
- The engine annotations and the accessibility settings.

The MCP protocol is not reimplemented in the Godot door. The door transports the primitives; gamestruct projects them into MCP when a host asks for that view.

## The pinned carrier

Synmergia pins gamestruct in `package.json`:

```json
"gamestruct": "github:dhaupin/gamestruct#2816773a0c14faa4a31344928f7f20ee677badd4"
```

The installed package is **1.5.1**. The commit pin is the reproducibility anchor; `bun.lock` carries the resolved package and integrity. The repository's `npm run verify:lane` receipt imports the package the way a companion brain would and checks the parts Synmergia depends on: the role vocabulary, `Bridge`, the agent tool catalog, `DoorClient`, the Synmergia adapter's `doorNodes` normalizer, and the embedded third rail driven through the same `DoorClient`.

## The third rail: embedded

The browser build is a door in the same page as its client but behind a language boundary: Godot's `JavaScriptBridge` runs the host, and JS is the client. A callback's return value does not cross back, a JS object arrives as an opaque handle, and a structured literal containing callbacks does not survive the marshal. So the host publishes each result as JSON text on `window.__synAgentResult`, the client reads it back in the same turn, and the facade is built client-side. The host also clears the channel before each invoke, because it is stateful: a callback that dies without publishing would otherwise return the previous result.

`scripts/build_embedded_bundle.mjs` derives `web/shared/gamestruct-embedded.js` from the installed package; it is generated, never hand-edited. `web/shared/agent-client.js` builds `createFacade({ callbacks, read, clear })` over it, and `npm run check:embedded` fails if the committed bundle drifts from the pin. The HTTP door is unchanged and remains the remote transport; an embedded door is additive and optional.

## The handle law

The door's `actions[].id` is already the stable handle: `ui:<root-relative-path>` for controls and `world:<entity_id>` for world entities. The Synmergia adapter reuses that string unchanged. It never re-slugs a door handle, because the door resolves the exact string.

```js
import { buildBridge } from 'gamestruct/adapters/synmergia';

const door = (verb, args) => fetch(`http://127.0.0.1:3789/${verb}`, {
  method: 'POST',
  headers: { 'content-type': 'application/json' },
  body: JSON.stringify(args || {}),
}).then((r) => r.json());

const bridge = buildBridge(snapshot, {
  send: door,
  see: door,
});

await bridge.act('ui:MainMenu/MenuButtons/StartButton');
```

`buildBridge` folds one `observe()` snapshot. A live host rebuilds or refreshes the bridge as the door's state changes; it does not hold a stale tree. Omit `see` and the bridge is honestly blind: `see()` refuses and the agent catalog advertises no `see` tool. A surface that can render pixels gets the optional fifth primitive; the descriptor carries a path or URL, not the bytes.

## The whole surface as rows

`observe().actions` is the tab order: only what a user can act on. A screen reader reads more than that, so `observe()` also carries `rows`, the whole visible surface in tree order. `rows` includes the static labels, progress bars, and live regions next to the actionables, and the actor's world entries follow them. It is the row shape of gamestruct's surface fold (SPEC N32). Every row carries an explicit `role`, so the fold never depends on a role table to keep a control operable:

- An actionable row carries the verbs the door really serves: `set_value` for a text field, slider or spin box, and `activate` for everything else. A control that is not an engine widget, such as an annotated action-bar slot, is a `button`. An OptionButton's `value` is its selected item's text. A live actionable keeps its role and reports its politeness in `meta.live`.
- A choice inside a list, dropdown, tree, tab bar or popup (`ui:<path>#row:N`, `#item:<path>`) is a `listitem`, `option`, `tab` or `menuitem`, and names its container in `parent`. Its handle has no path segment of its own, so the fold cannot recover that parent from the path.
- A static row has `actions: []`, so no role table can make a label operable. It leaves off `description` when it is empty, and never carries `disabled` or `focused`: N32 reads an absent `description` as empty and an absent `disabled` as false, and never reads `focused`. Actionable and item rows keep all three. A label is `text`. A live region is `status` (polite) or `alert` (assertive), has `live: true`, and is named by its newest line, not its history. A progress bar is a `progressbar` with `value`, `min` and `max`. It is named only by its `accessibility_name`, and an unannotated bar stays unnamed rather than speaking its node name. A live bar keeps the `progressbar` role and reports its politeness in `meta.live`.
- Static text is left out only when a screen reader already hears it from an actionable or live ancestor: the ancestor's name says the same words, or contains the text as a run of whole words that is at least 3 characters long and has a letter. A label inside a button that repeats its name, or a toast's title under its live panel, is left out. A keybind `E` under "Cast Fireball" or a count `2` under "Use Healing Potion x12" is kept. Curly quotes, en and em dashes, the ellipsis and the no-break space split words, so "Fireball" under "Cast Fireball's rank" written with a curly apostrophe is left out. Every other non-ASCII character is a letter.
- A static name is capped at 240 characters. A single-line Label and a progress bar keep the start of the name: "..." replaces the end. A RichTextLabel, annotated or not, and any multi-line text keep the end, because a chat history or log grows at the bottom: the name is "..." plus the last 237 characters, opened at a line boundary, or at a word boundary when no line break falls early enough. The chat history row reads the newest messages, not "Chat loaded".
- A row whose path crosses an auto-named (`@`) node is kept, because most runtime UI is built under unnamed containers, such as the dialog body. Its handle changes every run, so the row carries `meta.unstableHandle: true`. The same handles are just as unstable in `actions`, such as the chat channel tabs (`ui:.../ChatBody/@HBoxContainer@NN/@Button@NN`), but an `actions` entry carries no such mark. Re-read a handle from the latest `observe()` rather than keeping it across runs.
- Every other handle is the same `ui:` / `world:` string as in `actions`, so a fold recovers the rest of the hierarchy from the paths.

`rows` is additive. `actions`, `summary` and the `[A11Y]` dump are unchanged. `summary.live` keeps its meaning: it is `A11yService.count_live()`, a separate walk over every visible control with `accessibility_live` set. That walk also counts live actionables, live regions with no name, and the boot loading overlay, so it can differ from the number of `live: true` rows.

### Known gaps

Annotate these before adopting the step-4 audit gate:

- An unannotated OptionButton is named by its selected item, which duplicates that item's own row. gamestruct's duplicate-name audit (N30) fails on it. The pickers: `game/ui/components/lobby_ui.gd:129` and `:212`, `game/ui/components/waypoint_ui.gd:135`, `:140`, `:183` and `:189`, `game/ui/components/skill_academy_ui.gd:307`, and `game/ui/components/settings_panel.gd:254`.
- An unannotated ItemList, TabBar or Tree is named by its node name, an identifier rather than speech. This predates the rows; `actions` does the same. The lists: `game/ui/social/party_ui.gd:87` and `:96`, `game/ui/social/trade_ui.gd:231` and `:296`, `game/ui/community/voting_ui.gd:111`, `game/ui/components/title_ui.gd:170`, `game/ui/components/character_panel.gd:1207` and `:1242`, `game/ui/social/character_transfer_ui.gd:90`, and `game/ui/admin/admin_dashboard.gd:190`. The lists at `character_panel.gd:1242`, `character_transfer_ui.gd:90` and `admin_dashboard.gd:190` have no `name` either, so they are named by an auto-generated `@ItemList@NN`.
- Every UIPanel's close button is named by its text, "X". `create_close_button()` (`game/ui/components/ui_panel.gd:315`) sets the text and a tooltip but no `accessibility_name`, and `ui_panel.gd:125` and `:141` add it to every panel header as `CloseButton`. gamestruct's N30 audit fails a one-glyph name, and two open panels give two buttons named "X", which it also fails as a duplicate name. Until this is annotated, the step-4 gate fails on every panel.
- The chat channel selector (`game/ui/components/chat_ui.gd:345` and `:347`) and the combat-log filter buttons (`game/ui/components/combat_log.gd:157` and `:158`) both say "Guild" and "Trade". With both widgets on screen, N30 fails each pair as a duplicate name. Annotate the filter buttons (for example "Show guild messages") before adopting the gate.
- An annotated ProgressBar is a static `progressbar` row with no verbs in `rows`, but in `actions`, `snapshot()` and the door it is still an actionable that accepts `set_value`.
- An unannotated SpinBox is in neither `actions` nor `rows`. Its LineEdit is an internal child that the walk never visits.

The fold itself (`buildSurface` with the `GODOT_KINDS` preset), `gamestruct mcp` (N33) and `gamestruct audit` (N31) are not part of the 1.5.1 tag this repository pins. They landed on gamestruct's staging branch after that tag (`ce87476`, `fbeecea`). Synmergia adopts them when a tagged release carries them (v1.6.0, tracked in Synmergia issue #176). Until then, `buildBridge` and `doorNodes` stay the way a host folds a snapshot.

## Two lanes, one audit

- `human.render(bridge)` returns the node list and focus order; a host maps it to its platform AT API, such as AccessKit in Godot or ARIA on the web.
- `human.a11yDump(bridge)` is the flat text proof, one line per node in traversal order.
- `human.audit(bridge)` is a gate: interactive node with no name, interactive node with no action, image with no alt text.
- `agent.toolCatalog(bridge)` returns one MCP-shaped tool per actionable node, with an `inputSchema` and the handle it drives.
- `agent.toolCall(bridge, name, args)` dispatches onto the same `act()`; there is no second code path.

Run the audit before shipping a new surface. Passing it does not mean the surface is beautiful; it means a person who cannot see it can use it.

## The eyes

`see` is optional and additive. The Synmergia door captures the live frame to a PNG and returns `{ ok, path, url, bytes, width, height }`. The agent reads the file with its own vision. A blind surface must refuse instead of returning a fake or empty image, and its catalog must not advertise the tool.

## Updating the carrier

1. Change the pin in `package.json` to the new gamestruct commit.
2. Run `bun install` so `bun.lock` matches.
3. Regenerate the derived embedded bundle with `npm run build:embedded`.
4. Run `npm run verify:lane`, `npm run check:embedded`, `npm run test:web-agent`, `npm run lint`, and the docs build.
5. Run the engine a11y and agent receipts that cover the changed surface.

Do not vendor the package or copy its MCP binding into the game. The family rule is one owner for the protocol; drift starts when a second copy appears.

## Read the contract

- [gamestruct docs](https://docs.creadev.org/gamestruct/) - the guides, including bindings, adapters, and the human and agent lanes.
- [The specification](https://github.com/dhaupin/gamestruct/blob/main/SPEC.md) - normative rules N1-N27 and the node shape.
- [gamestruct on GitHub](https://github.com/dhaupin/gamestruct) - source, tests, and release history.
- [The Synmergia adapter](https://github.com/dhaupin/gamestruct/blob/main/lib/adapters/synmergia.mjs) - the world-side mapping.

gamestruct is MIT-licensed and dependency-free. It is a protocol and a reference implementation, not a game engine, an auth server, or a UI renderer.
