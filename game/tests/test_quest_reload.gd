# test_quest_reload.gd - a quest accepted before a restart can still be
# progressed and turned in after it.
#
# QuestService keeps each quest's live QuestData resource in the state
# dict under "data" and persists the dict through DictStore, which stores
# JSON. A Resource does not survive JSON: after the boot loader
# (_load_player_quests) the "data" slot is a "<Resource#...>" string, so
#   - turn_in_quest assigned it to a QuestData var (script error, no pay),
#   - the completion toast named the quest "Unknown",
#   - the daily reset skipped it ("quest_type" in <String> is a substring
#     test), so a REWARDED daily never re-opened after a restart.
# The receipt accepts a quest, round-trips the store through the boot
# loader, then completes and turns it in.
extends SceneTree

const QuestData = preload("res://core/schemas/quest_data.gd")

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

func _run() -> void:
	await process_frame
	var qs: Node = root.get_node_or_null("QuestService")
	var ds: Node = root.get_node_or_null("DataService")
	_check("QuestService + DataService present", qs != null and ds != null)
	if qs == null or ds == null:
		_finish()
		return

	var quest := QuestData.new()
	quest.id = "quest_reload_probe"
	quest.display_name = "Reload Probe"
	quest.quest_type = QuestData.QuestType.DAILY
	quest.objectives = [{"id": "o1", "type": QuestData.ObjectiveType.KILL, "target": "Reload Wolf", "count": 2}]
	quest.gold_reward = 7
	ds._quests[quest.id] = quest

	var pid := "quest_reload_player"
	_check("the quest is accepted", qs.accept_quest(pid, quest.id))

	# The restart: the boot loader rebuilds every ledger from the store.
	qs._load_player_quests()
	var state: Dictionary = qs.get_player_quests(pid).get(quest.id, {})
	_check("the quest survives the reload", not state.is_empty())
	_check("the reloaded quest carries its QuestData (got %s)" % type_string(typeof(state.get("data"))), \
		state.get("data") is QuestData)

	qs.update_quest_progress(pid, QuestData.ObjectiveType.KILL, "Reload Wolf", 1)
	qs.update_quest_progress(pid, QuestData.ObjectiveType.KILL, "Reload Wolf", 1)
	state = qs.get_player_quests(pid).get(quest.id, {})
	_check("two kills after the reload complete it", \
		int(state.get("state", -1)) == QuestData.QuestState.COMPLETE)
	_check("the quest is turned in after the reload", qs.turn_in_quest(pid, quest.id))
	state = qs.get_player_quests(pid).get(quest.id, {})
	_check("the turned-in quest is REWARDED", int(state.get("state", -1)) == QuestData.QuestState.REWARDED)

	# A second restart, then the day boundary: the REWARDED daily re-opens.
	qs._load_player_quests()
	qs._daily_reset_day = -999
	qs._maybe_reset_dailies()
	_check("the REWARDED daily resets after a restart", \
		not qs.get_player_quests(pid).has(quest.id))

	qs._player_quests.erase(pid)
	qs._persist_player_quests(pid)
	ds._quests.erase(quest.id)
	_finish()

func _finish() -> void:
	print("--- QUEST RELOAD: %d passed, %d failed ---" % [_checks - _fails, _fails])
	quit(0 if _fails == 0 else 1)
