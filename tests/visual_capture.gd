extends Node

const ADVENTURE_MODE := 0
const EVIDENCE_ROOT := "res://tests/evidence/"
const PLAYER_WALK_EVIDENCE_PHASE := 0.55
const HORSE_WALK_EVIDENCE_PHASE := 0.22
const HORSE_POSE_CAMERA_OFFSET := Vector3(3.15, 1.55, -0.65)
const HORSE_POSE_CAMERA_TARGET := Vector3(0.0, 0.95, 0.0)
const HORSE_POSE_CAMERA_FOV := 37.0

var world
var player
var camera: Camera3D
var capture_viewport: SubViewport
var capture_failures: Array[String] = []
var capture_scope := "all"
var capture_item := ""
var captured_files := 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	if DisplayServer.get_name().to_lower().contains("headless"):
		printerr("CAPTURE FAIL: visual capture requires a real renderer, not --headless")
		get_tree().quit(1)
		return
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(1280, 720)
	for argument in OS.get_cmdline_args():
		if argument.begins_with("--capture-scope="):
			capture_scope = argument.get_slice("=", 1)
		elif argument.begins_with("--capture-item="):
			capture_item = argument.get_slice("=", 1)
	capture_viewport = SubViewport.new()
	capture_viewport.name = "Production lighting capture viewport"
	capture_viewport.size = Vector2i(1280,720)
	capture_viewport.own_world_3d = true
	capture_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(capture_viewport)
	GameFlow.start_mode(ADVENTURE_MODE)
	QuestService.reset()
	world = load("res://scripts/world/world_builder.gd").new()
	world.name = "DeterministicCaptureWorld"
	capture_viewport.add_child(world)
	world.apply_graphics_preset("Quality")
	# Warm the private World3D long enough for HDRI sky radiance, SDFGI and the
	# complete Quality reflection stack to settle before any evidence frame.
	for _frame in range(40):
		await get_tree().process_frame
	var production_environment: Environment = world.get("_environment") as Environment
	var hdri_ready: bool = false
	if production_environment and production_environment.sky:
		var sky_material := production_environment.sky.sky_material
		hdri_ready = sky_material is PanoramaSkyMaterial and (sky_material as PanoramaSkyMaterial).panorama != null
	var sky_reflections: bool = production_environment != null and production_environment.reflected_light_source == Environment.REFLECTION_SOURCE_SKY
	var sky_quality: bool = production_environment != null and production_environment.sky != null and production_environment.sky.process_mode == Sky.PROCESS_MODE_QUALITY
	var radiance_256: bool = production_environment != null and production_environment.sky != null and production_environment.sky.radiance_size == Sky.RADIANCE_SIZE_256
	var lightmap_targets: int = world.find_children("*","LightmapGI",true,false).size()
	var dynamic_probes: int = world.find_children("*","ReflectionProbe",true,false).size()
	var quality_stack: bool = production_environment != null and production_environment.ssao_enabled and production_environment.ssil_enabled and production_environment.sdfgi_enabled and production_environment.ssr_enabled
	var owns_world: bool = capture_viewport.own_world_3d
	var native_scale: bool = absf(capture_viewport.scaling_3d_scale-1.0) <= 0.011
	var taa_enabled: bool = capture_viewport.use_taa
	if not hdri_ready or not sky_reflections or not sky_quality or not radiance_256 or not quality_stack or lightmap_targets < 1 or dynamic_probes != 0 or not owns_world or not native_scale or not taa_enabled:
		capture_failures.append("production HDRI/Quality reflection stack is incomplete or unstable")
	print("ALDORIA_PRODUCTION_REFLECTION_STACK item=%s hdri=%d sky=%d sky_quality=%d radiance_256=%d ssr=%d sdfgi=%d ssil=%d ssao=%d lightmap_target=%d probes=%d taa=%d render_scale=%.2f warmup_frames=40 own_world_3d=%d" % [capture_item,int(hdri_ready),int(sky_reflections),int(sky_quality),int(radiance_256),int(production_environment != null and production_environment.ssr_enabled),int(production_environment != null and production_environment.sdfgi_enabled),int(production_environment != null and production_environment.ssil_enabled),int(production_environment != null and production_environment.ssao_enabled),int(lightmap_targets>=1),dynamic_probes,int(taa_enabled),capture_viewport.scaling_3d_scale,int(owns_world)])
	player = world.player
	if player == null:
		printerr("CAPTURE FAIL: player did not spawn")
		await _finish(1)
		return
	_freeze_runtime_actors()
	_build_capture_camera()
	WorldClock.set_time(9.25)
	WorldClock.call("_set_weather", "clear")
	if not capture_item.is_empty():
		await _capture_single_item(capture_item)
		await _complete_capture_run()
		return
	match capture_scope:
		"player":
			await _capture_character_set()
			await _capture_player_facing_set()
		"horse":
			await _capture_horse_set()
		"npc":
			await _capture_npc_faces()
		"world":
			await _capture_world_views()
		"village":
			await _capture_village_view()
		"forest":
			await _capture_forest_view()
		"interior":
			await _capture_interior_view()
		"rain":
			await _capture_rain_view()
		"combat":
			await _capture_combat()
		_:
			await _capture_character_set()
			await _capture_player_facing_set()
			await _capture_horse_set()
			await _capture_npc_faces()
			await _capture_world_views()
			await _capture_combat()
	await _complete_capture_run()


func _complete_capture_run() -> void:
	if capture_failures.is_empty():
		print("ALDORIA_CAPTURE_COMPLETE scope=", capture_scope, " item=", capture_item, " count=", captured_files, " resolution=", capture_viewport.get_visible_rect().size)
		await _finish(0)
		return
	for failure in capture_failures:
		printerr("CAPTURE FAIL: ", failure)
	await _finish(1)


