## AppFirewall - Application-level firewall utility
## Tracks connections, blocks suspicious IPs, and manages bans
extends Node

const RecursionGuard = preload("res://core/utils/recursion_guard.gd")
const RulesEngineScript = preload("res://core/frame/srv/rules_engine.gd")
const ScopeScript = preload("res://core/frame/srv/scope.gd")
# Frame-level notification dispatch (see game/core/notifications/).
# AppFirewall surfaces ban / block / recursion-guard events to admins
# through the typed-Kind pipeline. ADMIN_ALERT -> ALERT + HIGH.
const NotifKind = preload("res://core/notifications/notification_kind.gd").NotifKind

## Generic gate lookup. AppFirewall is also instantiated in script-mode
## receipts where autoloads are absent, so a missing GateService fails open.
func _r_gateservice() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("GateService")) if tree and tree.root else null

## ============================================================================
## SIGNALS
## ============================================================================

signal ip_blocked(ip: String, reason: String, duration: int)
signal ip_unblocked(ip: String)
signal connection_flagged(ip: String, flag_type: String, count: int)
signal ban_issued(player_id: String, ip: String, reason: String, duration: int)
signal ban_lifted(player_id: String)

## ============================================================================
## CONFIGURATION
## ============================================================================

## Block duration for suspicious activity (seconds)
var _block_duration: int = 300  # 5 minutes default

## Maximum failed attempts before temporary block
var _max_failed_attempts: int = 5

## Maximum connections per IP
var _max_connections_per_ip: int = 3

## Cleanup interval (seconds)
var _cleanup_interval: int = 300

## Recursion guard for security-sensitive recursive calls.
## Owned by AppFirewall so block events route to admin alerts.
var _recursion_guard: RecursionGuard

## RulesEngine instance for rule evaluation
var _rules_engine: RulesEngineScript

## Scopes for the rules engine stack
var _ip_scope: ScopeScript
var _player_scope: ScopeScript
var _instance_scope: ScopeScript
var _shard_scope: ScopeScript
var _world_scope: ScopeScript

## Current scope stack for evaluation (innermost to outermost)
var _scope_stack: Array[ScopeScript] = []

## ============================================================================
## TRACKING DATA
## ============================================================================

## Blocked IPs: ip -> {blocked_until, reason}
var _blocked_ips: Dictionary = {}

## Failed login attempts: ip -> [timestamps]
var _failed_attempts: Dictionary = {}

## Connection count per IP: ip -> count
var _connection_counts: Dictionary = {}

## Player ID to IP mapping: player_id -> ip
var _player_ips: Dictionary = {}

## Permanent bans: player_id -> {reason, banned_by, timestamp}
var _permanent_bans: Dictionary = {}

## Temporary bans: player_id -> {expires, reason}
var _temporary_bans: Dictionary = {}

## Flagged IPs for monitoring: ip -> {flags, last_activity}
var _flagged_ips: Dictionary = {}

## ============================================================================
## LIFECYCLE
## ============================================================================

func _init(
	block_duration: int = -1,
	max_failed_attempts: int = -1,
	max_connections_per_ip: int = -1
) -> void:
	if block_duration > 0:
		_block_duration = block_duration
	if max_failed_attempts > 0:
		_max_failed_attempts = max_failed_attempts
	if max_connections_per_ip > 0:
		_max_connections_per_ip = max_connections_per_ip

	GameLog.debug("AppFirewall: Initialized (block=%ds, max_attempts=%d, max_conn=%d)" % [
		_block_duration, _max_failed_attempts, _max_connections_per_ip
	])

## Runtime configuration entry point for autoload wiring (autoloads cannot
## receive _init args from project.godot). Call after the node is ready.
func configure(block_duration: int = -1, max_failed_attempts: int = -1, max_connections_per_ip: int = -1) -> void:
	if block_duration > 0:
		_block_duration = block_duration
	if max_failed_attempts > 0:
		_max_failed_attempts = max_failed_attempts
	if max_connections_per_ip > 0:
		_max_connections_per_ip = max_connections_per_ip
	GameLog.debug("AppFirewall: Configured (block=%ds, max_attempts=%d, max_conn=%d)" % [
		_block_duration, _max_failed_attempts, _max_connections_per_ip
	])

