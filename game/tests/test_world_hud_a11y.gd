## test_world_hud_a11y - the in-world HUD is the layer a blind player lives in.
##
## A11yService._action_label falls back to Button.text and then ctrl.name, so a
## glyph ("P", "=", "M") or a node name ("ZoomSlider", "avatar_button") becomes
## the announced label by default. The world HUD was built that way: 22 of 37
## controls announced a glyph, a node name, or nothing (#140).
##
## This gate pins the rule at the source of the label: every actionable HUD
## control must carry an explicit accessibility_name. It fails on a single
## glyph, on a bare node name, and on an empty label.
##
## Run: cd game && godot --headless --path . --script res://tests/test_world_hud_a11y.gd
extends SceneTree

const MinimapScript := preload("res://ui/components/minimap.gd")
const MainMenuBarScript := preload("res://ui/components/main_menu_bar.gd")
const BuffBarScript := preload("res://ui/components/buff_bar.gd")

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("world_hud_a11y: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)

func _check(cond: bool, what: String) -> void:
	if cond:
		_pass += 1
		print("PASS: %s" % what)
	else:
		_fail += 1
		print("FAIL: %s" % what)

## A name is usable when it is more than a glyph, more than the node's own
## name, and not blank.
func _is_real_name(ctrl: Control, name_text: String) -> bool:
	var n := name_text.strip_edges()
	if n == "":
		return false
	if n == String(ctrl.name):
		return false
	# A single glyph (P, =, *, $) is a keyboard hint, not a name.
	if n.length() < 2:
		return false
	return true

func _controls_under(root: Node) -> Array:
	var out: Array = []
	for child in root.get_children():
		if child is Control and (child as Control).focus_mode != Control.FOCUS_NONE:
			out.append(child)
		if child is Node:
			out.append_array(_controls_under(child))
	return out

func _assert_all_named(label: String, root: Node) -> void:
	var controls := _controls_under(root)
	_check(controls.size() > 0, "%s exposes actionable controls" % label)
	var bad: Array = []
	for c in controls:
		var ctrl := c as Control
		var annotated := ""
		if "accessibility_name" in ctrl:
			annotated = String(ctrl.get("accessibility_name"))
		if not _is_real_name(ctrl, annotated):
			bad.append("%s -> %s" % [String(ctrl.name), annotated])
	if bad.size() > 0:
		for b in bad:
			print("   unnamed: %s" % b)
	_check(bad.size() == 0, "%s: every control carries a real accessible name (%d unnamed)" % [label, bad.size()])

func _run() -> void:
	# --- minimap: 11 layer glyphs + "M" + "ZoomSlider" ---
	var minimap = MinimapScript.new()
	root.add_child(minimap)
	await process_frame
	await process_frame
	_assert_all_named("Minimap", minimap)
	# The layer toggles are the 11 that announced P N E Q * $ W G A T M.
	var toggles := minimap.get_node_or_null("Panel/MapContainer/LayerToggles")
	_check(toggles != null, "Minimap exposes its layer toggle row")
	if toggles != null:
		var named := 0
		var total := 0
		for child in toggles.get_children():
			if child is Button:
				total += 1
				var nm := String((child as Button).get("accessibility_name")) if "accessibility_name" in child else ""
				if _is_real_name(child as Control, nm):
					named += 1
		_check(total >= 11, "Minimap layer row holds the toggles + map button (%d)" % total)
		_check(named == total, "every minimap toggle is named (%d/%d)" % [named, total])
	minimap.queue_free()
	await process_frame

	# --- main menu bar: "=", "*", avatar_button ---
	var bar = MainMenuBarScript.new()
	root.add_child(bar)
	await process_frame
	await process_frame
	_assert_all_named("MainMenuBar", bar)
	bar.queue_free()
	await process_frame

	# --- buff bar: "Mine" / "All" ---
	var buffs = BuffBarScript.new()
	root.add_child(buffs)
	await process_frame
	await process_frame
	_assert_all_named("BuffBar", buffs)
	buffs.queue_free()
	await process_frame

	# --- the rule itself: a glyph and a node name are both rejected ---
	var glyph := Button.new()
	glyph.name = "Toggle_party"
	glyph.text = "P"
	root.add_child(glyph)
	_check(not _is_real_name(glyph, "P"), "a single glyph is not a name")
	_check(not _is_real_name(glyph, "Toggle_party"), "the node name is not a name")
	_check(not _is_real_name(glyph, ""), "an empty label is not a name")
	_check(_is_real_name(glyph, "Party Members"), "real words are a name")
	glyph.queue_free()
	await process_frame
