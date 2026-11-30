## ScopeBandData - the authored reach ladder for skill verbs (data/balance).
##
## `ScopeBand` answers "how far does this tier reach"; the ROWS it answers from
## are content, not engine. Six verbs, each a six-row table keyed by upgrade
## level (0 = base, 1..5 = the GameTier rungs). A teleport row carries
## `range_m` / `scope`; every other verb carries `aoe` / `radius` /
## `max_targets` and, where the verb lengthens something, `duration_mult`.
##
## Consumed by `ScopeBand.install()`, which validates the whole record once and
## refuses it entirely on any malformed row: a half-read ladder (three verbs
## from data, three from a default) is worse than the documented refusal band.
extends Resource
class_name ScopeBandData

const VERBS: Array[String] = ["heal", "guard", "control", "rally", "teleport", "blast"]
const LEVELS: int = 6
const SCOPE_COUNT: int = 4

@export var id: String = "scope_bands"
@export var heal: Array[Dictionary] = []
@export var guard: Array[Dictionary] = []
@export var control: Array[Dictionary] = []
@export var rally: Array[Dictionary] = []
@export var teleport: Array[Dictionary] = []
@export var blast: Array[Dictionary] = []

func table_for(verb: String) -> Array:
	match verb:
		"heal":
			return heal
		"guard":
			return guard
		"control":
			return control
		"rally":
			return rally
		"teleport":
			return teleport
		"blast":
			return blast
	return []

## Every problem with this record; empty means usable.
func validate() -> Array[String]:
	var problems: Array[String] = []
	if id != "scope_bands":
		problems.append("id is '%s', expected 'scope_bands'" % id)
	for verb in VERBS:
		var table := table_for(verb)
		if table.size() != LEVELS:
			problems.append("%s has %d rows, needs %d" % [verb, table.size(), LEVELS])
			continue
		for level in table.size():
			problems.append_array(_row_problems(verb, level, table[level]))
	return problems

func _row_problems(verb: String, level: int, row) -> Array[String]:
	var where := "%s[%d]" % [verb, level]
	if not (row is Dictionary):
		return ["%s is not a row" % where]
	var problems: Array[String] = []
	if verb == "teleport":
		problems.append_array(_check_number(where, row, "range_m", 0.0))
		var scope = row.get("scope")
		if not (scope is int) or int(scope) < 0 or int(scope) >= SCOPE_COUNT:
			problems.append("%s.scope is %s, expected 0..%d" % [where, scope, SCOPE_COUNT - 1])
		return problems
	if not (row.get("aoe") is bool):
		problems.append("%s.aoe is not a bool" % where)
	problems.append_array(_check_number(where, row, "radius", 0.0))
	var cap = row.get("max_targets")
	if not (cap is int) or int(cap) < 0:
		problems.append("%s.max_targets is %s, expected an int >= 0 (0 = no cap)" % [where, cap])
	if row.has("duration_mult"):
		problems.append_array(_check_number(where, row, "duration_mult", 0.000001))
	return problems

func _check_number(where: String, row: Dictionary, key: String, minimum: float) -> Array[String]:
	var value = row.get(key)
	if not (value is float or value is int):
		return ["%s.%s is not a number" % [where, key]]
	if float(value) < minimum:
		return ["%s.%s is %s, expected >= %s" % [where, key, value, minimum]]
	return []
