extends Node3D

const EVIDENCE_PATH := "res://tests/evidence/mounted_rider.png"

var player: PlayerController
var horse_body: CharacterBody3D
var horse: HorseController
var camera: Camera3D

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name().to_lower().contains("headless"):
		printerr("MOUNTED CAPTURE FAIL: real renderer required")
		get_tree().quit(1)
		return
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(1280, 720)
	GameFlow.start_mode(0)
	_build_stage()
	_spawn_actors()
	for _frame in range(20):
		await get_tree().process_frame
	player.set_physics_process(false)
	horse.set_physics_process(false)
	# The minimal evidence plane is visual-only. Reset the actors after imports
	# settle so gravity during warm-up cannot sink them below that plane.
	horse_body.global_position = Vector3(0.0, 0.05, 0.0)
	horse_body.velocity = Vector3.ZERO
	player.global_position = Vector3(1.5, 0.05, 0.0)
	player.velocity = Vector3.ZERO
	var gameplay_camera := player.find_child("PlayerCamera", true, false) as Camera3D
	if gameplay_camera:
		gameplay_camera.current = false
	camera.current = true
	var mounted_ok := player.mount(horse)
	if not mounted_ok:
		printerr("MOUNTED CAPTURE FAIL: production mount transition rejected")
		get_tree().quit(1)
		return
	# Do not repair the seat transform in the evidence harness. `mount()` must
	# establish the production rider position and heading by itself.
	horse.call("_update_visual_animation")
	player.call("_update_mounted_animation", true)
	for _frame in range(8):
		await get_tree().process_frame
	var rider_visual := player.find_child("CharacterVisual", true, false) as Node3D
	var animator := player.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var seat_error := player.global_position.distance_to(horse.get_rider_position())
	var seat_transform_error := player.global_position.distance_to(horse.get_rider_transform().origin)
	var complete_gait_set := animator != null
	if animator:
		for clip_name in PlayerController.REQUIRED_MOUNTED_ANIMATIONS:
			complete_gait_set = complete_gait_set and animator.has_animation(clip_name)
	var horse_sync := horse.rider_animation_sync_state()
	var phase_error := 1.0
	var speed_error := 1.0
	if animator and animator.current_animation_length > 0.0001 and bool(horse_sync.get("valid", false)):
		var rider_phase := fposmod(animator.current_animation_position / animator.current_animation_length, 1.0)
		phase_error = PlayerController.normalized_phase_distance(rider_phase, float(horse_sync.get("normalized_phase", 0.0)))
		var expected_speed := PlayerController.synchronized_animation_speed_scale(float(horse_sync.get("normalized_rate", 0.0)), animator.current_animation_length)
		speed_error = absf(animator.speed_scale - expected_speed)
	var contact_errors := player.mounted_attachment_errors()
	var contact_complete := contact_errors.size() == 7
	var rein_contact := contact_complete and float(contact_errors.get("rein_left", INF)) <= PlayerController.MOUNTED_REIN_GRIP_TOLERANCE_M and float(contact_errors.get("rein_right", INF)) <= PlayerController.MOUNTED_REIN_GRIP_TOLERANCE_M
	var stirrup_contact := contact_complete and float(contact_errors.get("stirrup_left", INF)) <= PlayerController.MOUNTED_STIRRUP_SOLE_TOLERANCE_M and float(contact_errors.get("stirrup_right", INF)) <= PlayerController.MOUNTED_STIRRUP_SOLE_TOLERANCE_M
	var pelvis_contact := contact_complete and float(contact_errors.get("pelvis_seat", INF)) <= PlayerController.MOUNTED_PELVIS_SEAT_TOLERANCE_M
	var thigh_contact := contact_complete and float(contact_errors.get("thigh_left_clearance", INF)) >= PlayerController.MOUNTED_MIN_THIGH_CLEARANCE_M and float(contact_errors.get("thigh_left_clearance", INF)) <= PlayerController.MOUNTED_MAX_THIGH_CLEARANCE_M and float(contact_errors.get("thigh_right_clearance", INF)) >= PlayerController.MOUNTED_MIN_THIGH_CLEARANCE_M and float(contact_errors.get("thigh_right_clearance", INF)) <= PlayerController.MOUNTED_MAX_THIGH_CLEARANCE_M
	var dedicated_scene := horse.resolved_visual_scene_path() == "res://assets/animals/alder_courser.glb"
	var authored_markers := horse.required_markers_resolved()
	var visible_rider := player.mounted_rider_visual_ready() and rider_visual != null and rider_visual.visible and rider_visual.is_visible_in_tree() and _has_visible_mesh(rider_visual)
	if not visible_rider or seat_error > 0.03 or seat_transform_error > 0.03 or animator == null or animator.current_animation != &"RideIdle" or not complete_gait_set or phase_error > 0.035 or speed_error > 0.015 or not dedicated_scene or not authored_markers or not rein_contact or not stirrup_contact or not pelvis_contact or not thigh_contact:
		printerr("MOUNTED CAPTURE FAIL: visible=", visible_rider, " seat_error=", seat_error, " animation=", animator.current_animation if animator else "missing")
		get_tree().quit(1)
		return
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var error := image.save_png(ProjectSettings.globalize_path(EVIDENCE_PATH))
	if error != OK:
		printerr("MOUNTED CAPTURE FAIL: save error ", error_string(error))
		get_tree().quit(1)
		return
	var expected_dismount := horse.get_dismount_position()
	player.dismount()
	if player.global_position.distance_to(expected_dismount) > 0.05 or not player.mounted_rider_visual_ready():
		printerr("MOUNTED CAPTURE FAIL: dismount position/visibility invalid")
		get_tree().quit(1)
		return
	print("ALDORIA_MOUNTED_CAPTURE_PASS mount_id=alder_courser scene=dedicated authored_markers=true visible=true seat_error=", seat_error, " seat_transform_error=", seat_transform_error, " rein_contact=true stirrup_contact=true pelvis_contact=true thigh_contact=true animation=RideIdle gait_set=RideIdle,RideWalk,RideTrot,RideGallop phase_sync=true speed_sync=true dismount=true resolution=", image.get_size())
	get_tree().quit(0)

