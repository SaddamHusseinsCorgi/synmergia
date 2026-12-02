## ChatUI - In-game chat panel with channels
## Uses UIStyles for consistent theming
extends Control
class_name ChatUI

## Script-class reference (ChatService is an autoload in-game; loading
## the script directly gives us its enum/constants without the global --
## script-mode-safe; mirrors the ReportKind idiom in chat_service).
const ChatSvcScript = preload("res://core/services/chat_service.gd")
const UIStyles = preload("res://ui/components/ui_styles.gd")
const PointerLaw = preload("res://core/input/pointer_law.gd")

func _chat_svc() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("ChatService")) if tree and tree.root else null

func _pmgr() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("PlayerManager")) if tree and tree.root else null

func _entity_svc() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("EntityService")) if tree and tree.root else null

func _perm_mgr() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("PermissionManager")) if tree and tree.root else null

func _notify_svc() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("NotificationService")) if tree and tree.root else null

func _admin_cmds() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("AdminCommands")) if tree and tree.root else null

func _security_svc() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null(NodePath("SecurityService")) if tree and tree.root else null


## Escape BBCode brackets in user-supplied content.
static func _esc(text: String) -> String:
	return text.replace('[', '[lb]')

## Chat history display
var _chat_history: RichTextLabel
var _chat_input: LineEdit
var _channel_selector: OptionButton

## State
var _current_channel: int = ChatSvcScript.Channel.SAY
var _is_visible: bool = true
var _max_messages: int = 100
var _message_count: int = 0

## Channel tabs
var _tabs: HBoxContainer
var _tab_buttons: Dictionary = {}

## Constants
const CHAT_WIDTH: int = 400
const CHAT_HEIGHT: int = 250
const INPUT_HEIGHT: int = 30

## Local player info
var _player_info_label: Label

## Dock state. The panel sits in the bottom-left corner and collapses to a
## one-line bar that previews the latest message, so a persistent 400x290
## block never covers the HUD or the panels that load beside it. Collapsed is
## the default: chat is a tool you open, not a wall you play behind.
enum Dock { COLLAPSED, EXPANDED }
const DOCK_HEIGHT: int = 28
const PREVIEW_CHARS: int = 44

var _dock_state: int = Dock.COLLAPSED
var _dock_bar: Button
var _panel_root: VBoxContainer
var _latest_preview: String = ""
var _unread: int = 0

func _ready() -> void:
	_setup_ui()
	_setup_accessibility()
	_connect_signals()

func _setup_accessibility() -> void:
	pass

func update_accessibility_settings(high_contrast: bool, text_scale: float, reduce_motion: bool) -> void:
	# Update channel tabs
	if _tabs:
		for child in _tabs.get_children():
			if child is Button:
				child.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
				var scale = UIStyles.get_text_scale()
				var current_size: int = child.get_theme_font_size("font_size")
				if current_size > 0:
					child.add_theme_font_size_override("font_size", int(current_size * scale))

	# Update chat history
	if _chat_history:
		_chat_history.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
		var scale = UIStyles.get_text_scale()
		var current_size: int = _chat_history.get_theme_font_size("default_font_size")
		if current_size > 0:
			_chat_history.add_theme_font_size_override("default_font_size", int(current_size * scale))

	# Update chat input
	if _chat_input:
		_chat_input.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
		var scale = UIStyles.get_text_scale()
		var current_size: int = _chat_input.get_theme_font_size("font_size")
		if current_size > 0:
			_chat_input.add_theme_font_size_override("font_size", int(current_size * scale))

	# Update the dock bar
	if _dock_bar:
		var bar_scale := UIStyles.get_text_scale()
		var bar_size: int = _dock_bar.get_theme_font_size("font_size")
		if bar_size > 0:
			_dock_bar.add_theme_font_size_override("font_size", int(bar_size * bar_scale))

