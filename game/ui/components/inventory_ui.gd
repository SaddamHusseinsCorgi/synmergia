## InventoryUI - Player inventory panel
## Migrated onto UIPanel base class.
extends "res://ui/components/ui_panel.gd"
class_name InventoryUI

const GameTier = preload("res://core/schemas/game_tier.gd")
const SlotDrag = preload("res://ui/components/slot_drag.gd")
const InventoryComponent = preload("res://core/components/inventory_component.gd")
const Item = preload("res://core/schemas/item.gd")
const IconResolver = preload("res://core/utils/icon_resolver.gd")


const COLS: int = 5
const ROWS: int = 6
const SLOT_SIZE: int = 50

var _grid: GridContainer
var _slots: Array = []
var _selected_slot: int = -1
var _slot_drag: Dictionary = {}
var _drag_handlers_cache: Dictionary = {}
var _dragging: bool = false
var _drag_source_index: int = -1
var _drag_preview: Control = null
var _info_label: Label
var _gold_label: Label
var _ledger_label: Label

signal item_selected(slot_index: int, item_id: String)
signal item_used(slot_index: int, item_id: String)
signal item_dropped(slot_index: int, item_id: String)

var _inv_bind_done := false

func _ready() -> void:
	super._ready()
	_setup_accessibility()

func _setup_accessibility() -> void:
	focus_mode = Control.FOCUS_ALL
	# Apply default accessibility settings via the settings updater.
	update_accessibility_settings(false, 1.0, false)
func update_accessibility_settings(high_contrast: bool, text_scale: float, reduce_motion: bool) -> void:
	# Update focus styles for grid slots
	if _grid:
		for child in _grid.get_children():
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
				for label_name in ["ItemName", "StackCount", "Equipped"]:
					var label: Label = child.get_node_or_null(label_name)
					if label:
						var current_size := label.get_theme_font_size("font_size")
						if current_size > 0:
							label.add_theme_font_size_override("font_size", int(current_size * scale))

## Runtime autoload lookup (script-mode-safe; the bare identifier
## fails compile when autoloads are absent).
func _inv_svc() -> Node:
	var ml := Engine.get_main_loop()
	if ml == null or not (ml is SceneTree):
		return null
	var tree := ml as SceneTree
	return tree.root.get_node_or_null(NodePath("InventoryService")) if tree.root else null

func _bind_service_signals() -> void:
	var svc := _inv_svc()
	if _inv_bind_done or svc == null or not is_instance_valid(svc):
		return
	_inv_bind_done = true
	svc.item_transferred.connect(_on_inventory_changed)
	svc.gold_transferred.connect(_on_inventory_changed)

func _on_inventory_changed(_from_id: String = "", _to_id: String = "", _item = null, _qty: int = 0, _amount: int = 0) -> void:
	# Connected to item_transferred(from, to, item, qty) and
	# gold_transferred(from, to, amount); extra default args let one
	# handler accept both signals.
	_refresh_inventory()

func _setup_panel() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	panel.offset_left = -470
	panel.custom_minimum_size = Vector2(440, 520)
	panel.add_theme_stylebox_override("panel", UIStyles.create_panel_style())
	panel.name = "Panel"
	add_child(panel)

	var main := VBoxContainer.new()
	main.name = "Main"
	panel.add_child(main)

	_grid = GridContainer.new()
	_grid.name = "Grid"
	_grid.columns = COLS
	_grid.custom_minimum_size.y = SLOT_SIZE * ROWS
	_grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	main.add_child(_grid)

	for i in range(COLS * ROWS):
		var slot := _create_slot(i)
		_grid.add_child(slot)
		_slots.append(slot)

	var info_panel := HBoxContainer.new()
	info_panel.custom_minimum_size.y = 60
	main.add_child(info_panel)

	_info_label = Label.new()
	_info_label.name = "ItemInfo"
	_info_label.text = "Select an item"
	_info_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info_panel.add_child(_info_label)

	var btn_row := HBoxContainer.new()
	main.add_child(btn_row)

	var use_btn := Button.new()
	use_btn.text = "Use"
	use_btn.focus_mode = Control.FOCUS_ALL
	use_btn.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	use_btn.pressed.connect(_on_use_item)
	btn_row.add_child(use_btn)

	var equip_btn := Button.new()
	equip_btn.text = "Equip"
	equip_btn.focus_mode = Control.FOCUS_ALL
	equip_btn.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	equip_btn.pressed.connect(_on_equip_item)
	btn_row.add_child(equip_btn)

	var drop_btn := Button.new()
	drop_btn.text = "Drop"
	drop_btn.theme_type_variation = "DangerButton"
	drop_btn.focus_mode = Control.FOCUS_ALL
	drop_btn.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	drop_btn.pressed.connect(_on_drop_item)
	btn_row.add_child(drop_btn)

