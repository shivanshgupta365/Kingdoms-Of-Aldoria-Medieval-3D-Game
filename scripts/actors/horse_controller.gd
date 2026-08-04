class_name HorseController
extends InteractableActor

signal stamina_changed(value: float, maximum: float)
signal gait_changed(gait_name: String)

enum Gait { WALK, TROT, GALLOP }

const GAIT_RECOVERY_STAMINA := 18.0
const FOLLOW_STOP_DISTANCE := 3.4
const FOLLOW_REPATH_SECONDS := 0.3
const FOLLOW_STUCK_SECONDS := 1.1

@export var mount_id := "alder_courser"
@export var display_name := "Alder Courser"
@export var definition: MountDefinition

var rider: PlayerController = null
var stamina := 100.0
var velocity := Vector3.ZERO
var follow_player := false
var selected_gait := Gait.WALK
var _body: CharacterBody3D
var _visual: Node3D
var _animator: AnimationPlayer
var _active_animation := &""
var _body_collision: CollisionShape3D
var _neck_collision: CollisionShape3D
var _interaction_area: Area3D
var _navigation_agent: NavigationAgent3D
var _rider_seat: Node3D
var _horse_metadata: Node3D
var _contact_markers: Dictionary = {}
var _dismount_markers: Array[Node3D] = []
var _resolved_marker_names: Dictionary = {}
var _contact_contract: Dictionary = {}
var _contact_contract_failure := "Horse contact metadata has not been resolved."
var _gait_recovery_locked := false
var _follow_repath_timer := 0.0
var _follow_stuck_timer := 0.0
var _last_follow_position := Vector3.ZERO
var _follow_steering_velocity := Vector3.ZERO
var _follow_safe_velocity := Vector3.ZERO
var _follow_avoidance_ready := false
var _follow_route_points: Array[Vector3] = []
var _follow_route_index := 0
var _follow_route_destination := Vector3(INF,INF,INF)
var _follow_route_blocked := false
var _backing_input := false

func _ready() -> void:
	super._ready()
	# Resolve mount locomotion before PlayerController consumes the saddle
	# transform later in the same physics tick.
	process_physics_priority = -20
	if definition == null:
		definition = MountDefinition.new()
		definition.id = mount_id
		definition.display_name = display_name
	stamina = definition.max_stamina
	add_to_group("mounts")
	interaction_prompt = "Mount %s" % display_name
	_body = get_parent() as CharacterBody3D
	_body.floor_snap_length = 0.4
	_build_navigation_agent()
	_load_visual()
	_build_collision()
	_build_interaction_area()

func _physics_process(delta: float) -> void:
	if _body == null:
		return
	if rider:
		if _navigation_agent:
			_navigation_agent.velocity = Vector3.ZERO
		_drive(delta)
	elif follow_player and GameFlow.player:
		_backing_input = false
		_follow(delta)
	else:
		_backing_input = false
		if _navigation_agent:
			_navigation_agent.velocity = Vector3.ZERO
		velocity = velocity.move_toward(Vector3.ZERO, 8.0 * delta)
	if not _body.is_on_floor():
		velocity.y -= 19.6 * delta
	_body.velocity = velocity
	_body.move_and_slide()
	if rider:
		rider.call("_align_to_mounted_horse")
	_update_visual_animation()

func get_interaction_prompt(_actor: Node) -> String:
	if not enabled or not GameFlow.rules.mounts_enabled:
		return ""
	return "Dismount %s" % display_name if rider else "Mount %s" % display_name

func interact(actor: Node) -> void:
	if actor is not PlayerController or not enabled or not GameFlow.rules.mounts_enabled:
		return
	if rider == actor:
		actor.dismount()
	elif rider == null and actor.can_begin_mount(self):
		actor.mount(self)

func set_rider(value: PlayerController) -> void:
	rider = value
	ensure_mount_visual_visible()
	_backing_input = false
	if rider:
		set_follow(false, false)
		velocity = Vector3.ZERO
		if _body:
			_body.velocity = Vector3.ZERO
		_set_gait(Gait.WALK)
	interaction_prompt = ("Dismount " if rider else "Mount ") + display_name

