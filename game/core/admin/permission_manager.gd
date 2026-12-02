## PermissionManager - Central permission and audit system
## All admin operations MUST go through this system
extends Node

const DictStore = preload("res://adapters/persistence/dict_store.gd")

## Generic gate lookup. PermissionManager runs in script-mode receipts where
## the autoload may be absent, so a missing service fails open.
func _r_gateservice() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("GateService")) if tree and tree.root else null

## Permission levels (must match GameConfig.Security)
enum Level {
	PLAYER = 0,
	VIP = 10,
	MOD = 50,
	ADMIN = 100,
	OWNER = 200
}

## Audit log entry
class AuditEntry:
	var timestamp: float
	var admin_id: String
	var admin_level: int
	var action: String
	var target_id: String
	var details: Dictionary
	var success: bool
	var ip_address: String
	## Already written to its hour bucket (or loaded from one): a flush
	## appends only the entries that are not.
	var persisted: bool = false

	func _init(p_admin_id: String, p_action: String, p_target: String = "", p_details: Dictionary = {}, p_success: bool = true, p_ip: String = ""):
		timestamp = Time.get_unix_time_from_system()
		admin_id = p_admin_id
		# Inner class can't see outer class methods; resolve level via the
		# autoload shim that handles security + cache lookups.
		if SecurityService and p_admin_id != "":
			admin_level = SecurityService.get_player_permission_level(p_admin_id)
		else:
			admin_level = GameConfig.Security.PLAYER_LEVEL
		action = p_action
		target_id = p_target
		details = p_details
		success = p_success
		ip_address = p_ip

	func to_dict() -> Dictionary:
		return {
			"timestamp": timestamp,
			"admin_id": admin_id,
			"admin_level": admin_level,
			"action": action,
			"target_id": target_id,
			"details": details,
			"success": success,
			"ip_address": ip_address
		}

	static func _esc(text: String) -> String:
		return text.replace('[', '[lb]')

	func format_entry() -> String:
		var time_str := Time.get_datetime_string_from_unix_time(timestamp)
		var status := "[color=green]SUCCESS[/color]" if success else "[color=red]DENIED[/color]"
		return "[%s] %s (Lvl %d) %s -> %s %s" % [time_str, _esc(admin_id), admin_level, _esc(action), _esc(target_id), status]

## Player permission cache: player_id -> level
var _player_levels: Dictionary = {}

## Audit log
var _audit_log: Array = []
const MAX_AUDIT_LOG_SIZE: int = 1000

## Admin command rate limiting: admin_id -> {timestamp, count}
var _admin_command_log: Dictionary = {}
const ADMIN_RATE_LIMIT: int = 30  # Max admin commands per minute
const ADMIN_RATE_WINDOW: int = 60000  # 1 minute in ms

## Last validation time cache
var _validation_cache: Dictionary = {}  # player_id -> {time, level}
const VALIDATION_CACHE_TTL: int = 5000  # 5 seconds

## Audit persistence key prefix
const _audit_kv_prefix := "audit:log:"

## Batch flush timer
var _audit_flush_timer: Timer = null

func _ready() -> void:
	GameLog.info("PermissionManager: Initialized")
	_load_audit_log()
	_setup_audit_flush_timer()


func _setup_audit_flush_timer() -> void:
	_audit_flush_timer = Timer.new()
	_audit_flush_timer.name = "AuditFlushTimer"
	_audit_flush_timer.wait_time = 30.0  # Flush every 30 seconds
	_audit_flush_timer.timeout.connect(_flush_audit_log)
	_audit_flush_timer.one_shot = false
	add_child(_audit_flush_timer)
	_audit_flush_timer.start()


