extends SceneTree

## Scope bands -- the upgrade TIER -> REACH ladder.
##
## The upgrade ladder scaled numbers (damage_mult, range_mult, ...) but could
## not express a skill that changes KIND as it climbs. ScopeBand owns that:
##
##   1. A heal is single-target until the epic band, then a friendly AoE with
##      no cap at the top (owner: "aoe bands at upgrades epic and higher, all
##      friendlies healed, no limit at high tier").
##   2. A teleport reaches further each tier and crosses scopes (instance ->
##      world -> planet) at mythic.
##
## Checks the pure tables, the Skill wiring (apply_scope_bands), and a LIVE
## banded heal over the real EntityService sweep: friends are mended, the
## enemy in the same radius is not.
##
## Run: godot --headless --path . --script res://tests/test_scope_bands.gd

const ScopeBand = preload("res://core/combat/scope_band.gd")
const CombatSkill = preload("res://core/combat/skill.gd")
const EntityScript = preload("res://core/entities/entity.gd")

var _passed: int = 0
var _failed: int = 0

func _init() -> void:
        call_deferred("_run")

func _ok(msg: String) -> void:
        _passed += 1
        print("  [OK] ", msg)

func _fail(msg: String) -> void:
        _failed += 1
        print("  [FAIL] ", msg)

func _finish() -> void:
        print("--- SCOPE BANDS: %d passed, %d failed ---" % [_passed, _failed])
        quit(0 if _failed == 0 else 1)