func get_rider_position() -> Vector3:
	if is_instance_valid(_rider_seat):
		return _rider_seat.global_position
	# Unit tests can construct a controller without instantiating a GLB. Runtime
	# world acceptance separately requires the authored marker to be resolved.
	return _body.global_transform * definition.rider_seat_fallback

func get_rider_transform() -> Transform3D:
	if is_instance_valid(_rider_seat):
		return _rider_seat.global_transform.orthonormalized()
	return Transform3D(Basis(Vector3.UP, get_body_rotation_y()), get_rider_position())

func get_contact_marker(marker_name: StringName) -> Node3D:
	return _contact_markers.get(marker_name) as Node3D

func get_contact_marker_outward_axis(marker_name: StringName) -> Vector3:
	var marker := get_contact_marker(marker_name)
	if marker == null:
		return Vector3.ZERO
	return marker.global_transform.basis.x.normalized()

func contact_contract() -> Dictionary:
	return _contact_contract.duplicate()

func contact_contract_failure_reason() -> String:
	return _contact_contract_failure

func mount_contact_contract_ready() -> bool:
	return required_markers_resolved() and not _contact_contract.is_empty()

func ensure_mount_visual_visible() -> void:
	# A contract failure must never degrade into the former horse-only simulator
	# presentation. Keep both actor roots visible while mount state is rejected.
	if _visual:
		_visual.visible = true

func required_markers_resolved() -> bool:
	for marker_name in _required_marker_names():
		if not bool(_resolved_marker_names.get(marker_name, false)):
			return false
	return true

func resolved_visual_scene_path() -> String:
	return definition.visual_scene.resource_path if definition and definition.visual_scene else ""

func get_dismount_position() -> Vector3:
	return get_dismount_candidates()[0]

func get_dismount_candidates() -> Array[Vector3]:
	var authored: Array[Vector3] = []
	for marker in _dismount_markers:
		if is_instance_valid(marker):
			authored.append(marker.global_position)
	if authored.size() == 3:
		return authored
	var basis := _body.global_transform.basis.orthonormalized()
	return [
		_body.global_position - basis.x * 1.65,
		_body.global_position + basis.x * 1.65,
		_body.global_position + basis.z * 1.8,
		_body.global_position + (basis.z - basis.x).normalized() * 1.75,
		_body.global_position + (basis.z + basis.x).normalized() * 1.75,
	]

func get_body_rotation_y() -> float:
	return _body.global_rotation.y

func get_body_rid() -> RID:
	return _body.get_rid() if _body else RID()

func horizontal_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()

func is_backing_up() -> bool:
	if _backing_input:
		return true
	if _body == null or horizontal_speed() <= 0.35:
		return false
	var forward := -_body.global_transform.basis.z
	var horizontal_velocity := Vector3(velocity.x, 0.0, velocity.z).normalized()
	return horizontal_velocity.dot(forward) < -0.1

func rider_animation_sync_state() -> Dictionary:
	if _animator == null or _animator.current_animation.is_empty():
		return {"valid": false}
	var length := _animator.current_animation_length
	if length <= 0.0001:
		return {"valid": false}
	return {
		"valid": true,
		"animation": _animator.current_animation,
		"normalized_phase": fposmod(_animator.current_animation_position / length, 1.0),
		"normalized_rate": _animator.speed_scale / length,
		"length": length,
		"speed_scale": _animator.speed_scale,
	}

func brake_for_dismount() -> void:
	_backing_input = false
	velocity = Vector3.ZERO
	if _body:
		_body.velocity = Vector3.ZERO
	_set_gait(Gait.WALK)

func toggle_follow() -> void:
	set_follow(not follow_player)

func set_follow(value: bool, announce := true) -> void:
	follow_player = value and rider == null
	_follow_repath_timer = 0.0
	_follow_stuck_timer = 0.0
	_follow_steering_velocity = Vector3.ZERO
	_follow_safe_velocity = Vector3.ZERO
	_follow_avoidance_ready = false
	_follow_route_points.clear()
	_follow_route_index = 0
	_follow_route_blocked = false
	_follow_route_destination = Vector3(INF,INF,INF)
	_last_follow_position = _body.global_position if _body else Vector3.ZERO
	if not follow_player:
		velocity = Vector3.ZERO
		if _body:
			_body.velocity = Vector3.ZERO
	if announce:
		GameFlow.show_notice("%s will %s." % [display_name, "follow" if follow_player else "wait"])