func _setup_ui() -> void:
	# Bottom-left dock. The control's own rect is the whole dock; the body
	# (tabs, history, input) is one child and the collapsed bar is another,
	# so the two can never disagree about where the panel is. The old layout
	# anchored the inner vbox to BOTTOM_LEFT inside a CanvasLayer parent,
	# which left the panel's own rect undefined -- on the web export the tabs
	# rendered at the top edge while the input landed mid-screen with a dead
	# gap between them (the "garbled chat" in feedback #4).
	set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	offset_left = 8
	offset_bottom = -8

	# Main container
	var vbox := VBoxContainer.new()
	vbox.name = "ChatBody"
	vbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	vbox.offset_left = 4
	vbox.offset_top = 4
	vbox.offset_right = -4
	vbox.offset_bottom = -4
	add_child(vbox)
	_panel_root = vbox

	# Channel tabs
	_tabs = HBoxContainer.new()
	_tabs.custom_minimum_size.y = 28
	_tabs.focus_mode = Control.FOCUS_ALL
	_tabs.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	vbox.add_child(_tabs)
	_create_channel_tabs()

	# Chat history (RichTextLabel for colorized messages)
	_chat_history = RichTextLabel.new()
	_chat_history.custom_minimum_size.y = CHAT_HEIGHT
	_chat_history.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chat_history.bbcode_enabled = true
	_chat_history.scroll_following = true
	_chat_history.modulate = Color(1, 1, 1, 0.9)
	_chat_history.add_theme_color_override("default_color", UIStyles.COLORS.text_primary)
	_chat_history.meta_underlined = false
	_chat_history.focus_mode = Control.FOCUS_ALL
	_chat_history.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	# Scrollback is a WHEEL gesture on desktop and nothing at all on touch --
	# a RichTextLabel does not drag. Same affordance, per-mode gesture: drag
	# the history to read back, and landing at the bottom re-arms following.
	_chat_history.gui_input.connect(_on_history_gui_input)
	vbox.add_child(_chat_history)

	# Input container
	var input_container := HBoxContainer.new()
	input_container.custom_minimum_size.y = INPUT_HEIGHT
	vbox.add_child(input_container)

	# Channel selector dropdown
	_channel_selector = OptionButton.new()
	UIStyles.apply_accessibility(_channel_selector, "Chat channel", "Choose who hears your message", Control.FOCUS_ALL)
	_channel_selector.custom_minimum_size.x = 70
	_channel_selector.focus_mode = Control.FOCUS_ALL
	_channel_selector.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	_populate_channel_dropdown()
	_channel_selector.item_selected.connect(_on_channel_selected)
	input_container.add_child(_channel_selector)

	# Chat input
	_chat_input = LineEdit.new()
	_chat_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chat_input.placeholder_text = "Press Enter to chat..."
	var svc := _chat_svc()
	_chat_input.max_length = svc.MAX_MESSAGE_LENGTH if svc else 200
	_chat_input.focus_mode = Control.FOCUS_ALL
	_chat_input.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	_chat_input.text_submitted.connect(_on_message_submitted)
	_chat_input.gui_input.connect(_on_chat_input_gui_input)
	input_container.add_child(_chat_input)

	# Set initial channel
	_set_active_channel(ChatSvcScript.Channel.SAY)

	# The collapsed bar is the last child, so it sits at the bottom edge of
	# the dock in both states.
	_build_dock_bar(vbox)
	_apply_dock_state(false)

## The slim bar: one line, the latest message, and an unread count. Clicking
## it (or pressing Enter anywhere in the HUD) opens the panel; Escape or a
## sent message folds it back.
func _build_dock_bar(parent: VBoxContainer) -> void:
	_dock_bar = Button.new()
	_dock_bar.name = "ChatDock"
	_dock_bar.custom_minimum_size.y = DOCK_HEIGHT
	_dock_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dock_bar.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_dock_bar.clip_text = true
	_dock_bar.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_dock_bar.text = "Chat"
	UIStyles.apply_accessibility(_dock_bar, "Chat", "Open the chat panel", Control.FOCUS_ALL)
	_dock_bar.tooltip_text = "Chat (Enter to open)"
	_dock_bar.pressed.connect(toggle_dock)
	parent.add_child(_dock_bar)

