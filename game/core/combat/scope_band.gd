## ScopeBand - THE one ladder that turns a skill's upgrade TIER into a REACH.
##
## The upgrade ladder (common -> mythic, GameTier) already scaled numbers
## (damage_mult, range_mult, ...). What it could not express is a skill that
## changes KIND as it climbs: a heal that is single-target until it becomes a
## party-wide AoE, a blink that is a short hop until it folds you across a
## world, a guard aura that grows to cover the raid. That is a BAND, not a
## multiplier -- so it lives here, one table per VERB, keyed by upgrade level
## (0 = base, 1..5 = the GameTier rungs).
##
## This is the canonical reach vocabulary. A new skill does not invent its own
## scaling: it declares which verb it rides (heal / guard / control / teleport /
## rally / blast), opts in with `scope_bands`, and Skill.apply_scope_bands folds
## the matching table for its current tier. Adding a future verb means adding one
## table here plus one `case` in Skill.apply_scope_bands -- nothing else changes.
##
## The owner's laws:
##   * heal bands go AoE at epic and lose their target cap at the top.
##   * teleport bands climb from "someone has to be close" to cross-scope
##     (instance -> world -> planet) at mythic.
##   * guard bands widen the aura and lift the ally cap (the tank's Hold).
##   * control bands widen the AoE stun/taunt and lengthen it (the tank's grab).
##   * blast bands turn a single-target nuke into a hostile AoE at epic and lift
##     its cap at the top (the mage's blast).
## A class identity (Bender blinks, healer mends, tank holds) is enforced
## separately by required_role; this file only answers "how far does this tier
## reach".
##
## Pure and autoload-free (const-preloaded like CombatMath / CcImmunity) so
## script-mode probes resolve it without a scene tree.
extends RefCounted
class_name ScopeBand

## Scope a reach can cross. LOCAL never leaves the current world root; the
## higher rungs name the boundary a mythic-tier verb may step over.
const LOCAL: int = 0
const INSTANCE: int = 1
const WORLD: int = 2
const PLANET: int = 3

const SCOPE_NAMES: Array[String] = ["local", "instance", "world", "planet"]

## Upgrade level is clamped into 0..5 (base + the five GameTier rungs), so a
## garbage level falls back to base rather than indexing off the table.
const MAX_LEVEL: int = 5

## The verb families a band can describe. A skill rides exactly one for its
## reach; the runtime reads the matching table through `band_for`.
const VERB_HEAL: String = "heal"
const VERB_GUARD: String = "guard"
const VERB_CONTROL: String = "control"
const VERB_TELEPORT: String = "teleport"
const VERB_RALLY: String = "rally"
const VERB_BLAST: String = "blast"

## The record this ladder resolves from (game/data/balance/scope_bands.tres).
## `DataService.load_balance()` installs it; nothing else may.
const DATA_ID: String = "scope_bands"

## The refusal band: no sweep, one target, no reach, no lengthening. This is
## NOT a copy of an authored row -- it is what a missing or malformed record
## degrades to, so the failure mode is "single target" and never "silently
## grants AoE". `validate()` on the record is all-or-nothing for the same
## reason: three verbs from data and three from a default is a balance nobody
## authored.
const DEFAULT_BAND: Dictionary = {
        "aoe": false, "radius": 0.0, "max_targets": 1,
        "duration_mult": 1.0, "range_m": 0.0, "scope": 0,
}

## The verbs a band can describe, in the schema's order.
const VERBS: Array[String] = [VERB_HEAL, VERB_GUARD, VERB_CONTROL, VERB_RALLY, VERB_TELEPORT, VERB_BLAST]

## verb -> Array[Dictionary] (MAX_LEVEL+1 rows), installed from the record.
## A static cache keeps this file autoload-free (const-preloaded like
## CombatMath / CcImmunity) while still letting the record be the one source.
static var _tables: Dictionary = {}

## Install the authored ladder. Refuses the WHOLE record if any row is
## malformed, and says why -- a silent partial install would be worse than the
## default band, because it would look like data took effect.
static func install(data) -> bool:
        if data == null:
                return false
        var problems: Array = data.validate() if data.has_method("validate") else ["no validate()"]
        if not problems.is_empty():
                for p in problems:
                        push_warning("ScopeBand: refusing scope band record: %s" % p)
                return false
        var tables := {}
        for verb in VERBS:
                tables[verb] = data.table_for(verb)
        _tables = tables
        return true

## True once a validated record is installed. Probes that assert authored
## reach must check this (or install first) rather than trusting the default.
static func is_installed() -> bool:
        return not _tables.is_empty()

## Drop the installed ladder (tests do this to prove the refusal band).
static func uninstall() -> void:
        _tables = {}

static func _default_table() -> Array:
        var rows: Array = []
        for _i in MAX_LEVEL + 1:
                rows.append(DEFAULT_BAND.duplicate())
        return rows

## The table for a verb family. Unknown verbs fall back to the control table
## (the most conservative reach) so a typo degrades to base, never to nothing.
static func table_for(verb: String) -> Array:
        if _tables.has(verb):
                return _tables[verb]
        if _tables.has(VERB_CONTROL):
                return _tables[VERB_CONTROL]
        return _default_table()

static func _level(upgrade_level: int) -> int:
        return clampi(upgrade_level, 0, MAX_LEVEL)

