# PRD: Generic Security Gates (Second Gate)

Status: implemented on `feat/equipment-vocabulary-tablets`, uncommitted.
Owner: equipment/security code lane.
Companions: `labs/prd-equipment-law.md`, `labs/prd-combat.md`.
Data/engine boundary: `labs/data-engine-separation.md` (security-gate census).

## 1. The finding

The equipment lane already had a good local law:

- `EquipmentLaw` validates a whole equipment snapshot (slot identity, hand posture,
  duplicate instances, unique ids, cross-slot laundering).
- `EquipmentGate` keeps the local hotswap window and reentrancy score.
- `InventoryComponent` performs one atomic mutation and reports structural
  refusals to `AntiCheatService`.

That law is not enough game-wide. During the equipment review we found the same
shape on several independent services:

1. `QoSService` has a per-player, per-action token bucket. It does not share
   budget across actions. A macro can alternate `combat`, `trade`, `party` and
   `item_action` calls and stay under every individual bucket.
2. `SecurityService.check_item_duplication` tracks creations per item id for
   one minute. Rotating item ids evades the local count.
3. `PermissionManager` has a local 30-per-minute admin counter but no
   role-tiered second book. A path that reaches an admin operation around
   `execute_secured` has no shared envelope.
4. `AppFirewall` tracks failed attempts per IP. Its window is local to that
   class and cannot be shared with another authentication surface.
5. `RulesEngine` is intentionally pure and has no runtime state. It cannot
   answer "has this caller done this too often?" by itself.
6. `AntiCheatService` has an equipment transition book but no generic gate
   book for QoS, security checks, admin operations or failed attempts.

The first thing a hostile client will do is flood a cheap action, then rotate
verbs or call sites to avoid the one local counter. The generic gate is the
cross-cutting second layer that makes every surface answer the same question
with the same state model.

## 2. Design

Three small pieces, no service-to-service imports:

```text
game/core/schemas/gate_rule_data.gd     data schema (one .tres per surface)
game/core/security/gate_keeper.gd      pure stateful rolling-window admission
game/core/services/gate_service.gd     autoload: data resolution + AntiCheat
game/data/security/gates/*.tres         authored policy, no code changes
```

`GateService` is an autoload and intentionally has no `class_name` (AGENTS
autoload rule). `GateKeeper` is a `RefCounted` with no autoload and no
`class_name` collision with the service.

### 2.1 Rule resolution

For `(scope, action)`:

1. exact `scope|action`
2. `scope|*`
3. `*|action`
4. `*|*`
5. built-in no-op default

Unknown actions fail open. This is deliberate: a new action must not become
unusable because a `.tres` was forgotten. Once a record exists, that record is
authoritative and its `block` flag decides whether a refusal is enforced or
only observed.

The generic data family is `game/data/security/gates/`, **not**
`game/data/gates/`. `data/gates/` is the WardGateData admin-key registry. The
two families must never be merged or interpreted by each other.

### 2.2 Admission model

`GateKeeper.admit(now_ms, role_level, cost_override)` applies:

- rolling window (`window_ms`) with weighted event cost;
- optional minimum interval (`min_interval_ms`);
- role cap override from `role_limits`;
- `block = false` for observation-only rollout;
- `retry_after_ms` on a refusal;
- `suspicious` only when a blocking rule refuses;
- snapshot/reset/last-rejection for diagnostics.

A refused event is not recorded; an observed over-limit event is recorded so
operators can measure pressure. The keeper never emits signals and never reads
autoloads, so a future per-shard replica can drive it directly.

### 2.3 Roles

Role floors are data keys: `0`, `10`, `50`, `100`, `200` (PermissionManager
levels). The highest floor at or below the caller's level wins. Role levels
must come from a server-side authority (`PermissionManager`), never from a
client packet. Unknown roles use the base cap.

