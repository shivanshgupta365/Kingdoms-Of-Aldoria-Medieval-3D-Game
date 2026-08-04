class_name BanditController
extends CharacterBody3D

enum State { PATROL, INVESTIGATE, CHASE, ATTACK, DEAD }

# A four-on-one camp fight needs readable commitments, not four overlapping
# instant damage calls.  One attacker owns the close-combat opening while the
# others hold the ring; its animation telegraphs the strike before the contact
# frame is validated against the live distance and sight ray.
const MELEE_RANGE := 2.1
const ATTACK_WINDUP_SECONDS := 0.34
const GROUP_ATTACK_RESERVATION_SECONDS := 1.05

@export var bandit_id := "bandit"
@export var patrol_points: Array[Vector3] = []
@export var interaction: Interactable

var state := State.PATROL
var health := 85.0
var _patrol_index := 0
var _attack_cooldown := 0.0
var _attack_windup := 0.0
var _attack_reservation := 0.0
var _queued_attack_target: Node3D
var _visual: Node3D
var _looted := false
var _animator: AnimationPlayer
var _active_animation := &""
var _action_animation_time := 0.0
var _agent: NavigationAgent3D
var _investigate_target := Vector3.ZERO
var _investigate_timer := 0.0
var _stagger_timer := 0.0
var _body_collision: CollisionShape3D
var _loot_area: Area3D
var _loot_collision: CollisionShape3D

func _ready() -> void:
	if interaction == null:
		interaction = Interactable.new()
	interaction.maximum_distance = 3.4
	add_to_group("damageable")
	add_to_group("hostile_attackers")
	_agent = NavigationAgent3D.new()
	_agent.name = "BanditNavigationAgent"
	_agent.radius = 0.48
	_agent.path_height_offset = 0.05
	_agent.max_speed = 4.0
	_agent.avoidance_enabled = true
	add_child(_agent)
	_body_collision = CollisionShape3D.new()
	_body_collision.name = "BanditBodyCollision"
	var shape := CapsuleShape3D.new()
	shape.radius = 0.42
	shape.height = 1.8
	_body_collision.shape = shape
	_body_collision.position.y = 0.9
	add_child(_body_collision)
	_build_loot_area()
	_sync_collision_state()
	_load_visual()
	visible = GameFlow.rules.hostile_ai_enabled
	process_mode = Node.PROCESS_MODE_INHERIT if visible else Node.PROCESS_MODE_DISABLED

func _physics_process(delta: float) -> void:
	if state == State.DEAD or not GameFlow.rules.hostile_ai_enabled or GameFlow.player == null:
		return
	_attack_cooldown = maxf(0.0, _attack_cooldown - delta)
	_attack_reservation = maxf(0.0, _attack_reservation - delta)
	var windup_before := _attack_windup
	_attack_windup = maxf(0.0, _attack_windup - delta)
	_action_animation_time = maxf(0.0, _action_animation_time - delta)
	_investigate_timer = maxf(0.0, _investigate_timer - delta)
	_stagger_timer = maxf(0.0, _stagger_timer - delta)
	if windup_before > 0.0 and _attack_windup <= 0.0:
		_resolve_queued_attack()
	var player_offset: Vector3 = GameFlow.player.global_position - global_position
	var distance := player_offset.length()
	var detection_range := _detection_range(player_offset)
	# Range and field of view only make the player a possible target.  A physical
	# sight ray is authoritative for both first detection and close attacks, so a
	# house, ruin wall, or camp prop can support a real stealth approach.
	var player_visible := distance < detection_range and _has_melee_line_of_sight(GameFlow.player)
	var melee_clear := distance < MELEE_RANGE and player_visible
	var owns_attack_opening := melee_clear and (_attack_windup > 0.0 or _can_reserve_group_attack(GameFlow.player))
	if owns_attack_opening:
		state = State.ATTACK
	elif melee_clear:
		# Hold a readable perimeter while another opponent commits.  Continuing to
		# path into the player here causes capsule piling and unavoidable rear hits.
		state = State.CHASE
	elif player_visible:
		state = State.CHASE
		_investigate_target = GameFlow.player.global_position
		_investigate_timer = 5.0
	elif _investigate_timer > 0.0:
		state = State.INVESTIGATE
	else:
		state = State.PATROL
	var desired := Vector3.ZERO
	if _stagger_timer > 0.0:
		desired = Vector3.ZERO
	elif state == State.CHASE and not melee_clear:
		desired = _path_velocity(GameFlow.player.global_position, 4.0)
	elif state == State.INVESTIGATE:
		var search_offset := _investigate_target - global_position
		if search_offset.length() < 1.1:
			_investigate_timer = minf(_investigate_timer, 1.2)
		else:
			desired = _path_velocity(_investigate_target, 2.25)
	elif state == State.PATROL and patrol_points:
		var offset := patrol_points[_patrol_index] - global_position
		if offset.length() < 1.0:
			_patrol_index = (_patrol_index + 1) % patrol_points.size()
		else:
			desired = _path_velocity(patrol_points[_patrol_index], 1.8)
	elif state == State.ATTACK and melee_clear and _attack_cooldown <= 0.0 and _attack_windup <= 0.0:
		_begin_queued_attack(GameFlow.player)
	velocity.x = move_toward(velocity.x, desired.x, 8.0 * delta)
	velocity.z = move_toward(velocity.z, desired.z, 8.0 * delta)
	if desired.length_squared() > 0.0:
		rotation.y = lerp_angle(rotation.y, atan2(-desired.x, -desired.z), 5.0 * delta)
	if not is_on_floor():
		velocity.y -= 19.6 * delta
	move_and_slide()
	_update_visual_animation()

