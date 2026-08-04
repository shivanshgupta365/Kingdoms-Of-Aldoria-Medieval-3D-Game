class_name AldoriaPerformanceProbe
extends Node

## Production-shipped performance driver. The release pipeline starts this
## through the exact exported application so editor-only test code can never be
## mistaken for shipping-binary performance evidence.

const ADVENTURE_MODE := 0
const BENCHMARK_RESOLUTION := Vector2i(1920, 1080)
const INITIAL_WARMUP_FRAMES := 180
const SCENARIO_SETTLE_FRAMES := 60
const SCENARIO_SAMPLE_FRAMES := 240

var world
var camera: Camera3D


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	call_deferred("_run")


func _run() -> void:
	if DisplayServer.get_name().to_lower().contains("headless"):
		printerr("PERFORMANCE FAIL: real Forward+ renderer required")
		get_tree().quit(1)
		return
	var rendering_method := String(RenderingServer.get_current_rendering_method())
	if rendering_method != "forward_plus":
		printerr("PERFORMANCE FAIL: Forward+ required, active rendering method is ", rendering_method)
		get_tree().quit(1)
		return
	# Ignore user display settings. Every acceptance run must exercise the same
	# 1920x1080 Forward+ workload and must not be capped by monitor vsync.
	var window := get_window()
	window.mode = Window.MODE_WINDOWED
	window.size = BENCHMARK_RESOLUTION
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for _frame in 4:
		await get_tree().process_frame
	GameFlow.start_mode(ADVENTURE_MODE)
	var preset := _requested_preset()
	var load_started := Time.get_ticks_usec()
	world = load("res://scripts/world/world_builder.gd").new()
	add_child(world)
	world.apply_graphics_preset(preset)
	var load_ms := float(Time.get_ticks_usec() - load_started) / 1000.0
	_build_benchmark_camera()
	for _frame in INITIAL_WARMUP_FRAMES:
		await get_tree().process_frame

	var scenarios: Array[Dictionary] = [
		{
			"name": "village",
			"camera": Vector3(0.0, 3.8, 64.0),
			"target": Vector3(0.0, 2.1, 0.0),
			"actor": Vector3(0.0, world.terrain_height(0.0, 24.0) + 0.1, 24.0),
			"weather": "clear",
		},
		{
			"name": "forest",
			"camera": Vector3(140.0, world.terrain_height(140.0, 96.0) + 4.0, 96.0),
			"target": Vector3(118.0, world.terrain_height(118.0, 68.0) + 4.2, 68.0),
			"actor": Vector3(126.0, world.terrain_height(126.0, 76.0) + 0.1, 76.0),
			"weather": "overcast",
		},
		{
			"name": "camp_rain",
			"camera": Vector3(113.0, world.terrain_height(113.0, -112.0) + 5.2, -112.0),
			"target": Vector3(92.0, world.terrain_height(92.0, -138.0) + 1.8, -138.0),
			"actor": Vector3(103.0, world.terrain_height(103.0, -124.0) + 0.1, -124.0),
			"weather": "rain",
		},
		{
			"name": "inn_interior",
			"camera": Vector3(-23.0, world.terrain_height(-24.0, -18.0) + 2.0, -15.5),
			"target": Vector3(-24.0, world.terrain_height(-24.0, -18.0) + 1.25, -19.0),
			"actor": Vector3(-24.0, world.terrain_height(-24.0, -18.0) + 0.2, -17.0),
			"weather": "clear",
		},
	]
	var all_frame_times: Array[float] = []
	var scenario_results: Array[Dictionary] = []
	var worst_scenario := ""
	var worst_scenario_fps := INF
	for scenario in scenarios:
		var result := await _measure_scenario(scenario)
		scenario_results.append(result)
		all_frame_times.append_array(result["frame_times"])
		if float(result["average_fps"]) < worst_scenario_fps:
			worst_scenario = str(result["name"])
			worst_scenario_fps = float(result["average_fps"])
		print(
			"ALDORIA_PERFORMANCE_SCENARIO preset=%s name=%s average_fps=%.2f minimum_fps=%.2f p99_slow_frame_fps=%.2f frames=%d"
			% [
				preset,
				result["name"],
				result["average_fps"],
				result["minimum_fps"],
				result["p99_slow_frame_fps"],
				SCENARIO_SAMPLE_FRAMES,
			]
		)
	var combined := _frame_metrics(all_frame_times)
	var viewport_size := Vector2i(get_viewport().get_visible_rect().size)
	var actual_window_size := window.size
	print(
		"ALDORIA_PERFORMANCE_MEASURED preset=%s resolution=%dx%d window=%dx%d rendering_method=%s render_scale=%.2f taa=%d load_ms=%.2f average_fps=%.2f minimum_fps=%.2f p99_slow_frame_fps=%.2f frames=%d worst_scenario=%s worst_scenario_fps=%.2f scenarios=%d"
		% [
			preset,
			viewport_size.x,
			viewport_size.y,
			actual_window_size.x,
			actual_window_size.y,
			rendering_method,
			get_viewport().scaling_3d_scale,
			int(get_viewport().use_taa),
			load_ms,
			combined["average_fps"],
			combined["minimum_fps"],
			combined["p99_slow_frame_fps"],
			all_frame_times.size(),
			worst_scenario,
			worst_scenario_fps,
			scenario_results.size(),
		]
	)
	if camera:
		camera.current = false
		camera.queue_free()
		camera = null
	world.queue_free()
	for _frame in 12:
		await get_tree().process_frame
	get_tree().quit(0)


