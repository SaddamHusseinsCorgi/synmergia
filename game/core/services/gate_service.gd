## GateService - the generic, game-wide second security gate.
##
## This autoload is intentionally NOT given a class_name: the autoload name is
## the global identifier (AGENTS.md autoload rule). It resolves GateRuleData
## records from DataService, owns one GateKeeper per (subject, scope, action)
## and routes refusals into AntiCheatService.
##
## Consumers:
##   QoS._rate_limit_impl       -> qos/<action>
##   SecurityService.check_gate -> security/<action> through RulesEngine
##   PermissionManager          -> admin/command with the caller's role level
##   AppFirewall                -> security/failed_attempt for an IP
##
## Unknown actions fail open. A configured rule owns its policy: block,
## observe, suspicious, escalate, audit and role floors all live in the .tres.
extends Node

signal gate_admitted(subject_id: String, scope: String, action: String, verdict: Dictionary)
signal gate_rejected(subject_id: String, scope: String, action: String, verdict: Dictionary)

const GateKeeperScript = preload("res://core/security/gate_keeper.gd")
const GateRuleScript = preload("res://core/schemas/gate_rule_data.gd")

## Stale bookkeeping. A subject that has not touched a gate for five minutes
## is disposable; a flood cannot grow the dictionary forever.
const GATE_CLEANUP_TTL_MS: int = 300000
const GATE_CLEANUP_INTERVAL_SEC: float = 60.0

var _rules: Dictionary = {}
var _gates: Dictionary = {}
var _gate_meta: Dictionary = {}
var _default_rule: GateRuleData = null
var _admissions: int = 0
var _rejections: int = 0
var _cleanup_timer: Timer = null


func _init() -> void:
	_default_rule = GateRuleScript.new()
	_default_rule.id = "gate_default"
	_default_rule.display_name = "Default security gate"
	_default_rule.scope = "*"
	_default_rule.action = "*"
	_default_rule.window_ms = 0
	_default_rule.max_events = 0
	_default_rule.block = false
	_default_rule.suspicious = false
	_default_rule.escalate = false
	_default_rule.audit = false


func _ready() -> void:
	reload_from_data()
	_setup_cleanup_timer()


## Install a runtime rule. Returns false for an invalid record. Installing
## over a live (scope, action) pair resets that pair's subjects because the
## meaning of their history just changed.
func install_rule(p_rule: GateRuleData) -> bool:
	if p_rule == null or not p_rule.is_valid():
		return false
	var key: String = p_rule.rule_key()
	_clear_gates_for(p_rule.scope, p_rule.action)
	_rules[key] = p_rule
	return true


## Remove a runtime rule. Unknown pairs are a no-op.
func uninstall_rule(scope: String, action: String) -> void:
	_rules.erase("%s|%s" % [scope, action])
	_clear_gates_for(scope, action)


## Re-read data/security/gates. DataService is loaded before this autoload.
func reload_from_data() -> void:
	_rules.clear()
	_gates.clear()
	_gate_meta.clear()
	var ds: Node = _r_dataservice()
	if ds == null or not ds.has_method("get_security_gate_rules"):
		return
	var loaded: Dictionary = ds.get_security_gate_rules()
	for raw_key in loaded.keys():
		var loaded_rule: Variant = loaded[raw_key]
		if loaded_rule is GateRuleData and loaded_rule.is_valid():
			_rules[loaded_rule.rule_key()] = loaded_rule


## Resolve a rule with exact -> scope wildcard -> action wildcard -> global
## wildcard. An unconfigured pair gets a no-op default, never a null.
func get_rule(scope: String, action: String) -> GateRuleData:
	var exact: Variant = _rules.get("%s|%s" % [scope, action])
	if exact is GateRuleData:
		return exact
	var scope_wild: Variant = _rules.get("%s|*" % scope)
	if scope_wild is GateRuleData:
		return scope_wild
	var action_wild: Variant = _rules.get("*|%s" % action)
	if action_wild is GateRuleData:
		return action_wild
	var global_wild: Variant = _rules.get("*|*")
	if global_wild is GateRuleData:
		return global_wild
	return _default_rule


func get_all_rules() -> Dictionary:
	return _rules.duplicate()