func _capture_single_item(item: String) -> void:
	match item:
		"player_closeup":
			await _capture_player_pose_item("Relaxed", production_pose_sample_phase(&"Relaxed"), "player_closeup.png", true)
		"player_idle_pose":
			await _capture_player_pose_item("Idle", production_pose_sample_phase(&"Idle"), "player_idle_pose.png")
		"player_walk_pose":
			await _capture_player_pose_item("Walk", production_pose_sample_phase(&"Walk"), "player_walk_pose.png")
		"player_run_pose":
			await _capture_player_pose_item("Run", production_pose_sample_phase(&"Run"), "player_run_pose.png")
		"player_block_pose":
			await _capture_player_pose_item("Block", production_pose_sample_phase(&"Block"), "player_block_pose.png")
		"player_move_forward":
			await _capture_player_motion_item(&"move_forward", "player_move_forward.png", "W/forward")
		"player_strafe_right":
			await _capture_player_motion_item(&"move_right", "player_strafe_right.png", "D/right strafe")
		"horse_closeup":
			await _capture_horse_pose_item("HorseIdle", production_pose_sample_phase(&"HorseIdle"), "horse_closeup.png")
		"horse_walk_pose":
			await _capture_horse_pose_item("HorseWalk", production_pose_sample_phase(&"HorseWalk"), "horse_walk_pose.png")
		"horse_gallop_pose":
			await _capture_horse_pose_item("HorseGallop", production_pose_sample_phase(&"HorseGallop"), "horse_gallop_pose.png")
		"mounted_rider":
			await _capture_mounted_rider_item()
		"grey_horse_closeup":
			await _capture_horse_pose_item("HorseIdle", production_pose_sample_phase(&"HorseIdle"), "grey_horse_closeup.png", "grey_destrier")
		"mounted_grey_rider":
			await _capture_mounted_rider_item("grey_destrier", "mounted_grey_rider.png")
		"npc_faces":
			await _capture_npc_faces_page(0, "npc_faces.png")
		"npc_faces_02":
			await _capture_npc_faces_page(1, "npc_faces_02.png")
		"npc_faces_03":
			await _capture_npc_faces_page(2, "npc_faces_03.png")
		"npc_faces_04":
			await _capture_npc_faces_page(3, "npc_faces_04.png")
		"village_street":
			await _capture_village_view()
		"forest":
			await _capture_forest_view()
		"interior":
			await _capture_interior_view()
		"rain":
			await _capture_rain_view()
		"combat":
			await _capture_combat()
		_:
			capture_failures.append("unknown capture item '%s'" % item)


func _capture_player_pose_item(animation_name: String, normalized_time: float, file_name: String, closeup := false) -> void:
	var stage := Vector3(0.0, world.terrain_height(0.0, 72.0) + 0.05, 72.0)
	player.global_position = stage
	player.rotation.y = PI
	player.weapon_drawn = animation_name == "Block"
	player.call("_set_combat_gear_visible",player.weapon_drawn)
	_set_actor_animation(player, animation_name, normalized_time)
	_add_player_evidence_fill(stage)
	if closeup:
		_set_player_combat_gear_visible(false)
		_place_camera(stage + Vector3(0.75, 1.55, 1.85), stage + Vector3(0.0, 1.30, 0.0), 34.0)
	else:
		_place_camera(stage + Vector3(1.55, 1.45, 2.75), stage + Vector3(0.0, 0.95, 0.0), 39.0)
	await _capture(file_name)
	_remove_player_evidence_fill()


func _capture_player_motion_item(action: StringName, file_name: String, label: String) -> void:
	var stage := Vector3(0.0, world.terrain_height(0.0, 110.0) + 0.05, 110.0)
	var start_marker := _create_player_motion_start_marker(stage)
	_place_camera(stage + Vector3(5.2, 3.4, 6.2), stage + Vector3(0.6, 1.0, -1.0), 43.0)
	player.global_position = stage
	player.velocity = Vector3.ZERO
	player.yaw = 0.0
	player.rotation.y = 0.0
	player.set_physics_process(true)
	for _frame in range(3):
		await get_tree().physics_frame
	Input.action_press(action)
	for _frame in range(24):
		await get_tree().physics_frame
	var travel := Vector3(player.velocity.x, 0.0, player.velocity.z)
	var travel_distance := Vector2(player.global_position.x-stage.x,player.global_position.z-stage.z).length()
	var visual := player.find_child("CharacterVisual", true, false) as Node3D
	var visual_forward := Vector3.ZERO if visual == null else Vector3(visual.global_transform.basis.z.x, 0.0, visual.global_transform.basis.z.z).normalized()
	var facing_dot := -1.0 if travel.length_squared() < 0.0001 else visual_forward.dot(travel.normalized())
	if travel_distance <= 0.65:
		capture_failures.append("player did not travel far enough during %s (distance=%.3f)" % [label, travel_distance])
	if facing_dot <= 0.9:
		capture_failures.append("player visual facing failed during %s (dot=%.3f)" % [label, facing_dot])
	print("ALDORIA_PLAYER_MOTION_EVIDENCE item=%s distance=%.3f facing_dot=%.3f start_marker=1" % [file_name.get_basename(),travel_distance,facing_dot])
	await _capture(file_name, 2)
	Input.action_release(action)
	player.set_physics_process(false)
	start_marker.queue_free()


func _stage_capture_horse(mount_id := "alder_courser") -> Array:
	if world.horses.is_empty():
		capture_failures.append("no horse available for visual evidence")
		return []
	var horse_body: Node3D
	for candidate in world.horses:
		var controller := candidate.get_node_or_null("HorseController") as HorseController
		if controller and str(controller.mount_id) == mount_id:
			horse_body = candidate
			break
	if horse_body == null:
		capture_failures.append("required horse is absent from visual evidence: %s" % mount_id)
		return []
	var controller := horse_body.get_node_or_null("HorseController") as HorseController
	var expected_path := "res://assets/animals/%s.glb" % mount_id
	var authored_contract := controller != null and controller.resolved_visual_scene_path() == expected_path and controller.required_markers_resolved()
	if not authored_contract:
		capture_failures.append("%s visual evidence is not using its dedicated GLB and complete authored marker set" % mount_id)
	print("ALDORIA_HORSE_VISUAL_SUBJECT mount_id=%s scene=%s authored=%d" % [mount_id, controller.resolved_visual_scene_path() if controller else "missing", int(authored_contract)])
	var stage := Vector3(9.0, world.terrain_height(9.0, 72.0) + 0.08, 72.0)
	horse_body.global_position = stage
	horse_body.rotation.y = 0.0
	return [horse_body, stage]


