## TooltipManager - Unified tooltip system
## Item tooltips, ability tooltips, NPC info tooltips
extends Control
class_name TooltipManager

const GameTier = preload("res://core/schemas/game_tier.gd")
const UIStyles = preload("res://ui/components/ui_styles.gd")
const PointerLaw = preload("res://core/input/pointer_law.gd")


## Tooltip types
enum TooltipType { ITEM, ABILITY, NPC, QUEST, PLAYER }

## Singleton
static var instance: TooltipManager

## Current tooltip
var _current_type: TooltipType = TooltipType.ITEM
var _data: Dictionary = {}
var _owner: Control = null

## Components
var _panel: PanelContainer
var _content: VBoxContainer

## Positioning
var _offset: Vector2 = Vector2(10, 10)
var _follow_mouse: bool = true


func _ready() -> void:
	instance = self
	_setup_ui()
	hide()


func _setup_ui() -> void:
	name = "TooltipManager"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_panel = PanelContainer.new()
	_panel.name = "TooltipPanel"
	_panel.custom_minimum_size = Vector2(250, 100)
	_panel.z_index = 1000
	add_child(_panel)

	_panel.add_theme_stylebox_override("panel", UIStyles.create_panel_style(
		UIStyles.TOOLTIP_COLORS.background, UIStyles.COLORS.accent_gold, 2, "md", "sm"))

	_content = VBoxContainer.new()
	_content.name = "Content"
	_panel.add_child(_content)


func _process(_delta: float) -> void:
	if visible and _follow_mouse:
		_update_position()


## Place the panel next to the control that OWNS it when there is one. The old
## body followed the mouse unconditionally, which is wrong twice: `at_owner`
## was accepted and ignored, and on a touch device there is no mouse to follow
## -- the panel landed at the last touch point, under the finger. Anchoring to
## the owner is the one placement both a hovering pointer and a finger get.
func _update_position() -> void:
	if not _panel:
		return
	var screen_size := get_viewport().get_visible_rect().size
	var size := _panel.get_combined_minimum_size()
	var pos: Vector2

	if _owner != null and is_instance_valid(_owner) and _owner.is_inside_tree():
		var r := _owner.get_global_rect()
		pos = Vector2(r.position.x, r.position.y - size.y - _offset.y)
		if pos.y < 0.0:
			pos.y = r.end.y + _offset.y
		pos.x = clampf(pos.x, 0.0, maxf(0.0, screen_size.x - size.x))
		pos.y = clampf(pos.y, 0.0, maxf(0.0, screen_size.y - size.y))
	else:
		var mouse_pos := get_viewport().get_mouse_position()
		pos = mouse_pos + _offset
		if pos.x + size.x > screen_size.x:
			pos.x = mouse_pos.x - size.x - _offset.x
		if pos.y + size.y > screen_size.y:
			pos.y = mouse_pos.y - size.y - _offset.y

	_panel.global_position = pos


## ============================================================================
## PUBLIC API
## ============================================================================

static func singleton() -> TooltipManager:
	return instance


func show_item(item_data: Dictionary, at_owner: Control = null) -> void:
	_current_type = TooltipType.ITEM
	_data = item_data
	_owner = at_owner
	_follow_mouse = at_owner == null
	_populate_item_tooltip()
	_update_size()
	show()
	_update_position()


func show_ability(ability_data: Dictionary, at_owner: Control = null) -> void:
	_current_type = TooltipType.ABILITY
	_data = ability_data
	_owner = at_owner
	_follow_mouse = at_owner == null
	_populate_ability_tooltip()
	_update_size()
	show()
	_update_position()


func show_npc(npc_data: Dictionary, at_owner: Control = null) -> void:
	_current_type = TooltipType.NPC
	_data = npc_data
	_owner = at_owner
	_follow_mouse = at_owner == null
	_populate_npc_tooltip()
	_update_size()
	show()
	_update_position()


func show_player(player_data: Dictionary, at_owner: Control = null) -> void:
	_current_type = TooltipType.PLAYER
	_data = player_data
	_owner = at_owner
	_follow_mouse = at_owner == null
	_populate_player_tooltip()
	_update_size()
	show()
	_update_position()


func show_quest(quest_data: Dictionary, at_owner: Control = null) -> void:
	_current_type = TooltipType.QUEST
	_data = quest_data
	_owner = at_owner
	_follow_mouse = at_owner == null
	_populate_quest_tooltip()
	_update_size()
	show()
	_update_position()