## Ask the gate for one event. This is the only public admission verb.
## Passing -1 for now_ms uses the engine clock; role_level -1 means unknown.
func admit(subject_id: String, scope: String, action: String, cost: int = 1,
		role_level: int = -1, context: Dictionary = {}, now_ms: int = -1) -> Dictionary:
	if subject_id.strip_edges().is_empty():
		return _no_subject_verdict(scope, action)
	if action.strip_edges().is_empty():
		return _no_action_verdict(subject_id, scope)

	var now: int = now_ms
	if now < 0:
		now = Time.get_ticks_msec()
	var rule: GateRuleData = get_rule(scope, action)
	var key: String = "%s|%s|%s" % [subject_id, scope, action]
	var gate: GateKeeper = _gates.get(key)
	if gate == null:
		gate = GateKeeperScript.new(rule)
		_gates[key] = gate
		_gate_meta[key] = {"subject_id": subject_id, "scope": scope, "action": action}
	elif gate.rule != rule:
		gate.configure(rule)

	var verdict: Dictionary = gate.admit(now, role_level, cost)
	verdict["subject_id"] = subject_id
	verdict["gate_scope"] = scope
	verdict["gate_action"] = action
	verdict["gate_key"] = key

	if bool(verdict.get("ok", true)):
		_admissions += 1
		if rule.audit:
			_record_admission(subject_id, scope, action, verdict)
		gate_admitted.emit(subject_id, scope, action, verdict)
	else:
		_rejections += 1
		_report_violation(subject_id, rule, verdict, context)
		gate_rejected.emit(subject_id, scope, action, verdict)
	return verdict


## Clear one subject's gate, one surface's gates, or everything when all
## arguments are empty. Used by tests/admin resets and on rule replacement.
func reset(subject_id: String = "", scope: String = "", action: String = "") -> void:
	if subject_id.is_empty() and scope.is_empty() and action.is_empty():
		_gates.clear()
		_gate_meta.clear()
		return
	for key in _gate_meta.keys():
		var meta: Dictionary = _gate_meta[key]
		if not subject_id.is_empty() and str(meta["subject_id"]) != subject_id:
			continue
		if not scope.is_empty() and str(meta["scope"]) != scope:
			continue
		if not action.is_empty() and str(meta["action"]) != action:
			continue
		_gates.erase(key)
		_gate_meta.erase(key)


func get_snapshot(subject_id: String, scope: String, action: String) -> Dictionary:
	var key: String = "%s|%s|%s" % [subject_id, scope, action]
	var gate: GateKeeper = _gates.get(key)
	if gate == null:
		return {}
	return gate.snapshot()


func get_statistics() -> Dictionary:
	var subjects: Dictionary = {}
	for key in _gate_meta:
		subjects[str(_gate_meta[key]["subject_id"])] = true
	return {
		"rules": _rules.size(),
		"gates": _gates.size(),
		"subjects": subjects.size(),
		"admissions": _admissions,
		"rejections": _rejections,
	}


func _clear_gates_for(scope: String, action: String) -> void:
	for key in _gate_meta.keys():
		var meta: Dictionary = _gate_meta[key]
		if str(meta["scope"]) == scope and str(meta["action"]) == action:
			_gates.erase(key)
			_gate_meta.erase(key)


func _record_admission(subject_id: String, scope: String, action: String, verdict: Dictionary) -> void:
	var ac: Node = _r_anticheat()
	if ac == null or not ac.has_method("record_gate_event"):
		return
	ac.record_gate_event(subject_id, {
		"kind": "gate_admit",
		"scope": scope,
		"action": action,
		"verdict": verdict.duplicate(true),
	})


func _report_violation(subject_id: String, rule: GateRuleData, verdict: Dictionary, context: Dictionary) -> void:
	if not rule.escalate:
		return
	var ac: Node = _r_anticheat()
	if ac == null or not ac.has_method("record_gate_violation"):
		return
	var evidence: Dictionary = verdict.duplicate(true)
	if not context.is_empty():
		evidence["context"] = context.duplicate(true)
	ac.record_gate_violation(subject_id, evidence)


func _no_subject_verdict(scope: String, action: String) -> Dictionary:
	return {
		"ok": true,
		"blocked": false,
		"code": "gate_no_subject",
		"scope": scope,
		"action": action,
		"subject_id": "",
		"retry_after_ms": 0,
		"suspicious": false,
	}


func _no_action_verdict(subject_id: String, scope: String) -> Dictionary:
	return {
		"ok": true,
		"blocked": false,
		"code": "gate_no_action",
		"scope": scope,
		"action": "",
		"subject_id": subject_id,
		"retry_after_ms": 0,
		"suspicious": false,
	}


func _setup_cleanup_timer() -> void:
	_cleanup_timer = Timer.new()
	_cleanup_timer.name = "GateCleanup"
	_cleanup_timer.wait_time = GATE_CLEANUP_INTERVAL_SEC
	_cleanup_timer.autostart = true
	_cleanup_timer.timeout.connect(_cleanup_stale_gates)
	add_child(_cleanup_timer)


func _cleanup_stale_gates() -> void:
	var now: int = Time.get_ticks_msec()
	for key in _gate_meta.keys():
		var gate: GateKeeper = _gates.get(key)
		if gate == null or gate.is_stale(now, GATE_CLEANUP_TTL_MS):
			_gates.erase(key)
			_gate_meta.erase(key)


func _r_dataservice() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("DataService")) if tree and tree.root else null


func _r_anticheat() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("AntiCheatService")) if tree and tree.root else null
