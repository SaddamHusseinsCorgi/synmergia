# PRD: Test Scenarios & the No-Socket Engine Walk

Status: first slice implemented (`game/tests/support/live_journey.gd` + five
repaired receipts); schema v1 is the next slice.
Owner: test/verification lane.
Companions: `labs/prd-gates.md`, `labs/prd-agent-play.md`,
`labs/prd-accessibility.md`, `docs/access/gamestruct.md`.

## 1. The finding

The five `--all` failures were not five product bugs. They were four stale
probe mechanisms plus one stale formula assertion:

| Receipt | What failed | Why it was brittle |
| --- | --- | --- |
| `test_splash_to_play` | never left `Login` | still pressed the retired `GuestButton`; fixed timestamps assumed four scene hops happened on schedule |
| `test_interaction_pipeline` | no NPCs/player | same retired guest journey; the world never booted, so every downstream NPC check was noise |
| `test_ui_alive` | inventory/character/quests never opened | same retired guest journey; the panel battery ran against `Login` |
| `test_player_base` | `take_damage -> 70` | asserted a raw damage number after the canonical armor curve changed it to 25; the receipt's purpose is the health mirror, not the formula |
| `test_respawn_live` | `respawn point near the player position` | compared the completion signal's point to the body 30 frames later, after the globe's radial snap had legitimately settled it elsewhere |

The common defect is the mechanism, not the subject. The probes encoded a
particular sequence of wall-clock slots, node paths, and one retired account
door. When the real flow changed, the probes kept testing the old flow.

The first slice replaces that with one shared in-process journey,
`game/tests/support/live_journey.gd`. It drives the real account flow through
A11yService's stable `ui:` handles and waits on bounded predicates:

```text
main_menu -> Start -> Login/Register -> Lobby -> CharacterSelect
  -> species card -> class card -> Enter World -> globe -> player
```

No fixed sleep. No guest door. No direct `_auto_select` / `_auto_play` hotkey.
No socket. The five receipts now pass on staging (`f6cf50a9`): 5/5, with
32/0, 28/0, 11/0, 14/0 and 34/0 assertion counts.

## 2. The law

A test is a scenario over the same surface an agent and a human use.

1. **One walk, one handle set.** A test finds an action by role/name/path
   suffix, then acts on the exact stable handle (`ui:<root-relative-path>` or
   `world:<entity_id>`). It never acts by pixel, index, or a private node path
   that the game does not already expose.
2. **Bounded waits, never sleeps.** A step waits for a named condition
   (`scene`, `handle enabled`, `player != null`, `boot_waves_done_ms`) with a
   timeout. A timeout is a failure with a reason, not a longer sleep.
3. **In-process by default.** Engine scenarios boot a `SceneTree` in the test
   process and call the real services and verbs directly. The agent door is
   not needed to test the engine, and opening a socket is not a test setup
   step. The transport is the product only when the transport itself is under
   test.
4. **The receipt checks the law it owns.** A health-mirror receipt asserts
   `current_health == before - landed` and `mirror == component`, not a raw
   number that belongs to the armor curve. A position receipt asserts the
   signal/body agreement at the completion beat, then separately asserts the
   settled surface law.
5. **An honest refusal is a result.** A retired door (`login_as_guest`), a
   missing fixture, or an unavailable optional system reports `REFUSED` or
   `SKIP` with a reason. It is never silently converted into a pass, and never
   into a fake failure of an unrelated system.

## 3. Borrowing crashtest's no-socket discipline

Crashtest's load-bearing rule is:

> every request is an in-process `Request` through the real routing, against
> an in-memory backend. It never opens a socket.

The engine equivalent is already how Godot receipts run: a `--script`
`SceneTree` boots the real scene and mutates it in-process. This PRD makes
that an explicit contract instead of an accident.

