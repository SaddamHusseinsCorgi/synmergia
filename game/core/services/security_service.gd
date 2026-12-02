## SecurityService - Centralized security utilities
## Handles input validation, permission checks, and anti-exploit measures
extends Node

# Frame-level notification dispatch (see game/core/notifications/).
# SecurityService surfaces restriction / un-restriction events through the
# typed-Kind pipeline. The dispatch goes through NotificationService.notify
# (the service-level verb that wraps send_event).
const NotifKind = preload("res://core/notifications/notification_kind.gd").NotifKind
const DictStore = preload("res://adapters/persistence/dict_store.gd")
const ScopeScript = preload("res://core/frame/srv/scope.gd")
const RulesEngineScript = preload("res://core/frame/srv/rules_engine.gd")

## Generic gate lookup is defensive: SecurityService also runs in script-mode
## receipts where autoloads are absent. A missing GateService fails open so
## the local checks keep their old behavior.
func _r_gateservice() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("GateService")) if tree and tree.root else null

## ============================================================================
## SIGNALS
## ============================================================================

signal exploit_detected(player_id: String, exploit_type: String, details: Dictionary)
signal permission_denied(player_id: String, action: String, required_level: int)
signal invalid_input(player_id: String, input_type: String, reason: String)

## ============================================================================
## STATE
## ============================================================================

## RulesEngine instance for exploit detection and permission checks
var _rules_engine: Variant

## Scope objects for hierarchical rule resolution
var _world_scope: Object
var _shard_scope: Object
var _instance_scope: Object
var _player_scopes: Dictionary = {}  # player_id -> Scope

## Track suspicious activity patterns
var _suspicious_activity: Dictionary = {}

## Track player restrictions (muted, trade-banned, etc.)
var _player_restrictions: Dictionary = {}
const _kv_prefix := "security:restriction:"

## Track blocked actions count (for statistics)
var _blocks: Dictionary = {}

## Track actions per player for anomaly detection
var _action_tracker: Dictionary = {}

func _ready() -> void:
	_rules_engine = RulesEngineScript.new()
	_create_scopes()
	_register_rules()
	_load_restrictions()

func _create_scopes() -> void:
	# World scope (global defaults) - outermost
	_world_scope = ScopeScript.new("world", null, "", {})
	# Shard scope - middle layer
	_shard_scope = ScopeScript.new("shard", _world_scope, "", {})
	# Instance scope - inner layer
	_instance_scope = ScopeScript.new("instance", _shard_scope, "", {})

func _register_rules() -> void:
	# Exploit detection rules: TOP_WINS (innermost scope wins), default deny
	_rules_engine.register_rule("teleport_check", RulesEngineScript.TOP_WINS, false)
	_rules_engine.register_rule("speed_hack_check", RulesEngineScript.TOP_WINS, false)
	_rules_engine.register_rule("item_duplication_check", RulesEngineScript.TOP_WINS, false)
	_rules_engine.register_rule("input_anomaly_check", RulesEngineScript.TOP_WINS, false)
	# Permission check: BOTTOM_WINS (world default wins)
	_rules_engine.register_rule("permission_check", RulesEngineScript.BOTTOM_WINS, true)
	# Restriction management: TOP_WINS
	_rules_engine.register_rule("restrict_player", RulesEngineScript.TOP_WINS, true)
	# Generic second gate: PREDICATE_GATED because the rolling-window truth
	# lives in GateService, not in a scope override. The predicate keeps
	# RulesEngine pure and gives future agents one rule id to inspect.
	_rules_engine.register_rule("gate_check", RulesEngineScript.PREDICATE_GATED, true, Callable(self, "_gate_rule_predicate"))