## Collapsed shows only the bar; expanded shows the body above it. The rect is
## sized from the state, so a hidden body can never leave a dead gap.
func _apply_dock_state(animate: bool) -> void:
	var collapsed: bool = _dock_state == Dock.COLLAPSED
	_panel_root.visible = not collapsed
	var body_height: int = CHAT_HEIGHT + INPUT_HEIGHT + 36
	var height: int = DOCK_HEIGHT if collapsed else body_height + DOCK_HEIGHT
	offset_left = 8
	offset_right = 8 + CHAT_WIDTH
	offset_bottom = -8
	offset_top = -8 - height
	if animate and not collapsed:
		_panel_root.modulate.a = 0.0
		var tween: Tween = UIStyles.create_accessible_tween(_panel_root, 0.15)
		tween.tween_property(_panel_root, "modulate:a", 1.0, 0.15)

func is_collapsed() -> bool:
	return _dock_state == Dock.COLLAPSED

func toggle_dock() -> void:
	if _dock_state == Dock.COLLAPSED:
		expand_dock()
	else:
		collapse_dock()

func expand_dock() -> void:
	if _dock_state == Dock.EXPANDED:
		return
	_dock_state = Dock.EXPANDED
	_unread = 0
	_apply_dock_state(true)
	_refresh_dock_bar()

func collapse_dock() -> void:
	if _dock_state == Dock.COLLAPSED:
		return
	_dock_state = Dock.COLLAPSED
	_apply_dock_state(false)
	_refresh_dock_bar()
	if _dock_bar:
		_dock_bar.grab_focus()

## The bar's text is the plain preview (no BBCode: it is a Button label).
## Truncation keeps one line even when a player pastes a wall of text.
func _update_dock_preview(sender_name: String, message: String) -> void:
	var preview: String = message
	if sender_name != "" and sender_name != "System":
		preview = "%s: %s" % [sender_name, message]
	if preview.length() > PREVIEW_CHARS:
		preview = preview.substr(0, PREVIEW_CHARS - 3) + "..."
	_latest_preview = preview
	if _dock_state == Dock.COLLAPSED:
		_unread += 1
	_refresh_dock_bar()

func _refresh_dock_bar() -> void:
	if _dock_bar == null:
		return
	var head: String = "Chat"
	if _unread > 0:
		head = "Chat (%d)" % _unread
	if _latest_preview != "":
		_dock_bar.text = "%s  |  %s" % [head, _latest_preview]
	else:
		_dock_bar.text = head
	var description: String = "Open the chat panel."
	if _unread > 0:
		description = "Open the chat panel. %d unread." % _unread
	if _latest_preview != "":
		description += " Latest: %s" % _latest_preview
	UIStyles.apply_accessibility(_dock_bar, "Chat", description, Control.FOCUS_ALL)

## Touch scrollback. `scroll_following` is the "stick to newest" flag: a drag
## that leaves the bottom turns it off (so incoming lines do not yank the view
## out from under the reader), and dragging back to the bottom turns it on.
func _on_history_gui_input(event: InputEvent) -> void:
	if not (event is InputEventScreenDrag):
		return
	if PointerLaw.is_ghost(event):
		return
	var bar: VScrollBar = _chat_history.get_v_scroll_bar()
	if bar == null:
		return
	bar.value -= event.relative.y
	var at_bottom: bool = bar.value >= bar.max_value - 1.0
	_chat_history.scroll_following = at_bottom
	_chat_history.accept_event()