func _capture_horse_pose_item(animation_name: String, normalized_time: float, file_name: String, mount_id := "alder_courser") -> void:
	player.visible = false
	var staged := _stage_capture_horse(mount_id)
	if staged.is_empty():
		return
	var horse_body: Node3D = staged[0]
	var stage: Vector3 = staged[1]
	# Keep idle and gait evidence on one identical, close full-body camera.  A
	# side three-quarter view exposes the authored fore/aft limb travel; the old
	# near-frontal view collapsed that real movement into depth and made distinct
	# HorseIdle/HorseWalk samples read as the same silhouette.
	_place_camera(stage + HORSE_POSE_CAMERA_OFFSET, stage + HORSE_POSE_CAMERA_TARGET, HORSE_POSE_CAMERA_FOV)
	_add_horse_review_fill(stage)
	_set_actor_animation(horse_body, animation_name, normalized_time)
	await _capture(file_name)


func _capture_mounted_rider_item(mount_id := "alder_courser", file_name := "mounted_rider.png") -> void:
	var staged := _stage_capture_horse(mount_id)
	if staged.is_empty():
		return
	var horse_body: Node3D = staged[0]
	var stage: Vector3 = staged[1]
	var controller := horse_body.get_node_or_null("HorseController") as HorseController
	if controller == null:
		capture_failures.append("horse has no controller for mounted-rider evidence")
		return
	player.visible = true
	var mounted_ok: bool = player.mount(controller, true)
	if not mounted_ok:
		capture_failures.append("production mount transition failed for %s evidence" % mount_id)
		return
	# Exercise the production gait-to-rider selector, not a manually posed Sit
	# substitute.  The two required mount captures cover different dynamic gaits
	# while the GLB/audit gate verifies the complete four-clip mounted set.
	var expected_animation := &"RideGallop" if mount_id == "alder_courser" else &"RideTrot"
	controller.selected_gait = HorseController.Gait.GALLOP if mount_id == "alder_courser" else HorseController.Gait.TROT
	var evidence_speed: float = controller.definition.gallop_speed if mount_id == "alder_courser" else controller.definition.trot_speed
	controller.velocity = Vector3(0.0, 0.0, -evidence_speed)
	# Both private methods are the exact production update paths normally called
	# by the physics loop. Do not force either expected animation in the evidence
	# harness: velocity + selected gait must cause both transitions themselves.
	controller.call("_update_visual_animation")
	player.call("_update_mounted_animation", true)
	for _frame in range(8):
		await get_tree().process_frame
	var rider_visual := player.find_child("CharacterVisual", true, false) as Node3D
	var rider_animator := player.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var horse_animator := horse_body.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var seat_error: float = player.global_position.distance_to(controller.get_rider_position())
	var yaw_error: float = absf(wrapf(player.rotation.y-controller.get_body_rotation_y(),-PI,PI))
	var mounted_animation := str(rider_animator.current_animation) if rider_animator else ""
	var visible_rider: bool = player.mounted_rider_visual_ready() and rider_visual != null and rider_visual.visible and rider_visual.is_visible_in_tree() and _has_visible_mesh(rider_visual)
	var complete_gait_set := rider_animator != null
	if rider_animator:
		for clip_name in PlayerController.REQUIRED_MOUNTED_ANIMATIONS:
			complete_gait_set = complete_gait_set and rider_animator.has_animation(clip_name)
	var seated_pose := mounted_animation == str(expected_animation)
	var sit_fallback_absent := rider_animator != null and not rider_animator.has_animation(&"Sit")
	var horse_sync := controller.rider_animation_sync_state()
	var rider_phase := 0.0
	var phase_error := 1.0
	var speed_error := 1.0
	if rider_animator and rider_animator.current_animation_length > 0.0001 and bool(horse_sync.get("valid", false)):
		rider_phase = fposmod(rider_animator.current_animation_position / rider_animator.current_animation_length, 1.0)
		phase_error = PlayerController.normalized_phase_distance(rider_phase, float(horse_sync.get("normalized_phase", 0.0)))
		var expected_speed_scale := PlayerController.synchronized_animation_speed_scale(float(horse_sync.get("normalized_rate", 0.0)), rider_animator.current_animation_length)
		speed_error = absf(rider_animator.speed_scale - expected_speed_scale)
	var phase_synced := phase_error <= 0.035
	var speed_synced := speed_error <= 0.015
	var cadence_error := controller.gait_ground_speed_error()
	var contact_errors: Dictionary = player.mounted_attachment_errors()
	var contact_complete: bool = contact_errors.size() == 7
	var rein_contact: bool = contact_complete and float(contact_errors.get("rein_left", INF)) <= PlayerController.MOUNTED_REIN_GRIP_TOLERANCE_M and float(contact_errors.get("rein_right", INF)) <= PlayerController.MOUNTED_REIN_GRIP_TOLERANCE_M
	var stirrup_contact: bool = contact_complete and float(contact_errors.get("stirrup_left", INF)) <= PlayerController.MOUNTED_STIRRUP_SOLE_TOLERANCE_M and float(contact_errors.get("stirrup_right", INF)) <= PlayerController.MOUNTED_STIRRUP_SOLE_TOLERANCE_M
	var pelvis_contact: bool = contact_complete and float(contact_errors.get("pelvis_seat", INF)) <= PlayerController.MOUNTED_PELVIS_SEAT_TOLERANCE_M
	var thigh_contact: bool = contact_complete and float(contact_errors.get("thigh_left_clearance", INF)) >= PlayerController.MOUNTED_MIN_THIGH_CLEARANCE_M and float(contact_errors.get("thigh_left_clearance", INF)) <= PlayerController.MOUNTED_MAX_THIGH_CLEARANCE_M and float(contact_errors.get("thigh_right_clearance", INF)) >= PlayerController.MOUNTED_MIN_THIGH_CLEARANCE_M and float(contact_errors.get("thigh_right_clearance", INF)) <= PlayerController.MOUNTED_MAX_THIGH_CLEARANCE_M
	if player.mounted_horse != controller or controller.rider != player:
		capture_failures.append("mounted relation is incomplete for %s evidence" % mount_id)
	if not visible_rider:
		capture_failures.append("mounted rider is not visible for %s evidence" % mount_id)
	if seat_error > 0.08 or yaw_error > 0.08:
		capture_failures.append("mounted rider is not aligned to %s seat (position_error=%.3f yaw_error=%.3f)" % [mount_id,seat_error,yaw_error])
	if not seated_pose:
		capture_failures.append("mounted rider did not use production %s for %s (active=%s)" % [expected_animation,mount_id,mounted_animation])
	if not complete_gait_set or not sit_fallback_absent:
		capture_failures.append("mounted rider gait set is incomplete or retains obsolete Sit fallback for %s" % mount_id)
	if horse_animator == null or not phase_synced or not speed_synced:
		capture_failures.append("mounted rider phase/rate is not synchronized to the production horse clip for %s (phase_error=%.4f speed_error=%.4f)" % [mount_id,phase_error,speed_error])
	if cadence_error > 0.08:
		capture_failures.append("%s horse gait cadence does not match ground speed (error=%.3fm/s)" % [mount_id, cadence_error])
	if not rein_contact or not stirrup_contact or not pelvis_contact or not thigh_contact:
		capture_failures.append("%s rider misses the authored seven-point rein/stirrup/pelvis/thigh contact contract (errors=%s geometry=%s)" % [mount_id, contact_errors, player.call("_mounted_contact_diagnostics")])
	print("ALDORIA_MOUNTED_CAPTURE mount_id=%s visible=%d aligned=%d seated=%d animation=%s gait_set=%d sit_fallback=%d production_transition=1 phase_sync=%d speed_sync=%d authored_markers=%d rein_contact=%d stirrup_contact=%d pelvis_contact=%d thigh_contact=%d cadence_sync=%d" % [mount_id,int(visible_rider),int(seat_error<=0.08 and yaw_error<=0.08),int(seated_pose),mounted_animation,int(complete_gait_set),int(not sit_fallback_absent),int(phase_synced),int(speed_synced),int(controller.required_markers_resolved()),int(rein_contact),int(stirrup_contact),int(pelvis_contact),int(thigh_contact),int(cadence_error<=0.08)])
	# Close three-quarter profile keeps the seat, hands, rein line, both knees and
	# the camera-side stirrup large enough for an honest anatomy/tack review.
	_place_camera(stage + Vector3(2.65, 2.18, -3.75), stage + Vector3(0.0, 1.48, 0.02), 39.0)
	_add_horse_review_fill(stage + Vector3.UP * 0.35)
	await _capture(file_name)
	player.dismount(true)