func _build_scope_stack(player_id: String) -> Array:
	# Canonical stack order (audit round 20): ROOT-FIRST, the order
	# ScopeEngine, AppFirewall, the spec (prd-scope-engine.md US-006:
	# resolve_rule walks from root to the player's current scope), and
	# RulesEngine all assume -- stack[0] is the outermost/root scope,
	# stack[size-1] the innermost/player scope. TOP_WINS reads the
	# player's override, BOTTOM_WINS reads the world's. The previous
	# innermost-first order silently inverted both for this service.
	var stack: Array = []
	# World scope (global defaults) - outermost / root
	if _world_scope:
		stack.append(_world_scope)
	# Shard scope - middle layer
	if _shard_scope:
		stack.append(_shard_scope)
	# Instance scope - inner layer
	if _instance_scope:
		stack.append(_instance_scope)
	# Player scope (per-player overrides) - innermost
	if _player_scopes.has(player_id):
		stack.append(_player_scopes[player_id])
	return stack

## ============================================================================
## INPUT VALIDATION
## ============================================================================

## Validate a player name
func validate_player_name(name: String) -> Dictionary:
	var result := {
		"valid": true,
		"reason": ""
	}

	# Check length
	if name.length() < GameConfig.Security.MIN_NAME_LENGTH:
		result.valid = false
		result.reason = "Name too short"
		return result

	if name.length() > GameConfig.Security.MAX_NAME_LENGTH:
		result.valid = false
		result.reason = "Name too long"
		return result

	# Check allowed characters (alphanumeric, spaces, some punctuation)
	var allowed := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _-.'"
	for ch in name:
		if ch not in allowed:
			result.valid = false
			result.reason = "Invalid character: '%s'" % ch
			return result

	# Check for reserved words
	for reserved in GameConfig.Security.RESERVED_NAMES:
		if name.to_lower().contains(reserved.to_lower()):
			result.valid = false
			result.reason = "Name contains reserved word"
			return result

	return result

## Validate a chat message
func validate_message(message: String, sender_id: String = "") -> Dictionary:
	var result := {
		"valid": true,
		"reason": "",
		"sanitized": message
	}

	if message.length() > GameConfig.Security.MAX_MESSAGE_LENGTH:
		result.valid = false
		result.reason = "Message too long"
		return result

	# Check for empty message
	if message.strip_edges().is_empty():
		result.valid = false
		result.reason = "Empty message"
		return result

	# Sanitize: remove control characters
	var sanitized := ""
	for ch in message:
		if ch >= ' ' or ch == '\n' or ch == '\t':  # Allow printable + newlines/tabs
			sanitized += ch

	result.sanitized = sanitized

	# Check for spam patterns (repeated characters)
	if _detect_spam_pattern(sanitized):
		result.valid = false
		result.reason = "Spam pattern detected"
		if sender_id != "":
			invalid_input.emit(sender_id, "message", "Spam pattern detected")

	return result

## Validate guild/channel name
func validate_channel_name(name: String) -> Dictionary:
	var result := {
		"valid": true,
		"reason": ""
	}

	# Check length
	if name.length() < 2:
		result.valid = false
		result.reason = "Name too short"
		return result

	if name.length() > 30:
		result.valid = false
		result.reason = "Name too long"
		return result

	# Check allowed characters
	var allowed := "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"
	for ch in name:
		if ch not in allowed:
			result.valid = false
			result.reason = "Invalid character"
			return result

	return result

## Sanitize a string for safe storage/display
func sanitize_for_display(input: String) -> String:
	var output := ""
	for ch in input:
		# Only allow printable ASCII
		if ch >= ' ' and ch <= '~':
			output += ch
	return output

## Sanitize a string for log output (extra safe)
func sanitize_for_log(input: String) -> String:
	var output := ""
	for ch in input:
		# Only allow alphanumeric and basic punctuation
		if ch.is_valid_identifier() or ch in " .,-_":
			output += ch
		else:
			output += "?"
	return output

## ============================================================================
## PERMISSION CHECKS
## ============================================================================

