class_name EnduranceDriver
extends Node

# This driver is intentionally dormant unless Main receives --aldoria-endurance
# together with --autostart=adventure. It uses the production input map and
# controller paths; it never teleports an actor or calls mount/combat methods.

enum Phase { WARMUP, APPROACH_HORSE, MOUNT_WAIT, RIDE, DISMOUNT_WAIT, FOOT_LOOP }

const HEARTBEAT_SECONDS := 10.0
const SAMPLE_SECONDS := 0.25
const MAX_FRAME_TRAVEL := 2.5

var _world: WorldBuilder
var _player: PlayerController
var _target_seconds := 1800.0
var _test_mode := false
var _phase := Phase.WARMUP
var _phase_started := 0.0
var _elapsed := 0.0
var _heartbeat_elapsed := 0.0
var _sample_elapsed := 0.0
var _heartbeat_sequence := 0
var _final_emitted := false
var _held: Dictionary = {}
var _tap_release_at: Dictionary = {}
var _horse_body: CharacterBody3D
var _horse: HorseController
var _last_player_position := Vector3.ZERO
var _last_horse_position := Vector3.ZERO
var _last_clock_hour := 0.0
var _npc_previous: Dictionary = {}
var _npc_initial: Dictionary = {}
var _npc_schedule_destination: Dictionary = {}
var _moved_npc_ids: Dictionary = {}
var _was_mounted := false
var _last_aim_time := -10.0
var _last_horse_progress_time := 0.0
var _ride_recovery_until := 0.0
var _ride_recovery_side := 1.0

var player_distance := 0.0
var horse_distance := 0.0
var npc_distance := 0.0
var input_events := 0
var meaningful_actions := 0
var walk_inputs := 0
var sprint_inputs := 0
var turn_inputs := 0
var jump_actions := 0
var dodge_actions := 0
var attack_actions := 0
var block_actions := 0
var interact_actions := 0
var mount_transitions := 0
var mounts := 0
var dismounts := 0
var rider_visible_checks := 0
var rider_aligned_checks := 0
var rider_failures := 0
var facing_failures := 0
var facing_samples := 0
var weather_changes := 0
var npc_routine_changes := 0
var world_clock_advance := 0.0

func configure(world: WorldBuilder, target_seconds: float, test_mode: bool) -> void:
	_world = world
	_target_seconds = maxf(1.0, target_seconds)
	_test_mode = test_mode

func _ready() -> void:
	process_physics_priority = -100
	if _world == null or _world.player == null:
		_emit_terminal("fail", "missing_world_or_player")
		return
	_player = _world.player
	_last_player_position = _player.global_position
	_last_clock_hour = WorldClock.hour
	if not _world.horses.is_empty():
		_horse_body = _world.horses[0]
		_horse = _horse_body.get_node_or_null("HorseController") as HorseController
		_last_horse_position = _horse_body.global_position
	for npc in _world.npcs:
		_npc_previous[npc.npc_id] = npc.global_position
		_npc_initial[npc.npc_id] = npc.global_position
		_npc_schedule_destination[npc.npc_id] = npc.get("_schedule_destination")
	WorldClock.weather_changed.connect(_on_weather_changed)
	print(
		"ALDORIA_GAMEPLAY_ENDURANCE_START version=1 target_seconds=%d test_mode=%d start_hour=%.3f npc_count=%d horse_count=%d"
		% [roundi(_target_seconds), int(_test_mode), WorldClock.hour, _world.npcs.size(), _world.horses.size()]
	)