func _drive(delta: float) -> void:
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	_enforce_stamina_gait()
	# Keyboard and controller both expose all three gaits: W/stick starts at a
	# walk, each Shift/left-stick press steps faster, and Ctrl/right-stick press
	# steps slower. This avoids the old binary W=trot / Shift=gallop behavior.
	if Input.is_action_just_pressed("sprint"):
		increase_gait()
	if Input.is_action_just_pressed("crouch"):
		decrease_gait()
	if selected_gait == Gait.GALLOP and stamina <= 2.0:
		_set_gait(Gait.TROT)
	var moving := input.length() > 0.05
	_backing_input = moving and input.y > 0.05
	if moving and selected_gait == Gait.GALLOP:
		stamina = maxf(0.0, stamina - 13.0 * delta)
	elif moving and selected_gait == Gait.TROT:
		stamina = maxf(0.0, stamina - 2.5 * delta)
	else:
		stamina = minf(definition.max_stamina, stamina + 9.0 * delta)
	_enforce_stamina_gait()
	var target_speed := speed_for_gait(definition, selected_gait)
	if input.y > 0.05:
		# Backing a horse remains a controlled walk regardless of selected gait.
		target_speed = definition.walk_speed
	var forward := -_body.global_transform.basis.z
	if absf(input.x) > 0.05:
		_body.rotation.y -= input.x * 1.65 * delta * (0.55 + absf(input.y))
	var desired := forward * (-input.y) * target_speed
	velocity.x = move_toward(velocity.x, desired.x, 12.0 * delta)
	velocity.z = move_toward(velocity.z, desired.z, 12.0 * delta)
	stamina_changed.emit(stamina, definition.max_stamina)

func increase_gait() -> void:
	if _gait_recovery_locked or stamina < GAIT_RECOVERY_STAMINA:
		if rider:
			GameFlow.show_notice("%s needs time to recover." % display_name)
		return
	_set_gait(mini(int(selected_gait) + 1, int(Gait.GALLOP)))

func decrease_gait() -> void:
	_set_gait(maxi(int(selected_gait) - 1, int(Gait.WALK)))

func _set_gait(value: int) -> void:
	var resolved := clampi(value, int(Gait.WALK), int(Gait.GALLOP))
	if selected_gait == resolved:
		return
	selected_gait = resolved
	var label := gait_name(selected_gait)
	gait_changed.emit(label)
	if rider:
		GameFlow.show_notice("%s: %s" % [display_name, label])

func _enforce_stamina_gait() -> void:
	if stamina <= 0.05:
		stamina = 0.0
		_gait_recovery_locked = true
		_set_gait(Gait.WALK)
	elif _gait_recovery_locked and stamina >= GAIT_RECOVERY_STAMINA:
		_gait_recovery_locked = false

static func gait_name(gait: int) -> String:
	return ["Walk", "Trot", "Gallop"][clampi(gait, int(Gait.WALK), int(Gait.GALLOP))]

static func speed_for_gait(mount_definition: MountDefinition, gait: int) -> float:
	if gait == Gait.GALLOP:
		return mount_definition.gallop_speed
	if gait == Gait.TROT:
		return mount_definition.trot_speed
	return mount_definition.walk_speed