## Check if player has required permission level (uses RulesEngine)
func check_permission(player_level: int, required_level: int) -> bool:
	var context := {
		"player_level": player_level,
		"required_level": required_level
	}
	var stack := _build_scope_stack("")
	var result: Dictionary = _rules_engine.evaluate("permission_check", context, stack)
	return result.get("allow", false)

## Check if player can perform admin action
func can_admin(player_level: int) -> bool:
	return check_permission(player_level, GameConfig.Security.ADMIN_LEVEL)

## Check if player can moderate
func can_moderate(player_level: int) -> bool:
	return check_permission(player_level, GameConfig.Security.MOD_LEVEL)

## Log permission denial
func log_permission_denied(player_id: String, action: String, required_level: int) -> void:
	permission_denied.emit(player_id, action, required_level)
	GameLog.warn("SecurityService: Permission denied for %s on action '%s' (required: %d)" % [
		player_id, action, required_level
	])
	# Player-facing notice: the player should know the action was refused.
	# Currently the only caller is admin_commands, so this is "you don't have
	# permission to run that command". Generic message -- no internal
	# action/required_level leaked. SECURITY_WARNING (not BLOCKED -- the
	# action was refused, not the player). Dedupe on (player, action) so
	# the player doesn't get a fresh toast for every failed attempt at
	# the same command in a 5s window.
	if is_instance_valid(NotificationService):
		NotificationService.notify(
			NotifKind.SECURITY_WARNING,
			"You don't have permission to do that.",
			"SecurityService",
			"perm_denied:%s:%s" % [player_id, action],
			{"action": action, "required_level": required_level},
			player_id
		)

## Generic gate predicate used by the gate_check RulesEngine rule. The
## predicate takes only the frame-level context; it never imports game
## services into RulesEngine itself.
func _gate_rule_predicate(_action: String, context: Dictionary) -> bool:
	var gate: Node = _r_gateservice()
	if gate == null or not gate.has_method("admit"):
		return true
	var player_id: String = str(context.get("player_id", ""))
	var scope: String = str(context.get("gate_scope", "security"))
	var action: String = str(context.get("gate_action", ""))
	if player_id.is_empty() or action.is_empty():
		return true
	var verdict: Dictionary = gate.admit(
		player_id,
		scope,
		action,
		int(context.get("cost", 1)),
		int(context.get("role_level", -1)),
		context
	)
	return bool(verdict.get("ok", true))

## Ask the generic gate without losing the RulesEngine seam. Callers that
## need the verdict details should call GateService directly; security
## checks use this boolean-shaped entry point.
func check_gate(player_id: String, scope: String, action: String, context: Dictionary = {}, role_level: int = -1) -> Dictionary:
	if player_id.strip_edges().is_empty() or action.strip_edges().is_empty():
		return {"ok": true, "code": "gate_no_subject"}
	var ctx: Dictionary = context.duplicate(true)
	ctx["player_id"] = player_id
	ctx["gate_scope"] = scope
	ctx["gate_action"] = action
	if role_level >= 0:
		ctx["role_level"] = role_level
	else:
		ctx["role_level"] = int(ctx.get("role_level", -1))
	ctx["cost"] = int(ctx.get("cost", 1))
	var stack := _build_scope_stack(player_id)
	var result: Dictionary = _rules_engine.evaluate("gate_check", ctx, stack, player_id)
	if bool(result.get("allow", true)):
		return {"ok": true, "code": "gate_allowed"}
	return {"ok": false, "code": "gate_denied", "reason": str(result.get("reason", ""))}

## ============================================================================
## EXPLOIT DETECTION
## ============================================================================

