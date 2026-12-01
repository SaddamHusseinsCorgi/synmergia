## test_chat_dock - the chat panel is a bottom-left dock, collapsed by default.
##
## The old panel was a 400x290 block pinned at the top-left with z 300, so it
## covered the HUD and anything that loaded beside it. The contract now:
##
##   1. default state is COLLAPSED: the body is hidden, only a one-line bar
##      (<= DOCK_HEIGHT tall) is visible at the bottom-left corner;
##   2. the bar previews the latest message and counts unread lines while
##      collapsed;
##   3. expanding shows the body and clears the count; collapsing restores the
##      bar with the newest preview;
##   4. Enter (focus_input) expands, Escape folds, a sent line folds;
##   5. the bar carries a speakable accessible name (not a glyph, not the
##      node name) and the state is observable (is_collapsed()).
##
## Run: cd game && godot --headless --path . --script res://tests/test_chat_dock.gd
extends SceneTree

const CHAT_PATH := "res://ui/components/chat_ui.gd"
const SAY := 0

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("chat_dock: %d passed, %d failed" % [_pass, _fail])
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

func _run() -> void:
	var chat = load(CHAT_PATH).new()
	root.add_child(chat)
	await process_frame
	await process_frame

	var bar: Button = chat.get("_dock_bar")
	var body: Control = chat.get("_panel_root")

	# 1. Default: collapsed, slim, bottom-left.
	_check(chat.has_method("is_collapsed") and chat.is_collapsed(), "chat opens collapsed")
	_check(bar != null and bar.visible, "the dock bar is visible")
	_check(body != null and not body.visible, "the chat body is hidden while collapsed")
	_check(chat.anchor_top == 1.0 and chat.anchor_left == 0.0, "the dock is anchored to the bottom-left corner")
	_check(chat.offset_bottom < 0.0, "the dock sits above the bottom edge")
	_check(chat.size.y <= float(chat.DOCK_HEIGHT) + 2.0,
		"a collapsed dock is one slim line (%dpx)" % int(chat.size.y))
	_check(bar.text.begins_with("Chat"), "the bar names itself in its own text")

	# 2. A message while collapsed updates the preview and the unread count.
	chat.add_message("npc_wolf", SAY, "the pack is moving east")
	_check(bar.text.contains("the pack is moving east"), "the bar previews the latest message")
	_check(bar.text.contains("Chat (1)"), "a collapsed dock counts unread lines")

	chat.add_message("npc_wolf", SAY, "second line")
	_check(bar.text.contains("Chat (2)") and bar.text.contains("second line"),
		"the preview follows the newest line and the count climbs")

	# 3. Expanding shows the body and clears the count.
	chat.expand_dock()
	_check(not chat.is_collapsed(), "expand_dock() opens the panel")
	_check(body.visible, "the body is visible when expanded")
	_check(not bar.text.contains("("), "expanding clears the unread count")
	_check(chat.size.y > float(chat.DOCK_HEIGHT) * 2.0, "an expanded dock is taller than the bar")

	# A message read while open is not unread.
	chat.add_message("npc_wolf", SAY, "third line")
	_check(not bar.text.contains("(1)"), "a line read while open is not unread")

	# 4. Collapsing restores the slim bar with the newest preview.
	chat.collapse_dock()
	_check(chat.is_collapsed(), "collapse_dock() folds the panel")
	_check(not body.visible, "the body is hidden again")
	_check(bar.text.contains("third line"), "the bar keeps the newest preview after folding")
	_check(chat.size.y <= float(chat.DOCK_HEIGHT) + 2.0, "the folded dock is slim again")

	# Enter from the HUD opens the panel.
	chat.focus_input()
	_check(not chat.is_collapsed(), "focus_input() expands a collapsed dock")
	_check(chat.get("_chat_input").has_focus(), "focus_input() lands in the chat input")

	# Escape folds it.
	var esc := InputEventAction.new()
	esc.action = "ui_cancel"
	esc.pressed = true
	chat._on_chat_input_gui_input(esc)
	_check(chat.is_collapsed(), "Escape folds the panel from the input")

	# A submitted command folds it too (deterministic: no server round trip).
	chat.expand_dock()
	chat._on_message_submitted("/definitely_not_a_command")
	_check(chat.is_collapsed(), "sending a line folds the panel")

	# 5. Long lines truncate to one line; the bar stays a bar.
	chat.add_message("npc_wolf", SAY, "x".repeat(400))
	_check(bar.text.length() < 80, "a wall of text is truncated on the bar (%d chars)" % bar.text.length())
	_check(bar.text.ends_with("..."), "truncation is marked with an ellipsis")

	# 6. The bar is announceable.
	var name: String = String(bar.get("accessibility_name"))
	_check(name == "Chat", "the bar carries a speakable accessible name")
	var description: String = String(bar.get("accessibility_description"))
	_check(description.contains("unread") or description.contains("Latest"),
		"the bar's description carries the unread/preview state")

	chat.queue_free()
	await process_frame