func _ready() -> void:
	# Initialize RulesEngine
	_rules_engine = RulesEngineScript.new()

	# Create scopes root-first: IP_Scope is the ROOT (no parent) and each
	# following scope is a child of the previous, so WorldScope is the
	# deepest. (The old "innermost to outermost" comment was backwards and
	# caused real confusion about stack order -- audit round 20.)
	_ip_scope = ScopeScript.new("IP_Scope", null, "", {})
	_player_scope = ScopeScript.new("Player_Scope", _ip_scope, "", {})
	_instance_scope = ScopeScript.new("InstanceScope", _player_scope, "", {})
	_shard_scope = ScopeScript.new("ShardScope", _instance_scope, "", {})
	_world_scope = ScopeScript.new("WorldScope", _shard_scope, "", {})

	# Canonical stack order (audit round 20): ROOT-FIRST -- stack[0] is the
	# outermost/root scope, stack[size-1] the innermost/leaf scope. This
	# matches ScopeEngine, the spec (prd-scope-engine.md US-006), and
	# RulesEngine (TOP_WINS reads stack[size-1]; BOTTOM_WINS reads stack[0]).
	_scope_stack = [_ip_scope, _player_scope, _instance_scope, _shard_scope, _world_scope]

	# Register rules
	_rules_engine.register_rule("ip_can_connect", RulesEngineScript.BOTTOM_WINS, true)
	_rules_engine.register_rule("failed_attempt_check", RulesEngineScript.TOP_WINS, false)
	_rules_engine.register_rule("block_ip", RulesEngineScript.TOP_WINS, true)
	_rules_engine.register_rule("ban_player", RulesEngineScript.BOTTOM_WINS, true)
	_rules_engine.register_rule("connection_limit_check", RulesEngineScript.TOP_WINS, false)

	# RecursionGuard is the security layer 0 (per docs/architecture/security.md).
	# AppFirewall owns the canonical instance and routes block events to
	# admin notifications. Using a low default depth so suspicious recursive
	# activity surfaces quickly during testing/load.
	_recursion_guard = RecursionGuard.new(32)
	_recursion_guard.set_max_depth("agent_tool_call", 16)
	_recursion_guard.set_max_depth("connectors_run", 8)
	_recursion_guard.block_triggered.connect(_on_recursion_block)

## ============================================================================
## CONNECTION MANAGEMENT
## ============================================================================

