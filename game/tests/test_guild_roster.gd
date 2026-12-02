# test_guild_roster.gd - a member who leaves or is kicked leaves the roster.
#
# GuildService.remove_member dropped the player -> guild link but removed
# the roster row with members.erase({"id": target_id}). Rows are
# {id, rank, joined_at}, so that partial dictionary never equals one and
# the erase removed nothing: the departed member stayed listed in the
# roster (and counted toward MAX_GUILD_SIZE) for good.
#
# Later legs: the guild survives a reload; legacy (unstamped) rows the old
# create-only writer left behind are dropped and erased on load instead of
# seating one leader in several guilds; a player stamped into two rosters
# keeps only the newest seat; guild ids do not restart with the process.
extends SceneTree

const DictStore = preload("res://adapters/persistence/dict_store.gd")

var _fails: int = 0
var _checks: int = 0

func _init() -> void:
	call_deferred("_run")

func _check(label: String, cond: bool) -> void:
	_checks += 1
	if cond:
		print("  PASS " + label)
	else:
		_fails += 1
		print("  FAIL " + label)

func _ids(roster: Array) -> Array:
	var out: Array = []
	for row in roster:
		out.append(str(row.get("id", "")))
	return out

func _join(gs: Node, leader: String, who: String) -> bool:
	var cd: Node = root.get_node_or_null("CooldownService")
	if cd != null:
		cd.cancel_cooldown(leader, "guild_invite")
	if not gs.invite_player(leader, who):
		return false
	for invite_id in gs._pending_guild_invites.keys():
		if str(gs._pending_guild_invites[invite_id].get("to_id", "")) == who:
			return gs.accept_guild_invite(invite_id, who)
	return false

