## DamageNumbers - Floating combat text system
## Shows damage, healing, miss/block/parry with animations
extends CanvasLayer
class_name DamageNumbers
const UIStyles = preload("res://ui/components/ui_styles.gd")


## Singleton
static var instance: DamageNumbers

## Pool of reusable labels
var _label_pool: Array[Label] = []
const POOL_SIZE: int = 50

## Active floating numbers
var _active_numbers: Array[Dictionary] = []

## Settings
var _show_damage: bool = true
var _show_healing: bool = true
var _show_miss: bool = true
var _show_crit: bool = true
## Base glyph size. The record is resolved in `_ready` because a script-load
## initializer runs before DataService has read `data/balance/`.
var _font_size: int = 0
var _float_distance: float = 80.0
var _float_duration: float = 1.5

func _ready() -> void:
	instance = self
	layer = 20
	if _font_size <= 0:
		_font_size = UIStyles.font_rung("title")
	_init_pool()

func _init_pool() -> void:
	for i in range(POOL_SIZE):
		var label := Label.new()
		label.name = "DamageNumber_%d" % i
		label.visible = false
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_theme_font_size_override("font_size", _font_size)
		var dmg_font: Font = UIStyles.get_damage_font()
		if dmg_font != null:
			label.add_theme_font_override("font", dmg_font)
		add_child(label)
		_label_pool.append(label)

func _get_pooled_label() -> Label:
	for label in _label_pool:
		if not label.visible:
			return label

	# Pool exhausted, create new one
	var label := Label.new()
	label.name = "DamageNumber_Extra"
	label.visible = false
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", _font_size)
	add_child(label)
	_label_pool.append(label)
	return label

## ============================================================================
## PUBLIC API
## ============================================================================

## School palette: red reads as "hurt me" for physical, violet reads as
## arcane/magic, true damage is stark white. Crits override with hot
## orange so a crit pops even inside a sea of same-school numbers.
const SCHOOL_COLORS := {
	"physical": Color(1.0, 0.28, 0.25),
	"magical": Color(0.72, 0.5, 1.0),
	"magic": Color(0.72, 0.5, 1.0),
	"true": Color(1.0, 1.0, 1.0),
}
const CRIT_COLOR := Color(1.0, 0.62, 0.1)
const CRIT_PREFIX := "CRIT! "

func show_damage(target: Node3D, amount: int, is_crit: bool = false, damage_type: String = "physical") -> void:
	if not _show_damage or not is_instance_valid(target):
		return
	if is_crit and not _show_crit:
		return

	var school := damage_type.to_lower()
	var color: Color = SCHOOL_COLORS.get(school, UIStyles.COLORS.error)
	if is_crit:
		color = CRIT_COLOR

	var text := "%s%d" % [CRIT_PREFIX if is_crit else "", amount]
	_spawn_number(target, text, color, is_crit, damage_type)

func show_heal(target: Node3D, amount: int, is_crit: bool = false) -> void:
	if not _show_healing or not is_instance_valid(target):
		return

	var color := UIStyles.COLORS.success
	if is_crit:
		color = Color(1.0, 1.0, 0.5)

	var text := "+%d" % amount
	_spawn_number(target, text, color, is_crit, "Heal")

func show_miss(target: Node3D, miss_type: String = "Miss") -> void:
	if not _show_miss or not is_instance_valid(target):
		return

	var colors := {
		"Miss": UIStyles.COLORS.text_secondary,
		"Block": Color(0.5, 0.7, 1.0),
		"Parry": Color(1.0, 0.8, 0.3),
		"Dodge": Color(0.3, 1.0, 0.5),
		"Immune": Color(1.0, 0.3, 0.3),
		"Resist": Color(0.7, 0.5, 1.0)
	}

	var color: Color = colors.get(miss_type, UIStyles.COLORS.text_secondary)
	_spawn_number(target, miss_type, color, false, "Miss")

func show_absorb(target: Node3D, amount: int) -> void:
	if not is_instance_valid(target):
		return
	_spawn_number(target, "Absorb %d" % amount, Color(0.5, 0.8, 1.0), false, "Absorb")

