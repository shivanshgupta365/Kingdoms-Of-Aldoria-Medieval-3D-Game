class_name NPCController
extends CharacterBody3D

const NPC_VISUAL_SIGNATURES := {
	"maud": {"asset":"villager_maud"},
	"osric": {"asset":"villager_osric"},
	"elian": {"asset":"villager_elian"},
	"agnes": {"asset":"villager_agnes"},
	"rowan": {"asset":"villager_rowan"},
	"tomas": {"asset":"villager_tomas"},
	"helena": {"asset":"villager_helena"},
	"bren": {"asset":"villager_bren"},
	"aelis": {"asset":"villager_aelis"},
	"corin": {"asset":"villager_corin"},
	"mira": {"asset":"villager_mira"},
	"alden": {"asset":"villager_alden"},
}

# The generated Viking tunic normal embedded in the current resident GLBs is
# solid black rather than tangent-space blue. Godot decodes it as a maximal
# invalid direction, creating jagged black lighting tears across torso and
# sleeves. Keep geometry/skinning, replace the colour atlas with deterministic
# woven dye, and explicitly disable that corrupt normal until a clean re-export.
# Small outward-only X/Z adjustments break the repeated tunic profile without
# shrinking cloth into the body, moving bones, or adding a rigid accessory.
const NPC_GARMENT_FINISHES := {
	"maud": {"base_color":Color(0.46,0.20,0.17), "roughness":0.87, "outline_scale":Vector2(1.020,1.006), "seed":11},
	"osric": {"base_color":Color(0.28,0.39,0.21), "roughness":0.89, "outline_scale":Vector2(1.015,1.016), "seed":23},
	"elian": {"base_color":Color(0.31,0.35,0.37), "roughness":0.84, "outline_scale":Vector2(1.026,1.020), "seed":37},
	"agnes": {"base_color":Color(0.48,0.34,0.20), "roughness":0.90, "outline_scale":Vector2(1.008,1.010), "seed":41},
	"rowan": {"base_color":Color(0.22,0.37,0.25), "roughness":0.91, "outline_scale":Vector2(1.012,1.008), "seed":53},
	"tomas": {"base_color":Color(0.25,0.30,0.45), "roughness":0.86, "outline_scale":Vector2(1.024,1.012), "seed":67},
	"helena": {"base_color":Color(0.36,0.45,0.28), "roughness":0.92, "outline_scale":Vector2(1.006,1.022), "seed":71},
	"bren": {"base_color":Color(0.25,0.34,0.40), "roughness":0.85, "outline_scale":Vector2(1.028,1.014), "seed":83},
	"aelis": {"base_color":Color(0.47,0.27,0.19), "roughness":0.91, "outline_scale":Vector2(1.004,1.008), "seed":97},
	"corin": {"base_color":Color(0.40,0.33,0.22), "roughness":0.90, "outline_scale":Vector2(1.016,1.024), "seed":101},
	"mira": {"base_color":Color(0.40,0.25,0.38), "roughness":0.88, "outline_scale":Vector2(1.010,1.004), "seed":113},
	"alden": {"base_color":Color(0.22,0.39,0.39), "roughness":0.92, "outline_scale":Vector2(1.008,1.028), "seed":127},
}

const WALK_STRIDE_METERS := 1.55
const RUN_STRIDE_METERS := 2.25

@export var npc_id := "villager"
@export var display_name := "Villager"
@export var role := "Villager"
@export var work_position := Vector3.ZERO
@export var meal_position := Vector3.ZERO
@export var home_position := Vector3.ZERO
@export var dialogue_lines: Array[String] = ["Good day, traveller."]
@export var quest_flag := ""
@export var visual_variant := "villager"
@export var schedule: NPCSchedule
@export var interaction: Interactable
@export var head_look_distance := 6.0

var _agent: NavigationAgent3D
var _visual: Node3D
var _target := Vector3.ZERO
var _line_index := 0
var _schedule_refresh := 0.0
var _animator: AnimationPlayer
var _active_animation := &""
var _action_animation_time := 0.0
var _wander_timer := 0.0
var _door_check_timer := 0.0
var _managed_door: DoorController
var _managed_door_should_close := false
var _skeleton: Skeleton3D
var _body_collision: CollisionShape3D
var _head_bone_index := -1
var _head_yaw := 0.0
var _head_pitch := 0.0
var _schedule_destination := Vector3(INF, INF, INF)
var _schedule_target_updates := 0
var _was_fleeing := false
var _schedule_period := "work"
var _merchant_stock: Array[Dictionary] = []

static func identity_signatures() -> Dictionary:
	return NPC_VISUAL_SIGNATURES.duplicate(true)

static func identity_signature_for(id: String) -> Dictionary:
	return (NPC_VISUAL_SIGNATURES.get(id, {}) as Dictionary).duplicate(true)

static func resident_garment_finish_for(id: String) -> Dictionary:
	return (NPC_GARMENT_FINISHES.get(id, {}) as Dictionary).duplicate(true)

