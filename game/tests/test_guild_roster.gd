# test_guild_roster.gd - a member who leaves or is kicked leaves the roster.
#
# GuildService.remove_member dropped the player -> guild link but removed
# the roster row with members.erase({"id": target_id}). Rows are
# {id, rank, joined_at}, so that partial dictionary never equals one and
# the erase removed nothing: the departed member stayed listed in the
# roster (and counted toward MAX_GUILD_SIZE) for good.
extends SceneTree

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
	_finish()

func _finish() -> void:
	print("--- GUILD ROSTER: %d passed, %d failed ---" % [_checks - _fails, _fails])
	quit(0 if _fails == 0 else 1)
