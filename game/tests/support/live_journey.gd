## live_journey.gd - ONE in-process walk from boot to a live world.
##
## The live receipts used to re-implement the menu journey with fixed
## timestamps and the retired guest button. That made a UI change fail three
## unrelated batteries at once. This helper drives the REAL flow instead:
##
##   main_menu -> login/register -> lobby -> character_select -> world
##
## Every control is addressed by its stable `ui:` handle from A11yService
## (`activate_by_id` / `set_value_by_id`), and every transition waits on a
## bounded predicate -- never a wall-clock slot. It opens no socket and uses
## no test-only game path: button presses, form writes and card choices all
## go through the same signals a human uses.
##
## Usage:
##   const LiveJourney = preload("res://tests/support/live_journey.gd")
##   var journey: Dictionary = await LiveJourney.enter_world(self)
##   if not journey["ok"]:
##       print(journey["reason"])
##   var player = journey["player"]
##
## The result carries:
##   ok, reason, trace (main_menu/login/lobby/character_select/world),
##   account_id, scene, player, character_select_state
extends RefCounted

const MAIN_MENU_SCENE := "res://ui/menus/main_menu.tscn"
const SCENE_TIMEOUT_MS := 20000
const ID_TIMEOUT_MS := 10000
const WORLD_TIMEOUT_MS := 90000


## Walk the full account journey and return the live globe player.
static func enter_world(tree: SceneTree, world_shape: String = "planar") -> Dictionary:
	var out: Dictionary = {
		"ok": false,
		"reason": "",
		"trace": [],
		"account_id": "",
		"scene": null,
		"player": null,
		"character_select_state": false,
	}
	ProjectSettings.set_setting("synmergia/world/shape", world_shape)

	# A prior boot in this process may have left a session behind. The
	# journey always starts signed out, like a fresh launch.
	var login = tree.root.get_node_or_null("LoginService")
	if login != null and login.has_method("is_logged_in") and login.is_logged_in():
		login.logout()

	var a11y = tree.root.get_node_or_null("A11yService")
	if a11y == null:
		return _fail(out, "A11yService autoload missing")

	var err: int = tree.change_scene_to_file(MAIN_MENU_SCENE)
	if err != OK:
		return _fail(out, "main_menu.tscn failed to load (error %d)" % err)
	var menu = await _wait_for_scene(tree, "MainMenu", SCENE_TIMEOUT_MS)
	if menu == null:
		return _fail(out, "main menu did not become current")
	_trace(out, "main_menu")

	# Start -> Login. The old guest button is gone; every account is
	# email-bound.
	if not await _activate_suffix(a11y, tree, "/StartButton"):
		return _fail(out, "Start button missing or refused")
	var login_scene = await _wait_for_scene(tree, "Login", SCENE_TIMEOUT_MS)
	if login_scene == null:
		return _fail(out, "Start did not reach the login screen")
	_trace(out, "login")

	# Flip the form into register mode, then fill the real fields.
	if not await _activate_suffix(a11y, tree, "/RegisterButton"):
		return _fail(out, "Create Account button missing or refused")
	var email_handle: String = await _wait_for_suffix(a11y, tree, "/EmailField", ID_TIMEOUT_MS)
	if email_handle == "":
		return _fail(out, "register form did not expose an email field")

	var account_id := "probe_%d" % Time.get_ticks_usec()
	var password := "test_password_42"
	out["account_id"] = account_id
	if not await _set_suffix(a11y, tree, "/UsernameField", account_id):
		return _fail(out, "username field refused the write")
	if not await _set_suffix(a11y, tree, "/PasswordField", password):
		return _fail(out, "password field refused the write")
	if not await _set_suffix(a11y, tree, "/DisplayNameField", "ProbeHero"):
		return _fail(out, "display-name field refused the write")
	if not await _set_suffix(a11y, tree, "/EmailField", "%s@example.com" % account_id):
		return _fail(out, "email field refused the write")

	# The primary button is "Create & Enter" in register mode.
	if not await _activate_suffix(a11y, tree, "/LoginButton"):
		return _fail(out, "Create & Enter button missing or refused")
	var lobby = await _wait_for_scene(tree, "Lobby", SCENE_TIMEOUT_MS)
	if lobby == null:
		return _fail(out, "registration did not reach the lobby%s" % _login_error(tree))
	_trace(out, "lobby")

	# A fresh account has no characters: create one. The lobby then hands
	# off to character select with `creating_for_account` set.
	if not await _activate_suffix(a11y, tree, "/CreateButton"):
		return _fail(out, "Create New button missing or refused")
	var char_select = await _wait_for_scene(tree, "CharacterSelect", SCENE_TIMEOUT_MS)
	if char_select == null:
		return _fail(out, "Create New did not reach character select")
	_trace(out, "character_select")
	var gm = tree.root.get_node_or_null("GameManager")
	out["character_select_state"] = gm != null \
		and int(gm.current_state) == int(gm.GameState.CHARACTER_SELECT)

	# Choose the first species card and the first class card through their
	# real Select buttons. Handles are data-named (`species_<id>`,
	# `class_<id>`), so this survives card reordering.
	var species_handle: String = await _wait_for_contains(a11y, tree, "/species_", "/SelectBtn", ID_TIMEOUT_MS)
	if species_handle == "":
		return _fail(out, "character select exposed no species card")
	if not await _activate_id(a11y, tree, species_handle):
		return _fail(out, "species card refused activation")
	var class_handle: String = await _wait_for_contains(a11y, tree, "/class_", "/SelectBtn", ID_TIMEOUT_MS)
	if class_handle == "":
		return _fail(out, "character select exposed no class card")
	if not await _activate_id(a11y, tree, class_handle):
		return _fail(out, "class card refused activation")
	if not await _wait_for_enabled(a11y, tree, "/PlayButton", ID_TIMEOUT_MS):
		return _fail(out, "Enter World did not enable after the choices")
	if not await _activate_suffix(a11y, tree, "/PlayButton"):
		return _fail(out, "Enter World button refused activation")

	# Lobby auto-plays the newly created character and enters the globe.
	var post_play = await _wait_for_either_scene(tree, ["Lobby", "GlobeWorld"], SCENE_TIMEOUT_MS)
	if post_play == null:
		return _fail(out, "Enter World reached neither the lobby nor the globe")
	var world: Node = post_play
	if String(post_play.name) == "Lobby":
		world = await _wait_for_scene(tree, "GlobeWorld", WORLD_TIMEOUT_MS)
	if world == null:
		return _fail(out, "globe_world did not become current")
	var booted = await _wait_for_world(tree, WORLD_TIMEOUT_MS)
	if booted == null:
		return _fail(out, "globe world did not finish its boot waves")
	var player = _world_player(booted)
	if player == null:
		return _fail(out, "globe world finished booting without a local player")

	out["ok"] = true
	out["scene"] = booted
	out["player"] = player
	_trace(out, "world")
	return out


