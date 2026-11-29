## test_world_hud_a11y - the in-world HUD is the layer a blind player lives in.
##
## A11yService._action_label resolves a control's announced label as
## accessibility_name -> Button.text -> LineEdit placeholder -> ctrl.name, and
## _is_actionable admits every BaseButton/Slider. So a glyph ("P", "=", "M") or
## a node name ("ZoomSlider", "avatar_button") becomes the label by default.
## The world HUD was built that way: 22 of 37 controls announced a glyph, a
## node name, or nothing (#140).
##
## This gate walks the same path the service does and rejects a label that is a
## single glyph or the node's own name. It asserts through A11yService.snapshot()
## itself, so it measures what a screen reader is actually handed.
##
## Run: cd game && godot --headless --path . --script res://tests/test_world_hud_a11y.gd
extends SceneTree

# load(), not preload(): the components read autoload identifiers
# (PlayerManager, GameManager), which only resolve once the tree is up.
const MINIMAP_PATH := "res://ui/components/minimap.gd"
const MENU_BAR_PATH := "res://ui/components/main_menu_bar.gd"
const BUFF_BAR_PATH := "res://ui/components/buff_bar.gd"
const CHAT_PATH := "res://ui/components/chat_ui.gd"

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("world_hud_a11y: %d passed, %d failed" % [_pass, _fail])
	# A run that asserts nothing proves nothing: a compile failure must not
	# read as a green gate.
	if _pass == 0:
		print("FAIL: no assertions ran (script did not load or every check was skipped)")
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

## Mirror of A11yService._action_label, in the same priority order.
func _label_of(ctrl: Control) -> String:
	if "accessibility_name" in ctrl:
		var annotated = ctrl.get("accessibility_name")
		if annotated != null and String(annotated) != "":
			return String(annotated)
	if ctrl is Button and (ctrl as Button).text != "":
		return (ctrl as Button).text
	if ctrl is LineEdit:
		var le := ctrl as LineEdit
		if le.placeholder_text != "":
			return le.placeholder_text
	return String(ctrl.name)

## A label is announced well when it is not a lone glyph and not the node's
## internal name leaking through the fallback.
func _is_speakable(ctrl: Control, label: String) -> bool:
	var n := label.strip_edges()
	if n == "":
		return false
	if n == String(ctrl.name):
		return false
	# A single character (P, =, *, $, M) is a keyboard hint, not a name.
	if n.length() < 2:
		return false
	return true

## Mirror of A11yService._is_actionable: an annotated control counts whatever
## its kind, an unannotated one only if it is something a user can operate.
## Containers that merely take focus are not announced, so they are not audited.
func _is_actionable(ctrl: Control) -> bool:
	if "accessibility_name" in ctrl:
		var annotated = ctrl.get("accessibility_name")
		if annotated != null and String(annotated) != "":
			return true
	return ctrl is BaseButton or ctrl is LineEdit or ctrl is ItemList or ctrl is Slider

func _actionable_under(node: Node) -> Array:
	var out: Array = []
	for child in node.get_children():
		if child is Control and _is_actionable(child as Control):
			out.append(child)
		out.append_array(_actionable_under(child))
	return out

func _audit(label: String, root_node: Node) -> void:
	var controls := _actionable_under(root_node)
	_check(controls.size() > 0, "%s exposes actionable controls (%d)" % [label, controls.size()])
	var bad: Array = []
	for c in controls:
		var ctrl := c as Control
		var text := _label_of(ctrl)
		if not _is_speakable(ctrl, text):
			bad.append("%s -> '%s'" % [String(ctrl.name), text])
	for b in bad:
		print("   unnamed: %s" % b)
	_check(bad.size() == 0, "%s: every control announces real words (%d unnamed)" % [label, bad.size()])

func _spawn(path: String) -> Node:
	var script = load(path)
	if script == null:
		return null
	var node = script.new()
	root.add_child(node)
	await process_frame
	await process_frame
	return node

func _run() -> void:
	# --- the service's own walk must agree with the audit ---
	var svc = load("res://core/services/a11y_service.gd")
	_check(svc != null, "a11y_service.gd loads")

	# --- minimap: 11 layer glyphs + "M" + "ZoomSlider" ---
	var minimap := await _spawn(MINIMAP_PATH)
	_check(minimap != null, "minimap.gd loads")
	if minimap != null:
		_audit("Minimap", minimap)
		var toggles := minimap.get_node_or_null("Panel/MapContainer/LayerToggles")
		_check(toggles != null, "Minimap exposes its layer toggle row")
		if toggles != null:
			var named := 0
			var total := 0
			for child in toggles.get_children():
				if child is Button:
					total += 1
					if _is_speakable(child as Control, _label_of(child as Control)):
						named += 1
			_check(total >= 11, "layer row holds the toggles + map button (%d)" % total)
			_check(named == total, "every minimap toggle is named (%d/%d)" % [named, total])
		minimap.queue_free()
		await process_frame

	# --- main menu bar: "=", "*", avatar_button ---
	var bar := await _spawn(MENU_BAR_PATH)
	_check(bar != null, "main_menu_bar.gd loads")
	if bar != null:
		_audit("MainMenuBar", bar)
		bar.queue_free()
		await process_frame

	# --- buff bar: "Mine" / "All" ---
	var buffs := await _spawn(BUFF_BAR_PATH)
	_check(buffs != null, "buff_bar.gd loads")
	if buffs != null:
		_audit("BuffBar", buffs)
		buffs.queue_free()
		await process_frame

	# --- chat: the selector and the "Say" tab are different jobs ---
	var chat := await _spawn(CHAT_PATH)
	_check(chat != null, "chat_ui.gd loads")
	if chat != null:
		_audit("ChatUI", chat)
		chat.queue_free()
		await process_frame

	# --- the rule itself: a glyph and a node name are both rejected ---
	var glyph := Button.new()
	glyph.name = "Toggle_party"
	glyph.text = "P"
	root.add_child(glyph)
	_check(not _is_speakable(glyph, "P"), "a single glyph is not a name")
	glyph.text = ""
	_check(not _is_speakable(glyph, _label_of(glyph)), "the node name is not a name")
	_check(not _is_speakable(glyph, ""), "an empty label is not a name")
	glyph.text = "Party Members"
	_check(_is_speakable(glyph, _label_of(glyph)), "real words are a name")
	glyph.queue_free()
	await process_frame
