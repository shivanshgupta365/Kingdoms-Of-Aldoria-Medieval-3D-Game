class_name PlayerController
extends CharacterBody3D

signal health_changed(value: float, maximum: float)
signal stamina_changed(value: float, maximum: float)
signal mounted_changed(mounted: bool, mount_name: String)
signal inventory_changed
signal equipment_changed(main_hand: String, off_hand: String)

const WALK_SPEED := 4.2
const RUN_SPEED := 7.2
const CROUCH_SPEED := 2.4
const WALK_STRIDE_METERS := 1.55
const RUN_STRIDE_METERS := 2.25
const CROUCH_STRIDE_METERS := 1.10
const JUMP_VELOCITY := 7.5
const DODGE_SPEED := 12.0
const MAX_HEALTH := 100.0
const MAX_STAMINA := 100.0
const DEFAULT_INTERACTION_DISTANCE := 4.2
const NON_LOS_AIM_DOT := 0.88
const STANDING_CAPSULE_HEIGHT := 1.8
const CROUCH_CAPSULE_HEIGHT := 1.18
const STANDING_CAMERA_HEIGHT := 1.55
const CROUCH_CAMERA_HEIGHT := 1.08
const BLOCK_FRONT_DOT := 0.2
const JUMP_BUFFER_SECONDS := 0.12
const COYOTE_SECONDS := 0.12
const DISMOUNT_MAX_HORIZONTAL_SPEED := 2.2
const DISMOUNT_GROUND_RAY_HEIGHT := 1.8
const DISMOUNT_GROUND_RAY_DEPTH := 3.6
const DISMOUNT_FLOOR_CLEARANCE := 0.07
const MOUNT_CAMERA_HEIGHT := 2.7
const FOOT_CAMERA_BOOM_LENGTH := 4.8
const MOUNT_CAMERA_BOOM_LENGTH := 6.8
# The ray starts at the third-person camera, not the actor. Cover the complete
# declared interaction radius plus a hinged door's collider sweep and shoulder
# offset; policy still rejects every target whose root exceeds its own maximum.
const INTERACTION_RAY_LENGTH := FOOT_CAMERA_BOOM_LENGTH + DEFAULT_INTERACTION_DISTANCE + 1.25
const CAMERA_HEIGHT_TRANSITION_SPEED := 5.8
const CAMERA_BOOM_TRANSITION_SPEED := 8.0
const MOUNTED_REIN_GRIP_TOLERANCE_M := 0.12
const MOUNTED_STIRRUP_SOLE_TOLERANCE_M := 0.10
const MOUNTED_PELVIS_SEAT_TOLERANCE_M := 0.05
const MOUNTED_MIN_THIGH_CLEARANCE_M := 0.025
const MOUNTED_MAX_THIGH_CLEARANCE_M := 0.16
const MOUNTED_CONTACT_SOLVER_ITERATIONS := 8
const MOUNTED_CONTACT_SOLVER_EPSILON_M := 0.008
const MOUNTED_CONTACT_MAX_STEP_RADIANS := 0.62
# RiderSeat is the CharacterBody root while RiderPelvisSeat is an anatomical
# marker roughly 0.6 m higher in the exported Ride clips. Two bounded passes
# therefore need enough travel to establish the authored pelvis contact before
# the limb CCD chains solve; acceptance still uses the exact 0.05 m final limit.
const MOUNTED_PELVIS_MAX_STEP_M := 0.45
const MOUNTED_CONTACT_FAILURE_FRAMES := 3
const DEFAULT_WEAPON_ID := "iron_sword"
const DEFAULT_SHIELD_ID := "round_shield"
# The authored clips are keyed at 30 FPS: light contact is frame 9 from a
# frame-1 windup, heavy contact is frame 15. Runtime damage resolves on those
# animation contact instants, never on the input/button frame.
const LIGHT_ATTACK_CONTACT_SECONDS := 8.0 / 30.0
const HEAVY_ATTACK_CONTACT_SECONDS := 14.0 / 30.0
const LIGHT_ATTACK_ANIMATION_SECONDS := 0.55
const HEAVY_ATTACK_ANIMATION_SECONDS := 0.90
const ATTACK_CONTACT_WINDOW_SECONDS := 0.12
const REQUIRED_MOUNTED_ANIMATIONS: Array[StringName] = [
	&"RideIdle", &"RideWalk", &"RideTrot", &"RideGallop",
]
const LOOPING_PLAYER_ANIMATIONS: Array[StringName] = [
	&"Idle", &"Walk", &"Run", &"Crouch", &"CombatIdle", &"CombatWalk",
	&"RideIdle", &"RideWalk", &"RideTrot", &"RideGallop",
]

var health := MAX_HEALTH
var stamina := MAX_STAMINA
var gold := 24
var inventory: Dictionary = {"travellers_bread": 2, "iron_sword": 1, "round_shield": 1}
var equipped_weapon_id := DEFAULT_WEAPON_ID
var equipped_shield_id := DEFAULT_SHIELD_ID
var yaw := 0.0
var pitch := -0.18
var attack_cooldown := 0.0
var attack_window := 0.0
var dodge_timer := 0.0
var mounted_horse: HorseController = null
var _visual: Node3D
var _animator: AnimationPlayer
var _skeleton: Skeleton3D
var _active_animation := &""
var _action_animation_time := 0.0
var _body_collision: CollisionShape3D
var _camera_pivot: Node3D
var _camera_boom: SpringArm3D
var _camera: Camera3D
var _interaction_ray: RayCast3D
var _surface_ray: RayCast3D
var _nearby: Node = null
var _dialogue_lock := false
var _footstep_distance := 0.0
var _stagger_timer := 0.0
var weapon_drawn := false
var _weapon_transition_active := false
var _weapon_transition_to_drawn := false
var _pending_mount_id := ""
var _is_crouching := false
var _camera_height := STANDING_CAMERA_HEIGHT
var _jump_buffer_timer := 0.0
var _coyote_timer := 0.0
var _preferred_mount_id := ""
var _camera_effective_height := STANDING_CAMERA_HEIGHT
var _camera_effective_boom_length := FOOT_CAMERA_BOOM_LENGTH
var _mount_camera_rid := RID()
var _pending_strike_active := false
var _pending_strike_heavy := false
var _pending_strike_time_remaining := 0.0
var _pending_strike_hit_ids: Dictionary = {}
var _rider_contact_markers: Dictionary = {}
var _mounted_contact_breach_frames := 0
var _mounted_pose_sample_grace_frames := 0
var _pre_mount_grounded_transform := Transform3D.IDENTITY
var _pre_mount_grounded_transform_valid := false
var _pre_mount_visual_position := Vector3.ZERO

func _ready() -> void:
	# Horses resolve their CharacterBody movement first. The rider then consumes
	# that same-tick saddle transform, eliminating the visible one-frame trail.
	process_physics_priority = 20
	# AnimationPlayer evaluates in the normal process lane. Run the mounted
	# contact layer afterwards so its visible arm/leg correction is not replaced
	# by the next imported animation sample before rendering or capture QA.
	process_priority = 20
	floor_snap_length = 0.35
	_build_body()
	_build_camera()
	_load_visual()
	_ensure_draw_input()
	_normalize_inventory_and_equipment()
	GameFlow.register_player(self)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	health_changed.emit(health, MAX_HEALTH)
	stamina_changed.emit(stamina, MAX_STAMINA)

