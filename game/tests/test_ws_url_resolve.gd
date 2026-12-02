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
## Exit 0 = all pass.
extends SceneTree

var _pass := 0
var _fail := 0


func _initialize() -> void:
	await process_frame
	_run()
	print("WsUrlResolve: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 and _pass > 0 else 1)


func _run() -> void:
	var NM = load("res://core/autoload/network_manager.gd")
	_assert(NM != null, "network_manager.gd compiles")
	if NM == null:
		return
	var fallback := "ws://127.0.0.1:7777"

	# The trap the old line fell into: `or` is a boolean operator.
	var configured: Variant = "wss://play.example/ws"
	_assert(typeof(configured or fallback) == TYPE_BOOL, "`a or b` yields a bool in GDScript (the old bug)")

	_assert(NM.resolve_ws_url("wss://play.example/ws", fallback) == "wss://play.example/ws",
		"a configured server URL wins")
	_assert(NM.resolve_ws_url(null, fallback) == fallback, "no page config (eval -> null) keeps the fallback")
	_assert(NM.resolve_ws_url("", fallback) == fallback, "an empty config keeps the fallback")
	_assert(NM.resolve_ws_url("   ", fallback) == fallback, "a blank config keeps the fallback")
	_assert(NM.resolve_ws_url(true, fallback) == fallback, "a non-String config keeps the fallback")
	_assert(typeof(NM.resolve_ws_url(null, fallback)) == TYPE_STRING, "the result is always a String")

	# The call site routes through the helper, not through `or`.
	var src := FileAccess.get_file_as_string("res://core/autoload/network_manager.gd")
	_assert(src.find(") or ws_url") < 0, "no `eval(...) or ws_url` left in the connect path")
	_assert(src.find("resolve_ws_url(JavaScriptBridge.eval(") >= 0, "the web branch resolves through resolve_ws_url")


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS: %s" % msg)
	else:
		_fail += 1
		print("  FAIL: %s" % msg)
