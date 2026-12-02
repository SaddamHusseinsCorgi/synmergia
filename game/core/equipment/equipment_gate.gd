## EquipmentGate - the stateful transition gate.
##
## The law says what a legal SNAPSHOT is; this gate says whether the
## transition from the current snapshot to the proposed one is allowed, and
## records hand-hotswap history. One gate lives per InventoryComponent so a
## detached bag, an enemy body, and a player all obey the same law.
##
## The gate is deliberately transport-agnostic: a future shard authority can
## instantiate it with the same EquipmentRuleData and feed it server-side
## snapshots. Reporting/escalation belongs to InventoryComponent/AntiCheat,
## not to this pure-ish state machine.
extends RefCounted
class_name EquipmentGate

const Law = preload("res://core/equipment/equipment_law.gd")
const Rules = preload("res://core/schemas/equipment_rule_data.gd")

var player_id: String = ""
var rules: Rules = null

var _history: Array = []
var _last_hand: String = ""
var _last_posture: String = Law.POSTURE_UNARMED
var _last_transition_ms: int = 0
var _transitions: int = 0
var _mutation_depth: int = 0
var _last_rejection: Dictionary = {}
var _resets: int = 0


func _init(p_player_id: String = "", p_rules: Rules = null) -> void:
	player_id = p_player_id
	rules = p_rules if p_rules != null else Rules.new()


func set_player_id(value: String) -> void:
	player_id = value


func configure(p_rules: Rules) -> void:
	rules = p_rules if p_rules != null else Rules.new()


## A reentrant call (a signal listener trying to equip during an equip) is a
## timing/state glitch, not a second legal action. The depth guard makes the
## mutation window explicit and rejects nested transitions.
func begin_mutation() -> void:
	_mutation_depth += 1


func end_mutation() -> void:
	_mutation_depth = maxi(0, _mutation_depth - 1)


func is_mutating() -> bool:
	return _mutation_depth > 0


## Evaluate a proposed post-state without mutating anything. This is the
## single admission point for live equip, direct grants, and unequip.
func evaluate(before: Dictionary, after: Dictionary, capacity: Resource, reason: String = "equip", now_ms: int = -1) -> Dictionary:
	if _mutation_depth > 0:
		return _deny("reentrant_transition", "an equip transition is already mutating this bag", reason, now_ms, true)

	# The gate is an invariant boundary, not just a proposed-state filter. A
	# bag that was already glitched (external dictionary write, data edit, or
	# a partial prior mutation) cannot be laundered into legality by a new
	# equip; the illegal preexisting state is itself a suspicious finding.
	var before_state := Law.validate_state(before, capacity)
	if not bool(before_state.get("ok", false)):
		var prior: Dictionary = before_state.get("violations", [{}])[0]
		return _deny(
			"preexisting_invalid_state",
			"current equipment state is illegal: %s" % str(prior.get("reason", "unknown")),
			reason,
			now_ms,
			true,
			{"state": before_state, "cause": str(prior.get("code", ""))}
		)

	var state := Law.validate_state(after, capacity)
	if not state.get("ok", false):
		var first: Dictionary = state.get("violations", [{}])[0]
		var violation: Dictionary = first.duplicate(true)
		violation["reason_code"] = reason
		violation["state"] = state
		violation["suspicious"] = bool(first.get("suspicious", false))
		return violation

	var now := _now(now_ms)
	var before_hand := Law.hand_fingerprint(before)
	var after_hand := Law.hand_fingerprint(after)
	if bool(rules.block_hotswap) and before_hand != after_hand:
		_prune_history(now)
		if int(rules.max_hand_swaps) > 0 and _history.size() >= int(rules.max_hand_swaps):
			return _deny(
				"hotswap_burst",
				"too many hand changes inside %d ms" % int(rules.hand_window_ms),
				reason,
				now,
				true,
				{"window_ms": int(rules.hand_window_ms), "max": int(rules.max_hand_swaps), "count": _history.size()}
			)
		if int(rules.min_hand_hold_ms) > 0 and _last_transition_ms > 0 \
				and now - _last_transition_ms < int(rules.min_hand_hold_ms):
			return _deny(
				"hotswap_hold",
				"hand change is inside the %d ms hold floor" % int(rules.min_hand_hold_ms),
				reason,
				now,
				true,
				{"hold_ms": int(rules.min_hand_hold_ms), "elapsed_ms": now - _last_transition_ms}
			)

	return {
		"ok": true,
		"code": "",
		"reason": "",
		"reason_code": reason,
		"posture": state.get("posture", Law.POSTURE_UNARMED),
		"fingerprint": state.get("fingerprint", ""),
		"suspicious": false,
	}