func _create_channel_tabs() -> void:
	# Create tabs for common channels
	var channels := [
		{"id": ChatSvcScript.Channel.SAY, "name": "Say", "color": UIStyles.COLORS.text_primary},
		{"id": ChatSvcScript.Channel.ZONE, "name": "Zone", "color": Color(0.0, 1.0, 0.0)},
		{"id": ChatSvcScript.Channel.PARTY, "name": "Party", "color": Color(0.0, 1.0, 0.53)},
		{"id": ChatSvcScript.Channel.GUILD, "name": "Guild", "color": Color(1.0, 0.67, 0.0)},
		{"id": ChatSvcScript.Channel.WHISPER, "name": "Whisper", "color": Color(1.0, 0.6, 1.0)},
	]

	for ch in channels:
		var btn := Button.new()
		btn.text = ch.name
		UIStyles.apply_accessibility(btn, "%s channel" % ch.name, "Read the %s channel" % ch.name, Control.FOCUS_ALL)
		btn.add_theme_color_override("font_color", ch.color)
		btn.add_theme_color_override("font_hover_color", Color(1, 1, 1))
		btn.custom_minimum_size.x = 60
		btn.toggle_mode = true
		btn.theme_type_variation = "TabButton"
		btn.button_pressed = false
		btn.focus_mode = Control.FOCUS_ALL
		btn.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
		btn.pressed.connect(_on_tab_clicked.bind(ch.id))
		_tabs.add_child(btn)
		_tab_buttons[ch.id] = btn

func _populate_channel_dropdown() -> void:
	_channel_selector.clear()
	_channel_selector.add_item("Say", ChatSvcScript.Channel.SAY)
	_channel_selector.add_item("Zone", ChatSvcScript.Channel.ZONE)
	_channel_selector.add_item("Party", ChatSvcScript.Channel.PARTY)
	_channel_selector.add_item("Guild", ChatSvcScript.Channel.GUILD)
	_channel_selector.add_item("Whisper", ChatSvcScript.Channel.WHISPER)
	_channel_selector.add_item("Trade", ChatSvcScript.Channel.TRADE)
	_channel_selector.add_item("Yell", ChatSvcScript.Channel.YELL)

func _connect_signals() -> void:
	var svc_sig := _chat_svc()
	if svc_sig:
		svc_sig.message_received.connect(_on_chat_message)

	# System messages on startup
	add_system_message("Chat loaded. Press Enter to chat, click tabs to switch channels.")
	# The startup hint is not an unread message; it is the panel saying hello.
	_unread = 0
	_refresh_dock_bar()

func _on_tab_clicked(channel: int) -> void:
	_set_active_channel(channel)

func _on_channel_selected(index: int) -> void:
	var channel: int = _channel_selector.get_item_id(index)
	_set_active_channel(channel)

func _set_active_channel(channel: int) -> void:
	_current_channel = channel

	# Update tab buttons
	for ch_id in _tab_buttons:
		var btn: Button = _tab_buttons[ch_id]
		btn.button_pressed = (ch_id == channel)

	# Update dropdown
	for i in range(_channel_selector.item_count):
		if _channel_selector.get_item_id(i) == channel:
			_channel_selector.selected = i
			break

	# Update player info channel label
	if _player_info_label:
		_player_info_label.text = _chat_svc().get_channel_name(channel)

	# Update input placeholder
	var channel_name: String = _chat_svc().get_channel_name(channel)
	_chat_input.placeholder_text = "Chat in %s..." % channel_name

func _on_message_submitted(text: String) -> void:
	if text.is_empty():
		return

	# Handle commands
	if text.begins_with("/"):
		_handle_command(text)
		_chat_input.clear()
		collapse_dock()
		return

	# Send via _chat_svc()
	var local_player_id := ""
	var sig_tree := Engine.get_main_loop() as SceneTree
	var player_manager := sig_tree.root.get_node_or_null(NodePath("PlayerManager")) if sig_tree and sig_tree.root else null
	if player_manager and player_manager.local_player:
		local_player_id = str(player_manager.local_player.entity_id)

	var success: bool = _chat_svc().send_message(
		local_player_id,
		_current_channel,
		text
	)

	_chat_input.clear()
	if success:
		# Enter sends and folds the panel: chat is a tool, not a wall.
		collapse_dock()
	# Rate limited or blocked: stay open so the line can be retried.

## Escape folds the panel from the input; the bar keeps the keyboard.
func _on_chat_input_gui_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		accept_event()
		collapse_dock()

