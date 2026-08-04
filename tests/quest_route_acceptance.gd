extends Node

const WorldScript = preload("res://scripts/world/world_builder.gd")
const DurationModel = preload("res://scripts/acceptance/quest_duration_model.gd")
const COMBAT_DEFENDER_TOTAL_SECONDS := 90.0
const AUTHORED_ROUTE_POINT_REACH := 0.35

var failures: Array[String] = []
var world: Node3D
var player: PlayerController
var route_agent: NavigationAgent3D
var measured_distance := 0.0
var simulated_seconds := 0.0
var reached_interactions := 0
var player_deaths := 0
var choice_requests := 0
var last_choice_speaker := ""
var last_choice_values: Array[String] = []

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	call_deferred("_run")

func _run() -> void:
	SaveService.clear_mode(ModeRules.GameMode.ADVENTURE)
	QuestService.reset()
	if not GameFlow.choice_requested.is_connected(_on_choice_requested):
		GameFlow.choice_requested.connect(_on_choice_requested)
	WorldClock.restore({"hour":8.0, "day":1, "weather":"clear"})
	GameFlow.start_mode(ModeRules.GameMode.ADVENTURE)
	world = WorldScript.new()
	world.name = "CleanSaveQuestRouteWorld"
	add_child(world)
	for _frame in 75:
		if player == null and world.player != null:
			player = world.player
			player.health_changed.connect(_on_player_health_changed)
		await get_tree().physics_frame
	if player == null:
		_fail("clean-save world did not spawn the production player")
		await _finish()
		return
	# The acceptance navigator only supplies direction input. PlayerController,
	# CharacterBody3D, terrain collision, bridge access, and NavigationServer paths
	# remain authoritative; this driver never writes player.global_position.
	route_agent = NavigationAgent3D.new()
	route_agent.name = "NoTeleportQuestRouteAgent"
	route_agent.radius = 0.48
	route_agent.path_desired_distance = 1.0
	route_agent.target_desired_distance = 2.8
	player.add_child(route_agent)
	await get_tree().physics_frame
	if "--camp-combat-only" in OS.get_cmdline_args():
		await _run_camp_combat_probe()
		await _finish()
		return
	if "--camp-geometry-only" in OS.get_cmdline_args():
		await _run_camp_geometry_probe()
		await _finish()
		return

	for waypoint in DurationModel.REFERENCE_ROUTE:
		if str(waypoint["label"]) == "Clean-save spawn":
			continue
		if str(waypoint["label"]) == "Bandit Ledger":
			await _defeat_camp_defenders()
			if not failures.is_empty():
				break
		var target := _resolve_target(waypoint)
		var reached := await _walk_to_waypoint(waypoint, target)
		if not reached:
			break
		var flag := str(waypoint["flag"])
		if flag.is_empty():
			continue
		if target == null or not target.has_method("interact"):
			_fail("%s has no live interaction target" % waypoint["label"])
			break
		if not await _perform_production_interaction(target, str(waypoint["label"])):
			break
		if not bool(QuestService.flags.get(flag, false)):
			_fail("%s did not record flag %s after physical arrival" % [waypoint["label"], flag])
			break
		reached_interactions += 1

	if failures.is_empty():
		var maud := _npc_by_id("maud")
		var choices_before := choice_requests
		if maud == null or player.global_position.distance_to(maud.global_position) > PlayerController.DEFAULT_INTERACTION_DISTANCE:
			_fail("final judgement was not reached within production interaction distance")
		# The final route waypoint returns only after PlayerController's production ray
		# has acquired Maud. Dispatch E against that exact live target immediately;
		# re-orbiting a shoulder camera a second time can needlessly lose a crowded,
		# narrow target between acquisition and the key press.
		elif player.get("_nearby") != maud:
			_fail("final judgement target changed after production route acquisition")
		elif not await _dispatch_production_interaction(maud, "Maud judgement"):
			pass
		elif choice_requests != choices_before+1 or choice_requests != 1 or last_choice_speaker != "Steward Maud" or last_choice_values != ["Mercy","Justice"]:
			_fail("Maud production interaction did not emit exactly one authored Mercy/Justice choice request")
		else:
			QuestService.choose_outcome(last_choice_values[0])
	if failures.is_empty() and not QuestService.completed:
		_fail("clean-save route reached Maud but did not complete the Mercy outcome")
	var direct_distance := DurationModel.reference_distance_metres()
	if failures.is_empty() and (measured_distance < DurationModel.MINIMUM_AUTHORED_ROUTE_METRES or measured_distance > DurationModel.MAXIMUM_AUTHORED_ROUTE_METRES * 1.35):
		_fail("physical route distance %.1fm is outside the accepted no-teleport envelope" % measured_distance)
	if failures.is_empty() and reached_interactions != DurationModel.interaction_count():
		_fail("physical route reached %d/%d progression interactions" % [reached_interactions, DurationModel.interaction_count()])
	if failures.is_empty() and player_deaths != 0:
		_fail("physical route triggered %d player death/respawn teleports" % player_deaths)

	if failures.is_empty():
		print("ALDORIA_QUEST_ROUTE_PASS distance_m=%.1f authored_direct_m=%.1f simulated_seconds=%.1f stages=13 interactions=%d teleports=0 outcome=%s" % [measured_distance, direct_distance, simulated_seconds, reached_interactions, QuestService.outcome])
	else:
		for failure in failures:
			printerr("FAIL: ", failure)
		printerr("ALDORIA_QUEST_ROUTE_FAIL count=", failures.size(), " distance_m=", measured_distance, " teleports=", player_deaths)
	await _finish()