func _run() -> void:
        # The ladder is authored data now (data/balance/scope_bands.tres), installed
        # exactly the way DataService.load_balance() installs it at boot. Without it
        # the runtime is deliberately single-target, so every leg below needs it.
        var record = load("res://data/balance/scope_bands.tres")
        if ScopeBand.install(record):
                _ok("the authored scope band record installs")
        else:
                _fail("the authored scope band record installs")
                _finish()
                return

        # --- 1. The heal band: single-target -> friendly AoE at epic ---
        if not ScopeBand.heal_is_aoe(0) and not ScopeBand.heal_is_aoe(2):
                _ok("a heal is single-target through the rare band (levels 0-2)")
        else:
                _fail("a heal went AoE before the epic band")
        if ScopeBand.heal_is_aoe(3) and ScopeBand.heal_is_aoe(5):
                _ok("a heal is a friendly AoE from the epic band up (levels 3-5)")
        else:
                _fail("the epic band did not turn the heal into an AoE")
        if ScopeBand.heal_max_targets(2) == 1 and ScopeBand.heal_max_targets(5) == 0:
                _ok("the heal cap lifts to unlimited at the top (rare=1, mythic=0/unlimited)")
        else:
                _fail("the heal target cap is wrong: rare=%d mythic=%d" % [ScopeBand.heal_max_targets(2), ScopeBand.heal_max_targets(5)])
        if ScopeBand.heal_radius(3) > 0.0 and ScopeBand.heal_radius(5) > ScopeBand.heal_radius(3):
                _ok("the heal AoE radius widens with the band (epic %.0f -> mythic %.0f)" % [ScopeBand.heal_radius(3), ScopeBand.heal_radius(5)])
        else:
                _fail("the heal AoE radius did not widen across bands")

        # --- 2. The teleport band: reach climbs, mythic crosses scope ---
        var reaches: Array[float] = []
        for lvl in range(1, 6):
                reaches.append(ScopeBand.teleport_range(lvl))
        var monotonic := true
        for i in range(1, reaches.size()):
                if reaches[i] <= reaches[i - 1]:
                        monotonic = false
        if monotonic:
                _ok("teleport reach climbs every tier (%s m)" % str(reaches))
        else:
                _fail("teleport reach is not monotonic across tiers: %s" % str(reaches))
        if ScopeBand.teleport_range(4) >= 10000.0:
                _ok("the legendary band folds ~10 km (%.0f m)" % ScopeBand.teleport_range(4))
        else:
                _fail("the legendary teleport band is under 10 km (%.0f m)" % ScopeBand.teleport_range(4))
        if not ScopeBand.teleport_crosses_scope(4) and ScopeBand.teleport_crosses_scope(5):
                _ok("only the mythic band crosses scopes (legendary stays local)")
        else:
                _fail("the scope-crossing boundary is wrong (legendary crosses=%s mythic crosses=%s)" % [ScopeBand.teleport_crosses_scope(4), ScopeBand.teleport_crosses_scope(5)])
        if ScopeBand.teleport_scope(5) == ScopeBand.PLANET:
                _ok("the mythic teleport reaches PLANET scope")
        else:
                _fail("the mythic teleport scope is %s, expected planet" % ScopeBand.scope_name(ScopeBand.teleport_scope(5)))

        # --- 2b. The blast band: single-target -> hostile AoE at epic ---
        if not ScopeBand.blast_is_aoe(0) and not ScopeBand.blast_is_aoe(2):
                _ok("a blast is single-target through the rare band (levels 0-2)")
        else:
                _fail("a blast went AoE before the epic band")
        if ScopeBand.blast_is_aoe(3) and ScopeBand.blast_is_aoe(5):
                _ok("a blast is a hostile AoE from the epic band up (levels 3-5)")
        else:
                _fail("the epic band did not turn the blast into an AoE")
        if ScopeBand.blast_max_targets(2) == 1 and ScopeBand.blast_max_targets(3) == 4 and ScopeBand.blast_max_targets(5) == 0:
                _ok("the blast cap is 1 -> 4 (epic) -> unlimited (mythic)")
        else:
                _fail("the blast target cap is wrong: rare=%d epic=%d mythic=%d" % [ScopeBand.blast_max_targets(2), ScopeBand.blast_max_targets(3), ScopeBand.blast_max_targets(5)])
        if ScopeBand.blast_radius(3) > 0.0 and ScopeBand.blast_radius(5) > ScopeBand.blast_radius(3):
                _ok("the blast AoE radius widens with the band (epic %.0f -> mythic %.0f)" % [ScopeBand.blast_radius(3), ScopeBand.blast_radius(5)])
        else:
                _fail("the blast AoE radius did not widen across bands")

        # --- 3. Skill wiring: apply_scope_bands folds the tables in ---
        var ds = root.get_node_or_null("DataService")
        if ds == null:
                _fail("DataService autoload missing")
                _finish()
                return
        var nova_schema = ds.get_skill("human_cleric_holy_nova")
        if nova_schema == null:
                _fail("human_cleric_holy_nova did not load")
        else:
                var rare = CombatSkill.from_schema(nova_schema)
                rare.scope_bands = true
                rare.upgrade_level = 2
                rare.apply_scope_bands()
                if not rare.heal_aoe:
                        _ok("holy_nova at the rare band is still single-target")
                else:
                        _fail("holy_nova went AoE at the rare band")
                var epic = CombatSkill.from_schema(nova_schema)
                epic.scope_bands = true
                epic.upgrade_level = 3
                epic.apply_scope_bands()
                if epic.heal_aoe and epic.heal_max_targets == 0 and epic.heal_aoe_radius > 0.0:
                        _ok("holy_nova at the epic band is an uncapped friendly AoE (r=%.0f)" % epic.heal_aoe_radius)
                else:
                        _fail("holy_nova at epic did not become an uncapped AoE (aoe=%s cap=%d r=%.1f)" % [epic.heal_aoe, epic.heal_max_targets, epic.heal_aoe_radius])

        var phase_schema = ds.get_skill("akkan_seer_phase_shift")
        if phase_schema == null:
                _fail("akkan_seer_phase_shift did not load")
        else:
                var blink = CombatSkill.from_schema(phase_schema)
                blink.upgrade_level = 5
                blink.apply_scope_bands()
                if blink.teleport_distance >= 50000.0 and blink.teleport_scope == ScopeBand.PLANET:
                        _ok("phase_shift at the mythic band reaches %.0f m across PLANET scope" % blink.teleport_distance)
                else:
                        _fail("phase_shift at mythic is %.0f m / scope %s" % [blink.teleport_distance, ScopeBand.scope_name(blink.teleport_scope)])

        # --- 3b. The blast fold on a real mage skill ---
        # synthetic_system_nuke is a single-target nuke in data; the band is what
        # turns it into a hostile ring. At rare it must stay single-target (cap 1),
        # at epic it fans (cap 4), and its band radius feeds aoe_radius so the
        # hitbox sweep and the band agree on the ring.
        var nuke_schema = ds.get_skill("synthetic_system_nuke")
        if nuke_schema == null:
                _fail("synthetic_system_nuke did not load")
        else:
                var nuke_rare = CombatSkill.from_schema(nuke_schema)
                nuke_rare.upgrade_level = 2
                nuke_rare.apply_scope_bands()
                if not nuke_rare.blast_aoe and nuke_rare.blast_max_targets == 1:
                        _ok("system_nuke at the rare band stays single-target (cap 1)")
                else:
                        _fail("system_nuke went AoE at the rare band (aoe=%s cap=%d)" % [nuke_rare.blast_aoe, nuke_rare.blast_max_targets])
                var nuke_epic = CombatSkill.from_schema(nuke_schema)
                nuke_epic.upgrade_level = 3
                nuke_epic.apply_scope_bands()
                if nuke_epic.blast_aoe and nuke_epic.blast_max_targets == 4 and nuke_epic.aoe_radius > 0.0:
                        _ok("system_nuke at the epic band is a capped hostile AoE (cap 4, r=%.0f)" % nuke_epic.aoe_radius)
                else:
                        _fail("system_nuke at epic did not fan (aoe=%s cap=%d r=%.1f)" % [nuke_epic.blast_aoe, nuke_epic.blast_max_targets, nuke_epic.aoe_radius])
                var nuke_mythic = CombatSkill.from_schema(nuke_schema)
                nuke_mythic.upgrade_level = 5
                nuke_mythic.apply_scope_bands()
                if nuke_mythic.blast_aoe and nuke_mythic.blast_max_targets == 0:
                        _ok("system_nuke at the mythic band lifts its cap to unlimited")
                else:
                        _fail("system_nuke at mythic is still capped (cap=%d)" % nuke_mythic.blast_max_targets)
                # A mage skill that authors its own ring (fireball) must never be
                # capped DOWN to the single-target rung by the band.
                var fb_schema = ds.get_skill("human_sorcerer_fireball")
                if fb_schema != null:
                        var fb = CombatSkill.from_schema(fb_schema)
                        fb.upgrade_level = 0
                        fb.apply_scope_bands()
                        if fb.blast_max_targets == 0:
                                _ok("an authored-ring blast (fireball) is never capped down by the band")
                        else:
                                _fail("fireball was capped to %d by the band" % fb.blast_max_targets)
                # Banding is opt-in: an un-opted nuke never fans, even at the top.
                var plain_nuke = CombatSkill.new()
                plain_nuke.skill_id = "test_plain_nuke"
                plain_nuke.damage = 40
                plain_nuke.upgrade_level = 5
                plain_nuke.apply_scope_bands()
                if not plain_nuke.blast_aoe and plain_nuke.blast_max_targets == 1:
                        _ok("a nuke with blast_band off stays single-target even at the top band")
                else:
                        _fail("an un-opted nuke fanned (aoe=%s cap=%d)" % [plain_nuke.blast_aoe, plain_nuke.blast_max_targets])

        # --- 4. LIVE banded heal over the real EntityService sweep ---
        # No globe boot: EntityService is an autoload, and the sweep only
        # needs registered bodies with a position. Keeps the receipt fast and
        # free of world-AI noise.
        var es := root.get_node_or_null("EntityService")
        if es == null:
                _fail("EntityService autoload missing")
                _finish()
                return

        var caster: Node = EntityScript.new()
        caster.display_name = "BandCaster"
        caster.entity_type = 1  # Entity.EntityType.PLAYER
        caster.relation = 0     # NEUTRAL
        # Pin crit OFF: a heal can crit now (a game-wide system), and this
        # test asserts raw heal math -- an unpinned crit roll would make the
        # power-amplification assert flake ~8% of runs.
        caster.stats["crit_chance"] = -1.0
        root.add_child(caster)
        var origin: Vector3 = Vector3(500, 0, 500)
        caster.global_position = origin

        var friends: Array = []
        for i in range(2):
                var f: Node = EntityScript.new()
                f.display_name = "BandFriend%d" % i
                f.entity_type = 1  # PLAYER (friend)
                f.relation = 0     # NEUTRAL, same as the caster
                root.add_child(f)
                f.global_position = origin + Vector3(2.0 + i, 0, 0)
                es.register_entity(f)
                friends.append(f)

        var foe: Node = EntityScript.new()
        foe.display_name = "BandFoe"
        foe.entity_type = 2  # Entity.EntityType.ENEMY
        foe.relation = 1     # HOSTILE
        root.add_child(foe)
        foe.global_position = origin + Vector3(3.0, 0, 0)
        es.register_entity(foe)
        # _ready() recomputes max_health/current_health, so seat the wounded
        # values AFTER the nodes enter the tree.
        caster.current_health = caster.max_health
        for f in friends:
                f.current_health = 30
        foe.current_health = 30
        await physics_frame

        var heal = CombatSkill.new()
        heal.skill_id = "test_band_heal"
        heal.skill_name = "Test Band Heal"
        heal.heal_amount = 20
        heal.scope_bands = true
        heal.upgrade_level = 3
        heal.apply_scope_bands()
        heal.execute(caster, null)

        var friend_healed := 0
        for f in friends:
                if f.current_health > 30:
                        friend_healed += 1
        if friend_healed == 2:
                _ok("the epic-band heal mended every friendly in reach (2/2)")
        else:
                _fail("the banded heal mended %d/2 friends" % friend_healed)
        if foe.current_health == 30:
                _ok("the banded heal did not mend the hostile in the same radius")
        else:
                _fail("the banded heal mended a hostile (hp %d)" % foe.current_health)

        # --- 5. Base band stays single-target (no ally sweep) ---
        for f in friends:
                f.current_health = 30
        var single = CombatSkill.new()
        single.skill_id = "test_single_heal"
        single.skill_name = "Test Single Heal"
        single.heal_amount = 20
        single.scope_bands = true
        single.upgrade_level = 0
        single.apply_scope_bands()
        single.execute(caster, null)
        var single_healed := 0
        for f in friends:
                if f.current_health > 30:
                        single_healed += 1
        if single_healed == 0:
                _ok("the base-band heal does not sweep allies (single-target)")
        else:
                _fail("the base-band heal mended %d allies -- it should stay single-target" % single_healed)

        # --- 6. Banding is opt-in: an un-opted heal never becomes an AoE ---
        for f in friends:
                f.current_health = 30
        var plain = CombatSkill.new()
        plain.skill_id = "test_plain_heal"
        plain.skill_name = "Test Plain Heal"
        plain.heal_amount = 20
        plain.upgrade_level = 5  # top band
        plain.apply_scope_bands()
        if not plain.heal_aoe and plain.heal_max_targets == 1:
                _ok("a heal with scope_bands off stays single-target even at the top band")
        else:
                _fail("an un-opted heal went AoE (aoe=%s cap=%d)" % [plain.heal_aoe, plain.heal_max_targets])
        plain.execute(caster, null)
        var plain_healed := 0
        for f in friends:
                if f.current_health > 30:
                        plain_healed += 1
        if plain_healed == 0:
                _ok("an un-opted top-band heal still sweeps no allies")
        else:
                _fail("an un-opted heal mended %d allies" % plain_healed)

        # --- 7. An authored ring (aoe_radius) is inherently an AoE heal ---
        for f in friends:
                f.current_health = 30
        foe.current_health = 30
        var nova = CombatSkill.new()
        nova.skill_id = "test_nova_heal"
        nova.skill_name = "Test Nova Heal"
        nova.heal_amount = 20
        nova.aoe_radius = 6.0
        nova.upgrade_level = 0  # no band; the ring is authored, not banded
        nova.apply_scope_bands()
        nova.execute(caster, null)
        var nova_healed := 0
        for f in friends:
                if f.current_health > 30:
                        nova_healed += 1
        if nova_healed == 2:
                _ok("a heal with an authored aoe_radius sweeps allies with no band opt-in (2/2)")
        else:
                _fail("the authored-ring heal mended %d/2 allies" % nova_healed)
        if foe.current_health == 30:
                _ok("the authored-ring heal still never mends a hostile")
        else:
                _fail("the authored-ring heal mended a hostile (hp %d)" % foe.current_health)

        # --- 8. Guard band: the ally shield aura covers the party ---
        for f in friends:
                f.clear_all_status_effects()
        caster.clear_all_status_effects()
        var guard = CombatSkill.new()
        guard.skill_id = "test_band_guard"
        guard.skill_name = "Test Band Guard"
        guard.grants_shield = 40
        guard.shield_duration = 10.0
        guard.guard_band = true
        guard.upgrade_level = 3  # epic: guard ring
        guard.apply_scope_bands()
        guard.execute(caster, null)
        var guarded_friends := 0
        for f in friends:
                if _has_shield(f):
                        guarded_friends += 1
        if guarded_friends == 2 and _has_shield(caster):
                _ok("the epic-band guard shielded the caster and every ally in reach (2/2)")
        else:
                _fail("the banded guard shielded %d/2 allies (self=%s)" % [guarded_friends, _has_shield(caster)])
        if not _has_shield(foe):
                _ok("the banded guard never shields a hostile")
        else:
                _fail("the banded guard shielded a hostile")

        # --- 9. Control band: the AoE stun locks every hostile ---
        foe.clear_all_status_effects()
        var control = CombatSkill.new()
        control.skill_id = "test_band_stun"
        control.skill_name = "Test Band Stun"
        control.crowd_control_type = "stun"
        control.crowd_control_duration = 1.5
        control.scope_bands = true
        control.upgrade_level = 3  # epic: control ring
        control.apply_scope_bands()
        var ctl_target: Node = EntityScript.new()
        ctl_target.display_name = "BandFoe2"
        ctl_target.entity_type = 2
        ctl_target.relation = 1
        root.add_child(ctl_target)
        ctl_target.global_position = origin + Vector3(4.0, 0, 0)
        es.register_entity(ctl_target)
        await physics_frame
        control.execute(caster, foe)
        var stunned := 0
        for e in [foe, ctl_target]:
                for fx in e.status_effects:
                        if fx.has_method("allows_movement") and not fx.allows_movement():
                                stunned += 1
                                break
        if stunned == 2:
                _ok("the epic-band control stunned every hostile in reach (2/2)")
        else:
                _fail("the banded control stunned %d/2 hostiles" % stunned)
        var ally_stunned := false
        for f in friends:
                for fx in f.status_effects:
                        if fx.has_method("allows_movement") and not fx.allows_movement():
                                ally_stunned = true
        if not ally_stunned:
                _ok("the banded control never stuns an ally")
        else:
                _fail("the banded control stunned an ally")

        # --- 10. An un-opted guard stays self-only ---
        for f in friends:
                f.clear_all_status_effects()
        caster.clear_all_status_effects()
        var solo_guard = CombatSkill.new()
        solo_guard.skill_id = "test_solo_guard"
        solo_guard.skill_name = "Test Solo Guard"
        solo_guard.grants_shield = 40
        solo_guard.shield_duration = 10.0
        solo_guard.upgrade_level = 5  # top band, but no guard_band opt-in
        solo_guard.apply_scope_bands()
        solo_guard.execute(caster, null)
        var solo_guarded := 0
        for f in friends:
                if _has_shield(f):
                        solo_guarded += 1
        if solo_guarded == 0 and _has_shield(caster):
                _ok("an un-opted guard stays self-only even at the top band")
        else:
                _fail("an un-opted guard shielded %d allies (self=%s)" % [solo_guarded, _has_shield(caster)])

        # --- 11. A heal opt-in (scope_bands) is NOT a guard opt-in ---
        for f in friends:
                f.clear_all_status_effects()
        caster.clear_all_status_effects()
        var heal_guard = CombatSkill.new()
        heal_guard.skill_id = "test_heal_guard"
        heal_guard.skill_name = "Test Heal Guard"
        heal_guard.heal_amount = 20
        heal_guard.grants_shield = 40
        heal_guard.shield_duration = 10.0
        heal_guard.scope_bands = true  # a mend opt-in, not a guard opt-in
        heal_guard.upgrade_level = 5
        heal_guard.apply_scope_bands()
        if not heal_guard.has_guard_payload():
                _ok("a scope_bands heal is not treated as a guard (no party shield)")
        else:
                _fail("a scope_bands-only heal wrongly fanned its shield to allies")

        # --- 12. Rally band: the DD's Charge fans buffs to the party ---
        for f in friends:
                f.clear_all_status_effects()
        caster.clear_all_status_effects()
        var rally = CombatSkill.new()
        rally.skill_id = "test_rally"
        rally.skill_name = "Test Rally"
        rally.rally_band = true
        rally.upgrade_level = 3  # epic: the party fan-out comes online here
        rally.aoe_radius = 8.0
        rally.status_effects.append({"type": "buff", "effect_id": "buff_rally_dd", "duration": 8.0})
        rally.status_effects.append({"type": "debuff", "effect_id": "debuff_sunder", "duration": 6.0})
        rally.apply_scope_bands()
        if rally.rally_aoe and rally.rally_max_targets == 4:
                _ok("the epic rally band fans to the party (aoe, cap 4)")
        else:
                _fail("the epic rally band did not fan (aoe=%s cap=%d)" % [rally.rally_aoe, rally.rally_max_targets])
        rally.execute(caster, null)
        var rallied := 0
        for f in friends:
                if float(f.stats.get("cooldown_reduction", 0.0)) > 0.0:
                        rallied += 1
        if rallied == 2:
                _ok("the rally granted its cooldown buff to every friendly in reach (2/2)")
        else:
                _fail("the rally reached %d/2 friends" % rallied)
        if float(caster.stats.get("cooldown_reduction", 0.0)) > 0.0:
                _ok("the rally also buffed the caster (self always leads)")
        else:
                _fail("the rally did not buff its own caster")
        if int(foe.stats.get("vitality", 10)) < 10:
                _ok("the rally sundered the hostile's armor in the same cast")
        else:
                _fail("the rally did not debuff the hostile (vitality %d)" % int(foe.stats.get("vitality", 10)))

        # --- 13. An un-opted rally never fans (a plain self buff stays solo) ---
        for f in friends:
                f.clear_all_status_effects()
                f.stats["cooldown_reduction"] = 0.0
        caster.clear_all_status_effects()
        caster.stats["cooldown_reduction"] = 0.0
        var solo_rally = CombatSkill.new()
        solo_rally.skill_id = "test_solo_rally"
        solo_rally.skill_name = "Test Solo Rally"
        solo_rally.upgrade_level = 5  # top band, but no rally_band opt-in
        solo_rally.aoe_radius = 8.0
        solo_rally.status_effects.append({"type": "buff", "effect_id": "buff_rally_dd", "duration": 8.0})
        solo_rally.apply_scope_bands()
        solo_rally.execute(caster, null)
        var solo_reached := 0
        for f in friends:
                if float(f.stats.get("cooldown_reduction", 0.0)) > 0.0:
                        solo_reached += 1
        if solo_reached == 0:
                _ok("a rally with the band off stays self-only even at the top band")
        else:
                _fail("an un-opted rally fanned to %d allies" % solo_reached)

        # --- 14. Cooldown reduction shaves the one cooldown set point ---
        var cdr_skill = CombatSkill.new()
        cdr_skill.skill_id = "test_cdr"
        cdr_skill.skill_name = "Test CDR"
        cdr_skill.cooldown = 20.0
        caster.stats["cooldown_reduction"] = 0.5
        cdr_skill.execute(caster, null)
        if is_equal_approx(cdr_skill.remaining_cooldown, 10.0):
                _ok("50%% cooldown reduction halves a 20s cooldown to 10s")
        else:
                _fail("cooldown reduction did not apply (remaining %.2f)" % cdr_skill.remaining_cooldown)
        caster.stats["cooldown_reduction"] = 5.0  # absurd: must clamp to 0.5
        var clamp_skill = CombatSkill.new()
        clamp_skill.skill_id = "test_cdr_clamp"
        clamp_skill.cooldown = 20.0
        clamp_skill.execute(caster, null)
        if clamp_skill.remaining_cooldown >= 10.0:
                _ok("cooldown reduction clamps at 50%% (never zeroes a cooldown)")
        else:
                _fail("cooldown reduction was not clamped (remaining %.2f)" % clamp_skill.remaining_cooldown)
        caster.stats["cooldown_reduction"] = 0.0

        # --- 15. Duration extension (the DD's reach verb) lengthens a buff ---
        caster.clear_all_status_effects()
        caster.stats["effect_duration_mult"] = 1.5
        var lengthen = CombatSkill.new()
        lengthen.skill_id = "test_lengthen"
        lengthen.skill_name = "Test Lengthen"
        lengthen.status_effects.append({"type": "buff", "effect_id": "buff_haste", "duration": 10.0})
        lengthen.execute(caster, null)
        var longest := 0.0
        for fx in caster.status_effects:
                if fx != null and "duration" in fx:
                        longest = maxf(longest, float(fx.duration))
        if is_equal_approx(longest, 15.0):
                _ok("a 1.5x LENGTHEN stat turns a 10s buff into 15s")
        else:
                _fail("duration extension did not apply (longest %.2f)" % longest)
        caster.stats["effect_duration_mult"] = 1.0

        # --- 16. Power amplification (the Bender's verb) raises a heal ---
        caster.stats["effect_power_mult"] = 1.0
        var plain_heal = CombatSkill.new()
        plain_heal.skill_id = "test_heal_plain"
        plain_heal.heal_amount = 100
        var base_heal: int = plain_heal.calculate_healing(caster)
        caster.stats["effect_power_mult"] = 1.5
        var amp_heal: int = plain_heal.calculate_healing(caster)
        if amp_heal == int(float(base_heal) * 1.5):
                _ok("a 1.5x AMPLIFY stat raises a %d heal to %d" % [base_heal, amp_heal])
        else:
                _fail("power amplification did not apply (%d -> %d)" % [base_heal, amp_heal])
        caster.stats["effect_power_mult"] = 1.0

        # --- 17. LIVE blast sweep: the banded cap trims a real hitbox ring ---
        # The blast fan-out is the CombatSystem hitbox sweep (not a per-verb
        # helper), so the cap must be proven against the real sweep: a banded
        # epic nuke (cap 4) with FIVE hostiles in the ring must damage exactly 4,
        # and the same cast with blast_band off (uncapped) must damage all 5.
        var cs := root.get_node_or_null("CombatSystem")
        if cs == null:
                _fail("CombatSystem autoload missing")
        else:
                var sweep_origin: Vector3 = Vector3(2000, 0, 2000)
                var blast_caster: Node = EntityScript.new()
                blast_caster.display_name = "BlastCaster"
                blast_caster.entity_type = 1  # PLAYER
                blast_caster.relation = 0
                blast_caster.team_id = 1
                root.add_child(blast_caster)
                blast_caster.global_position = sweep_origin
                blast_caster.current_health = blast_caster.max_health
                es.register_entity(blast_caster)

                var ring: Array = []
                for i in range(5):
                        var e: Node = EntityScript.new()
                        e.display_name = "BlastFoe%d" % i
                        e.entity_type = 2  # ENEMY
                        e.relation = 1
                        e.team_id = 2
                        root.add_child(e)
                        e.global_position = sweep_origin + Vector3(1.0 + float(i), 0, 0)
                        e.current_health = 200
                        es.register_entity(e)
                        ring.append(e)
                await physics_frame

                var epic_blast = CombatSkill.new()
                epic_blast.skill_id = "test_blast_epic"
                epic_blast.skill_name = "Test Blast Epic"
                epic_blast.damage = 30
                epic_blast.hitbox_size = 2.0
                epic_blast.animation_duration = 1.0  # hitbox lives 0.5s: survives the wait
                epic_blast.blast_band = true
                epic_blast.upgrade_level = 3  # epic: cap 4, r=8
                epic_blast.apply_scope_bands()
                # Create the hitbox exactly like the attack state does, then let
                # _physics_process sweep it. Hold the HitboxData reference: the
                # sweep erases it from the array on expiry, but hit_entities is
                # appended for every SWEPT body (before the damage roll), so its
                # size is the deterministic count the cap governs -- no RNG.
                cs.create_hitbox(blast_caster, epic_blast, null, Vector3.ZERO)
                var epic_hb = cs.active_hitboxes[cs.active_hitboxes.size() - 1]
                for _i in range(10):
                        await physics_frame
                        if cs.active_hitboxes.is_empty():
                                break
                if epic_hb.hit_entities.size() == 4:
                        _ok("the epic blast cap trims the ring to 4 of 5 hostiles")
                else:
                        _fail("the epic blast swept %d of 5 hostiles (expected cap 4)" % epic_hb.hit_entities.size())

                # Same ring, band off: uncapped, all 5 are swept.
                var plain_blast = CombatSkill.new()
                plain_blast.skill_id = "test_blast_plain"
                plain_blast.skill_name = "Test Blast Plain"
                plain_blast.damage = 30
                plain_blast.hitbox_size = 2.0
                plain_blast.animation_duration = 1.0
                plain_blast.aoe_radius = 8.0  # authored ring, no band
                plain_blast.upgrade_level = 3
                plain_blast.apply_scope_bands()
                cs.create_hitbox(blast_caster, plain_blast, null, Vector3.ZERO)
                var plain_hb = cs.active_hitboxes[cs.active_hitboxes.size() - 1]
                for _i in range(10):
                        await physics_frame
                        if cs.active_hitboxes.is_empty():
                                break
                if plain_hb.hit_entities.size() == 5:
                        _ok("an unbanded authored ring sweeps all 5 hostiles (uncapped)")
                else:
                        _fail("an unbanded ring swept %d of 5 hostiles (expected 5)" % plain_hb.hit_entities.size())

        # --- 6. The record is the ONE source, and its refusal is loud ---
        _check_record_parity(record)
        _check_refusal(record)

        _finish()