func _follow(delta: float) -> void:
	var offset: Vector3 = GameFlow.player.global_position - _body.global_position
	offset.y = 0.0
	if offset.length() < FOLLOW_STOP_DISTANCE:
		_navigation_agent.velocity = Vector3.ZERO
		_follow_steering_velocity = Vector3.ZERO
		_follow_safe_velocity = Vector3.ZERO
		_follow_avoidance_ready = false
		velocity.x = move_toward(velocity.x, 0.0, 8.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 8.0 * delta)
		_follow_stuck_timer = 0.0
		return
	_follow_repath_timer -= delta
	if _navigation_agent and _follow_repath_timer <= 0.0:
		_rebuild_follow_route(GameFlow.player.global_position,false)
		_follow_repath_timer = FOLLOW_REPATH_SECONDS
	_advance_follow_route()
	if _follow_route_blocked:
		# Do not fall back to the player's direct position when the collision graph
		# has no safe route.  A later periodic/forced rebuild may clear this state.
		_navigation_agent.velocity = Vector3.ZERO
		_follow_steering_velocity = Vector3.ZERO
		_follow_safe_velocity = Vector3.ZERO
		_follow_avoidance_ready = false
		velocity.x = move_toward(velocity.x,0.0,8.0*delta)
		velocity.z = move_toward(velocity.z,0.0,8.0*delta)
		_follow_stuck_timer = 0.0
		return
	var following_authored_route := _follow_route_index < _follow_route_points.size()
	var travel_target: Vector3 = GameFlow.player.global_position
	if _follow_route_index < _follow_route_points.size():
		travel_target = _follow_route_points[_follow_route_index]
	var travel: Vector3 = travel_target-_body.global_position
	travel.y = 0.0
	var path_finished := true
	var path_step_length_squared := 0.0
	if _navigation_agent:
		# A target assignment clears the current path. Polling the next position is
		# what asks NavigationAgent3D to build/advance it; a preflight `finished`
		# check can otherwise strand a newly assigned short waypoint indefinitely.
		var next_point := _navigation_agent.get_next_path_position()
		var path_offset := next_point - _body.global_position
		path_offset.y = 0.0
		path_finished = _navigation_agent.is_navigation_finished()
		path_step_length_squared = path_offset.length_squared()
		if not following_authored_route and not path_finished and path_step_length_squared > 0.0225:
			travel = path_offset
	var direction: Vector3 = travel.normalized()
	_body.rotation.y = lerp_angle(_body.rotation.y, atan2(-direction.x, -direction.z), 2.8 * delta)
	var desired: Vector3 = direction * minf(8.0, offset.length())
	_follow_steering_velocity.x = move_toward(_follow_steering_velocity.x, desired.x, 8.0 * delta)
	_follow_steering_velocity.z = move_toward(_follow_steering_velocity.z, desired.z, 8.0 * delta)
	_navigation_agent.velocity = _follow_steering_velocity
	var authored_waypoint_far := Vector2(travel_target.x-_body.global_position.x,travel_target.z-_body.global_position.z).length() > maxf(1.0,_navigation_agent.path_desired_distance)
	var path_cannot_advance := authored_waypoint_far and (path_finished or path_step_length_squared <= 0.0225)
	# The navigation map may snap an approach endpoint several metres short of the
	# physical bank. Do not let its finished/zero avoidance result override the
	# remaining authored bridge or obstacle waypoint.
	var resolved_horizontal := _follow_steering_velocity if following_authored_route or path_cannot_advance or not _follow_avoidance_ready else _follow_safe_velocity
	velocity.x = move_toward(velocity.x, resolved_horizontal.x, 8.0 * delta)
	velocity.z = move_toward(velocity.z, resolved_horizontal.z, 8.0 * delta)
	var progress := Vector2(_body.global_position.x - _last_follow_position.x, _body.global_position.z - _last_follow_position.z).length()
	if horizontal_speed() > 0.8 and progress < 0.012:
		_follow_stuck_timer += delta
	else:
		_follow_stuck_timer = 0.0
	_last_follow_position = _body.global_position
	if _follow_stuck_timer >= FOLLOW_STUCK_SECONDS:
		# Force a fresh authored route without teleporting the horse or bypassing
		# collision. This changes only NavigationAgent3D targets.
		_rebuild_follow_route(GameFlow.player.global_position,true)
		_follow_repath_timer = 0.0
		_follow_stuck_timer = 0.0

func _rebuild_follow_route(destination: Vector3, force: bool) -> void:
	if not force and _follow_route_destination.distance_to(destination) < 2.0 and _follow_route_index < _follow_route_points.size():
		return
	_follow_route_destination = destination
	_follow_route_points.clear()
	_follow_route_index = 0
	_follow_route_blocked = false
	_follow_safe_velocity = Vector3.ZERO
	_follow_avoidance_ready = false
	var planner := _route_planner()
	if planner:
		var planned: Array = planner.call("plan_actor_route",_body.global_position,destination,_navigation_agent.radius)
		for point in planned:
			if point is Vector3:
				_follow_route_points.append(point)
		if _follow_route_points.is_empty():
			_follow_route_blocked = true
			_navigation_agent.target_position = _body.global_position
			return
	else:
		_follow_route_points.append(destination)
	_navigation_agent.target_position = _follow_route_points[0]