## Detect potential teleport hack (instant movement across large distance)
func check_teleport(player_id: String, from_pos: Vector3, to_pos: Vector3, time_delta: float) -> bool:
	if time_delta <= 0:
		return false

	var distance: float = from_pos.distance_to(to_pos)
	var speed: float = distance / time_delta

	var context := {
		"player_id": player_id,
		"from_pos": {"x": from_pos.x, "y": from_pos.y, "z": from_pos.z},
		"to_pos": {"x": to_pos.x, "y": to_pos.y, "z": to_pos.z},
		"distance": distance,
		"speed": speed,
		"max_allowed": GameConfig.Security.MAX_TELEPORT_DISTANCE
	}
	var stack := _build_scope_stack(player_id)
	var result: Dictionary = _rules_engine.evaluate("teleport_check", context, stack)

	if result.get("allow", false):
		_report_exploit(player_id, "teleport_hack", {
			"from": {"x": from_pos.x, "y": from_pos.y, "z": from_pos.z},
			"to": {"x": to_pos.x, "y": to_pos.y, "z": to_pos.z},
			"distance": distance,
			"speed": speed,
			"max_allowed": GameConfig.Security.MAX_TELEPORT_DISTANCE
		})
		return true

	return false

## Detect potential speed hack (movement too fast)
func check_movement_speed(player_id: String, reported_distance: float, time_delta: float, max_speed: float) -> bool:
	if time_delta <= 0:
		return false

	var actual_speed := reported_distance / time_delta
	var max_allowed := max_speed * GameConfig.Security.MAX_SPEED_HACK_MULTIPLIER

	var context := {
		"player_id": player_id,
		"reported_distance": reported_distance,
		"time_delta": time_delta,
		"max_speed": max_speed,
		"actual_speed": actual_speed,
		"max_allowed": max_allowed
	}
	var stack := _build_scope_stack(player_id)
	var result: Dictionary = _rules_engine.evaluate("speed_hack_check", context, stack)

	if result.get("allow", false):
		_report_exploit(player_id, "speed_hack", {
			"reported_speed": actual_speed,
			"max_allowed": max_allowed,
			"distance": reported_distance,
			"time": time_delta
		})
		return true

	return false

## Detect potential item duplication
func check_item_duplication(player_id: String, item_id: String, quantity_change: int) -> bool:
	if quantity_change <= 0:
		return false

	# Generic second gate: the per-item counter below only sees one id at a
	# time, so rotating item ids can evade it. The all-items window in
	# GateService is the cross-id envelope.
	var gate_result: Dictionary = check_gate(player_id, "security", "item_creation", {
		"item_id": item_id,
		"quantity_change": quantity_change,
	})
	if not bool(gate_result.get("ok", true)):
		return true

	# Track item creation rate
	if not _suspicious_activity.has(player_id):
		_suspicious_activity[player_id] = {"item_creations": {}}

	var player_data: Dictionary = _suspicious_activity[player_id]
	if not player_data["item_creations"].has(item_id):
		player_data["item_creations"][item_id] = []

	var now := Time.get_ticks_msec()
	var recent: Array = player_data["item_creations"][item_id].filter(func(t): return now - t < 60000)
	recent.append(now)
	player_data["item_creations"][item_id] = recent

	var context := {
		"player_id": player_id,
		"item_id": item_id,
		"quantity_change": quantity_change,
		"recent_count": recent.size(),
		"max_allowed": GameConfig.Security.MAX_ITEMS_PER_MINUTE
	}
	var stack := _build_scope_stack(player_id)
	var result: Dictionary = _rules_engine.evaluate("item_duplication_check", context, stack)

	if result.get("allow", false):
		_report_exploit(player_id, "item_duplication", {
			"item_id": item_id,
			"count": recent.size(),
			"quantity": quantity_change
		})
		return true

	return false

## Detect potential packet manipulation (unusual input patterns)
func check_input_anomaly(player_id: String, input_type: String, value: float) -> bool:
	var threshold := GameConfig.Security.MAX_INPUT_VALUE

	var context := {
		"player_id": player_id,
		"input_type": input_type,
		"value": value,
		"threshold": threshold
	}
	var stack := _build_scope_stack(player_id)
	var result: Dictionary = _rules_engine.evaluate("input_anomaly_check", context, stack)

	if result.get("allow", false):
		_report_exploit(player_id, "input_anomaly", {
			"type": input_type,
			"value": value,
			"threshold": threshold
		})
		return true

	return false

