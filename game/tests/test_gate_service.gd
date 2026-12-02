## test_gate_service.gd - the generic second gate.
##
## Covers the GateRuleData role floors, the pure GateKeeper window/interval/
## cost/observe behavior, GateService data resolution and AntiCheat routing,
## and the QoS, RulesEngine/SecurityService and data-registry integrations.
extends SceneTree

const Keeper = preload("res://core/security/gate_keeper.gd")
const Rule = preload("res://core/schemas/gate_rule_data.gd")

var _pass: int = 0
var _fail: int = 0


func _initialize() -> void:
	await process_frame
	await _run()
	print("--- GATE SERVICE: %d passed, %d failed ---" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)


func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		print("  [FAIL] ", msg)


func _make_rule(id: String, scope: String, action: String, max_events: int,
		window_ms: int = 60000, min_interval_ms: int = 0,
		cost: int = 1, block: bool = true) -> GateRuleData:
	var rule := Rule.new()
	rule.id = id
	rule.scope = scope
	rule.action = action
	rule.window_ms = window_ms
	rule.max_events = max_events
	rule.min_interval_ms = min_interval_ms
	rule.cost = cost
	rule.block = block
	rule.suspicious = true
	rule.escalate = false
	rule.audit = false
	return rule


func _run() -> void:
	# --- A. Schema and role floors ---------------------------------------
	var role_rule := _make_rule("gate_test_roles", "test_gate", "roles", 2)
	role_rule.role_limits = {"10": 3, "50": 4, "100": 8}
	_check(role_rule.is_valid(), "a complete gate rule is valid")
	_check(role_rule.limit_for_role(-1) == 2, "unknown roles use the base cap")
	_check(role_rule.limit_for_role(0) == 2, "player roles use the base cap")
	_check(role_rule.limit_for_role(10) == 3, "the VIP floor resolves")
	_check(role_rule.limit_for_role(75) == 4, "the highest qualifying role floor wins")
	_check(role_rule.limit_for_role(200) == 8, "the owner floor resolves")
	var malformed := _make_rule("gate_bad", "test_gate", "bad", 1)
	malformed.cost = 0
	_check(not malformed.is_valid(), "a zero-cost rule is invalid")

	# --- B. Pure keeper window, observe, interval and cost --------------
	var window_rule := _make_rule("gate_test_window", "test_gate", "window", 2)
	var keeper = Keeper.new(window_rule)
	_check(keeper.admit(1000).get("ok", false), "the first event passes the window")
	_check(keeper.admit(1100).get("ok", false), "the second event passes the window")
	var third: Dictionary = keeper.admit(1200)
	_check(not third.get("ok", true) and third.get("code") == "gate_window",
		"the third event is a window refusal")
	_check(int(third.get("retry_after_ms", 0)) > 0, "a refusal carries retry-after")
	_check(bool(third.get("suspicious", false)), "a refusal is marked suspicious")
	_check(int(keeper.snapshot().get("rejected", 0)) == 1, "the keeper records the refusal")
	keeper.reset()
	_check(keeper.admit(2000).get("ok", false), "reset clears the window")

	var observe_rule := _make_rule("gate_test_observe", "test_gate", "observe", 1, 60000, 0, 1, false)
	var observer = Keeper.new(observe_rule)
	_check(observer.admit(1000).get("ok", false), "the first observed event passes")
	var observed: Dictionary = observer.admit(1001)
	_check(observed.get("ok", false) and not observed.get("blocked", true),
		"a non-blocking rule never refuses")
	_check(observed.get("code") == "gate_observed", "observation mode is explicit")
	_check(int(observer.snapshot().get("observed", 0)) == 1, "observed pressure is counted")

	var interval_rule := _make_rule("gate_test_interval", "test_gate", "interval", 0, 0, 500)
	var intervaller = Keeper.new(interval_rule)
	_check(intervaller.admit(1000).get("ok", false), "the first interval event passes")
	var too_soon: Dictionary = intervaller.admit(1100)
	_check(not too_soon.get("ok", true) and too_soon.get("code") == "gate_interval",
		"a too-soon event is an interval refusal")
	_check(int(too_soon.get("retry_after_ms", 0)) == 400, "the interval retry is exact")
	_check(intervaller.admit(1600).get("ok", false), "the interval opens after the floor")

	var cost_rule := _make_rule("gate_test_cost", "test_gate", "cost", 5, 60000, 0, 3)
	var coster = Keeper.new(cost_rule)
	_check(coster.admit(1000).get("ok", false), "a weighted event passes")
	var over_cost: Dictionary = coster.admit(1100, -1, 3)
	_check(not over_cost.get("ok", true) and over_cost.get("code") == "gate_window",
		"weighted cost is charged against the window")

	# --- C. Data registry and GateService -------------------------------
	var gate: Node = root.get_node_or_null("GateService")
	var ds: Node = root.get_node_or_null("DataService")
	_check(gate != null, "GateService autoload is present")
	_check(ds != null, "DataService autoload is present")
	if gate != null and ds != null:
		var data_rules: Dictionary = ds.get_security_gate_rules()
		_check(data_rules.size() >= 12, "the security gate data family loads")
		var chat_rule: GateRuleData = gate.get_rule("qos", "chat")
		var fallback_rule: GateRuleData = gate.get_rule("qos", "not_configured")
		var unknown_rule: GateRuleData = gate.get_rule("unknown_surface", "unknown_action")
		_check(chat_rule != null and chat_rule.id == "gate_qos_chat",
			"the exact qos/chat record resolves")
		_check(fallback_rule != null and fallback_rule.id == "gate_qos_default",
			"the qos wildcard fallback resolves")
		_check(unknown_rule != null and unknown_rule.id == "gate_global_default",
			"unconfigured surfaces resolve the global no-op")

		var probe := _make_rule("gate_test_service", "test_gate_service", "probe", 2)
		_check(gate.install_rule(probe), "a runtime rule installs")
		var rejected_count := [0]
		gate.gate_rejected.connect(func(_subject, _scope, _action, _verdict) -> void:
			rejected_count[0] += 1
		)
		_check(gate.admit("gate_service_subject", "test_gate_service", "probe").get("ok", false),
			"the service admits the first event")
		_check(gate.admit("gate_service_subject", "test_gate_service", "probe").get("ok", false),
			"the service admits the second event")
		var refused: Dictionary = gate.admit("gate_service_subject", "test_gate_service", "probe")
		_check(not refused.get("ok", true), "the service refuses the third event")
		_check(rejected_count[0] == 1, "the gate_rejected signal fires once")
		var snapshot: Dictionary = gate.get_snapshot("gate_service_subject", "test_gate_service", "probe")
		_check(int(snapshot.get("used", 0)) == 2, "the gate snapshot exposes weighted usage")
		gate.reset("gate_service_subject", "test_gate_service", "probe")
		_check(gate.admit("gate_service_subject", "test_gate_service", "probe").get("ok", false),
			"a subject reset clears the gate")
		gate.uninstall_rule("test_gate_service", "probe")
		_check(gate.admit("gate_service_subject", "test_gate_service", "probe").get("ok", false),
			"uninstalling a rule restores the default-allow path")

		var role_gate := _make_rule("gate_test_role_gate", "test_gate_roles", "command", 2)
		role_gate.role_limits = {"100": 5}
		gate.install_rule(role_gate)
		_check(gate.admit("gate_role_player", "test_gate_roles", "command", 1, 0).get("ok", false),
			"role-gated event one passes for a player")
		_check(gate.admit("gate_role_player", "test_gate_roles", "command", 1, 0).get("ok", false),
			"role-gated event two passes for a player")
		_check(not gate.admit("gate_role_player", "test_gate_roles", "command", 1, 0).get("ok", true),
			"role-gated event three is refused for a player")
		for i in range(5):
			_check(gate.admit("gate_role_admin", "test_gate_roles", "command", 1, 100).get("ok", false),
				"admin role floor admits event %d" % (i + 1))
		_check(not gate.admit("gate_role_admin", "test_gate_roles", "command", 1, 100).get("ok", true),
			"admin role floor refuses the sixth event")
		gate.uninstall_rule("test_gate_roles", "command")

	# --- D. QoS integration ---------------------------------------------
	var qos: Node = root.get_node_or_null("QoSService")
	_check(qos != null, "QoSService autoload is present")
	if gate != null and qos != null:
		var qos_rule := _make_rule("gate_test_qos", "qos", "gate_test_qos", 2)
		gate.install_rule(qos_rule)
		_check(bool(qos.call("_rate_limit_impl", "gate_qos_subject", "gate_test_qos")),
			"QoS admits the first gated action")
		_check(bool(qos.call("_rate_limit_impl", "gate_qos_subject", "gate_test_qos")),
			"QoS admits the second gated action")
		_check(not bool(qos.call("_rate_limit_impl", "gate_qos_subject", "gate_test_qos")),
			"QoS refuses the third gated action")
		gate.uninstall_rule("qos", "gate_test_qos")

		# Role floors are resolved from PermissionManager inside QoS. Seed the
		# service's own validation cache to model a server-side level; the QoS
		# caller has no way to supply it.
		var perm: Node = root.get_node_or_null("PermissionManager")
		_check(perm != null, "PermissionManager autoload is present")
		if perm != null:
			var qos_role := _make_rule("gate_test_qos_roles", "qos", "gate_test_qos_roles", 2)
			qos_role.role_limits = {"100": 4}
			gate.install_rule(qos_role)
			perm._validation_cache["gate_qos_role_subject"] = {
				"time": Time.get_ticks_msec(),
				"level": 100
			}
			for i in range(4):
				_check(bool(qos.call("_rate_limit_impl", "gate_qos_role_subject", "gate_test_qos_roles")),
					"QoS admits admin-gated event %d through the role floor" % (i + 1))
			_check(not bool(qos.call("_rate_limit_impl", "gate_qos_role_subject", "gate_test_qos_roles")),
				"QoS refuses the fifth event above the base cap")
			perm._validation_cache.erase("gate_qos_role_subject")
			gate.uninstall_rule("qos", "gate_test_qos_roles")

	# --- E. SecurityService RulesEngine integration ---------------------
	var security: Node = root.get_node_or_null("SecurityService")
	_check(security != null, "SecurityService autoload is present")
	if gate != null and security != null:
		var sec_rule := _make_rule("gate_test_security", "security", "gate_test_security", 2)
		gate.install_rule(sec_rule)
		_check(security.call("check_gate", "gate_sec_subject", "security", "gate_test_security").get("ok", false),
			"the gate_check rule admits the first security action")
		_check(security.call("check_gate", "gate_sec_subject", "security", "gate_test_security").get("ok", false),
			"the gate_check rule admits the second security action")
		_check(not security.call("check_gate", "gate_sec_subject", "security", "gate_test_security").get("ok", true),
			"the gate_check rule refuses the third security action")
		gate.uninstall_rule("security", "gate_test_security")

	# --- F. AntiCheat generic book --------------------------------------
	var ac: Node = root.get_node_or_null("AntiCheatService")
	_check(ac != null, "AntiCheatService autoload is present")
	if ac != null:
		ac.unregister_player("gate_ac_subject")
		ac.record_gate_event("gate_ac_subject", {"kind": "probe", "scope": "test"})
		ac.record_gate_violation("gate_ac_subject", {"code": "gate_probe_violation"})
		_check(ac.get_gate_history("gate_ac_subject").size() == 2,
			"gate audits and violations share the history book")
		_check(ac.get_gate_violation_count("gate_ac_subject") == 1,
			"gate violations are counted")
		_check(ac.get_suspicion("gate_ac_subject") > 0.0,
			"a gate violation raises suspicion")
		var report: Dictionary = ac.get_player_report("gate_ac_subject")
		_check(int(report.get("gate_events", 0)) == 2 and int(report.get("gate_violations", 0)) == 1,
			"the player report exposes gate telemetry")
		ac.unregister_player("gate_ac_subject")

	print("--- GATE SERVICE DONE ---")