func _run() -> void:
	await process_frame
	var gs: Node = root.get_node_or_null("GuildService")
	_check("GuildService present", gs != null)
	if gs == null:
		_finish()
		return

	var leader := "groster_lead"
	var gid: String = gs.create_guild("RosterProbe", "RP", leader)
	_check("the guild is created", gid != "")
	_check("m1 joins", _join(gs, leader, "groster_m1"))
	_check("m2 joins", _join(gs, leader, "groster_m2"))
	_check("the roster has 3 rows", gs.get_guild_roster(gid).size() == 3)

	_check("m1 leaves", gs.leave_guild("groster_m1"))
	var ids: Array = _ids(gs.get_guild_roster(gid))
	_check("m1 is off the roster after leaving (%s)" % str(ids), not ids.has("groster_m1"))

	_check("the leader kicks m2", gs.remove_member(leader, "groster_m2"))
	ids = _ids(gs.get_guild_roster(gid))
	_check("m2 is off the roster after the kick (%s)" % str(ids), not ids.has("groster_m2"))
	_check("only the leader remains", ids == [leader])

	gs.disband_guild(leader)

	# --- the guild survives a restart
	var lead2 := "groster_lead2"
	var gid2: String = gs.create_guild("ReloadProbe", "RL", lead2)
	_check("a second guild is created", gid2 != "")
	_check("m3 joins it", _join(gs, lead2, "groster_m3"))
	_check("m4 joins it", _join(gs, lead2, "groster_m4"))
	_check("m5 joins it", _join(gs, lead2, "groster_m5"))
	_check("m3 is made officer", gs.change_rank(lead2, "groster_m3", gs.GuildRank.OFFICER))
	_check("m5 is kicked", gs.remove_member(lead2, "groster_m5"))
	_check("leadership passes to m4", gs.transfer_leadership(lead2, "groster_m4"))
	_check("the motd is set", gs.set_guild_motd("groster_m4", "Hold the line"))
	var doomed: String = gs.create_guild("DoomedProbe", "DP", "groster_doomed")
	_check("a third guild is created and disbanded", doomed != "" and gs.disband_guild("groster_doomed"))

	gs._load_guilds()
	var g: Dictionary = gs.get_guild(gid2)
	_check("the guild is back after the reload", not g.is_empty())
	ids = _ids(gs.get_guild_roster(gid2))
	ids.sort()
	_check("the reloaded roster is lead2 + m3 + m4 (%s)" % str(ids), \
		ids == ["groster_lead2", "groster_m3", "groster_m4"])
	_check("m4 leads after the reload", str(g.get("leader_id", "")) == "groster_m4")
	_check("the motd survived", str(g.get("motd", "")) == "Hold the line")
	_check("m3 is still an officer", gs._get_member_rank(g, "groster_m3") == gs.GuildRank.OFFICER)
	_check("m3 maps to the guild", gs.is_in_guild("groster_m3"))
	_check("kicked m5 is in no guild", not gs.is_in_guild("groster_m5"))
	_check("the disbanded guild stays gone", gs.get_guild(doomed).is_empty() and not gs.is_in_guild("groster_doomed"))

	gs.disband_guild("groster_m4")

	# --- legacy rows from before rosters persisted are dropped on load
	# The old code wrote a leader-only row on create and never erased it,
	# so a live store holds one row per guild ever created. Two of those
	# for one leader used to load as two guilds holding the same leader.
	var store := DictStore.new()
	var legacy := "groster_legacy"
	store.set_kv("guild:guild_lga_1001", _row("guild_lga_1001", legacy, [_seat(legacy, 0, 1001.0)], 0))
	store.set_kv("guild:guild_lgb_1002", _row("guild_lgb_1002", legacy, [_seat(legacy, 0, 1002.0)], 0))
	store.set_kv("guild:guild_lgs_1003", _row("guild_lgs_1003", legacy, [_seat(legacy, 0, 1003.0)], 2))
	# Stamped rows that still disagree: dup leads A (joined 2000) and is a
	# member of B (joined 3000); the newer seat wins and A passes to its
	# officer.
	store.set_kv("guild:guild_dpa_2000", _row("guild_dpa_2000", "groster_dup",
		[_seat("groster_dup", 0, 2000.0), _seat("groster_dpo", 1, 2100.0)], 2))
	store.set_kv("guild:guild_dpb_2500", _row("guild_dpb_2500", "groster_dpl",
		[_seat("groster_dpl", 0, 2500.0), _seat("groster_dup", 2, 3000.0)], 2))
	gs._load_guilds()
	_check("the stamped guild loads", not gs.get_guild("guild_lgs_1003").is_empty())
	_check("legacy guild A does not load", gs.get_guild("guild_lga_1001").is_empty())
	_check("legacy guild B does not load", gs.get_guild("guild_lgb_1002").is_empty())
	_check("legacy rows are erased from the store", \
		not store.has_key("guild:guild_lga_1001") and not store.has_key("guild:guild_lgb_1002"))
	_check("the legacy leader sits in exactly one guild (%d)" % _rosters_with(gs, legacy), \
		_rosters_with(gs, legacy) == 1)
	_check("the legacy leader maps to the stamped guild", \
		str(gs.get_player_guild(legacy).get("id", "")) == "guild_lgs_1003")
	_check("a doubly seated player sits in exactly one guild (%d)" % _rosters_with(gs, "groster_dup"), \
		_rosters_with(gs, "groster_dup") == 1)
	_check("the newer seat wins", str(gs.get_player_guild("groster_dup").get("id", "")) == "guild_dpb_2500")
	var dpa: Dictionary = gs.get_guild("guild_dpa_2000")
	_check("the guild it left passes the lead to its officer", \
		str(dpa.get("leader_id", "")) == "groster_dpo" \
		and gs._get_member_rank(dpa, "groster_dpo") == gs.GuildRank.GUILDMASTER)
	_check("the repaired roster is persisted", \
		_ids(store.get_kv("guild:guild_dpa_2000", {}).get("members", [])) == ["groster_dpo"])

	# Ids no longer restart with the process clock.
	var gid3: String = gs.create_guild("IdProbe", "ID", "groster_idp")
	_check("a new guild id is not tick-based (%s)" % gid3, \
		int(gid3.get_slice("_", 2)) > 1000000000000)

	for lead in [legacy, "groster_dpo", "groster_dpl", "groster_idp"]:
		gs.disband_guild(lead)
	_finish()

func _seat(id: String, rank: int, joined_at: float) -> Dictionary:
	return {"id": id, "rank": rank, "joined_at": joined_at}

func _row(id: String, leader: String, members: Array, v: int) -> Dictionary:
	var row := {"id": id, "name": id, "tag": "XX", "leader_id": leader, "members": members,
		"info": {"created_at": 1000.0}, "alliance_id": "", "notice": "", "motd": ""}
	if v > 0:
		row["v"] = v
	return row

func _rosters_with(gs: Node, pid: String) -> int:
	var n := 0
	for g in gs._guilds.values():
		if _ids(g.get("members", [])).has(pid):
			n += 1
	return n

func _finish() -> void:
	print("--- GUILD ROSTER: %d passed, %d failed ---" % [_checks - _fails, _fails])
	quit(0 if _fails == 0 else 1)