func _run_camp_geometry_probe() -> void:
	# Focused regression for the visible west-tent entrance. This deliberately
	# stages a fresh player outside the camp only in the diagnostic mode; the full
	# acceptance marker above still requires the complete no-teleport route.
	var ledger := world.get_node_or_null("Bandit Ledger") as Node3D
	var tent_root := world.find_child("Authored open tent collision shell",true,false) as Node3D
	if ledger == null or tent_root == null:
		_fail("camp geometry probe could not find the ledger and west tent shell")
		return
	for candidate in world.bandits:
		var bandit := candidate as BanditController
		bandit.receive_hit(1000.0,Vector3.FORWARD,true)
	player.global_position = tent_root.to_global(Vector3(0.0,-1.15,4.35))
	player.velocity = Vector3.ZERO
	for _frame in 4:
		await get_tree().physics_frame
	var waypoint := {
		"label":"Bandit Ledger",
		"position":Vector2(ledger.global_position.x,ledger.global_position.z),
		"flag":"camp_ledger_read",
		"arrival_radius":2.2,
		"requires_interaction_aim":true,
	}
	var authored_route: Array[Vector3] = world.plan_actor_route(player.global_position,ledger.global_position,route_agent.radius)
	if authored_route.is_empty():
		_fail("open west tent still has no collision-safe route to Bandit Ledger")
		return
	if not await _walk_to_waypoint(waypoint,ledger):
		return
	if player.get("_nearby") != ledger:
		_fail("open west tent route reached the ledger but production interaction aim did not acquire it")
		return
	print("ALDORIA_CAMP_GEOMETRY_PASS entrance=open ledger=reachable route_points=%d teleports=0" % authored_route.size())

func _run_camp_combat_probe() -> void:
	# Reproduce the release route's river-to-camp approach without replaying the
	# preceding investigation. The probe still uses the production player,
	# CharacterBody motion, live AI, delayed sword contacts, block stamina, LOS,
	# and the ordinary ledger route; only the initial diagnostic staging is direct.
	# Stand on the east approach used after the production interaction, not at the
	# landing prop's solid centre.
	var river_start := Vector3(-98.0,world.terrain_height(-98.0,-168.0)+0.10,-168.0)
	player.global_position = river_start
	player.velocity = Vector3.ZERO
	for _frame in 4:
		await get_tree().physics_frame
	await _defeat_camp_defenders()
	if not failures.is_empty():
		return
	var ledger := world.get_node_or_null("Bandit Ledger") as Node3D
	if ledger == null:
		_fail("camp combat probe could not find Bandit Ledger")
		return
	var waypoint := {
		"label":"Bandit Ledger",
		"position":Vector2(ledger.global_position.x,ledger.global_position.z),
		"flag":"camp_ledger_read",
		"arrival_radius":2.2,
		"requires_interaction_aim":true,
	}
	if not await _walk_to_waypoint(waypoint,ledger):
		return
	print("ALDORIA_CAMP_COMBAT_PASS defenders=4 player_health=%.1f player_stamina=%.1f ledger=reachable teleports=0" % [player.health,player.stamina])