## Check if an IP is allowed to connect
func can_connect(ip: String) -> Dictionary:
	var now := Time.get_unix_time_from_system()

	# Check permanent bans via player mapping
	var is_permanently_banned := false
	for player_id in _permanent_bans.keys():
		if _player_ips.get(player_id) == ip:
			is_permanently_banned = true
			break

	# Check temporary bans
	var is_temporarily_banned := false
	for player_id in _temporary_bans.keys():
		var ban: Dictionary = _temporary_bans[player_id]
		if _player_ips.get(player_id) == ip and ban["expires"] > now:
			is_temporarily_banned = true
			break

	# Check if IP is blocked
	var is_blocked := false
	var block_reason := ""
	var block_duration := 0
	if _blocked_ips.has(ip):
		var block: Dictionary = _blocked_ips[ip]
		if block["blocked_until"] > now:
			is_blocked = true
			block_reason = block["reason"]
			block_duration = int(block["blocked_until"] - now)
		else:
			# Block expired, clean up
			_blocked_ips.erase(ip)

	# Connection count
	var conn_count: int = _connection_counts.get(ip, 0)
	var failed_attempts: int = _get_recent_failed_attempts(ip).size()

	var context := {
		"ip": ip,
		"is_permanently_banned": is_permanently_banned,
		"is_temporarily_banned": is_temporarily_banned,
		"is_blocked": is_blocked,
		"connection_count": conn_count,
		"max_connections": _max_connections_per_ip,
		"failed_attempts": failed_attempts,
		"max_failed_attempts": _max_failed_attempts,
		"block_reason": block_reason,
		"block_duration": block_duration
	}

	var result := _rules_engine.evaluate("ip_can_connect", context, _scope_stack)

	if not result["allow"]:
		var reason: String = result["reason"]
		var duration := 0
		if is_permanently_banned:
			reason = "Permanently banned"
			duration = -1
		elif is_temporarily_banned:
			for player_id in _temporary_bans.keys():
				if _player_ips.get(player_id) == ip:
					duration = int(_temporary_bans[player_id]["expires"] - now)
					break
		elif is_blocked:
			duration = block_duration
		return {
			"allowed": false,
			"reason": reason,
			"duration": duration
		}

	# Check connection limit via RulesEngine
	var limit_context := {
		"ip": ip,
		"connection_count": conn_count,
		"max_connections": _max_connections_per_ip
	}
	var limit_result := _rules_engine.evaluate("connection_limit_check", limit_context, _scope_stack)
	if not limit_result["allow"] or conn_count >= _max_connections_per_ip:
		_flag_ip(ip, "connection_limit", 1)
		return {
			"allowed": false,
			"reason": "Too many connections from this IP",
			"duration": _block_duration
		}

	return {"allowed": true}

## Helper to get recent failed attempts
func _get_recent_failed_attempts(ip: String) -> Array:
	var now := Time.get_unix_time_from_system()
	var window := 300.0
	if not _failed_attempts.has(ip):
		return []
	var recent: Array = _failed_attempts[ip].filter(func(t): return now - t < window)
	return recent

## Register a new connection
func register_connection(player_id: String, ip: String) -> void:
	_player_ips[player_id] = ip
	_connection_counts[ip] = _connection_counts.get(ip, 0) + 1
	_clear_failed_attempts(ip)
	GameLog.debug("AppFirewall: %s connected from %s (conns: %d)" % [
		player_id, ip, _connection_counts[ip]
	])

## Unregister a connection
func unregister_connection(player_id: String) -> void:
	var ip = _player_ips.get(player_id)
	if ip:
		_connection_counts[ip] = max(0, _connection_counts.get(ip, 1) - 1)
		if _connection_counts[ip] == 0:
			_connection_counts.erase(ip)
	_player_ips.erase(player_id)

## ============================================================================
## RATE LIMITING & BLOCKING
## ============================================================================

## Record a failed attempt (login, etc.)
func record_failed_attempt(ip: String, attempt_type: String = "login") -> bool:
	var now := Time.get_unix_time_from_system()
	var window := 300.0  # 5 minute window

	# Generic second gate: the per-IP book below remains local to this
	# firewall. GateService keeps the shared security/failed_attempt
	# envelope, so a future auth surface can use the same rule.
	var gate: Node = _r_gateservice()
	if gate != null and gate.has_method("admit"):
		var gate_verdict: Dictionary = gate.admit(
			"ip:" + ip,
			"security",
			"failed_attempt",
			1,
			-1,
			{"ip": ip, "attempt_type": attempt_type}
		)
		if not bool(gate_verdict.get("ok", true)):
			block_ip(ip, "Too many failed %s attempts" % attempt_type, _block_duration)
			_flag_ip(ip, "failed_attempts", int(gate_verdict.get("limit", 0)))
			return true

	if not _failed_attempts.has(ip):
		_failed_attempts[ip] = []

	# Clean old attempts
	var recent: Array = _failed_attempts[ip].filter(func(t): return now - t < window)
	recent.append(now)
	_failed_attempts[ip] = recent

	var count: int = recent.size()

	var context := {
		"ip": ip,
		"attempt_type": attempt_type,
		"recent_count": count,
		"max_allowed": _max_failed_attempts
	}

	var result := _rules_engine.evaluate("failed_attempt_check", context, _scope_stack)

	# Rule allows blocking (scope override) OR threshold exceeded
	if result["allow"] or count >= _max_failed_attempts:
		block_ip(ip, "Too many failed %s attempts" % attempt_type, _block_duration)
		_flag_ip(ip, "failed_attempts", count)
		return true

	_flag_ip(ip, "failed_attempts", count)
	return false

