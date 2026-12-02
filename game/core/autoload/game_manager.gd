## GameManager - Master game state controller
##
## Handles game state transitions and overall game flow
extends Node

const SpawnMetadata = preload("res://core/events/spawn_metadata.gd")
const CharacterData = preload("res://core/schemas/character_data.gd")
const UIStyles = preload("res://ui/components/ui_styles.gd")
# LoadingUI loaded at runtime to avoid preload issues

## Defensive logger - get GameLog at runtime to avoid compile-time circular deps
func _log(level: int, msg: String) -> void:
	var log_node = get_node_or_null("/root/GameLog")
	if log_node and log_node.has_method("info"):
		match level:
			0: log_node.debug(msg)
			1: log_node.info(msg)
			2: log_node.warn(msg)
			3: log_node.error(msg)

signal game_state_changed(state: GameState)
signal paused
signal resumed
signal game_started
signal game_ended
signal player_entered_world(player_id: String, character_data: Resource)

enum GameState {
	LOADING,
	LOGIN,
	MAIN_MENU,
	LOBBY,
	CHARACTER_SELECT,
	PLAYING,
	PAUSED
}

var current_state: GameState = GameState.LOADING
var previous_state: GameState = GameState.LOADING
var is_paused: bool = false

var selected_character_data: Resource = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("GameManager initialized")

func _process(delta: float) -> void:
	if current_state == GameState.LOADING:
		_check_loading_complete()

func _input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		if current_state == GameState.PLAYING:
			# ESC is also the "close top panel" key. _input runs BEFORE
			# the unhandled-input phase where HudHotkeys lives, so an
			# immediate pause here froze the game with panels open (they
			# could never receive ESC). Defer one frame: if a panel closes
			# on ESC this frame, the pause is skipped; if nothing is open,
			# the game pauses (Esc-to-pause preserved).
			var open: Array = MenuManager.get_open_panels() if MenuManager.instance != null else []
			if not open.is_empty():
				return  # HudHotkeys closes the top panel via unhandled input
			pause_game()
		elif current_state == GameState.PAUSED:
			resume_game()

func change_state(new_state: GameState) -> void:
	if new_state == current_state:
		return

	previous_state = current_state
	current_state = new_state

	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("Game state changed: %s -> %s" % [GameState.keys()[previous_state], GameState.keys()[new_state]])
	game_state_changed.emit(new_state)

	match new_state:
		GameState.LOADING:
			_handle_loading_state()
		GameState.LOGIN:
			_handle_login_state()
		GameState.MAIN_MENU:
			_handle_main_menu_state()
		GameState.LOBBY:
			_handle_lobby_state()
		GameState.CHARACTER_SELECT:
			_handle_character_select_state()
		GameState.PLAYING:
			# Async (the world path awaits frames to paint the loading
			# overlay before the heavy scene build). GDScript fire-and-
			# forget: the coroutine continues on its own.
			_handle_playing_state()
		GameState.PAUSED:
			pass  # Handled by pause_game/resume_game

## A pause a blind player cannot hear is a frozen screen with no explanation:
## the key press that froze the world must say so, assertively, because it
## interrupts play. A11yService runs PROCESS_MODE_ALWAYS, so the line is still
## spoken while the tree is paused.
func _announce(text: String) -> void:
	var svc = get_node_or_null("/root/A11yService")
	if svc != null and svc.has_method("announce"):
		svc.announce(text, UIStyles.LIVE_ASSERTIVE, "state:" + text)


func pause_game() -> void:
	if current_state != GameState.PLAYING:
		return

	is_paused = true
	get_tree().paused = true

	previous_state = current_state
	current_state = GameState.PAUSED

	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("Game paused")
	_announce("Paused")
	paused.emit()

func resume_game() -> void:
	if current_state != GameState.PAUSED:
		return

	is_paused = false
	get_tree().paused = false

	current_state = GameState.PLAYING

	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("Game resumed")
	_announce("Resumed")
	resumed.emit()

func start_game() -> void:
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("Starting game...")
	change_state(GameState.PLAYING)
	game_started.emit()

func end_game() -> void:
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("Ending game...")
	change_state(GameState.MAIN_MENU)
	game_ended.emit()

func _check_loading_complete() -> void:
	# Override in subclasses to check for resource loading
	pass