## Internal: Report exploit
func _report_exploit(player_id: String, exploit_type: String, details: Dictionary) -> void:
	exploit_detected.emit(player_id, exploit_type, details)
	GameLog.warn("SecurityService: Exploit detected - %s for player %s: %s" % [
		exploit_type, player_id, JSON.stringify(details)
	])
	# Player-facing notice: the player should know their action was
	# flagged. We don't block (the *check_X functions returned false
	# before calling _report_exploit), so SECURITY_WARNING, not
	# SECURITY_BLOCKED. The message is intentionally generic -- no
	# internal exploit_type leaked. Dedupe on (player, exploit_type)
	# so an attacker hammering the same vector collapses to one toast.
	if is_instance_valid(NotificationService):
		NotificationService.notify(
			NotifKind.SECURITY_WARNING,
			"Your recent action has been flagged for review.",
			"SecurityService",
			"exploit:%s:%s" % [player_id, exploit_type],
			{"exploit_type": exploit_type, "details": details},
			player_id
		)

## AntiCheatService -> AutoResponseService bridge. cheaters never touch
## _report_exploit directly; findings arrive here with full evidence and
## join the SAME exploit pipeline (counting, rules engine, thresholds)
## as the in-service detections. Kept public for test seams.
func report_anticheat_finding(player_id: String, cheat_type: String, confidence: float, evidence: Dictionary) -> void:
	_report_exploit(player_id, cheat_type, evidence)
func _detect_spam_pattern(message: String) -> bool:
	# Check for repeated characters (> 5 same char in a row)
	var last_char := ""
	var count: int = 0
	for ch in message:
		if ch == last_char:
			count += 1
			if count > 5:
				return true
		else:
			count = 1
			last_char = ch
	return false

## ============================================================================
## RATE TRACKING (for manual security checks)
## ============================================================================

## Record an action for tracking
func track_action(player_id: String, action_type: String) -> int:
	if not _action_tracker.has(player_id):
		_action_tracker[player_id] = {}

	var now := Time.get_ticks_msec()
	var window := 10000  # 10 second window

	if not _action_tracker[player_id].has(action_type):
		_action_tracker[player_id][action_type] = []

	var actions: Array = _action_tracker[player_id][action_type]
	# Filter to recent
	var recent: Array = actions.filter(func(t): return now - t < window)
	recent.append(now)
	_action_tracker[player_id][action_type] = recent

	return recent.size()

## Get action count in recent window
func get_action_count(player_id: String, action_type: String, window_ms: int = 10000) -> int:
	if not _action_tracker.has(player_id) or not _action_tracker[player_id].has(action_type):
		return 0

	var now := Time.get_ticks_msec()
	var actions: Array = _action_tracker[player_id][action_type]
	return actions.filter(func(t): return now - t < window_ms).size()

## ============================================================================
## PLAYER RESTRICTIONS
## ============================================================================

## Restrict a player's action (e.g., mute)
func restrict_player(player_id: String, restriction_type: String, duration_seconds: int) -> void:
	if not _player_restrictions.has(player_id):
		_player_restrictions[player_id] = {}

	var expires_at := Time.get_ticks_msec() + (duration_seconds * 1000)
	_player_restrictions[player_id][restriction_type] = {
		"expires_at": expires_at,
		"duration": duration_seconds
	}

	# Create player scope if not exists
	if not _player_scopes.has(player_id):
		_player_scopes[player_id] = ScopeScript.new("player_" + player_id, _instance_scope, "", {})

	# Notify player
	_notify_player_restricted(player_id, restriction_type, duration_seconds)
	_persist_restriction(player_id)

	GameLog.info("SecurityService: Restricted %s from %s for %ds" % [player_id, restriction_type, duration_seconds])

