class_name Interactable
extends Resource

@export var interaction_prompt := "Interact"
@export var enabled := true
@export var maximum_distance := 4.2
@export var requires_line_of_sight := true
@export var one_shot := false

func serialize() -> Dictionary:
	return {
		"interaction_prompt": interaction_prompt,
		"enabled": enabled,
		"maximum_distance": maximum_distance,
		"requires_line_of_sight": requires_line_of_sight,
		"one_shot": one_shot,
	}