func _walk_to_waypoint(waypoint: Dictionary, target: Node3D, absolute_simulated_deadline := INF) -> bool:
	var fallback: Vector2 = waypoint["position"]
	var initial_destination := target.global_position if is_instance_valid(target) else Vector3(fallback.x, world.terrain_height(fallback.x, fallback.y), fallback.y)
	# Follow the same collision-visibility topology used by production NPC and
	# horse travel. Its cached corners keep the physical player out of buildings,
	# occupied work areas, stable stalls, and the river seam; NavigationAgent3D
	# handles the live target after those authored points exhaust. Replanning every
	# frame would make moving NPC targets churn the route and conceal real stalls.
	var route_points: Array[Vector3] = world.plan_actor_route(player.global_position, initial_destination, route_agent.radius)
	if route_points.is_empty():
		printerr("ALDORIA_QUEST_ROUTE_PLAN_FAIL label=%s player=%s destination=%s target=%s target_state=%s" % [
			waypoint["label"], player.global_position, initial_destination,
			target.global_position if is_instance_valid(target) else Vector3.ZERO,
			str((target as BanditController).state) if target is BanditController else "n/a",
		])
		_fail("production route planner found no collision-safe path before %s" % waypoint["label"])
		return false
	var planned_destination := initial_destination
	var last_live_replan_elapsed := -10.0
	var route_index := 0
	route_agent.target_position = route_points[0]
	var elapsed := 0.0
	var stall_elapsed := 0.0
	var last_progress_position := player.global_position
	while elapsed < 210.0 and simulated_seconds < absolute_simulated_deadline:
		if player_deaths > 0:
			_release_movement()
			_fail("player died and respawned while travelling to %s" % waypoint["label"])
			return false
		var destination := target.global_position if is_instance_valid(target) else Vector3(fallback.x, world.terrain_height(fallback.x, fallback.y), fallback.y)
		if is_instance_valid(target) and Vector2(destination.x,destination.z).distance_to(Vector2(planned_destination.x,planned_destination.z)) > 2.0 and elapsed-last_live_replan_elapsed >= 1.0:
			# Schedules and weather remain live throughout the long acceptance route.
			# Rebuild through the same production planner when an NPC materially moves;
			# never exhaust a stale outdoor route and then steer directly through the
			# wall toward a new indoor/shelter target.
			var replanned: Array[Vector3] = world.plan_actor_route(player.global_position,destination,route_agent.radius)
			if replanned.is_empty():
				_release_movement()
				_fail("production route planner found no collision-safe live replan before %s" % waypoint["label"])
				return false
			route_points = replanned
			route_index = 0
			route_agent.target_position = route_points[0]
			planned_destination = destination
			last_live_replan_elapsed = elapsed
			last_progress_position = player.global_position
			stall_elapsed = 0.0
		var horizontal_distance := Vector2(player.global_position.x, player.global_position.z).distance_to(Vector2(destination.x, destination.z))
		var arrival_radius := float(waypoint.get("arrival_radius", 3.7 if is_instance_valid(target) else 2.2))
		var arrived := horizontal_distance <= arrival_radius
		if is_instance_valid(target):
			# A horizontal 3.7 m test can fire while real 3D separation still exceeds
			# the production 3.5 m interaction policy.  Continue physical walking until
			# both the authored radius and the actual interaction range are satisfied.
			# Living defenders deliberately are not interactables until death. Requiring
			# PlayerController._nearby to equal one therefore made the driver walk into
			# the defender capsule forever after reaching legal melee range. Combat has
			# its own production distance and line-of-sight gates below, so only authored
			# E interactions need the camera/interaction-ray acquisition check here.
			var interaction_aim_ready := (
				not target_arrival_requires_interaction_aim(waypoint)
				or _aim_production_target(target)
			)
			arrived = (
				player.global_position.distance_to(target.global_position) <= minf(arrival_radius,PlayerController.DEFAULT_INTERACTION_DISTANCE)
				and interaction_aim_ready
			)
		if arrived:
			_release_movement()
			return true
		while route_index < route_points.size():
			var route_point := route_points[route_index]
			var distance_to_route_point := Vector2(player.global_position.x, player.global_position.z).distance_to(Vector2(route_point.x, route_point.z))
			# Authored points encode safe approach topology around ramp corners, porch
			# posts, bridge rails, and interiors. NavigationAgent's 1 m path tolerance is
			# appropriate for its generated micro-corners but too wide here: it let the
			# driver skip the forge centreline while still inside the 0.42 m capsule's
			# lateral ramp-corner contact. Prove each authored point tightly instead.
			if distance_to_route_point > AUTHORED_ROUTE_POINT_REACH:
				break
			route_index += 1
			if route_index < route_points.size():
				route_agent.target_position = route_points[route_index]
		var authored_next := destination
		if route_index < route_points.size():
			authored_next = route_points[route_index]
		else:
			# The final live target may have moved during its daily schedule.
			route_agent.target_position = destination
		var next_position := authored_next
		# Polling the next path position requests/advances a newly assigned path.
		# Checking is_navigation_finished() first can strand a short segment in its
		# initial finished state, so mirror the production actor ordering here.
		var agent_next := route_agent.get_next_path_position()
		var agent_finished := route_agent.is_navigation_finished()
		var agent_step := agent_next - player.global_position
		agent_step.y = 0.0
		var authored_step := authored_next - player.global_position
		authored_step.y = 0.0
		var following_authored_route := route_index < route_points.size()
		var direct_collision_steering: bool = following_authored_route or bool(world.route_point_uses_direct_collision_steering(authored_next))
		var opened_door := false
		if direct_collision_steering:
			opened_door = await _open_nearby_production_door()
			if not failures.is_empty():
				_release_movement()
				return false
		if opened_door:
			# Door use is ordinary traversal, not one of the quest's 33 progression
			# interactions.  Reset the stall sample after the bounded 0.55 s slab
			# tween so waiting for a real collision to clear cannot masquerade as a jam.
			last_progress_position = player.global_position
			stall_elapsed = 0.0
			if simulated_seconds >= absolute_simulated_deadline:
				_release_movement()
				_fail("bounded combat movement exceeded its total deadline while opening a door before %s" % waypoint["label"])
				return false
		if not agent_finished and not direct_collision_steering:
			if agent_step.length_squared() > 0.0225 or authored_step.length() <= route_agent.path_desired_distance:
				next_position = agent_next
		var travel := next_position - player.global_position
		travel.y = 0.0
		if travel.length_squared() < 0.04:
			travel = authored_next - player.global_position
			travel.y = 0.0
		if travel.length_squared() > 0.001:
			player.yaw = PlayerController._yaw_for_forward(travel.normalized())
			Input.action_press("move_forward")
		if str(waypoint["label"]).begins_with("Camp defender"):
			Input.action_press("block")
		var before := player.global_position
		await get_tree().physics_frame
		var delta := get_physics_process_delta_time()
		simulated_seconds += delta
		elapsed += delta
		measured_distance += Vector2(before.x, before.z).distance_to(Vector2(player.global_position.x, player.global_position.z))
		if player_deaths > 0:
			_release_movement()
			_fail("player died and respawned while travelling to %s" % waypoint["label"])
			return false
		if Vector2(last_progress_position.x,last_progress_position.z).distance_to(Vector2(player.global_position.x,player.global_position.z)) >= 0.35:
			last_progress_position = player.global_position
			stall_elapsed = 0.0
		else:
			stall_elapsed += delta
		if stall_elapsed >= 7.0:
			_release_movement()
			_print_route_stall_diagnostic(waypoint,target,destination,route_points,route_index,authored_next,agent_next,direct_collision_steering)
			_fail("physical navigation stalled before %s at %s" % [waypoint["label"], player.global_position])
			return false
	_release_movement()
	if simulated_seconds >= absolute_simulated_deadline:
		_fail("bounded combat movement exceeded its total deadline before %s" % waypoint["label"])
	else:
		_fail("physical navigation exceeded 210 seconds before %s" % waypoint["label"])
	return false


