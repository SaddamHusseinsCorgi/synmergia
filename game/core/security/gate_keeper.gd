## GateKeeper - one subject's stateful admission book for one gate rule.
##
## GateService owns the lifetime of these objects. The keeper is deliberately
## pure state plus time: it records no nodes, emits no signals and never reads
## autoloads, so a test or a future per-shard replica can drive it directly.
##
## Invariants:
##   - an event is recorded only when it is admitted (or observed in
##     non-blocking mode), never when a blocking rule refuses it;
##   - a rule with max_events == 0 has no window cap;
##   - a rule with window_ms == 0 has no rolling history;
##   - a role floor override is resolved before the cap is compared.
extends RefCounted
class_name GateKeeper

var rule: GateRuleData = null

var _events: Array = []
var _last_admit_ms: int = 0
var _has_admit: bool = false
var _last_seen_ms: int = 0
var _total_admitted: int = 0
var _total_observed: int = 0
var _total_rejected: int = 0
var _last_rejection: Dictionary = {}


func _init(p_rule: GateRuleData = null) -> void:
	if p_rule == null:
		rule = GateRuleData.new()
	else:
		rule = p_rule


## Install a new rule and wipe the subject's history. GateService calls this
## when a live install replaces the rule object.
func configure(p_rule: GateRuleData) -> void:
	rule = p_rule
	reset()


## Try to admit one event. `now_ms` is injectable for deterministic tests;
## pass -1 for the engine clock. `cost_override` lets an action charge more
## than the record's default (for example a bulk trade).
func admit(now_ms: int = -1, role_level: int = -1, cost_override: int = -1) -> Dictionary:
	var now: int = now_ms
	if now < 0:
		now = Time.get_ticks_msec()
	var cost: int = cost_override
	if cost < 1:
		cost = rule.cost
	var limit: int = rule.limit_for_role(role_level)
	_last_seen_ms = now
	_prune(now)

	var used_before: int = _used_cost()
	var interval_violation: bool = false
	if rule.min_interval_ms > 0 and _has_admit:
		interval_violation = now - _last_admit_ms < rule.min_interval_ms
	var window_violation: bool = limit > 0 and used_before + cost > limit
	var over: bool = interval_violation or window_violation

	var retry_after: int = _retry_after(now, used_before, cost, limit, interval_violation, window_violation)
	var verdict := _make_verdict(now, used_before, cost, limit, over, interval_violation, window_violation, retry_after)

	if not over:
		_record(now, cost)
		_total_admitted += 1
		_last_admit_ms = now
		_has_admit = true
		verdict["used"] = used_before + cost
		return verdict

	_last_rejection = verdict.duplicate(true)
	if rule.block:
		_total_rejected += 1
		return verdict

	# Observation mode: record the pressure so an operator can see how often
	# the rule would have refused, but never refuse this caller.
	_observed(now, cost)
	_total_observed += 1
	verdict["ok"] = true
	verdict["blocked"] = false
	verdict["code"] = "gate_observed"
	verdict["used"] = used_before + cost
	return verdict


func reset() -> void:
	_events.clear()
	_last_admit_ms = 0
	_has_admit = false
	_last_seen_ms = 0
	_total_admitted = 0
	_total_observed = 0
	_total_rejected = 0
	_last_rejection.clear()


func last_rejection() -> Dictionary:
	return _last_rejection.duplicate(true)


func last_seen_ms() -> int:
	return _last_seen_ms


func is_stale(now_ms: int, ttl_ms: int) -> bool:
	if _last_seen_ms <= 0:
		return true
	return now_ms - _last_seen_ms > ttl_ms


func snapshot() -> Dictionary:
	return {
		"rule_id": rule.id,
		"scope": rule.scope,
		"action": rule.action,
		"window_ms": rule.window_ms,
		"limit": rule.max_events,
		"used": _used_cost(),
		"events": _events.size(),
		"admitted": _total_admitted,
		"observed": _total_observed,
		"rejected": _total_rejected,
		"last_rejection": _last_rejection.duplicate(true),
	}


func _record(now: int, cost: int) -> void:
	_events.append({"time": now, "cost": cost})
	_prune(now)


func _observed(now: int, cost: int) -> void:
	_record(now, cost)
	_last_admit_ms = now
	_has_admit = true


func _prune(now: int) -> void:
	if rule.window_ms <= 0:
		_events.clear()
		return
	var cutoff: int = now - rule.window_ms
	_events = _events.filter(func(event: Dictionary) -> bool:
		return int(event.get("time", 0)) > cutoff
	)


func _used_cost() -> int:
	var total: int = 0
	for event in _events:
		total += int(event.get("cost", 1))
	return total


## How long until one more event of this cost would fit, or 0 when the rule
## has no time-based constraint.
func _retry_after(now: int, used: int, cost: int, limit: int, interval_violation: bool, window_violation: bool) -> int:
	var retry: int = 0
	if interval_violation:
		retry = maxi(retry, rule.min_interval_ms - (now - _last_admit_ms))
	if window_violation and rule.window_ms > 0 and limit > 0:
		var freed: int = 0
		for event in _events:
			freed += int(event.get("cost", 1))
			if used + cost - freed <= limit:
				retry = maxi(retry, int(event.get("time", now)) + rule.window_ms - now)
				break
		if retry <= 0:
			retry = rule.window_ms
	return maxi(0, retry)


func _make_verdict(now: int, used: int, cost: int, limit: int, over: bool, interval_violation: bool, window_violation: bool, retry_after: int) -> Dictionary:
	var blocked: bool = over and rule.block
	var code := "gate_allowed"
	if blocked:
		if interval_violation:
			code = "gate_interval"
		else:
			code = "gate_window"
	elif over:
		code = "gate_observed"
	return {
		"ok": not blocked,
		"blocked": blocked,
		"code": code,
		"rule_id": rule.id,
		"scope": rule.scope,
		"action": rule.action,
		"limit": limit,
		"used": used,
		"cost": cost,
		"window_ms": rule.window_ms,
		"min_interval_ms": rule.min_interval_ms,
		"over_limit": over,
		"retry_after_ms": retry_after,
		"suspicious": blocked and rule.suspicious,
		"priority": rule.qos_priority,
		"time": now,
	}