func _load_audit_log() -> void:
	var store := DictStore.new()
	var keys: Array = store.all_keys()
	var audit_keys: Array = []
	for key in keys:
		if key.begins_with(_audit_kv_prefix):
			audit_keys.append(key)

	if not audit_keys.is_empty():
		var results: Dictionary = store.get_many(audit_keys)
		for key in audit_keys:
			for entry_data in _audit_bucket_rows(results.get(key)):
				if entry_data is Dictionary:
					var entry = AuditEntry.new(
						entry_data.get("admin_id", ""),
						entry_data.get("action", ""),
						entry_data.get("target_id", ""),
						entry_data.get("details", {}),
						entry_data.get("success", true),
						entry_data.get("ip_address", "")
					)
					entry.timestamp = float(entry_data.get("timestamp", 0.0))
					entry.admin_level = int(entry_data.get("admin_level", 0))
					entry.persisted = true
					_audit_log.append(entry)

	# The log is newest-first (_audit pushes to the front); buckets come back
	# in no particular order, so sort before trimming the oldest.
	_audit_log.sort_custom(func(a, b): return a.timestamp > b.timestamp)
	while _audit_log.size() > MAX_AUDIT_LOG_SIZE:
		_audit_log.pop_back()


## The rows of one stored bucket. DictStore.set_batch only persists a
## non-empty Dictionary (anything else ERASES the key), so a bucket is
## {"entries": [row...]}.
func _audit_bucket_rows(stored) -> Array:
	if stored is Dictionary:
		var rows = stored.get("entries", [])
		return rows if rows is Array else []
	return []


## Append every not-yet-persisted entry to the hour bucket of its OWN
## timestamp (append-only: an entry lands in exactly one bucket, once).
func _flush_audit_log() -> void:
	var by_bucket: Dictionary = {}
	for entry in _audit_log:
		if entry.persisted:
			continue
		var bucket_key := _audit_kv_prefix + str(int(entry.timestamp / 3600.0))
		if not by_bucket.has(bucket_key):
			by_bucket[bucket_key] = []
		by_bucket[bucket_key].append(entry)
	if by_bucket.is_empty():
		return

	var store := DictStore.new()
	var stored: Dictionary = store.get_many(by_bucket.keys())
	var batch: Dictionary = {}
	var written := 0
	for bucket_key in by_bucket:
		var rows: Array = _audit_bucket_rows(stored.get(bucket_key)).duplicate()
		for entry in by_bucket[bucket_key]:
			rows.append(entry.to_dict())
			written += 1
		batch[bucket_key] = {"entries": rows}
	store.set_batch(batch)
	for bucket_key in by_bucket:
		for entry in by_bucket[bucket_key]:
			entry.persisted = true
	GameLog.debug("PermissionManager: Flushed %d audit entries to %d bucket(s)" % [written, by_bucket.size()])


func _audit(admin_id: String, action: String, target_id: String = "",
		details: Dictionary = {}, success: bool = true) -> void:
	var entry := AuditEntry.new(admin_id, action, target_id, details, success)
	_audit_log.push_front(entry)

	# Trim log
	while _audit_log.size() > MAX_AUDIT_LOG_SIZE:
		_audit_log.pop_back()

	# Log to file/console
	var entry_str := entry.format_entry()
	GameLog.info("AUDIT: " + entry_str)

	# Emit signal for external logging (Discord, etc.)
	admin_action.emit(entry)

func _log_deny(admin_id: String, action: String, target_id: String,
		details: Dictionary, ip_address: String) -> void:
	var entry := AuditEntry.new(admin_id, action, target_id, details, false, ip_address)
	_audit_log.push_front(entry)

	GameLog.warn("AUDIT_DENIED: " + entry.format_entry())

func _log_action(admin_id: String, action: String, target_id: String,
		details: Dictionary, success: bool, ip_address: String) -> void:
	var entry := AuditEntry.new(admin_id, action, target_id, details, success, ip_address)
	_audit_log.push_front(entry)
	if success:
		GameLog.info("AUDIT_ALLOWED: " + entry.format_entry())
	else:
		GameLog.warn("AUDIT_DENIED: " + entry.format_entry())