func _physics_process(delta: float) -> void:
	if _final_emitted or _player == null:
		return
	_elapsed += delta
	_heartbeat_elapsed += delta
	_sample_elapsed += delta
	_release_taps()
	_accumulate_progress()
	_track_mount_transition()
	if _sample_elapsed >= SAMPLE_SECONDS:
		_sample_elapsed = fmod(_sample_elapsed, SAMPLE_SECONDS)
		_sample_gameplay_state()
	_drive_phase()
	var heartbeat_interval := 1.0 if _test_mode else HEARTBEAT_SECONDS
	if _heartbeat_elapsed >= heartbeat_interval:
		_heartbeat_elapsed = fmod(_heartbeat_elapsed, heartbeat_interval)
		_emit_heartbeat()
	if _elapsed >= _target_seconds:
		_release_all_inputs()
		var status := "complete"
		var reason := "target_elapsed"
		if _test_mode:
			var short_pass := mounts >= 1 and dismounts >= 1 and horse_distance >= 3.0 and player_distance >= 8.0 and rider_failures == 0 and facing_failures == 0
			status = "pass" if short_pass else "fail"
			reason = "short_regression" if short_pass else "short_metrics_missing"
		_emit_terminal(status, reason)

func _drive_phase() -> void:
	var phase_elapsed := _elapsed - _phase_started
	match _phase:
		Phase.WARMUP:
			if phase_elapsed >= (0.4 if _test_mode else 1.0):
				_change_phase(Phase.APPROACH_HORSE)
		Phase.APPROACH_HORSE:
			if _horse_body == null:
				_change_phase(Phase.FOOT_LOOP)
				return
			_aim_player_at(_horse_body.global_position)
			# The horses are tethered immediately north of the stable's back wall.
			# Approach from that same open side; approaching from +Z asks the real
			# controller to run through the authored back-wall collision.  Camera yaw
			# is still driven through a mouse input event, so the production ray points
			# back toward the horse before the interaction input is sent.
			var staging_point := _horse_body.global_position + Vector3(0.0, 0.0, -2.6)
			var staging_distance := _horizontal(staging_point - _player.global_position).length()
			if staging_distance > 0.45:
				_drive_player_toward(staging_point)
				_set_action(&"sprint", true)
			else:
				_release_movement()
				_change_phase(Phase.MOUNT_WAIT)
		Phase.MOUNT_WAIT:
			if _player.mounted_horse != null:
				_change_phase(Phase.RIDE)
				return
			_aim_player_at(_horse_body.global_position)
			if phase_elapsed >= 0.45 and (interact_actions == 0 or fmod(phase_elapsed, 1.5) < 0.08):
				_tap_action(&"interact")
			if phase_elapsed > (8.0 if _test_mode else 18.0):
				_change_phase(Phase.APPROACH_HORSE)
		Phase.RIDE:
			_drive_horse(phase_elapsed)
			var ride_seconds := maxf(3.0, _target_seconds * 0.28) if _test_mode else 105.0
			if phase_elapsed >= ride_seconds:
				_release_movement()
				_tap_action(&"interact")
				_change_phase(Phase.DISMOUNT_WAIT)
		Phase.DISMOUNT_WAIT:
			if _player.mounted_horse == null:
				_change_phase(Phase.FOOT_LOOP)
			elif phase_elapsed >= 1.5 and fmod(phase_elapsed, 1.5) < 0.08:
				_tap_action(&"interact")
		Phase.FOOT_LOOP:
			_drive_foot_loop(phase_elapsed)

func _drive_foot_loop(phase_elapsed: float) -> void:
	var cycle := fmod(phase_elapsed, 24.0)
	_set_action(&"move_forward", cycle < 8.0)
	_set_action(&"move_right", cycle >= 8.0 and cycle < 12.0)
	_set_action(&"move_back", cycle >= 12.0 and cycle < 20.0)
	_set_action(&"move_left", cycle >= 20.0)
	_set_action(&"sprint", cycle < 8.0 or (cycle >= 12.0 and cycle < 20.0))
	var block_window := fmod(phase_elapsed, 21.0) < 1.4
	_set_action(&"block", block_window)
	if _crossed_interval(phase_elapsed, 11.0): _tap_action(&"jump")
	if _crossed_interval(phase_elapsed, 17.0): _tap_action(&"dodge")
	if _crossed_interval(phase_elapsed, 13.0): _tap_action(&"light_attack")
	if _crossed_interval(phase_elapsed, 29.0): _tap_action(&"heavy_attack")