func _setup_header() -> void:
	var panel := get_panel()
	if not panel:
		return
	var main := panel.get_node_or_null("Main") as VBoxContainer
	if not main:
		return

	var header := create_header_row("Inventory")
	main.add_child(header)
	main.move_child(header, 0)

	_gold_label = Label.new()
	_gold_label.text = "Gold: 0"
	_gold_label.name = "GoldLabel"
	_gold_label.add_theme_color_override("font_color", UIStyles.COLORS.accent_gold)
	header.add_child(_gold_label)

	# The ledger strip: every non-gold currency the purse holds, live
	# (scrip, favor, sigils). Gold keeps its own label above.
	_ledger_label = Label.new()
	_ledger_label.text = ""
	_ledger_label.name = "LedgerLabel"
	_ledger_label.add_theme_color_override("font_color", UIStyles.COLORS.text_secondary)
	header.add_child(_ledger_label)

	# The purse reads left of the close X the shared row already added.
	header.move_child(header.get_node("CloseButton"), -1)

func _on_open() -> void:
	_bind_service_signals()
	_refresh_inventory()

func _on_close() -> void:
	_selected_slot = -1

func refresh_inventory() -> void:
	_refresh_inventory()

## Grid cell i IS bag slot i: use, equip, drop, the inspector, selection and
## the drag all pass the cell index straight to the component. Packing the
## items into the first cells broke that law once the bag had a gap (cell 1
## showed slot 2's item but Use drank slot 1), and reading only
## get_inventory_count() slots -- an item count -- hid the trailing items.
func _refresh_inventory() -> void:
	var comp: InventoryComponent = _get_inventory_component()
	var slot_count: int = comp.get_total_slots() if comp else 0
	_ensure_grid_slots(slot_count)

	# Live gold: an open bag follows the wallet. Before this bind the
	# Gold label only refreshed on slots/gold_transferred, so vendor
	# spends and loot pays left an open panel saying "Gold: 0".
	if comp and not comp.gold_changed.is_connected(_on_gold_changed):
		comp.gold_changed.connect(_on_gold_changed)

	for slot in _slots:
		_clear_slot(slot)

	for i in range(mini(slot_count, _slots.size())):
		var item: Item = comp.get_item(i)
		if item != null:
			_set_slot_item(i, item)

	if comp and comp.has_signal("currency_changed") \
			and not comp.currency_changed.is_connected(_on_ledger_changed):
		comp.currency_changed.connect(_on_ledger_changed)

	if _gold_label:
		var gold: int = 0
		if comp:
			gold = comp.get_gold()
		_gold_label.text = "Gold: %d" % gold
	_refresh_ledger_line()

## A bag larger than the default grid grows the grid, so no slot is hidden.
func _ensure_grid_slots(count: int) -> void:
	if _grid == null:
		return
	while _slots.size() < count:
		var slot := _create_slot(_slots.size())
		_grid.add_child(slot)
		_slots.append(slot)

## True when index names a real slot of the bag (gaps included).
func _is_bag_slot(comp: InventoryComponent, index: int) -> bool:
	return comp != null and index >= 0 and index < comp.get_total_slots()

func _on_gold_changed(_amount: int) -> void:
	var comp: InventoryComponent = _get_inventory_component()
	if _gold_label:
		_gold_label.text = "Gold: %d" % int(comp.get_gold() if comp else 0)

func _on_ledger_changed(_currency_id: String, _delta: int) -> void:
	_refresh_ledger_line()

## The ledger strip reads the ONE purse's held ids through the live
## component; only currencies actually held render.
func _refresh_ledger_line() -> void:
	if _ledger_label == null:
		return
	var comp: InventoryComponent = _get_inventory_component()
	if comp == null or not comp.has_method("get_currency_ids"):
		_ledger_label.text = ""
		return
	var parts: Array[String] = []
	var ds := get_node_or_null("/root/DataService")
	for cid: String in comp.call("get_currency_ids"):
		var amount := int(comp.call("get_currency_amount", cid))
		var label := cid
		if ds != null and ds.has_method("get_currency"):
			var cd = ds.get_currency(cid)
			if cd != null and "display_name" in cd and str(cd.display_name) != "":
				label = str(cd.display_name)
		parts.append("%s %d" % [label, amount])
	_ledger_label.text = " - ".join(parts)