## ============================================================================
## CORE PERMISSION CHECKS
## ============================================================================

## Check if a player has required permission level
func has_permission(player_id: String, required_level: int) -> bool:
	if player_id == "":
		return false

	# Always deny empty player IDs
	if player_id.strip_edges() == "":
		_log_deny(player_id, "has_permission", "", {"reason": "empty_id"}, "")
		return false

	# Check cache first
	var cached := _get_cached_level(player_id)
	if cached != -1:
		return cached >= required_level

	# Get level from source (SecurityService or database)
	var level := _get_player_level_internal(player_id)

	# Cache it
	_validation_cache[player_id] = {
		"time": Time.get_ticks_msec(),
		"level": level
	}

	return level >= required_level

## Check if player is at least MOD level
func is_moderator(player_id: String) -> bool:
	return has_permission(player_id, Level.MOD)

## Check if player is at least ADMIN level
func is_admin(player_id: String) -> bool:
	return has_permission(player_id, Level.ADMIN)

## Check if player is OWNER level
func is_owner(player_id: String) -> bool:
	return has_permission(player_id, Level.OWNER)

## Get player's permission level
func get_player_level(player_id: String) -> int:
	if player_id == "":
		return Level.PLAYER

	var cached := _get_cached_level(player_id)
	if cached != -1:
		return cached

	return _get_player_level_internal(player_id)

## ============================================================================
## SECURED ADMIN OPERATIONS
## All admin commands MUST use these methods
## ============================================================================

## Execute a secured admin operation
func execute_secured(admin_id: String, action: String, target_id: String = "",
		details: Dictionary = {}, ip_address: String = "") -> Dictionary:

	# Step 1: Validate admin session
	var validation := _validate_admin_session(admin_id, ip_address)
	if not validation.success:
		_log_deny(admin_id, action, target_id, validation, ip_address)
		return validation

	# Step 2: Local rate limit check
	var rate_check := _check_admin_rate_limit(admin_id)
	if not rate_check.success:
		_log_deny(admin_id, action, target_id, rate_check, ip_address)
		return rate_check

	# Step 3: Generic second gate, with the server-side role level. The
	# local counter stays the first line; this catches a caller that reaches
	# execute_secured through a different path or a retuned local window.
	var gate_check := _check_generic_gate(admin_id, action, target_id)
	if not bool(gate_check.get("success", true)):
		_log_deny(admin_id, action, target_id, gate_check, ip_address)
		return gate_check

	# Step 4: Execute the action (caller must implement actual logic)
	_log_action(admin_id, action, target_id, details, true, ip_address)

	return {"success": true, "message": "Action allowed"}

## Generic gate for admin commands. Role limits are resolved from the same
## PermissionManager level the session validator uses; the browser never
## supplies this value.
func _check_generic_gate(admin_id: String, action: String, target_id: String) -> Dictionary:
	var gate: Node = _r_gateservice()
	if gate == null or not gate.has_method("admit"):
		return {"success": true}
	var level: int = get_player_level(admin_id)
	var verdict: Dictionary = gate.admit(
		admin_id,
		"admin",
		"command",
		1,
		level,
		{"command": action, "target_id": target_id}
	)
	if bool(verdict.get("ok", true)):
		return {"success": true}
	var retry_ms: int = int(verdict.get("retry_after_ms", 0))
	var retry_s: int = int(ceil(float(retry_ms) / 1000.0))
	return {
		"success": false,
		"message": "Too many admin commands. Wait %d seconds." % retry_s,
		"code": "GATE_RATE_LIMITED",
		"retry_after_ms": retry_ms,
	}