func hide_tooltip() -> void:
	hide()
	_data = {}
	_owner = null


## ============================================================================
## THE INSPECT AFFORDANCE -- one attach, both modes
## ============================================================================
##
## A tooltip is the only way to read an item's stats, an ability's cost or an
## NPC's purpose. The builders above shipped with ZERO call sites, and hover
## is the only gesture a mouse has: on touch there is no hover at all, so a
## hover-only wiring is a desktop-only feature.
##
## So the gesture and the surface are separate. `attach()` installs BOTH --
## hover where there is a pointer that can hover, long-press where there is a
## finger -- and both end in the same show_*() call. One call shape means a
## new slot cannot ship desktop-only:
##
##     TooltipManager.attach(slot, func() -> Dictionary: return item.tooltip_data(), "item")
##
## `provider` is called at gesture time, so a slot whose item changes needs no
## re-wiring; call attach() again only to change the kind.

const LONG_PRESS_SECONDS := 0.45
const META_KIND := "tooltip_kind"
const META_PROVIDER := "tooltip_provider"
const META_TIMER := "tooltip_timer"
const META_WIRED := "tooltip_wired"
const META_ACTION := "tooltip_action"
const META_PRESS := "tooltip_press"


## `action` is the control's SECONDARY action, offered inside the panel:
## {"label": "Clear slot", "callable": Callable}. A held finger on a slot means
## "tell me about this", so a destructive secondary action cannot ride the same
## gesture (SecondaryGesture defers to the provider) -- the panel carries it
## instead, and the mouse keeps its right click.
static func attach(control: Control, provider: Callable, kind: String = "item",
		action: Dictionary = {}) -> void:
	var tm := singleton()
	if tm == null or control == null or not is_instance_valid(control):
		return
	tm._attach(control, provider, kind, action)


func _attach(control: Control, provider: Callable, kind: String, action: Dictionary = {}) -> void:
	control.set_meta(META_PROVIDER, provider)
	control.set_meta(META_KIND, kind)
	control.set_meta(META_ACTION, action)
	if control.has_meta(META_WIRED):
		return
	control.set_meta(META_WIRED, true)
	control.mouse_entered.connect(_on_attach_hover_in.bind(control))
	control.mouse_exited.connect(_on_attach_hover_out.bind(control))
	control.gui_input.connect(_on_attach_input.bind(control))
	var timer := Timer.new()
	timer.name = "TooltipLongPress"
	timer.one_shot = true
	timer.wait_time = LONG_PRESS_SECONDS
	timer.timeout.connect(_show_for.bind(control))
	control.add_child(timer)
	control.set_meta(META_TIMER, timer)


## Is there a pointer that can hover? NOT a question about the platform: the
## web build runs on phones AND on desktops with a mouse, so "web" is not an
## answer. InputManager already resolves it (web + touchscreen => TOUCH mode).
## Test seam: a headless run cannot change the hardware. Null in every real
## build, so the probe below is the only answer the game ever gets.
var _pointer_override = null


func pointer_is_mouse() -> bool:
	if _pointer_override != null:
		return bool(_pointer_override)
	# A real event outranks the hardware probe: a touch laptop has a mouse, and
	# a phone with a stylus has a pointer. What the user actually used last is
	# the answer -- and a finger mid-scroll must not pop a phantom hover.
	if PointerLaw.last_known():
		return not PointerLaw.last_is_finger()
	var im = get_node_or_null("/root/InputManager")
	if im != null and im.has_method("get_input_mode"):
		if int(im.get_input_mode()) == int(im.InputMode.TOUCH):
			return false
	return not (DisplayServer.is_touchscreen_available() \
		and (OS.has_feature("web") or OS.has_feature("mobile")))


func _on_attach_hover_in(control: Control) -> void:
	if not pointer_is_mouse():
		return
	_show_for(control)


func _on_attach_hover_out(control: Control) -> void:
	if is_visible_for(control):
		hide_tooltip()


func _on_attach_input(event: InputEvent, control: Control) -> void:
	if PointerLaw.is_ghost(event):
		return
	var timer := control.get_meta(META_TIMER, null) as Timer
	if timer == null:
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			control.set_meta(META_PRESS, event.position)
			timer.start()
		else:
			# A short tap is the control's own gesture (select/use). Only the
			# long press inspects, so the same finger keeps doing both.
			timer.stop()
	elif event is InputEventScreenDrag and timer.time_left > 0.0:
		# A hold is a press that does NOT move: once the finger travels past the
		# slop it is a drag (a scroll body, a slot reorder), not an inspect.
		var from: Vector2 = control.get_meta(META_PRESS, event.position)
		if from.distance_to(event.position) > PointerLaw.DRAG_SLOP:
			timer.stop()