## Clear failed attempts for an IP
func _clear_failed_attempts(ip: String) -> void:
	_failed_attempts.erase(ip)

## Public alias for NetworkManager.track_failed_attempt -- preferred
## caller-facing name. Keeps the legacy record_failed_attempt working.
func track_failed_attempt(ip: String, attempt_type: String = "login") -> bool:
	return record_failed_attempt(ip, attempt_type)

## Block an IP temporarily
func block_ip(ip: String, reason: String, duration: int = -1) -> void:
	if duration < 0:
		duration = _block_duration

	var context := {
		"ip": ip,
		"reason": reason,
		"duration": duration
	}

	var result := _rules_engine.evaluate("block_ip", context, _scope_stack)

	if result["allow"]:
		var blocked_until := Time.get_unix_time_from_system() + duration
		_blocked_ips[ip] = {
			"blocked_until": blocked_until,
			"reason": reason
		}

		ip_blocked.emit(ip, reason, duration)
		GameLog.warn("AppFirewall: Blocked IP %s for %ds: %s" % [ip, duration, reason])
		_broadcast_admin_alert(
			"IP blocked %ds: %s (reason: %s)" % [duration, ip, reason]
		)

## Unblock an IP
func unblock_ip(ip: String) -> void:
	if _blocked_ips.has(ip):
		_blocked_ips.erase(ip)
		ip_unblocked.emit(ip)
		GameLog.info("AppFirewall: Unblocked IP %s" % ip)
		_broadcast_admin_alert("IP unblocked: %s" % ip)

## Check if an IP is blocked
func is_blocked(ip: String) -> bool:
	var status = can_connect(ip)
	return not status["allowed"]

## ============================================================================
## BANNING
## ============================================================================

## Issue a permanent ban
func ban_player(player_id: String, reason: String, banned_by: String = "system") -> void:
	var context := {
		"player_id": player_id,
		"reason": reason,
		"banned_by": banned_by,
		"duration": -1,
		"kind": "permanent"
	}

	var result := _rules_engine.evaluate("ban_player", context, _scope_stack)

	# Policy check: if rule denies, don't ban
	if not result["allow"]:
		GameLog.warn("AppFirewall: Ban denied by policy for %s: %s" % [player_id, result["reason"]])
		return

	_permanent_bans[player_id] = {
		"reason": reason,
		"banned_by": banned_by,
		"timestamp": Time.get_unix_time_from_system()
	}

	var ip = _player_ips.get(player_id, "unknown")
	ban_issued.emit(player_id, ip, reason, -1)
	GameLog.warn("AppFirewall: Permanent ban issued for %s (IP: %s): %s" % [player_id, ip, reason])
	_broadcast_admin_alert(
		"Player permanently banned: %s (reason: %s, by: %s)" % [player_id, reason, banned_by]
	)
	# Player-facing toast: the banned player must know. We don't know
	# whether they're still connected (they're about to be disconnected)
	# but the toast lands on their last-known client if any, and in the
	# reconnect attempt on a future login. SECURITY_BLOCKED -> ALERT + HIGH.
	# Dedupe key disambiguates permanent from temporary: an admin perm-banning
	# then temp-banning the same player (rare but valid) surfaces as two
	# distinct toasts in the audit log instead of collapsing to one.
	if is_instance_valid(NotificationService):
		NotificationService.notify(
			NotifKind.SECURITY_BLOCKED,
			"You have been permanently banned. Reason: %s" % reason,
			"AppFirewall",
			"ban_perm:%s" % player_id,
			{"reason": reason, "banned_by": banned_by, "duration": -1, "kind": "permanent"},
			player_id
		)

