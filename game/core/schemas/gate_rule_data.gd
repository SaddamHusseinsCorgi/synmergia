## GateRuleData - a data-authored rolling-window security gate.
##
## This is the generic second gate: QoS token buckets, equipment transitions,
## security checks and admin commands all retain their local laws, then ask
## GateService whether the caller is flooding the action. Rules are opt-in:
## an action with no record is unconfigured and therefore allowed, while a
## configured rule is authoritative and fail-closed when it says block.
##
## Scope is the owning surface ("qos", "security", "admin", or "*"). Action is
## the exact operation ("chat", "item_creation", "command", or "*").
extends Resource
class_name GateRuleData

@export var id: String = ""
@export var display_name: String = "Security Gate"
@export var description: String = ""

## Owning surface. Use "*" only for fallback records.
@export var scope: String = "*"
## Exact action inside the scope. Use "*" only for fallback records.
@export var action: String = "*"

## Rolling admission window. 0 disables the window cap (useful for a pure
## minimum-interval rule).
@export var window_ms: int = 1000
## Weighted events allowed in the window. 0 means unlimited in the window.
@export var max_events: int = 0
## Optional floor between admitted events. 0 disables the floor.
@export var min_interval_ms: int = 0
## Weight charged per admission. A trade can cost more than a chat line.
@export var cost: int = 1

## When false the keeper observes and reports but does not refuse. Use this
## to measure a new surface before turning enforcement on.
@export var block: bool = true
## Mark over-limit refusals as suspicious to AntiCheatService.
@export var suspicious: bool = true
## Emit a generic AntiCheat violation when the gate refuses. The alias
## "suspicious" is retained separately so a rule can be noisy without
## escalating every refusal.
@export var escalate: bool = true
## Record admitted events in AntiCheatService for audit trails. Off by
## default because busy surfaces would drown the history.
@export var audit: bool = false

## QoS priority hint for callers that map gate pressure onto scheduling.
## "critical", "interactive", "normal", or "bulk".
@export var qos_priority: String = "normal"

## Permission-level floor -> max_events override. Keys are stringified
## GateRuleData role levels (0, 10, 50, 100, 200); the highest floor at or
## below the caller's role wins. A role of -1 means unknown and uses
## max_events. Role levels come from PermissionManager or another
## server-side authority, never from a client packet.
@export var role_limits: Dictionary = {}


func is_valid() -> bool:
	return not id.is_empty() \
		and not action.is_empty() \
		and window_ms >= 0 \
		and max_events >= 0 \
		and min_interval_ms >= 0 \
		and cost >= 1


func rule_key() -> String:
	return "%s|%s" % [scope, action]


## Resolve the cap for a role. Unknown roles get the base cap; a matching
## floor override can raise or lower it.
func limit_for_role(role_level: int) -> int:
	if role_limits.is_empty() or role_level < 0:
		return max_events
	var chosen: int = max_events
	var best_floor: int = -1
	for raw_key in role_limits.keys():
		var floor: int = int(str(raw_key))
		if floor <= role_level and floor > best_floor:
			best_floor = floor
			chosen = int(role_limits[raw_key])
	return chosen
