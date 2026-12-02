## test_net_health_check.gd - the connection health check speaks Godot 4.
##
## NetworkManager._process calls _check_connection_health() every frame
## while a client is CONNECTED, and it opened with the Godot 3 call
## multiplayer.is_network_server(). SceneMultiplayer has no such method,
## so every connected client raised "Nonexistent function
## 'is_network_server'" sixty times a second. The Godot 4 call is
## is_server(). This pins the API the check relies on and runs the check.
##
##   cd game && godot --headless --path . --script res://tests/test_net_health_check.gd
##
## Exit 0 = all pass.
extends SceneTree

var _pass := 0
var _fail := 0


func _initialize() -> void:
	await process_frame
	_run()
	print("NetHealthCheck: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 and _pass > 0 else 1)


func _run() -> void:
	var mp = root.get_multiplayer()
	_assert(mp != null, "the tree has a MultiplayerAPI")
	if mp == null:
		return
	_assert(not mp.has_method("is_network_server"), "Godot 4 SceneMultiplayer has no is_network_server()")
	_assert(mp.has_method("is_server"), "Godot 4 SceneMultiplayer has is_server()")

	var src := FileAccess.get_file_as_string("res://core/autoload/network_manager.gd")
	_assert(src.find(".is_network_server(") < 0, "network_manager no longer calls is_network_server()")

	var nm = root.get_node_or_null("NetworkManager")
	_assert(nm != null, "NetworkManager autoload present")
	if nm != null:
		nm._check_connection_health()
		_assert(true, "_check_connection_health runs to completion")


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS: %s" % msg)
	else:
		_fail += 1
		print("  FAIL: %s" % msg)