## Alias for ban_player with explicit duration arg (matches the call
## sites in NetworkManager.ban_player(..., -1) and AdminCommands).
func issue_ban(player_id: String, reason: String, banned_by: String = "system", duration_seconds: int = -1) -> void:
	if duration_seconds < 0:
		ban_player(player_id, reason, banned_by)
	else:
		temp_ban_player(player_id, duration_seconds, reason)

## Issue a temporary ban
func temp_ban_player(player_id: String, duration_seconds: int, reason: String) -> void:
	var expires := Time.get_unix_time_from_system() + duration_seconds
	_temporary_bans[player_id] = {
		"expires": expires,
		"reason": reason
	}

	var context := {
		"player_id": player_id,
		"reason": reason,
		"duration": duration_seconds,
		"kind": "temporary"
	}

	var result := _rules_engine.evaluate("ban_player", context, _scope_stack)

	# Policy check: if rule denies, revert and don't ban
	if not result["allow"]:
		_temporary_bans.erase(player_id)
		GameLog.warn("AppFirewall: Temp ban denied by policy for %s: %s" % [player_id, result["reason"]])
		return

	var ip = _player_ips.get(player_id, "unknown")
	ban_issued.emit(player_id, ip, reason, duration_seconds)
	GameLog.warn("AppFirewall: Temporary ban for %s (IP: %s, %ds): %s" % [player_id, ip, duration_seconds, reason])
	_broadcast_admin_alert(
		"Player temp-banned %ds: %s (reason: %s)" % [duration_seconds, player_id, reason]
	)
	if is_instance_valid(NotificationService):
		NotificationService.notify(
			NotifKind.SECURITY_BLOCKED,
			"You have been temporarily banned for %d seconds. Reason: %s" % [duration_seconds, reason],
			"AppFirewall",
			"ban_temp:%s" % player_id,
			{"reason": reason, "duration": duration_seconds, "kind": "temporary"},
			player_id
		)

## Lift a ban
func lift_ban(player_id: String) -> void:
	var was_banned := _permanent_bans.has(player_id) or _temporary_bans.has(player_id)

	_permanent_bans.erase(player_id)
	_temporary_bans.erase(player_id)

	if was_banned:
		ban_lifted.emit(player_id)
		GameLog.info("AppFirewall: Ban lifted for %s" % player_id)
		_broadcast_admin_alert("Ban lifted for %s" % player_id)
		# SECURITY_WARNING -> WARNING + LOW. Informational, not alert.
		if is_instance_valid(NotificationService):
			NotificationService.notify(
				NotifKind.SECURITY_WARNING,
				"Your ban has been lifted. You may reconnect.",
				"AppFirewall",
				"ban_lift:%s" % player_id,
				{"event": "ban_lifted"},
				player_id
			)

## Check if player is banned
func is_banned(player_id: String) -> bool:
	if _permanent_bans.has(player_id):
		return true
	if _temporary_bans.has(player_id):
		var ban: Dictionary = _temporary_bans[player_id]
		return ban["expires"] > Time.get_unix_time_from_system()
	return false

## Get ban info for a player
func get_ban_info(player_id: String) -> Dictionary:
	if _permanent_bans.has(player_id):
		return {
			"banned": true,
			"permanent": true,
			"reason": _permanent_bans[player_id]["reason"],
			"banned_by": _permanent_bans[player_id]["banned_by"],
			"timestamp": _permanent_bans[player_id]["timestamp"]
		}
	if _temporary_bans.has(player_id):
		var ban: Dictionary = _temporary_bans[player_id]
		return {
			"banned": true,
			"permanent": false,
			"reason": ban["reason"],
			"expires": ban["expires"],
			"remaining": max(0, int(ban["expires"] - Time.get_unix_time_from_system()))
		}
	return {"banned": false}