## Validate admin session is legitimate
func _validate_admin_session(admin_id: String, ip_address: String) -> Dictionary:
	# Check for empty/invalid admin ID
	if admin_id.strip_edges() == "":
		return {"success": false, "message": "Invalid admin session", "code": "INVALID_SESSION"}

	# Check permission level
	var level := get_player_level(admin_id)
	if level < Level.MOD:
		return {"success": false, "message": "Insufficient permissions", "code": "INSUFFICIENT_PERMS"}

	# Check if player is online (if PlayerManager exists)
	if PlayerManager and not PlayerManager.is_player_online(admin_id):
		# Admins should be online to use admin tools
		return {"success": false, "message": "Admin must be online", "code": "NOT_ONLINE"}

	# Check if admin is restricted themselves
	if SecurityService and SecurityService.is_restricted(admin_id, "admin"):
		return {"success": false, "message": "Admin tools suspended", "code": "ADMIN_SUSPENDED"}

	return {"success": true}

## Check rate limit for admin commands
func _check_admin_rate_limit(admin_id: String) -> Dictionary:
	var now := Time.get_ticks_msec()

	if not _admin_command_log.has(admin_id):
		_admin_command_log[admin_id] = {"count": 0, "window_start": now}

	var log: Dictionary = _admin_command_log[admin_id]

	# Reset window if expired
	if now - log["window_start"] > ADMIN_RATE_WINDOW:
		log["count"] = 0
		log["window_start"] = now

	# Check limit
	if log["count"] >= ADMIN_RATE_LIMIT:
		return {
			"success": false,
			"message": "Too many admin commands. Wait %d seconds." % ((ADMIN_RATE_WINDOW - (now - log["window_start"])) / 1000),
			"code": "RATE_LIMITED"
		}

	# Increment counter
	log["count"] += 1

	return {"success": true}

## ============================================================================
## RESTRICTION OPERATIONS (Secured)
## ============================================================================

## Restrict a player (requires ADMIN level)
func restrict(admin_id: String, target_id: String, restriction_type: String,
		duration_seconds: int, reason: String = "") -> Dictionary:

	var check := execute_secured(admin_id, "restrict", target_id, {
		"type": restriction_type,
		"duration": duration_seconds,
		"reason": reason
	})

	if not check.success:
		return check

	# Execute restriction
	if SecurityService:
		SecurityService.restrict_player(target_id, restriction_type, duration_seconds)

	# Log success
	_audit(admin_id, "RESTRICT", target_id, {
		"type": restriction_type,
		"duration": duration_seconds,
		"reason": reason
	}, true)

	return {"success": true, "message": "Player restricted"}

## Unrestrict a player (requires ADMIN level)
func unrestrict(admin_id: String, target_id: String, restriction_type: String = "") -> Dictionary:
	var check := execute_secured(admin_id, "unrestrict", target_id, {
		"type": restriction_type
	})

	if not check.success:
		return check

	if SecurityService:
		SecurityService.unrestrict_player(target_id, restriction_type)

	_audit(admin_id, "UNRESTRICT", target_id, {
		"type": restriction_type
	}, true)

	return {"success": true, "message": "Player unrestricted"}

## Mute a player (requires MOD level)
func mute(admin_id: String, target_id: String, duration_seconds: int = 300) -> Dictionary:
	if not has_permission(admin_id, Level.MOD):
		return {"success": false, "message": "MOD level required", "code": "INSUFFICIENT_PERMS"}

	if SecurityService:
		SecurityService.restrict_player(target_id, "chat", duration_seconds)

	_audit(admin_id, "MUTE", target_id, {"duration": duration_seconds}, true)

	return {"success": true, "message": "Player muted"}

## Unmute a player (requires MOD level)
func unmute(admin_id: String, target_id: String) -> Dictionary:
	if not has_permission(admin_id, Level.MOD):
		return {"success": false, "message": "MOD level required", "code": "INSUFFICIENT_PERMS"}

	if SecurityService:
		SecurityService.unrestrict_player(target_id, "chat")

	_audit(admin_id, "UNMUTE", target_id, {}, true)

	return {"success": true, "message": "Player unmuted"}