func _add_horse_review_fill(target: Vector3) -> void:
	# The evidence camera views the shadow side of the gameplay-forward horse.
	# A restrained, near-neutral sky fill reveals coat fibres, limb separation and
	# tack attachment without warming a bay coat into artificial red.
	var fill := OmniLight3D.new()
	fill.name = "Horse evidence fill"
	fill.light_color = Color(0.90, 0.94, 1.0, 1.0)
	fill.light_energy = 0.78
	fill.omni_range = 6.0
	fill.shadow_enabled = false
	capture_viewport.add_child(fill)
	fill.global_position = target + Vector3(2.2, 2.25, -2.4)


func _freeze_runtime_actors() -> void:
	player.set_physics_process(false)
	var player_camera := player.find_child("PlayerCamera", true, false) as Camera3D
	if player_camera:
		player_camera.current = false
	for npc in world.npcs:
		npc.set_physics_process(false)
	for horse_body in world.horses:
		var controller: Node = horse_body.get_node_or_null("HorseController")
		if controller:
			controller.set_physics_process(false)
	for bandit in world.bandits:
		bandit.set_physics_process(false)


func _build_capture_camera() -> void:
	camera = Camera3D.new()
	camera.name = "DeterministicCaptureCamera"
	camera.fov = 52.0
	camera.current = true
	capture_viewport.add_child(camera)


func _add_player_evidence_fill(stage: Vector3) -> void:
	# A restrained cool, shadowless source represents open-sky bounce on the
	# camera side. It reveals the same runtime skin, hair and cloth response
	# without replacing the authored sun or flattening the equipment capture.
	var fill := capture_viewport.get_node_or_null("Player evidence sky fill") as OmniLight3D
	if fill == null:
		fill = OmniLight3D.new()
		fill.name = "Player evidence sky fill"
		capture_viewport.add_child(fill)
	fill.light_color = Color(0.72, 0.80, 0.94, 1.0)
	fill.light_energy = 0.52
	fill.omni_range = 4.5
	fill.shadow_enabled = false
	fill.global_position = stage + Vector3(0.45, 1.95, 1.25)


func _remove_player_evidence_fill() -> void:
	var fill := capture_viewport.get_node_or_null("Player evidence sky fill")
	if fill:
		fill.free()


func _set_player_combat_gear_visible(is_visible: bool) -> void:
	for mesh_node in player.find_children("*", "MeshInstance3D", true, false):
		var mesh := mesh_node as MeshInstance3D
		var lowered := mesh.name.to_lower()
		if not ("sword" in lowered or "shield" in lowered or "crossguard" in lowered or "estoc" in lowered):
			continue
		if not is_visible:
			mesh.set_meta("capture_previous_visible", mesh.visible)
			mesh.visible = false
		elif mesh.has_meta("capture_previous_visible"):
			mesh.visible = bool(mesh.get_meta("capture_previous_visible"))
			mesh.remove_meta("capture_previous_visible")


func _capture_character_set() -> void:
	var stage := Vector3(0.0, world.terrain_height(0.0, 72.0) + 0.05, 72.0)
	player.global_position = stage
	# Face the deterministic camera.  The previous rear-only framing could hide
	# facial, garment, weapon-grip, and front-of-knee defects while still
	# producing nominal "close-up" evidence.
	player.rotation.y = PI
	_set_actor_animation(player, "Relaxed", production_pose_sample_phase(&"Relaxed"))
	player.weapon_drawn = false
	player.call("_set_combat_gear_visible",false)
	_add_player_evidence_fill(stage)
	_set_player_combat_gear_visible(false)
	_place_camera(stage + Vector3(0.75, 1.55, 1.85), stage + Vector3(0.0, 1.30, 0.0), 34.0)
	await _capture("player_closeup.png")
	# Keep all locomotion captures locked to a close full-body view.  Pixel
	# deltas then primarily measure the pose, not a large static background.
	_place_camera(stage + Vector3(1.55, 1.45, 2.75), stage + Vector3(0.0, 0.95, 0.0), 39.0)
	_set_actor_animation(player, "Idle", production_pose_sample_phase(&"Idle"))
	await _capture("player_idle_pose.png")
	_set_actor_animation(player, "Walk", production_pose_sample_phase(&"Walk"))
	await _capture("player_walk_pose.png")
	_set_actor_animation(player, "Run", production_pose_sample_phase(&"Run"))
	await _capture("player_run_pose.png")
	player.weapon_drawn = true
	player.call("_set_combat_gear_visible",true)
	_set_actor_animation(player, "Block", production_pose_sample_phase(&"Block"))
	_place_camera(stage + Vector3(1.55, 1.45, 2.75), stage + Vector3(0.0, 0.95, 0.0), 39.0)
	await _capture("player_block_pose.png")
	_remove_player_evidence_fill()