QoS resolves the caller's level from `PermissionManager` inside
`_rate_limit_impl`; the client never supplies it. With no PermissionManager
available the role is unknown and the base cap applies. `PermissionManager`
uses the same source for its admin gate. `SecurityService` is still the
placeholder level authority, so elevated floors activate when it starts
returning real account levels; the receipt seeds the PermissionManager cache
to prove the QoS path in the meantime.

### 2.4 Verdict shape

Every admission returns a dictionary with:

```text
ok, blocked, code, rule_id, scope, action, limit, used, cost,
window_ms, min_interval_ms, over_limit, retry_after_ms,
suspicious, priority, time, subject_id, gate_scope, gate_action, gate_key
```

Codes: `gate_allowed`, `gate_observed`, `gate_window`, `gate_interval`,
`gate_no_subject`, `gate_no_action`.

## 3. Data catalog

Authored records in `game/data/security/gates/`:

| id | scope/action | window | cap | intent |
| --- | --- | ---: | ---: | --- |
| `gate_global_default` | `*` / `*` | - | - | no-op fallback |
| `gate_qos_default` | `qos` / `*` | 1000 ms | - | open QoS fallback |
| `gate_qos_chat` | `qos` / `chat` | 1000 ms | 12 | chat flood after token bucket |
| `gate_qos_combat` | `qos` / `combat` | 1000 ms | 30 | reentrant/forged cast loop |
| `gate_qos_trade` | `qos` / `trade` | 1000 ms | 8 | trade request spam |
| `gate_qos_party` | `qos` / `party` | 1000 ms | 4 | invite loops |
| `gate_qos_guild` | `qos` / `guild` | 1000 ms | 8 | guild action loops |
| `gate_qos_inventory_transfer` | `qos` / `inventory_transfer` | 1000 ms | 30 | dupe/launder bulk movement |
| `gate_qos_gold_transfer` | `qos` / `gold_transfer` | 1000 ms | 20 | currency movement |
| `gate_qos_inventory_trade` | `qos` / `inventory_trade` | 1000 ms | 20 | bilateral swap hammering |
| `gate_qos_item_action` | `qos` / `item_action` | 1000 ms | 20 | item verb rotation |
| `gate_security_item_creation` | `security` / `item_creation` | 60000 ms | 120 | all-item creation envelope |
| `gate_security_equipment_transition` | `security` / `equipment_transition` | 1000 ms | 12 | second hotswap envelope |
| `gate_security_failed_attempt` | `security` / `failed_attempt` | 300000 ms | 5 | shared auth/IP envelope |
| `gate_admin_command` | `admin` / `command` | 60000 ms | 30 | role-tiered admin book |

Caps are intentionally above the normal local rate for most surfaces. The gate
is a second envelope, not a replacement for the local law. Lower a cap in data
when a surface needs stricter enforcement; no code change is required.

## 4. Integration points

### QoS

`game/core/autoload/qos_service.gd` resolves the caller's server-side level
from `PermissionManager` and calls `GateService.admit(player_id, "qos",
action_type, 1, role_level)` before consuming a token bucket token. On refusal
it emits the existing `rate_limited` signal and dispatches the existing
RATE_LIMITED notification. The token bucket remains the local first gate; the
generic book is the cross-call second check, and its role floors read the same
server-side authority as the admin gate.

### Security and RulesEngine

`SecurityService` registers a `gate_check` rule as `PREDICATE_GATED` and owns
the predicate. The predicate calls `GateService.admit` from the frame context;
`RulesEngine` stays pure. `SecurityService.check_gate()` is the public boolean
seam. `check_item_duplication()` now asks for `security/item_creation` before
its local per-item counter, so item-id rotation has an all-items ceiling.

### Equipment

`InventoryComponent._gate_equipment_transition()` asks for
`security/equipment_transition` after the local `EquipmentGate` succeeds and
before any mutation. The local structural law remains first; the generic book
is the second envelope and the AntiCheat path is shared with every other gate.
Detached inventories with an empty owner are unconfigured and fail open.

### Roles / admin

