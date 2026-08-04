class_name NPCSchedule
extends Resource

@export var npc_id := ""
@export var display_name := ""
@export var role := "Villager"
@export var work_position := Vector3.ZERO
@export var meal_position := Vector3.ZERO
@export var home_position := Vector3.ZERO
@export var sleep_anchor_name := ""
@export var home_is_indoor := false
@export var work_start := 7.0
@export var meal_start := 12.0
@export var home_start := 19.0

func target_for_hour(hour: float) -> Vector3:
	if hour >= home_start or hour < work_start:
		return home_position
	if hour >= meal_start and hour < meal_start + 1.5:
		return meal_position
	return work_position
