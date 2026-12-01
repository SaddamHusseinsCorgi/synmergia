## EquipmentRuleData - the tuning surface for equipment transitions.
##
## Structural identity is code law (see EquipmentLaw) and is deliberately NOT
## configurable here. This record only tunes the stateful gate's hotswap
## window and whether suspicious rejections are reported to AntiCheatService.
extends Resource
class_name EquipmentRuleData

@export var id: String = "equipment_rules"
## A hand fingerprint change is one main/off-hand item entering, leaving, or
## replacing another. Accessory lane churn does not count.
@export var max_hand_swaps: int = 4
@export var hand_window_ms: int = 1000
## Optional hold floor between hand changes. 0 keeps normal fast play legal;
## a shard can raise it for combat/event rules.
@export var min_hand_hold_ms: int = 0
@export var block_hotswap: bool = true
## Suspicious structural violations (cross-slot identity, reentrant swaps,
## duplicate instances, hotswap bursts) are escalated. Ordinary UI refusals
## such as "2H + full shield" are not.
@export var report_rejections: bool = true


func is_valid() -> bool:
	return not id.is_empty() \
		and max_hand_swaps >= 0 \
		and hand_window_ms >= 0 \
		and min_hand_hold_ms >= 0