func _handle_command(text: String) -> void:
	var parts := text.substr(1).split(" ")
	var cmd: String = parts[0].to_lower()
	var args: String = " ".join(parts.slice(1)) if parts.size() > 1 else ""

	match cmd:
		"w", "whisper":
			var target_and_msg := args.split(" ", true, 1)
			if target_and_msg.size() >= 2:
				# /w PlayerName message
				var target_name: String = target_and_msg[0]
				var msg: String = target_and_msg[1]
				_chat_svc().send_whisper("", target_name, msg)
			else:
				add_system_message("Usage: /w PlayerName message")
		"r", "reply":
			# Reply to last whisper
			_chat_svc().send_whisper_to_last("", args)
		"party":
			add_system_message("Party commands: /invite, /leave, /kick")
		"guild":
			add_system_message("Guild commands: /g message")
		"me":
			# Emote
			if not args.is_empty():
				var local_id := str(_pmgr().get_local_player_id()) if _pmgr() else ""
				_chat_svc().send_emote(local_id, args)
		_:
			# Slash passthrough: every command the local star-match did
			# not claim reaches the service's own command router (/ignore,
			# /unignore, /muted, /report, /bug, the admin set). Direct
			# router call (not send_message): the send pipeline returns
			# true for unknown commands, which would silence the
			# unknown-command feedback.
			var svc := _chat_svc()
			if svc == null:
				add_system_message("Unknown command: %s" % cmd)
				return
			var local_id := _local_player_id_safe()
			var handled: bool = svc._handle_command(local_id, _current_channel, text.substr(1), "")
			if not handled:
				add_system_message("Unknown command: %s" % cmd)

func _on_chat_message(sender_id: String, channel: int, message: String, targets: Array) -> void:
	add_message(sender_id, channel, message)

func add_message(sender_id: String, channel: int, message: String, viewer_id: String = "") -> void:
	# The ignore-book display law: a blocked sender's lines never
	# reach the history (by id or best-known name; System lines are
	# exempted inside the service). Both chat surfaces -- THIS
	# panel and MenuManager's chat feed -- route through add_message,
	# so one check covers both. viewer_id: an explicit perspective
	# (receipts, embeds); empty falls back to the local player.
	var svc := _chat_svc()
	if svc == null:
		return
	var local_id := _local_player_id_safe()
	if local_id == "":
		local_id = viewer_id
	if local_id != "" and svc.is_ignored_sender(local_id, sender_id):
		return
	# The channel-mute law: a viewer-hidden channel's incoming lines
	# never reach this chat's history (receive-side only -- your own
	# sends ride the normal pipeline). Same one-filter-covers-both
	# routing as the ignore law above.
	if local_id != "" and svc.is_channel_muted(local_id, channel):
		return
	var sender_name := _get_sender_name(sender_id)
	var formatted: String = _chat_svc().format_message(sender_id, channel, message, sender_name)
	_chat_history.append_text(formatted + "\n")
	_message_count += 1
	_update_dock_preview(sender_name, message)

	# Trim old messages
	if _message_count > _max_messages:
		_trim_history()

## Local player id without hard-crashing when the manager is absent
## (script probes): local_player's entity-id first, the manager
## lookup id second, "" when neither exists.
func _local_player_id_safe() -> String:
	var tree := Engine.get_main_loop() as SceneTree
	var mgr: Node = tree.root.get_node_or_null(NodePath("PlayerManager")) if tree and tree.root else null
	if mgr != null and mgr.get("local_player") != null:
		var lp: Variant = mgr.get("local_player")
		if is_instance_valid(lp) and lp.get("entity_id") != null:
			return str(lp.get("entity_id"))
	if mgr != null and mgr.has_method("get_local_player_id"):
		return str(mgr.call("get_local_player_id"))
	return ""

func add_system_message(message: String) -> void:
	var formatted := "[color=%s][System]:[/color] %s" % [UIStyles.COLORS.warning.to_html(), _esc(message)]
	_chat_history.append_text(formatted + "\n")
	_message_count += 1
	_update_dock_preview("System", message)

