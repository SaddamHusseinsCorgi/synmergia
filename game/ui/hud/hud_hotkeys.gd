## HudHotkeys - Single authority for all HUD panel keybinds.
##
## All HUD keypresses are handled here and routed to MenuManager.
## No InputManager dependency -- listens to raw key events directly.
## Esc closes the topmost panel. Other keys toggle specific panels.
##
## Keymap:
##   ESC  -> close topmost panel
##   I    -> inventory
##   C    -> character panel
##   P    -> party
##   G    -> guild
##   F    -> friends
##   Q    -> quests
##   B    -> bank/vault
##   K    -> skill academy
##   H    -> blacksmith
##   M    -> world map
##   N    -> notifications
##   O    -> settings/options
##   Y    -> achievements
##   X    -> character transfer
##   R    -> trade
##   T    -> titles
##   V    -> sky almanac (Skyward Concord)
##   L    -> lobby (matchmaking / duels / LFG -- the lobby is canonical)
##   F8   -> combat log (the one HUD panel with no MenuManager id: it is a
##           always-on surface, and hiding it silently would be worse than
##           showing it -- the toggle announces itself)
##   TAB  -> cycle targets (or focus within panel)
extends Node

var _hud: CanvasLayer
var _mm: Node
var _admin_toolbar: Node
var _world_map: Node
var _chat: Node
var _faction_ui: Node
var _achievement_ui: Node


func bind(hud: CanvasLayer) -> void:
	_hud = hud
	_mm = hud.get_node_or_null("MenuManager")
	_admin_toolbar = hud.get_node_or_null("AdminToolbar")
	_world_map = hud.get_node_or_null("WorldMap")
	_chat = hud.get_node_or_null("ChatUI")
	_faction_ui = hud.get_node_or_null("FactionUI")
	_achievement_ui = hud.get_node_or_null("AchievementUI")
	set_process_unhandled_input(true)


func _unhandled_input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return
	var k: InputEventKey = event
	if not k.pressed or k.echo:
		return
	var keycode: int = k.physical_keycode
	if keycode == 0:
		keycode = k.keycode

	match keycode:
			KEY_ESCAPE:
				_handle_escape()
				get_viewport().set_input_as_handled()
			KEY_I:
				_toggle_panel("inventory")
				get_viewport().set_input_as_handled()
			KEY_C:
				_toggle_panel("character")
				get_viewport().set_input_as_handled()
			KEY_P:
				_toggle_panel("party")
				get_viewport().set_input_as_handled()
			KEY_G:
				_toggle_panel("guild")
				get_viewport().set_input_as_handled()
			KEY_F:
				_toggle_panel("friends")
				get_viewport().set_input_as_handled()
			KEY_U:
				# The stable rides with the saddle: one key, two lawful
				# meanings. Mounted, U taps out of the saddle (the body's
				# poll dismisses this same frame; the toggle must not fight
				# it, so the event is swallowed) -- unmounted, U opens the
				# stable. F stays the friends panel exactly where it was.
				var rider_id := ""
				if GameManager and GameManager.selected_character_data:
					rider_id = str(GameManager.selected_character_data.id)
				if RideService != null and rider_id != "" \
						and RideService.active_mount_id(rider_id) != "":
					get_viewport().set_input_as_handled()
				else:
					_toggle_panel("mounts")
					get_viewport().set_input_as_handled()
			KEY_Q:
				_toggle_panel("quests")
				get_viewport().set_input_as_handled()
			KEY_B:
				_toggle_panel("bank")
				get_viewport().set_input_as_handled()
			KEY_K:
				_toggle_panel("skill_academy")
				get_viewport().set_input_as_handled()
			KEY_H:
				_toggle_panel("blacksmith")
				get_viewport().set_input_as_handled()
			KEY_M:
				_toggle_world_map()
				get_viewport().set_input_as_handled()
			KEY_O:
				_toggle_settings()
				get_viewport().set_input_as_handled()
			KEY_N:
				_toggle_panel("faction")
				get_viewport().set_input_as_handled()
			KEY_Y:
				_toggle_panel("achievement")
				get_viewport().set_input_as_handled()
			KEY_X:
				_toggle_panel("transfer")
				get_viewport().set_input_as_handled()
			KEY_R:
				_toggle_panel("trade")
				get_viewport().set_input_as_handled()
			KEY_T:
				_toggle_panel("titles")
				get_viewport().set_input_as_handled()
			KEY_V:
				_toggle_panel("sky_almanac")
				get_viewport().set_input_as_handled()
			KEY_J:
				_toggle_panel("chronicle")
				get_viewport().set_input_as_handled()
			KEY_L:
				_toggle_panel("lobby")
				get_viewport().set_input_as_handled()
			KEY_F8:
				_toggle_combat_log()
				get_viewport().set_input_as_handled()
			KEY_TAB:
				_handle_tab_cycling(k.shift_pressed)
				get_viewport().set_input_as_handled()