`PermissionManager.execute_secured()` runs its local rate check first, then
asks for `admin/command` with `get_player_level(admin_id)`. The role floors are
data: 30 for moderators, 60 for admins, 120 for owners. A refusal returns
`GATE_RATE_LIMITED` with `retry_after_ms` and is denied in the audit log.

### AntiCheat

`AntiCheatService` owns a generic book:

- `record_gate_event(subject_id, event)` with a 10 s / 200 event window;
- `record_gate_violation(subject_id, evidence, cheat_type, delta, confidence)`;
- `get_gate_history()`, `get_gate_violation_count()`;
- report fields `gate_events` and `gate_violations`;
- `unregister_player()` clears the book.

Equipment refusals now delegate to the generic path while preserving the
existing `equip_gate` cheat type, 0.20 suspicion delta and 0.80 confidence.

### AppFirewall

`AppFirewall.record_failed_attempt()` asks for `security/failed_attempt` for
`ip:<address>` before its local per-IP append. The local threshold remains the
first line; the shared record is ready for another auth surface to reuse.

## 5. Security posture

- Configured rules are fail-closed when `block = true`. Unknown actions fail
  open so rolling out a gate cannot break a surface that has no record.
- Role levels are server-side and sourced from PermissionManager. No client
  quantity is used as a role.
- `.tres` records are resources, not runtime authority. A client cannot
  install a rule; `install_rule()` is a server/test seam.
- The gate does not replace structural validation, atomic inventory mutation,
  local token buckets, login lockout or the WardGateData admin-key registry.
- Gate refusals are not silently swallowed: `GateService` emits
  `gate_rejected`, QoS dispatches its normal notification, admin operations
  are audit-denied, and suspicious refusals join AntiCheat.
- Subject keys are namespaced by scope and action in the gate dictionary, so
  a player id cannot collide with an IP key.

## 6. Extension recipe for other agents

1. Author a `GateRuleData` record in `game/data/security/gates/`. Keep the
   filename equal to the id and start with `gate_`.
2. Call `GateService.admit(subject_id, scope, action, cost, role_level,
   context)` at the authoritative mutation boundary, after the local law and
   before state changes.
3. Pass a stable subject: player id for player actions, `ip:<address>` for
   network attempts, account id for login surfaces.
4. Pass a server-derived role level when the surface has one; otherwise leave
   `-1` and document that the role floors are dormant.
5. Add the refusal to the surface's existing user-facing path. Do not invent a
   second notification pipeline.
6. Add a focused test to `game/tests/test_gate_service.gd` (or a new
   `test_<surface>_gate.gd`) with a unique scope/action pair and cleanup.
7. If the surface is not ready for enforcement, author the record with
   `block = false`; observe and report, then flip the data field later.

Do not:

- add a `class_name` to `GateService`;
- put generic gate records in `data/gates/`;
- import game services into `RulesEngine`;
- use a client-supplied role level;
- make unknown actions fail closed by default.

## 7. Verification

- `game/tests/test_gate_service.gd`: schema role floors, keeper window,
  observation, interval, weighted cost, data resolution, subject reset,
  role-aware QoS, RulesEngine/SecurityService, AntiCheat book.
- `test_equipment_law`: local structural law and the new generic equipment
  envelope remain compatible.
- `test_data_naming_lint`: new `gate_*` filename/id convention, no phantom
  fields.
- `test_autoload_audit`: GateService has no `class_name` collision.
- `test_notification_frame`: QoS rate-limit dispatch still works with the
  second gate in the path.
- Existing QoS/services tests: unknown actions use the no-op default.

## 8. Deliberate follow-ups (not in this PR)

- A per-shard adapter for `GateKeeper` (the state is deliberately portable).
- Shared state across shards for admin and login gates; this PR is a
  per-process second gate, not a distributed rate limiter.
- Persisting gate violation history beyond the in-memory AntiCheat book.
- Wiring remaining auth surfaces (LoginService, NetworkManager) to
  `security/failed_attempt` beyond AppFirewall.

These are follow-ups because they change cross-process semantics. The current
work is designed to be merge-safe without them.