func _advance_follow_route() -> void:
	if _follow_route_blocked:
		_navigation_agent.target_position = _body.global_position
		return
	while _follow_route_index < _follow_route_points.size():
		var point := _follow_route_points[_follow_route_index]
		if Vector2(_body.global_position.x,_body.global_position.z).distance_to(Vector2(point.x,point.z)) > maxf(1.0,_navigation_agent.path_desired_distance):
			break
		_follow_route_index += 1
		if _follow_route_index < _follow_route_points.size():
			_navigation_agent.target_position = _follow_route_points[_follow_route_index]
	if _follow_route_index >= _follow_route_points.size():
		_navigation_agent.target_position = _follow_route_destination

func _route_planner() -> Node:
	var cursor: Node = get_parent()
	while cursor:
		if cursor.has_method("plan_actor_route"):
			return cursor
		cursor = cursor.get_parent()
	return null

func _build_navigation_agent() -> void:
	_navigation_agent = NavigationAgent3D.new()
	_navigation_agent.name = "MountNavigationAgent3D"
	_navigation_agent.path_desired_distance = 0.85
	# Intermediate route corners must be reached within the same tolerance used by
	# _advance_follow_route. Final player-follow stopping is enforced separately.
	_navigation_agent.target_desired_distance = 0.85
	_navigation_agent.radius = definition.navigation_radius
	_navigation_agent.height = definition.navigation_height
	_navigation_agent.max_speed = definition.gallop_speed
	_navigation_agent.neighbor_distance = 8.0
	_navigation_agent.max_neighbors = 12
	_navigation_agent.time_horizon_agents = 1.5
	_navigation_agent.time_horizon_obstacles = 1.8
	_navigation_agent.avoidance_enabled = true
	_navigation_agent.velocity_computed.connect(_on_follow_velocity_computed)
	add_child(_navigation_agent)

func _on_follow_velocity_computed(safe_velocity: Vector3) -> void:
	_follow_safe_velocity = Vector3(safe_velocity.x, 0.0, safe_velocity.z)
	_follow_avoidance_ready = true

func _load_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "HorseVisual"
	# The source horse faces glTF +Z; gameplay forward is Godot -Z.
	_visual.rotation.y = PI
	add_child(_visual)
	if definition.visual_scene == null:
		push_error("Mount %s has no dedicated production GLB" % mount_id)
		return
	var model := definition.visual_scene.instantiate()
	model.name = "%sProductionModel" % mount_id.to_pascal_case()
	_visual.add_child(model)
	_configure_horse_lods(model)
	_resolve_authored_markers(model)
	_animator = model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if _animator == null:
		push_error("Dedicated horse GLB has no AnimationPlayer: %s" % definition.visual_scene.resource_path)
		return
	for animation_name in [&"HorseIdle", &"HorseWalk", &"HorseTrot", &"HorseGallop"]:
		if not _animator.has_animation(animation_name):
			push_error("Dedicated horse GLB lacks required animation %s: %s" % [animation_name, definition.visual_scene.resource_path])
			continue
		_animator.get_animation(animation_name).loop_mode = Animation.LOOP_LINEAR

func _required_marker_names() -> Array[StringName]:
	return [
		definition.rider_seat_marker,
		definition.saddle_seat_contact_marker,
		definition.saddle_thigh_left_marker,
		definition.saddle_thigh_right_marker,
		definition.rein_hand_left_marker,
		definition.rein_hand_right_marker,
		definition.stirrup_foot_left_marker,
		definition.stirrup_foot_right_marker,
		definition.metadata_marker,
		definition.dismount_left_marker,
		definition.dismount_right_marker,
		definition.dismount_rear_marker,
		&"CollisionBarrelFront",
		&"CollisionBarrelRear",
		&"CollisionTop",
		&"CollisionBottom",
	]