func _get_inventory_component() -> InventoryComponent:
	var svc := _inv_svc()
	if svc == null or _player_id == "":
		return null
	return svc.get_inventory(_player_id)

func _create_slot(index: int) -> PanelContainer:
	var slot := PanelContainer.new()
	slot.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	slot.focus_mode = Control.FOCUS_ALL
	slot.add_theme_stylebox_override("focus", UIStyles.create_focus_style())
	slot.add_theme_stylebox_override("panel", UIStyles.create_panel_style(UIStyles.COLORS.background_dark,
		UIStyles.COLORS.border,
		1,
		"sm",
		"xs"))

	var icon := TextureRect.new()
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.set_anchors_preset(Control.PRESET_FULL_RECT)
	icon.name = "Icon"
	slot.add_child(icon)

	var count := Label.new()
	count.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	count.offset_left = -25
	count.offset_right = -5
	count.offset_top = -20
	count.offset_bottom = -5
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	count.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	count.add_theme_font_size_override("font_size", UIStyles.font_rung("small"))
	count.add_theme_color_override("font_color", UIStyles.COLORS.text_primary)
	count.name = "Count"
	count.visible = false
	slot.add_child(count)

	slot.gui_input.connect(func(e: InputEvent) -> void: _on_slot_input(index, e))
	return slot

func _clear_slot(slot: PanelContainer) -> void:
	var icon: TextureRect = slot.get_node_or_null("Icon")
	if icon:
		icon.texture = null
	var count: Label = slot.get_node_or_null("Count")
	if count:
		count.visible = false
	# An empty slot has nothing to inspect: drop the provider, or the previous
	# item's tooltip would still answer the gesture.
	slot.remove_meta(TooltipManager.META_PROVIDER)
	slot.tooltip_text = ""

func _set_slot_item(index: int, item: Item) -> void:
	if index >= _slots.size() or item == null:
		return

	var slot: PanelContainer = _slots[index]

	var icon: TextureRect = slot.get_node_or_null("Icon")
	if icon:
		icon.texture = _get_item_icon(item)

	var stack_size: int = item.current_stack if item.current_stack > 0 else item.stack_size
	var count: Label = slot.get_node_or_null("Count")
	if count and stack_size > 1:
		count.text = str(stack_size)
		count.visible = true

	# Inspect: hover on a pointer, long-press on a finger -- one attach, both
	# modes (TooltipManager.attach). The native tooltip_text string it replaces
	# was hover-only, so on touch an item's stats were unreachable.
	TooltipManager.attach(slot,
			func() -> Dictionary: return item.tooltip_data(),
			"item",
			{"label": "Use", "callable": func() -> void: _use_item(index)})

func _rarity_name(rarity: int) -> String:
	return GameTier.name_of(rarity)

func _get_rarity_color(rarity: int) -> Color:
	return GameTier.color_of(rarity)

func _get_item_icon(item: Item) -> Texture2D:
	return IconResolver.get_item_icon(item)

func _on_slot_input(slot_index: int, event: InputEvent) -> void:
	# Selection is the PRESS, and the drag law needs that same press to learn
	# where a drag began -- so select first, then let the law consume it.
	if SlotDrag.is_press(event):
		_select_slot(slot_index)
	if SlotDrag.feed(event, slot_index, _slots, _slot_drag, _drag_handlers()):
		return
	if event is InputEventMouseButton and event.pressed \
			and event.button_index == MOUSE_BUTTON_RIGHT:
		# The right-click "use" is ALSO a button in the slot's inspect panel
		# (TooltipManager.attach's action), which is the touch path.
		_use_item(slot_index)


## Rearranging the bag used to be impossible on a phone: the drag was
## mouse-motion only. SlotDrag owns both devices, and the swap is a pure
## slot-to-slot move (InventoryComponent.swap_bag_slots).
func _drag_handlers() -> Dictionary:
	if _drag_handlers_cache.is_empty():
		_drag_handlers_cache = {
			"can_drag": func(local_index: int) -> bool: return _bag_item(local_index) != null,
			"started": func(local_index: int, at: Vector2) -> void: _start_drag(local_index, at),
			"moved": _update_drag_preview,
			"dropped": _on_slot_dropped,
		}
	return _drag_handlers_cache


func _on_slot_dropped(from_index: int, to_index: int) -> void:
	var comp: InventoryComponent = _get_inventory_component()
	_dragging = false
	_clear_drag_preview()
	if comp != null and to_index >= 0 and comp.swap_bag_slots(from_index, to_index):
		_refresh_inventory()
	_drag_source_index = -1


func _bag_item(index: int) -> Item:
	var comp: InventoryComponent = _get_inventory_component()
	if comp == null:
		return null
	return comp.get_item(index)


