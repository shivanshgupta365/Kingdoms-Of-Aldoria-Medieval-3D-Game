class_name InteractableActor
extends Node3D

@export var interaction: Interactable

var interaction_prompt: String:
	get: return interaction.interaction_prompt if interaction else "Interact"
	set(value):
		_ensure_definition()
		interaction.interaction_prompt = value

var enabled: bool:
	get: return interaction.enabled if interaction else true
	set(value):
		_ensure_definition()
		interaction.enabled = value

func _init() -> void:
	_ensure_definition()

func _ready() -> void:
	add_to_group("interactable")

func get_interaction_prompt(_actor: Node) -> String:
	return interaction_prompt if enabled else ""

func get_interaction_definition() -> Interactable:
	_ensure_definition()
	return interaction

func interact(_actor: Node) -> void:
	pass

func _ensure_definition() -> void:
	if interaction == null:
		interaction = Interactable.new()