static func _fail(out: Dictionary, reason: String) -> Dictionary:
	out["ok"] = false
	out["reason"] = reason
	print("  [journey] FAIL: %s" % reason)
	return out


static func _trace(out: Dictionary, step: String) -> void:
	var trace: Array = out["trace"]
	trace.append(step)


static func _wait_for_scene(tree: SceneTree, scene_name: String, timeout_ms: int) -> Node:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		var scene = tree.current_scene
		if scene != null and String(scene.name) == scene_name:
			await tree.process_frame
			return scene
		await tree.process_frame
	return null


static func _wait_for_either_scene(tree: SceneTree, scene_names: Array, timeout_ms: int) -> Node:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		var scene = tree.current_scene
		if scene != null and scene_names.has(String(scene.name)):
			await tree.process_frame
			return scene
		await tree.process_frame
	return null


static func _wait_for_world(tree: SceneTree, timeout_ms: int) -> Node:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		var scene = tree.current_scene
		if scene != null and String(scene.name) == "GlobeWorld" \
				and scene.has_meta("boot_waves_done_ms") and _world_player(scene) != null:
			await tree.process_frame
			return scene
		await tree.process_frame
	return null


static func _id_ends(a11y: Node, suffix: String) -> String:
	for entry in a11y.snapshot():
		var handle := String(entry.get("id", ""))
		if handle.ends_with(suffix):
			return handle
	return ""


static func _id_contains_ends(a11y: Node, contains: String, ends: String) -> String:
	for entry in a11y.snapshot():
		var handle := String(entry.get("id", ""))
		if handle.find(contains) >= 0 and handle.ends_with(ends):
			return handle
	return ""


static func _wait_for_suffix(a11y: Node, tree: SceneTree, suffix: String, timeout_ms: int) -> String:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		var handle := _id_ends(a11y, suffix)
		if handle != "":
			return handle
		await tree.process_frame
	return ""


static func _wait_for_contains(a11y: Node, tree: SceneTree, contains: String, ends: String, timeout_ms: int) -> String:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		var handle := _id_contains_ends(a11y, contains, ends)
		if handle != "":
			return handle
		await tree.process_frame
	return ""


static func _wait_for_enabled(a11y: Node, tree: SceneTree, suffix: String, timeout_ms: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		for entry in a11y.snapshot():
			var handle := String(entry.get("id", ""))
			if handle.ends_with(suffix):
				if not bool(entry.get("disabled", false)):
					return true
				break
		await tree.process_frame
	return false


static func _activate_id(a11y: Node, tree: SceneTree, handle: String) -> bool:
	if handle == "":
		return false
	var ok: bool = a11y.activate_by_id(handle)
	await tree.process_frame
	return ok


static func _activate_suffix(a11y: Node, tree: SceneTree, suffix: String) -> bool:
	var handle := _id_ends(a11y, suffix)
	var ok: bool = await _activate_id(a11y, tree, handle)
	return ok


static func _set_suffix(a11y: Node, tree: SceneTree, suffix: String, value) -> bool:
	var handle := _id_ends(a11y, suffix)
	if handle == "":
		return false
	var ok: bool = a11y.set_value_by_id(handle, value)
	await tree.process_frame
	return ok


static func _login_error(tree: SceneTree) -> String:
	var scene = tree.current_scene
	if scene == null:
		return ""
	var label = scene.get_node_or_null("Center/Panel/Form/ErrorLabel")
	if label != null and label.visible and String(label.text) != "":
		return " (%s)" % String(label.text)
	return ""


static func _world_player(scene: Node) -> Node:
	if scene == null or not is_instance_valid(scene):
		return null
	if "player" in scene:
		var body = scene.get("player")
		if body is Node and is_instance_valid(body):
			return body
	var tree = scene.get_tree()
	if tree != null:
		var pm = tree.root.get_node_or_null("PlayerManager")
		if pm != null and "local_player" in pm:
			var local = pm.local_player
			if local is Node and is_instance_valid(local):
				return local
	return null