func _get_sender_name(sender_id: String) -> String:
	var name: String = sender_id
	if _entity_svc():
		var entity = _entity_svc().get_entity(sender_id)
		# Duck-typed membership: get_entity may return a live body (Node) as
		# well as a Dictionary; Node has no has(), so `"k" in x` is the guard
		# that works for both.
		if entity and "character_data" in entity:
			var char_data = entity.character_data
			if char_data and "player_name" in char_data:
				name = char_data.player_name
	return name

func _trim_history() -> void:
	# Keep the newest half. append_text() never updates RichTextLabel.text
	# (it stays ""), so the old split-and-rebuild of `.text` trimmed nothing
	# and the history grew without bound (~16 KB per line). Drop whole
	# paragraphs off the top instead; the last paragraph is the empty one
	# after the newest line's "\n". no_invalidate keeps the kept lines'
	# shaped caches -- they only shift up.
	var keep: int = _max_messages / 2
	while _chat_history.get_paragraph_count() > keep + 1:
		_chat_history.remove_paragraph(0, true)
	_message_count = _chat_history.get_paragraph_count() - 1

func _add_player_info_row(vbox: VBoxContainer) -> void:
	# Player info header
	var player_header := HBoxContainer.new()
	player_header.custom_minimum_size.y = 24
	_add_player_info_header(player_header)
	vbox.add_child(player_header)

func _add_player_info_header(header: HBoxContainer) -> void:
	# Player name
	var name_label := Label.new()
	name_label.text = "[Player]"
	name_label.add_theme_color_override("font_color", UIStyles.COLORS.text_primary)
	name_label.add_theme_font_size_override("font_size", UIStyles.font_rung("small"))
	header.add_child(name_label)

	# Separator
	var sep := Label.new()
	sep.text = " | "
	sep.add_theme_color_override("font_color", UIStyles.COLORS.text_secondary)
	header.add_child(sep)

	# Channel indicator
	var channel_label := Label.new()
	channel_label.text = "Say"
	channel_label.name = "ChannelLabel"
	channel_label.add_theme_color_override("font_color", UIStyles.COLORS.info)
	channel_label.add_theme_font_size_override("font_size", UIStyles.font_rung("small"))
	header.add_child(channel_label)

	_player_info_label = channel_label

	# Spacer
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)

	# Ignore-book button: a real panel behind the funnel -- /ignore
	# and this button write the same persisted list.
	var ignore_btn := Button.new()
	ignore_btn.text = "[Ignore]"
	ignore_btn.add_theme_font_size_override("font_size", UIStyles.font_rung("caption"))
	ignore_btn.focus_mode = Control.FOCUS_ALL
	ignore_btn.pressed.connect(_open_ignore_book)
	header.add_child(ignore_btn)

	# Channel-settings button: the mute knob for incoming lines.
	var channels_btn := Button.new()
	channels_btn.text = "[Channels]"
	channels_btn.add_theme_font_size_override("font_size", UIStyles.font_rung("caption"))
	channels_btn.focus_mode = Control.FOCUS_ALL
	channels_btn.pressed.connect(_open_channel_settings)
	header.add_child(channels_btn)

	# Admin button (if GM/admin)
	if _is_admin():
		var admin_btn := Button.new()
		admin_btn.text = "[Admin]"
		admin_btn.add_theme_color_override("font_color", UIStyles.COLORS.accent_gold)
		admin_btn.add_theme_font_size_override("font_size", UIStyles.font_rung("caption"))
		admin_btn.focus_mode = Control.FOCUS_ALL
		admin_btn.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
		admin_btn.pressed.connect(_toggle_admin_shell)
		header.add_child(admin_btn)

## Ignore-book funnel: rides MenuManager's static instance like the
## world-map interaction registration does.
func _open_ignore_book() -> void:
	var mm_script: GDScript = load("res://ui/components/menu_manager.gd")
	if mm_script == null:
		return
	# The world-map registration pattern: MenuManager holds its own
	# static var instance.
	var mm = mm_script.instance
	if mm != null and is_instance_valid(mm) and mm.has_method("open_menu"):
		mm.call("open_menu", "ignore")