func _capture_player_facing_set() -> void:
	# Use the open northern field.  The old z=72 lane intersects a real house
	# frontage and could stop the actor while still producing a nominal image.
	var stage := Vector3(0.0, world.terrain_height(0.0, 110.0) + 0.05, 110.0)
	var start_marker := _create_player_motion_start_marker(stage)
	_place_camera(stage + Vector3(5.2, 3.4, 6.2), stage + Vector3(0.6, 1.0, -1.0), 43.0)
	player.set_physics_process(true)
	for evidence in [
		["move_forward", "player_move_forward.png", "W/forward"],
		["move_right", "player_strafe_right.png", "D/right strafe"],
	]:
		var action := StringName(str(evidence[0]))
		var file_name := str(evidence[1])
		var label := str(evidence[2])
		player.global_position = stage
		player.velocity = Vector3.ZERO
		player.yaw = 0.0
		player.rotation.y = 0.0
		for _frame in range(3):
			await get_tree().physics_frame
		Input.action_press(action)
		for _frame in range(24):
			await get_tree().physics_frame
		var travel := Vector3(player.velocity.x, 0.0, player.velocity.z)
		var visual := player.find_child("CharacterVisual", true, false) as Node3D
		var visual_forward := Vector3.ZERO if visual == null else Vector3(visual.global_transform.basis.z.x, 0.0, visual.global_transform.basis.z.z).normalized()
		var facing_dot := -1.0 if travel.length_squared() < 0.0001 else visual_forward.dot(travel.normalized())
		if facing_dot <= 0.9:
			capture_failures.append("player visual facing failed during %s (dot=%.3f)" % [label, facing_dot])
		await _capture(file_name, 2)
		Input.action_release(action)
	player.set_physics_process(false)
	start_marker.queue_free()


func _create_player_motion_start_marker(stage: Vector3) -> MeshInstance3D:
	var start_marker := MeshInstance3D.new()
	start_marker.name = "Facing evidence start marker"
	var marker_mesh := CylinderMesh.new()
	marker_mesh.top_radius = 0.22
	marker_mesh.bottom_radius = 0.28
	marker_mesh.height = 0.06
	var marker_material := StandardMaterial3D.new()
	marker_material.albedo_color = Color(0.78, 0.18, 0.07, 1.0)
	marker_material.roughness = 0.82
	marker_mesh.material = marker_material
	start_marker.mesh = marker_mesh
	capture_viewport.add_child(start_marker)
	start_marker.global_position = stage + Vector3.UP * 0.03
	return start_marker


func _has_visible_mesh(root: Node) -> bool:
	for child in root.find_children("*","MeshInstance3D",true,false):
		var mesh := child as MeshInstance3D
		if mesh.mesh != null and mesh.visible and mesh.is_visible_in_tree():
			return true
	return false


func _capture_horse_set() -> void:
	if world.horses.is_empty():
		capture_failures.append("no horse available for visual evidence")
		return
	player.visible = false
	var horse_body: Node3D = world.horses[0]
	var stage := Vector3(9.0, world.terrain_height(9.0, 72.0) + 0.08, 72.0)
	horse_body.global_position = stage
	horse_body.rotation.y = 0.0
	# Use the same production side three-quarter framing as single-item capture so
	# fore/aft gait travel remains readable without moving the horse or camera
	# between idle and walk evidence.
	_place_camera(stage + HORSE_POSE_CAMERA_OFFSET, stage + HORSE_POSE_CAMERA_TARGET, HORSE_POSE_CAMERA_FOV)
	_set_actor_animation(horse_body, "HorseIdle", production_pose_sample_phase(&"HorseIdle"))
	await _capture("horse_closeup.png")
	_set_actor_animation(horse_body, "HorseWalk", production_pose_sample_phase(&"HorseWalk"))
	await _capture("horse_walk_pose.png")
	_set_actor_animation(horse_body, "HorseGallop", production_pose_sample_phase(&"HorseGallop"))
	await _capture("horse_gallop_pose.png")
	await _capture_mounted_rider_item("alder_courser", "mounted_rider.png")
	horse_body.visible = false
	player.visible = true
	await _capture_horse_pose_item("HorseIdle", production_pose_sample_phase(&"HorseIdle"), "grey_horse_closeup.png", "grey_destrier")
	await _capture_mounted_rider_item("grey_destrier", "mounted_grey_rider.png")


func _capture_npc_faces() -> void:
	for page_index in 4:
		await _capture_npc_faces_page(page_index, "npc_faces.png" if page_index == 0 else "npc_faces_%02d.png" % (page_index + 1))


func _capture_npc_faces_page(page_index: int, file_name: String) -> void:
	var pages := [
		["maud", "osric", "elian"],
		["agnes", "rowan", "tomas"],
		["helena", "bren", "aelis"],
		["corin", "mira", "alden"],
	]
	if page_index < 0 or page_index >= pages.size():
		capture_failures.append("invalid NPC evidence page: %d" % page_index)
		return
	var stage := Vector3(0.0, world.terrain_height(0.0, 72.0) + 0.05, 72.0)
	# The player uses the same staging point; hide it so its head, hair and gear
	# cannot overlap the middle villager and invalidate the evidence.
	player.visible = false
	for npc in world.npcs:
		npc.visible = false
	var captured_ids: Array[String] = []
	for index in 3:
		var expected_id: String = pages[page_index][index]
		var npc: Node3D
		for candidate in world.npcs:
			if str(candidate.npc_id) == expected_id:
				npc = candidate
				break
		if npc == null:
			capture_failures.append("missing named NPC in evidence page: %s" % expected_id)
			continue
		npc.visible = true
		npc.global_position = stage + Vector3((index - 1) * 1.35, 0.0, 0.0)
		# MPFB characters face +Z at zero model rotation.  Body PI plus the
		# controller's visual-wrapper PI cancel, turning them toward the +Z
		# evidence camera so an "NPC faces" capture cannot silently show backs.
		npc.rotation.y = PI
		_set_actor_animation(npc, "Idle", 0.35)
		captured_ids.append(expected_id)
	_place_camera(stage + Vector3(0.0, 1.72, 3.45), stage + Vector3(0.0, 1.32, 0.0), 36.0)
	print("ALDORIA_NPC_CONTACT_SHEET page=%d ids=%s" % [page_index + 1, ",".join(captured_ids)])
	await _capture(file_name)
	player.visible = true