static func garment_finishes_are_valid() -> bool:
	if NPC_GARMENT_FINISHES.size() != NPC_VISUAL_SIGNATURES.size():
		return false
	var seeds: Dictionary = {}
	var palette: Dictionary = {}
	for id in NPC_VISUAL_SIGNATURES:
		if not NPC_GARMENT_FINISHES.has(id):
			return false
		var finish: Dictionary = NPC_GARMENT_FINISHES[id]
		for key in ["base_color","roughness","outline_scale","seed"]:
			if not finish.has(key):
				return false
		var base_color: Color = finish.get("base_color",Color.BLACK)
		var roughness := float(finish.get("roughness",0.0))
		var outline_scale: Vector2 = finish.get("outline_scale",Vector2.ZERO)
		var seed := int(finish.get("seed",-1))
		if base_color.get_luminance() < 0.24 or roughness < 0.82 or roughness > 0.94:
			return false
		if outline_scale.x < 1.0 or outline_scale.x > 1.03:
			return false
		if outline_scale.y < 1.0 or outline_scale.y > 1.03:
			return false
		if seeds.has(seed):
			return false
		var palette_key := base_color.to_html(false)
		if palette.has(palette_key):
			return false
		seeds[seed] = true
		palette[palette_key] = true
	return true

static func identity_signatures_are_valid() -> bool:
	if NPC_VISUAL_SIGNATURES.size() != 12:
		return false
	var unique: Dictionary = {}
	for id in NPC_VISUAL_SIGNATURES:
		var signature: Dictionary = NPC_VISUAL_SIGNATURES[id]
		if signature.size() != 1 or not signature.has("asset"):
			return false
		var asset := str(signature["asset"])
		if asset != "villager_%s" % id or unique.has(asset):
			return false
		unique[asset] = id
	return unique.size() == 12

static func is_npc_skin_surface_identity(mesh_name: String, material_name := "") -> bool:
	var lowered_mesh := mesh_name.to_lower()
	var lowered_material := material_name.to_lower()
	# MPFB prefixes every fitted part and material with the body object name, so
	# a broad ``contains("body")`` also catches brows, teeth, pants and boots.
	# Only the terminal body mesh or exact ``*.body`` material is photographed
	# skin.  The villager token prevents unrelated equipment body meshes from
	# satisfying either fallback.
	return (
		(lowered_mesh.contains("villager_") and lowered_mesh.ends_with("_body"))
		or (lowered_material.begins_with("villager_") and lowered_material.ends_with("_body.body"))
	)

static func is_npc_tunic_surface_identity(mesh_name: String, material_name := "") -> bool:
	var lowered_mesh := mesh_name.to_lower()
	var lowered_material := material_name.to_lower()
	return (
		(lowered_mesh.contains("villager_") and
			lowered_mesh.ends_with("_body_rehmanpolanski_viking_tunic"))
		or (lowered_material.begins_with("villager_") and
			lowered_material.ends_with("_body.rehmanpolanski_viking_tunic"))
	)

static func clean_wool_pixel(base_color: Color, x: int, y: int, seed: int) -> Color:
	# Two broad, offset thread waves plus a low-amplitude integer fleck prevent
	# a visible checker while keeping every pixel well above corrupt-atlas black.
	var warp_x := sin((float(x)+float(seed))*0.41+sin(float(y)*0.13)*0.72)
	var warp_y := sin((float(y)-float(seed))*0.57+sin(float(x)*0.17)*0.55)
	var fleck := float(posmod(x*17+y*31+seed*13,29))/28.0-0.5
	var value := clampf(0.91+warp_x*0.032+warp_y*0.024+fleck*0.028,0.82,0.98)
	return Color(base_color.r*value,base_color.g*value,base_color.b*value,1.0)

static func create_clean_wool_texture(base_color: Color, seed: int) -> ImageTexture:
	var image := Image.create_empty(96,96,false,Image.FORMAT_RGBA8)
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			image.set_pixel(x,y,clean_wool_pixel(base_color,x,y,seed))
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

static func sanitize_npc_tunic_material(material: BaseMaterial3D,
		clean_wool_texture: Texture2D, roughness: float) -> void:
	material.albedo_texture = clean_wool_texture
	material.albedo_color = Color.WHITE
	material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	material.metallic = 0.0
	material.roughness = roughness
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	# Every current resident tunic embeds a 512x512 RGB(0,0,0) normal. Leaving
	# either the texture or feature flag active makes the Forward+ key light
	# render its invalid tangent vectors as the observed jagged black tears.
	material.normal_texture = null
	material.normal_enabled = false

static func sanitize_npc_skin_material(material: BaseMaterial3D) -> void:
	# All current resident bodies also embed a solid-black generated normal and
	# a packed roughness channel fixed at zero. Keep the photographed opaque
	# albedo, but remove only those proven-corrupt generated maps so neck,
	# forearms and hands receive stable matte lighting.
	material.normal_texture = null
	material.normal_enabled = false
	material.roughness_texture = null
	material.metallic_texture = null
	material.metallic = 0.0
	material.roughness = 0.83
	material.subsurf_scatter_enabled = true
	material.subsurf_scatter_skin_mode = true
	material.subsurf_scatter_strength = 0.05