## The band for any verb at an upgrade level. Always a valid dictionary, so a
## new verb can be wired without a null guard.
static func band_for(verb: String, upgrade_level: int) -> Dictionary:
        return table_for(verb)[_level(upgrade_level)]

## The heal band at an upgrade level. Always a valid dictionary.
static func heal_band(upgrade_level: int) -> Dictionary:
        return table_for(VERB_HEAL)[_level(upgrade_level)]

## The guard band at an upgrade level. Always a valid dictionary.
static func guard_band(upgrade_level: int) -> Dictionary:
        return table_for(VERB_GUARD)[_level(upgrade_level)]

## The control band at an upgrade level. Always a valid dictionary.
static func control_band(upgrade_level: int) -> Dictionary:
        return table_for(VERB_CONTROL)[_level(upgrade_level)]

## The teleport band at an upgrade level. Always a valid dictionary.
static func teleport_band(upgrade_level: int) -> Dictionary:
        return table_for(VERB_TELEPORT)[_level(upgrade_level)]

## The rally band at an upgrade level. Always a valid dictionary.
static func rally_band(upgrade_level: int) -> Dictionary:
        return table_for(VERB_RALLY)[_level(upgrade_level)]

## The blast band at an upgrade level. Always a valid dictionary.
static func blast_band(upgrade_level: int) -> Dictionary:
        return table_for(VERB_BLAST)[_level(upgrade_level)]

## True when a verb at this level sweeps a ring (epic-and-up for heal/guard/
## rally/blast, common-and-up for control).
static func is_aoe(verb: String, upgrade_level: int) -> bool:
        return bool(band_for(verb, upgrade_level).get("aoe", false))

## The sweep radius a band grants (the skill's own larger aoe_radius wins).
static func radius(verb: String, upgrade_level: int) -> float:
        return float(band_for(verb, upgrade_level).get("radius", 0.0))

## The ally/enemy cap a band grants; 0 means unlimited.
static func max_targets(verb: String, upgrade_level: int) -> int:
        return int(band_for(verb, upgrade_level).get("max_targets", 1))

## True when a heal at this level is a friendly AoE (epic and up).
static func heal_is_aoe(upgrade_level: int) -> bool:
        return is_aoe(VERB_HEAL, upgrade_level)

## The friendly cap for a heal at this level; 0 means unlimited.
static func heal_max_targets(upgrade_level: int) -> int:
        return max_targets(VERB_HEAL, upgrade_level)

## The sweep radius a heal band grants (the skill's own larger aoe_radius wins).
static func heal_radius(upgrade_level: int) -> float:
        return radius(VERB_HEAL, upgrade_level)

## True when a guard at this level sweeps allies (rare and up).
static func guard_is_aoe(upgrade_level: int) -> bool:
        return is_aoe(VERB_GUARD, upgrade_level)

## The ally cap for a guard at this level; 0 means unlimited.
static func guard_max_targets(upgrade_level: int) -> int:
        return max_targets(VERB_GUARD, upgrade_level)

## The sweep radius a guard band grants.
static func guard_radius(upgrade_level: int) -> float:
        return radius(VERB_GUARD, upgrade_level)

## The shield-duration multiplier a guard band grants.
static func guard_duration_mult(upgrade_level: int) -> float:
        return float(guard_band(upgrade_level).get("duration_mult", 1.0))

## True when a control at this level sweeps hostiles (rare and up).
static func control_is_aoe(upgrade_level: int) -> bool:
        return is_aoe(VERB_CONTROL, upgrade_level)

## The hostile cap for a control at this level; 0 means unlimited.
static func control_max_targets(upgrade_level: int) -> int:
        return max_targets(VERB_CONTROL, upgrade_level)

## The sweep radius a control band grants.
static func control_radius(upgrade_level: int) -> float:
        return radius(VERB_CONTROL, upgrade_level)

## The CC-duration multiplier a control band grants.
static func control_duration_mult(upgrade_level: int) -> float:
        return float(control_band(upgrade_level).get("duration_mult", 1.0))

## True when a blast at this level sweeps hostiles (epic and up).
static func blast_is_aoe(upgrade_level: int) -> bool:
        return is_aoe(VERB_BLAST, upgrade_level)

## The hostile cap for a blast at this level; 0 means unlimited.
static func blast_max_targets(upgrade_level: int) -> int:
        return max_targets(VERB_BLAST, upgrade_level)

## The sweep radius a blast band grants (the skill's own larger aoe_radius wins).
static func blast_radius(upgrade_level: int) -> float:
        return radius(VERB_BLAST, upgrade_level)

## The metre reach of a teleport at this level (0 at base: the skill's own
## authored value governs there).
static func teleport_range(upgrade_level: int) -> float:
        return float(teleport_band(upgrade_level).get("range_m", 0.0))

## The scope boundary a teleport at this level may cross.
static func teleport_scope(upgrade_level: int) -> int:
        return int(teleport_band(upgrade_level).get("scope", LOCAL))

## True when a teleport at this level may leave the current world (mythic).
static func teleport_crosses_scope(upgrade_level: int) -> bool:
        return teleport_scope(upgrade_level) > LOCAL

## Human-readable scope name ("local"/"instance"/"world"/"planet").
static func scope_name(scope: int) -> String:
        return SCOPE_NAMES[scope] if scope >= 0 and scope < SCOPE_NAMES.size() else "local"