func _requested_preset() -> String:
	var args := OS.get_cmdline_args()
	for user_arg in OS.get_cmdline_user_args():
		if user_arg not in args:
			args.append(user_arg)
	for argument in args:
		if argument == "--performance-preset":
			return "Performance"
		if argument.begins_with("--aldoria-performance-preset="):
			return "Performance" if argument.get_slice("=", 1).to_lower() == "performance" else "Quality"
	return "Quality"


func _build_benchmark_camera() -> void:
	for node in get_tree().get_nodes_in_group("player"):
		var player_camera := (node as Node).find_child("PlayerCamera", true, false) as Camera3D
		if player_camera:
			player_camera.current = false
	camera = Camera3D.new()
	camera.name = "PerformanceBenchmarkCamera"
	camera.fov = 52.0
	camera.current = true
	add_child(camera)


func _measure_scenario(scenario: Dictionary) -> Dictionary:
	WorldClock.call("_set_weather", str(scenario["weather"]))
	var actor := world.player as CharacterBody3D
	if actor:
		actor.global_position = scenario["actor"]
		actor.velocity = Vector3.ZERO
	camera.global_position = scenario["camera"]
	camera.look_at(scenario["target"], Vector3.UP)
	var rain := world.find_child("Rain", true, false) as GPUParticles3D
	if rain and str(scenario["weather"]) == "rain":
		rain.global_position = camera.global_position + Vector3.UP * 14.0
		rain.restart()
	if world.has_method("_refresh_distance_budgets"):
		world.call("_refresh_distance_budgets", true)
	for _frame in SCENARIO_SETTLE_FRAMES:
		await get_tree().process_frame
	var frame_times: Array[float] = []
	var previous := Time.get_ticks_usec()
	for _frame in SCENARIO_SAMPLE_FRAMES:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		frame_times.append(float(now - previous) / 1000000.0)
		previous = now
	var metrics := _frame_metrics(frame_times)
	metrics["name"] = str(scenario["name"])
	metrics["frame_times"] = frame_times
	return metrics


func _frame_metrics(frame_times: Array[float]) -> Dictionary:
	var ordered := frame_times.duplicate()
	ordered.sort()
	var total := 0.0
	for duration in ordered:
		total += duration
	var frame_count := ordered.size()
	var p99_index := mini(frame_count - 1, int(ceil(frame_count * 0.99)) - 1)
	return {
		"average_fps": frame_count / maxf(total, 0.000001),
		"minimum_fps": 1.0 / maxf(ordered[-1], 0.000001),
		"p99_slow_frame_fps": 1.0 / maxf(ordered[p99_index], 0.000001),
	}