## ============================================================================
## IP FLAGGING (for monitoring)
## ============================================================================

## Public alias so NetworkManager can flag IPs without poking internals.
## Forwards to the internal _flag_ip bookkeeping.
func flag_ip(ip: String, flag_type: String, count: int = 1) -> void:
	_flag_ip(ip, flag_type, count)

## Flag an IP for suspicious activity (internal)
func _flag_ip(ip: String, flag_type: String, count: int) -> void:
	if not _flagged_ips.has(ip):
		_flagged_ips[ip] = {"flags": {}, "last_activity": Time.get_unix_time_from_system()}

	var data: Dictionary = _flagged_ips[ip]
	data["flags"][flag_type] = count
	data["last_activity"] = Time.get_unix_time_from_system()

	connection_flagged.emit(ip, flag_type, count)

## Get flagged IPs
func get_flagged_ips(min_flags: int = 1) -> Array:
	var result := []
	for ip in _flagged_ips.keys():
		var data: Dictionary = _flagged_ips[ip]
		var total_flags := 0
		for flag_type in data["flags"].keys():
			total_flags += data["flags"][flag_type]
		if total_flags >= min_flags:
			result.append({
				"ip": ip,
				"flags": data["flags"],
				"total": total_flags,
				"last_activity": data["last_activity"]
			})
	return result

## ============================================================================
## LOOKUP
## ============================================================================

## Get IP for a player ID
func get_player_ip(player_id: String) -> String:
	return _player_ips.get(player_id, "")

## Get player ID for an IP
func get_ip_players(ip: String) -> Array:
	var result := []
	for player_id in _player_ips.keys():
		if _player_ips[player_id] == ip:
			result.append(player_id)
	return result

## ============================================================================
## CLEANUP
## ============================================================================

## Perform cleanup of expired data
func cleanup() -> int:
	var now := Time.get_unix_time_from_system()
	var cleaned := 0

	# Clean expired blocks
	for ip in _blocked_ips.keys():
		if _blocked_ips[ip]["blocked_until"] <= now:
			_blocked_ips.erase(ip)
			cleaned += 1

	# Clean expired temporary bans
	for player_id in _temporary_bans.keys():
		if _temporary_bans[player_id]["expires"] <= now:
			_temporary_bans.erase(player_id)
			cleaned += 1

	# Clean old flagged IPs (no activity for 1 hour)
	for ip in _flagged_ips.keys():
		if now - _flagged_ips[ip]["last_activity"] > 3600:
			_flagged_ips.erase(ip)
			cleaned += 1

	# Clean empty connection counts
	for ip in _connection_counts.keys():
		if _connection_counts[ip] <= 0:
			_connection_counts.erase(ip)

	if cleaned > 0:
		GameLog.debug("AppFirewall: Cleaned %d expired entries" % cleaned)

	return cleaned

## Get firewall statistics
func get_stats() -> Dictionary:
	return {
		"blocked_ips": _blocked_ips.size(),
		"permanent_bans": _permanent_bans.size(),
		"temporary_bans": _temporary_bans.size(),
		"flagged_ips": _flagged_ips.size(),
		"active_connections": _player_ips.size(),
		"tracked_ips": _connection_counts.size()
	}

## ============================================================================
## ADMIN ALERTING
## ============================================================================
##
## Firewalls don't normally speak to the player, but admins need to know
## when bans, blocks, and other actions happen. We piggy-back on
## NotificationService so the in-game toast/chat pipeline that
## HudIntegrator already consumes shows admin alerts without each call
## site having to know about UI plumbing. Safe to call before
## NotificationService is autoloaded -- it just no-ops.

