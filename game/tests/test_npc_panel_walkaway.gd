## test_npc_panel_walkaway - walking away closes an NPC panel ONCE.
##
## The blacksmith, skill academy and vault attach a walk-away close when
## opened from their NPC (MenuManager -> set_npc_proximity). None of them
## detached it on close, so once the player left the radius the hidden panel
## was re-closed EVERY frame (panel_closed + the touch-HUD re-arm, the vault
## also re-closing the VaultService vault) and "Moved too far" was re-posted
## every time the 5 s notification dedupe window lapsed -- forever. The shop
## already detached in _on_close; the contract, for every NPC-attached panel:
##
##   1. walking out of range closes the panel;
##   2. the close fires once (twice at most for the smithy's double-close),
##      not once per frame;
##   3. the panel stops watching the NPC once it is closed;
##   4. one "Moved too far" notice, not one per dedupe window.
##
## Run: cd game && godot --headless --path . --script res://tests/test_npc_panel_walkaway.gd
extends SceneTree

const PANELS := [
	"res://ui/components/blacksmith_ui.gd",
	"res://ui/components/skill_academy_ui.gd",
	"res://ui/components/bank_ui.gd",
]
const FRAMES := 90

var _pass := 0
var _fail := 0
var _closed := 0
var _sent := 0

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

func _on_closed() -> void:
	_closed += 1

func _on_sent(_entity_id, _notification) -> void:
	_sent += 1

func _run() -> void:
	var pm = root.get_node_or_null("PlayerManager")
	var ns = root.get_node_or_null("NotificationService")
	_check(pm != null and ns != null, "PlayerManager and NotificationService are live")
	if pm == null or ns == null:
		return
	var player = load("res://entities/player/player_base.gd").new()
	player.entity_id = "walkaway_probe_player"
	root.add_child(player)
	pm.local_player = player
	ns.notification_sent.connect(_on_sent)
	await process_frame

	for path in PANELS:
		var tag: String = path.get_file().get_basename()
		var panel = load(path).new()
		root.add_child(panel)
		await process_frame
		panel.panel_closed.connect(_on_closed)
		player.global_position = Vector3.ZERO
		panel.set_npc_proximity(Vector3(1, 0, 0))
		panel.open("walkaway_probe_player")
		await process_frame
		_check(panel.visible, "%s opens beside its NPC" % tag)

		_closed = 0
		_sent = 0
		ns.reset_dedupe()
		player.global_position = Vector3(60, 0, 0)
		for i in range(FRAMES):
			await process_frame
		_check(not panel.visible, "%s closes when the player walks away" % tag)
		_check(_closed >= 1 and _closed <= 2,
			"%s closed once, not every frame (%d closes in %d frames)" % [tag, _closed, FRAMES])
		_check(not bool(panel.get("_proximity_enabled")), "%s stops watching the NPC once closed" % tag)

		# The dedupe window is 5 s; a re-armed check re-posts after it. Clear
		# the window and step on: a detached panel posts nothing more.
		var sent_at_close := _sent
		ns.reset_dedupe()
		for i in range(10):
			await process_frame
		_check(sent_at_close == 1 and _sent == sent_at_close,
			"%s posts one walk-away notice (%d, then %d)" % [tag, sent_at_close, _sent - sent_at_close])

		panel.queue_free()
		await process_frame
	player.queue_free()
	await process_frame