var _steering_velocity := Vector3.ZERO
var _avoidance_safe_velocity := Vector3.ZERO
var _avoidance_velocity_ready := false
var _route_points: Array[Vector3] = []
var _route_index := 0
var _route_destination := Vector3(INF,INF,INF)
var _route_blocked := false

func _ready() -> void:
	# Run the gaze layer after imported AnimationPlayers at the default priority.
	process_priority = 10
	if not identity_signatures_are_valid():
		push_error("NPC visual identity signature table is incomplete or contains clones")
	if not garment_finishes_are_valid():
		push_error("NPC garment finish table is incomplete, unsafe, or visually duplicated")
	add_to_group("interactable")
	if interaction == null:
		interaction = Interactable.new()
	interaction.maximum_distance = maxf(0.0, interaction.maximum_distance)
	if schedule == null:
		schedule = NPCSchedule.new()
		schedule.npc_id = npc_id
		schedule.display_name = display_name
		schedule.role = role
		schedule.work_position = work_position
		schedule.meal_position = meal_position
		schedule.home_position = home_position
	if role == "Merchant" and _merchant_stock.is_empty():
		_merchant_stock = _default_merchant_stock()
	_agent = NavigationAgent3D.new()
	_agent.name = "NavigationAgent3D"
	_agent.path_height_offset = 0.05
	# Schedules use authored beds, workstations, and door-side exterior anchors.
	# Godot's one-metre defaults leave a full body-width gap at those points and
	# made arrival checks depend on which side of the last path corner was chosen.
	_agent.path_desired_distance = 0.45
	_agent.target_desired_distance = 0.65
	_agent.radius = 0.45
	_agent.max_speed = 2.2
	_agent.avoidance_enabled = true
	_agent.neighbor_distance = 6.0
	_agent.max_neighbors = 10
	_agent.time_horizon_agents = 1.2
	_agent.time_horizon_obstacles = 1.5
	_agent.velocity_computed.connect(_on_avoidance_velocity_computed)
	add_child(_agent)
	_body_collision = CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.38
	shape.height = 1.75
	_body_collision.shape = shape
	_body_collision.position.y = 0.9
	add_child(_body_collision)
	_load_visual()
	WorldClock.time_changed.connect(_on_time_changed)
	WorldClock.weather_changed.connect(_on_weather_changed)
	_on_time_changed(WorldClock.hour)

