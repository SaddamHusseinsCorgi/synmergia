## test_ws_url_resolve.gd - the browser WebSocket URL is a String.
##
## NetworkManager._connect_websocket did
##   ws_url = JavaScriptBridge.eval("window.SynmergiaConfig.serverUrl", true) or ws_url
## GDScript's `or` returns a bool, so on the web build every connect raised
## "Trying to assign value of type 'bool' to a variable of type 'String'"
## and the browser client never opened its socket. The URL now resolves
## through NetworkManager.resolve_ws_url (the configured value when it is a
## non-empty String, else the ip:port fallback). Headless cannot take the
## web branch, so this pins the helper, the `or` trap itself, and the call
## site's source.
##
##   cd game && godot --headless --path . --script res://tests/test_ws_url_resolve.gd
##
## The source checks run first and the exit is 0 only when exactly
## EXPECTED checks passed: on the old file resolve_ws_url does not exist,
## the call script-errors and aborts _run, and a bare "no FAIL" exit used
## to report that as a pass.
##
## Exit 0 = all pass.
extends SceneTree

const EXPECTED := 10

var _pass := 0
var _fail := 0


func _initialize() -> void:
	await process_frame
	_run()
	print("WsUrlResolve: %d passed, %d failed (%d expected)" % [_pass, _fail, EXPECTED])
	quit(0 if _fail == 0 and _pass == EXPECTED else 1)


func _run() -> void:
	# The call site routes through the helper, not through `or`.
	var src := FileAccess.get_file_as_string("res://core/autoload/network_manager.gd")
	_assert(src.find(") or ws_url") < 0, "no `eval(...) or ws_url` left in the connect path")
	_assert(src.find("resolve_ws_url(JavaScriptBridge.eval(") >= 0, "the web branch resolves through resolve_ws_url")
	_assert(src.find("static func resolve_ws_url(") >= 0, "network_manager.gd defines resolve_ws_url")

	var NM = load("res://core/autoload/network_manager.gd")
	_assert(NM != null, "network_manager.gd compiles")
	if NM == null:
		return
	var fallback := "ws://127.0.0.1:7777"

	# The trap the old line fell into: `or` is a boolean operator.
	var configured: Variant = "wss://play.example/ws"
	_assert(typeof(configured or fallback) == TYPE_BOOL, "`a or b` yields a bool in GDScript (the old bug)")

	# Absent helper (old file): stop here, short of EXPECTED, rather than
	# letting the call abort _run.
	if src.find("static func resolve_ws_url(") < 0:
		return
	_assert(NM.resolve_ws_url("wss://play.example/ws", fallback) == "wss://play.example/ws",
		"a configured server URL wins")
	_assert(NM.resolve_ws_url(null, fallback) == fallback, "no page config (eval -> null) keeps the fallback")
	_assert(NM.resolve_ws_url("", fallback) == fallback, "an empty config keeps the fallback")
	_assert(NM.resolve_ws_url("   ", fallback) == fallback, "a blank config keeps the fallback")
	_assert(NM.resolve_ws_url(true, fallback) == fallback and typeof(NM.resolve_ws_url(null, fallback)) == TYPE_STRING,
		"a non-String config keeps the fallback, and the result is always a String")


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS: %s" % msg)
	else:
		_fail += 1
		print("  FAIL: %s" % msg)