| Crashtest concept | Engine test equivalent |
| --- | --- |
| real handlers | real scenes, autoloads, services, and input verbs |
| in-process `Request` | direct `A11yService` / `AgentDriver` / service call in the same process |
| in-memory backend | the test's scene tree, spawned fixtures, and in-memory persistence |
| scenario module | `res://tests/scenarios/<id>.gd` (or a schema row) with boot + steps + expectations |
| seeded determinism | one run seed; unique account id derived from it; cleanup after the scenario |
| `REFUSED` / `EXPLOITED` / `BOUNDED` | adversarial packs use the same verdicts; regression receipts use `PASS` / `FAIL` / `REFUSED` / `SKIP` |
| report + ledger | `artifacts/` receipt plus a versioned test ledger |

No socket is not a performance preference. It removes the "is the port up?"
class of flakes, keeps the test on the same frame/thread as the state it
asserts, and means a scenario cannot accidentally depend on a shipped server
being enabled.

The `AgentDoor` still matters for the transport contract. It has its own
receipt (`test_agent_door_spec`) and its own loopback/token tests. Engine
journeys do not bind it.

## 4. Extending the gamestruct walk

Gamestruct already owns the ordered traversal: `Tree.walk(visit)` yields the
same child order the human lane reads and the agent lane exposes as
affordances. Synmergia already supplies the stable handles (`actions[].id` is
the door's own `ui:`/`world:` id, reused unchanged by the adapter).

The extension is a **test profile over that walk**, not a second protocol:

```text
gamestruct Tree.walk
  -> ordered nodes with stable handles
  -> test profile: step intent (find / wait_for / act / set / expect)
  -> same Bridge.act / AgentDriver.act the human and agent lanes use
```

A future `gamestruct` test profile should provide:

- `walkPlan(bridge, goal)` -- a deterministic, ordered list of candidate
  handles and verbs for a declared goal, built from the same `observe()` tree;
- `findNode(bridge, {role, name, path_suffix})` -- resolve intent to one
  stable handle, then return that handle (never an index);
- `stepExpectation` -- a predicate over the next `observe()` snapshot, so a
  wait is described in the same vocabulary as an agent wait.

The Synmergia side owns only the scenario module and the A11y/AgentDriver
binding. Do not vendor gamestruct's tree or MCP projection into `game/`; the
protocol has one owner. Do not add a `test:` handle namespace; tests use the
same `ui:` / `world:` handles a player-facing agent uses.

Until that profile lands, `live_journey.gd` is the local adapter: it performs
the suffix lookup once, captures the exact handle, and then calls
`activate_by_id` / `set_value_by_id`. That is deliberately the same path the
profile will take.

## 5. Scenario schema v1

The schema is data, not a test framework. A Godot scenario can be a `.gd`
module that returns this shape, or a JSON row loaded by a future runner. The
fields are the contract.

```json
{
  "schema": "synmergia.test/v1",
  "id": "journey.splash_to_play",
  "kind": "journey",
  "surface": "engine",
  "owner": "test/verification",
  "tags": ["live", "account", "world"],
  "boot": {
    "scene": "res://ui/menus/main_menu.tscn",
    "settings": { "synmergia/world/shape": "planar" },
    "seed": 34721
  },
  "timeout_ms": 120000,
  "steps": [
    { "wait_for": { "scene": "MainMenu" }, "timeout_ms": 20000 },
    { "find": { "role": "button", "path_suffix": "/StartButton" },
      "verb": "activate" },
    { "wait_for": { "scene": "Login" }, "timeout_ms": 20000 },
    { "find": { "path_suffix": "/RegisterButton" }, "verb": "activate" },
    { "find": { "path_suffix": "/UsernameField" },
      "verb": "set_value", "value": "$account_id" },
    { "find": { "path_suffix": "/PasswordField" },
      "verb": "set_value", "value": "$password" },
    { "find": { "path_suffix": "/EmailField" },
      "verb": "set_value", "value": "$email" },
    { "find": { "path_suffix": "/LoginButton" }, "verb": "activate" },
    { "wait_for": { "scene": "Lobby" }, "timeout_ms": 20000 },
    { "find": { "path_suffix": "/CreateButton" }, "verb": "activate" },
    { "wait_for": { "scene": "CharacterSelect" }, "timeout_ms": 20000 },
    { "find": { "path_contains": "/species_", "path_suffix": "/SelectBtn" },
      "verb": "activate" },
    { "find": { "path_contains": "/class_", "path_suffix": "/SelectBtn" },
      "verb": "activate" },
    { "wait_for": { "path_suffix": "/PlayButton", "enabled": true },
      "timeout_ms": 10000 },
    { "find": { "path_suffix": "/PlayButton" }, "verb": "activate" },
    { "wait_for": { "scene": "GlobeWorld", "player": true },
      "timeout_ms": 90000 }
  ],
  "expect": [
    { "trace_has": ["main_menu", "login", "lobby", "character_select", "world"] },
    { "state": "PLAYING" },
    { "player": { "present": true } },
    { "settings": { "camera_rotation_speed": 2.5 } },
    { "input": { "action": "move_left", "velocity_gt": 0.5 } }
  ],
  "cleanup": ["free_scene", "logout"]
}
```

### 5.1 Field contract

| Field | Meaning |
| --- | --- |
| `schema` | `synmergia.test/v1`; a loader refuses an unknown version by name |
| `id` | stable scenario id; the receipt filename is derived from it |
| `kind` | `journey`, `law`, `adversarial`, `a11y`, `data` |
| `surface` | `engine`, `web`, `gamestruct`, or an adapter name |
| `boot` | scene, project/feature settings, seed, fixtures; boot is explicit |
| `steps` | ordered `wait_for` / `find` + `verb` / `expect` rows |
| `expect` | final laws; each row names the law it proves |
| `timeout_ms` | whole-scenario cap; each wait has its own cap |
| `cleanup` | teardown rows (`free_scene`, `logout`, `unregister_fixture`) |
| `owner` / `tags` | routing and selection metadata |

`find` resolves intent to a stable handle. The resolved handle is printed in
the trace and used for the action. `act` by explicit `ui:` / `world:` handle
is also allowed when the scenario is deliberately pinning a surface. `index`,
`rect`, and "press at (x,y)" are not schema verbs.

### 5.2 Verdicts

| Verdict | Meaning | Exit |
| --- | --- | --- |
| `PASS` | every expectation observed | 0 |
| `FAIL` | a law broke, a required handle disappeared, or a wait timed out | 1 |
| `REFUSED` | the surface refused a retired/invalid action by design; the scenario expected that refusal | 0 when expected, otherwise `FAIL` |
| `SKIP` | an optional fixture/system is unavailable, with a named reason | 0, but reported |
| `BOUNDED` | adversarial pack only: accepted risk with `owner` + `bound` | 0 |
| `EXPLOITED` | adversarial pack only: the attack succeeded | 1 |

`REFUSED` is not a euphemism for a broken test. The guest-door receipt is the
model: `login_as_guest()` refuses by name, the scenario records `REFUSED`, and
the product law holds.

## 6. Runner and adapters

### Engine (Godot)

- A `--script` `SceneTree` loads one scenario module, boots its scene, and
  drains the scenario's steps on the main thread.
- `wait_for` polls `current_scene`, A11yService handles, or a named service
  predicate once per frame; it never blocks the tree.
- The scenario gets a bounded trace (`stage`, resolved handle, elapsed ms).
- Teardown frees the scene and clears fixtures; no `user://` identity is left
  behind (unique account ids, logout on cleanup).
- The existing `scripts/godot_test_runner.sh` remains THE runner. A future
  scenario loader can expand `test_*.gd` modules into the same runner; it must
  not create a second CI entrypoint.

### Web

The no-socket rule applies to the engine/handler layer. A web scenario uses
the in-page `window.SynmergiaAgent` bridge when the game is embedded; if it
must drive a real browser process, that is an explicit `surface: "web"`
adapter with its own transport note, not an engine test pretending to be
in-process. The scenario schema stays the same.

### Gamestruct

- Build a `Bridge` from one `observe()` snapshot (`buildBridge` /
  `doorNodes`), then use `agent.toolCatalog` / `toolCall` for actions.
- A gamestruct test profile may add the ordered `walkPlan` described in sec 4.
- The Synmergia adapter continues to reuse the door's handles unchanged.

## 7. Migration plan

### Landed in this slice

1. `game/tests/support/live_journey.gd` -- the shared account-to-world walk.
2. `test_splash_to_play` -- checks the trace stages, then camera/input.
3. `test_interaction_pipeline` -- waits for the booted NPC roster, then runs
   the real context actions.
4. `test_ui_alive` -- waits for the world and a live banker, then runs the
   panel/ESC battery.
5. `test_player_base` -- asserts the health mirror and landed/restored amounts.
6. `test_respawn_live` -- captures the completion beat, then asserts the
   settled surface law separately.

### Next

1. Add a small schema loader (`game/tests/support/scenario.gd`) that validates
   `schema`, resolves `find` to handles, and emits the trace/verdict.
2. Port the three journeys to schema rows, keeping `live_journey.gd` as the
   engine adapter underneath.
3. Port `test_player_base` and `test_respawn_live` to `law` scenarios with
   named expectations (`health_mirror`, `respawn_completion_beat`,
   `respawn_surface_law`).
4. Add `labs/test-ledger.json` (last verdict per scenario) and a CI diff gate:
   fail only on a new `FAIL`/`EXPLOITED`, or a `PASS` -> `FAIL` regression.
   Accepted `BOUNDED` rows require `owner` and `bound`.
5. Propose `walkPlan` / `findNode` to the gamestruct lane; do not fork the
   package in this repo.

### Later

- Adversarial engine packs modeled on crashtest: hostile input, forged
  handles, replayed actions, unauthorized inventory/gold mutations, all
  in-process with `REFUSED`/`EXPLOITED` verdicts.
- A11y pack: every interactive node has a name, a verb, and a stable handle;
  the same walk is a screen-reader traversal.
- A web adapter that reuses the scenario rows against `window.SynmergiaAgent`.

## 8. Guardrails

- No sockets in engine scenarios. The `AgentDoor` is tested by its own
  transport receipt, not by booting a journey.
- No test-only login path, guest bypass, or direct state poke that skips the
  real signal/verb. `live_journey` presses buttons and writes fields through
  A11yService.
- No fixed sleep as a synchronization primitive. `await process_frame` is
  allowed for a frame boundary; a scenario waits on a named predicate.
- No pixel/rect/index action in a schema row. `rect` is for pointer humans and
  visual review only.
- No raw-formula assertion when the test owns a mirror or invariant. Test the
  invariant, and put the formula in its own focused unit receipt.
- No post-settle comparison of a completion signal unless the test explicitly
  waits for the settle and says so. Compare at the beat the signal names.
- No silent skip. `SKIP` and `REFUSED` carry a reason.
- Do not add a `class_name` to a test helper or an autoload; tests preload
  helpers to stay script-mode safe.

## 9. Verification

Current receipts on staging (`f6cf50a9`):

```text
test_player_base          PASS   32 checks, 0 failed
test_interaction_pipeline PASS   28 passed, 0 failed
test_respawn_live         PASS   11 passed, 0 failed
test_splash_to_play       PASS   14 passed, 0 failed
test_ui_alive             PASS   34 passed, 0 failed
```

Run:

```bash
godot --headless --path game --import
sh scripts/godot_test_runner.sh test_player_base test_interaction_pipeline \
  test_respawn_live test_splash_to_play test_ui_alive
```

The next gate is the full `DEFAULT_SET`, then `--all`. A scenario is not
green because the process exited 0; its named expectations and trace must
show the law it claims.

## 10. Non-goals

- No second test runner, second handle namespace, or second protocol.
- No gamestruct fork or vendored MCP projection.
- No live-network browser test disguised as an engine test.
- No replacement of focused unit receipts with journey receipts. The journey
  proves integration; the unit receipt proves the formula or state machine.
- No retry-until-green loop. A timeout is a failure with a trace.