func _physics_process(delta: float) -> void:
	_action_animation_time = maxf(0.0, _action_animation_time - delta)
	_wander_timer = maxf(0.0, _wander_timer - delta)
	_door_check_timer = maxf(0.0, _door_check_timer - delta)
	_schedule_refresh -= delta
	if _schedule_refresh <= 0.0:
		_schedule_refresh = 4.0
		_on_time_changed(WorldClock.hour)
	var threat := _nearest_active_bandit(12.0)
	if threat:
		_was_fleeing = true
		var away := global_position - threat.global_position
		away.y = 0.0
		_set_navigation_destination(global_position+away.normalized()*10.0,false)
	elif _was_fleeing:
		# Once danger has passed, explicitly return to the current schedule anchor.
		# Repeated time signals are otherwise ignored so a wander destination can
		# live long enough for the NPC to actually reach it.
		_was_fleeing = false
		_apply_schedule_target(WorldClock.hour, true)
	elif _can_wander_at_work() and _wander_timer <= 0.0 and _horizontal_distance_to(_target) < 0.8:
		_wander_timer = 6.0 + float(absi(hash(npc_id + str(roundi(WorldClock.hour)))) % 6)
		var angle := float(absi(hash(npc_id + str(WorldClock.day))) % 628) * 0.01
		_set_navigation_destination(schedule.work_position+Vector3(cos(angle),0.0,sin(angle))*2.2,true)
	# Test tooling and save restoration may author `_target` directly. Reconcile
	# that final semantic target into a physical waypoint route without requiring
	# callers to know the route planner API.
	if not _target.is_equal_approx(_route_destination):
		_set_navigation_destination(_target,true)
	_advance_navigation_route()
	if _door_check_timer <= 0.0:
		_door_check_timer = 0.6
		_update_route_door()
	if _route_blocked:
		# A failed collision graph is a real stop, not permission to steer toward
		# the final semantic target.  Keep gravity/animation alive while holding all
		# horizontal motion until a later schedule or forced repath succeeds.
		_agent.velocity = Vector3.ZERO
		_steering_velocity = Vector3.ZERO
		_avoidance_safe_velocity = Vector3.ZERO
		_avoidance_velocity_ready = false
		velocity.x = move_toward(velocity.x,0.0,8.0*delta)
		velocity.z = move_toward(velocity.z,0.0,8.0*delta)
		if not is_on_floor():
			velocity.y -= 19.6*delta
		move_and_slide()
		_update_visual_animation()
		return
	# Collision-graph corners, bridge anchors, and door points are authoritative:
	# the coarse navigation grid must not replace a safe corner with a wall-cutting
	# shortcut.  After authored points exhaust, NavigationAgent may follow a live
	# target that moved during travel.
	var next := _target
	var following_authored_route := _route_index < _route_points.size()
	if _route_index < _route_points.size():
		next = _route_points[_route_index]
	var authored_next := next
	var planner := _route_planner()
	var direct_collision_steering := following_authored_route or (planner != null and planner.has_method("route_point_uses_direct_collision_steering") and bool(planner.call("route_point_uses_direct_collision_steering",authored_next)))
	# NavigationAgent paths are advanced lazily. Godot requires this call every
	# physics frame after a target is assigned; checking `is_navigation_finished`
	# first can leave a short first leg permanently in its initial finished state.
	var agent_next := _agent.get_next_path_position()
	var agent_finished := _agent.is_navigation_finished()
	var agent_step := agent_next-global_position
	agent_step.y = 0.0
	var authored_step := authored_next-global_position
	authored_step.y = 0.0
	if not agent_finished and not direct_collision_steering:
		# Interior/ramp waypoints can sit above the coarse navigation grid. If the
		# agent returns its parent position while still claiming an unfinished path,
		# preserve the authored collision-aware waypoint instead of steering to zero.
		if agent_step.length_squared() > 0.0225 or authored_step.length() <= 0.45:
			next = agent_next
	var offset := next - global_position
	offset.y = 0.0
	if offset.length() > 0.45:
		var move_speed := 3.8 if threat else 2.0
		_steering_velocity.x = move_toward(_steering_velocity.x, offset.normalized().x * move_speed, 5.0 * delta)
		_steering_velocity.z = move_toward(_steering_velocity.z, offset.normalized().z * move_speed, 5.0 * delta)
	else:
		_steering_velocity.x = move_toward(_steering_velocity.x, 0.0, 6.0 * delta)
		_steering_velocity.z = move_toward(_steering_velocity.z, 0.0, 6.0 * delta)
	_agent.velocity = _steering_velocity
	var path_cannot_advance := authored_step.length() > 0.45 and (agent_finished or agent_step.length_squared() <= 0.0225)
	# Avoidance is advisory; CharacterBody collision remains authoritative. When
	# the coarse nav grid cannot represent a raised interior waypoint it returns a
	# zero safe velocity forever, so use the authored door/aisle route directly.
	var resolved_horizontal := _steering_velocity if direct_collision_steering or path_cannot_advance or not _avoidance_velocity_ready else _avoidance_safe_velocity
	velocity.x = resolved_horizontal.x
	velocity.z = resolved_horizontal.z
	if Vector2(velocity.x, velocity.z).length_squared() > 0.01:
		rotation.y = lerp_angle(rotation.y, atan2(-velocity.x, -velocity.z), 5.0 * delta)
	if not is_on_floor():
		velocity.y -= 19.6 * delta
	move_and_slide()
	_update_visual_animation()

func _on_avoidance_velocity_computed(safe_velocity: Vector3) -> void:
	_avoidance_safe_velocity = Vector3(safe_velocity.x, 0.0, safe_velocity.z)
	_avoidance_velocity_ready = true

func _process(delta: float) -> void:
	_update_head_look(delta)

func get_interaction_prompt(_actor: Node) -> String:
	var quest_prompt := QuestService.npc_prompt_for_stage(npc_id, display_name)
	if not quest_prompt.is_empty():
		return quest_prompt
	if role == "Merchant":
		return "Trade with %s" % display_name
	return "Speak with %s · %s" % [display_name, role]

func get_interaction_definition() -> Interactable:
	if interaction == null:
		interaction = Interactable.new()
	return interaction

func interact(actor: Node) -> void:
	_play_action_animation(&"Talk", 1.8)
	if npc_id == "maud" and QuestService.active and QuestService.stage == QuestService.OUTCOME_STAGE:
		GameFlow.show_choice("Steward Maud", "The supplies are safe. Do we show mercy to the desperate, or send them to the Crown's cells?", ["Mercy", "Justice"])
		return
	if QuestService.completed and role not in ["Merchant", "Herbalist"]:
		GameFlow.show_dialogue(display_name, outcome_reaction_for(npc_id, QuestService.outcome))
		return
	var contextual_flag := QuestService.npc_flag_for_stage(npc_id)
	if not contextual_flag.is_empty():
		if not QuestService.active and contextual_flag == "spoke_maud":
			QuestService.start()
		GameFlow.show_dialogue(display_name, QuestService.npc_dialogue_for_stage(npc_id, contextual_flag))
		QuestService.mark(contextual_flag)
		return
	if role == "Merchant" and actor is PlayerController:
		GameFlow.show_shop(display_name, _merchant_stock)
		return
	if role == "Herbalist" and actor is PlayerController:
		GameFlow.show_dialogue(display_name, "The red-tipped feverroot grows along the wet forest edge. Gather it carefully.")
		return
	var line := dialogue_lines[_line_index % dialogue_lines.size()]
	_line_index += 1
	GameFlow.show_dialogue(display_name, line)
	if quest_flag:
		if not QuestService.active and quest_flag == "spoke_maud":
			QuestService.start()
		QuestService.mark(quest_flag)