func _print_route_stall_diagnostic(
		waypoint: Dictionary,
		target: Node3D,
		destination: Vector3,
		route_points: Array[Vector3],
		route_index: int,
		authored_next: Vector3,
		agent_next: Vector3,
		direct_collision_steering: bool
		) -> void:
	var contacts: Array[String] = []
	for collision_index in player.get_slide_collision_count():
		var collision := player.get_slide_collision(collision_index)
		var collider := collision.get_collider() as Node
		contacts.append("collider=%s path=%s class=%s normal=%s position=%s" % [
			collider.name if collider else "<unknown>",
			collider.get_path() if collider and collider.is_inside_tree() else NodePath(),
			collider.get_class() if collider else "<unknown>",
			collision.get_normal(), collision.get_position(),
		])
	var travel := authored_next-player.global_position
	travel.y = 0.0
	var forward_hit: Dictionary = {}
	if travel.length_squared() > 0.001:
		var origin := player.global_position+Vector3.UP*1.0
		var query := PhysicsRayQueryParameters3D.create(origin,origin+travel.normalized()*2.2)
		query.exclude = [player.get_rid()]
		query.collide_with_areas = false
		query.collide_with_bodies = true
		forward_hit = player.get_world_3d().direct_space_state.intersect_ray(query)
	var forward_collider := forward_hit.get("collider") as Node
	var nearby_actors: Array[String] = []
	var actor_candidates: Array = []
	for npc in world.npcs:
		actor_candidates.append(npc)
	for horse in world.horses:
		actor_candidates.append(horse)
	for actor_candidate in actor_candidates:
		var actor := actor_candidate as Node3D
		if not is_instance_valid(actor):
			continue
		var distance := player.global_position.distance_to(actor.global_position)
		if distance <= 4.0:
			nearby_actors.append("%s distance=%.3f position=%s" % [actor.name,distance,actor.global_position])
	printerr("ALDORIA_QUEST_ROUTE_COLLISION_DIAGNOSTIC label=%s player=%s destination=%s target=%s route_index=%d route=%s authored_next=%s agent_next=%s agent_finished=%s direct=%s on_floor=%s on_wall=%s contacts=%s forward_collider=%s forward_path=%s forward_position=%s nearby_actors=%s" % [
		str(waypoint.get("label","")), player.global_position, destination,
		target.global_position if is_instance_valid(target) else Vector3.ZERO,
		route_index, str(route_points), authored_next, agent_next,
		route_agent.is_navigation_finished(), direct_collision_steering,
		player.is_on_floor(), player.is_on_wall(), contacts,
		forward_collider.name if forward_collider else "<none>",
		forward_collider.get_path() if forward_collider and forward_collider.is_inside_tree() else NodePath(),
		forward_hit.get("position",Vector3.ZERO), nearby_actors,
	])