func _capture_world_views() -> void:
	await _capture_village_view()
	await _capture_forest_view()
	await _capture_interior_view()
	await _capture_rain_view()
	player.visible = true

func _capture_village_view() -> void:
	player.visible = false
	WorldClock.set_time(11.45)
	var lighting: Dictionary = world.lighting_diagnostics()
	var sun_energy := float(lighting.get("sun_energy",-1.0))
	var ambient_energy := float(lighting.get("ambient_energy",-1.0))
	var background_energy := float(lighting.get("background_energy",-1.0))
	var sun_direction_y := float(lighting.get("sun_direction_y",1.0))
	if sun_energy < 0.46 or sun_energy > 0.53 \
			or ambient_energy < 1.12 or ambient_energy > 1.24 \
			or background_energy < 0.60 or background_energy > 0.70 \
			or sun_direction_y >= -0.25:
		capture_failures.append(
			"village overcast lighting contract failed sun=%.3f ambient=%.3f background=%.3f direction_y=%.3f" % [
				sun_energy,ambient_energy,background_energy,sun_direction_y
			]
		)
	else:
		print(
			"ALDORIA_OVERCAST_LIGHTING hour=%.2f sun=%.3f ambient=%.3f background=%.3f direction_y=%.3f" % [
				float(lighting.get("hour",-1.0)),sun_energy,ambient_energy,background_energy,sun_direction_y
			]
		)
	# Street-level oblique framing gives the road a vanishing line and shows the
	# distinct inn, forge, work clutter and occupied work-hour frontage at readable
	# scale. The former distant axial elevation flattened Kingsmead into boxes.
	var camera_ground: float = world.terrain_height(-40.0, 7.6)
	var target_ground: float = world.terrain_height(26.0, 3.7)
	var village_camera := Vector3(-40.0, camera_ground + 2.18, 7.6)
	_place_camera(
		village_camera,
		Vector3(26.0, target_ground + 1.42, 3.7),
		48.0
	)
	var facade_diagnostics: Dictionary = world.facade_material_diagnostics(village_camera)
	var visible_houses: Dictionary = facade_diagnostics.get("houses",{})
	if visible_houses.is_empty():
		capture_failures.append("village facade diagnostics found no visible LOD0 houses")
	for house_name in visible_houses:
		var entry: Dictionary = visible_houses[house_name]
		var counts: Dictionary = entry.get("counts",{})
		var materials: Dictionary = entry.get("materials",{})
		for required_semantic in ["stone","plaster","wood","thatch"]:
			if int(counts.get(required_semantic,0)) < 1:
				capture_failures.append(
					"visible facade %s missing %s PBR binding: %s" % [
						house_name,required_semantic,JSON.stringify(entry)
					]
				)
			var material_state: Dictionary = materials.get(required_semantic,{})
			if not bool(material_state.get("has_albedo_texture",false)):
				capture_failures.append(
					"visible facade %s %s lost scanned albedo texture" % [house_name,required_semantic]
				)
		print(
			"ALDORIA_FACADE_BINDINGS house=%s distance=%.1f counts=%s materials=%s tokens=%s" % [
				house_name,float(entry.get("distance",-1.0)),JSON.stringify(counts),
				JSON.stringify(materials),JSON.stringify(entry.get("tokens",[]))
			]
		)
	print(
		"ALDORIA_FACADE_CACHE houses=%d cache=%d weather_bindings=%d wetness=%.3f" % [
			visible_houses.size(),int(facade_diagnostics.get("weather_cache_size",-1)),
			int(facade_diagnostics.get("weather_binding_count",-1)),
			float(facade_diagnostics.get("surface_wetness",-1.0))
		]
	)
	await _capture("village_street.png")

func _capture_forest_view() -> void:
	player.visible = false
	# The southwest Alderwood cluster is authored independently of village shade
	# trees and is far enough from Kingsmead that settlement silhouettes cannot
	# leak through the review frame. Its deterministic location also makes a
	# changed forest composition show up as a real visual diff.
	var forest_anchor := Vector3(-145.0,world.terrain_height(-145.0,-102.0),-102.0)
	# Stand off from the selected density anchor: the prior camera was literally
	# inside the nearest fir crown and documented needles rather than woodland.
	var forest_camera := forest_anchor + Vector3(19.5, 2.18, 25.0)
	# Clear only the immediate camera footprint, equivalent to choosing a gap
	# between trees.  Nearby crown geometry otherwise still covers the viewport.
	var hidden_camera_trees := _hide_forest_trees_near(forest_camera, 8.0)
	_place_camera(forest_camera, forest_anchor + Vector3(-2.0, 1.62, -7.0), 49.0)
	await _capture("forest.png")
	for tree in hidden_camera_trees:
		tree.visible = true

