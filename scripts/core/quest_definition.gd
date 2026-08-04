class_name QuestDefinition
extends Resource

# Use the resource script explicitly instead of relying on Godot's editor-built
# global class cache. Release/headless cold starts must parse this definition
# before that cache has ever seen the newly added stage class.
const QuestStageDefinitionScript = preload("res://scripts/core/quest_stage_definition.gd")

@export var id := "bell_at_dawn"
@export var title := "A Bell for Dawn"
@export_multiline var summary := "A supply cart vanished on the northern road."
# `stages` remains as a string mirror for the existing journal presentation.
# Runtime progression is authored by the matching QuestStageDefinition resources
# below; validation requires both arrays to remain aligned.
@export var stages: Array[String] = [
	"Speak with Steward Maud in Kingsmead.",
	"Question the stablemaster and blacksmith.",
	"Inspect the abandoned cart beyond the north bridge.",
	"Follow the tracks into Alderwood.",
	"Recover the stolen supplies from the bandit camp.",
	"Return to Steward Maud and decide the prisoners' fate.",
]
@export var stage_definitions: Array[Resource] = []
@export var recovery_stage := 10
@export var outcome_stage := 12
@export var allowed_outcomes: Array[String] = ["Mercy", "Justice"]
@export var outcome_npc_id := "maud"
@export var outcome_prompt := "Choose Kingsmead's judgement with Steward Maud"
@export var inactive_objective := "A quiet road awaits."
@export var completed_objective := "The missing supplies were returned to Kingsmead."

func authored_stage_count() -> int:
	return stage_definitions.size()

func stage_definition(stage_index: int) -> Resource:
	if stage_index < 0 or stage_index >= stage_definitions.size():
		return null
	var candidate := stage_definitions[stage_index]
	return candidate if candidate != null and candidate.get_script() == QuestStageDefinitionScript else null

func objective_for_stage(stage_index: int) -> String:
	var authored: Resource = stage_definition(stage_index)
	if authored != null and not authored.objective.is_empty():
		return authored.objective
	if stages.is_empty():
		return ""
	return stages[clampi(stage_index, 0, stages.size() - 1)]

func required_flags_for_stage(stage_index: int) -> Array[String]:
	var authored: Resource = stage_definition(stage_index)
	if authored == null:
		return []
	return authored.required_flags_copy()

func npc_flag_for_stage(stage_index: int, npc_id: String) -> String:
	var authored: Resource = stage_definition(stage_index)
	return authored.flag_for_npc(npc_id) if authored != null else ""

func npc_prompt_for_stage(stage_index: int, flag: String, display_name: String) -> String:
	var authored: Resource = stage_definition(stage_index)
	return authored.prompt_for_flag(flag, display_name) if authored != null else ""

func dialogue_for_flag(flag: String) -> String:
	for source in stage_definitions:
		var authored: Resource = source
		if authored == null:
			continue
		if authored.get_script() != QuestStageDefinitionScript:
			continue
		var dialogue: String = str(authored.dialogue_for_flag(flag))
		if not dialogue.is_empty():
			return dialogue
	return ""

func is_allowed_outcome(value: String) -> bool:
	return value in allowed_outcomes

func maximum_stage_index() -> int:
	return maxi(0, mini(outcome_stage, authored_stage_count() - 1))