## Channel-settings funnel: same MenuManager static-instance law as
## the ignore book; both buttons open panels that write the service
## they read.
func _open_channel_settings() -> void:
	var mm_script: GDScript = load("res://ui/components/menu_manager.gd")
	if mm_script == null:
		return
	var mm = mm_script.instance
	if mm != null and is_instance_valid(mm) and mm.has_method("open_menu"):
		mm.call("open_menu", "channels")

func _is_admin() -> bool:
	var local_id := str(_pmgr().get_local_player_id()) if _pmgr() else ""
	if local_id.is_empty():
		return false
	if _perm_mgr():
		return _perm_mgr().is_admin(local_id) or _perm_mgr().is_gm(local_id)
	return false

func _toggle_admin_shell() -> void:
	if has_node("AdminPanel"):
		var panel: Control = get_node("AdminPanel")
		panel.visible = not panel.visible
	else:
		_create_admin_shell()

func _create_admin_shell() -> void:
	var panel := PanelContainer.new()
	panel.name = "AdminPanel"
	panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	panel.offset_left = -320
	panel.offset_top = 0
	panel.offset_right = -10
	panel.offset_bottom = 200
	panel.focus_mode = Control.FOCUS_ALL

	var style := UIStyles.create_panel_style(UIStyles.COLORS.background_dark,
		UIStyles.COLORS.accent_gold,
		2,
		"sm",
		"sm")
	panel.add_theme_stylebox_override("panel", style)
	panel.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	add_child(panel)

	var vbox := VBoxContainer.new()
	panel.add_child(vbox)

	# Title
	var title := Label.new()
	title.text = "ADMIN SHELL"
	title.add_theme_color_override("font_color", UIStyles.COLORS.accent_gold)
	title.add_theme_font_size_override("font_size", UIStyles.font_rung("small"))
	vbox.add_child(title)

	# Admin input
	var admin_input := LineEdit.new()
	admin_input.name = "AdminInput"
	admin_input.placeholder_text = "> admin command..."
	admin_input.focus_mode = Control.FOCUS_ALL
	admin_input.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	admin_input.text_submitted.connect(_on_admin_command)
	vbox.add_child(admin_input)

	# Admin output
	var admin_output := RichTextLabel.new()
	admin_output.name = "AdminOutput"
	admin_output.custom_minimum_size.y = 120
	admin_output.bbcode_enabled = true
	admin_output.add_theme_color_override("default_color", UIStyles.COLORS.text_primary)
	admin_output.focus_mode = Control.FOCUS_ALL
	admin_output.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	vbox.add_child(admin_output)

	# Welcome message
	var welcome := "[color=%s]Admin shell loaded. Type 'help' for commands.[/color]" % UIStyles.COLORS.warning.to_html()
	admin_output.append_text(welcome)