func _begin_queued_attack(target: Node3D) -> void:
	if not is_instance_valid(target) or not _can_reserve_group_attack(target):
		return
	_attack_cooldown = 1.35
	_attack_windup = ATTACK_WINDUP_SECONDS
	_attack_reservation = GROUP_ATTACK_RESERVATION_SECONDS
	_queued_attack_target = target
	_play_action_animation(&"AttackLight", 0.8)

func _resolve_queued_attack() -> void:
	var target := _queued_attack_target
	_queued_attack_target = null
	if state == State.DEAD or _stagger_timer > 0.0 or not is_instance_valid(target):
		return
	var offset: Vector3 = target.global_position - global_position
	if offset.length() >= MELEE_RANGE or not _has_melee_line_of_sight(target):
		return
	target.receive_hit(18.0, offset.normalized(), false)

func _cancel_queued_attack() -> void:
	_attack_windup = 0.0
	_queued_attack_target = null

func _can_reserve_group_attack(target: Node3D) -> bool:
	if not is_instance_valid(target):
		return false
	for candidate in get_tree().get_nodes_in_group("hostile_attackers"):
		if candidate == self or not is_instance_valid(candidate) or candidate is not BanditController:
			continue
		var other := candidate as BanditController
		if other.state != State.DEAD and other._attack_reservation > 0.0:
			return false
	return _preferred_close_attacker(target) == self

func _preferred_close_attacker(target: Node3D) -> BanditController:
	var preferred: BanditController = null
	var preferred_score := INF
	var target_forward := -Basis(Vector3.UP, target.rotation.y).z
	for candidate in get_tree().get_nodes_in_group("hostile_attackers"):
		if not is_instance_valid(candidate) or candidate is not BanditController:
			continue
		var bandit := candidate as BanditController
		if bandit.state == State.DEAD:
			continue
		var offset := bandit.global_position - target.global_position
		offset.y = 0.0
		var distance := offset.length()
		if distance >= MELEE_RANGE or not bandit._has_melee_line_of_sight(target):
			continue
		# Prefer the opponent visibly faced by the player, with distance and id as
		# deterministic tie-breakers. A raised shield therefore answers the one
		# readable commitment instead of receiving an arbitrary rear strike.
		var facing_dot := target_forward.dot(offset.normalized()) if distance > 0.001 else 1.0
		var score := distance + (1.0-facing_dot)*4.0
		if score < preferred_score-0.001 or (is_equal_approx(score,preferred_score) and (preferred == null or bandit.bandit_id < preferred.bandit_id)):
			preferred = bandit
			preferred_score = score
	return preferred

func _has_melee_line_of_sight(target: Node3D) -> bool:
	# Kept as the public regression hook used by existing combat checks.
	return _has_line_of_sight(target)

func _has_line_of_sight(target: Node3D) -> bool:
	if not is_inside_tree() or target == null or not target.is_inside_tree():
		return false
	var visibility_body: Node3D = target
	var visibility_target := target.global_position + Vector3.UP * 1.05
	# A mounted player's movement capsule is disabled, and the saddle root sits
	# above the horse's collision box. A ray aimed at that root can pass completely
	# over the only live physics body and report an empty result. Aim at the ridden
	# horse's torso instead, so cover still occludes the pair while the mounted
	# player remains a physically detectable target.
	if target is PlayerController:
		var mounted_player := target as PlayerController
		if mounted_player.mounted_horse:
			var horse_body := mounted_player.mounted_horse.get_parent() as Node3D
			if horse_body:
				visibility_body = horse_body
				visibility_target = horse_body.global_position + Vector3.UP * 0.90
	var query := PhysicsRayQueryParameters3D.create(
		global_position + Vector3.UP * 1.0,
		visibility_target
	)
	query.exclude = [get_rid()]
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var result := get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		return false
	var collider := result.get("collider") as Node
	if collider == visibility_body or (collider != null and visibility_body.is_ancestor_of(collider)):
		return true
	return false