## Floating reward/text notice over a target (XP gains, level-ups,
## reputation, "+5 Gold", etc). Reuses the damage-number pool and float
## animation; num_type is only metadata on the animation.
func show_text(target: Node3D, text: String, color: Color) -> void:
	if not is_instance_valid(target) or text.is_empty():
		return
	_spawn_number(target, text, color, false, "Reward")

func set_show_damage(show: bool) -> void:
	_show_damage = show

func set_show_healing(show: bool) -> void:
	_show_healing = show

func set_show_miss(show: bool) -> void:
	_show_miss = show

func set_show_crit(show: bool) -> void:
	_show_crit = show

## ============================================================================
## PRIVATE
## ============================================================================

func _spawn_number(target: Node3D, text: String, color: Color, is_crit: bool, num_type: String) -> void:
	var label := _get_pooled_label()
	label.text = text
	label.add_theme_color_override("font_color", color)
	label.set_meta("num_color", color)
	label.visible = true

	# Position at target's screen position with random offset
	var viewport := get_viewport()
	var screen_pos := viewport.get_camera_3d().unproject_position(target.global_position)

	var offset_x := randf_range(-30, 30)
	var offset_y := randf_range(-20, 20)

	label.global_position = screen_pos + Vector2(offset_x, offset_y)

	# Animation data
	var anim_data := {
		"label": label,
		"start_pos": label.global_position,
		"end_pos": label.global_position + Vector2(0, -_float_distance),
		"start_time": Time.get_ticks_msec() / 1000.0,
		"duration": _float_duration,
		"is_crit": is_crit,
		"scale": 1.5 if is_crit else 1.0,
		"type": num_type
	}

	_active_numbers.append(anim_data)

	# Crit effects
	if is_crit:
		label.add_theme_font_size_override("font_size", int(_font_size * 1.5))
		# Add outline effect
		var outline := Label.new()
		outline.text = text
		outline.add_theme_font_size_override("font_size", int(_font_size * 1.5))
		outline.add_theme_color_override("font_color", Color(0, 0, 0, 0.8))
		outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
		outline.global_position = label.global_position + Vector2(2, 2)
		add_child(outline)
		anim_data["outline"] = outline

func _process(delta: float) -> void:
	var current_time: float = Time.get_ticks_msec() / 1000.0
	var to_remove: Array = []

	for i in range(_active_numbers.size()):
		var anim := _active_numbers[i]
		var elapsed: float = current_time - anim.start_time
		var progress: float = elapsed / anim.duration

		if progress >= 1.0:
			to_remove.append(i)
			continue

		var label: Label = anim.label
		if not is_instance_valid(label):
			to_remove.append(i)
			continue

		# Ease out animation
		var eased: float = 1.0 - pow(1.0 - progress, 3)

		# Position
		var pos: Vector2 = anim.start_pos.lerp(anim.end_pos, eased)
		label.global_position = pos

		# Update outline if crit
		if anim.has("outline") and is_instance_valid(anim.outline):
			anim.outline.global_position = pos + Vector2(2, 2)

		# Fade out
		var alpha: float = 1.0 - progress
		var color: Color = label.get_meta("num_color", Color.WHITE)
		color.a = alpha
		label.add_theme_color_override("font_color", color)

		# Scale for crit
		if anim.is_crit:
			var scale: float = anim.scale * (1.0 - progress * 0.3)
			label.add_theme_font_size_override("font_size", int(_font_size * scale))
			if anim.has("outline") and is_instance_valid(anim.outline):
				anim.outline.add_theme_font_size_override("font_size", int(_font_size * scale))

	# Remove finished animations (reverse order to maintain indices)
	to_remove.reverse()
	for i in to_remove:
		var anim: Dictionary = _active_numbers[i]
		anim.label.visible = false
		if anim.has("outline") and is_instance_valid(anim.outline):
			anim.outline.queue_free()
		_active_numbers.remove_at(i)

func clear_all() -> void:
	for anim in _active_numbers:
		if is_instance_valid(anim.label):
			anim.label.visible = false
		if anim.has("outline") and is_instance_valid(anim.outline):
			anim.outline.queue_free()
	_active_numbers.clear()