func _show_for(control: Control) -> void:
	if control == null or not is_instance_valid(control):
		return
	var provider: Callable = control.get_meta(META_PROVIDER, Callable())
	if not provider.is_valid():
		return
	var data = provider.call()
	if not (data is Dictionary) or (data as Dictionary).is_empty():
		return
	# A provider that knows better than its attach() site says so itself (a
	# target frame inspects an NPC or a player depending on what it holds).
	var kind := String(control.get_meta(META_KIND, "item"))
	if data.has("kind"):
		kind = String(data["kind"])
	match kind:
		"ability": show_ability(data, control)
		"npc": show_npc(data, control)
		"player": show_player(data, control)
		"quest": show_quest(data, control)
		_: show_item(data, control)
	_add_action(control)
	_update_size()
	_update_position()
	_announce(data)


## The control's secondary action, as a button in the panel. Sized as a touch
## target because this button is the ONLY way to reach the action on a phone.
func _add_action(control: Control) -> void:
	var action: Dictionary = control.get_meta(META_ACTION, {})
	var cb: Callable = action.get("callable", Callable())
	if not cb.is_valid() or _content == null:
		return
	_add_divider()
	var btn := Button.new()
	btn.name = "TooltipAction"
	btn.text = String(action.get("label", "Action"))
	btn.custom_minimum_size = Vector2(0, 44)
	btn.add_theme_font_size_override("font_size", UIStyles.font_rung("body"))
	UIStyles.apply_accessibility(btn, btn.text)
	btn.pressed.connect(func() -> void:
		hide_tooltip()
		cb.call())
	_content.add_child(btn)


## A tooltip is content a reader must get: the panel is drawn over the world
## and is never focused, so nothing else would ever speak it.
func _announce(data: Dictionary) -> void:
	var text := String(data.get("name", ""))
	var desc := String(data.get("description", ""))
	if desc != "":
		text = "%s. %s" % [text, desc] if text != "" else desc
	if text.strip_edges() == "":
		return
	var svc := get_node_or_null("/root/A11yService")
	if svc != null and svc.has_method("announce"):
		svc.announce(text, UIStyles.LIVE_POLITE, "tooltip")


## A tooltip opened by a long press has no mouse-exit to close it: the next
## touch anywhere else is the dismissal. A tap ON the owner is the control's
## own gesture and is left alone.
##
## This autoload sees every event, so it is also where PointerLaw learns what
## the user last really used. Without that, a finger mid-scroll still emits a
## phantom hover and pops a tooltip.
func _input(event: InputEvent) -> void:
	PointerLaw.note(event)
	if not visible:
		return
	var pos := Vector2.ZERO
	if event is InputEventScreenTouch and event.pressed:
		pos = event.position
	elif event is InputEventMouseButton and event.pressed \
		and event.button_index == MOUSE_BUTTON_LEFT:
		pos = event.position
	else:
		return
	# A press ON the panel is the panel's own control (the action button).
	if _panel != null and _panel.is_visible_in_tree() and _panel.get_global_rect().has_point(pos):
		return
	if _owner != null and is_instance_valid(_owner) and _owner.is_inside_tree() \
		and _owner.get_global_rect().has_point(pos):
		return
	hide_tooltip()


func is_visible_for(p_owner: Control) -> bool:
	return visible and _owner == p_owner


## ============================================================================
## TOAST BAR
## ============================================================================
##
## Lightweight floating notification. Stacks from the top-right, fades in
## and auto-dismisses after `duration`. Called by HudIntegrator when
## NotificationService signals fire (and any other system that wants a
## non-blocking player-visible alert).

const _TOAST_STACK_LIMIT: int = 5
const _TOAST_FADE_SECONDS: float = 0.25

var _toast_root: VBoxContainer
var _active_toasts: Array[Control] = []

func _ensure_toast_root() -> void:
	if _toast_root and is_instance_valid(_toast_root):
		return
	_toast_root = VBoxContainer.new()
	_toast_root.name = "ToastStack"
	_toast_root.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_toast_root.anchor_left = 1.0
	_toast_root.anchor_right = 1.0
	_toast_root.offset_left = -360.0
	_toast_root.offset_top = 24.0
	_toast_root.offset_right = -24.0
	_toast_root.add_theme_constant_override("separation", UIStyles.space("sm"))
	_toast_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_toast_root)