static func target_arrival_requires_interaction_aim(waypoint: Dictionary) -> bool:
	return bool(waypoint.get("requires_interaction_aim", true))


func _open_nearby_production_door() -> bool:
	var nearest: DoorController = null
	var nearest_distance := PlayerController.DEFAULT_INTERACTION_DISTANCE
	for candidate in get_tree().get_nodes_in_group("interactable"):
		if candidate is not DoorController:
			continue
		var door := candidate as DoorController
		if not door.enabled or door.is_open:
			continue
		var distance := player.global_position.distance_to(door.global_position)
		if distance < nearest_distance:
			nearest = door
			nearest_distance = distance
	if nearest == null:
		return false
	if not _aim_production_target(nearest):
		return false
	# Keep live NPC schedules authoritative while testing the physical player
	# interaction. Elian can legitimately open the Forge door on the tick after
	# it was acquired. Re-check after that tick instead of sending a stale "Open"
	# intent that would race the NPC's transition, and re-acquire the production
	# ray target when the door remains closed.
	var settle_start := Engine.get_physics_frames()
	if not await _wait_for_completed_physics_tick(settle_start):
		_fail("production door state did not receive a settled physics tick for %s" % nearest.door_name)
		return false
	simulated_seconds += get_physics_process_delta_time()
	if nearest.is_open:
		await _wait_for_door_motion(nearest)
		return true
	if not _aim_production_target(nearest):
		return false
	if not await _dispatch_production_interaction(nearest,"Door %s" % nearest.door_name):
		return false
	if not nearest.is_open:
		_fail("production interact input did not open %s" % nearest.door_name)
		return false
	await _wait_for_door_motion(nearest)
	return true

func _wait_for_door_motion(door: DoorController) -> void:
	var wait_elapsed := 0.0
	while door.is_transitioning() and wait_elapsed < 0.70:
		await get_tree().physics_frame
		var delta := get_physics_process_delta_time()
		wait_elapsed += delta
		simulated_seconds += delta

func _perform_production_interaction(target: Node3D, label: String) -> bool:
	_release_movement()
	# Arrival already acquired this exact target through PlayerController's live
	# camera ray. Re-orbiting the shoulder camera a second time can lose a narrow
	# profile beside a doorway even though nothing moved. Preserve that acquisition
	# only after the production interaction update revalidates the current ray,
	# distance, LOS, enabled definition and non-empty prompt. Any stale or invalid
	# target falls back to the normal bounded aiming path below.
	if not _production_target_still_acquired(target) and not _aim_production_target(target):
		_fail("%s was not acquired by the production camera ray and interaction policy" % label)
		return false
	return await _dispatch_production_interaction(target,label)