func _capture_interior_view() -> void:
	player.visible = false
	WorldClock.set_time(10.75)
	# Stage fully inside the enterable inn on a diagonal clear of its doorway,
	# front wall, central table, and bed collision.  The old z=-12.8 placement
	# sat on the frontage and the rebuilt authored shell occluded the entire view.
	var inn_base := Vector3(-24.0, world.terrain_height(-24.0, -18.0) + 0.25, -18.0)
	# Interior render budgets follow the real player, not the evidence camera.
	# Move the hidden, frozen player into the inn and force the production budget
	# refresh so a nominal interior capture cannot silently document an empty shell.
	player.global_position = inn_base + Vector3(0.0, 1.10, 0.0)
	world.call("_refresh_distance_budgets", true)
	var inn_interior := world.find_child("The Crown & Hearth Inn furnished interior render budget", true, false) as Node3D
	if inn_interior == null:
		capture_failures.append("inn furnished interior root is missing")
		return
	inn_interior.visible = true
	var visible_merged_furnishings := 0
	for child in inn_interior.find_children("*","GeometryInstance3D",true,false):
		var geometry := child as GeometryInstance3D
		var token := str(geometry.name).to_lower()
		if geometry.visible and ("timber_pbr_merged" in token or "stone_pbr_merged" in token):
			visible_merged_furnishings += 1
	var replacement_tables := inn_interior.find_children("Inn hand-planed trestle table top","",true,false).size()
	var replacement_benches := inn_interior.find_children("Inn joined oak bench seat","",true,false).size()
	# The furnished-interior budget owns the imported backdrop and replacement
	# tables, while the authored hearth is correctly parented to the enterable
	# house so its fire/light remains active with the backdrop budget disabled.
	var replacement_hearth := world.find_child("Inn broad stone hearth lintel",true,false) != null
	if visible_merged_furnishings != 0 or replacement_tables != 2 or replacement_benches != 4 or not replacement_hearth:
		capture_failures.append(
			"inn evidence retained merged furniture or lacks complete collision-aligned replacements " +
			"(merged=%d tables=%d benches=%d hearth=%d)" % [
				visible_merged_furnishings,replacement_tables,replacement_benches,int(replacement_hearth)
			]
		)
	else:
		print("ALDORIA_INN_VISUAL_REPLACEMENT merged_visible=0 tables=2 benches=4 hearth=1")
	_place_camera(
		inn_base + Vector3(3.60, 2.35, -0.85),
		inn_base + Vector3(-4.55, 1.70, 3.65),
		50.0
	)
	await _capture("interior.png", 8)

func _capture_rain_view() -> void:
	player.visible = false
	# Kingsmead Street owns puddles at x=-42,-11,7,33 around z=2..5. Frame along
	# that wet corridor rather than looking from the north into Maud's dry facade.
	var camera_ground: float = world.terrain_height(-45.0, 7.0)
	var target_ground: float = world.terrain_height(23.0, 3.5)
	var rain_camera := Vector3(-45.0, camera_ground + 2.35, 7.0)
	player.global_position = Vector3(rain_camera.x, camera_ground + 0.10, rain_camera.z)
	_place_camera(rain_camera, Vector3(23.0, target_ground + 0.72, 3.5), 45.0)
	WorldClock.call("_set_weather", "rain")
	world.call("_anchor_local_weather",rain_camera)
	# Settle through the production wetness integrator rather than mutating shader
	# parameters or waiting only long enough to capture a barely damp 0.09 state.
	world.call("_advance_surface_wetness", 14.0)
	var captured_wetness := float(world.get("_surface_wetness"))
	if captured_wetness < 0.999:
		capture_failures.append("rain evidence did not reach full production wetness: %.3f" % captured_wetness)
	var rain := world.find_child("Rain", true, false) as GPUParticles3D
	var splashes := world.find_child("Rain ground contact splashes", true, false) as GPUParticles3D
	var puddles := world.get("_wet_puddles") as Node3D
	if rain == null or splashes == null or puddles == null:
		capture_failures.append("production rain particles, splashes, or puddles are missing")
	else:
		world.call("_anchor_local_weather",rain_camera)
		rain.restart()
		splashes.restart()
		var horizontal_contact_error := Vector2(splashes.global_position.x-rain_camera.x,splashes.global_position.z-rain_camera.z).length()
		var expected_contact_y: float = world.terrain_height(rain_camera.x,rain_camera.z)+WorldBuilder.RAIN_CONTACT_GROUND_OFFSET
		var vertical_contact_error := absf(splashes.global_position.y-expected_contact_y)
		var rain_drawable := rain.process_material != null and rain.draw_pass_1 != null
		var splashes_drawable := splashes.process_material != null and splashes.draw_pass_1 != null
		if not rain.emitting or not splashes.emitting or not puddles.visible or not rain_drawable or not splashes_drawable or horizontal_contact_error > 0.05 or vertical_contact_error > 0.02:
			capture_failures.append("production rain effects are not active for rain evidence")
		else:
			print("ALDORIA_RAIN_CAPTURE weather=rain particles=1 splashes=1 puddles=1 wetness=%.3f contact_error=%.3f" % [captured_wetness,maxf(horizontal_contact_error,vertical_contact_error)])
	await _capture("rain.png", 28)
	WorldClock.call("_set_weather", "clear")


func _capture_combat() -> void:
	if world.bandits.is_empty():
		capture_failures.append("no Adventure bandit available for combat evidence")
		return
	var stage := Vector3(0.0, world.terrain_height(0.0, 72.0) + 0.05, 72.0)
	player.global_position = stage + Vector3(-0.8, 0.0, 0.0)
	# Stage a side-on duel: both actors face each other along X, rather than
	# performing attack/hit clips in unrelated directions.
	player.rotation.y = -PI / 2.0
	var bandit: Node3D = world.bandits[0]
	bandit.global_position = stage + Vector3(0.8, 0.0, 0.0)
	bandit.rotation.y = PI / 2.0
	bandit.visible = true
	player.weapon_drawn = true
	player.call("_set_combat_gear_visible",true)
	_set_actor_animation(player, "AttackHeavy", 0.50)
	_set_actor_animation(bandit, "Hit", 0.31)
	# An oblique camera preserves the face-to-face duel while exposing blade reach
	# and the hit reaction's depth; the old exact side view collapsed both poses.
	_place_camera(stage + Vector3(-2.65, 1.85, 3.55), stage + Vector3(0.0, 1.12, 0.0), 39.0)
	await _capture("combat.png")


static func production_pose_sample_phase(requested: StringName) -> float:
	match requested:
		&"Walk":
			# Authored left/right contact separation is strongest around the
			# opposite-foot contact, not the former near-midstance 0.27 sample.
			return PLAYER_WALK_EVIDENCE_PHASE
		&"HorseWalk":
			# Direct curve inspection of the shipped four-beat walk places its
			# strongest readable limb separation at this quarter-cycle sample.
			return HORSE_WALK_EVIDENCE_PHASE
		&"Run", &"HorseGallop":
			return 0.31
		&"Block":
			return 0.45
		&"HorseIdle":
			return 0.32
		_:
			return 0.35