func _drive_horse(phase_elapsed: float) -> void:
	# Long, perfectly straight test input eventually meets a market stall, tree,
	# or wall and stops proving riding. Recover exactly as a player would: back
	# away while turning, then ride out on the new heading. No transform or mount
	# API is touched by the acceptance driver.
	if _elapsed - _last_horse_progress_time > 0.85 and _elapsed >= _ride_recovery_until:
		_ride_recovery_side *= -1.0
		_ride_recovery_until = _elapsed + 2.6
	var recovering := _elapsed < _ride_recovery_until
	var recovery_elapsed := 2.6 - (_ride_recovery_until - _elapsed)
	var reversing := recovering and recovery_elapsed < 1.15
	_set_action(&"move_forward", not reversing)
	_set_action(&"move_back", reversing)
	_set_action(&"sprint", not reversing)
	if recovering:
		_set_action(&"move_right", _ride_recovery_side > 0.0)
		_set_action(&"move_left", _ride_recovery_side < 0.0)
		return
	# Broad alternating turns keep the route inside the authored region and make
	# steering/facing checks cover more than one heading.
	var steering_cycle := fmod(phase_elapsed, 18.0)
	_set_action(&"move_right", steering_cycle < 3.0 or (steering_cycle >= 12.0 and steering_cycle < 15.0))
	_set_action(&"move_left", steering_cycle >= 6.0 and steering_cycle < 9.0)

func _crossed_interval(phase_elapsed: float, interval: float) -> bool:
	var previous := maxf(0.0, phase_elapsed - get_physics_process_delta_time())
	return floori(previous / interval) < floori(phase_elapsed / interval)

func _change_phase(next: int) -> void:
	_release_movement()
	_phase = next
	_phase_started = _elapsed

func _aim_player_at(target: Vector3) -> void:
	if _elapsed - _last_aim_time < 0.22:
		return
	_last_aim_time = _elapsed
	var offset := target - _player.global_position
	offset.y = 0.0
	if offset.length_squared() < 0.01:
		return
	var desired_yaw := atan2(-offset.normalized().x, -offset.normalized().z)
	# Use an explicit target-minus-current delta. This avoids the easy-to-reverse
	# angle_difference argument convention that made the first driver orbit away
	# from the stable while still accumulating misleading travel distance.
	var yaw_delta := wrapf(desired_yaw - _player.yaw, -PI, PI)
	if absf(yaw_delta) < 0.015:
		return
	var sensitivity := maxf(AudioService.camera_sensitivity, 0.1)
	var motion := InputEventMouseMotion.new()
	motion.relative = Vector2(clampf(-yaw_delta / (0.0025 * sensitivity), -800.0, 800.0), 0.0)
	Input.parse_input_event(motion)
	input_events += 1
	turn_inputs += 1

func _drive_player_toward(target: Vector3) -> void:
	var desired := _horizontal(target - _player.global_position).normalized()
	var forward := Vector3(-sin(_player.yaw), 0.0, -cos(_player.yaw))
	var right := Vector3(cos(_player.yaw), 0.0, -sin(_player.yaw))
	var forward_amount := desired.dot(forward)
	var right_amount := desired.dot(right)
	_set_action(&"move_forward", forward_amount > 0.18)
	_set_action(&"move_back", forward_amount < -0.18)
	_set_action(&"move_right", right_amount > 0.18)
	_set_action(&"move_left", right_amount < -0.18)

func _set_action(action: StringName, pressed: bool) -> void:
	if bool(_held.get(action, false)) == pressed:
		return
	_held[action] = pressed
	var event := InputEventAction.new()
	event.action = action
	event.pressed = pressed
	Input.parse_input_event(event)
	input_events += 1
	if not pressed:
		return
	if action in [&"move_forward", &"move_back"]: walk_inputs += 1
	elif action in [&"move_left", &"move_right"]: turn_inputs += 1
	elif action == &"sprint": sprint_inputs += 1
	elif action == &"jump": jump_actions += 1; meaningful_actions += 1
	elif action == &"dodge": dodge_actions += 1; meaningful_actions += 1
	elif action in [&"light_attack", &"heavy_attack"]: attack_actions += 1; meaningful_actions += 1
	elif action == &"block": block_actions += 1; meaningful_actions += 1
	elif action == &"interact": interact_actions += 1; meaningful_actions += 1