static func acquired_target_reuse_allowed(
		acquired: Node,
		target: Node,
		production_policy_confirmed: bool,
		actionable: bool
		) -> bool:
	return (
		production_policy_confirmed
		and actionable
		and is_instance_valid(acquired)
		and is_instance_valid(target)
		and acquired == target
	)

func _production_target_still_acquired(target: Node3D) -> bool:
	if (
		player == null
		or not is_instance_valid(player)
		or not is_instance_valid(target)
		or not target.is_inside_tree()
		or target.is_queued_for_deletion()
		or player.get("_nearby") != target
	):
		return false
	# This is the same production method called each physics frame. It force-updates
	# the camera RayCast3D and rejects occluded, distant, disabled or empty-prompt
	# targets; the harness never assigns `_nearby` itself.
	player.call("_update_interaction")
	if not is_instance_valid(target) or target.is_queued_for_deletion():
		return false
	var actionable := (
		target.has_method("get_interaction_prompt")
		and not str(target.call("get_interaction_prompt",player)).strip_edges().is_empty()
	)
	return acquired_target_reuse_allowed(player.get("_nearby"),target,true,actionable)

func _dispatch_production_interaction(target: Node3D, label: String) -> bool:
	# `_aim_production_target` must have made PlayerController's own RayCast3D,
	# collider walk, range/LOS policy and prompt selection choose this exact node.
	# Never inject `_nearby`; dispatch the physical E key a player uses and let
	# PlayerController's normal physics callback consume it.
	if player.get("_nearby") != target:
		_fail("production interaction target changed before dispatch for %s" % label)
		return false
	# Clear any stale synthetic state before starting a new press.
	Input.action_release("interact")
	Input.parse_input_event(_interaction_key_event(false))
	var start_physics := Engine.get_physics_frames()
	Input.parse_input_event(_interaction_key_event(true))
	# SceneTree.physics_frame is emitted before node physics callbacks. Wait on
	# process frames until a complete physics tick has elapsed so releasing E cannot
	# race ahead of PlayerController._physics_process().
	if not await _wait_for_completed_physics_tick(start_physics):
		Input.parse_input_event(_interaction_key_event(false))
		_fail("production interact key was not observed by a physics tick for %s" % label)
		return false
	Input.parse_input_event(_interaction_key_event(false))
	var release_start := Engine.get_physics_frames()
	if not await _wait_for_completed_physics_tick(release_start):
		_fail("production interact key release was not observed by a physics tick for %s" % label)
		return false
	var delta := get_physics_process_delta_time()
	simulated_seconds += delta * 2.0
	print("ALDORIA_PRODUCTION_INTERACTION_KEY label=%s physics_tick=1 target=%s" % [label,target.name])
	if player_deaths > 0:
		_fail("player died and respawned while interacting with %s" % label)
		return false
	return true

func _interaction_key_event(pressed: bool) -> InputEventKey:
	var key_event := InputEventKey.new()
	key_event.keycode = KEY_E
	key_event.physical_keycode = KEY_E
	key_event.pressed = pressed
	key_event.echo = false
	return key_event

func _wait_for_completed_physics_tick(start_physics: int) -> bool:
	# Bound by real elapsed time rather than process-frame count: uncapped headless
	# rendering can produce many idle frames inside one fixed 60 Hz physics step.
	var deadline_ms := Time.get_ticks_msec() + 2000
	while Engine.get_physics_frames() <= start_physics:
		if Time.get_ticks_msec() >= deadline_ms:
			return false
		await get_tree().process_frame
	return true

func _aim_production_target(target: Node3D) -> bool:
	if not is_instance_valid(target):
		return false
	var target_shape: CollisionShape3D = null
	for candidate in target.find_children("*","CollisionShape3D",true,false):
		var shape := candidate as CollisionShape3D
		if shape and not shape.disabled and shape.shape != null:
			target_shape = shape
			break
	if target_shape == null:
		return false
	var target_point := target_shape.global_position
	var camera := player.get("_camera") as Camera3D
	if camera == null:
		return false
	# Emulate controller/mouse orbit, including the production shoulder offset and
	# spring-arm collision. Iterating from the live camera origin converges the
	# parent pivot on the collision centre without changing camera internals.
	# The shoulder camera changes origin as yaw changes. Twelve bounded fixed-point
	# corrections reliably frame narrow profiles and crowded final conversations;
	# the controller still owns the actual ray, distance and occlusion decision.
	for _iteration in 12:
		var aim := target_point-camera.global_position
		var horizontal := Vector2(aim.x,aim.z).length()
		if aim.length_squared() <= 0.0001:
			return false
		player.yaw = atan2(-aim.x,-aim.z)
		player.pitch = clampf(atan2(aim.y,horizontal),-1.0,0.5)
		player.call("_update_camera",0.0)
	player.call("_update_interaction")
	return player.get("_nearby") == target

