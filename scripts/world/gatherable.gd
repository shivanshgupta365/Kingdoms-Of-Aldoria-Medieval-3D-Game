class_name Gatherable
extends InteractableActor

@export var item_id := "feverroot"
@export var amount := 1
@export var respawn_seconds := 65.0

var _visual: Node3D
var _respawn_remaining := 0.0

func _ready() -> void:
	super._ready()
	interaction_prompt = "Gather feverroot"
	_build_interaction_area()
	_build_visual()
	set_process(false)

func _process(delta: float) -> void:
	if enabled or _respawn_remaining <= 0.0:
		set_process(false)
		return
	_respawn_remaining = maxf(0.0, _respawn_remaining - delta)
	if _respawn_remaining <= 0.0:
		_respawn()

func interact(actor: Node) -> void:
	if not enabled or not actor.has_method("add_item"):
		return
	if actor.has_method("can_add_item") and not bool(actor.call("can_add_item", item_id, amount)):
		var definition := GameFlow.item_definition(item_id)
		var display_name := definition.display_name if definition else item_id.replace("_", " ").capitalize()
		var limit := definition.stack_limit() if definition else 0
		var actor_inventory = actor.get("inventory")
		var owned := int(actor_inventory.get(item_id, 0)) if actor_inventory is Dictionary else 0
		GameFlow.show_notice("Cannot gather %s: stack full (%d/%d)." % [display_name, owned, limit])
		return
	var accepted = actor.call("add_item", item_id, amount)
	if accepted is int and int(accepted) != amount:
		# PlayerController performs all-or-nothing preflight above. This fallback
		# keeps a future inventory implementation from consuming a plant after only
		# part of its authored yield was accepted.
		return
	_set_available(false)
	GameFlow.show_notice("Feverroot gathered. It will return with the next rain.")
	_respawn_remaining = maxf(0.0, respawn_seconds)
	set_process(_respawn_remaining > 0.0)

func _respawn() -> void:
	_respawn_remaining = 0.0
	_set_available(true)
	set_process(false)

func get_interaction_prompt(actor: Node) -> String:
	if not enabled:
		return ""
	if actor and actor.has_method("can_add_item") and not bool(actor.call("can_add_item", item_id, amount)):
		return "Feverroot pouch full"
	return interaction_prompt

func serialize_state() -> Dictionary:
	return {
		"id": name,
		"enabled": enabled,
		"respawn_remaining": _respawn_remaining,
	}

func restore_state(data: Dictionary) -> void:
	var available := bool(data.get("enabled", true))
	_respawn_remaining = maxf(0.0, float(data.get("respawn_remaining", 0.0)))
	# Old saves did not track a deadline. Avoid leaving an unavailable plant
	# permanently exhausted when migrating such a payload.
	if not available and _respawn_remaining <= 0.0:
		available = true
	_set_available(available)
	set_process(not available and _respawn_remaining > 0.0)

func _set_available(value: bool) -> void:
	enabled = value
	if _visual:
		_visual.visible = value

func _build_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "FeverrootLeaves"
	add_child(_visual)
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("718c46")
	material.roughness = 0.82
	var stem_material := StandardMaterial3D.new()
	stem_material.albedo_color = Color("405c2d")
	stem_material.roughness = 0.9
	for index in 7:
		var angle := index * TAU / 7.0
		var stem := MeshInstance3D.new()
		var stem_mesh := CylinderMesh.new()
		stem_mesh.top_radius = 0.018
		stem_mesh.bottom_radius = 0.032
		stem_mesh.height = 0.38 + (index % 3) * 0.07
		stem_mesh.radial_segments = 12
		stem.mesh = stem_mesh
		stem.material_override = stem_material
		stem.position = Vector3(cos(angle)*0.08,0.19,sin(angle)*0.08)
		_visual.add_child(stem)
		var leaf := MeshInstance3D.new()
		var mesh := CapsuleMesh.new()
		mesh.radius = 0.11
		mesh.height = 0.48 + (index % 2) * 0.08
		mesh.radial_segments = 18
		mesh.rings = 8
		leaf.mesh = mesh
		leaf.material_override = material
		leaf.position = Vector3(cos(angle)*0.18,0.31 + (index%2)*0.035,sin(angle)*0.18)
		leaf.rotation.y = angle
		leaf.rotation.z = deg_to_rad(-42.0 if index % 2 else 42.0)
		leaf.scale = Vector3(0.48,1.0,0.28)
		_visual.add_child(leaf)

func _build_interaction_area() -> void:
	var area := Area3D.new()
	area.name = "InteractionArea"
	area.collision_layer = 1
	area.collision_mask = 0
	add_child(area)
	var collision := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	shape.radius = 0.65
	collision.shape = shape
	collision.position.y = 0.35
	area.add_child(collision)