func _handle_tab_cycling(shift: bool) -> void:
	# If any panel is open, delegate Tab to the panel for focus cycling
	if _mm and _mm.has_method("get_open_panels"):
		var open_panels: Array = _mm.get_open_panels()
		if not open_panels.is_empty():
			var top: String = open_panels[-1]
			var panel_node: Node = _mm.get_panel_node(top)
			if panel_node and panel_node.has_method("_on_tab_pressed"):
				panel_node._on_tab_pressed(shift)
			return
	# No panel open -> do nothing here. Target cycling on Tab is owned
	# by InputManager (player_input "target_next" -> the player body).
	# Cycling here as well double-advanced the target on every press.


func _handle_escape() -> void:
	if not _mm:
		return
	# Round 8: ESC runs the FULL back stack (panel -> menu bar -> exit
	# confirm), same as Android back and the web browser back bridge --
	# one gesture, one law, all entry points.
	if _mm.has_method("request_back_internal"):
		_mm.request_back_internal()
	elif _mm.has_method("close_top_menu"):
		_mm.close_top_menu()
	elif _mm.has_method("close_all_menus"):
		_mm.close_all_menus()


func _toggle_panel(panel_id: String) -> void:
	if not _mm:
		return
	if _mm.has_method("toggle_menu"):
		_mm.toggle_menu(panel_id)
	elif _mm.has_method("open_menu") and _mm.has_method("close_menu"):
		# Manual toggle if toggle_menu not available
		if _mm.has_method("singleton"):
			var inst = _mm.singleton()
			if inst and inst.has_method("is_panel_open"):
				if inst.is_panel_open(panel_id):
					_mm.close_menu(panel_id)
				else:
					_mm.open_menu(panel_id)
		else:
			_mm.open_menu(panel_id)


func _toggle_world_map() -> void:
	if _world_map and _world_map.has_method("toggle"):
		_world_map.toggle()
	elif _mm and _mm.has_method("toggle_menu"):
		_mm.toggle_menu("world_map")


## The combat log is a plain HUD child (not a MenuManager panel), so it owns its
## own open/close state -- and announces the flip, because a live region that
## appears or vanishes silently is a change a reader never hears.
func _toggle_combat_log() -> void:
	if _hud == null:
		return
	var log := _hud.get_node_or_null("CombatLog")
	if log != null and log.has_method("toggle_open"):
		log.toggle_open()


func _toggle_settings() -> void:
	# Settings registers with MenuManager once it adopts in, so O toggles it
	# ON the back stack like every other hotkey. Toggled directly, ESC with
	# Settings open skipped it and asked "Leave the world?" over it.
	if _mm and _mm.has_method("get_panel_node") and _mm.get_panel_node("settings") != null:
		_toggle_panel("settings")
		return
	if _hud:
		# The panel re-parents into MenuManager's layer at ready (z-stack
		# law), so a direct "SettingsPanel" child lookup goes stale --
		# route through HudLayer's dynamic resolver.
		var panel: Node = null
		if _hud.has_method("_resolve_settings_panel"):
			panel = _hud._resolve_settings_panel()
		else:
			panel = _hud.get_node_or_null("SettingsPanel")
		if panel and panel.has_method("toggle"):
			panel.toggle("")
		elif panel and panel.has_method("open"):
			panel.open("")
		elif panel:
			panel.visible = not panel.visible

func _toggle_faction() -> void:
	if _faction_ui and _faction_ui.has_method("toggle"):
		_faction_ui.toggle()
	elif _faction_ui:
		_faction_ui.visible = not _faction_ui.visible

func _toggle_achievement() -> void:
	if _achievement_ui and _achievement_ui.has_method("toggle"):
		_achievement_ui.toggle()
	elif _achievement_ui:
		_achievement_ui.visible = not _achievement_ui.visible