func _on_choice_requested(speaker: String, _text: String, choices: Array[String]) -> void:
	choice_requests += 1
	last_choice_speaker = speaker
	last_choice_values = choices.duplicate()

func _defeat_camp_defenders() -> void:
	for candidate in world.bandits:
		var bandit := candidate as BanditController
		if bandit.state == BanditController.State.DEAD:
			continue
		print("ALDORIA_COMBAT_ROUTE_BEGIN defender=%s player_health=%.1f player_stamina=%.1f defender_health=%.1f" % [
			bandit.bandit_id, player.health, player.stamina, bandit.health,
		])
		var combat_waypoint := {
			"label":"Camp defender %s" % bandit.bandit_id,
			"position":Vector2(bandit.global_position.x,bandit.global_position.z),
			"flag":"",
			"arrival_radius":2.15,
			"requires_interaction_aim":false,
		}
		# One absolute simulated-time deadline includes the initial approach, every
		# chase/reposition, every flank, and every attack frame. Nested movement can
		# no longer silently reset or evade the combat bound.
		var defender_started := simulated_seconds
		var defender_deadline := defender_started+COMBAT_DEFENDER_TOTAL_SECONDS
		if not await _walk_to_waypoint(combat_waypoint, bandit, defender_deadline):
			return
		while bandit.state != BanditController.State.DEAD and simulated_seconds < defender_deadline:
			if player_deaths > 0:
				_fail("player died and respawned during combat with %s" % bandit.bandit_id)
				return
			var offset := bandit.global_position - player.global_position
			offset.y = 0.0
			if offset.length() > 2.5:
				if not await _walk_to_waypoint(combat_waypoint, bandit, defender_deadline):
					return
				offset = bandit.global_position - player.global_position
				offset.y = 0.0
			# Distance alone is not a legal sword opening. Camp crates and evidence
			# can leave the actor within 2.5 m but on the opposite side of a solid
			# object, where the production melee ray correctly rejects every strike.
			# Physically flank to a planner-approved point with a real ray to the live
			# defender; never weaken the no-through-wall combat rule or teleport.
			if not player.call("_has_melee_line_of_sight", bandit):
				var flank := _combat_flank_for(bandit)
				if flank.is_empty():
					_fail("no collision-safe melee flank exists for %s" % bandit.bandit_id)
					return
				var flank_point: Vector3 = flank["position"]
				var flank_waypoint := {
					"label":"Camp defender flank %s" % bandit.bandit_id,
					"position":Vector2(flank_point.x,flank_point.z),
					"flag":"",
					"arrival_radius":0.72,
				}
				if not await _walk_to_waypoint(flank_waypoint, null, defender_deadline):
					return
				offset = bandit.global_position - player.global_position
				offset.y = 0.0
			if offset.length_squared() > 0.001:
				player.rotation.y = PlayerController._yaw_for_forward(offset.normalized())
				player.yaw = player.rotation.y
			Input.action_press("block")
			if player.attack_cooldown <= 0.0 and player.stamina >= 28.0:
				player.call("_attack", true)
			elif player.attack_cooldown <= 0.0 and player.stamina >= 14.0:
				# A surrounded shield user can remain below the heavy-attack threshold
				# because real blocked hits consume stamina. The production light attack
				# is the correct legal fallback, not a test-only stamina refill.
				player.call("_attack", false)
			var before := player.global_position
			await get_tree().physics_frame
			var delta := get_physics_process_delta_time()
			simulated_seconds += delta
			measured_distance += Vector2(before.x,before.z).distance_to(Vector2(player.global_position.x,player.global_position.z))
			if player_deaths > 0:
				_fail("player died and respawned during combat with %s" % bandit.bandit_id)
				return
			if simulated_seconds > defender_deadline:
				_fail("combat with %s exceeded its absolute simulated-time deadline" % bandit.bandit_id)
				return
		Input.action_release("block")
		if bandit.state != BanditController.State.DEAD:
			_fail("production sword combat could not defeat %s during route acceptance player=%s bandit=%s health=%.1f stamina=%.1f line_of_sight=%s" % [
				bandit.bandit_id, player.global_position, bandit.global_position,
				bandit.health, player.stamina, player.call("_has_melee_line_of_sight", bandit),
			])
			return
		print("ALDORIA_COMBAT_ROUTE_DEFENDER_PASS defender=%s player_health=%.1f player_stamina=%.1f simulated_seconds=%.1f" % [
			bandit.bandit_id, player.health, player.stamina, simulated_seconds,
		])