func _start_drag(index: int, at: Vector2) -> void:
	var slot: Control = _slots[index] if index < _slots.size() else null
	var item := _bag_item(index)
	if item == null or slot == null:
		return
	_dragging = true
	_drag_source_index = index
	_drag_preview = PanelContainer.new()
	_drag_preview.name = "DragPreview"
	_drag_preview.custom_minimum_size = Vector2(SLOT_SIZE, SLOT_SIZE)
	_drag_preview.add_theme_stylebox_override("panel", UIStyles.create_panel_style(
		UIStyles.COLORS.background_dark, UIStyles.COLORS.accent_gold, 2, "md", "xs"))
	var icon := TextureRect.new()
	icon.custom_minimum_size = Vector2(SLOT_SIZE - 12, SLOT_SIZE - 12)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.texture = _get_item_icon(item)
	_drag_preview.add_child(icon)
	get_viewport().gui_add_child(_drag_preview)
	_drag_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_preview.z_index = 1000
	_drag_preview.global_position = at - Vector2(SLOT_SIZE, SLOT_SIZE) * 0.5
	slot.modulate = Color(1, 1, 1, 0.5)


func _update_drag_preview(at: Vector2) -> void:
	if _drag_preview and is_instance_valid(_drag_preview):
		_drag_preview.global_position = at - Vector2(SLOT_SIZE, SLOT_SIZE) * 0.5


func _clear_drag_preview() -> void:
	if _drag_preview and is_instance_valid(_drag_preview):
		_drag_preview.queue_free()
		_drag_preview = null
	if _drag_source_index >= 0 and _drag_source_index < _slots.size():
		var slot: Control = _slots[_drag_source_index]
		if slot:
			slot.modulate = Color(1, 1, 1, 1)

func _select_slot(index: int) -> void:
	if _selected_slot >= 0 and _selected_slot < _slots.size():
		_set_slot_selected(_selected_slot, false)
	_selected_slot = index
	_set_slot_selected(index, true)

	## item_selected was declared beside item_used/item_dropped (both
	## emitted) but selection itself never announced anything. Fire it
	## so slot-selection panels can listen the same way they do for
	## use/drop.
	var comp: InventoryComponent = _get_inventory_component()
	var sel_item: Item = comp.get_item(index) if _is_bag_slot(comp, index) else null
	item_selected.emit(index, sel_item.id if sel_item else "")

	if not _info_label:
		return
	_info_label.text = sel_item.display_name if sel_item else "Empty slot"

func _set_slot_selected(index: int, selected: bool) -> void:
	if index >= _slots.size():
		return
	var slot: PanelContainer = _slots[index]
	var style := slot.get_theme_stylebox("panel")
	if style:
		style.border_color = UIStyles.COLORS.accent_gold if selected else UIStyles.COLORS.border

func _use_item(slot_index: int) -> void:
	var comp: InventoryComponent = _get_inventory_component()
	if not comp:
		return
	if not _is_bag_slot(comp, slot_index):
		return
	var item: Item = comp.get_item(slot_index)
	if item == null:
		return
	var svc := _inv_svc()
	if svc == null:
		return
	# The use door: consumables only, ONE charge, effects applied,
	# cooldown booked. Removing the slot here deleted the whole stack
	# (and any non-consumable) without applying anything.
	var res: Dictionary = svc.use_item(_player_id, slot_index)
	if bool(res.get("ok", false)):
		item_used.emit(slot_index, item.id)
	elif _info_label:
		_info_label.text = "%s: %s" % [item.display_name, str(res.get("reason", "cannot use"))]
	_refresh_inventory()

func _on_use_item() -> void:
	if _selected_slot >= 0:
		_use_item(_selected_slot)

func _on_equip_item() -> void:
	if _selected_slot < 0:
		return
	var comp: InventoryComponent = _get_inventory_component()
	if not comp:
		return
	if _is_bag_slot(comp, _selected_slot):
		if comp.equip_item(_selected_slot):
			_refresh_inventory()

func _on_drop_item() -> void:
	if _selected_slot < 0:
		return
	var comp: InventoryComponent = _get_inventory_component()
	if not comp:
		return
	if _is_bag_slot(comp, _selected_slot):
		var item: Item = comp.get_item(_selected_slot)
		# Soulbound items have no ground copy. The tablet is protected here
		# as well as in death/vendor/trade paths.
		if item != null and item.is_loss_protected():
			return
		if item and comp.remove_item(_selected_slot) != null:
			item_dropped.emit(_selected_slot, item.id)
			_refresh_inventory()