func _handle_loading_state() -> void:
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("Loading resources...")
	var overlay := _ensure_boot_loading_overlay()
	var shown_ms := Time.get_ticks_msec()
	if overlay != null:
		overlay.show_loading("Loading resources...")
		await get_tree().process_frame
		await _hold_loading_min(overlay, shown_ms)

func _handle_login_state() -> void:
	_show_loading_and_change_scene("res://ui/menus/login.tscn", "Loading login screen...")

func _handle_main_menu_state() -> void:
	_show_loading_and_change_scene("res://ui/menus/main_menu.tscn", "Loading main menu...")

func _handle_lobby_state() -> void:
	var _ls = get_node_or_null("/root/LoginService"); if not _ls or not _ls.is_logged_in():
		# Defensive: route to login if state machine was reached without auth
		if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").warn("GameManager: LOBBY reached without login, redirecting")
		change_state(GameState.LOGIN)
		return
	_show_loading_and_change_scene("res://ui/menus/lobby.tscn", "Loading lobby...")

func _handle_character_select_state() -> void:
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("Loading character_select scene...")
	_show_loading_and_change_scene("res://ui/menus/character_select.tscn", "Loading character select...")

func _handle_playing_state() -> void:
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("Entering gameplay")
	_initialize_world_services()
	# PLANAR-RETIREMENT STEP 5: the world is the globe, always. The old
	# planar/spherical branch here was the last live reader of the
	# planar scene; the planet is the one open world now, and the only
	# planar surface left is the INSTANCE contract (instance_contract.gd
	# -- arena/duel/dungeon/royale), which is unaffected. WorldShape
	# survives as the shape parameter the instance contract reads;
	# nothing here branches on it anymore.
	var world_scene: String = "res://scenes/worlds/globe_world.tscn"
	# The world scene loads in EVERY mode. The old headless skip was
	# built on a misconception: Godot 4 headless runs the full scene
	# tree + physics (only drawing is absent -- probes/terrain tests
	# build real 3D worlds headless), and the Player node lives INSIDE
	# the world scene, so skipping the scene here skipped the player
	# spawn itself. Live-journey tests booted fine but had no player to
	# find (audit round 22).
	#
	# The overlay must be VISIBLE and PAINTED before the world's
	# heavy _ready freezes the tree (round-5: species-select Join
	# never showed a loading screen -- the first frame painted the
	# overlay and the world build in the same frozen frame).
	var overlay := _ensure_boot_loading_overlay()
	if overlay != null:
		overlay.show_loading("Loading world...")
		await get_tree().process_frame
		await get_tree().process_frame
	_show_loading_and_change_scene(world_scene, "Loading world...")
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("World scene loaded")

	# Emit player_entered_world for services like StarterKitService
	if selected_character_data:
		var cd := selected_character_data as CharacterData
		var player_id := cd.character_id if cd else ""
		if not player_id.is_empty():
			notify_player_entered_world(player_id, selected_character_data)

## Emit player_entered_world exactly once per player per boot. Both the
## login flow and direct world scene runs route through here so services
## listening on this signal (StarterKitService, the achievement onboarding
## chain) never double-fire.
var _entered_world_ids: Dictionary = {}

func notify_player_entered_world(player_id: String, character_data = null) -> void:
	if player_id.is_empty():
		return
	if _entered_world_ids.has(player_id):
		return
	_entered_world_ids[player_id] = true
	player_entered_world.emit(player_id, character_data)
	if get_node_or_null("/root/GameLog"):
		get_node_or_null("/root/GameLog").info("Emitted player_entered_world for: %s" % player_id)

## Play-day feedback #1: LOADING SCREENS. The old path read the static
## LoadingUI.instance -- which lives INSIDE hud_layer.tscn, i.e. inside
## the scene being replaced -- so it was null exactly when a loading
## screen is needed (character select -> world). The boot overlay is a
## persistent root-level CanvasLayer (layer 100, above every HUD): it
## survives scene changes and shows for every transition.
var _loading_layer: CanvasLayer = null
var _loading_overlay: Control = null