static func horse_pose_camera_offset() -> Vector3:
	return HORSE_POSE_CAMERA_OFFSET


func _set_actor_animation(actor: Node, requested: String, normalized_time: float) -> void:
	var animator := actor.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if animator == null or not animator.has_animation(requested):
		capture_failures.append("%s has no animation '%s'" % [actor.name, requested])
		return
	var animation := animator.get_animation(requested)
	var sample_phase := clampf(normalized_time, 0.0, 1.0)
	var sample_time := animation.length * sample_phase
	animator.speed_scale = 1.0
	# Zero blend is essential for evidence: the skeleton must show the requested
	# production clip immediately, not a partially unresolved blend from the
	# controller's previously active idle state.
	animator.play(requested, 0.0)
	animator.seek(sample_time, true)
	# `pause()` clears current_animation in this imported rig and left the skeleton
	# at idle despite a nominal seek. Apply once, then freeze time without losing
	# the active animation/pose.
	animator.advance(0.0)
	animator.speed_scale = 0.0
	var active := animator.current_animation == StringName(requested)
	var phase_applied := absf(animator.current_animation_position - sample_time) <= 0.002
	if not active or not phase_applied:
		capture_failures.append("%s did not apply production animation '%s' at phase %.3f" % [actor.name, requested, sample_phase])
	print("ALDORIA_PRODUCTION_POSE_SAMPLE actor=%s animation=%s phase=%.3f active=%d frozen=%d" % [actor.name, requested, sample_phase, int(active), int(is_zero_approx(animator.speed_scale))])


func _place_camera(position: Vector3, target: Vector3, fov: float) -> void:
	camera.global_position = position
	camera.fov = fov
	camera.look_at(target, Vector3.UP)


func _densest_forest_anchor() -> Vector3:
	var trees: Array[Node3D] = []
	for node in world.find_children("*", "Node3D", true, false):
		if node is Node3D and str(node.name).begins_with("Alderwood Tree"):
			trees.append(node)
	if trees.is_empty():
		return Vector3(120.0, world.terrain_height(120.0, 70.0), 70.0)
	var best := trees[0]
	var best_neighbors := -1
	for candidate in trees:
		var neighbors := 0
		for other in trees:
			if candidate.global_position.distance_to(other.global_position) < 42.0:
				neighbors += 1
		if neighbors > best_neighbors:
			best = candidate
			best_neighbors = neighbors
	return best.global_position


func _hide_forest_trees_near(position: Vector3, radius: float) -> Array[Node3D]:
	var hidden: Array[Node3D] = []
	for node in world.find_children("*", "Node3D", true, false):
		if node is Node3D and str(node.name).begins_with("Alderwood Tree") and node.global_position.distance_to(position) < radius:
			node.visible = false
			hidden.append(node)
	return hidden


func _capture(file_name: String, settle_frames := 4) -> void:
	for _frame in range(settle_frames):
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	# Hold the viewport texture and CPU image only for the duration of this save.
	# A short-lived capture process must not carry an extra RefCounted texture
	# reference into RenderingDevice finalization.
	var viewport_texture: ViewportTexture = capture_viewport.get_texture()
	var image: Image = viewport_texture.get_image()
	if image == null or image.is_empty():
		capture_failures.append("viewport returned an empty image for %s" % file_name)
		viewport_texture = null
		return
	if image.get_width() < 1280 or image.get_height() < 720:
		capture_failures.append("%s is below 1280x720 (%dx%d)" % [file_name, image.get_width(), image.get_height()])
		image = null
		viewport_texture = null
		return
	var path := ProjectSettings.globalize_path(EVIDENCE_ROOT + file_name)
	var error := image.save_png(path)
	if error != OK:
		capture_failures.append("failed to save %s: %s" % [file_name, error_string(error)])
	else:
		captured_files += 1
	image = null
	viewport_texture = null


func _finish(code: int) -> void:
	# Preserve the complete Forward+ frame through PNG save, then dismantle GPU
	# producers in dependency order. Immediate SceneTree quit retained HDRI
	# radiance/render-target textures; freeing a still-animating horse in one frame
	# previously
	# crashed Metal. Stop producers first, detach texture-owning environment
	# resources, disable 3D submission, and give deferred frees several frames.
	if camera:
		camera.current = false
	for animator in find_children("*", "AnimationPlayer", true, false):
		(animator as AnimationPlayer).stop()
		(animator as AnimationPlayer).clear_caches()
	for particles in find_children("*", "GPUParticles3D", true, false):
		var gpu_particles := particles as GPUParticles3D
		gpu_particles.emitting = false
		gpu_particles.process_material = null
		gpu_particles.draw_pass_1 = null
	for environment_node in find_children("*", "WorldEnvironment", true, false):
		var world_environment := environment_node as WorldEnvironment
		var environment := world_environment.environment
		if environment:
			environment.ssr_enabled = false
			environment.ssil_enabled = false
			environment.sdfgi_enabled = false
			environment.ssao_enabled = false
			environment.volumetric_fog_enabled = false
			environment.glow_enabled = false
			var sky := environment.sky
			if sky:
				var sky_material := sky.sky_material
				if sky_material is PanoramaSkyMaterial:
					(sky_material as PanoramaSkyMaterial).panorama = null
				sky.sky_material = null
				environment.sky = null
		world_environment.environment = null
	# Submit the final HDRI/sky detachment while the private scenario and root
	# RenderingDevice are still alive, then drain its radiance texture releases.
	for _frame in range(2):
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	RenderingServer.force_sync()
	for _frame in range(8):
		await get_tree().process_frame
	RenderingServer.force_sync()
	player = null
	if camera:
		camera.queue_free()
		camera = null
	if world:
		world.queue_free()
		world = null
	for _frame in range(8):
		await get_tree().process_frame
	# Destroy the private World3D and its HDRI radiance/render-target resources
	# while the root renderer is still alive to drain queued RID releases.
	if capture_viewport:
		capture_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		capture_viewport.disable_3d = true
		capture_viewport.queue_free()
		capture_viewport = null
	for _frame in range(6):
		await get_tree().process_frame
	# Use the renderer-level synchronization point. The main RenderingDevice is
	# not a local device and rejects a direct sync() call on Metal.
	RenderingServer.force_sync()
	for _frame in range(4):
		await get_tree().process_frame
	get_tree().quit(code)
