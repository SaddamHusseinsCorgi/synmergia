## BlacksmithUI - Equipment repair interface
## Opened when player interacts with an NPC that has a blacksmith offering.
## Shows repairable equipment, costs, and executes repairs via BlacksmithService.
extends "res://ui/components/ui_panel.gd"

class_name BlacksmithUI

const UIPanel = preload("res://ui/components/ui_panel.gd")
const InventoryComponent = preload("res://core/components/inventory_component.gd")

var _inventory: InventoryComponent = null
var _offers_discount: bool = true
var _cost_modifier: float = 1.0

var _npc_position: Vector3 = Vector3.ZERO
var _proximity_enabled: bool = false

## Context passed by the player body at interaction time. Assigns the
## repair list's inventory source and the NPC's pricing. Previously
## player_controller called open_with_context(), a method this class
## never had, so the context silently never applied and _inventory
## stayed null (repair list always empty).
func open_with_context(player_id: String, inventory: InventoryComponent,
		cost_modifier: float = 1.0, offers_discount: bool = true) -> void:
	_inventory = inventory
	_cost_modifier = cost_modifier
	_offers_discount = offers_discount
	open(player_id)
	_refresh_items()

## MenuManager hotkey path: no NPC context, just the player's bag so
## the repair list has a data source.
func set_inventory(inventory: InventoryComponent) -> void:
	_inventory = inventory
	_refresh_items()

var _item_list: VBoxContainer
var _total_label: Label
var _gold_label: Label
var _repair_btn: Button
var _close_btn: Button

func _setup_panel() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.custom_minimum_size = Vector2(420, 520)
	panel.add_theme_stylebox_override("panel", UIStyles.create_panel_style(UIStyles.COLORS.background_dark,
		UIStyles.COLORS.border,
		2,
		"lg",
		"lg"))
	panel.name = "Panel"
	add_child(panel)

	var main := VBoxContainer.new()
	main.name = "Main"
	panel.add_child(main)


func _ready() -> void:
	super._ready()
	_setup_accessibility()


## ============================================================================
## ACCESSIBILITY
## ============================================================================

func _setup_accessibility() -> void:
	pass

func update_accessibility_settings(high_contrast: bool, text_scale: float, reduce_motion: bool) -> void:
	# Update focus styles for buttons and item list
	for btn in [_repair_btn, _close_btn]:
		if btn and is_instance_valid(btn):
			btn.add_theme_stylebox_override("focus", UIStyles.create_focus_style())

	# Update item list focus styles
	if _item_list:
		for child in _item_list.get_children():
			if child is PanelContainer:
				child.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
				var style: StyleBoxFlat = child.get_theme_stylebox("panel")
				if style:
					if high_contrast:
						style.bg_color = UIStyles.HIGH_CONTRAST_COLORS.background
						style.border_color = UIStyles.HIGH_CONTRAST_COLORS.border
					else:
						style.bg_color = UIStyles.COLORS.background_dark
						style.border_color = UIStyles.COLORS.border

			# Update text sizes
			var scale = UIStyles.get_text_scale()
			for label_name in ["ItemName", "Durability", "Cost"]:
				var label: Label = child.get_node_or_null(label_name)
				if label:
					var current_size := label.get_theme_font_size("font_size")
					if current_size > 0:
						label.add_theme_font_size_override("font_size", int(current_size * scale))


func _setup_header() -> void:
	var panel := get_panel()
	if not panel:
		return
	var main := panel.get_node_or_null("Main") as VBoxContainer
	if not main:
		return
	# Play-day pass 2: the screenshot showed "BlacksmithUi" as the panel
	# label -- UIPanel's title fallback echoes the NODE NAME when no
	# explicit _panel_title is set. Set it before the row is built.
	set_panel_title("The Smithy")
	var header := create_header_row("The Smithy")
	main.add_child(header)
	main.move_child(header, 0)

