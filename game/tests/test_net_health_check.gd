## test_net_health_check.gd - the connection health check speaks Godot 4.
##
## NetworkManager._process calls _check_connection_health() every frame
## while a client is CONNECTED, and it opened with the Godot 3 call
## multiplayer.is_network_server(). SceneMultiplayer has no such method,
## so every connected client raised "Nonexistent function
## 'is_network_server'" sixty times a second. The Godot 4 call is
## is_server(). This pins the API the check relies on, then runs the
## check on a stub server peer and asserts it kicks a peer whose heartbeat
## is stale (the old call errored before reaching the kick loop). The
## source check runs first and the exit is 0 only when exactly EXPECTED
## checks passed, so an aborted run cannot pass.
##
##   cd game && godot --headless --path . --script res://tests/test_net_health_check.gd
##
## Exit 0 = all pass.
extends SceneTree

const EXPECTED := 6

## A server-side peer (unique id 1) that records disconnect_peer calls.
class StubServerPeer extends MultiplayerPeerExtension:
	var kicked: Array = []

	func _get_unique_id() -> int:
		return 1

	func _is_server() -> bool:
		return true

	func _get_connection_status() -> MultiplayerPeer.ConnectionStatus:
		return MultiplayerPeer.CONNECTION_CONNECTED

	func _disconnect_peer(peer: int, _force: bool) -> void:
		kicked.append(peer)

	func _get_available_packet_count() -> int:
		return 0

	func _poll() -> void:
		pass

	func _close() -> void:
		pass

var _pass := 0
var _fail := 0


func _initialize() -> void:
	await process_frame
	_run()
	print("NetHealthCheck: %d passed, %d failed (%d expected)" % [_pass, _fail, EXPECTED])
	quit(0 if _fail == 0 and _pass == EXPECTED else 1)


func _run() -> void:
	var src := FileAccess.get_file_as_string("res://core/autoload/network_manager.gd")
	_assert(src.find(".is_network_server(") < 0, "network_manager no longer calls is_network_server()")

	var mp = root.get_multiplayer()
	_assert(mp != null, "the tree has a MultiplayerAPI")
	if mp == null:
		return
	_assert(not mp.has_method("is_network_server"), "Godot 4 SceneMultiplayer has no is_network_server()")
	_assert(mp.has_method("is_server"), "Godot 4 SceneMultiplayer has is_server()")

	var nm = root.get_node_or_null("NetworkManager")
	_assert(nm != null, "NetworkManager autoload present")
	if nm == null:
		return
	# Give the manager its own multiplayer branch on a stub server peer,
	# with one fresh and one stale peer; the check must kick only the
	# stale one.
	var stub := StubServerPeer.new()
	var own_mp := SceneMultiplayer.new()
	own_mp.multiplayer_peer = stub
	set_multiplayer(own_mp, nm.get_path())
	var saved_peers: Dictionary = nm.connected_peers
	nm.connected_peers = {
		41: {"last_heartbeat": Time.get_ticks_msec()},
		42: {"last_heartbeat": Time.get_ticks_msec() - 60000},
	}
	nm._check_connection_health()
	nm.connected_peers = saved_peers
	set_multiplayer(null, nm.get_path())
	_assert(stub.kicked == [42], "the health check kicks the stale peer only (kicked %s)" % str(stub.kicked))


func _assert(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("  PASS: %s" % msg)
	else:
		_fail += 1
		print("  FAIL: %s" % msg)