func _tap_action(action: StringName) -> void:
	if bool(_held.get(action, false)):
		return
	_set_action(action, true)
	_tap_release_at[action] = _elapsed + 0.08

func _release_taps() -> void:
	for action in _tap_release_at.keys():
		if _elapsed >= float(_tap_release_at[action]):
			_set_action(action, false)
			_tap_release_at.erase(action)

func _release_movement() -> void:
	for action in [&"move_forward", &"move_back", &"move_left", &"move_right", &"sprint"]:
		_set_action(action, false)

func _release_all_inputs() -> void:
	for action in _held.keys():
		if bool(_held[action]):
			_set_action(action, false)
	_tap_release_at.clear()

func _accumulate_progress() -> void:
	var player_step := _horizontal(_player.global_position - _last_player_position).length()
	if player_step <= MAX_FRAME_TRAVEL:
		player_distance += player_step
	_last_player_position = _player.global_position
	if _horse_body:
		var horse_step := _horizontal(_horse_body.global_position - _last_horse_position).length()
		if horse_step <= MAX_FRAME_TRAVEL:
			horse_distance += horse_step
			if horse_step > 0.018:
				_last_horse_progress_time = _elapsed
		_last_horse_position = _horse_body.global_position
	var current_hour := WorldClock.hour
	world_clock_advance += fposmod(current_hour - _last_clock_hour, 24.0)
	_last_clock_hour = current_hour
	for npc in _world.npcs:
		var previous: Vector3 = _npc_previous.get(npc.npc_id, npc.global_position)
		var step := _horizontal(npc.global_position - previous).length()
		if step <= MAX_FRAME_TRAVEL:
			npc_distance += step
		_npc_previous[npc.npc_id] = npc.global_position
		var initial: Vector3 = _npc_initial.get(npc.npc_id, npc.global_position)
		if _horizontal(npc.global_position - initial).length() >= 1.0:
			_moved_npc_ids[npc.npc_id] = true
		var schedule_destination: Vector3 = npc.get("_schedule_destination")
		var previous_destination: Vector3 = _npc_schedule_destination.get(npc.npc_id, schedule_destination)
		if not schedule_destination.is_equal_approx(previous_destination):
			npc_routine_changes += 1
			_npc_schedule_destination[npc.npc_id] = schedule_destination

func _track_mount_transition() -> void:
	var mounted := _player.mounted_horse != null
	if mounted == _was_mounted:
		return
	_was_mounted = mounted
	mount_transitions += 1
	if mounted: mounts += 1
	else: dismounts += 1
	if mounted:
		_last_horse_progress_time = _elapsed
		_ride_recovery_until = 0.0

func _sample_gameplay_state() -> void:
	if _player.mounted_horse:
		# A visible CharacterVisual parent is not enough: the historical
		# horse-simulator regression left that node visible while every rider
		# mesh was hidden. Exercise the production mesh-aware contract instead.
		if _player.mounted_rider_visual_ready(): rider_visible_checks += 1
		else: rider_failures += 1
		var seat_error := _player.global_position.distance_to(_player.mounted_horse.get_rider_position())
		if seat_error <= 0.35: rider_aligned_checks += 1
		else: rider_failures += 1
		# Reversing a horse intentionally moves opposite its facing. Count facing
		# quality during forward riding/turning, not during obstacle back-out.
		if _horse_body and not Input.is_action_pressed("move_back") and _horizontal(_horse_body.velocity).length() > 1.0 and _elapsed - _phase_started > 1.0:
			_sample_facing(_horse_body, "HorseVisual")
			var rider_forward := _horizontal(-_player.global_transform.basis.z).normalized()
			var travel := _horizontal(_horse_body.velocity).normalized()
			facing_samples += 1
			if rider_forward.dot(travel) < 0.2: facing_failures += 1
	elif _horizontal(_player.velocity).length() > 1.0 and _elapsed - _phase_started > 1.0:
		_sample_facing(_player, "CharacterVisual")