func _setup_content() -> void:
	var panel := get_panel()
	if not panel:
		return
	var main: VBoxContainer = panel.get_node_or_null("Main") as VBoxContainer
	if not main:
		return

	var gold_row := HBoxContainer.new()
	gold_row.custom_minimum_size.y = 32
	main.add_child(gold_row)

	var gold_title := Label.new()
	gold_title.text = "Your Gold: "
	gold_title.add_theme_color_override("font_color", UIStyles.COLORS.text_secondary)
	gold_row.add_child(gold_title)

	_gold_label = Label.new()
	_gold_label.text = "0"
	_gold_label.add_theme_color_override("font_color", UIStyles.COLORS.accent_gold)
	gold_row.add_child(_gold_label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gold_row.add_child(spacer)

	var discount_badge := Label.new()
	discount_badge.text = "10% OFF!" if _offers_discount else ""
	discount_badge.add_theme_color_override("font_color", UIStyles.COLORS.success)
	gold_row.add_child(discount_badge)

	var scroll := preload("res://ui/components/drag_scroll.gd").new()
	scroll.custom_minimum_size.y = 340
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	main.add_child(scroll)

	_item_list = VBoxContainer.new()
	_item_list.custom_minimum_size.y = 300
	scroll.add_child(_item_list)

	var summary_row := HBoxContainer.new()
	summary_row.custom_minimum_size.y = 36
	main.add_child(summary_row)

	var summary_title := Label.new()
	summary_title.text = "Total: "
	summary_title.add_theme_color_override("font_color", UIStyles.COLORS.text_secondary)
	summary_row.add_child(summary_title)

	_total_label = Label.new()
	_total_label.text = "0"
	_total_label.add_theme_color_override("font_color", UIStyles.COLORS.accent_gold)
	summary_row.add_child(_total_label)

	var btn_row := HBoxContainer.new()
	btn_row.custom_minimum_size.y = 44
	main.add_child(btn_row)

	_repair_btn = Button.new()
	_repair_btn.text = "Repair All"
	_repair_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_repair_btn.pressed.connect(_on_repair_all_pressed)
	btn_row.add_child(_repair_btn)

	_close_btn = Button.new()
	_close_btn.text = "Close"
	_close_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_close_btn.pressed.connect(close)
	btn_row.add_child(_close_btn)

func _process(_delta: float) -> void:
	if not _proximity_enabled or _npc_position == Vector3.ZERO:
		return
	if not visible:
		# Shut by any route (Close, X, walk-away, MenuManager hiding it):
		# the arm belonged to that visit. Left armed, a walk-away re-closed
		# the shut panel every frame and the next open elsewhere (the home
		# station) was shut on its first frame.
		_proximity_enabled = false
		return
	var player := _get_local_player()
	if player == null:
		return
	# Use canonical distance check with configurable threshold (it closes
	# the panel itself)
	if not check_interact_distance(player.global_position, _npc_position):
		var ns = get_node_or_null("/root/NotificationService")
		if ns:
			var NotifKind = load("res://core/notifications/notification_kind.gd").NotifKind
			ns.notify(NotifKind.CUSTOM, "Moved too far from the blacksmith.",
				"BlacksmithUI", "bs_out_of_range", {}, _player_id)



func _on_open() -> void:
	_refresh_items()

	var bs = get_node_or_null("/root/BlacksmithService")
	if not bs:
		return
	if bs.has_signal("repair_completed"):
		if not bs.repair_completed.is_connected(_on_repair_completed):
			bs.repair_completed.connect(_on_repair_completed)
	if bs.has_signal("repair_failed"):
		if not bs.repair_failed.is_connected(_on_repair_failed):
			bs.repair_failed.connect(_on_repair_failed)
	var inv = get_node_or_null("/root/InventoryService")
	if inv:
		# InventoryService has no inventory_updated signal (that is on the
		# per-player InventoryComponent); subscribe to the component's
		# item signals instead so the list refreshes on changes.
		var comp = inv.get_inventory(_player_id) if inv.has_method("get_inventory") else null
		if comp:
			if not comp.item_added.is_connected(_on_inventory_changed):
				comp.item_added.connect(_on_inventory_changed)
			if not comp.item_removed.is_connected(_on_inventory_changed):
				comp.item_removed.connect(_on_inventory_changed)
			if not comp.gold_changed.is_connected(_on_inventory_changed):
				comp.gold_changed.connect(_on_inventory_changed)


func set_npc_proximity(pos: Vector3) -> void:
	_npc_position = pos
	_proximity_enabled = true


func open_for_player(player_id: String) -> void:
	open(player_id)
	_refresh_items()

func toggle_for_player(player_id: String) -> void:
	toggle(player_id)

func _on_repair_all_pressed() -> void:
	if not _player_id or _inventory == null:
		return
	var bs = get_node_or_null("/root/BlacksmithService")
	if not bs:
		return
	if int(_repair_preview().get("item_count", 0)) == 0:
		show_notification("No items need repair", false)
		return
	# The service checks the purse, charges, repairs, and answers through
	# repair_completed / repair_failed (refresh / toast below).
	bs.repair_all_equipped(_player_id, _inventory, _offers_discount)


## The ONE repair law is BlacksmithService's: it prices and repairs the
## EQUIPPED gear (what combat wears down). The panel used to carry a private
## copy that read a `durability` field Item does not have (it is
## current_durability), scanned the bag instead of the equipment, totalled a
## different formula from the one the service charges, and repaired through
## PlayerManager.has_player()/BlacksmithService.repair_all(), which do not
## exist -- so a worn blade never listed and Repair All could not run.
func _repair_preview() -> Dictionary:
	var bs = get_node_or_null("/root/BlacksmithService")
	if bs == null or _inventory == null:
		return {}
	return bs.get_repair_preview(_inventory, _offers_discount)


func _refresh_items() -> void:
	if not _item_list:
		return
	for child in _item_list.get_children():
		child.queue_free()
	if _gold_label and _inventory != null:
		_gold_label.text = str(_inventory.get_gold())
	var preview := _repair_preview()
	var items: Array = preview.get("items", [])
	if items.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = "All items are fully repaired"
		empty_lbl.add_theme_color_override("font_color", UIStyles.COLORS.text_secondary)
		_item_list.add_child(empty_lbl)
		_total_label.text = "0"
		return
	for entry in items:
		var row := HBoxContainer.new()
		row.custom_minimum_size.y = 32
		_item_list.add_child(row)
		var name_lbl := Label.new()
		name_lbl.text = String(entry.get("item_name", "Unknown"))
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_lbl)
		var dur_label := Label.new()
		dur_label.text = "%d/%d" % [int(entry.get("current_durability", 0)), int(entry.get("max_durability", 0))]
		dur_label.add_theme_color_override("font_color", UIStyles.COLORS.text_secondary)
		row.add_child(dur_label)
		var cost_label := Label.new()
		cost_label.text = "%d g" % int(entry.get("cost", 0))
		cost_label.add_theme_color_override("font_color", UIStyles.COLORS.accent_gold)
		row.add_child(cost_label)
	_total_label.text = "%d g" % int(preview.get("total_cost", 0))

func _on_repair_completed(_p: String, _i: int, _c: int) -> void:
	_refresh_items()
	show_notification("Items repaired", true)

func _on_repair_failed(_p: String, _r: String) -> void:
	show_notification(_r, false)

## Bound to the component's item_added/item_removed (item, slot) and
## gold_changed (amount). The args are not needed, but a handler that
## takes none is never called by a signal that passes some: the list and
## the purse went stale and every inventory change raised an error.
func _on_inventory_changed(_a = null, _b = null) -> void:
	_refresh_items()