func show_toast(text: String, color: Color = UIStyles.TEXT_COLORS.default_bright, duration: float = 3.0) -> void:
	if text == "":
		return
	_ensure_toast_root()
	# Trim the stack so a flood of notifications doesn't bury the player.
	while _active_toasts.size() >= _TOAST_STACK_LIMIT:
		var oldest: Control = _active_toasts.pop_front()
		if is_instance_valid(oldest):
			oldest.queue_free()

	var panel := PanelContainer.new()
	panel.modulate = Color(1, 1, 1, 0)
	panel.add_theme_stylebox_override("panel", UIStyles.create_panel_style(
		UIStyles.TEXT_COLORS.toast_bg, color, 2, "sm", "sm"))
	_toast_root.add_child(panel)

	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(320, 0)
	panel.add_child(label)

	_active_toasts.append(panel)

	# The fade is motion; the hold is dwell. Only the fade is collapsed under
	# reduce motion -- accelerating the whole tween would make a toast vanish
	# instead of resting for the time the player was given to read it.
	var fade: float = UIStyles.get_animation_duration(_TOAST_FADE_SECONDS)
	# ui-motion-exempt: dwell timer, the fades around it are already collapsed
	var tween := create_tween()
	tween.tween_property(panel, "modulate:a", 1.0, fade)
	tween.tween_interval(maxf(0.1, duration))
	tween.tween_property(panel, "modulate:a", 0.0, fade)
	tween.tween_callback(Callable(panel, "queue_free"))
	# Keep the stack list in sync if Godot frees it earlier. Capture the
	# instance id (an int) rather than the node: the manager-owned tween
	# outlives the panel, and invoking a lambda whose captured Object was
	# freed prints "Lambda capture at index 0 was freed" every toast.
	var panel_id := panel.get_instance_id()
	tween.tween_callback(func() -> void:
		for i in range(_active_toasts.size() - 1, -1, -1):
			var t = _active_toasts[i]
			if not is_instance_valid(t) or t.get_instance_id() == panel_id:
				_active_toasts.remove_at(i)
	)


## ============================================================================
## TOOLTIP CONTENT
## ============================================================================

func _clear_content() -> void:
	if not _content:
		return
	for child in _content.get_children():
		child.queue_free()


func _add_title(text: String, color: Color = Color(1, 1, 1)) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", UIStyles.font_rung("body"))
	label.add_theme_color_override("font_color", color)
	if _content:
		_content.add_child(label)


func _add_line(text: String, color: Color = UIStyles.TEXT_COLORS.default) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	if _content:
		_content.add_child(label)


func _add_spacer(height: int = 5) -> void:
	var spacer := Control.new()
	spacer.custom_minimum_size.y = height
	if _content:
		_content.add_child(spacer)


func _add_divider() -> void:
	var sep := HSeparator.new()
	if _content:
		_content.add_child(sep)


func _populate_item_tooltip() -> void:
	_clear_content()

	var item_name: String = _data.get("name", "Unknown Item")
	var rarity: String = _data.get("rarity", "common")

	var rarity_color: Color = GameTier.color(rarity)

	_add_title(item_name, rarity_color)

	var item_type: String = _data.get("type", "Item")
	var item_level: int = _data.get("item_level", 0)
	if item_level > 0:
		item_type = "%s  -  Item Level %d" % [item_type, item_level]
	_add_line(item_type, UIStyles.TEXT_COLORS.default)

	var required_level: int = _data.get("required_level", 0)
	if required_level > 1:
		_add_line("Requires Level %d" % required_level, Color(1, 0.55, 0.35))

	_add_spacer()

	# Stats
	var stats: Array = _data.get("stats", [])
	for stat in stats:
		var stat_text := "  %s: +%d" % [stat.get("name", ""), stat.get("value", 0)]
		_add_line(stat_text, UIStyles.TEXT_COLORS.success)

	_add_spacer()

	# Description
	var desc: String = _data.get("description", "")
	if not desc.is_empty():
		_add_line(desc, UIStyles.TEXT_COLORS.default)

	_add_spacer()

	# Bind status
	if _data.get("soulbound", false):
		_add_line("Soulbound", Color(1, 0.7, 0.2))
	elif _data.get("bind_on_pickup", false):
		_add_line("Binds on pickup", Color(1, 0.7, 0.2))

	# Stack info
	if _data.get("stack_size", 1) > 1:
		_add_line("Stack: %d" % _data.get("stack_size", 1), UIStyles.TEXT_COLORS.default)