## True when a body carries an unexpired shield pool.
func _has_shield(body) -> bool:
        if body == null or not ("status_effects" in body):
                return false
        for fx in body.status_effects:
                if fx != null and "shield_amount" in fx and int(fx.shield_amount) > 0:
                        return true
        return false

## The pre-extraction values, verbatim. This is the migration's receipt: the six
## tables moved from code to data/balance with no drift, and a future balance
## change has to edit this line and the .tres together on purpose.
const EXPECTED := {
        "heal": [
                {"aoe": false, "radius": 0.0, "max_targets": 1},
                {"aoe": false, "radius": 0.0, "max_targets": 1},
                {"aoe": false, "radius": 0.0, "max_targets": 1},
                {"aoe": true, "radius": 8.0, "max_targets": 0},
                {"aoe": true, "radius": 14.0, "max_targets": 0},
                {"aoe": true, "radius": 24.0, "max_targets": 0},
        ],
        "guard": [
                {"aoe": false, "radius": 0.0, "max_targets": 1, "duration_mult": 1.0},
                {"aoe": false, "radius": 0.0, "max_targets": 1, "duration_mult": 1.0},
                {"aoe": false, "radius": 0.0, "max_targets": 1, "duration_mult": 1.05},
                {"aoe": true, "radius": 10.0, "max_targets": 4, "duration_mult": 1.15},
                {"aoe": true, "radius": 14.0, "max_targets": 0, "duration_mult": 1.3},
                {"aoe": true, "radius": 20.0, "max_targets": 0, "duration_mult": 1.5},
        ],
        "control": [
                {"aoe": false, "radius": 0.0, "max_targets": 1, "duration_mult": 1.0},
                {"aoe": true, "radius": 4.0, "max_targets": 2, "duration_mult": 1.0},
                {"aoe": true, "radius": 5.0, "max_targets": 3, "duration_mult": 1.1},
                {"aoe": true, "radius": 6.0, "max_targets": 4, "duration_mult": 1.2},
                {"aoe": true, "radius": 8.0, "max_targets": 0, "duration_mult": 1.35},
                {"aoe": true, "radius": 12.0, "max_targets": 0, "duration_mult": 1.5},
        ],
        "rally": [
                {"aoe": false, "radius": 0.0, "max_targets": 1, "duration_mult": 1.0},
                {"aoe": false, "radius": 0.0, "max_targets": 1, "duration_mult": 1.0},
                {"aoe": false, "radius": 0.0, "max_targets": 1, "duration_mult": 1.1},
                {"aoe": true, "radius": 10.0, "max_targets": 4, "duration_mult": 1.2},
                {"aoe": true, "radius": 14.0, "max_targets": 0, "duration_mult": 1.35},
                {"aoe": true, "radius": 20.0, "max_targets": 0, "duration_mult": 1.5},
        ],
        "teleport": [
                {"range_m": 0.0, "scope": 0},
                {"range_m": 25.0, "scope": 0},
                {"range_m": 100.0, "scope": 0},
                {"range_m": 500.0, "scope": 0},
                {"range_m": 10000.0, "scope": 0},
                {"range_m": 50000.0, "scope": 3},
        ],
        "blast": [
                {"aoe": false, "radius": 0.0, "max_targets": 1},
                {"aoe": false, "radius": 0.0, "max_targets": 1},
                {"aoe": false, "radius": 0.0, "max_targets": 1},
                {"aoe": true, "radius": 8.0, "max_targets": 4},
                {"aoe": true, "radius": 14.0, "max_targets": 0},
                {"aoe": true, "radius": 24.0, "max_targets": 0},
        ],
}