func _ensure_boot_loading_overlay() -> Control:
	if _loading_overlay != null and is_instance_valid(_loading_overlay):
		return _loading_overlay
	if _loading_layer == null or not is_instance_valid(_loading_layer):
		_loading_layer = CanvasLayer.new()
		_loading_layer.name = "BootLoadingLayer"
		_loading_layer.layer = 100
		get_tree().root.add_child(_loading_layer)
	var LUI = load("res://ui/components/loading_ui.gd")
	if LUI == null:
		return null
	_loading_overlay = LUI.new()
	_loading_overlay.name = "BootLoadingOverlay"
	_loading_layer.add_child(_loading_overlay)
	return _loading_overlay

func _show_loading_and_change_scene(scene_path: String, status_text: String) -> void:
	var overlay := _ensure_boot_loading_overlay()
	var shown_ms := Time.get_ticks_msec()
	if overlay != null:
		overlay.show_loading(status_text)
		# TWO frames, not one: the overlay must be on screen BEFORE the
		# swap starts -- one frame only painted it during the same frame
		# the heavy world _ready froze the tree, so the species-select
		# "Join" hop never showed anything (round-5 report).
		await get_tree().process_frame
		await get_tree().process_frame
	# THE ANIMATED LOAD: chunk the scene load across frames with the
	# threaded loader and drive REAL progress into the bar. The old
	# change_scene_to_file path blocked the main thread for the whole
	# load -- the spinner froze precisely while the biggest cost ran,
	# which read as a dead screen (the "loading screen doesn't animate"
	# report). The get_status poll only yields BETWEEN chunks, so the
	# ring keeps spinning; the progress list gives the percentage.
	var ok: bool = await _threaded_scene_swap(scene_path, overlay, status_text)
	if not ok:
		# The overlay is showing the failure and its retry. Hiding it here
		# would drop the user back on the old screen with no explanation.
		return
	# Play-day feedback #8: hold the screen until the new scene is
	# actually current. The heavy world _ready runs synchronously
	# inside the swap, so this genuinely covers the freeze; the
	# safety cap keeps a broken path from sticking. (TIME cap, not a
	# frame cap: wasm frames run 2-4/s, a frame loop would stick.
	var wait_ms := 0
	while wait_ms < 90000:
		var frame_start := Time.get_ticks_msec()
		var cs := get_tree().current_scene
		if cs != null and cs.is_inside_tree() and cs.scene_file_path == scene_path:
			break
		await get_tree().process_frame
		wait_ms += Time.get_ticks_msec() - frame_start
	if wait_ms >= 90000:
		if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").error("Scene swap wait timed out for %s (90s)" % scene_path)
	if overlay != null:
		await _hold_loading_min(overlay, shown_ms)

## Threaded load + swap. Returns false on load failure (logged, old
## direct-change path stands as the fallback so a broken scene cannot
## stick). Every other transition keeps working identically.
func _threaded_scene_swap(scene_path: String, overlay: Control, status_text: String) -> bool:
	if not ResourceLoader.exists(scene_path):
		return _direct_change_or_fail(scene_path, overlay)
	var op = ResourceLoader.load_threaded_request(scene_path)
	if op != OK:
		return _direct_change_or_fail(scene_path, overlay)
	var started := Time.get_ticks_msec()
	var packed: PackedScene = null
	while true:
		var progress: Array = []
		var status = ResourceLoader.load_threaded_get_status(scene_path, progress)
		match status:
			ResourceLoader.THREAD_LOAD_LOADED:
				packed = ResourceLoader.load_threaded_get(scene_path)
				break
			ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").error("Threaded load failed for %s; direct fallback" % scene_path)
				return _direct_change_or_fail(scene_path, overlay)
			ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				pass
		if overlay != null and is_instance_valid(overlay) and not progress.is_empty():
			overlay.show_progress(clampf(float(progress[0]) * 100.0, 0.0, 99.0), status_text)
		await get_tree().process_frame
		if Time.get_ticks_msec() - started > 90000:
			if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").error("Threaded load timed out for %s (90s); direct fallback" % scene_path)
			return _direct_change_or_fail(scene_path, overlay)
	if packed == null:
		return _direct_change_or_fail(scene_path, overlay)
	var err = get_tree().change_scene_to_packed(packed)
	if err == OK:
		return true
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").error("Failed to load %s: %s" % [scene_path, err])
	return _direct_change_or_fail(scene_path, overlay)