func _resolve_authored_markers(model: Node) -> void:
	_resolved_marker_names.clear()
	_contact_markers.clear()
	_dismount_markers.clear()
	_contact_contract.clear()
	_contact_contract_failure = "Horse contact metadata has not been resolved."
	for marker_name in _required_marker_names():
		var marker := model.find_child(str(marker_name), true, false) as Node3D
		_resolved_marker_names[marker_name] = marker != null
		if marker == null:
			push_error("%s GLB is missing authored marker %s" % [mount_id, marker_name])
	_rider_seat = model.find_child(str(definition.rider_seat_marker), true, false) as Node3D
	for marker_name in [
		definition.saddle_seat_contact_marker,
		definition.saddle_thigh_left_marker,
		definition.saddle_thigh_right_marker,
		definition.rein_hand_left_marker,
		definition.rein_hand_right_marker,
		definition.stirrup_foot_left_marker,
		definition.stirrup_foot_right_marker,
	]:
		_contact_markers[marker_name] = model.find_child(str(marker_name), true, false) as Node3D
	for marker_name in [
		definition.dismount_left_marker,
		definition.dismount_right_marker,
		definition.dismount_rear_marker,
	]:
		var marker := model.find_child(str(marker_name), true, false) as Node3D
		if marker:
			_dismount_markers.append(marker)
	_horse_metadata = model.find_child(str(definition.metadata_marker), true, false) as Node3D
	_resolve_contact_contract_metadata()

func _resolve_contact_contract_metadata() -> void:
	if _horse_metadata == null:
		_contact_contract_failure = "HorseMetadata marker is missing."
		return
	# Godot 4.6.2 preserves glTF node extras as one Dictionary-valued `extras`
	# metadata entry. Reading each key as top-level node metadata made every valid
	# production horse fail its mount contract despite the values being present in
	# the GLB and imported scene. Require the pinned import shape explicitly.
	var imported_extras: Variant = _horse_metadata.get_meta("extras", null)
	if not imported_extras is Dictionary:
		_contact_contract_failure = "HorseMetadata imported extras dictionary is missing."
		return
	var authored_extras := imported_extras as Dictionary
	var authored_mount_id := str(authored_extras.get("aldoria_mount_id", ""))
	if authored_mount_id != definition.id:
		_contact_contract_failure = "HorseMetadata mount id does not match %s." % definition.id
		return
	if not bool(authored_extras.get("aldoria_requires_pelvis_saddle_thigh_audit", false)):
		_contact_contract_failure = "HorseMetadata does not require the pelvis/saddle/thigh audit."
		return
	var expected := {
		"max_rein_grip_error_m": ["aldoria_max_rein_grip_error_m", definition.max_rein_grip_error_m],
		"max_stirrup_sole_error_m": ["aldoria_max_stirrup_sole_error_m", definition.max_stirrup_sole_error_m],
		"max_pelvis_seat_error_m": ["aldoria_max_pelvis_seat_error_m", definition.max_pelvis_seat_error_m],
		"min_thigh_saddle_clearance_m": ["aldoria_min_thigh_saddle_clearance_m", definition.min_thigh_saddle_clearance_m],
		"max_thigh_saddle_clearance_m": ["aldoria_max_thigh_saddle_clearance_m", definition.max_thigh_saddle_clearance_m],
	}
	var resolved: Dictionary = {}
	for contract_name in expected:
		var binding: Array = expected[contract_name]
		var metadata_name: String = binding[0]
		if not authored_extras.has(metadata_name):
			_contact_contract_failure = "HorseMetadata is missing %s." % metadata_name
			return
		var authored_value: Variant = authored_extras.get(metadata_name)
		if not (authored_value is float or authored_value is int):
			_contact_contract_failure = "HorseMetadata %s is not numeric." % metadata_name
			return
		var value := float(authored_value)
		var exact_value := float(binding[1])
		if absf(value - exact_value) > 0.000001:
			_contact_contract_failure = "HorseMetadata %s must be exactly %.3f m." % [metadata_name, exact_value]
			return
		resolved[contract_name] = value
	if float(resolved["min_thigh_saddle_clearance_m"]) >= float(resolved["max_thigh_saddle_clearance_m"]):
		_contact_contract_failure = "HorseMetadata thigh clearance bounds are inverted."
		return
	_contact_contract = resolved
	_contact_contract_failure = ""

