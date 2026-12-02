---
permalink: /access/
layout: default
title: Access & Agents
description: One semantic tree for human accessibility and agent access, carried by gamestruct and exposed by A11yService and AgentDoor.
---

# Access is the interface

<p class="lede">A screen reader and an MCP client need the same things: named nodes, stable handles, a linear focus order, and an event stream. Synmergia builds that description once, then exposes it to people and agents.</p>

<div class="doors">
  <a class="door" href="{{ '/access/human/' | relative_url }}">
    <span class="door-kicker">For people</span>
    <strong>Human accessibility</strong>
    <span>Native labels, focus order, text scale, contrast, reduced motion, and the snapshot behind them.</span>
  </a>
  <a class="door" href="{{ '/access/agents/' | relative_url }}">
    <span class="door-kicker">For machines</span>
    <strong>Agent access</strong>
    <span>The local door, its verbs, MCP projection, seats, and the fail-closed posture.</span>
  </a>
  <a class="door" href="{{ '/access/gamestruct/' | relative_url }}">
    <span class="door-kicker">The carrier</span>
    <strong>gamestruct</strong>
    <span>The shared contract for the tree, both lanes, HTTP and MCP bindings, and the reference adapters.</span>
  </a>
</div>

## One tree, two lanes

| Lane | Who reads it | What it gets | How it acts |
|---|---|---|---|
| **Human** | Screen readers, switch and keyboard users, desktop and web AT | Named, role-tagged nodes; focus order; live-region events | Focus and activate through the normal input path |
| **Agent** | MCP clients, companion apps, scripted tests | Stable handles; verbs; an event cursor; an optional visual descriptor | `act` on the same handle the human lane walks |

The tree is not a second UI and the agent lane is not a backdoor. `A11yService` walks the live scene and emits `ui:` and `world:` entries. `AgentDriver` acts on those handles through the same game verbs a keypress or tap uses. gamestruct defines the shared vocabulary and the transport projections.

## What is shipped

| Surface | State |
|---|---|
| Native engine labels and focus | `accessibility_name`, `accessibility_description`, and focusable controls; `A11yService` snapshots them |
| Visual settings | High Contrast, UI Text Scale, Reduce Motion, colorblind correction, screen shake, and flash toggles |
| In-world actions | The same snapshot schema includes nearby enemies, NPCs, and players, ordered nearest first, plus targetables (gateways, ankhs, dwellings) and ground loot, each with its own kind and verb |
| Local agent door | `AgentDoor` serves the gamestruct wire when `SYN_AGENT=1`; off by default |
| MCP | A gamestruct binding, hosted by the caller; the door does not hand-roll JSON-RPC |
| The eyes | `/see` returns a PNG path or URL descriptor; pixels never cross the wire |
| Structural pass | `npm run a11y:pass` checks the live docs and website for skip link + target, landmarks, one `h1`, `lang`, alt text, `aria-current`, and reduced motion ([#101](https://github.com/dhaupin/synmergia/issues/101)) |
| Agent and a11y coverage | The handle-by-handle and verb-by-verb map of what both lanes can see and do today -- rows of a list, world targets, ground loot, principal-aware waits -- and the gaps left deliberately open ([coverage map]({{ '/access/agent-coverage/' | relative_url }})) |
| Keyboard cycle | `test_a11y_keyboard_pass` proves Tab reaches every actionable, Shift+Tab retraces it, the ring closes, and a disabled action is still announced as unavailable |
| Accessibility tree | `npm run a11y:tree` drives a real Chromium over the DevTools Protocol and reads the COMPUTED tree -- the one a screen reader consumes: every interactive node named, one `h1`, no skipped heading levels, a `main` landmark, named dialogs, and a Tab walk that never drops focus to `<body>`. `--self-test` runs it against a page built to fail, so the gate is proved able to fail in CI |
| Dialog walk | `npm run a11y:tree -- --dialog` opens the docs search dialog (Ctrl+K) and walks it the way a keyboard user does: exposed and named in the tree, focus moves inside, Tab cannot leave, Escape closes it, and focus returns to the opener. `--dialog-trigger <selector>` does the same for any other dialog, and a broken dialog (no trap, no Escape) is a canary in CI |
| Human listen-through | The open lane, and the only one: a person listening to a screen reader on the game gate. Every other surface is a gate |

## The rules

- **One tree.** Annotations live on the controls. There is no shadow registry that can drift from the node it describes.
- **Stable handles.** Agents act by `ui:<root-relative-path>` or `world:<entity_id>`, never by pixel coordinates or list indexes.
- **Honest refusals.** Unknown handles, disabled nodes, wrong verbs, and timeouts come back as values with a reason. They do not silently succeed.
- **Agents are players.** An agent has its own account and character. It parties with humans; it does not drive a human's body.
- **Off by default, fail closed.** The door binds loopback and stays closed unless enabled. A non-loopback bind without a token is refused.

## Where to go next

- [Human accessibility]({{ '/access/human/' | relative_url }}) for the engine tree, settings, and verification.
- [Agent access]({{ '/access/agents/' | relative_url }}) for the HTTP door, MCP, seats, and examples.
- [gamestruct]({{ '/access/gamestruct/' | relative_url }}) for the contract, the pin, and the update path.
- [Agent and a11y coverage]({{ '/access/agent-coverage/' | relative_url }}) for the handle-by-handle map, the receipts behind it, and the remaining gaps.
- [The accessibility PRD](https://github.com/dhaupin/synmergia/blob/main/labs/prd-accessibility.md) for the working design and receipts.
- [The agent-play PRD](https://github.com/dhaupin/synmergia/blob/main/labs/prd-agent-play.md) for the door, coordinator, and remote posture.