func _process(_delta: float) -> void:
	if mounted_horse != null:
		# Re-consume the horse's render-lane seat and animation phase immediately
		# before contact measurement; this removes the final sub-frame rider trail.
		_align_to_mounted_horse()
		_update_mounted_animation(false)
		if _mounted_pose_sample_grace_frames > 0:
			# AnimationPlayer and imported BoneAttachment3D nodes update on separate
			# stages. Never seed persistent IK from the standing pose while a forced
			# mounted clip is still entering the scene tree.
			_mounted_pose_sample_grace_frames -= 1
			_mounted_contact_breach_frames = 0
			return
		# Keep the rider root/visual stable for the complete gait cycle. Contact QA
		# remains measurable, but a transient sole phase may never turn riding back
		# into a horse-only simulator by forcibly removing the visible rider.
		_solve_mounted_contact_pose()
		_mounted_contact_breach_frames = 0

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var sensitivity := AudioService.camera_sensitivity
		yaw -= event.relative.x * 0.0025 * sensitivity
		pitch = clampf(pitch - event.relative.y * 0.0022 * sensitivity, -1.0, 0.5)
	if event.is_action_pressed("pause"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else Input.MOUSE_MODE_CAPTURED
		GameFlow.toggle_pause()

func _physics_process(delta: float) -> void:
	attack_cooldown = maxf(0.0, attack_cooldown - delta)
	attack_window = maxf(0.0, attack_window - delta)
	dodge_timer = maxf(0.0, dodge_timer - delta)
	_stagger_timer = maxf(0.0, _stagger_timer - delta)
	_action_animation_time = maxf(0.0, _action_animation_time - delta)
	if _weapon_transition_active and _action_animation_time <= 0.0:
		_finish_weapon_transition()
	_update_gamepad_camera(delta)
	_update_crouch_state(delta)
	if mounted_horse != null:
		# A mounted actor must never degrade into the old horse-only simulator.
		# Restore both visibility ancestors and verify a non-gear body mesh before
		# consuming movement for this frame.
		_ensure_mounted_rider_visible()
		if not mounted_rider_visual_ready():
			_abort_mounted_visibility_failure()
			return
		_align_to_mounted_horse()
		_update_camera(delta)
		_update_mounted_animation()
		velocity = Vector3.ZERO
		if Input.is_action_just_pressed("interact"):
			dismount()
		_update_interaction()
		return
	_update_camera(delta)
	_apply_movement(delta)
	_handle_actions()
	# Resolve after this tick's movement and action handling. Range/facing/LOS are
	# therefore the live contact pose, and a sheath press cancels before contact.
	_tick_pending_strike(delta)
	_update_interaction()
	_update_visual_animation()

func _apply_movement(delta: float) -> void:
	if is_on_floor():
		_coyote_timer = COYOTE_SECONDS
	else:
		_coyote_timer = maxf(0.0, _coyote_timer - delta)
		velocity.y -= 19.6 * delta
	if Input.is_action_just_pressed("jump"):
		_jump_buffer_timer = JUMP_BUFFER_SECONDS
	else:
		_jump_buffer_timer = maxf(0.0, _jump_buffer_timer - delta)
	if _jump_buffer_timer > 0.0 and _coyote_timer > 0.0 and not _is_crouching:
		velocity.y = JUMP_VELOCITY
		_jump_buffer_timer = 0.0
		_coyote_timer = 0.0
		_play_action_animation(&"Jump", 0.68)
	var input := Vector2.ZERO if _stagger_timer > 0.0 else Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var direction := (right * input.x + forward * -input.y).normalized()
	var crouching := _is_crouching
	var sprinting := Input.is_action_pressed("sprint") and stamina > 4.0 and not crouching
	var speed := CROUCH_SPEED if crouching else (RUN_SPEED if sprinting else WALK_SPEED)
	var was_moving := Vector2(velocity.x, velocity.z).length() > 0.2
	if was_moving and direction.length_squared() > 0.0:
		var current_travel := Vector3(velocity.x, 0.0, velocity.z).normalized()
		if current_travel.dot(direction) < 0.25:
			# Cancel old cardinal momentum before a sharp input change. Otherwise the
			# body correctly faces the new input while inertia carries it the opposite
			# way for several frames, which is simply moonwalking in reverse order.
			velocity.x = 0.0
			velocity.z = 0.0
			was_moving = false
	if Input.is_action_just_pressed("dodge") and stamina >= 20.0 and direction.length_squared() > 0.0:
		_cancel_pending_strike()
		dodge_timer = 0.28
		stamina -= 20.0
		_play_action_animation(&"Dodge", 0.5)
	if dodge_timer > 0.0:
		speed = DODGE_SPEED
	if direction.length_squared() > 0.0:
		velocity.x = move_toward(velocity.x, direction.x * speed, 28.0 * delta)
		velocity.z = move_toward(velocity.z, direction.z * speed, 28.0 * delta)
		# Godot's authored forward axis is -Z. Using atan2(x, z) points the
		# CharacterBody's +Z backward along travel, which made W/A/S/D moonwalk.
		rotation.y = movement_facing_yaw(rotation.y, direction, was_moving, delta)
		if sprinting:
			stamina = maxf(0.0, stamina - 17.0 * delta)
	else:
		velocity.x = move_toward(velocity.x, 0.0, 22.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, 22.0 * delta)
		stamina = minf(MAX_STAMINA, stamina + 14.0 * delta)
	var position_before_move := global_position
	move_and_slide()
	_update_footsteps(global_position.distance_to(position_before_move), speed, direction.length_squared() > 0.0)
	stamina_changed.emit(stamina, MAX_STAMINA)

func _handle_actions() -> void:
	if Input.is_action_just_pressed("interact") and _nearby != null and _nearby.has_method("interact"):
		_nearby.interact(self)
		# Interaction owns this input frame. In particular, mounting must not fall
		# through into an attack pressed on the same frame and accidentally enable
		# the out-of-scope mounted-combat path or replace the seated animation.
		return
	if Input.is_action_just_pressed("whistle") and GameFlow.rules.mounts_enabled:
		_whistle_for_horse()
	if not GameFlow.rules.combat_enabled:
		return
	if Input.is_action_just_pressed("draw_weapon"):
		_request_weapon_state(not weapon_drawn)
	if Input.is_action_just_pressed("light_attack"):
		_attack(false)
	if Input.is_action_just_pressed("heavy_attack"):
		_attack(true)

func _attack(heavy: bool) -> void:
	# Mounted combat is intentionally outside this focused release. Keep this
	# guard in the action itself so simultaneous/replayed input cannot bypass the
	# interaction-frame early return.
	if GameFlow.rules == null or not GameFlow.rules.combat_enabled:
		_cancel_pending_strike()
		return
	if mounted_horse != null or _weapon_transition_active or _pending_strike_active:
		return
	if not has_equipped_weapon():
		_cancel_weapon_state()
		GameFlow.show_notice("Equip an owned sword before attacking.")
		return
	if not weapon_drawn:
		_request_weapon_state(true)
		return
	var cost := 28.0 if heavy else 14.0
	if attack_cooldown > 0.0 or stamina < cost:
		return
	stamina -= cost
	attack_cooldown = 0.9 if heavy else 0.52
	attack_window = 0.0
	_play_action_animation(
		&"AttackHeavy" if heavy else &"AttackLight",
		HEAVY_ATTACK_ANIMATION_SECONDS if heavy else LIGHT_ATTACK_ANIMATION_SECONDS
	)
	_pending_strike_active = true
	_pending_strike_heavy = heavy
	_pending_strike_time_remaining = HEAVY_ATTACK_CONTACT_SECONDS if heavy else LIGHT_ATTACK_CONTACT_SECONDS
	_pending_strike_hit_ids.clear()

func _tick_pending_strike(delta: float) -> void:
	if not _pending_strike_active:
		return
	# A queued contact is valid only while the original combat state remains live.
	# This catches direct inventory/mode changes in addition to explicit cancel
	# calls made by mount, death, dodge, unequip, restore, and sheath paths.
	if (
		GameFlow.rules == null
		or not GameFlow.rules.combat_enabled
		or mounted_horse != null
		or not weapon_drawn
		or not has_equipped_weapon()
	):
		_cancel_pending_strike()
		return
	_pending_strike_time_remaining = maxf(0.0, _pending_strike_time_remaining - maxf(0.0, delta))
	if _pending_strike_time_remaining <= 0.0:
		_resolve_pending_strike_contact()

func _resolve_pending_strike_contact() -> void:
	if not _pending_strike_active:
		return
	var heavy := _pending_strike_heavy
	# Close the queue before invoking target callbacks. Even if receive_hit emits
	# state changes or this method is reached again, one swing has one contact.
	_pending_strike_active = false
	_pending_strike_time_remaining = 0.0
	if (
		GameFlow.rules == null
		or not GameFlow.rules.combat_enabled
		or mounted_horse != null
		or not weapon_drawn
		or not has_equipped_weapon()
	):
		_pending_strike_hit_ids.clear()
		return
	attack_window = ATTACK_CONTACT_WINDOW_SECONDS
	var damage := 42.0 if heavy else 24.0
	var maximum_range := 3.2 if heavy else 2.6
	var facing := -Basis(Vector3.UP, rotation.y).z
	for target in get_tree().get_nodes_in_group("damageable"):
		if not is_instance_valid(target) or target == self or not target.has_method("receive_hit"):
			continue
		var instance_id := target.get_instance_id()
		if _pending_strike_hit_ids.has(instance_id):
			continue
		var offset: Vector3 = target.global_position - global_position
		if offset.length_squared() <= 0.000001 or offset.length() > maximum_range:
			continue
		var hit_direction := offset.normalized()
		if facing.dot(hit_direction) <= 0.15 or not _has_melee_line_of_sight(target):
			continue
		_pending_strike_hit_ids[instance_id] = true
		target.receive_hit(damage, hit_direction, heavy)
	GameFlow.show_notice("Heavy strike" if heavy else "Sword strike")

func _cancel_pending_strike() -> void:
	_pending_strike_active = false
	_pending_strike_heavy = false
	_pending_strike_time_remaining = 0.0
	_pending_strike_hit_ids.clear()
	attack_window = 0.0

func _request_weapon_state(drawn: bool) -> void:
	if mounted_horse != null or _weapon_transition_active or drawn == weapon_drawn:
		return
	if drawn and (not GameFlow.rules.combat_enabled or not has_equipped_weapon()):
		_cancel_weapon_state()
		GameFlow.show_notice("No owned sword is equipped.")
		return
	if not drawn:
		_cancel_pending_strike()
	_weapon_transition_active = true
	_weapon_transition_to_drawn = drawn
	if drawn:
		_set_combat_gear_visible(true)
	_play_action_animation(&"DrawSword" if drawn else &"SheathSword",0.72)
	GameFlow.show_notice("Drawing sword" if drawn else "Sheathing sword")

func _finish_weapon_transition() -> void:
	weapon_drawn = _weapon_transition_to_drawn and GameFlow.rules.combat_enabled and has_equipped_weapon()
	_weapon_transition_active = false
	_set_combat_gear_visible(weapon_drawn)
	GameFlow.show_notice("Weapon drawn" if weapon_drawn else "Weapon sheathed")

func combat_posture_active() -> bool:
	return (
		GameFlow.rules != null
		and GameFlow.rules.combat_enabled
		and mounted_horse == null
		and (weapon_drawn or attack_window > 0.0 or (Input.is_action_pressed("block") and has_equipped_shield()))
	)

static func _yaw_for_forward(direction: Vector3) -> float:
	return atan2(-direction.x, -direction.z)

static func movement_facing_yaw(current_yaw: float, direction: Vector3, was_moving: bool, delta: float) -> float:
	var target_yaw := _yaw_for_forward(direction)
	var turn_angle := absf(angle_difference(current_yaw, target_yaw))
	# Starting movement and cardinal reversals must never spend visible frames
	# travelling backward or sideways. Small steering corrections retain a smooth
	# turn, while starts and turns of roughly 90 degrees or more resolve at once.
	if not was_moving or turn_angle >= PI * 0.45:
		return target_yaw
	return lerp_angle(current_yaw, target_yaw, minf(1.0, 14.0 * delta))

static func can_block_direction(body_yaw: float, incoming_direction: Vector3) -> bool:
	var horizontal_incoming := Vector3(incoming_direction.x, 0.0, incoming_direction.z)
	if horizontal_incoming.length_squared() < 0.0001:
		return false
	var forward := -Basis(Vector3.UP, body_yaw).z
	# Incoming direction is attacker -> player, so its inverse points from the
	# shield bearer toward the attacker. Rear and flank hits bypass the shield.
	var toward_attacker := -horizontal_incoming.normalized()
	return forward.dot(toward_attacker) >= BLOCK_FRONT_DOT

func _has_melee_line_of_sight(target: Node3D) -> bool:
	if not is_inside_tree() or target == null or not target.is_inside_tree():
		return false
	var query := PhysicsRayQueryParameters3D.create(
		global_position + Vector3.UP * 1.05,
		target.global_position + Vector3.UP * 1.0
	)
	query.exclude = [get_rid()]
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		return false
	var collider := result.get("collider") as Node
	return collider == target or (collider != null and target.is_ancestor_of(collider))

func _whistle_for_horse() -> void:
	var preferred: HorseController = null
	var closest: HorseController = null
	var closest_distance := INF
	for candidate in get_tree().get_nodes_in_group("mounts"):
		if not is_instance_valid(candidate) or not candidate is HorseController:
			continue
		if candidate.rider != null:
			continue
		if not _preferred_mount_id.is_empty() and candidate.mount_id == _preferred_mount_id:
			preferred = candidate
		var distance := global_position.distance_to(candidate.global_position)
		if distance < closest_distance:
			closest = candidate
			closest_distance = distance
	var selected: HorseController = preferred if preferred else closest
	if selected:
		_preferred_mount_id = selected.mount_id
		selected.set_follow(not selected.follow_player)
	else:
		GameFlow.show_notice("Your whistle carries across the valley, but no horse answers.")

func receive_hit(amount: float, direction := Vector3.ZERO, heavy := false) -> void:
	if not GameFlow.rules.player_damage_enabled:
		return
	# The authored roll/dodge clip now has a real gameplay invulnerability window.
	if dodge_timer > 0.04:
		return
	var blocking := (
		Input.is_action_pressed("block")
		and has_equipped_shield()
		and stamina > 0.0
		and can_block_direction(rotation.y, direction)
	)
	var resolved := CombatMath.resolve_player_hit(amount, blocking, stamina)
	stamina = float(resolved["stamina"])
	amount = float(resolved["damage"])
	# A received contact replaces the attack pose with Hit and therefore cancels
	# any sword contact that has not happened yet.
	_cancel_pending_strike()
	health = maxf(0.0, health - amount)
	_stagger_timer = 0.48 if heavy else 0.24
	_play_action_animation(&"Hit", 0.4)
	health_changed.emit(health, MAX_HEALTH)
	if health <= 0.0:
		if mounted_horse != null:
			dismount(true)
		# `position` is identical to the intended world coordinate under Aldoria's
		# identity world root and remains valid in the off-tree controller unit test.
		# A world-space setter rejects nodes that have not entered a SceneTree yet.
		position = Vector3(0.0, 2.0, 18.0)
		health = MAX_HEALTH
		# The zero-health signal above drives the death response; emit the restored
		# value as well so the HUD cannot remain visually dead after respawn.
		health_changed.emit(health, MAX_HEALTH)
		GameFlow.show_notice("You awaken at the Kingsmead inn.")

func can_begin_mount(horse: Node) -> bool:
	if mounted_horse != null or horse is not HorseController:
		return false
	if not GameFlow.rules.mounts_enabled:
		return false
	if dodge_timer > 0.0 or _stagger_timer > 0.0 or attack_window > 0.0 or _action_animation_time > 0.0:
		return false
	if not is_on_floor() or absf(velocity.y) > 0.35:
		return false
	return true

func mount(horse: Node, trusted_restore := false) -> bool:
	var valid_horse := horse is HorseController and mounted_horse == null and GameFlow.rules.mounts_enabled
	if not valid_horse or (not trusted_restore and not can_begin_mount(horse)):
		if horse is HorseController and not GameFlow.rules.mounts_enabled:
			GameFlow.show_notice("Mounts are unavailable in this mode.")
		elif horse is HorseController:
			GameFlow.show_notice("Find your footing before mounting.")
		return false
	if not _has_required_mounted_animations():
		push_error("Player rig is missing one or more required RideIdle/RideWalk/RideTrot/RideGallop animations")
		GameFlow.show_notice("The saddle animation set is unavailable.")
		return false
	_ensure_mounted_rider_visible()
	if not mounted_rider_visual_ready():
		push_error("Rejected mount because the player has no renderable mounted body mesh")
		GameFlow.show_notice("The rider model is unavailable.")
		return false
	var resolved_horse := horse as HorseController
	var contract_failure := _mounted_contact_contract_failure(resolved_horse)
	if not contract_failure.is_empty():
		_ensure_mounted_rider_visible()
		resolved_horse.ensure_mount_visual_visible()
		resolved_horse.brake_for_dismount()
		push_error("Rejected mount contact contract for %s: %s" % [resolved_horse.mount_id, contract_failure])
		GameFlow.show_notice("%s cannot be ridden safely yet." % resolved_horse.display_name)
		return false
	_cancel_pending_strike()
	_pre_mount_grounded_transform = global_transform
	_pre_mount_grounded_transform_valid = true
	# Keep the authored on-foot visual origin so every successful, forced, or
	# rejected dismount can undo the saddle-only anatomical translation exactly.
	_pre_mount_visual_position = _visual.position
	mounted_horse = resolved_horse
	_mounted_contact_breach_frames = 0
	_preferred_mount_id = mounted_horse.mount_id
	_set_crouching(false)
	_ensure_mounted_rider_visible()
	_set_combat_gear_visible(false)
	if _body_collision:
		_body_collision.set_deferred("disabled", true)
	mounted_horse.set_rider(self)
	_set_mount_camera_exclusion(mounted_horse)
	_align_to_mounted_horse()
	_update_mounted_animation(true)
	mounted_changed.emit(true, mounted_horse.display_name)
	return true

func dismount(force := false) -> bool:
	if mounted_horse == null:
		return false
	var horse := mounted_horse
	if not force and horse.horizontal_speed() > DISMOUNT_MAX_HORIZONTAL_SPEED:
		GameFlow.show_notice("Slow %s to a stop before dismounting." % horse.display_name)
		return false
	var resolved := _find_safe_dismount(horse)
	if not bool(resolved.get("ok", false)) and not force:
		GameFlow.show_notice("There is no safe space to dismount here.")
		return false
	var dismount_position: Vector3
	if bool(resolved.get("ok", false)):
		dismount_position = resolved.get("position", horse.get_dismount_position())
	elif force and _pre_mount_grounded_transform_valid:
		# A forced safety exit may travel back to the last known grounded mount
		# origin, but it may never place the rider at an unprojected marker in air.
		dismount_position = _pre_mount_grounded_transform.origin
	else:
		GameFlow.show_notice("There is no safe grounded space to dismount here.")
		return false
	mounted_horse = null
	_set_mount_camera_exclusion(null)
	horse.brake_for_dismount()
	global_position = dismount_position
	rotation.y = horse.get_body_rotation_y()
	if _visual:
		_visual.position = _pre_mount_visual_position
		_visual.force_update_transform()
	if _skeleton:
		_skeleton.clear_bones_global_pose_override()
		_skeleton.force_update_all_bone_transforms()
	velocity = Vector3.ZERO
	_ensure_mounted_rider_visible()
	horse.ensure_mount_visual_visible()
	_set_combat_gear_visible(weapon_drawn and GameFlow.rules.combat_enabled)
	if _animator and _animator.has_animation(&"Idle"):
		_animator.speed_scale = 1.0
		_animator.play(&"Idle", 0.12)
		_active_animation = &"Idle"
	if _body_collision:
		_body_collision.set_deferred("disabled", false)
	horse.set_rider(null)
	_rider_contact_markers.clear()
	_mounted_contact_breach_frames = 0
	_mounted_pose_sample_grace_frames = 0
	_pre_mount_grounded_transform_valid = false
	mounted_changed.emit(false, "")
	return true

func item_count(item_id: String) -> int:
	return maxi(0, int(inventory.get(item_id, 0)))

func item_stack_limit(item_id: String) -> int:
	var definition := GameFlow.item_definition(item_id)
	return definition.stack_limit() if definition else 0

func item_stack_space(item_id: String) -> int:
	return maxi(0, item_stack_limit(item_id) - item_count(item_id))

func can_add_item(item_id: String, amount := 1) -> bool:
	return amount > 0 and item_stack_limit(item_id) > 0 and item_stack_space(item_id) >= amount

func add_item(item_id: String, amount := 1) -> int:
	var definition := GameFlow.item_definition(item_id)
	if definition == null or amount <= 0:
		if definition == null and not item_id.is_empty():
			push_warning("Rejected unknown inventory item: %s" % item_id)
		return 0
	var accepted := mini(amount, item_stack_space(item_id))
	if accepted <= 0:
		GameFlow.show_notice("%s stack is full (%d/%d)." % [definition.display_name, item_count(item_id), definition.stack_limit()])
		return 0
	inventory[item_id] = item_count(item_id) + accepted
	_auto_equip_if_slot_empty(item_id)
	inventory_changed.emit()
	GameFlow.show_notice("Received %s%s" % [definition.display_name, " ×%d" % accepted if accepted > 1 else ""])
	return accepted

func remove_item(item_id: String, amount := 1, unequip_if_depleted := false) -> bool:
	if amount <= 0:
		return false
	var owned := item_count(item_id)
	if owned < amount:
		return false
	var remaining := owned - amount
	if remaining <= 0 and is_item_equipped(item_id):
		if not unequip_if_depleted:
			return false
		unequip_item(item_id, false)
	if remaining > 0:
		inventory[item_id] = remaining
	else:
		inventory.erase(item_id)
	inventory_changed.emit()
	return true

func is_item_equipped(item_id: String) -> bool:
	return (
		(item_id == equipped_weapon_id and has_equipped_weapon())
		or (item_id == equipped_shield_id and has_equipped_shield())
	)

func has_equipped_weapon() -> bool:
	return _equipped_item_is_valid(equipped_weapon_id, "main_hand")

func has_equipped_shield() -> bool:
	return _equipped_item_is_valid(equipped_shield_id, "off_hand")

func equip_item(item_id: String, announce := true) -> bool:
	var definition := GameFlow.item_definition(item_id)
	if definition == null or item_count(item_id) <= 0 or not definition.is_equippable():
		if announce:
			GameFlow.show_notice("That item is not available to equip.")
		return false
	if definition.equip_slot == "main_hand":
		equipped_weapon_id = item_id
	elif definition.equip_slot == "off_hand":
		equipped_shield_id = item_id
	else:
		return false
	_set_combat_gear_visible(weapon_drawn and GameFlow.rules.combat_enabled)
	equipment_changed.emit(equipped_weapon_id, equipped_shield_id)
	if announce:
		GameFlow.show_notice("Equipped %s." % definition.display_name)
	return true

func unequip_item(item_id: String, announce := true) -> bool:
	var changed := false
	if item_id == equipped_weapon_id:
		equipped_weapon_id = ""
		_cancel_weapon_state()
		changed = true
	if item_id == equipped_shield_id:
		equipped_shield_id = ""
		changed = true
	if not changed:
		return false
	_set_combat_gear_visible(weapon_drawn and GameFlow.rules.combat_enabled)
	equipment_changed.emit(equipped_weapon_id, equipped_shield_id)
	if announce:
		var definition := GameFlow.item_definition(item_id)
		GameFlow.show_notice("Unequipped %s." % (definition.display_name if definition else item_id.replace("_", " ").capitalize()))
	return true

func _auto_equip_if_slot_empty(item_id: String) -> void:
	var definition := GameFlow.item_definition(item_id)
	if definition == null:
		return
	if definition.equip_slot == "main_hand" and equipped_weapon_id.is_empty():
		equip_item(item_id, false)
	elif definition.equip_slot == "off_hand" and equipped_shield_id.is_empty():
		equip_item(item_id, false)

func _equipped_item_is_valid(item_id: String, expected_slot: String) -> bool:
	if item_id.is_empty() or item_count(item_id) <= 0:
		return false
	var definition := GameFlow.item_definition(item_id)
	return definition != null and definition.equip_slot == expected_slot

func _normalize_inventory_and_equipment() -> void:
	var normalized: Dictionary = {}
	for raw_item_id in inventory:
		var item_id := str(raw_item_id)
		var definition := GameFlow.item_definition(item_id)
		if definition == null:
			continue
		var amount := clampi(int(inventory[raw_item_id]), 0, definition.stack_limit())
		if amount > 0:
			normalized[item_id] = amount
	inventory = normalized
	if not _equipped_item_is_valid(equipped_weapon_id, "main_hand"):
		equipped_weapon_id = ""
	if not _equipped_item_is_valid(equipped_shield_id, "off_hand"):
		equipped_shield_id = ""
	if not has_equipped_weapon():
		_cancel_weapon_state()

func _cancel_weapon_state() -> void:
	_cancel_pending_strike()
	weapon_drawn = false
	_weapon_transition_active = false
	_weapon_transition_to_drawn = false
	attack_window = 0.0
	_set_combat_gear_visible(false)

func serialize() -> Dictionary:
	_normalize_inventory_and_equipment()
	return {
		"position": [global_position.x, global_position.y, global_position.z],
		"rotation_y": rotation.y,
		"camera_yaw": yaw,
		"camera_pitch": pitch,
		"health": health,
		"stamina": stamina,
		"gold": gold,
		"inventory": inventory,
		"equipped_weapon_id": equipped_weapon_id,
		"equipped_shield_id": equipped_shield_id,
		"weapon_drawn": weapon_drawn,
		"mounted_horse_id": mounted_horse.mount_id if mounted_horse else "",
		"preferred_mount_id": _preferred_mount_id,
	}

func restore(data: Dictionary) -> void:
	if mounted_horse != null:
		dismount(true)
	_cancel_pending_strike()
	var position_data: Array = data.get("position", [])
	if position_data.size() == 3:
		global_position = Vector3(float(position_data[0]), float(position_data[1]), float(position_data[2]))
	rotation.y = float(data.get("rotation_y", rotation.y))
	yaw = float(data.get("camera_yaw", yaw))
	pitch = clampf(float(data.get("camera_pitch", pitch)), -1.0, 0.5)
	health = clampf(float(data.get("health", MAX_HEALTH)), 1.0, MAX_HEALTH)
	stamina = clampf(float(data.get("stamina", MAX_STAMINA)), 0.0, MAX_STAMINA)
	gold = maxi(0, int(data.get("gold", gold)))
	var restored_inventory = data.get("inventory", inventory)
	if restored_inventory is Dictionary:
		inventory = (restored_inventory as Dictionary).duplicate(true)
	equipped_weapon_id = str(data.get("equipped_weapon_id", DEFAULT_WEAPON_ID))
	equipped_shield_id = str(data.get("equipped_shield_id", DEFAULT_SHIELD_ID))
	_normalize_inventory_and_equipment()
	weapon_drawn = GameFlow.rules.combat_enabled and has_equipped_weapon() and bool(data.get("weapon_drawn", weapon_drawn))
	_weapon_transition_active = false
	_weapon_transition_to_drawn = weapon_drawn
	_action_animation_time = 0.0
	_pending_mount_id = str(data.get("mounted_horse_id", ""))
	_preferred_mount_id = str(data.get("preferred_mount_id", _pending_mount_id))
	_set_combat_gear_visible(weapon_drawn and GameFlow.rules.combat_enabled)
	_update_camera()
	health_changed.emit(health, MAX_HEALTH)
	stamina_changed.emit(stamina, MAX_STAMINA)
	inventory_changed.emit()
	equipment_changed.emit(equipped_weapon_id, equipped_shield_id)

func restore_mounted_relation(horse_bodies: Array[CharacterBody3D]) -> void:
	if _pending_mount_id.is_empty():
		return
	for horse_body in horse_bodies:
		var controller := horse_body.get_node_or_null("HorseController") as HorseController
		if controller == null or controller.mount_id != _pending_mount_id:
			continue
		mount(controller, true)
		# The collision disable is deferred for normal in-physics mounting. Restore
		# occurs before the first continued physics tick, so place the visible rider
		# at the saddle immediately and never expose the saved root inside the horse.
		global_position = controller.get_rider_position()
		rotation.y = controller.get_body_rotation_y()
		_pending_mount_id = ""
		return
	_pending_mount_id = ""

func _update_interaction() -> void:
	_interaction_ray.force_raycast_update()
	_nearby = null
	if _interaction_ray.is_colliding():
		var collider := _interaction_ray.get_collider()
		var direct_candidate := _find_interactable(collider)
		if _interaction_candidate_allowed(direct_candidate, true):
			_nearby = direct_candidate
	if _nearby == null:
		_nearby = _best_non_los_interactable()
	if _nearby:
		var prompt := str(_nearby.get_interaction_prompt(self)).strip_edges()
		if not prompt.is_empty():
			GameFlow.set_prompt("E  %s" % prompt)
		else:
			_nearby = null
			GameFlow.set_prompt("")
	else:
		GameFlow.set_prompt("")

static func interaction_policy_allows(
		actor_position: Vector3,
		target_position: Vector3,
		definition: Interactable,
		line_of_sight_clear: bool
	) -> bool:
	var maximum_distance := DEFAULT_INTERACTION_DISTANCE
	var requires_line_of_sight := true
	if definition:
		if not definition.enabled:
			return false
		maximum_distance = maxf(0.0, definition.maximum_distance)
		requires_line_of_sight = definition.requires_line_of_sight
	if actor_position.distance_to(target_position) > maximum_distance:
		return false
	return line_of_sight_clear or not requires_line_of_sight

func _interaction_candidate_allowed(candidate: Node, line_of_sight_clear: bool) -> bool:
	if candidate == null or candidate is not Node3D:
		return false
	return interaction_policy_allows(
		global_position,
		(candidate as Node3D).global_position,
		_interaction_definition_for(candidate),
		line_of_sight_clear
	)

func _interaction_definition_for(candidate: Node) -> Interactable:
	if candidate and candidate.has_method("get_interaction_definition"):
		var definition = candidate.get_interaction_definition()
		if definition is Interactable:
			return definition as Interactable
	return null

func _best_non_los_interactable() -> Node:
	if _camera == null:
		return null
	var camera_forward := -_camera.global_transform.basis.z.normalized()
	var best: Node = null
	var best_score := INF
	for candidate in get_tree().get_nodes_in_group("interactable"):
		if candidate == self or candidate is not Node3D or not is_instance_valid(candidate):
			continue
		var definition := _interaction_definition_for(candidate)
		if definition == null or definition.requires_line_of_sight:
			continue
		if not _interaction_candidate_allowed(candidate, false):
			continue
		var camera_offset := (candidate as Node3D).global_position - _camera.global_position
		if camera_offset.length_squared() <= 0.0001:
			continue
		var aim_dot := camera_forward.dot(camera_offset.normalized())
		if aim_dot < NON_LOS_AIM_DOT:
			continue
		var score := global_position.distance_to((candidate as Node3D).global_position) + (1.0 - aim_dot) * 8.0
		if score < best_score:
			best_score = score
			best = candidate
	return best

func _find_interactable(collider: Node) -> Node:
	var cursor: Node = collider
	while cursor != null:
		if cursor.is_in_group("interactable") and cursor.has_method("get_interaction_prompt"):
			return cursor
		# Some physics bodies own a child controller, such as rideable horses.
		# Check direct children before walking up the collision hierarchy.
		for child in cursor.get_children():
			if child.is_in_group("interactable") and child.has_method("get_interaction_prompt"):
				return child
		cursor = cursor.get_parent()
	return null

func _update_gamepad_camera(delta: float) -> void:
	var joypads := Input.get_connected_joypads()
	if joypads.is_empty():
		return
	var device: int = joypads[0]
	var orbit := Vector2(
		Input.get_joy_axis(device, JOY_AXIS_RIGHT_X),
		Input.get_joy_axis(device, JOY_AXIS_RIGHT_Y)
	)
	if orbit.length() < 0.16:
		return
	var sensitivity := AudioService.camera_sensitivity
	yaw -= orbit.x * 2.35 * sensitivity * delta
	pitch = clampf(pitch - orbit.y * 1.8 * sensitivity * delta, -1.0, 0.5)

func _update_footsteps(distance_moved: float, movement_speed: float, has_input: bool) -> void:
	if not has_input or not is_on_floor() or distance_moved <= 0.0001:
		return
	_footstep_distance += distance_moved
	var stride := 1.32 if movement_speed > WALK_SPEED + 0.5 else (0.92 if movement_speed > CROUCH_SPEED + 0.2 else 0.76)
	if _footstep_distance < stride:
		return
	_footstep_distance = fmod(_footstep_distance, stride)
	AudioService.play_footstep(_current_surface(), 1.18 if movement_speed > WALK_SPEED + 0.5 else (0.62 if movement_speed <= CROUCH_SPEED + 0.2 else 0.9))

func _current_surface() -> String:
	_surface_ray.force_raycast_update()
	var collider := _surface_ray.get_collider()
	var surface_name := str(collider.name if collider is Node else "").to_lower()
	if any_token(surface_name, ["wood", "floor", "interior", "porch", "bridge", "inn", "stable"]):
		return "wood"
	if any_token(surface_name, ["stone", "road", "street", "ruin", "rock", "forge"]):
		return "stone"
	if WorldClock.weather == "rain" or any_token(surface_name, ["mud", "river", "bank"]):
		return "mud"
	return "grass"

static func any_token(value: String, tokens: Array[String]) -> bool:
	for token in tokens:
		if value.contains(token):
			return true
	return false

func _update_visual_animation() -> void:
	if _animator == null:
		return
	if _action_animation_time > 0.0:
		return
	var horizontal_speed := Vector2(velocity.x, velocity.z).length()
	var target := &"Idle"
	if Input.is_action_pressed("block") and GameFlow.rules.combat_enabled and weapon_drawn and has_equipped_shield():
		target = &"Block"
	elif _is_crouching:
		target = &"Crouch"
	elif weapon_drawn:
		# Keep the guarded upper-body pose through the complete locomotion cycle.
		# Draw/sheath and attack actions remain protected by the early return above.
		target = &"CombatWalk" if horizontal_speed > 0.2 else &"CombatIdle"
	elif horizontal_speed > 5.0:
		target = &"Run"
	elif horizontal_speed > 0.2:
		target = &"Walk"
	if target != _active_animation and _animator.has_animation(target):
		_animator.play(target, 0.16)
		_active_animation = target
	if target in [&"Walk", &"Run", &"Crouch", &"CombatWalk"] and _animator.has_animation(target):
		_animator.speed_scale = locomotion_animation_speed_scale(
			target, horizontal_speed, _animator.get_animation(target).length)
	else:
		_animator.speed_scale = 1.0

static func locomotion_animation_speed_scale(animation_name: StringName, speed: float, clip_length: float) -> float:
	var stride := WALK_STRIDE_METERS
	if animation_name == &"Run":
		stride = RUN_STRIDE_METERS
	elif animation_name == &"Crouch":
		stride = CROUCH_STRIDE_METERS
	return clampf(maxf(0.0, speed) * maxf(0.01, clip_length) / stride, 0.60, 1.85)

func _play_action_animation(animation_name: StringName, duration: float) -> void:
	if _animator == null or not _animator.has_animation(animation_name):
		return
	_animator.speed_scale = 1.0
	_animator.play(animation_name, 0.08)
	_active_animation = animation_name
	_action_animation_time = duration

func _update_camera(delta := 0.0) -> void:
	# CameraPivot is top-level, so player facing never compounds camera yaw.
	var target_height := MOUNT_CAMERA_HEIGHT if mounted_horse else _camera_height
	var target_boom := MOUNT_CAMERA_BOOM_LENGTH if mounted_horse else FOOT_CAMERA_BOOM_LENGTH
	if delta > 0.0:
		_camera_effective_height = move_toward(_camera_effective_height, target_height, CAMERA_HEIGHT_TRANSITION_SPEED * delta)
		_camera_effective_boom_length = move_toward(_camera_effective_boom_length, target_boom, CAMERA_BOOM_TRANSITION_SPEED * delta)
	else:
		# Restore/editor diagnostics call without a timestep. Keep their current
		# transition state but still place the top-level pivot at the restored actor.
		_camera_effective_height = clampf(_camera_effective_height, STANDING_CAMERA_HEIGHT, MOUNT_CAMERA_HEIGHT)
	_camera_pivot.global_position = global_position + Vector3.UP * _camera_effective_height
	_camera_pivot.rotation = Vector3(pitch, yaw, 0.0)
	_camera_boom.spring_length = _camera_effective_boom_length

func _update_crouch_state(delta: float) -> void:
	var requested := mounted_horse == null and Input.is_action_pressed("crouch")
	if not requested and _is_crouching and not _can_stand():
		requested = true
	_set_crouching(requested)
	var target_height := CROUCH_CAMERA_HEIGHT if _is_crouching else STANDING_CAMERA_HEIGHT
	_camera_height = move_toward(_camera_height, target_height, 3.4 * delta)

func _set_crouching(value: bool) -> void:
	if _is_crouching == value:
		return
	_is_crouching = value
	if _body_collision == null:
		return
	var capsule := _body_collision.shape as CapsuleShape3D
	if capsule == null:
		return
	var height := CROUCH_CAPSULE_HEIGHT if value else STANDING_CAPSULE_HEIGHT
	capsule.height = height
	_body_collision.position.y = height * 0.5

func _can_stand() -> bool:
	if not is_inside_tree() or get_world_3d() == null:
		return true
	# Query only the volume added above the crouched capsule. Re-querying the
	# whole standing capsule can overlap sloped ground at the feet and leave the
	# player incorrectly locked in crouch outdoors.
	var headroom := BoxShape3D.new()
	var added_height := STANDING_CAPSULE_HEIGHT - CROUCH_CAPSULE_HEIGHT
	headroom.size = Vector3(0.74, added_height, 0.74)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = headroom
	query.transform = Transform3D(global_transform.basis, global_position + Vector3.UP * (CROUCH_CAPSULE_HEIGHT + added_height * 0.5))
	query.exclude = [get_rid()]
	query.collision_mask = collision_mask
	query.collide_with_areas = false
	query.collide_with_bodies = true
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()

func is_crouching() -> bool:
	return _is_crouching

func _align_to_mounted_horse() -> void:
	if mounted_horse == null:
		return
	# Consume the authored saddle transform as one contract. The CharacterBody
	# keeps an upright capsule/yaw, while the visible mounted gait supplies the
	# anatomical pitch and posting motion around this exact animated seat origin.
	var seat_transform := mounted_horse.get_rider_transform()
	global_position = seat_transform.origin
	rotation.y = mounted_horse.get_body_rotation_y()

func _mounted_contact_contract_failure(horse: HorseController) -> String:
	if horse == null or horse.definition == null:
		return "Mount definition is missing."
	if not horse.mount_contact_contract_ready():
		var metadata_failure := horse.contact_contract_failure_reason()
		return metadata_failure if not metadata_failure.is_empty() else "Required horse contact markers are missing."
	if _skeleton == null or _visual == null:
		return "Player skeleton is unavailable."
	if not _resolve_rider_contact_markers(horse.definition):
		return "Player rig is missing one or more authored rider contact markers."
	var contract := horse.contact_contract()
	var exact := {
		"max_rein_grip_error_m": MOUNTED_REIN_GRIP_TOLERANCE_M,
		"max_stirrup_sole_error_m": MOUNTED_STIRRUP_SOLE_TOLERANCE_M,
		"max_pelvis_seat_error_m": MOUNTED_PELVIS_SEAT_TOLERANCE_M,
		"min_thigh_saddle_clearance_m": MOUNTED_MIN_THIGH_CLEARANCE_M,
		"max_thigh_saddle_clearance_m": MOUNTED_MAX_THIGH_CLEARANCE_M,
	}
	for key in exact:
		if not contract.has(key) or absf(float(contract[key]) - float(exact[key])) > 0.000001:
			return "Horse contact limits do not match the runtime acceptance contract."
	return ""

func _resolve_rider_contact_markers(definition: MountDefinition) -> bool:
	_rider_contact_markers.clear()
	for marker_name in [
		definition.rider_grip_left_marker,
		definition.rider_grip_right_marker,
		definition.rider_sole_left_marker,
		definition.rider_sole_right_marker,
		definition.rider_pelvis_seat_marker,
		definition.rider_inner_thigh_left_marker,
		definition.rider_inner_thigh_right_marker,
	]:
		var marker := _visual.find_child(str(marker_name), true, false) as Node3D
		if marker == null:
			return false
		_rider_contact_markers[marker_name] = marker
	return true

func _rider_marker(marker_name: StringName) -> Node3D:
	return _rider_contact_markers.get(marker_name) as Node3D

func _mounted_contact_nodes_ready(horse: HorseController) -> bool:
	if horse == null or horse.definition == null or _skeleton == null:
		return false
	if not horse.mount_contact_contract_ready():
		return false
	for marker_name in [
		horse.definition.rider_grip_left_marker,
		horse.definition.rider_grip_right_marker,
		horse.definition.rider_sole_left_marker,
		horse.definition.rider_sole_right_marker,
		horse.definition.rider_pelvis_seat_marker,
		horse.definition.rider_inner_thigh_left_marker,
		horse.definition.rider_inner_thigh_right_marker,
	]:
		if not is_instance_valid(_rider_marker(marker_name)):
			return false
	return true

func _mounted_contact_errors_within_limits(errors: Dictionary) -> bool:
	for required in [
		"rein_left", "rein_right", "stirrup_left", "stirrup_right",
		"pelvis_seat", "thigh_left_clearance", "thigh_right_clearance",
	]:
		if not errors.has(required):
			return false
		var measured := float(errors[required])
		if is_nan(measured) or is_inf(measured):
			return false
	return (
		float(errors["rein_left"]) <= MOUNTED_REIN_GRIP_TOLERANCE_M
		and float(errors["rein_right"]) <= MOUNTED_REIN_GRIP_TOLERANCE_M
		and float(errors["stirrup_left"]) <= MOUNTED_STIRRUP_SOLE_TOLERANCE_M
		and float(errors["stirrup_right"]) <= MOUNTED_STIRRUP_SOLE_TOLERANCE_M
		and float(errors["pelvis_seat"]) <= MOUNTED_PELVIS_SEAT_TOLERANCE_M
		and float(errors["thigh_left_clearance"]) >= MOUNTED_MIN_THIGH_CLEARANCE_M
		and float(errors["thigh_left_clearance"]) <= MOUNTED_MAX_THIGH_CLEARANCE_M
		and float(errors["thigh_right_clearance"]) >= MOUNTED_MIN_THIGH_CLEARANCE_M
		and float(errors["thigh_right_clearance"]) <= MOUNTED_MAX_THIGH_CLEARANCE_M
	)

func _abort_mounted_contact_failure() -> void:
	if mounted_horse == null:
		return
	var horse := mounted_horse
	horse.brake_for_dismount()
	horse.ensure_mount_visual_visible()
	_ensure_mounted_rider_visible()
	push_error("Mounted contact watchdog failed: %s geometry=%s" % [
		JSON.stringify(mounted_attachment_errors()), JSON.stringify(_mounted_contact_diagnostics())
	])
	GameFlow.show_notice("Mounted contact became unsafe; returning you to the ground.")
	if not dismount(true):
		_restore_rejected_mount(horse, "Forced mounted-contact dismount could not resolve a safe position.")

func _abort_mounted_visibility_failure() -> void:
	if mounted_horse == null:
		return
	var horse := mounted_horse
	horse.brake_for_dismount()
	horse.ensure_mount_visual_visible()
	_ensure_mounted_rider_visible()
	GameFlow.show_notice("The rider model became unavailable; returning you to the ground.")
	if not dismount(true):
		_restore_rejected_mount(horse, "Forced mounted-visibility dismount could not resolve a safe position.")

func _restore_rejected_mount(horse: HorseController, reason: String) -> void:
	# This path runs before a successful mounted_changed(true) emission. Restore
	# the complete on-foot state without ever hiding either actor.
	mounted_horse = null
	_set_mount_camera_exclusion(null)
	horse.brake_for_dismount()
	horse.set_rider(null)
	horse.ensure_mount_visual_visible()
	if _pre_mount_grounded_transform_valid:
		global_transform = _pre_mount_grounded_transform
	if _visual:
		_visual.position = _pre_mount_visual_position
		_visual.force_update_transform()
	if _skeleton:
		_skeleton.clear_bones_global_pose_override()
		_skeleton.force_update_all_bone_transforms()
	velocity = Vector3.ZERO
	_ensure_mounted_rider_visible()
	_set_combat_gear_visible(weapon_drawn and GameFlow.rules.combat_enabled)
	if _animator and _animator.has_animation(&"Idle"):
		_animator.speed_scale = 1.0
		_animator.play(&"Idle", 0.12)
		_active_animation = &"Idle"
	if _body_collision:
		_body_collision.set_deferred("disabled", false)
	_rider_contact_markers.clear()
	_mounted_contact_breach_frames = 0
	_mounted_pose_sample_grace_frames = 0
	_pre_mount_grounded_transform_valid = false
	push_error(reason)
	GameFlow.show_notice("The mount was stopped because rider contact was unsafe.")

func mounted_attachment_errors() -> Dictionary:
	# Measure exported anatomical contact nodes, never wrist/ankle bone origins.
	if mounted_horse == null or not _mounted_contact_nodes_ready(mounted_horse):
		return {}
	var definition := mounted_horse.definition
	var distance_bindings := {
		"rein_left": [definition.rider_grip_left_marker, definition.rein_hand_left_marker],
		"rein_right": [definition.rider_grip_right_marker, definition.rein_hand_right_marker],
		"stirrup_left": [definition.rider_sole_left_marker, definition.stirrup_foot_left_marker],
		"stirrup_right": [definition.rider_sole_right_marker, definition.stirrup_foot_right_marker],
		"pelvis_seat": [definition.rider_pelvis_seat_marker, definition.saddle_seat_contact_marker],
	}
	var errors: Dictionary = {}
	for label in distance_bindings:
		var binding: Array = distance_bindings[label]
		var rider_marker := _rider_marker(binding[0])
		var horse_marker := mounted_horse.get_contact_marker(binding[1])
		if rider_marker == null or horse_marker == null:
			return {}
		errors[label] = rider_marker.global_position.distance_to(horse_marker.global_position)
	var thigh_bindings := {
		"thigh_left_clearance": [definition.rider_inner_thigh_left_marker, definition.saddle_thigh_left_marker],
		"thigh_right_clearance": [definition.rider_inner_thigh_right_marker, definition.saddle_thigh_right_marker],
	}
	for label in thigh_bindings:
		var binding: Array = thigh_bindings[label]
		var rider_marker := _rider_marker(binding[0])
		var horse_marker := mounted_horse.get_contact_marker(binding[1])
		var outward := mounted_horse.get_contact_marker_outward_axis(binding[1])
		if rider_marker == null or horse_marker == null or outward.length_squared() < 0.99:
			return {}
		errors[label] = (rider_marker.global_position - horse_marker.global_position).dot(outward)
	return errors

func _mounted_contact_diagnostics() -> Dictionary:
	# Failure-only telemetry records target deltas without weakening or mutating
	# the seven-value acceptance contract used by runtime and capture QA.
	if mounted_horse == null or not _mounted_contact_nodes_ready(mounted_horse):
		return {}
	var definition := mounted_horse.definition
	var bindings := {
		"rein_left": [definition.rider_grip_left_marker, definition.rein_hand_left_marker],
		"rein_right": [definition.rider_grip_right_marker, definition.rein_hand_right_marker],
		"stirrup_left": [definition.rider_sole_left_marker, definition.stirrup_foot_left_marker],
		"stirrup_right": [definition.rider_sole_right_marker, definition.stirrup_foot_right_marker],
		"pelvis_seat": [definition.rider_pelvis_seat_marker, definition.saddle_seat_contact_marker],
	}
	var diagnostics := {
		"visual_position": [_visual.position.x, _visual.position.y, _visual.position.z],
	}
	for label in bindings:
		var binding: Array = bindings[label]
		var rider_marker := _rider_marker(binding[0])
		var horse_marker := mounted_horse.get_contact_marker(binding[1])
		if rider_marker == null or horse_marker == null:
			continue
		var delta := horse_marker.global_position - rider_marker.global_position
		diagnostics[label] = [delta.x, delta.y, delta.z]
		diagnostics[label + "_node"] = "%s/%s" % [
			rider_marker.get_class(),
			rider_marker.get_parent().get_class() if rider_marker.get_parent() else "none",
		]
	return diagnostics

func _solve_mounted_contact_pose() -> bool:
	if mounted_horse == null or not _mounted_contact_nodes_ready(mounted_horse):
		return false
	# The exported Ride clips and horse contact markers are co-authored. Preserve
	# that animation when it already passes; late IK is a recovery layer, never a
	# mandatory distortion applied to a valid seated pose.
	var authored := mounted_attachment_errors()
	if _mounted_contact_errors_within_limits(authored):
		return true
	# The ride clips already keep hands, soles and thighs at their authored
	# contacts. Correct only the visible rider origin to the saddle pelvis marker;
	# moving the deprecated bone-override chains distorted otherwise-valid limbs.
	_correct_mounted_pelvis_contact()
	return _mounted_contact_errors_within_limits(mounted_attachment_errors())

func _run_mounted_contact_solver_pass() -> void:
	_correct_mounted_pelvis_contact()
	_correct_mounted_thigh_clearance()
	var definition := mounted_horse.definition
	# Legs are solved before arms so pelvis/thigh corrections cannot invalidate
	# already-finalized sole placement. Grip chains are the last operation.
	var chains := [
		[&"thigh_l", &"calf_l", &"foot_l", definition.rider_sole_left_marker, definition.stirrup_foot_left_marker],
		[&"thigh_r", &"calf_r", &"foot_r", definition.rider_sole_right_marker, definition.stirrup_foot_right_marker],
		[&"upperarm_l", &"lowerarm_l", &"hand_l", definition.rider_grip_left_marker, definition.rein_hand_left_marker],
		[&"upperarm_r", &"lowerarm_r", &"hand_r", definition.rider_grip_right_marker, definition.rein_hand_right_marker],
	]
	var current_errors := mounted_attachment_errors()
	for chain_value in chains:
		var chain: Array = chain_value
		var contact_label := ""
		var contact_limit := 0.0
		if chain[3] == definition.rider_sole_left_marker:
			contact_label = "stirrup_left"
			contact_limit = MOUNTED_STIRRUP_SOLE_TOLERANCE_M
		elif chain[3] == definition.rider_sole_right_marker:
			contact_label = "stirrup_right"
			contact_limit = MOUNTED_STIRRUP_SOLE_TOLERANCE_M
		elif chain[3] == definition.rider_grip_left_marker:
			contact_label = "rein_left"
			contact_limit = MOUNTED_REIN_GRIP_TOLERANCE_M
		else:
			contact_label = "rein_right"
			contact_limit = MOUNTED_REIN_GRIP_TOLERANCE_M
		if current_errors.has(contact_label) and float(current_errors[contact_label]) <= contact_limit:
			continue
		var root_index := _skeleton.find_bone(chain[0])
		var middle_index := _skeleton.find_bone(chain[1])
		var tip_index := _skeleton.find_bone(chain[2])
		var rider_marker := _rider_marker(chain[3])
		var target_marker := mounted_horse.get_contact_marker(chain[4])
		if root_index < 0 or middle_index < 0 or tip_index < 0 or rider_marker == null or target_marker == null:
			continue
		var target := _skeleton.global_transform.affine_inverse() * target_marker.global_position
		_solve_two_bone_contact(root_index, middle_index, rider_marker, target)
		current_errors = mounted_attachment_errors()
	_skeleton.force_update_all_bone_transforms()

func _correct_mounted_pelvis_contact() -> void:
	var rider_marker := _rider_marker(mounted_horse.definition.rider_pelvis_seat_marker)
	var saddle_marker := mounted_horse.get_contact_marker(mounted_horse.definition.saddle_seat_contact_marker)
	if _visual == null or rider_marker == null or saddle_marker == null:
		return
	var world_delta := saddle_marker.global_position - rider_marker.global_position
	if world_delta.length() <= MOUNTED_PELVIS_SEAT_TOLERANCE_M:
		return
	if world_delta.length() > MOUNTED_PELVIS_MAX_STEP_M:
		world_delta = world_delta.normalized() * MOUNTED_PELVIS_MAX_STEP_M
	_visual.position += global_transform.basis.inverse() * world_delta
	_visual.force_update_transform()
	_skeleton.force_update_all_bone_transforms()
	_refresh_rider_contact_marker_transforms()

func _correct_mounted_thigh_clearance() -> void:
	var midpoint := (MOUNTED_MIN_THIGH_CLEARANCE_M + MOUNTED_MAX_THIGH_CLEARANCE_M) * 0.5
	var bindings := [
		[&"thigh_l", mounted_horse.definition.rider_inner_thigh_left_marker, mounted_horse.definition.saddle_thigh_left_marker, "thigh_left_clearance"],
		[&"thigh_r", mounted_horse.definition.rider_inner_thigh_right_marker, mounted_horse.definition.saddle_thigh_right_marker, "thigh_right_clearance"],
	]
	var current_errors := mounted_attachment_errors()
	for binding_value in bindings:
		var binding: Array = binding_value
		var contact_label: String = binding[3]
		if current_errors.has(contact_label):
			var clearance := float(current_errors[contact_label])
			if clearance >= MOUNTED_MIN_THIGH_CLEARANCE_M and clearance <= MOUNTED_MAX_THIGH_CLEARANCE_M:
				continue
		var thigh_index := _skeleton.find_bone(binding[0])
		var rider_marker := _rider_marker(binding[1])
		var saddle_marker := mounted_horse.get_contact_marker(binding[2])
		var outward := mounted_horse.get_contact_marker_outward_axis(binding[2])
		if thigh_index < 0 or rider_marker == null or saddle_marker == null or outward.length_squared() < 0.99:
			continue
		var target_world := saddle_marker.global_position + outward * midpoint
		var target_local := _skeleton.global_transform.affine_inverse() * target_world
		_rotate_chain_joint_toward(thigh_index, rider_marker, target_local)

func _solve_two_bone_contact(root_index: int, middle_index: int, rider_marker: Node3D, target: Vector3) -> void:
	# CCD measures the authored grip/sole marker after every rotation, preserving
	# bone lengths and contact offsets instead of pretending the wrist is a palm.
	for _iteration in MOUNTED_CONTACT_SOLVER_ITERATIONS:
		var contact_position := _skeleton.global_transform.affine_inverse() * rider_marker.global_position
		if contact_position.distance_to(target) <= MOUNTED_CONTACT_SOLVER_EPSILON_M:
			break
		_rotate_chain_joint_toward(middle_index, rider_marker, target)
		_rotate_chain_joint_toward(root_index, rider_marker, target)

func _rotate_chain_joint_toward(joint_index: int, rider_marker: Node3D, target: Vector3) -> void:
	var joint_pose := _skeleton.get_bone_global_pose(joint_index)
	var contact_position := _skeleton.global_transform.affine_inverse() * rider_marker.global_position
	var current_direction := contact_position - joint_pose.origin
	var target_direction := target - joint_pose.origin
	if current_direction.length_squared() <= 0.0000001 or target_direction.length_squared() <= 0.0000001:
		return
	var correction := shortest_arc_rotation(
		current_direction, target_direction, MOUNTED_CONTACT_MAX_STEP_RADIANS
	)
	joint_pose.basis = Basis(correction) * joint_pose.basis
	_skeleton.set_bone_global_pose_override(joint_index, joint_pose, 1.0, true)
	_skeleton.force_update_all_bone_transforms()
	_refresh_rider_contact_marker_transforms()

func _refresh_rider_contact_marker_transforms() -> void:
	# Imported GLTF marker nodes sit below BoneAttachment3D parents. Skeleton3D's
	# force update does not synchronously flush those Node3D transforms, yet mount
	# acceptance runs in the same frame. Flush both levels before remeasurement.
	for marker_value in _rider_contact_markers.values():
		var marker := marker_value as Node3D
		if marker == null:
			continue
		var attachment := marker.get_parent() as Node3D
		if attachment:
			attachment.force_update_transform()
		marker.force_update_transform()

static func shortest_arc_rotation(from_vector: Vector3, to_vector: Vector3, maximum_angle: float) -> Quaternion:
	var source := from_vector.normalized()
	var target := to_vector.normalized()
	var cosine := clampf(source.dot(target), -1.0, 1.0)
	if cosine >= 0.999999:
		return Quaternion.IDENTITY
	var axis := source.cross(target)
	if axis.length_squared() <= 0.0000001:
		axis = source.cross(Vector3.UP)
		if axis.length_squared() <= 0.0000001:
			axis = source.cross(Vector3.RIGHT)
	var angle := minf(acos(cosine), maxf(0.0, maximum_angle))
	return Quaternion(axis.normalized(), angle)

func _find_safe_dismount(horse: HorseController) -> Dictionary:
	if not is_inside_tree() or get_world_3d() == null or _body_collision == null or _body_collision.shape == null:
		return {"ok": false}
	var space := get_world_3d().direct_space_state
	for raw_candidate in horse.get_dismount_candidates():
		var candidate: Vector3 = raw_candidate
		var ray := PhysicsRayQueryParameters3D.create(
			candidate + Vector3.UP * DISMOUNT_GROUND_RAY_HEIGHT,
			candidate + Vector3.DOWN * DISMOUNT_GROUND_RAY_DEPTH
		)
		ray.exclude = [get_rid(), horse.get_body_rid()]
		ray.collision_mask = collision_mask
		ray.collide_with_areas = false
		ray.collide_with_bodies = true
		var ground := space.intersect_ray(ray)
		if ground.is_empty():
			continue
		var normal: Vector3 = ground.get("normal", Vector3.UP)
		if normal.dot(Vector3.UP) < cos(floor_max_angle):
			continue
		var root_position: Vector3 = ground.get("position", candidate) + Vector3.UP * DISMOUNT_FLOOR_CLEARANCE
		var clearance := PhysicsShapeQueryParameters3D.new()
		clearance.shape = _body_collision.shape
		clearance.transform = Transform3D(Basis(Vector3.UP, horse.get_body_rotation_y()), root_position + Vector3.UP * STANDING_CAPSULE_HEIGHT * 0.5)
		clearance.collision_mask = collision_mask
		clearance.collide_with_areas = false
		clearance.collide_with_bodies = true
		clearance.margin = 0.025
		clearance.exclude = [get_rid(), horse.get_body_rid()]
		if space.intersect_shape(clearance, 1).is_empty():
			return {"ok": true, "position": root_position}
	return {"ok": false}

func _set_mount_camera_exclusion(horse: HorseController) -> void:
	if _camera_boom == null:
		return
	if _mount_camera_rid.is_valid():
		_camera_boom.remove_excluded_object(_mount_camera_rid)
		_mount_camera_rid = RID()
	if horse:
		_mount_camera_rid = horse.get_body_rid()
		if _mount_camera_rid.is_valid():
			_camera_boom.add_excluded_object(_mount_camera_rid)

func _update_mounted_animation(force := false) -> void:
	if mounted_horse == null or _animator == null:
		return
	var moving := mounted_horse.horizontal_speed() > 0.35
	var target := mounted_animation_for_gait(moving, mounted_horse.selected_gait, mounted_horse.is_backing_up())
	if not _animator.has_animation(target):
		push_error("Player rig lost required mounted animation: %s" % target)
		return
	_skeleton.clear_bones_global_pose_override()
	_skeleton.force_update_all_bone_transforms()
	if force or _animator.current_animation != target:
		# The first saddle pose and deterministic production capture must not be
		# measured halfway through a standing-Idle crossfade. Runtime gait changes
		# retain their authored 0.12 s blend.
		_animator.play(target, 0.0 if force else 0.12)
		_active_animation = target
	if force:
		_mounted_pose_sample_grace_frames = 2
	var horse_sync := mounted_horse.rider_animation_sync_state()
	if bool(horse_sync.get("valid", false)):
		var rider_animation := _animator.get_animation(target)
		var rider_length := rider_animation.length
		var normalized_phase := float(horse_sync.get("normalized_phase", 0.0))
		var normalized_rate := float(horse_sync.get("normalized_rate", 0.0))
		_animator.speed_scale = synchronized_animation_speed_scale(normalized_rate, rider_length)
		# Lock normalized phase as well as rate. Horse and rider clips have
		# intentionally different authored durations, so matching speed_scale alone
		# would still let rein hands and posting motion drift away from hoof beats.
		_animator.seek(normalized_phase * rider_length, true)
	else:
		_animator.speed_scale = 1.0
		_animator.advance(0.0)
	# The controller's late process lane performs the single contact measurement
	# after this phase synchronization; do not solve twice from different samples.

static func mounted_animation_for_gait(moving: bool, gait: int, reversing := false) -> StringName:
	if not moving:
		return &"RideIdle"
	if reversing:
		return &"RideWalk"
	match gait:
		HorseController.Gait.GALLOP:
			return &"RideGallop"
		HorseController.Gait.TROT:
			return &"RideTrot"
		_:
			return &"RideWalk"

static func synchronized_animation_speed_scale(source_normalized_rate: float, target_length: float) -> float:
	return maxf(0.0, source_normalized_rate) * maxf(0.0, target_length)

static func normalized_phase_distance(first: float, second: float) -> float:
	var difference := absf(fposmod(first, 1.0) - fposmod(second, 1.0))
	return minf(difference, 1.0 - difference)

func _has_required_mounted_animations() -> bool:
	if _animator == null:
		return false
	for animation_name in REQUIRED_MOUNTED_ANIMATIONS:
		if not _animator.has_animation(animation_name):
			return false
	return true

func _ensure_mounted_rider_visible() -> void:
	# Restore every visibility ancestor used by the real player model. Never
	# reveal sword/shield geometry here: mounted combat is outside this release.
	visible = true
	if _visual == null:
		return
	_visual.visible = true
	for node in _visual.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null or _is_combat_gear_name(str(mesh.name).to_lower()):
			continue
		mesh.visible = true

func mounted_rider_visual_ready() -> bool:
	if not visible or _visual == null or not _visual.visible:
		return false
	if is_inside_tree() and not _visual.is_visible_in_tree():
		return false
	for node in _visual.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null or _is_combat_gear_name(str(mesh.name).to_lower()):
			continue
		if mesh.visible and (not is_inside_tree() or mesh.is_visible_in_tree()):
			return true
	return false

func _build_body() -> void:
	_body_collision = CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.42
	shape.height = STANDING_CAPSULE_HEIGHT
	_body_collision.shape = shape
	_body_collision.position.y = STANDING_CAPSULE_HEIGHT * 0.5
	add_child(_body_collision)

func _build_camera() -> void:
	_camera_pivot = Node3D.new()
	_camera_pivot.name = "CameraPivot"
	add_child(_camera_pivot)
	_camera_pivot.top_level = true
	_camera_boom = SpringArm3D.new()
	_camera_boom.name = "CameraBoom"
	_camera_boom.spring_length = FOOT_CAMERA_BOOM_LENGTH
	_camera_boom.margin = 0.18
	_camera_pivot.add_child(_camera_boom)
	_camera = Camera3D.new()
	_camera.name = "PlayerCamera"
	_camera.fov = 62.0
	_camera.position = Vector3(0.65, 0.15, 0.0)
	_camera.current = true
	_camera_boom.add_child(_camera)
	_camera_boom.add_excluded_object(get_rid())
	_interaction_ray = RayCast3D.new()
	# Ray begins at the camera behind the boom, so it must cross the actor and the
	# complete policy reach, including an open door slab displaced from its root.
	_interaction_ray.target_position = Vector3(0.0, 0.0, -INTERACTION_RAY_LENGTH)
	_interaction_ray.collide_with_areas = true
	_interaction_ray.collide_with_bodies = true
	_interaction_ray.add_exception_rid(get_rid())
	_camera.add_child(_interaction_ray)
	_surface_ray = RayCast3D.new()
	_surface_ray.name = "FootstepSurfaceRay"
	_surface_ray.target_position = Vector3(0.0, -1.6, 0.0)
	_surface_ray.collide_with_areas = false
	_surface_ray.collide_with_bodies = true
	_surface_ray.add_exception_rid(get_rid())
	add_child(_surface_ray)

func _load_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "CharacterVisual"
	# MPFB faces +Z while the controller's forward direction is -Z.
	_visual.rotation.y = PI
	add_child(_visual)
	var path := "res://assets/characters/player.glb"
	if ResourceLoader.exists(path):
		var scene: PackedScene = load(path)
		var model := scene.instantiate()
		_visual.add_child(model)
		_apply_character_materials(model)
		_configure_model_lods(model)
		_animator = model.find_child("AnimationPlayer", true, false) as AnimationPlayer
		var skeletons := model.find_children("*", "Skeleton3D", true, false)
		_skeleton = skeletons[0] as Skeleton3D if not skeletons.is_empty() else null
		if _skeleton == null:
			push_error("Player GLB has no Skeleton3D for mounted contact correction")
		if _animator:
			for animation_name in LOOPING_PLAYER_ANIMATIONS:
				if _animator.has_animation(animation_name):
					_animator.get_animation(animation_name).loop_mode = Animation.LOOP_LINEAR
			_update_visual_animation()
		_set_combat_gear_visible(weapon_drawn and GameFlow.rules.combat_enabled)
	else:
		push_warning("Realistic player asset is not prepared yet: %s" % path)

func _set_combat_gear_visible(value: bool) -> void:
	if _visual == null:
		return
	for node in _visual.find_children("*", "GeometryInstance3D", true, false):
		var lowered := str(node.name).to_lower()
		if _is_sword_gear_name(lowered):
			(node as GeometryInstance3D).visible = value and has_equipped_weapon()
		elif _is_shield_gear_name(lowered):
			(node as GeometryInstance3D).visible = value and has_equipped_shield()

static func _is_combat_gear_name(lowered: String) -> bool:
	return _is_sword_gear_name(lowered) or _is_shield_gear_name(lowered)

static func _is_sword_gear_name(lowered: String) -> bool:
	return any_token(lowered, ["sword", "crossguard", "antique_estoc", "estoc"])

static func _is_shield_gear_name(lowered: String) -> bool:
	return lowered.contains("shield")

static func is_player_skin_surface_identity(mesh_name: String, material_name := "") -> bool:
	var lowered_mesh := mesh_name.to_lower()
	var lowered_material := material_name.to_lower()
	# Current MPFB exports end in ``_player_body``.  The second suffix covers
	# the equivalent deterministic part-index name should Blender retain the
	# source object simply as ``Body``.  Material identity is a final import-safe
	# fallback; clothing materials deliberately begin ``player_body.`` too, so
	# only the exact photographed body material is accepted.
	return (
		lowered_mesh.ends_with("_player_body")
		or lowered_mesh.ends_with("_player_00_body")
		or lowered_material == "player_body.body"
	)

static func sanitize_player_skin_material(material: BaseMaterial3D) -> void:
	# Current player.glb audit: skin normal is solid RGB(0,0,0), and its packed
	# ORM is solid RGB(255,0,255), so the roughness channel is zero everywhere.
	# Preserve the processed photographed albedo exactly; remove only those
	# proven-invalid auxiliary maps and bound the remaining scalar response.
	material.albedo_color = Color.WHITE
	material.normal_texture = null
	material.normal_enabled = false
	material.roughness_texture = null
	material.metallic_texture = null
	material.metallic = 0.0
	material.metallic_specular = 0.18
	material.roughness = 0.86
	material.subsurf_scatter_enabled = true
	material.subsurf_scatter_skin_mode = true
	material.subsurf_scatter_strength = 0.012

func _apply_character_materials(model: Node) -> void:
	# Preserve the exporter's real skin, hair, wool and oak textures.  The former
	# one-size procedural shader discarded those maps, turning the face into a
	# wax mannequin and the tunic into a flat repeating green grid.
	var skin_override_count := 0
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var instance := node as MeshInstance3D
		if instance.mesh == null:
			continue
		var lowered := str(instance.name).to_lower()
		for surface in instance.mesh.get_surface_count():
			var source := instance.get_active_material(surface) as BaseMaterial3D
			if source == null:
				continue
			var material := source.duplicate() as BaseMaterial3D
			var is_skin_surface := is_player_skin_surface_identity(lowered, str(source.resource_name))
			if is_skin_surface:
				sanitize_player_skin_material(material)
				skin_override_count += 1
			elif lowered.contains("mycenaean"):
				material.albedo_color = Color(0.90, 0.96, 0.86, 1.0)
				material.roughness = 0.91
			elif lowered.contains("viking"):
				# Preserve the CC0 set's authored mail, layered cloth, belt and
				# leather maps instead of flattening them to a single green tint.
				material.albedo_color = Color(0.92, 0.92, 0.92, 1.0)
				material.roughness = 0.78
			elif lowered.contains("ponytail") or lowered.contains("braid") or lowered.contains("hair"):
				# Preserve the exporter's chestnut fibre texture and restrained
				# sheen; a very matte override erased close-crop strand contrast.
				material.roughness = 0.76
				material.metallic = 0.0
			elif lowered.contains("shield_iron") or lowered.contains("sword") or lowered.contains("estoc"):
				# Textured exporter materials already contain the authored forged-metal
				# response and should not be flattened by a bright runtime multiplier.
				# Only supply restrained iron values for an untextured fallback surface.
				if material.albedo_texture == null:
					material.albedo_color = Color(0.12, 0.14, 0.16, 1.0)
					material.metallic = 0.72
					material.roughness = 0.48
			instance.set_surface_override_material(surface, material)
			if is_skin_surface:
				var active := instance.get_surface_override_material(surface) as BaseMaterial3D
				if (active == null or active.normal_enabled or
						active.normal_texture != null or active.roughness_texture != null or
						active.metallic_texture != null or active.metallic > 0.001 or
						active.metallic_specular > 0.20 or active.roughness < 0.84 or
						not active.subsurf_scatter_enabled or
						active.subsurf_scatter_strength > 0.015):
					push_error("Player skin material override did not survive runtime assignment on %s" % instance.name)
	if skin_override_count == 0:
		push_error("Player GLB exposes no uniquely identifiable photographed skin surface")

func _ensure_draw_input() -> void:
	if not InputMap.has_action("draw_weapon"):
		InputMap.add_action("draw_weapon")
		var key := InputEventKey.new()
		key.physical_keycode = KEY_X
		InputMap.action_add_event("draw_weapon", key)

func _configure_model_lods(model: Node) -> void:
	# Blend adjacent authored LODs in a narrow band to avoid visible popping.
	for node in model.find_children("*", "GeometryInstance3D", true, false):
		var geometry := node as GeometryInstance3D
		geometry.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		geometry.visibility_range_begin_margin = 3.0
		geometry.visibility_range_end_margin = 3.0
		if geometry.name.begins_with("LOD0_"):
			geometry.visibility_range_begin = 0.0
			geometry.visibility_range_end = 24.0
		elif geometry.name.begins_with("LOD1_"):
			geometry.visibility_range_begin = 20.0
			geometry.visibility_range_end = 52.0
		elif geometry.name.begins_with("LOD2_"):
			geometry.visibility_range_begin = 48.0
			geometry.visibility_range_end = 0.0