## Remove restriction from player
func unrestrict_player(player_id: String, restriction_type: String) -> bool:
	if not _player_restrictions.has(player_id):
		return false

	if not _player_restrictions[player_id].has(restriction_type):
		return false

	_player_restrictions[player_id].erase(restriction_type)

	if _player_restrictions[player_id].is_empty():
		_player_restrictions.erase(player_id)

	# Notify player
	_notify_player_unrestricted(player_id, restriction_type)
	_persist_restriction(player_id)

	GameLog.info("SecurityService: Unrestricted %s from %s" % [player_id, restriction_type])
	return true

## Check if player is restricted from an action
func is_restricted(player_id: String, restriction_type: String) -> bool:
	if not _player_restrictions.has(player_id):
		return false

	if not _player_restrictions[player_id].has(restriction_type):
		return false

	var restriction: Dictionary = _player_restrictions[player_id][restriction_type]
	var expires_at: int = restriction["expires_at"]
	var now := Time.get_ticks_msec()

	# Check if expired
	if now > expires_at:
		_player_restrictions[player_id].erase(restriction_type)
		if _player_restrictions[player_id].is_empty():
			_player_restrictions.erase(player_id)
		return false

	return true

## Notify player they've been restricted
func _notify_player_restricted(player_id: String, restriction_type: String, duration_seconds: int) -> void:
	# Respect config toggle
	if not GameConfig.Security.ENABLE_SECURITY_ALERTS:
		return
	if not GameConfig.Security.ALERT_ON_RESTRICTION:
		return
	if not is_instance_valid(NotificationService):
		return

	var message: String = ""
	match restriction_type:
		"chat":
			if duration_seconds >= 3600:
				message = "You have been muted for %.1f hours for spam." % (duration_seconds / 3600.0)
			elif duration_seconds >= 60:
				message = "You have been muted for %d minutes for spam." % (duration_seconds / 60)
			else:
				message = "You have been muted for %d seconds for spam." % duration_seconds
		"trade":
			message = "You have been temporarily restricted from trading for %d seconds." % duration_seconds
		"party":
			message = "You have been temporarily restricted from creating parties for %d seconds." % duration_seconds
		_:
			message = "You have been restricted from %s for %d seconds." % [restriction_type, duration_seconds]

	# Frame-level dispatch. SECURITY_BLOCKED -> ALERT + HIGH (slightly louder
	# than the legacy WARNING + HIGH, but a block IS an alert-worthy event).
	# Dedupe on (player, type) so a quick double-click on the admin button
	# doesn't toast twice; the 5s window is far shorter than any real
	# restriction, so a lifted-then-reapplied restriction still toasts.
	NotificationService.notify(
		NotifKind.SECURITY_BLOCKED,
		message,
		"SecurityService",
		"sec_blocked:%s:%s" % [player_id, restriction_type],
		{"restriction_type": restriction_type, "duration_seconds": duration_seconds},
		player_id
	)

## Notify player their restriction has been lifted
func _notify_player_unrestricted(player_id: String, restriction_type: String) -> void:
	# Respect config toggle
	if not GameConfig.Security.ENABLE_SECURITY_ALERTS:
		return
	if not GameConfig.Security.ALERT_ON_UNRESTRICTION:
		return
	if not is_instance_valid(NotificationService):
		return

	var message: String = ""
	match restriction_type:
		"chat":
			message = "Your mute has been lifted. Please follow chat guidelines."
		"trade":
			message = "Trading restriction lifted. You can trade again."
		"party":
			message = "Party creation restriction lifted. You can create parties again."
		_:
			message = "Your restriction on %s has been lifted." % restriction_type

	# Frame-level dispatch. SECURITY_WARNING -> WARNING + LOW (the lift is
	# informational, not an alert). Dedupe on (player, type) so a tickle
	# of the unrestrict API doesn't spam the player with "lifted!" toasts.
	NotificationService.notify(
		NotifKind.SECURITY_WARNING,
		message,
		"SecurityService",
		"sec_unblocked:%s:%s" % [player_id, restriction_type],
		{"restriction_type": restriction_type, "event": "unrestricted"},
		player_id
	)