## The last resort: change scene directly, synchronously. Returns true when the
## swap was taken. When even that fails there is no scene to show, so the
## overlay stops pretending to load and says what happened -- with the way
## back, because a full-screen error with no button is a dead end.
func _direct_change_or_fail(scene_path: String, overlay: Control) -> bool:
	var err: int = get_tree().change_scene_to_file(scene_path)
	if err == OK:
		return true
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").error("GameManager: could not load %s (error %d)" % [scene_path, err])
	if overlay != null and is_instance_valid(overlay) and overlay.has_method("show_error"):
		overlay.show_error("Could not load %s." % scene_path.get_file(),
			_show_loading_and_change_scene.bind(scene_path, "Loading..."))
	return false

## Keep the overlay up at least long enough to read as an intentional
## screen (fast transitions otherwise flash under 200 ms).
func _hold_loading_min(overlay: Control, shown_ms: int) -> void:
	var elapsed := Time.get_ticks_msec() - shown_ms
	const MIN_VISIBLE_MS := 700
	if elapsed < MIN_VISIBLE_MS:
		await get_tree().create_timer((MIN_VISIBLE_MS - elapsed) / 1000.0).timeout
	if overlay != null and is_instance_valid(overlay):
		overlay.hide_loading()

func _initialize_world_services() -> void:
	# Only initialize once
	if _world_initialized:
		return
	_world_initialized = true

	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("GameManager: Initializing world services...")

	# Initialize world (loads zones, factions)
	var _ws = get_node_or_null("/root/WorldService"); if _ws:
		_ws.initialize_world()

	# Initialize player tracking in ShardManager
	if ShardManager:
		ShardManager.start_server()

	# Connect EntityService player tracking to ShardManager
	if EntityService:
		EntityService.player_joined.connect(_on_player_joined)
		EntityService.player_left.connect(_on_player_left)

	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("GameManager: World services initialized")

func _on_player_joined(player, _metadata: SpawnMetadata) -> void:
	if ShardManager:
		ShardManager.player_connected()
	# The mesh registry's player truth: assign this player to THIS shard so
	# the coordinator's roster (per-shard player_count, get_online_players,
	# cross-shard routing) tracks real logins. Idempotent per player.
	_assign_player_to_mesh(player)
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("Player joined: %s" % player.display_name)

func _on_player_left(player, _metadata: SpawnMetadata) -> void:
	if ShardManager:
		ShardManager.player_disconnected()
	_release_player_from_mesh(player)
	if get_node_or_null("/root/GameLog"): get_node_or_null("/root/GameLog").info("Player left: %s" % player.display_name)

## The mesh player-routing seam (labs/prd-shard-mesh.md). CoordinatorService
## owns the roster; it just needs to be told who is here. Guarded so a
## missing coordinator (script-mode probes) is a silent no-op -- the join/leave
## leg already runs well past autoload order.
func _assign_player_to_mesh(player) -> void:
	var coord = get_node_or_null("/root/CoordinatorService")
	if coord == null or not coord.has_method("assign_player_to_shard"):
		return
	var pid := _mesh_player_id(player)
	if pid.is_empty():
		return
	coord.assign_player_to_shard(pid, _mesh_local_shard_id())

func _release_player_from_mesh(player) -> void:
	var coord = get_node_or_null("/root/CoordinatorService")
	if coord == null or not coord.has_method("remove_player_from_shard"):
		return
	var pid := _mesh_player_id(player)
	if pid.is_empty():
		return
	coord.remove_player_from_shard(pid)

## A stable player id for the mesh: the body's entity_id (the character id
## the globe stamps before registration). Falls back to display_name so a
## probe body without an entity_id still routes.
func _mesh_player_id(player) -> String:
	if player == null or not is_instance_valid(player):
		return ""
	if "entity_id" in player and str(player.get("entity_id")) != "":
		return str(player.get("entity_id"))
	if "display_name" in player:
		return str(player.get("display_name"))
	return ""

## The shard THIS process serves. ShardManager owns the id; MeshRole is the
## env-only fallback for a coordinator-less boot.
func _mesh_local_shard_id() -> String:
	if ShardManager:
		return ShardManager.shard_id
	return "shard_1"

var _world_initialized := false

func is_gameplay_active() -> bool:
	return current_state == GameState.PLAYING and not is_paused

func get_state() -> GameState:
	return current_state