func _detection_range(player_offset: Vector3) -> float:
	return detection_range_for(GameFlow.player, player_offset, -global_transform.basis.z)

static func detection_range_for(player: Node, player_offset: Vector3, observer_forward: Vector3) -> float:
	var player_speed := 0.0
	if player is CharacterBody3D:
		var body := player as CharacterBody3D
		player_speed = Vector2(body.velocity.x, body.velocity.z).length()
	var crouched := is_player_stealth_crouched(player)
	var range := 18.0
	if crouched:
		range = 7.0 if player_speed > 1.0 else 5.5
	var facing := Vector3(observer_forward.x, 0.0, observer_forward.z).normalized()
	var horizontal_offset := Vector3(player_offset.x, 0.0, player_offset.z).normalized()
	var view_dot := facing.dot(horizontal_offset)
	if view_dot < 0.15:
		range *= 0.62 if crouched else 0.78
	elif view_dot < 0.55:
		range *= 0.84
	return range

static func is_player_stealth_crouched(candidate: Node) -> bool:
	if candidate is not PlayerController:
		return false
	var player := candidate as PlayerController
	# Ctrl/right-stick is the slower-gait command while mounted.  Raw input must
	# never turn a moving horse and rider into a crouched stealth target.
	return player.mounted_horse == null and player.is_crouching()

func _path_velocity(target_position: Vector3, speed: float) -> Vector3:
	_agent.target_position = target_position
	var next_position := target_position
	if not _agent.is_navigation_finished():
		next_position = _agent.get_next_path_position()
	var offset := next_position - global_position
	offset.y = 0.0
	return offset.normalized() * speed if offset.length_squared() > 0.001 else Vector3.ZERO

func receive_hit(amount: float, direction := Vector3.ZERO, heavy := false) -> void:
	if state == State.DEAD:
		return
	_cancel_queued_attack()
	health -= amount
	state = State.INVESTIGATE
	_investigate_target = GameFlow.player.global_position if GameFlow.player else global_position - direction * 5.0
	_investigate_timer = 6.0
	_stagger_timer = 0.62 if heavy else 0.32
	_play_action_animation(&"Hit", 0.45)
	if health <= 0.0:
		state = State.DEAD
		velocity = Vector3.ZERO
		remove_from_group("damageable")
		add_to_group("interactable")
		_sync_collision_state()
		var collapse := create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		collapse.tween_property(self, "rotation:z", deg_to_rad(82.0), 0.65)
		_play_action_animation(&"Death", 2.0)
		GameFlow.show_notice("Bandit defeated%s" % (" with a crushing blow" if heavy else ""))

func get_interaction_prompt(_actor: Node) -> String:
	return "Loot defeated bandit" if state == State.DEAD and not _looted else ""

func get_interaction_definition() -> Interactable:
	if interaction == null:
		interaction = Interactable.new()
	return interaction

func interact(actor: Node) -> void:
	if state != State.DEAD or _looted or not actor is PlayerController:
		return
	# Commit the corpse state only after the inventory accepts its authored token.
	# This keeps a full stack from silently destroying loot while still claiming a
	# successful recovery notice.
	if actor.add_item("bandit_token", 1) != 1:
		return
	_looted = true
	interaction.enabled = false
	remove_from_group("interactable")
	_sync_collision_state()
	actor.gold += 7
	GameFlow.show_notice("Recovered seven crowns and a marked token.")

func serialize_state() -> Dictionary:
	return {
		"id": bandit_id,
		"position": [global_position.x, global_position.y, global_position.z],
		"rotation_y": rotation.y,
		"rotation_z": rotation.z,
		"state": int(state),
		"health": health,
		"looted": _looted,
		"patrol_index": _patrol_index,
		"investigate_target": [_investigate_target.x, _investigate_target.y, _investigate_target.z],
		"investigate_timer": _investigate_timer,
	}