static func outcome_reaction_for(id: String, outcome: String) -> String:
	var mercy := outcome == "Mercy"
	if id == "maud":
		return (
			"Mercy bought Kingsmead peace without another grave. Now we must make that trust hold."
			if mercy else
			"The Crown has its prisoners and Kingsmead has its warning. Justice carries a colder peace."
		)
	if id == "bren":
		return (
			"I will watch the road, and the spared men, closely. Your mercy is now my responsibility too."
			if mercy else
			"The prisoners are bound for the Crown's cells. The north road should remain quiet for a while."
		)
	return (
		"People are still arguing about your mercy, but the grain is home and no family mourns another death."
		if mercy else
		"The supplies are back, though the prison cart left the village quieter than before."
	)

func _on_time_changed(hour: float) -> void:
	_apply_schedule_target(hour)

func _on_weather_changed(_weather: String) -> void:
	_apply_schedule_target(WorldClock.hour)

func _apply_schedule_target(hour: float, force := false) -> void:
	var next_period := _period_for(hour, WorldClock.weather)
	var destination := home_position if next_period == "shelter" else (schedule.target_for_hour(hour) if schedule else work_position)
	if not force and destination.is_equal_approx(_schedule_destination) and next_period == _schedule_period:
		return
	_schedule_period = next_period
	_schedule_destination = destination
	_set_navigation_destination(destination,true)
	_schedule_target_updates += 1

func _set_navigation_destination(destination: Vector3, force: bool) -> void:
	_target = destination
	if not force and _route_destination.distance_to(destination) < 1.25 and _route_index < _route_points.size():
		return
	_route_destination = destination
	_route_points.clear()
	_route_index = 0
	_route_blocked = false
	_avoidance_safe_velocity = Vector3.ZERO
	_avoidance_velocity_ready = false
	var planner := _route_planner()
	if planner:
		var planned: Array = planner.call("plan_actor_route",global_position,destination,_agent.radius)
		for point in planned:
			if point is Vector3:
				_route_points.append(point)
		if _route_points.is_empty():
			_route_blocked = true
			_agent.target_position = global_position
			return
	else:
		_route_points.append(destination)
	_agent.target_position = _route_points[0]

func _advance_navigation_route() -> void:
	if _route_blocked:
		_agent.target_position = global_position
		return
	while _route_index < _route_points.size():
		var point := _route_points[_route_index]
		if Vector2(global_position.x,global_position.z).distance_to(Vector2(point.x,point.z)) > maxf(0.72,_agent.path_desired_distance):
			break
		_route_index += 1
		if _route_index < _route_points.size():
			_agent.target_position = _route_points[_route_index]
	if _route_index >= _route_points.size():
		_agent.target_position = _route_destination

func _route_planner() -> Node:
	var cursor: Node = get_parent()
	while cursor:
		if cursor.has_method("plan_actor_route"):
			return cursor
		cursor = cursor.get_parent()
	return null

func _period_for(hour: float, weather: String) -> String:
	if weather == "rain":
		return "shelter"
	if schedule == null:
		return "work"
	if hour >= schedule.home_start or hour < schedule.work_start:
		return "home"
	if hour >= schedule.meal_start and hour < schedule.meal_start + 1.5:
		return "meal"
	return "work"

func _can_wander_at_work() -> bool:
	return WorldClock.weather != "rain" and _period_for(WorldClock.hour, WorldClock.weather) == "work" and _schedule_period == "work"

func _horizontal_distance_to(destination: Vector3) -> float:
	return Vector2(global_position.x, global_position.z).distance_to(Vector2(destination.x, destination.z))

func _default_merchant_stock() -> Array[Dictionary]:
	return [
		{"id":"travellers_bread", "price":4, "stock":8},
		{"id":"hemp_rope", "price":6, "stock":5},
		{"id":"dried_venison", "price":8, "stock":4},
	]

func serialize_state() -> Dictionary:
	return {
		"id": npc_id,
		"position": [global_position.x, global_position.y, global_position.z],
		"rotation_y": rotation.y,
		"line_index": _line_index,
		"target": [_target.x, _target.y, _target.z],
		"schedule_destination": [_schedule_destination.x, _schedule_destination.y, _schedule_destination.z],
		"schedule_period": _schedule_period,
		"wander_timer": _wander_timer,
		"merchant_stock": _merchant_stock.duplicate(true),
	}

