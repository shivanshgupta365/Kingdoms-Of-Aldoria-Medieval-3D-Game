class_name DoorController
extends InteractableActor

@export var door_name := "Door"
@export var open_angle := 105.0
var is_open := false
var _hinge: Node3D
var _motion_tween: Tween

func _ready() -> void:
	super._ready()
	interaction_prompt = "Open %s" % door_name
	_hinge = get_node_or_null("Hinge")

func get_interaction_prompt(_actor: Node) -> String:
	if not enabled:
		return "Private residence"
	return "%s %s" % ["Close" if is_open else "Open", door_name]

func interact(_actor: Node) -> void:
	if not enabled:
		return
	# Do not reverse a door that another actor started moving earlier in this
	# physics tick. In particular, an NPC can open a route door after the player's
	# camera displayed "Open" but before PlayerController consumes E. Blindly
	# toggling the new state killed the opening tween and turned that same input
	# into an unexpected close. Once the slab settles, the next deliberate input
	# can still close it normally.
	if is_transitioning():
		return
	set_open_state(not is_open, true)

func is_transitioning() -> bool:
	return _motion_tween != null and _motion_tween.is_running()

func set_open_state(value: bool, animate := false) -> void:
	# Runtime houses attach the door node before constructing its authored Hinge
	# child, so `_ready()` can legitimately run one step early. Resolve lazily on
	# first interaction/restore instead of leaving every slab visually static.
	if _hinge == null:
		_hinge = get_node_or_null("Hinge") as Node3D
	if _motion_tween and _motion_tween.is_running():
		_motion_tween.kill()
	_motion_tween = null
	is_open = value
	interaction_prompt = "%s %s" % ["Close" if is_open else "Open", door_name]
	if _hinge:
		var target_rotation := deg_to_rad(open_angle if is_open else 0.0)
		if animate:
			_motion_tween = create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
			_motion_tween.tween_property(_hinge, "rotation:y", target_rotation, 0.55)
		else:
			_hinge.rotation.y = target_rotation