func _populate_ability_tooltip() -> void:
	_clear_content()

	var ability_name: String = _data.get("name", "Unknown Ability")
	var gold: Color = Color(1, 0.85, 0.4)
	_add_title(ability_name, gold)

	var ability_type: String = _data.get("type", "Ability")
	_add_line(ability_type, UIStyles.TEXT_COLORS.default)

	_add_spacer()

	# Cost
	var mana_cost: int = _data.get("mana_cost", 0)
	if mana_cost > 0:
		_add_line("Mana Cost: %d" % mana_cost, UIStyles.TEXT_COLORS.info)

	# Cooldown
	var cooldown: float = _data.get("cooldown", 0.0)
	if cooldown > 0:
		_add_line("Cooldown: %.1fs" % cooldown, Color(1, 0.7, 0.2))

	_add_spacer()

	# Range
	var range_val: float = _data.get("range", 0.0)
	if range_val > 0:
		_add_line("Range: %.1fm" % range_val, UIStyles.TEXT_COLORS.default)

	# Cast time
	var cast_time: float = _data.get("cast_time", 0.0)
	if cast_time > 0:
		_add_line("Cast Time: %.1fs" % cast_time, UIStyles.TEXT_COLORS.default)

	_add_spacer()

	# Description
	var desc: String = _data.get("description", "")
	if not desc.is_empty():
		_add_line(desc, UIStyles.TEXT_COLORS.default)


func _populate_npc_tooltip() -> void:
	_clear_content()

	var npc_name: String = _data.get("name", "Unknown NPC")
	var gold: Color = Color(1, 0.85, 0.4)
	_add_title(npc_name, gold)

	var npc_type: String = _data.get("type", "NPC")
	_add_line(npc_type, UIStyles.TEXT_COLORS.default)

	_add_spacer()

	# Level (if combat NPC)
	var level: int = _data.get("level", 0)
	if level > 0:
		_add_line("Level: %d" % level, Color(1, 1, 1))

	var max_health: int = _data.get("max_health", 0)
	if max_health > 0:
		_add_line("Health: %d / %d" % [_data.get("health", max_health), max_health],
				UIStyles.TEXT_COLORS.success)

	var desc: String = _data.get("description", "")
	if not desc.is_empty():
		_add_line(desc, UIStyles.TEXT_COLORS.default)

	# Services
	var services: Array = _data.get("services", [])
	for service in services:
		_add_line("[%s]" % service, UIStyles.TEXT_COLORS.info)


func _populate_player_tooltip() -> void:
	_clear_content()

	var player_name: String = _data.get("name", "Unknown")
	var guild_name: String = _data.get("guild", "")
	var gold: Color = Color(1, 0.85, 0.4)

	_add_title(player_name, gold)

	if not guild_name.is_empty():
		_add_line("[%s]" % guild_name, UIStyles.TEXT_COLORS.info)

	_add_spacer()

	var level: int = _data.get("level", 1)
	var class_label: String = _data.get("class", "Adventurer")
	_add_line("Level %d %s" % [level, class_label], UIStyles.TEXT_COLORS.default)

	var max_health: int = _data.get("max_health", 0)
	if max_health > 0:
		_add_line("Health: %d / %d" % [_data.get("health", max_health), max_health],
				UIStyles.TEXT_COLORS.success)

	# PvP status
	if _data.get("pvp_enabled", false):
		_add_line("PvP Enabled", Color(1, 0.7, 0.2))


func _populate_quest_tooltip() -> void:
	_clear_content()

	var quest_name: String = _data.get("name", "Unknown Quest")
	var quest_type: String = _data.get("type", "Side")

	var type_color: Color = UIStyles.TEXT_COLORS.default
	match quest_type.to_lower():
		"main": type_color = Color(1, 0.85, 0.4)
		"side": type_color = UIStyles.TEXT_COLORS.info
		"daily": type_color = UIStyles.TEXT_COLORS.success

	_add_title(quest_name, type_color)
	_add_line("[%s Quest]" % quest_type, type_color)

	_add_spacer()

	var desc: String = _data.get("description", "")
	if not desc.is_empty():
		_add_line(desc, UIStyles.TEXT_COLORS.default)


func _update_size() -> void:
	# Auto-size based on content
	if not _content or not _panel:
		return
	var height := 0.0
	for child in _content.get_children():
		if child is Control:
			height += (child as Control).get_combined_minimum_size().y
	_panel.custom_minimum_size.y = maxi(60, height + 20)