func restore_state(data: Dictionary) -> void:
	global_position = _array_to_vec3(data.get("position", []), global_position)
	rotation.y = float(data.get("rotation_y", rotation.y))
	rotation.z = float(data.get("rotation_z", 0.0))
	health = clampf(float(data.get("health", 85.0)), 0.0, 85.0)
	state = clampi(int(data.get("state", int(State.PATROL))), int(State.PATROL), int(State.DEAD))
	_looted = bool(data.get("looted", false))
	_patrol_index = clampi(int(data.get("patrol_index", 0)), 0, maxi(0, patrol_points.size() - 1))
	_investigate_target = _array_to_vec3(data.get("investigate_target", []), global_position)
	_investigate_timer = maxf(0.0, float(data.get("investigate_timer", 0.0)))
	_attack_cooldown = 0.0
	_attack_reservation = 0.0
	_cancel_queued_attack()
	_stagger_timer = 0.0
	velocity = Vector3.ZERO
	if state == State.DEAD:
		health = 0.0
		remove_from_group("damageable")
		if _looted:
			remove_from_group("interactable")
		else:
			add_to_group("interactable")
		interaction.enabled = not _looted
		rotation.z = float(data.get("rotation_z", deg_to_rad(82.0)))
		if _animator and _animator.has_animation(&"Death"):
			_animator.play(&"Death")
			_animator.seek(_animator.get_animation(&"Death").length, true)
	else:
		remove_from_group("interactable")
		if not is_in_group("damageable"):
			add_to_group("damageable")
		interaction.enabled = true
		rotation.z = 0.0
		_update_visual_animation()
	_sync_collision_state()

func _build_loot_area() -> void:
	# A defeated CharacterBody must stop blocking locomotion immediately, while
	# its visible corpse remains targetable for the authored loot interaction.
	# Keep those responsibilities on separate physics shapes so a fallen bandit
	# can never become an invisible wall on a quest route.
	_loot_area = Area3D.new()
	_loot_area.name = "BanditLootArea"
	_loot_area.monitoring = false
	_loot_area.collision_mask = 0
	add_child(_loot_area)
	_loot_collision = CollisionShape3D.new()
	_loot_collision.name = "BanditLootCollision"
	var shape := CapsuleShape3D.new()
	shape.radius = 0.52
	shape.height = 1.9
	_loot_collision.shape = shape
	_loot_collision.position.y = 0.9
	_loot_area.add_child(_loot_collision)

func _sync_collision_state() -> void:
	var corpse := state == State.DEAD
	if _body_collision:
		_body_collision.set_deferred("disabled", corpse)
	if _agent:
		_agent.avoidance_enabled = not corpse
	if _loot_collision:
		_loot_collision.set_deferred("disabled", not corpse or _looted)

static func _array_to_vec3(value: Variant, fallback: Vector3) -> Vector3:
	if value is Array and value.size() == 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return fallback

func _load_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "BanditVisual"
	_visual.rotation.y = PI
	add_child(_visual)
	var path := "res://assets/characters/bandit.glb"
	if ResourceLoader.exists(path):
		var scene: PackedScene = load(path)
		var model := scene.instantiate()
		_visual.add_child(model)
		_configure_character_lods(model)
		_animator = model.find_child("AnimationPlayer", true, false) as AnimationPlayer
		if _animator:
			for animation_name in [&"Idle", &"Walk", &"Run"]:
				if _animator.has_animation(animation_name):
					_animator.get_animation(animation_name).loop_mode = Animation.LOOP_LINEAR
			_update_visual_animation()
	else:
		push_warning("Realistic bandit asset is not prepared yet")

func _update_visual_animation() -> void:
	if _animator == null or _action_animation_time > 0.0 or state == State.DEAD:
		return
	var speed := Vector2(velocity.x, velocity.z).length()
	var target := &"Idle"
	if speed > 2.7:
		target = &"Run"
	elif speed > 0.2:
		target = &"Walk"
	if target != _active_animation and _animator.has_animation(target):
		_animator.play(target, 0.14)
		_active_animation = target

func _play_action_animation(animation_name: StringName, duration: float) -> void:
	if _animator and _animator.has_animation(animation_name):
		_animator.play(animation_name, 0.08)
		_active_animation = animation_name
		_action_animation_time = duration

func _configure_character_lods(model: Node) -> void:
	for node in model.find_children("*", "GeometryInstance3D", true, false):
		var geometry := node as GeometryInstance3D
		geometry.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		geometry.visibility_range_begin_margin = 3.0
		geometry.visibility_range_end_margin = 3.0
		if geometry.name.begins_with("LOD0_"):
			geometry.visibility_range_end = 24.0
		elif geometry.name.begins_with("LOD1_"):
			geometry.visibility_range_begin = 20.0
			geometry.visibility_range_end = 52.0
		elif geometry.name.begins_with("LOD2_"):
			geometry.visibility_range_begin = 48.0
