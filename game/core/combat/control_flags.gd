## ControlFlags - the one control vocabulary, read from the authored records.
##
## A control is a property of the EFFECT, not of its name. `debuff_stun` is a
## stun because its record says so (`effect_type = CONTROL` / `control_type`),
## and `debuff_void_snare` is a root for the same reason -- not because the id
## happens to start with a lucky prefix. The old prefix scan in `skill.gd`
## missed nine authored controls (`debuff_stun`, `debuff_void_snare`,
## `debuff_time_stop`, ...) because their names did not start with the magic
## words, so their skills never counted as carrying crowd control.
##
## Static and autoload-free on purpose, like `ScopeBand`: `skill.gd` is
## const-preloaded by script-mode probes and must classify effects without a
## booted `DataService`. Resolution is lazy and keyed by the repo's own law --
## filename == id -- so `res://data/status_effects/<id>.tres` is the record,
## and an unknown id is simply not a control.
extends RefCounted

const StatusEffectDataScript = preload("res://core/schemas/status_effect_data.gd")
const DIR: String = "res://data/status_effects/"

## effect_id -> {"known": bool, "control": bool, "taunt": bool}
static var _cache: Dictionary = {}

static func flags(effect_id: String) -> Dictionary:
	if _cache.has(effect_id):
		return _cache[effect_id]
	var found := {"known": false, "control": false, "taunt": false}
	var path := DIR + effect_id + ".tres"
	if effect_id != "" and ResourceLoader.exists(path):
		var record = load(path)
		if record != null:
			found.known = true
			found.control = (int(record.effect_type) == int(StatusEffectDataScript.EffectType.CONTROL)
					or int(record.control_type) != int(StatusEffectDataScript.ControlType.NONE))
			found.taunt = bool(record.is_taunt)
	_cache[effect_id] = found
	return found

## True when the authored record declares this effect a control payload.
static func is_control(effect_id: String) -> bool:
	return bool(flags(effect_id).control)

## True when the authored record declares this effect aggro control (a taunt).
## A taunt locks the aggro table; it is not a movement or cast lock, so it is
## its own flag rather than a ControlType.
static func is_taunt(effect_id: String) -> bool:
	return bool(flags(effect_id).taunt)

## True when a record exists for the id. A control-flag question about a
## missing record is answered "no" (above), but a lint can use this to catch
## a typo'd effect_id in skill data instead of silently dropping the effect.
static func known(effect_id: String) -> bool:
	return bool(flags(effect_id).known)

static func clear_cache() -> void:
	_cache = {}