## ============================================================================
## CLEANUP
## ============================================================================

func _process(delta: float) -> void:
	# Periodic cleanup of old tracking data
	var now := Time.get_ticks_msec()

	# Cleanup suspicious activity (older than 5 minutes)
	for player_id in _suspicious_activity.keys():
		var data: Dictionary = _suspicious_activity[player_id]
		var has_recent := false
		for item_id in data["item_creations"].keys():
			var recent: Array = data["item_creations"][item_id].filter(func(t): return now - t < 300000)
			if not recent.is_empty():
				has_recent = true
				data["item_creations"][item_id] = recent
		if not has_recent:
			_suspicious_activity.erase(player_id)

	# Cleanup action tracker (older than 1 minute)
	for player_id in _action_tracker.keys():
		var actions: Dictionary = _action_tracker[player_id]
		var has_recent := false
		for action_type in actions.keys():
			var recent: Array = actions[action_type].filter(func(t): return now - t < 60000)
			if not recent.is_empty():
				has_recent = true
				actions[action_type] = recent
		if not has_recent:
			_action_tracker.erase(player_id)

## ============================================================================
## PERSISTENCE
## ============================================================================

func _load_restrictions() -> void:
	var store := DictStore.new()
	for key in store.all_keys():
		if not key.begins_with(_kv_prefix):
			continue
		var player_id: String = key.substr(_kv_prefix.length())
		var data: Variant = store.get_value(key)
		if data is Dictionary and not data.is_empty():
			_player_restrictions[player_id] = data

func _persist_restriction(player_id: String) -> void:
	var store := DictStore.new()
	if _player_restrictions.has(player_id):
		store.set_value(_kv_prefix + player_id, _player_restrictions[player_id])
	else:
		store.erase(_kv_prefix + player_id)

## ============================================================================
## ADMIN HELPERS (for AdminShell)
## ============================================================================

## Get player permission level
func get_player_permission_level(player_id: String) -> int:
	# In a real implementation, this would check a player database or session
	# For now, return default player level
	return GameConfig.Security.PLAYER_LEVEL

## Get active restrictions for a player
func get_active_restrictions(player_id: String) -> Array:
	var restrictions: Array = []
	var now := Time.get_unix_time_from_system()

	if _player_restrictions.has(player_id):
		var player_res: Dictionary = _player_restrictions[player_id]
		for restriction_type in player_res.keys():
			var data: Dictionary = player_res[restriction_type]
			var expires_at: float = data.get("expires_at", 0)
			if expires_at > now:
				restrictions.append({
					"type": restriction_type,
					"expires_at": expires_at,
					"reason": data.get("reason", "")
				})

	return restrictions

## Get all active restrictions across all players
func get_all_restrictions() -> Dictionary:
	var all_restrictions: Dictionary = {}
	var now := Time.get_unix_time_from_system()

	for player_id in _player_restrictions.keys():
		var player_res: Dictionary = _player_restrictions[player_id]
		var active_types: Array = []

		for restriction_type in player_res.keys():
			var data: Dictionary = player_res[restriction_type]
			var expires_at: float = data.get("expires_at", 0)
			if expires_at > now:
				active_types.append(restriction_type)

		if not active_types.is_empty():
			all_restrictions[player_id] = active_types

	return all_restrictions

## Get service statistics for admin dashboard
func get_statistics() -> Dictionary:
	var stats: Dictionary = {
		"blocks": _blocks,
		"restrictions": _player_restrictions.keys().size(),
		"suspicious_players": _suspicious_activity.keys().size(),
		"recent_actions": _action_tracker.keys().size()
	}
	return stats