func restore_state(data: Dictionary) -> void:
	# Route-door ownership is transient, not save data. Keeping an old reference
	# while moving this NPC to a restored position can make its next physics tick
	# close a door that the save explicitly restored open, or prevent it from
	# managing the door on its new route.
	_managed_door = null
	_managed_door_should_close = false
	_door_check_timer = 0.0
	global_position = _array_to_vec3(data.get("position", []), global_position)
	rotation.y = float(data.get("rotation_y", rotation.y))
	_line_index = maxi(0, int(data.get("line_index", 0)))
	_schedule_period = str(data.get("schedule_period", _period_for(WorldClock.hour, WorldClock.weather)))
	_schedule_destination = _array_to_vec3(data.get("schedule_destination", []), schedule.target_for_hour(WorldClock.hour) if schedule else work_position)
	_target = _array_to_vec3(data.get("target", []), _schedule_destination)
	_wander_timer = maxf(0.0, float(data.get("wander_timer", 0.0)))
	if role == "Merchant" and data.has("merchant_stock"):
		_merchant_stock.clear()
		for saved_entry in data.get("merchant_stock", []):
			if saved_entry is Dictionary:
				_merchant_stock.append((saved_entry as Dictionary).duplicate(true))
		if _merchant_stock.is_empty():
			_merchant_stock = _default_merchant_stock()
	_set_navigation_destination(_target,true)
	_steering_velocity = Vector3.ZERO
	_avoidance_safe_velocity = Vector3.ZERO
	_avoidance_velocity_ready = false
	_agent.velocity = Vector3.ZERO

static func _array_to_vec3(value: Variant, fallback: Vector3) -> Vector3:
	if value is Array and value.size() == 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return fallback

func _nearest_active_bandit(max_distance: float) -> Node3D:
	if not GameFlow.rules.hostile_ai_enabled:
		return null
	var nearest: Node3D = null
	var nearest_distance := max_distance
	for candidate in get_tree().get_nodes_in_group("damageable"):
		if candidate == self or not candidate is BanditController or not candidate.visible:
			continue
		var distance := global_position.distance_to(candidate.global_position)
		if distance < nearest_distance:
			nearest = candidate
			nearest_distance = distance
	return nearest

func _update_route_door() -> void:
	# A nearby door is not necessarily part of this NPC's journey. The old radial
	# check let an idle villager open any house beside a work or conversation spot,
	# and no actor ever accepted responsibility for closing the slab afterwards.
	var relevant := _nearby_route_door()
	if relevant != null:
		if _managed_door != null and _managed_door != relevant:
			_try_close_managed_door()
			if _managed_door != null:
				return
		if _managed_door == null:
			_managed_door = relevant
			_managed_door_should_close = not relevant.is_open
		if not _managed_door.is_open:
			_managed_door.set_open_state(true, true)
		return
	_try_close_managed_door()


func _nearby_route_door() -> DoorController:
	var nearest: DoorController
	var nearest_distance := 3.2
	for candidate in get_tree().get_nodes_in_group("interactable"):
		if candidate is not DoorController:
			continue
		var door := candidate as DoorController
		if not door.enabled or not _remaining_route_uses_door(door):
			continue
		var distance := global_position.distance_to(door.global_position)
		if distance < nearest_distance:
			nearest = door
			nearest_distance = distance
	return nearest


func _remaining_route_uses_door(door: DoorController) -> bool:
	if door == null or _route_blocked or _route_index >= _route_points.size():
		return false
	var house := door.get_parent() as Node3D
	if house == null:
		return false
	# Looking through the next four authored legs covers the outside/inside pair
	# without making a far-away building relevant merely because a later schedule
	# target happens to be indoors.
	var cursor := global_position
	var finish := mini(_route_points.size(), _route_index + 4)
	for index in range(_route_index, finish):
		var point := _route_points[index]
		if _route_segment_crosses_door(house, door, cursor, point):
			return true
		cursor = point
	return false


static func _route_segment_crosses_door(house: Node3D, door: DoorController, start: Vector3, finish: Vector3) -> bool:
	var local_start := house.to_local(start)
	var local_finish := house.to_local(finish)
	var gate_z := door.position.z
	var delta_z := local_finish.z-local_start.z
	if absf(delta_z) <= 0.0001:
		return false
	var crossing := (gate_z-local_start.z)/delta_z
	if crossing < -0.02 or crossing > 1.02:
		return false
	var crossing_x := lerpf(local_start.x,local_finish.x,clampf(crossing,0.0,1.0))
	# Enterable facades expose a 2.5 m navigation aperture. Keep the relevance
	# band inside it so a parallel route along the wall cannot open the door.
	return absf(crossing_x) <= 1.20


func _try_close_managed_door() -> void:
	if _managed_door == null or not is_instance_valid(_managed_door):
		_managed_door = null
		_managed_door_should_close = false
		return
	if _doorway_is_occupied(_managed_door):
		return
	if _managed_door_should_close and _managed_door.is_open:
		_managed_door.set_open_state(false, true)
	_managed_door = null
	_managed_door_should_close = false


func _doorway_is_occupied(door: DoorController) -> bool:
	var house := door.get_parent() as Node3D
	var planner := _route_planner()
	if house == null or planner == null:
		return false
	for candidate in planner.find_children("*", "CharacterBody3D", true, false):
		var body := candidate as CharacterBody3D
		if body == null or not body.is_inside_tree():
			continue
		var local := house.to_local(body.global_position)
		if absf(local.x) <= 1.45 and absf(local.z-door.position.z) <= 1.40:
			return true
		# Do not close against a second resident who has committed to the same
		# doorway but has not yet entered the narrow physical occupancy band.
		if body is NPCController and body != self:
			var other := body as NPCController
			if other.global_position.distance_to(door.global_position) <= 3.2 and other._remaining_route_uses_door(door):
				return true
	return false