func _configure_horse_lods(model: Node) -> void:
	for node in model.find_children("*", "GeometryInstance3D", true, false):
		var geometry := node as GeometryInstance3D
		geometry.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		geometry.visibility_range_begin_margin = 4.0
		geometry.visibility_range_end_margin = 4.0
		if geometry.name.begins_with("LOD0_"):
			geometry.visibility_range_end = 30.0
		elif geometry.name.begins_with("LOD1_"):
			geometry.visibility_range_begin = 26.0
			geometry.visibility_range_end = 64.0
		elif geometry.name.begins_with("LOD2_"):
			geometry.visibility_range_begin = 60.0

func _update_visual_animation() -> void:
	if _animator == null:
		return
	var speed := Vector2(velocity.x, velocity.z).length()
	var target := _animation_for_ground_speed(speed)
	if not _animator.has_animation(target):
		return
	if target != _active_animation:
		_animator.play(target, 0.16)
		_active_animation = target
	if target == &"HorseIdle":
		_animator.speed_scale = 1.0
		return
	var clip_length := _animator.get_animation(target).length
	_animator.speed_scale = animation_speed_scale_for_ground_speed(
		speed, clip_length, _stride_for_animation(target)
	)

func _animation_for_ground_speed(speed: float) -> StringName:
	if speed <= 0.35:
		return &"HorseIdle"
	if is_backing_up():
		return &"HorseWalk"
	var walk_to_trot := (definition.walk_speed + definition.trot_speed) * 0.5
	var trot_to_gallop := (definition.trot_speed + definition.gallop_speed) * 0.5
	if speed >= trot_to_gallop:
		return &"HorseGallop"
	if speed >= walk_to_trot:
		return &"HorseTrot"
	return &"HorseWalk"

func _stride_for_animation(animation_name: StringName) -> float:
	match animation_name:
		&"HorseGallop":
			return definition.gallop_stride_m
		&"HorseTrot":
			return definition.trot_stride_m
		_:
			return definition.walk_stride_m

static func animation_speed_scale_for_ground_speed(speed: float, clip_length: float, stride_m: float) -> float:
	# One complete authored gait cycle advances `stride_m` in the world. Matching
	# normalized cycles per second prevents the visible hoof sliding produced by
	# the previous fixed 1.0 playback scale.
	return clampf(maxf(0.0, speed) * maxf(0.01, clip_length) / maxf(0.10, stride_m), 0.45, 3.20)

func gait_ground_speed_error() -> float:
	if _animator == null or _animator.current_animation.is_empty() or _animator.current_animation == &"HorseIdle":
		return 0.0
	var length := _animator.current_animation_length
	if length <= 0.0001:
		return INF
	var represented_speed := (_animator.speed_scale / length) * _stride_for_animation(_animator.current_animation)
	return absf(represented_speed - horizontal_speed())

func _build_collision() -> void:
	_body_collision = CollisionShape3D.new()
	_body_collision.name = "HorseBodyCollision"
	var shape := BoxShape3D.new()
	shape.size = definition.body_collision_size
	_body_collision.shape = shape
	_body_collision.position = definition.body_collision_offset
	_body.add_child.call_deferred(_body_collision)
	_neck_collision = CollisionShape3D.new()
	_neck_collision.name = "HorseNeckCollision"
	var neck_shape := CapsuleShape3D.new()
	neck_shape.radius = definition.neck_collision_radius
	neck_shape.height = definition.neck_collision_height
	_neck_collision.shape = neck_shape
	_neck_collision.position = definition.neck_collision_offset
	_neck_collision.rotation.x = deg_to_rad(definition.neck_collision_rotation_degrees)
	_body.add_child.call_deferred(_neck_collision)

func _build_interaction_area() -> void:
	# A slightly larger Area3D makes the controller itself discoverable by the
	# player's camera ray before the physical body blocks that ray.
	_interaction_area = Area3D.new()
	_interaction_area.name = "MountInteractionArea"
	_interaction_area.monitoring = false
	add_child(_interaction_area)
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = definition.interaction_size
	collision.shape = shape
	collision.position = definition.interaction_offset
	_interaction_area.add_child(collision)