func _on_admin_command(text: String) -> void:
	var admin_input: LineEdit = get_node_or_null("AdminPanel/AdminInput")
	var admin_output: RichTextLabel = get_node_or_null("AdminPanel/AdminOutput")
	if not admin_input or not admin_output:
		return

	admin_input.clear()

	# Parse command
	var parts := text.split(" ")
	var cmd: String = parts[0].to_lower()
	var args := " ".join(parts.slice(1)) if parts.size() > 1 else ""

	var result := ""
	match cmd:
		"help":
			result = "[color=%s]Commands:[/color]\n" % UIStyles.COLORS.info.to_html()
			result += "  /announce <msg> - Server announcement\n"
			result += "  /kick <player> [reason] - Kick player\n"
			result += "  /ban <player> [reason] - Ban player\n"
			result += "  /mute <player> [duration] - Mute player\n"
			result += "  /teleport <x> <y> <z> - Teleport\n"
			result += "  /spawn <entity> [count] - Spawn entity\n"
			result += "  /heal <player> - Heal player\n"
			result += "  /stats <player> - View player stats\n"
			result += "  /online - List online players\n"
			result += "  /clear - Clear this output"
		"announce":
			if args.is_empty():
				result = "[color=%s]Usage: /announce <message>[/color]" % UIStyles.COLORS.error.to_html()
			else:
				_notify_svc().broadcast_alert(args, [_notify_svc().AlertScope.server_wide()], _notify_svc().NotificationType.ALERT)
				result = "[color=%s]Announcement sent:[/color] %s" % [UIStyles.COLORS.success.to_html(), _esc(args)]
		"kick":
			if args.is_empty():
				result = "[color=%s]Usage: /kick <player> [reason][/color]" % UIStyles.COLORS.error.to_html()
			else:
				var target: String = args.split(" ")[0]
				var reason: String = " ".join(args.split(" ").slice(1)) if args.split(" ").size() > 1 else "No reason"
				var _adm := _admin_cmds()
				if _adm: _adm.kick_player(target, reason)
				result = "[color=%s]Kicked:[/color] %s (reason: %s)" % [UIStyles.COLORS.warning.to_html(), _esc(target), _esc(reason)]
		"ban":
			if args.is_empty():
				result = "[color=%s]Usage: /ban <player> [reason][/color]" % UIStyles.COLORS.error.to_html()
			else:
				var target: String = args.split(" ")[0]
				var reason: String = " ".join(args.split(" ").slice(1)) if args.split(" ").size() > 1 else "Banned by admin"
				var _adm := _admin_cmds()
				if _adm: _adm.ban_player(target, reason)
				result = "[color=%s]Banned:[/color] %s" % [UIStyles.COLORS.error.to_html(), _esc(target)]
		"mute":
			if args.is_empty():
				result = "[color=%s]Usage: /mute <player> [duration][/color]" % UIStyles.COLORS.error.to_html()
			else:
				var target: String = args.split(" ")[0]
				var duration: String = args.split(" ")[1] if args.split(" ").size() > 1 else "60"
				_security_svc().restrict_player(target, "chat", int(duration))
				result = "[color=%s]Muted:[/color] %s for %s seconds" % [UIStyles.COLORS.warning.to_html(), _esc(target), _esc(duration)]
		"teleport", "tp":
			var coords: PackedStringArray = args.split(" ")
			if coords.size() >= 3:
				var pos := Vector3(float(coords[0]), float(coords[1]), float(coords[2]))
				if _pmgr():
					var local_player = _pmgr().local_player
					if local_player:
						local_player.global_position = pos
					result = "[color=%s]Teleported:[/color] to %s" % [UIStyles.COLORS.success.to_html(), _esc(str(pos))]
				else:
					result = "[color=%s]Usage: /tp <x> <y> <z>[/color]" % UIStyles.COLORS.error.to_html()
		"spawn":
			if args.is_empty():
				result = "[color=%s]Usage: /spawn <entity_type> [count][/color]" % UIStyles.COLORS.error.to_html()
			else:
				result = "[color=%s]Spawn:[/color] %s (use admin console for full spawn)" % [UIStyles.COLORS.info.to_html(), _esc(args)]
		"heal":
			if _pmgr():
				var local_player = _pmgr().local_player
				if local_player and local_player.has("health_component"):
					local_player.health_component.current_health = local_player.health_component.max_health
					result = "[color=%s]Healed:[/color] You are now at full health" % UIStyles.COLORS.success.to_html()
		"stats":
			if args.is_empty():
				result = "[color=%s]Usage: /stats <player_name>[/color]" % UIStyles.COLORS.error.to_html()
			else:
				result = "[color=%s]Stats:[/color] Use character panel for detailed stats" % UIStyles.COLORS.info.to_html()
		"online":
			result = "[color=%s]Online:[/color] %d players" % [UIStyles.COLORS.info.to_html(), _entity_svc().get_player_count() if _entity_svc() else 0]
		"clear":
			admin_output.clear()
			return
		_:
			result = "[color=%s]Unknown command:[/color] %s (type 'help')" % [UIStyles.COLORS.error.to_html(), _esc(cmd)]

	admin_output.append_text("\n> " + _esc(text))
	admin_output.append_text("\n" + result)

func focus_input() -> void:
	# Enter from anywhere in the HUD opens the panel; a collapsed dock
	# must never swallow the keystroke.
	expand_dock()
	_chat_input.grab_focus()

func clear_chat() -> void:
	_chat_history.clear()
	_message_count = 0
