class_name GameMode
extends Resource

@export var id: StringName = &"adventure"
@export var display_name := "Adventure"
@export_multiline var description := "Quest-driven exploration, combat, loot, and consequences."
@export var rules: ModeRules

static func create(value: ModeRules.GameMode) -> GameMode:
	var definition := GameMode.new()
	definition.rules = ModeRules.for_mode(value)
	if value == ModeRules.GameMode.FREE_ROAM:
		definition.id = &"free_roam"
		definition.display_name = "Free Roam"
		definition.description = "Peaceful riding, trading, gathering, interiors, and village life."
	return definition