func _load_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "NPCVisual"
	_visual.rotation.y = PI
	add_child(_visual)
	var signature := identity_signature_for(npc_id)
	if signature.is_empty():
		push_error("Missing authored NPC visual identity signature for %s" % npc_id)
		return
	var expected_variant := str(signature["asset"])
	if visual_variant != npc_id:
		push_error("NPC %s requested mismatched visual variant %s" % [npc_id, visual_variant])
	var path := "res://assets/characters/%s.glb" % expected_variant
	if not ResourceLoader.exists(path):
		push_error("Required NPC visual is missing for %s: %s" % [display_name, path])
		return
	var scene: PackedScene = load(path)
	var model := scene.instantiate()
	_visual.add_child(model)
	_apply_visual_material_finish(model)
	_configure_character_lods(model)
	_fit_body_collision(model)
	var skeletons := model.find_children("*", "Skeleton3D", true, false)
	if not skeletons.is_empty():
		_skeleton = skeletons[0] as Skeleton3D
		_head_bone_index = _skeleton.find_bone(&"head")
	_animator = model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if _animator:
		for animation_name in [&"Idle", &"Walk", &"Run", &"Work", &"Sit", &"Sleep"]:
			if _animator.has_animation(animation_name):
				_animator.get_animation(animation_name).loop_mode = Animation.LOOP_LINEAR
		_update_visual_animation()
		# Named villagers should not breathe, turn and begin work in lockstep.
		# Speed and phase offsets are deliberately small so the authored gait is
		# preserved while a group no longer reads as duplicated mannequins.
		var phase_seed := absi(hash(npc_id + "animation"))
		_animator.speed_scale = 0.94 + float(phase_seed % 13) * 0.01
		if _animator.current_animation_length > 0.0:
			_animator.seek(fmod(float(phase_seed % 997) * 0.013, _animator.current_animation_length), true)

static func head_look_angles(local_direction: Vector3) -> Vector2:
	if local_direction.length_squared() <= 0.0001:
		return Vector2.ZERO
	var horizontal := Vector2(local_direction.x, local_direction.z).length()
	var yaw := clampf(atan2(local_direction.x, local_direction.z), deg_to_rad(-55.0), deg_to_rad(55.0))
	# Source humanoids face local +Z. Negative X rotation raises that axis.
	var pitch := clampf(-atan2(local_direction.y, maxf(horizontal, 0.001)), deg_to_rad(-24.0), deg_to_rad(20.0))
	return Vector2(yaw, pitch)

func _update_head_look(delta: float) -> void:
	if _skeleton == null or _head_bone_index < 0:
		return
	var target_angles := Vector2.ZERO
	if GameFlow.player and is_instance_valid(GameFlow.player):
		var head_position := _skeleton.global_transform * _skeleton.get_bone_global_pose(_head_bone_index).origin
		var target_position: Vector3 = GameFlow.player.global_position + Vector3.UP * 1.5
		var world_offset := target_position - head_position
		if world_offset.length() <= head_look_distance:
			var local_offset := _skeleton.global_transform.basis.inverse() * world_offset
			target_angles = head_look_angles(local_offset)
	var blend := 1.0 - exp(-7.5 * maxf(delta, 0.0))
	_head_yaw = lerp_angle(_head_yaw, target_angles.x, blend)
	_head_pitch = lerp_angle(_head_pitch, target_angles.y, blend)
	# Resample the current animation pose before layering gaze so the offset never
	# accumulates during an idle hold and Talk/Work/Sleep motion remains intact.
	if _animator:
		_animator.advance(0.0)
	var animation_rotation := _skeleton.get_bone_pose_rotation(_head_bone_index)
	var gaze_rotation := Quaternion(Vector3.UP, _head_yaw) * Quaternion(Vector3.RIGHT, _head_pitch)
	_skeleton.set_bone_pose_rotation(_head_bone_index, animation_rotation * gaze_rotation)