func _sample_facing(actor: Node3D, visual_name: String) -> void:
	var visual := actor.find_child(visual_name, true, false) as Node3D
	var travel := _horizontal(actor.velocity)
	if visual == null or travel.length_squared() < 0.01:
		return
	var authored_forward := _horizontal(visual.global_transform.basis.z).normalized()
	facing_samples += 1
	if authored_forward.dot(travel.normalized()) < 0.2:
		facing_failures += 1

func _on_weather_changed(_weather: String) -> void:
	weather_changes += 1

func _emit_heartbeat() -> void:
	_heartbeat_sequence += 1
	print("ALDORIA_GAMEPLAY_ENDURANCE_HEARTBEAT " + _metric_fields("running", "heartbeat"))

func _emit_terminal(status: String, reason: String) -> void:
	if _final_emitted:
		return
	_final_emitted = true
	print("ALDORIA_GAMEPLAY_ENDURANCE_FINAL " + _metric_fields(status, reason))
	if _test_mode:
		get_tree().quit.call_deferred(0 if status == "pass" else 1)

func _metric_fields(status: String, reason: String) -> String:
	return (
		"status=%s reason=%s seq=%d elapsed=%.2f phase=%s player_distance=%.2f horse_distance=%.2f horse_gap=%.2f "
		+ "player_x=%.2f player_z=%.2f player_vx=%.2f player_vz=%.2f player_yaw=%.3f on_floor=%d blocker=%s "
		+ "npc_distance=%.2f npc_moved=%d npc_routine_changes=%d input_events=%d meaningful_actions=%d "
		+ "walk_inputs=%d sprint_inputs=%d turn_inputs=%d jump_actions=%d dodge_actions=%d attack_actions=%d "
		+ "block_actions=%d interact_actions=%d mount_transitions=%d mounts=%d dismounts=%d "
		+ "rider_visible_checks=%d rider_aligned_checks=%d rider_failures=%d facing_samples=%d facing_failures=%d "
		+ "clock_advance=%.3f weather_changes=%d mounted=%d"
	) % [
		status, reason, _heartbeat_sequence, _elapsed, str(Phase.keys()[_phase]).to_lower(),
		player_distance, horse_distance, (_horizontal(_horse_body.global_position - _player.global_position).length() if _horse_body else -1.0),
		_player.global_position.x, _player.global_position.z, _player.velocity.x, _player.velocity.z, _player.yaw, int(_player.is_on_floor()), _player_blocker_label(),
		npc_distance, _moved_npc_ids.size(), npc_routine_changes,
		input_events, meaningful_actions, walk_inputs, sprint_inputs, turn_inputs, jump_actions,
		dodge_actions, attack_actions, block_actions, interact_actions, mount_transitions, mounts,
		dismounts, rider_visible_checks, rider_aligned_checks, rider_failures, facing_samples,
		facing_failures, world_clock_advance, weather_changes, int(_player != null and _player.mounted_horse != null),
	]

static func _horizontal(value: Vector3) -> Vector3:
	return Vector3(value.x, 0.0, value.z)

func _player_blocker_label() -> String:
	for collision_index in _player.get_slide_collision_count():
		var collision := _player.get_slide_collision(collision_index)
		var normal := collision.get_normal()
		if absf(normal.y) >= 0.7:
			continue
		var collider := collision.get_collider() as Node
		var label := str(collider.name) if collider else "unknown"
		return "%s_%.2f_%.2f_%.2f" % [label.replace(" ", "_"), normal.x, normal.y, normal.z]
	return "none"

func _exit_tree() -> void:
	_release_all_inputs()