func _broadcast_admin_alert(message: String) -> void:
	# Fast path: frame-level dispatch through the typed-Kind pipeline.
	# ADMIN_ALERT maps to ALERT + HIGH. send_event() fires
	# notification_received unconditionally, so the toast/chat pipeline
	# lights up even when no players are in scope (server-only boot,
	# headless tests).
	if is_instance_valid(NotificationService):
		# Dedupe key includes a second-resolution time bucket plus the
		# message hash. The previous key was just the message hash, which
		# means two distinct admin actions with the same payload (rare but
		# real: two IP blocks for the same reason) collapse to one toast.
		# The time bucket is the only dedupe axis now; multiple distinct
		# actions in the same second still surface, but a single action
		# re-firing in the next second also surfaces (no false collapse).
		NotificationService.notify(
			NotifKind.ADMIN_ALERT,
			"[FIREWALL] " + message,
			"AppFirewall",
			"firewall:%d:%d" % [Time.get_ticks_msec() / 1000, message.hash()],
			{"message": message},
			"admins"
		)
		return

	# Fallback: pre-autoload or stripped-down boot (e.g. test mode without
	# the autoload tree). Just log it. The previous code tried a long chain
	# of dynamic fallbacks (Engine.has_singleton -> get_node_or_null ->
	# get_script().get("AlertScope") -> .call("server_wide") -> ...), all of
	# which were workarounds for the missing class_name on
	# NotificationService. With the frame's notify() verb, the typed entry
	# point is reachable in one call.
	GameLog.info("[FIREWALL] %s" % message)

## ============================================================================
## RECURSION GUARD INTEGRATION
## ============================================================================
##
## Per docs/architecture/security.md, the recursion guard is the
## agent-framework seatbelt. A block means an agent (or a runaway game
## loop) hit a depth limit -- that's a security event admins need to see.

func _on_recursion_block(context: String, current_depth: int, max_depth: int) -> void:
	# The recursion alert is a high-signal security event; we dispatch
	# it directly via NotificationService.notify() with SECURITY_BLOCKED
	# (not ADMIN_ALERT) so dashboards can subscribe to the kind
	# independently. The dedupe key includes the context so two
	# different runaway loops surface separately; the time bucket
	# (second resolution) lets repeat blocks within the same second
	# collapse but not across seconds. 0 dedupe window for this kind
	# (per KIND_WINDOW_OVERRIDES) means the time bucket is the only
	# deduplication.
	if not is_instance_valid(NotificationService):
		return
	NotificationService.notify(
		NotifKind.SECURITY_BLOCKED,
		"RecursionGuard: '%s' exceeded max depth %d (current=%d) -- possible DoS" % [
			context, max_depth, current_depth
		],
		"AppFirewall.RecursionGuard",
		"firewall:recursion:%s:%d" % [context, Time.get_ticks_msec() / 1000],
		{
			"context": context,
			"current_depth": current_depth,
			"max_depth": max_depth,
			"source": "firewall",
		},
		"admins"
	)

## Expose the firewall-owned guard so other services (connectors, agent
## tool calls, deep entity-tree walks) can call .enter() / .exit() against
## the same security-tracked instance.
func get_recursion_guard() -> RecursionGuard:
	return _recursion_guard


## The exit-time leak fix (was: "1 resources still in use at exit",
## res://core/frame/srv/scope.gd's GDScript). The scope tree apps
## circularly: every child Scope holds `parent`, and every parent's
## `children: Array[Scope]` holds the child back -- RefCounted pairs
## never drop to zero. Godot's exit teardown removes the autoload's
## script reference but the CYCLE keeps the script resource alive.
## Break the cycle when the autoload tree unwinds: sever the child
## links (the parent back-refs die with the objects). Idempotent: a
## second call is a no-op, so a scene-change + reboot round-trip is
## safe.
func _exit_tree() -> void:
	_sever_scope_tree()

func _sever_scope_tree() -> void:
	var stack: Array = [_ip_scope, _player_scope, _instance_scope, _shard_scope, _world_scope]
	for s in stack:
		if s != null and is_instance_valid(s):
			s.children.clear()
	_ip_scope = null
	_player_scope = null
	_instance_scope = null
	_shard_scope = null
	_world_scope = null
	_scope_stack = []
