extends SceneTree

## test_npc_panel_walkaway - the NPC-attach walk-away law belongs to ONE visit.
##
## Bank, blacksmith and skill academy bind to the NPC's position when they are
## opened from that NPC's action menu (set_npc_proximity) and close themselves
## when the player walks past the radius. The arm was never released when the
## panel closed, so after any close:
##   * walking away kept calling close() and toasting "Moved too far" every
##     frame, on a panel that was already shut, and
##   * re-opening the SAME panel somewhere else (the home blacksmith station,
##     a hotkey at a second banker) shut it again on the next frame, because
##     the old NPC's position was still armed.
## The shop already disarmed on close; these three must too, on every close
## route (the panel's own close() and MenuManager hiding it on ESC).
##
## Run: godot --headless --path . --script res://tests/test_npc_panel_walkaway.gd

const PANELS := {
	"blacksmith": "res://ui/components/blacksmith_ui.gd",
	"skill_academy": "res://ui/components/skill_academy_ui.gd",
	"bank": "res://ui/components/bank_ui.gd",
}

var _pass := 0
var _fail := 0
var _player: Node3D = null
var _pm: Node = null
var _prev_local: Node = null

func _initialize() -> void:
	await process_frame
	await _run()
	print("npc_panel_walkaway: %d passed, %d failed" % [_pass, _fail])
	if _pass == 0:
		print("FAIL: no assertions ran")
		quit(1)
		return
	quit(0 if _fail == 0 else 1)

func _check(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
		print("PASS: %s" % what)
	else:
		_fail += 1
		print("FAIL: %s" % what)

func _frames(n: int) -> void:
	for i in range(n):
		await process_frame

func _run() -> void:
	_pm = root.get_node_or_null("PlayerManager")
	_check(_pm != null, "PlayerManager is live")
	if _pm == null:
		return
	_prev_local = _pm.get("local_player")
	# A bare body with an id: panels that read local_player.entity_id at
	# ready (QuestUI under MenuManager) must find one.
	var body := GDScript.new()
	body.source_code = "extends Node3D\nvar entity_id: String = \"walkaway_probe\"\n"
	body.reload()
	_player = Node3D.new()
	_player.set_script(body)
	_player.name = "WalkawayProbePlayer"
	root.add_child(_player)
	_pm.set("local_player", _player)

	for key in PANELS.keys():
		await _probe_panel(String(key), String(PANELS[key]))
	await _probe_menu_manager_hide()

	_pm.set("local_player", _prev_local)
	_player.queue_free()

func _spawn(path: String) -> Control:
	var panel: Control = load(path).new()
	root.add_child(panel)
	await _frames(2)
	return panel

## The panel's own close (X / Close button / walk-away) must release the arm.
func _probe_panel(label: String, path: String) -> void:
	var panel := await _spawn(path)
	var closes := [0]
	panel.panel_closed.connect(func() -> void: closes[0] += 1)

	# Opened from the NPC's action menu: arm at the NPC, standing beside it.
	_player.global_position = Vector3.ZERO
	panel.open("walkaway_probe")
	panel.set_npc_proximity(Vector3(2.0, 0.0, 0.0))
	await _frames(3)
	_check(panel.visible, "%s: stays open beside the NPC" % label)

	# The law itself still holds: walking away while open closes it, once.
	_player.global_position = Vector3(200.0, 0.0, 0.0)
	await _frames(3)
	_check(not panel.visible and closes[0] == 1,
		"%s: walking away while open closes it exactly once (%d)" % [label, closes[0]])

	# Re-armed at the NPC, closed by hand, then the player walks off.
	_player.global_position = Vector3.ZERO
	panel.open("walkaway_probe")
	panel.set_npc_proximity(Vector3(2.0, 0.0, 0.0))
	await _frames(2)
	panel.close()
	var after_close: int = closes[0]
	_player.global_position = Vector3(200.0, 0.0, 0.0)
	await _frames(5)
	_check(closes[0] == after_close,
		"%s: no further close() after the panel was shut (%d extra)" % [label, closes[0] - after_close])

	# Re-opened far from that NPC by a route that attaches no NPC (home
	# station, hotkey at another NPC): it must stay open.
	panel.open("walkaway_probe")
	await _frames(5)
	_check(panel.visible, "%s: a later un-attached open is not shut by the old NPC's arm" % label)
	panel.close()
	panel.queue_free()
	await process_frame

## MenuManager's close path (ESC, toggle hotkey, Back button) only hides the
## panel; the arm must not survive that either.
func _probe_menu_manager_hide() -> void:
	var MM = load("res://ui/components/menu_manager.gd")
	var mm = MM.new()
	root.add_child(mm)
	await _frames(2)
	var bank: Control = mm._get_panel("bank")
	_check(bank != null, "MenuManager owns a bank panel")
	if bank == null:
		mm.queue_free()
		return
	var closes := [0]
	bank.panel_closed.connect(func() -> void: closes[0] += 1)
	_player.global_position = Vector3.ZERO
	mm._open_menu_internal("bank", Vector3(2.0, 0.0, 0.0))
	await _frames(3)
	_check(bank.visible, "bank (MenuManager): opened from the banker's menu")
	mm._close_menu_internal("bank")
	_player.global_position = Vector3(200.0, 0.0, 0.0)
	await _frames(5)
	_check(closes[0] == 0,
		"bank (MenuManager): hidden by ESC, walking away fires no close (%d)" % closes[0])
	mm.queue_free()
	await process_frame