## Kick a player (requires MOD level)
func kick(admin_id: String, target_id: String, reason: String = "") -> Dictionary:
	if not has_permission(admin_id, Level.MOD):
		return {"success": false, "message": "MOD level required", "code": "INSUFFICIENT_PERMS"}

	# Cannot kick higher-level players
	if get_player_level(target_id) > get_player_level(admin_id):
		return {"success": false, "message": "Cannot kick higher-level player", "code": "HIERARCHY_VIOLATION"}

	_audit(admin_id, "KICK", target_id, {"reason": reason}, true)

	# Emit kick signal
	player_kicked.emit(target_id, reason, admin_id)

	return {"success": true, "message": "Player kicked"}

## Ban a player (requires ADMIN level)
func ban(admin_id: String, target_id: String, duration_seconds: int = -1,
		reason: String = "") -> Dictionary:

	if not has_permission(admin_id, Level.ADMIN):
		return {"success": false, "message": "ADMIN level required", "code": "INSUFFICIENT_PERMS"}

	# Cannot ban higher-level players
	if get_player_level(target_id) >= get_player_level(admin_id):
		return {"success": false, "message": "Cannot ban equal or higher-level player", "code": "HIERARCHY_VIOLATION"}

	var actual_duration := 31536000 if duration_seconds == -1 else duration_seconds  # 1 year default

	if SecurityService:
		SecurityService.restrict_player(target_id, "all", actual_duration)

	_audit(admin_id, "BAN", target_id, {
		"duration": duration_seconds,
		"reason": reason
	}, true)

	# Emit ban signal
	player_banned.emit(target_id, duration_seconds, reason, admin_id)

	return {"success": true, "message": "Player banned"}

## ============================================================================
## PLAYER MANAGEMENT (Secured)
## ============================================================================

## Look up player info (requires MOD level to view others, any level for self)
func lookup_player(admin_id: String, target_id: String) -> Dictionary:
	# Can always lookup self, but need MOD for others
	if admin_id != target_id and not has_permission(admin_id, Level.MOD):
		return {"success": false, "message": "MOD level required", "code": "INSUFFICIENT_PERMS"}

	# Execute secured check
	var check := execute_secured(admin_id, "lookup", target_id)
	if not check.success:
		return check

	# Build player info
	var info := _get_player_info(target_id)

	_audit(admin_id, "LOOKUP", target_id, {}, true)

	return {"success": true, "info": info}

## ============================================================================
## CONFIGURATION (Secured)
## ============================================================================

## Modify security config (requires ADMIN level)
func set_config(admin_id: String, key: String, value) -> Dictionary:
	if not has_permission(admin_id, Level.ADMIN):
		return {"success": false, "message": "ADMIN level required", "code": "INSUFFICIENT_PERMS"}

	# Verify key exists
	var valid_keys := [
		"MIN_NAME_LENGTH", "MAX_NAME_LENGTH", "RESERVED_NAMES",
		"MAX_MESSAGE_LENGTH", "PLAYER_LEVEL", "VIP_LEVEL",
		"ENABLE_SECURITY_ALERTS", "ALERT_ON_RATE_LIMIT", "ALERT_ON_CHEAT",
		"MAX_LOGIN_ATTEMPTS", "LOCKOUT_DURATION_MINUTES", "PASSWORD_MIN_LENGTH"
	]
	if key not in valid_keys:
		return {"success": false, "message": "Invalid config key", "code": "INVALID_KEY"}

	# Check for dangerous keys
	var dangerous_keys := ["ADMIN_PASSWORD", "SECRET_KEY", "ENCRYPTION_KEY", "DATABASE_URL"]
	if dangerous_keys.any(func(k): return key.to_lower().contains(k.to_lower())):
		_audit(admin_id, "CONFIG_CHANGE_DENIED", "", {"key": key}, false)
		return {"success": false, "message": "Cannot modify security-sensitive key", "code": "FORBIDDEN"}

	# Apply change using GameConfig.set_security_value()
	if GameConfig and GameConfig.set_security_value(key, value):
		_audit(admin_id, "CONFIG_CHANGE", "", {"key": key, "value": value}, true)
		return {"success": true, "message": "Config updated"}
	else:
		_audit(admin_id, "CONFIG_CHANGE_DENIED", "", {"key": key}, false)
		return {"success": false, "message": "Invalid config key", "code": "INVALID_KEY"}


