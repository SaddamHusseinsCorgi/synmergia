## test_chat_history_cap - the chat history is capped, not unbounded.
##
## ChatUI meant to keep the newest half once _max_messages lines arrived, but
## its trim split RichTextLabel.text -- which append_text() never updates (it
## stays ""), so nothing was ever dropped: 6000 lines held 6000 paragraphs and
## ~100 MB. The contract now:
##
##   1. the history never holds more than _max_messages lines (plus the empty
##      paragraph after the newest line's "\n");
##   2. the kept lines are the NEWEST ones, in order;
##   3. _message_count tracks the lines actually held, so the next trim is
##      _max_messages / 2 lines away (amortized, not one per message).
##
## Run: cd game && godot --headless --path . --script res://tests/test_chat_history_cap.gd
extends SceneTree

const CHAT_PATH := "res://ui/components/chat_ui.gd"
const SAY := 0

var _pass := 0
var _fail := 0

func _initialize() -> void:
	await process_frame
	await _run()
	print("chat_history_cap: %d passed, %d failed" % [_pass, _fail])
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
	var rtl: RichTextLabel = chat.get("_chat_history")
	var cap: int = int(chat.get("_max_messages"))
	_check(rtl != null and cap > 0, "the chat builds its history and a cap (%d)" % cap)

	var sent := cap * 7 + 13
	var peak := 0
	for i in range(sent):
		chat.add_message("npc_wolf", SAY, "line %d" % i)
		peak = maxi(peak, rtl.get_paragraph_count() - 1)
	_check(peak <= cap + 1, "the history never holds more than the cap (peak %d lines for %d sent)" % [peak, sent])

	var lines := rtl.get_parsed_text().split("\n")
	# The last element is the empty paragraph after the newest line.
	var newest := lines[lines.size() - 2]
	_check(newest.ends_with("line %d" % (sent - 1)), "the newest line is kept (%s)" % newest)
	_check(not rtl.get_parsed_text().contains("line 0\n"), "the oldest line was dropped")
	var ordered := true
	var prev := -1
	for l in lines:
		if l.is_empty():
			continue
		var n := int(l.get_slice("line ", 1))
		if n <= prev:
			ordered = false
		prev = n
	_check(ordered, "the kept lines are the newest ones, in order")
	_check(int(chat.get("_message_count")) == rtl.get_paragraph_count() - 1,
		"the message count tracks the lines held (%d)" % int(chat.get("_message_count")))

	chat.queue_free()
	await process_frame
