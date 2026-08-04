class_name ModeRules
extends Resource

enum GameMode { ADVENTURE, FREE_ROAM }

@export var mode: ModeRules.GameMode = ModeRules.GameMode.ADVENTURE
@export var quests_enabled := true
@export var combat_enabled := true
@export var player_damage_enabled := true
@export var hostile_ai_enabled := true
@export var mounts_enabled := true
@export var peaceful_world := false

static func for_mode(value: ModeRules.GameMode) -> ModeRules:
	var rules := ModeRules.new()
	rules.mode = value
	if value == GameMode.FREE_ROAM:
		rules.quests_enabled = false
		rules.combat_enabled = false
		rules.player_damage_enabled = false
		rules.hostile_ai_enabled = false
		rules.peaceful_world = true
	return rules

func serialize() -> Dictionary:
	return {
		"mode": int(mode),
		"quests_enabled": quests_enabled,
		"combat_enabled": combat_enabled,
		"player_damage_enabled": player_damage_enabled,
		"hostile_ai_enabled": hostile_ai_enabled,
		"mounts_enabled": mounts_enabled,
		"peaceful_world": peaceful_world,
	}