func _on_player_health_changed(value: float, _maximum: float) -> void:
	if value <= 0.0:
		player_deaths += 1

func _combat_flank_for(bandit: BanditController) -> Dictionary:
	var outward := player.global_position - bandit.global_position
	outward.y = 0.0
	if outward.length_squared() < 0.01:
		outward = Vector3.FORWARD
	outward = outward.normalized()
	for angle in [0.0, PI*0.25, -PI*0.25, PI*0.5, -PI*0.5, PI*0.75, -PI*0.75, PI]:
		var direction := outward.rotated(Vector3.UP, float(angle))
		var x := bandit.global_position.x + direction.x*2.15
		var z := bandit.global_position.z + direction.z*2.15
		var candidate := Vector3(x,world.terrain_height(x,z)+0.10,z)
		var occupied := false
		for other_candidate in world.bandits:
			var other := other_candidate as BanditController
			if other != bandit and other.state != BanditController.State.DEAD and Vector2(other.global_position.x,other.global_position.z).distance_to(Vector2(x,z)) < 1.25:
				occupied = true
				break
		if occupied or not _combat_line_of_sight_from(candidate,bandit):
			continue
		var route: Array[Vector3] = world.plan_actor_route(player.global_position,candidate,route_agent.radius)
		if not route.is_empty():
			return {"position":candidate}
	return {}

func _combat_line_of_sight_from(origin: Vector3, bandit: BanditController) -> bool:
	var query := PhysicsRayQueryParameters3D.create(
		origin+Vector3.UP*1.05,
		bandit.global_position+Vector3.UP*1.0
	)
	query.exclude = [player.get_rid()]
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var result: Dictionary = player.get_world_3d().direct_space_state.intersect_ray(query)
	if result.is_empty():
		return false
	var collider := result.get("collider") as Node
	return collider == bandit or (collider != null and bandit.is_ancestor_of(collider))

func _resolve_target(waypoint: Dictionary) -> Node3D:
	var flag := str(waypoint["flag"])
	var npc_id := str({
		"spoke_maud":"maud", "spoke_osric":"osric", "spoke_elian":"elian",
		"spoke_mira":"mira", "spoke_agnes":"agnes", "spoke_tomas":"tomas",
		"spoke_alden":"alden", "spoke_corin":"corin", "spoke_rowan":"rowan",
		"spoke_helena_tracks":"helena", "spoke_alden_manifest":"alden",
		"spoke_tomas_ledger":"tomas", "spoke_bren_after_recovery":"bren",
		"spoke_aelis_after_recovery":"aelis", "spoke_osric_after_recovery":"osric",
		"spoke_helena_after_recovery":"helena", "spoke_corin_after_recovery":"corin",
	}.get(flag, ""))
	if not npc_id.is_empty():
		return _npc_by_id(npc_id)
	if str(waypoint["label"]) == "Maud judgement":
		return _npc_by_id("maud")
	if flag.is_empty():
		return null
	return world.get_node_or_null(str(waypoint["label"])) as Node3D

func _npc_by_id(npc_id: String) -> NPCController:
	for npc in world.npcs:
		if npc.npc_id == npc_id:
			return npc
	return null

func _release_movement() -> void:
	Input.action_release("move_forward")
	Input.action_release("sprint")
	Input.action_release("crouch")
	Input.action_release("block")

func _fail(message: String) -> void:
	if message not in failures:
		failures.append(message)

func _finish() -> void:
	_release_movement()
	SaveService.clear_mode(ModeRules.GameMode.ADVENTURE)
	GameFlow.player = null
	QuestService.reset()
	if is_instance_valid(world):
		world.queue_free()
	await get_tree().process_frame
	get_tree().quit(0 if failures.is_empty() else 1)
