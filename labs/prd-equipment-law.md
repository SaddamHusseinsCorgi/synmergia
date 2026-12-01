# Equipment Law and Transition Gate

Status: implemented on `feat/equipment-vocabulary-tablets`.

## 1. The problem

Equipment legality was split across per-call predicates: hand layout in one
method, capacity in another, load migration in a third, and anti-cheat nowhere.
That shape invites drift: every new caller can forget one predicate, and a
timing/reentrancy path can mutate slots between the check and the write. A
cross-slot block must be a property of the EQUIPMENT STATE, not a patch on each
item or each UI button.

## 2. Four layers

| Layer | File | Owns |
|---|---|---|
| Slot vocabulary | `core/schemas/equipment_slots.gd` | One list of ring/amulet/belt/cloak lanes and fixed slot ids. Component, law, preview and capacity read it. |
| Structural law | `core/equipment/equipment_law.gd` | Pure `can_place()` and `validate_state()` for one snapshot. No mutation, no time, no service dependency. |
| Transition gate | `core/equipment/equipment_gate.gd` | Per-bag `evaluate(before, after)`, hand-hotswap history, reentrancy guard, reset/snapshot. |
| Tuning record | `core/schemas/equipment_rule_data.gd`, `data/balance/equipment_rules.tres` | Hotswap window, maximum hand swaps, optional hold floor, report toggle. Structural identity is NOT tunable. |

`InventoryComponent` owns one gate per bag. `equip_item`, `equip_direct` and
`unequip_item` route through `evaluate()`; `from_dict` uses the same pure law
through its sanitizer; `strip_equipment_for_loot()` is one atomic forced
transition so a stale per-slot loop cannot drop the same off-hand item twice.

## 3. The hand state machine

```
unarmed
shield_only                 (no main hand, any shield in off)
one_handed
one_handed_wrist
one_handed_shield
dual_wield                  (one one-hander + one non-shield one-hander)
two_handed
two_handed_wrist            (2H + wrist shield only)
invalid                     (everything else)
```

Hard rules:

- `HEAD` accepts armor only.
- `BREATHER` accepts only `is_breather()`.
- `TABLET` accepts only `is_tablet()`.
- A fixed item must occupy its authored slot; a one-hander may also occupy
  `OFF_HAND` when the main hand is a one-hander.
- A two-hander permits only an empty off hand or a wrist shield.
- A normal shield is legal alone or beside a one-hander.
- An off-hand weapon requires a one-hander in the main hand; a non-weapon,
  non-shield item cannot ride in the hand at all.
- A family item must stay in its family and inside the authored lane count.
- No item instance may occupy two slots; a `unique` item id cannot be
  equipped twice.

## 4. Atomic transition

Every live mutation follows the same order:

1. Snapshot `before` and validate it as an invariant; an already-illegal
   state is refused as `preexisting_invalid_state` rather than laundered.
2. Build `proposed` by replacing/erasing exactly one slot.
3. `EquipmentGate.evaluate(before, proposed, capacity, reason)`.
4. If refused, return false and leave `_equipment` and bag untouched.
5. Move the replaced item to the bag (or restore the new bag item on failure).
6. Assign `_equipment = proposed` once.
7. Commit gate history, emit equip signals, recompute stats.
8. End the mutation guard.

The mutation guard rejects nested equip calls. This closes the timing/glitch
class where a signal listener tries to equip during another equip.

## 5. Hotswap policy

The gate fingerprints only the two hand slots. Accessory/armor/tablet churn is
not a weapon swap and does not consume the budget.

- Default: at most `4` hand changes in a rolling `1000 ms` window.
- `min_hand_hold_ms` defaults to `0`; a shard/event can raise it.
- The fifth change is refused with `hotswap_burst` before any mutation.
- A successful swap records one history entry. Loading a save resets the
  baseline; full-loot/GM strips reset it too.

## 6. Anti-cheat and extension seam

`InventoryComponent._report_equip_verdict()` emits
`equip_transition_rejected` for every refusal. Only `suspicious` verdicts cross
into `AntiCheatService.record_equip_violation()`:

- cross-layer identity (`head_identity`, `breather_identity`, `tablet_identity`)
- wrong family / unknown slot / duplicate instance / duplicate unique
- a preexisting illegal state that a new equip would otherwise launder
- reentrant transition, hotswap burst, hotswap hold

Normal UI refusals (for example "2H + full shield") stay local and do not raise
suspicion. Suspicious findings join the existing `cheat_detected` ->
`SecurityService` -> `AutoResponseService` chain. Successful transitions go
into `AntiCheatService.record_equip_transition()` as an audit history, separate
from combat action-rate heuristics.

`EquipmentGate` is transport-agnostic. A future authoritative shard can
instantiate it with the shard's `EquipmentRuleData`, feed server snapshots, and
reuse `EquipmentLaw` unchanged. The current game has no inventory RPC; the
component is the source of truth, and the gate is already the single admission
point if one is added.

## 7. Acceptance evidence

`game/tests/test_equipment_law.gd` covers:

- every hand posture, including 2H + normal shield rejection and 2H + wrist
  acceptance;
- HEAD/BREATHER/TABLET cross-layer rejection, capacity lanes, unknown slots,
  duplicate instances and duplicate unique ids;
- default lane fill and gate hotswap bursts, accessory churn exemption and
  reentrant rejection;
- atomic component rollback for 2H-over-shield and main-hand unequip under a
  one-handed off hand;
- a preexisting illegal hand state is refused as suspicious before a new
  equip can make it look legal;
- component rule override (`equipment_rules_override`) and an AntiCheat
  suspicion increase on a suspicious cross-slot attempt;
- protected gear surviving a full-loot strip while the unprotected drop is
  returned exactly once.

The data naming lint, item catalog, equipment capacity, power, vocabulary,
dual-wield, fresh-kit, wallet-row, deep-economy and combat-resist suites remain
part of the focused battery.
