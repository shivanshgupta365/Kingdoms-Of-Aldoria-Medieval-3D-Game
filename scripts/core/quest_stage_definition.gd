class_name QuestStageDefinition
extends Resource

@export_multiline var objective := ""
@export var required_flags: Array[String] = []
# NPC ids map to the progression flag offered during this stage. Prompts and
# dialogue are keyed by that flag so the line captured before `mark()` remains
# valid even when the mark advances the quest to the next stage immediately.
@export var npc_flags: Dictionary = {}
@export var prompt_templates: Dictionary = {}
@export var dialogue_by_flag: Dictionary = {}

func required_flags_copy() -> Array[String]:
	var result: Array[String] = []
	for flag in required_flags:
		result.append(str(flag))
	return result

func flag_for_npc(npc_id: String) -> String:
	return str(npc_flags.get(npc_id, ""))

func prompt_for_flag(flag: String, display_name: String) -> String:
	var template := str(prompt_templates.get(flag, ""))
	return template.replace("{name}", display_name)

func dialogue_for_flag(flag: String) -> String:
	return str(dialogue_by_flag.get(flag, ""))