func _apply_visual_material_finish(model: Node) -> void:
	# Skin, eyes, hair and skeletal identity remain authored by MPFB. The Viking
	# tunic colour is replaced by resident-specific weave, and its provably black
	# tangent normal is disabled so it cannot corrupt Forward+ lighting.
	var skin_override_count := 0
	var tunic_override_count := 0
	var garment_finish := resident_garment_finish_for(npc_id)
	var clean_wool_texture: ImageTexture
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		var lowered := str(mesh_instance.name).to_lower()
		if mesh_instance.mesh == null:
			continue
		for surface in mesh_instance.mesh.get_surface_count():
			var source := mesh_instance.get_active_material(surface) as BaseMaterial3D
			if source == null:
				continue
			var is_skin_surface := is_npc_skin_surface_identity(lowered, str(source.resource_name))
			var is_tunic_surface := is_npc_tunic_surface_identity(lowered, str(source.resource_name))
			# Never duplicate the imported tunic material: doing so can retain
			# hidden normal/ORM/detail state even after one exposed texture slot
			# is cleared. Build that surface from a clean material contract.
			var material: BaseMaterial3D
			if is_tunic_surface:
				material = StandardMaterial3D.new()
				material.resource_name = "%s_clean_runtime_tunic" % npc_id
			else:
				material = source.duplicate() as BaseMaterial3D
			if (lowered.contains("hair") or lowered.contains("bob") or lowered.contains("short")
					or lowered.contains("long") or lowered.contains("braid") or lowered.contains("ponytail")
					or lowered.contains("afro")):
				material.roughness = 0.82
			elif is_skin_surface:
				sanitize_npc_skin_material(material)
				skin_override_count += 1
			elif is_tunic_surface and not garment_finish.is_empty():
				if clean_wool_texture == null:
					var base_color: Color = garment_finish["base_color"]
					clean_wool_texture = create_clean_wool_texture(
						base_color,
						int(garment_finish["seed"])
					)
				sanitize_npc_tunic_material(
					material,clean_wool_texture,float(garment_finish["roughness"])
				)
				var outline_scale: Vector2 = garment_finish["outline_scale"]
				mesh_instance.scale = Vector3(outline_scale.x,1.0,outline_scale.y)
				tunic_override_count += 1
			else:
				continue
			mesh_instance.set_surface_override_material(surface, material)
			if is_skin_surface:
				var active := mesh_instance.get_surface_override_material(surface) as BaseMaterial3D
				if active == null or not active.subsurf_scatter_enabled or active.roughness < 0.80:
					push_error("NPC skin material override did not survive runtime assignment on %s" % mesh_instance.name)
	if skin_override_count == 0:
		push_error("NPC GLB exposes no uniquely identifiable photographed skin surface for %s" % npc_id)
	if tunic_override_count == 0:
		push_error("NPC GLB exposes no sanitizable Viking tunic surface for %s" % npc_id)

static func capsule_dimensions_for_body_aabb(body_aabb: AABB) -> Vector2:
	var height := clampf(body_aabb.size.y, 1.50, 2.05)
	var radius := clampf(minf(body_aabb.size.x, body_aabb.size.z) * 0.46, 0.34, 0.43)
	height = maxf(height, radius * 2.0 + 0.08)
	return Vector2(radius, height)

func _fit_body_collision(model: Node) -> void:
	if _body_collision == null:
		return
	var body_mesh: MeshInstance3D
	for node in model.find_children("LOD0_*_body", "MeshInstance3D", true, false):
		body_mesh = node as MeshInstance3D
		break
	if body_mesh == null or body_mesh.mesh == null:
		push_error("NPC GLB exposes no LOD0 body bounds for capsule fitting: %s" % npc_id)
		return
	var dimensions := capsule_dimensions_for_body_aabb(body_mesh.mesh.get_aabb())
	var capsule := _body_collision.shape as CapsuleShape3D
	if capsule == null:
		return
	capsule.radius = dimensions.x
	capsule.height = dimensions.y
	_body_collision.position.y = dimensions.y * 0.5
	_agent.radius = dimensions.x + 0.04

static func locomotion_animation_speed_scale(animation_name: StringName, speed: float, clip_length: float) -> float:
	var stride := RUN_STRIDE_METERS if animation_name == &"Run" else WALK_STRIDE_METERS
	return clampf(maxf(0.0, speed) * maxf(0.01, clip_length) / stride, 0.60, 1.85)

func _update_visual_animation() -> void:
	if _animator == null or _action_animation_time > 0.0:
		return
	var target := &"Idle"
	var speed := Vector2(velocity.x, velocity.z).length()
	if speed > 3.0 and _animator.has_animation(&"Run"):
		target = &"Run"
	elif speed > 0.2:
		target = &"Walk"
	elif _schedule_period in ["home", "shelter"] and _horizontal_distance_to(home_position) < 1.0:
		target = &"Sleep"
	elif _schedule_period == "meal" and _horizontal_distance_to(meal_position) < 1.0:
		target = &"Sit"
	elif _schedule_period == "work" and _horizontal_distance_to(work_position) < 2.8:
		target = &"Work"
	if target != _active_animation and _animator.has_animation(target):
		_animator.play(target, 0.18)
		_active_animation = target
	if target in [&"Walk", &"Run"] and _animator.has_animation(target):
		_animator.speed_scale = locomotion_animation_speed_scale(
			target, speed, _animator.get_animation(target).length)
	else:
		var phase_seed := absi(hash(npc_id + "animation"))
		_animator.speed_scale = 0.94 + float(phase_seed % 13) * 0.01

func _play_action_animation(animation_name: StringName, duration: float) -> void:
	if _animator and _animator.has_animation(animation_name):
		_animator.speed_scale = 1.0
		_animator.play(animation_name, 0.12)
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
