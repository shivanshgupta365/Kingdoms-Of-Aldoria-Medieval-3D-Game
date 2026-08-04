class_name QuestInteractable
extends InteractableActor

@export var quest_flag := ""
@export var speaker := ""
@export_multiline var message := ""
@export var item_id := ""
@export var one_shot := true

var _authored_prompt := ""

func _ready() -> void:
	super._ready()
	# Preserve the authored copy independently of save data. Quest progress is the
	# authority after restore, so a stale "Already inspected" prompt must be able
	# to return to its real instruction when the matching flag was never earned.
	_authored_prompt = interaction_prompt

func reconcile_from_quest_state() -> void:
	var should_enable := QuestService.should_enable_quest_object(quest_flag)
	enabled = should_enable
	interaction_prompt = _authored_prompt if should_enable else "Already inspected"

func interact(actor: Node) -> void:
	if not enabled:
		return
	if quest_flag == "supplies_recovered" and not QuestService.can_recover_supplies(actor):
		GameFlow.show_notice("Secure the camp or recover the supplies without alerting its defenders.")
		return
	# Environmental clues remain discoverable until their authored quest stage.
	# Previously an early inspection disabled the one-shot object even though the
	# quest service rejected its flag, permanently soft-locking the quest.
	if quest_flag and not QuestService.mark(quest_flag):
		GameFlow.show_notice("You note the discovery, but need to follow the investigation in order.")
		return
	if speaker or message:
		GameFlow.show_dialogue(speaker if speaker else "Discovery", message)
	if item_id and actor.has_method("add_item"):
		actor.add_item(item_id)
	if one_shot:
		enabled = false
		interaction_prompt = "Already inspected"