## Record a transition that actually committed. Only hand changes enter the
## hotswap window; rings, cloaks, helms, breathers, and tablets do not.
func commit(before: Dictionary, after: Dictionary, reason: String = "equip", now_ms: int = -1) -> void:
	var now := _now(now_ms)
	var before_hand := Law.hand_fingerprint(before)
	var after_hand := Law.hand_fingerprint(after)
	var after_posture := Law.posture_of(after)
	if before_hand != after_hand:
		_history.append({
			"time": now,
			"posture": after_posture,
			"hand": after_hand,
			"reason": reason,
		})
		_last_transition_ms = now
	_transitions += 1
	_last_hand = after_hand
	_last_posture = after_posture
	_last_rejection = {}
	_prune_history(now)


## Forced administrative clears (full-loot strips, GM repair) are not player
## hotswap actions. They still reset the baseline so a later hand change
## cannot be judged against a stale pre-strip snapshot.
func commit_forced(after: Dictionary, reason: String = "forced") -> void:
	_transitions += 1
	_last_hand = Law.hand_fingerprint(after)
	_last_posture = Law.posture_of(after)
	_last_transition_ms = _now(-1)
	_last_rejection = {}
	_history.clear()


func reset(equipment: Dictionary = {}) -> void:
	_history.clear()
	_last_hand = Law.hand_fingerprint(equipment)
	_last_posture = Law.posture_of(equipment)
	_last_transition_ms = 0
	_transitions = 0
	_last_rejection = {}
	# A reset is a full baseline replacement (load, forced wipe, sanitizer).
	# It also releases a guard that a prior hard error left stuck.
	_mutation_depth = 0
	_resets += 1


func last_rejection() -> Dictionary:
	return _last_rejection.duplicate(true)


func snapshot() -> Dictionary:
	return {
		"player_id": player_id,
		"posture": _last_posture,
		"hand_fingerprint": _last_hand,
		"transitions": _transitions,
		"resets": _resets,
		"history": _history.duplicate(true),
		"mutating": _mutation_depth > 0,
		"last_rejection": _last_rejection.duplicate(true),
	}


func history() -> Array:
	return _history.duplicate(true)


func _prune_history(now: int) -> void:
	if int(rules.hand_window_ms) <= 0:
		_history.clear()
		return
	var cutoff := now - int(rules.hand_window_ms)
	_history = _history.filter(func(entry: Dictionary) -> bool:
		return int(entry.get("time", 0)) > cutoff
	)


func _now(now_ms: int) -> int:
	return now_ms if now_ms >= 0 else Time.get_ticks_msec()


func _deny(code: String, reason: String, reason_code: String, now_ms: int, suspicious: bool = false, extra: Dictionary = {}) -> Dictionary:
	var verdict := {
		"ok": false,
		"code": code,
		"reason": reason,
		"reason_code": reason_code,
		"posture": _last_posture,
		"fingerprint": "",
		"suspicious": suspicious or Law.is_suspicious_code(code),
		"time": _now(now_ms),
	}
	for key in extra.keys():
		verdict[key] = extra[key]
	_last_rejection = verdict.duplicate(true)
	return verdict
