class_name ItemDefinition
extends Resource

@export var id := ""
@export var display_name := ""
@export_multiline var description := ""
@export_enum("weapon", "shield", "food", "resource", "quest", "valuable") var category := "resource"
@export_enum("none", "main_hand", "off_hand") var equip_slot := "none"
@export var value := 0
@export var max_stack := 1

func stack_limit() -> int:
	# Treat malformed or migrated resource values conservatively. Inventory code
	# consumes this method rather than trusting a negative/zero serialized value.
	return maxi(1, max_stack)

func is_equippable() -> bool:
	return equip_slot == "main_hand" or equip_slot == "off_hand"