func _check_record_parity(record) -> void:
        for verb in EXPECTED:
                var rows: Array = EXPECTED[verb]
                var got: Array = record.table_for(verb)
                var drift := 0
                for level in rows.size():
                        if level >= got.size() or got[level] != rows[level]:
                                drift += 1
                if drift == 0:
                        _ok("%s: all six levels match the pre-extraction values" % verb)
                else:
                        _fail("%s: %d levels drifted from the pre-extraction values" % [verb, drift])

func _check_refusal(record) -> void:
        var problems: Array = record.validate()
        if problems.is_empty():
                _ok("the authored record validates clean")
        else:
                _fail("the authored record validates clean (%s)" % str(problems))

        # With nothing installed the ladder is the documented refusal band, so a
        # missing record degrades to single-target and never to free AoE.
        ScopeBand.uninstall()
        if not ScopeBand.is_installed() and not ScopeBand.heal_is_aoe(5) and ScopeBand.heal_max_targets(5) == 1:
                _ok("no record installed -> single target at every tier (the documented default)")
        else:
                _fail("an uninstalled ladder granted sweep reach")

        var broken = load("res://core/schemas/scope_band_data.gd").new()
        broken.id = "scope_bands"
        broken.heal = record.heal.duplicate()
        broken.heal.remove_at(5)
        broken.guard = record.guard.duplicate()
        broken.control = record.control.duplicate()
        broken.rally = record.rally.duplicate()
        broken.teleport = record.teleport.duplicate()
        broken.blast = record.blast.duplicate()
        if not broken.validate().is_empty() and not ScopeBand.install(broken):
                _ok("a short verb table is refused")
        else:
                _fail("a short verb table was installed")
        if not ScopeBand.is_installed():
                _ok("a refused record installs nothing (no partial ladder)")
        else:
                _fail("a refused record installed part of the ladder")

        broken.heal = record.heal.duplicate()
        broken.heal[3] = {"aoe": true, "radius": -8.0, "max_targets": 0}
        if not broken.validate().is_empty() and not ScopeBand.install(broken):
                _ok("a negative radius is refused")
        else:
                _fail("a negative radius was accepted")

        if ScopeBand.install(record) and ScopeBand.heal_is_aoe(5):
                _ok("the authored record installs again after refusals")
        else:
                _fail("the authored record did not reinstall after refusals")