func _has_visible_mesh(root: Node) -> bool:
	for child in root.find_children("*", "MeshInstance3D", true, false):
		var mesh := child as MeshInstance3D
		if mesh.mesh != null and mesh.visible and mesh.is_visible_in_tree():
			return true
	return false

func _build_stage() -> void:
	var environment_node := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.36, 0.48, 0.57)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.72, 0.78, 0.82)
	environment.ambient_light_energy = 0.7
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment_node.environment = environment
	add_child(environment_node)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, -32.0, 0.0)
	sun.light_color = Color(1.0, 0.87, 0.72)
	sun.light_energy = 1.6
	sun.shadow_enabled = true
	add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(26.0, 26.0)
	var ground_material := StandardMaterial3D.new()
	ground_material.albedo_color = Color(0.11, 0.19, 0.09)
	ground_material.roughness = 0.94
	plane.material = ground_material
	ground.mesh = plane
	add_child(ground)
	var ground_body := StaticBody3D.new()
	ground_body.name = "Mounted evidence collision floor"
	var ground_collision := CollisionShape3D.new()
	var ground_shape := BoxShape3D.new()
	ground_shape.size = Vector3(26.0, 0.2, 26.0)
	ground_collision.shape = ground_shape
	ground_body.add_child(ground_collision)
	ground_body.position.y = -0.1
	add_child(ground_body)
	camera = Camera3D.new()
	camera.fov = 34.0
	# Near-side profile makes calf/stirrup penetration impossible to hide behind
	# the horse's chest, while retaining enough angle to read the seated torso.
	camera.position = Vector3(5.2, 2.15, 0.9)
	add_child(camera)
	camera.look_at(Vector3(0.0, 1.12, 0.0), Vector3.UP)
	camera.current = true

func _spawn_actors() -> void:
	horse_body = CharacterBody3D.new()
	horse_body.name = "MountedCaptureHorse"
	horse_body.position = Vector3(0.0, 0.05, 0.0)
	horse = HorseController.new()
	horse.name = "HorseController"
	var authored_definition := load("res://data/mounts/alder_courser.tres") as MountDefinition
	if authored_definition == null:
		printerr("MOUNTED CAPTURE FAIL: Alder Courser MountDefinition is missing")
		get_tree().quit(1)
		return
	horse.definition = authored_definition.duplicate(true) as MountDefinition
	horse.mount_id = horse.definition.id
	horse.display_name = horse.definition.display_name
	horse_body.add_child(horse)
	add_child(horse_body)
	player = PlayerController.new()
	player.name = "MountedCapturePlayer"
	player.position = Vector3(1.5, 0.05, 0.0)
	add_child(player)