## ============================================================================
## AUDIT LOGGING
## ============================================================================

## Get recent audit log
func get_audit_log(limit: int = 100, admin_filter: String = "",
		action_filter: String = "") -> Array:

	var results: Array = []

	for entry: AuditEntry in _audit_log:
		if admin_filter != "" and entry.admin_id != admin_filter:
			continue
		if action_filter != "" and entry.action != action_filter:
			continue
		results.append(entry.to_dict())
		if results.size() >= limit:
			break

	return results

## Get audit log as formatted string
func get_audit_log_string(limit: int = 50) -> String:
	var output := "[color=yellow]=== Recent Admin Actions ===[/color]\n\n"

	var count: int = 0
	for entry: AuditEntry in _audit_log:
		output += entry.format_entry() + "\n"
		count += 1
		if count >= limit:
			break

	if count == 0:
		output += "[color=gray]No admin actions recorded[/color]"

	return output

## ============================================================================
## INTERNAL HELPERS
## ============================================================================

func _get_player_level_internal(player_id: String) -> int:
	# Check SecurityService first
	if SecurityService:
		return SecurityService.get_player_permission_level(player_id)

	# Fallback to config defaults
	return GameConfig.Security.PLAYER_LEVEL

func _get_cached_level(player_id: String) -> int:
	if _validation_cache.has(player_id):
		var cached: Dictionary = _validation_cache[player_id]
		if Time.get_ticks_msec() - cached["time"] < VALIDATION_CACHE_TTL:
			return cached["level"]
	return -1

func _get_player_info(player_id: String) -> Dictionary:
	var info := {
		"id": player_id,
		"level": get_player_level(player_id),
		"level_name": _get_level_name(get_player_level(player_id))
	}

	# Add restriction info
	if SecurityService:
		info["restricted_chat"] = SecurityService.is_restricted(player_id, "chat")
		info["restricted_trade"] = SecurityService.is_restricted(player_id, "trade")
		info["active_restrictions"] = SecurityService.get_active_restrictions(player_id)

	# Add online status
	if PlayerManager:
		info["online"] = PlayerManager.is_player_online(player_id)

	return info

func _get_level_name(level: int) -> String:
	match level:
		Level.PLAYER: return "Player"
		Level.VIP: return "VIP"
		Level.MOD: return "Moderator"
		Level.ADMIN: return "Admin"
		Level.OWNER: return "Owner"
		_: return "Unknown"

## ============================================================================
## MAINTENANCE
## ============================================================================

func _process(delta: float) -> void:
	# Cleanup old validation cache entries
	var now := Time.get_ticks_msec()
	var expired: Array = []

	for player_id in _validation_cache.keys():
		if now - _validation_cache[player_id]["time"] > VALIDATION_CACHE_TTL * 10:
			expired.append(player_id)

	for player_id in expired:
		_validation_cache.erase(player_id)

	# Cleanup rate limit logs for inactive admins
	var inactive_admins: Array = []
	for admin_id in _admin_command_log.keys():
		if now - _admin_command_log[admin_id]["window_start"] > ADMIN_RATE_WINDOW * 5:
			inactive_admins.append(admin_id)

	for admin_id in inactive_admins:
		_admin_command_log.erase(admin_id)

## ============================================================================
## SIGNALS
## ============================================================================

signal admin_action(entry: AuditEntry)
signal player_kicked(player_id: String, reason: String, admin_id: String)
signal player_banned(player_id: String, duration: int, reason: String, admin_id: String)
