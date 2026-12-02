## A11yExposureData - how far the accessibility/agent bridge reaches (data/balance).
##
## One authored number owns the lane's reach. The world entries in the snapshot
## AND the native Control proxies that mirror them are collected inside
## `world_radius`, so a screen reader and an agent are always looking at the
## same set of things -- two lanes, one radius.
##
## A missing or malformed record refuses WHOLE and leaves the service's
## documented default: a data mistake costs reach, never invents it (the same
## refusal shape ScopeBandData uses for the combat reach ladder).
extends Resource
class_name A11yExposureData

const DATA_ID := "a11y_exposure"
## The documented refusal value: what the lane falls back to when no authored
## record resolves. Matches the historical hardcoded radius.
const DEFAULT_RADIUS := 40.0
## An upper bound so a typo (400 for 40) cannot turn every snapshot into a
## whole-zone walk. Not a gameplay limit -- a guard against a units mistake.
const MAX_RADIUS := 500.0

@export var id: String = DATA_ID
@export var world_radius: float = DEFAULT_RADIUS
## When NOTHING is inside `world_radius`, the lane announces this many of the
## nearest bodies instead of going silent. 0 disables the signpost.
@export var fallback_count: int = 3
## How far the signpost may look. Separate from `world_radius` on purpose: the
## reach answers "can I act on this", the fallback answers "is there anything
## at all out there".
@export var fallback_radius: float = 160.0

## Every problem with this record; empty means usable.
func validate() -> Array[String]:
	var problems: Array[String] = []
	if id != DATA_ID:
		problems.append("id is '%s', expected '%s'" % [id, DATA_ID])
	if not is_finite(world_radius):
		problems.append("world_radius is not finite")
	elif world_radius < 1.0 or world_radius > MAX_RADIUS:
		problems.append("world_radius is %s, expected 1..%s meters" % [world_radius, MAX_RADIUS])
	if fallback_count < 0 or fallback_count > 10:
		problems.append("fallback_count is %s, expected 0..10" % fallback_count)
	if not is_finite(fallback_radius):
		problems.append("fallback_radius is not finite")
	elif fallback_radius < world_radius or fallback_radius > MAX_RADIUS * 4.0:
		problems.append("fallback_radius is %s, expected >= world_radius and <= %s" % [fallback_radius, MAX_RADIUS * 4.0])
	return problems

func is_valid() -> bool:
	return validate().is_empty()
