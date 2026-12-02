# test_party_roster.gd - the party roster holds each member exactly once.
#
# promote_to_leader moved the new leader to the front and then APPENDED
# the old leader, who was still in the list: the old leader sat in the
# roster twice. The party read one member fuller than it was (invites and
# adds refused early), share_xp divided every kill by the inflated count,
# and when the old leader left, erase() took only the first copy -- a
# ghost member stayed on the roster for the rest of the party's life.
#
# Second leg: leave / kick / promote / loot-rule changes were never
# written (only create, join and disband were). The boot loader rebuilds
# the player -> party map from the stored roster, so after a restart a
# player who left or was kicked was back in the party -- and refused
# "already in a party" everywhere else.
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

func _count(arr: Array, v: String) -> int:
	var n := 0
	for x in arr:
		if str(x) == v:
			n += 1
	return n

func _run() -> void:
	await process_frame
	var ps: Node = root.get_node_or_null("PartyService")
	_check("PartyService present", ps != null)
	if ps == null:
		_finish()
		return

	var a := "roster_a"
	var b := "roster_b"
	var c := "roster_c"
	var pid: String = ps.create_party(a)
	_check("the party is created", pid != "")
	_check("b joins", bool(ps.add_member(pid, b, a).get("ok", false)))
	_check("c joins", bool(ps.add_member(pid, c, a).get("ok", false)))

	_check("a promotes b", ps.promote_to_leader(a, b))
	var members: Array = ps.get_party_members(pid)
	_check("b leads", str(ps.get_party(pid).get("leader_id", "")) == b)
	_check("the roster still has 3 members (got %d: %s)" % [members.size(), str(members)], members.size() == 3)
	_check("a is on the roster once (got %d)" % _count(members, a), _count(members, a) == 1)
	_check("b is on the roster once", _count(members, b) == 1)

	var shares: Dictionary = ps.share_xp(pid, 300, b)
	# 3 members: 300 * (1 + 2 * 0.1) / 3 = 120 each.
	_check("a kill splits over 3 members (b gets %d)" % int(shares.get(b, 0)), int(shares.get(b, 0)) == 120)

	_check("a leaves", ps.leave_party(a))
	members = ps.get_party_members(pid)
	_check("a is off the roster after leaving (%s)" % str(members), _count(members, a) == 0)
	_check("the roster is b + c", members.size() == 2)

	# --- the roster survives a restart
	var d := "roster_d"
	_check("d joins", bool(ps.add_member(pid, d, b).get("ok", false)))
	_check("b kicks c", ps.kick_player(b, c))
	_check("b promotes d", ps.promote_to_leader(b, d))
	ps._parties.clear()
	ps._player_parties.clear()
	ps._load_parties()
	members = ps.get_party_members(pid)
	_check("after the reload the roster is d + b (%s)" % str(members), \
		members.size() == 2 and _count(members, d) == 1 and _count(members, b) == 1)
	_check("after the reload d leads", str(ps.get_party(pid).get("leader_id", "")) == d)
	_check("after the reload a (left) is in no party", not ps.is_in_party(a))
	_check("after the reload c (kicked) is in no party", not ps.is_in_party(c))

	ps.disband_party(pid)
	_finish()

func _finish() -> void:
	print("--- PARTY ROSTER: %d passed, %d failed ---" % [_checks - _fails, _fails])
	quit(0 if _fails == 0 else 1)
