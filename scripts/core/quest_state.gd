class_name QuestState
extends Resource

@export var active := false
@export var completed := false
@export var stage := 0
@export var flags: Dictionary = {}
@export var outcome := ""

func reset() -> void:
	active = false
	completed = false
	stage = 0
	flags.clear()
	outcome = ""

func serialize() -> Dictionary:
	return {
		"active": active,
		"completed": completed,
		"stage": stage,
		"flags": flags.duplicate(true),
		"outcome": outcome,
	}

func restore(data: Dictionary, maximum_stage: int) -> void:
	active = bool(data.get("active", false))
	completed = bool(data.get("completed", false))
	stage = clampi(int(data.get("stage", 0)), 0, maximum_stage)
	flags = data.get("flags", {}).duplicate(true)
	outcome = str(data.get("outcome", ""))
