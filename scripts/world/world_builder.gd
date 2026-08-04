class_name WorldBuilder
extends Node3D

const WORLD_SIZE := 600.0
const WORLD_HALF_EXTENT := WORLD_SIZE * 0.5
const TERRAIN_CELLS := 128
const TERRAIN_CELL_SIZE := WORLD_SIZE/TERRAIN_CELLS
const OVERCAST_HDRI_PATH := "res://assets/environment/farmland_overcast/farmland_overcast_2k.hdr"
# Ten-metre navigation cells cover the complete region with roughly the same
# polygon/vertex budget as the former four-metre grid that covered only the
# central 224 metres. Fine collision remains on the 128-cell terrain mesh.
const NAVIGATION_CELL_SIZE := 10.0
const BRIDGE_CENTER := Vector3(-86.0, 0.6, 8.0)
const BRIDGE_HALF_LENGTH := 14.0
const BRIDGE_HALF_WIDTH := 4.0
const BRIDGE_NAV_HALF_WIDTH := 3.35
const BRIDGE_DECK_TOP := 0.775
const BRIDGE_APPROACH_LENGTH := 13.0
const BRIDGE_APPROACH_OVERLAP := 2.5
# Osric works in the stable's open centre aisle.  His former (38, 1, 22)
# position was stable-local (-3, -6), exactly inside the back-wall collision.
# Keep the initial placement aligned with his authored work anchor so a clean
# quest run can approach him physically without depenetration or wall climbing.
const OSRIC_INITIAL_SPAWN := Vector3(40.0, 1.0, 25.0)
const ALDERWATCH_RUINS_PATH := "res://assets/landmarks/alderwatch_ruins.glb"
const BANDIT_CAMP_PATH := "res://assets/landmarks/alderwood_bandit_camp.glb"
const VILLAGE_DRESSING_PATH := "res://assets/structures/kingsmead_village_dressing.glb"
const WETNESS_ACCUMULATION_RATE := 0.075
const WETNESS_DRYING_RATE := 0.018
const WETNESS_EPSILON := 0.002
const RAIN_CONTACT_GROUND_OFFSET := 0.035
const INTERIOR_MODEL_BASE_Y := 1.04
const INTERIOR_FLOOR_LOCAL_TOP := 0.16
const INTERIOR_FLOOR_VISUAL_TOP := INTERIOR_MODEL_BASE_Y+INTERIOR_FLOOR_LOCAL_TOP
const INTERIOR_FLOOR_COLLISION_HEIGHT := 0.18
const INTERIOR_FLOOR_COLLISION_CENTER_Y := INTERIOR_FLOOR_VISUAL_TOP-INTERIOR_FLOOR_COLLISION_HEIGHT*0.5
const ENTRY_RAMP_TERRAIN_CLEARANCE := 0.18

const STRUCTURE_ASSETS := {
	"The Crown & Hearth Inn":{"path":"res://assets/structures/kingsmead_inn.glb","size":Vector3(16,7,12)},
	"Elian's Forge":{"path":"res://assets/structures/blacksmith_forge.glb","size":Vector3(12,6,10)},
	"West Farmhouse":{"path":"res://assets/structures/westmere_farmhouse.glb","size":Vector3(14,6.5,11)},
	"Kingsmead Stable":{"path":"res://assets/structures/timber_stable.glb","size":Vector3(18,6,12)},
	"Maud's Cottage":{"path":"res://assets/structures/mauds_cottage.glb","size":Vector3(11,5.5,9)},
	"Weaver's House":{"path":"res://assets/structures/weavers_house.glb","size":Vector3(11,6,9)},
	"Miller's House":{"path":"res://assets/structures/riverside_millhouse.glb","size":Vector3(12,6,10)},
	"Guard House":{"path":"res://assets/structures/kingsmead_guard_house.glb","size":Vector3(13,7,10)},
	"Riverside Cottage":{"path":"res://assets/structures/riverside_cottage.glb","size":Vector3(10,5.5,8)},
	"Granary":{"path":"res://assets/structures/raised_granary.glb","size":Vector3(14,7,11)},
	"Chandler's House":{"path":"res://assets/structures/chandlers_house.glb","size":Vector3(10,5.5,8)},
	"North Lodge":{"path":"res://assets/structures/alderwood_north_lodge.glb","size":Vector3(13,6.5,10)},
}

const INTERIOR_ASSETS := {
	"The Crown & Hearth Inn":"res://assets/structures/kingsmead_inn_interior.glb",
	"Elian's Forge":"res://assets/structures/blacksmith_forge_interior.glb",
	"West Farmhouse":"res://assets/structures/westmere_farmhouse_interior.glb",
	"Kingsmead Stable":"res://assets/structures/timber_stable_interior.glb",
	"Maud's Cottage":"res://assets/structures/mauds_cottage_interior.glb",
}

# Collision is deliberately authored in the same local metre space as the GLBs.
# These are the portions of each exterior that project beyond the main wall box
# below controller height. Roofs, dormers, signs and galleries start above the
# player capsule and therefore do not manufacture invisible ground barriers.
const EXTERIOR_PROJECTION_SPECS := {
	"The Crown & Hearth Inn":[
		["west porch post",Vector3(-3.2,2.0,8.05),Vector3(0.34,4.0,0.34)],
		["east porch post",Vector3(3.2,2.0,8.05),Vector3(0.34,4.0,0.34)],
	],
	"Elian's Forge":[
		["north yard post",Vector3(-11.1,1.9,-3.4),Vector3(0.30,3.8,0.30)],
		["south yard post",Vector3(-11.1,1.9,3.4),Vector3(0.30,3.8,0.30)],
		["stone yard hearth",Vector3(-7.8,0.95,-1.5),Vector3(2.5,1.9,2.4)],
		["yard anvil",Vector3(-9.5,0.94,1.25),Vector3(2.0,1.88,0.82)],
	],
	"West Farmhouse":[
		["west porch post",Vector3(-3.0,1.75,7.25),Vector3(0.32,3.5,0.32)],
		["east porch post",Vector3(3.0,1.75,7.25),Vector3(0.32,3.5,0.32)],
		["north dairy post",Vector3(10.4,1.25,-3.08),Vector3(0.28,2.5,0.28)],
		["south dairy post",Vector3(10.4,1.25,2.42),Vector3(0.28,2.5,0.28)],
		["grain barrel 0",Vector3(-7.75,0.66,-2.0),Vector3(0.96,1.32,0.96)],
		["grain barrel 1",Vector3(-7.75,0.66,-0.75),Vector3(0.96,1.32,0.96)],
		["grain barrel 2",Vector3(-7.75,0.66,0.5),Vector3(0.96,1.32,0.96)],
		["grain barrel 3",Vector3(-7.75,0.66,1.75),Vector3(0.96,1.32,0.96)],
	],
	"Kingsmead Stable":[
		# The authored rail has a central gate aligned to the stable doors. Keeping
		# one full-width collision here turned that visible gate into an invisible
		# barrier, so the exact footprint is split on either side of the opening.
		["west front hitching rail",Vector3(-5.10,1.62,8.0),Vector3(5.10,0.24,0.24)],
		["east front hitching rail",Vector3(5.10,1.62,8.0),Vector3(5.10,0.24,0.24)],
		["hitching post 0",Vector3(-6.48,1.15,8.0),Vector3(0.28,2.3,0.28)],
		["hitching post 1",Vector3(-2.16,1.15,8.0),Vector3(0.28,2.3,0.28)],
		["hitching post 2",Vector3(2.16,1.15,8.0),Vector3(0.28,2.3,0.28)],
		["hitching post 3",Vector3(6.48,1.15,8.0),Vector3(0.28,2.3,0.28)],
	],
	"Maud's Cottage":[
		["archive side bay",Vector3(6.65,1.85,-0.6),Vector3(2.55,3.7,4.5)],
		["woodpile rack",Vector3(-6.3,0.8,-1.8),Vector3(1.4,1.6,3.0)],
	],
	"Weaver's House":[
		["north dye-awning post",Vector3(8.5,1.55,-2.34),Vector3(0.24,3.1,0.24)],
		["south dye-awning post",Vector3(8.5,1.55,2.43),Vector3(0.24,3.1,0.24)],
		["dye vat 0",Vector3(6.6,0.54,-1.55),Vector3(1.14,1.08,1.14)],
		["dye vat 1",Vector3(6.6,0.54,0.0),Vector3(1.14,1.08,1.14)],
		["dye vat 2",Vector3(6.6,0.54,1.55),Vector3(1.14,1.08,1.14)],
	],
	"Miller's House":[
		["waterwheel",Vector3(-6.7,2.6,-0.75),Vector3(0.90,5.55,5.55)],
	],
	"Guard House":[
		["west defensive buttress",Vector3(-4.68,1.5,5.48),Vector3(1.0,3.0,0.95)],
		["east defensive buttress",Vector3(4.68,1.5,5.48),Vector3(1.0,3.0,0.95)],
	],
	"Riverside Cottage":[
		["net shed",Vector3(-6.35,1.45,-0.45),Vector3(2.9,2.9,4.16)],
		["west deep-porch post",Vector3(-2.2,1.35,5.15),Vector3(0.23,2.7,0.23)],
		["centre deep-porch post",Vector3(0.0,1.35,5.15),Vector3(0.23,2.7,0.23)],
		["east deep-porch post",Vector3(2.2,1.35,5.15),Vector3(0.23,2.7,0.23)],
	],
	"Granary":[],
	"Chandler's House":[
		["wax workshop",Vector3(-6.25,1.68,0.35),Vector3(2.65,3.36,4.96)],
	],
	"North Lodge":[
		["west traveller-porch post",Vector3(-2.35,1.65,6.65),Vector3(0.28,3.3,0.28)],
		["east traveller-porch post",Vector3(2.35,1.65,6.65),Vector3(0.28,3.3,0.28)],
	],
}

const UNDERSTORY_VARIANTS := [
	{"id":"bracken_fan_a","path":"res://assets/environment/aldoria_understory/bracken_fan_a.glb","count":160},
	{"id":"bracken_fan_b","path":"res://assets/environment/aldoria_understory/bracken_fan_b.glb","count":128},
	{"id":"wood_fern","path":"res://assets/environment/aldoria_understory/wood_fern.glb","count":112},
	{"id":"nettle_clump","path":"res://assets/environment/aldoria_understory/nettle_clump.glb","count":80},
]
# The current authored sources read as opaque crossed ribbons in close gameplay
# captures. Keep their provenance and dormant import path available for a future
# true leaflet rebuild, but fail closed: production never instantiates them.
const REJECTED_UNDERSTORY_RENDER_ENABLED := false

const FOREST_TREE_SPECS := [
	# Alderwood is a damp lowland mixed forest, not a spruce plantation. Broadleaf
	# crowns therefore own seventy percent of the deterministic selection weight;
	# the retained firs provide vertical rhythm without filling every view with
	# identical thin conifer silhouettes.
	{"id":"fir_source","path":"res://assets/environment/fir_sapling_medium/fir_sapling_medium_runtime.glb","weight":0.10,"minimum":0.92,"maximum":1.42},
	{"id":"fir_mature_a","path":"res://assets/environment/alderwood_variants/fir_mature_a.glb","weight":0.10,"minimum":0.82,"maximum":1.24},
	{"id":"fir_mature_b","path":"res://assets/environment/alderwood_variants/fir_mature_b.glb","weight":0.10,"minimum":0.88,"maximum":1.32},
	{"id":"alder_source","path":"res://assets/environment/tree_small_02/tree_small_02_runtime.glb","weight":0.20,"minimum":0.74,"maximum":1.18},
	{"id":"alder_young_a","path":"res://assets/environment/alderwood_variants/alder_young_a.glb","weight":0.16,"minimum":0.72,"maximum":1.08},
	{"id":"alder_mature_a","path":"res://assets/environment/alderwood_variants/alder_mature_a.glb","weight":0.17,"minimum":0.78,"maximum":1.16},
	{"id":"alder_mature_b","path":"res://assets/environment/alderwood_variants/alder_mature_b.glb","weight":0.17,"minimum":0.78,"maximum":1.16},
]

const FOREST_SHARED_PBR_SOURCES := {
	"fir_sapling_medium":{
		"bark":"res://assets/environment/fir_sapling_medium/fir_sapling_medium_runtime_fir_sapling_medium_branches",
		"foliage":"res://assets/environment/fir_sapling_medium/fir_sapling_medium_runtime_fir_sapling_medium_twigs",
	},
	"tree_small_02":{
		"bark":"res://assets/environment/tree_small_02/tree_small_02_runtime_tree_small_02_branch",
		"foliage":"res://assets/environment/tree_small_02/tree_small_02_runtime_tree_small_02_leaves",
	},
}

static func navigation_grid_spec() -> Dictionary:
	var cells := roundi(WORLD_SIZE / NAVIGATION_CELL_SIZE)
	return {
		"world_size": WORLD_SIZE,
		"half_extent": WORLD_HALF_EXTENT,
		"cell_size": NAVIGATION_CELL_SIZE,
		"cells": cells,
		"maximum_cells": cells * cells,
	}

const PlayerScript = preload("res://scripts/actors/player_controller.gd")
const HorseScript = preload("res://scripts/actors/horse_controller.gd")
const NPCScript = preload("res://scripts/actors/npc_controller.gd")
const BanditScript = preload("res://scripts/actors/bandit_controller.gd")
const DoorScript = preload("res://scripts/world/door_controller.gd")
const QuestInteractableScript = preload("res://scripts/world/quest_interactable.gd")
const GatherableScript = preload("res://scripts/world/gatherable.gd")

var player: PlayerController
var horses: Array[CharacterBody3D] = []
var npcs: Array[NPCController] = []
var bandits: Array[BanditController] = []
var _sun: DirectionalLight3D
var _environment: Environment
var _rain: GPUParticles3D
var _rain_splashes: GPUParticles3D
var _wet_puddles: Node3D
var _rain_weather_active := false
var _surface_wetness := 0.0
var _wetness_target := 0.0
var _last_applied_wetness := -1.0
var _weather_material_bindings: Array[Dictionary] = []
var _weather_material_cache: Dictionary = {}
var _facade_surface_diagnostics: Dictionary = {}
var _tree_material_cache: Dictionary = {}
var _tree_wind_shader_cache: Shader
var _headless_weather_placeholders := false
var _materials: Dictionary = {}
var _interior_roots: Array[Node3D] = []
var _ground_cover_instance: MultiMeshInstance3D
var _understory_cover_instances: Array[MultiMeshInstance3D] = []
var _river_reeds_instance: MultiMeshInstance3D
var _plot_path_clearances: Array = []
var _route_footprints: Array[Dictionary] = []
var _graphics_performance := false
var _visibility_refresh_accumulator := 0.0

func _ready() -> void:
	name = "AldoriaWorld"
	add_to_group("aldoria_world")
	# Quality uses TAA with a compatible spatial scaler. Performance switches to
	# MetalFX Spatial with TAA disabled; combining MetalFX and TAA emits a renderer
	# warning and silently disables one of the requested features.
	get_viewport().scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	get_viewport().scaling_3d_scale = 1.0
	if not DisplayServer.get_name().to_lower().contains("headless"):
		get_viewport().msaa_3d = Viewport.MSAA_DISABLED
		get_viewport().use_taa = true
	_build_materials()
	_build_environment()
	_build_navigation()
	_build_terrain()
	_build_river_and_roads()
	_build_hunting_trail()
	_build_wet_weather_details()
	_build_village()
	_add_lighting_infrastructure()
	_build_landmarks()
	_spawn_gatherables()
	_scatter_environment_assets()
	_build_ground_cover()
	_spawn_player()
	_spawn_horses()
	_spawn_npcs()
	_spawn_bandits()
	if GameFlow.rules.quests_enabled:
		_spawn_quest_interactions()
	WorldClock.time_changed.connect(_on_time_changed)
	WorldClock.weather_changed.connect(_on_weather_changed)
	_on_time_changed(WorldClock.hour)
	_on_weather_changed(WorldClock.weather)
	_refresh_distance_budgets(true)

func apply_graphics_preset(preset: String) -> void:
	var performance := preset.to_lower() == "performance"
	var features := graphics_feature_flags(preset)
	_graphics_performance = performance
	# Dummy/headless viewports cannot run MetalFX. Keep their Environment fully
	# testable without manufacturing a renderer warning; visible builds apply the
	# complete scaler/TAA path below.
	if not DisplayServer.get_name().to_lower().contains("headless"):
		get_viewport().scaling_3d_mode = (
			Viewport.SCALING_3D_MODE_METALFX_SPATIAL
			if performance else Viewport.SCALING_3D_MODE_BILINEAR
		)
		get_viewport().scaling_3d_scale = 0.72 if performance else 1.0
		get_viewport().use_taa = not performance
	_environment.ssao_enabled = bool(features["ssao"])
	_environment.ssil_enabled = bool(features["ssil"])
	_environment.sdfgi_enabled = bool(features["sdfgi"])
	# Godot 4.6.2's dynamic ReflectionProbe atlas reproducibly leaks seven texture
	# RIDs on Metal shutdown. Quality instead combines the CC0 HDRI reflection
	# source with SSR and SDFGI/SSIL; Performance keeps stable HDRI IBL + SSAO.
	_environment.ssr_enabled = bool(features["ssr"])
	_environment.volumetric_fog_length = 112.0 if performance else 180.0
	# A 2K two-split atlas at these focused distances preserves sub-decimetre
	# village contact definition while avoiding a 4K shadow pass over foliage and
	# furnished rooms the player cannot see.
	RenderingServer.directional_shadow_atlas_set_size(2048, true)
	_sun.directional_shadow_max_distance = 68.0 if performance else 82.0
	# Quality spends its rain budget on a deeper but still local volume. The
	# tapered/discarded shader below covers less than a third of each quad, so
	# this reads denser while producing less blended-card overdraw than the old
	# 18k uniformly transparent rectangles. Performance keeps a firm M2 budget.
	_rain.amount = 9200 if performance else 26000
	_rain_splashes.amount = 480 if performance else 1300
	if _ground_cover_instance:
		_ground_cover_instance.visibility_range_end = 62.0 if performance else 84.0
	for cover in _understory_cover_instances:
		var quality_begin := float(cover.get_meta("quality_begin",cover.visibility_range_begin))
		var quality_end := float(cover.get_meta("quality_end",72.0))
		cover.visibility_range_begin = quality_begin*0.76 if performance else quality_begin
		cover.visibility_range_end = quality_end*0.76 if performance else quality_end
	_refresh_distance_budgets(true)

static func graphics_feature_flags(preset: String) -> Dictionary:
	var quality := preset.to_lower() != "performance"
	return {"ssao":true,"ssil":quality,"sdfgi":quality,"ssr":quality}

func terrain_height(x: float, z: float) -> float:
	var broad := sin(x * 0.012) * 3.2 + cos(z * 0.015) * 2.4 + sin((x + z) * 0.025) * 1.1
	var radial := Vector2(x, z).length()
	var village_flatten := smoothstep(92.0, 20.0, radial)
	var river_cut := exp(-pow((x + 86.0) / 18.0, 2.0)) * 4.5
	var natural_detail := sin(x * 0.071 + cos(z * 0.019)) * cos(z * 0.063) * 0.42
	var fine_detail := sin((x - z) * 0.17) * 0.12
	# Kingsmead needs buildable ground, not a billiard table. A low, long-wave
	# village relief keeps doors/navigation usable while giving streets natural
	# crowns and drainage. Distant ridges close the former dead-flat skyline.
	var village_relief := 0.36 + sin(x * 0.041) * 0.28 + cos(z * 0.035) * 0.22
	var ridge_envelope := smoothstep(72.0, 205.0, radial)
	var ridge_profile := 7.2 + sin(atan2(z, x) * 3.0 + radial * 0.011) * 2.5 + sin(radial * 0.026) * 1.45
	return lerpf(broad + natural_detail + fine_detail, village_relief, village_flatten) + ridge_envelope * ridge_profile - river_cut

func terrain_collision_height(x: float, z: float) -> float:
	# Terrain collision is the pair of planes produced for each coarse terrain
	# cell, not the analytic height function between its vertices. Reconstruct the
	# same a-b-c / a-c-d split so threshold geometry cannot disappear beneath a
	# collision plane that happens to sit above terrain_height() on a curved plot.
	var grid_x := clampf((x+WORLD_HALF_EXTENT)/TERRAIN_CELL_SIZE,0.0,float(TERRAIN_CELLS)-0.000001)
	var grid_z := clampf((z+WORLD_HALF_EXTENT)/TERRAIN_CELL_SIZE,0.0,float(TERRAIN_CELLS)-0.000001)
	var x_index := floori(grid_x)
	var z_index := floori(grid_z)
	var local_x := grid_x-float(x_index)
	var local_z := grid_z-float(z_index)
	var x0 := -WORLD_HALF_EXTENT+float(x_index)*TERRAIN_CELL_SIZE
	var x1 := x0+TERRAIN_CELL_SIZE
	var z0 := -WORLD_HALF_EXTENT+float(z_index)*TERRAIN_CELL_SIZE
	var z1 := z0+TERRAIN_CELL_SIZE
	var a_y := terrain_height(x0,z0)
	var b_y := terrain_height(x1,z0)
	var c_y := terrain_height(x1,z1)
	var d_y := terrain_height(x0,z1)
	if local_x >= local_z:
		return a_y*(1.0-local_x)+b_y*(local_x-local_z)+c_y*local_z
	return a_y*(1.0-local_z)+c_y*local_x+d_y*(local_z-local_x)

func serialize() -> Dictionary:
	var horse_state: Array[Dictionary] = []
	for horse_body in horses:
		var controller := horse_body.get_node("HorseController") as HorseController
		horse_state.append({
			"id": controller.mount_id,
			"position": _vec3_to_array(horse_body.global_position),
			"rotation_y": horse_body.rotation.y,
			"stamina": controller.stamina,
			"follow_player": controller.follow_player,
		})
	var npc_state: Array[Dictionary] = []
	for npc in npcs:
		npc_state.append(npc.serialize_state())
	var bandit_state: Array[Dictionary] = []
	for bandit in bandits:
		bandit_state.append(bandit.serialize_state())
	var gatherable_state: Array[Dictionary] = []
	for child in get_children():
		if child is Gatherable:
			gatherable_state.append(child.serialize_state())
	var door_state: Array[Dictionary] = []
	for child in find_children("*", "DoorController", true, false):
		var door := child as DoorController
		door_state.append({"id": str(get_path_to(door)), "open": door.is_open})
	var quest_object_state: Array[Dictionary] = []
	for child in get_children():
		if child is QuestInteractable:
			quest_object_state.append({"id": child.name, "enabled": child.enabled, "prompt": child.interaction_prompt})
	return {
		"horses": horse_state,
		"npcs": npc_state,
		"bandits": bandit_state,
		"gatherables": gatherable_state,
		"doors": door_state,
		"quest_objects": quest_object_state,
	}

func restore(data: Dictionary) -> void:
	var saved_horses: Array = data.get("horses", [])
	for saved in saved_horses:
		for horse_body in horses:
			var controller: HorseController = horse_body.get_node("HorseController")
			if controller.mount_id == str(saved.get("id", "")):
				horse_body.global_position = _array_to_vec3(saved.get("position", []), horse_body.global_position)
				horse_body.rotation.y = float(saved.get("rotation_y", horse_body.rotation.y))
				controller.stamina = clampf(float(saved.get("stamina", controller.definition.max_stamina)), 0.0, controller.definition.max_stamina)
				controller.set_follow(bool(saved.get("follow_player", false)), false)
				controller.velocity = Vector3.ZERO
	var saved_npcs: Array = data.get("npcs", [])
	for saved in saved_npcs:
		for npc in npcs:
			if npc.npc_id == str(saved.get("id", "")):
				npc.restore_state(saved)
	var saved_bandits: Array = data.get("bandits", [])
	for saved in saved_bandits:
		for bandit in bandits:
			if bandit.bandit_id == str(saved.get("id", "")):
				bandit.restore_state(saved)
	var saved_gatherables: Array = data.get("gatherables", [])
	for saved in saved_gatherables:
		var gatherable := get_node_or_null(str(saved.get("id", ""))) as Gatherable
		if gatherable:
			gatherable.restore_state(saved)
	var saved_doors: Array = data.get("doors", [])
	for saved in saved_doors:
		var door := get_node_or_null(str(saved.get("id", ""))) as DoorController
		if door:
			door.set_open_state(bool(saved.get("open", false)))
	var saved_quest_objects: Array = data.get("quest_objects", [])
	for saved in saved_quest_objects:
		var object := get_node_or_null(str(saved.get("id", ""))) as QuestInteractable
		if object:
			object.enabled = bool(saved.get("enabled", true))
			object.interaction_prompt = str(saved.get("prompt", "Already inspected" if not object.enabled else object.interaction_prompt))
	reconcile_quest_objects()
	if player:
		player.restore_mounted_relation(horses)

func reconcile_quest_objects() -> void:
	# Quest schema v3 flags are authoritative. Old/partial world payloads may claim
	# that a required clue was consumed, or resurrect one whose flag is already
	# complete; either mismatch could otherwise soft-lock or duplicate progress.
	for child in get_children():
		if child is QuestInteractable:
			child.reconcile_from_quest_state()

func _build_materials() -> void:
	# UVs are authored in world scale. Values below multiply repeats; fractional
	# scales enlarged a few texels over whole buildings and caused the smears in
	# the first visual build.
	_materials["grass"] = _pbr_material("aerial_grass_rock", Vector3.ONE * 0.28)
	_materials["forest"] = _pbr_material("forest_ground_04", Vector3.ONE * 0.32)
	_materials["mud"] = _pbr_material("muddy_tracks", Vector3.ONE * 0.42)
	_materials["cobble"] = _pbr_material("cobblestone_floor_04", Vector3.ONE * 0.52)
	_materials["plaster"] = _pbr_material("plastered_wall_03", Vector3.ONE * 0.26)
	_materials["stone"] = _pbr_material("old_stone_wall_02", Vector3.ONE * 0.48)
	_materials["wood"] = _pbr_material("wood_planks", Vector3.ONE * 0.38)
	_materials["thatch"] = _pbr_material("thatch_roof_angled", Vector3.ONE * 0.38)
	_materials["terrain"] = _terrain_blend_material()
	_materials["road_shoulder"] = _road_surface_material("muddy_tracks", Color("8f7e69"))
	_materials["road_mud"] = _road_surface_material("muddy_tracks", Color("9e8568"))
	_materials["street_cobble"] = _road_surface_material("cobblestone_floor_04", Color("989286"))
	(_materials["road_shoulder"] as ShaderMaterial).set_shader_parameter("rut_strength",0.12)
	(_materials["road_mud"] as ShaderMaterial).set_shader_parameter("rut_strength",0.72)
	(_materials["street_cobble"] as ShaderMaterial).set_shader_parameter("rut_strength",0.34)
	_materials["dark_wood"] = _color_material(Color("49301f"), 0.82)
	_materials["iron"] = _color_material(Color("353b3d"), 0.38, 0.72)
	# Texture albedo is multiplied by this colour. The former sRGB hex tints were
	# below 1.0 in every channel and unintentionally crushed already-shadowed
	# plaster. These bounded HDR-neutral gains preserve the scan and warm/lime hue.
	_materials["plaster_warm"] = _tinted_material(_materials["plaster"],Color(1.08,1.035,0.97))
	_materials["plaster_lime"] = _tinted_material(_materials["plaster"],Color(1.055,1.07,1.015))
	# Inn-specific close-camera variants reduce the orange/black contrast created
	# by warm firelight. The scanned detail remains, but gentler normal response
	# and neutral oak keep joined furniture from reading as stacked toy rails.
	var inn_oak := _tinted_material(_materials["wood"],Color(0.76,0.72,0.67))
	inn_oak.normal_scale = 0.58
	inn_oak.roughness = 0.88
	_materials["inn_oak"] = inn_oak
	var inn_lime := _tinted_material(_materials["plaster"],Color(1.14,1.105,1.04))
	inn_lime.normal_scale = 0.48
	inn_lime.roughness = 0.92
	_materials["inn_lime"] = inn_lime
	# Close facade variants use the authored UVs: three-axis world triplanar PBR
	# multiplied every albedo/normal/roughness fetch and triggered Metal fence
	# stalls across twelve houses. These six shared materials are allocated once.
	_materials["facade_stone"] = _facade_pbr_material(_materials["stone"],1.8,Color(1.075,1.06,1.035))
	_materials["facade_plaster"] = _facade_pbr_material(_materials["plaster"],1.45,Color(1.08,1.055,1.015))
	_materials["facade_plaster_warm"] = _facade_pbr_material(_materials["plaster"],1.45,Color(1.10,1.05,0.97))
	_materials["facade_plaster_lime"] = _facade_pbr_material(_materials["plaster"],1.45,Color(1.06,1.075,1.025))
	_materials["facade_wood"] = _facade_pbr_material(_materials["wood"],2.15,Color(1.12,1.075,1.015))
	_materials["facade_thatch"] = _facade_pbr_material(_materials["thatch"],2.35,Color(1.10,1.08,1.04))
	# LOD1/2 deliberately share texture-free approximations. At their activation
	# distances silhouette and tonal identity matter; nine PBR samples per pixel
	# do not. LOD0 remains fully scanned PBR.
	_materials["lod_stone"] = _color_material(Color("8f887e"),0.94)
	_materials["lod_plaster"] = _color_material(Color("c4b8a8"),0.92)
	_materials["lod_plaster_warm"] = _color_material(Color("c6b59b"),0.92)
	_materials["lod_plaster_lime"] = _color_material(Color("bfc2b4"),0.92)
	_materials["lod_wood"] = _color_material(Color("86654b"),0.90)
	_materials["lod_thatch"] = _color_material(Color("82786a"),0.96)
	_materials["thatch_dark"] = _tinted_material(_materials["thatch"], Color("8b7250"))
	_materials["shrub_branch"] = _tinted_material(_materials["wood"], Color("5b4937"))
	_materials["leaf_dark"] = _color_material(Color("263d25"), 0.92)
	_materials["leaf_light"] = _color_material(Color("405b32"), 0.9)
	_materials["hedgerow_leaf"] = _hedgerow_leaf_material()
	_materials["wattle"] = _color_material(Color("6f5b3b"), 0.94)
	_materials["earthenware"] = _color_material(Color("795846"), 0.93)
	_materials["linen"] = _color_material(Color("9b8e72"), 0.98)
	_materials["leaf_litter"] = _color_material(Color.WHITE, 0.98)
	(_materials["leaf_litter"] as StandardMaterial3D).vertex_color_use_as_albedo = true
	_materials["ember"] = _color_material(Color("ff8a36"), 0.42)
	var ember := _materials["ember"] as StandardMaterial3D
	ember.emission_enabled = true
	ember.emission = Color("ff5e24")
	ember.emission_energy_multiplier = 2.6
	var glass := _color_material(Color(0.09, 0.15, 0.15, 0.82), 0.2, 0.08)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_materials["glass"] = glass
	for material_key in ["grass","forest","mud","cobble","plaster","stone","wood","thatch","plaster_warm","plaster_lime","thatch_dark","wattle","terrain","road_shoulder","road_mud","street_cobble"]:
		_register_weather_material(_materials.get(material_key) as Material,1.0)

func _build_environment() -> void:
	var world_environment := WorldEnvironment.new()
	_environment = Environment.new()
	_environment.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	# Godot 4.6.2's local ReflectionProbe atlas leaks texture RIDs on Metal, even
	# for one-shot probes. Build a filtered, quality sky-radiance map explicitly;
	# the static CC0 panorama then provides stable global IBL while SSR supplies
	# close local reflections without a probe atlas.
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	var renderer_name := DisplayServer.get_name().to_lower()
	var panorama_texture: Texture2D = null
	if not renderer_name.contains("headless") and ResourceLoader.exists(OVERCAST_HDRI_PATH):
		panorama_texture = ResourceLoader.load(OVERCAST_HDRI_PATH) as Texture2D
	if panorama_texture:
		# The CC0 Poly Haven panorama supplies physically plausible overcast
		# reflections and horizon light. The authored directional sun, clock and
		# weather still drive the changing key light and atmospheric conditions.
		var panorama := PanoramaSkyMaterial.new()
		panorama.panorama = panorama_texture
		panorama.energy_multiplier = 0.72
		panorama.filter = true
		sky.sky_material = panorama
	else:
		# Import servers and headless tests deliberately keep a zero-GPU fallback;
		# the visible Forward+ build uses the licensed HDRI above.
		var procedural := ProceduralSkyMaterial.new()
		procedural.sky_top_color = Color("335b78")
		procedural.sky_horizon_color = Color("8fa9b2")
		procedural.ground_bottom_color = Color("18211d")
		procedural.ground_horizon_color = Color("4e5e4e")
		procedural.sun_angle_max = 18.0
		sky.sky_material = procedural
	_environment.sky = sky
	_environment.background_energy_multiplier = 0.68
	# Use a restrained neutral overcast fill rather than the panorama's nearly
	# black ground hemisphere. The HDRI remains the visible sky and reflection
	# source, while this independent fill preserves shaded timber/plaster values.
	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	# Numeric near-white values are intentional here. The former b5bec0 literal
	# resolved to a much darker linear fill than its UI swatch suggested, leaving
	# backlit facades nearly black even at energy 1.0.
	_environment.ambient_light_color = Color(0.94,0.97,1.0)
	_environment.ambient_light_energy = 1.24
	_environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	# Restrained grading keeps natural material values while taking the digital
	# edge off fully saturated greens and strengthening mid-tone readability.
	_environment.adjustment_enabled = true
	_environment.adjustment_brightness = 1.08
	_environment.adjustment_contrast = 0.94
	_environment.adjustment_saturation = 0.91
	_environment.glow_enabled = true
	_environment.glow_intensity = 0.16
	_environment.fog_enabled = true
	_environment.fog_light_color = Color("91a2a2")
	_environment.fog_density = 0.00022
	_environment.fog_sky_affect = 0.05
	_environment.volumetric_fog_enabled = true
	_environment.volumetric_fog_density = 0.00072
	_environment.volumetric_fog_length = 180.0
	_environment.ssao_enabled = true
	_environment.ssao_intensity = 0.72
	_environment.ssao_power = 0.92
	_environment.ssil_enabled = true
	_environment.sdfgi_enabled = true
	_environment.ssr_enabled = true
	world_environment.environment = _environment
	add_child(world_environment)
	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	_sun.shadow_enabled = true
	_sun.directional_shadow_max_distance = 125.0
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	# A broad cloud-filtered key keeps contact while avoiding clear-sky black
	# cut-outs under an explicitly overcast HDRI.
	_sun.light_angular_distance = 3.0
	_sun.light_energy = 0.52
	_sun.shadow_opacity = 0.42
	_sun.shadow_blur = 1.8
	add_child(_sun)
	# The dummy headless renderer cannot simulate particle draw passes and can
	# emit a false null-material error while resolving their instance parameters.
	# Keep typed placeholders for weather/gameplay state, but only register the
	# visual particle systems with a renderer that can actually draw them.
	if renderer_name.contains("headless"):
		_headless_weather_placeholders = true
		_rain = GPUParticles3D.new()
		_rain.name = "Rain (headless placeholder)"
		_rain.emitting = false
		_rain_splashes = GPUParticles3D.new()
		_rain_splashes.name = "Rain splashes (headless placeholder)"
		_rain_splashes.emitting = false
		return
	_rain = GPUParticles3D.new()
	_rain.name = "Rain"
	_rain.amount = 26000
	_rain.lifetime = 0.84
	_rain.preprocess = 0.84
	_rain.randomness = 0.68
	_rain.fixed_fps = 30
	_rain.interpolate = true
	_rain.fract_delta = true
	_rain.visibility_aabb = AABB(Vector3(-44, -22, -44), Vector3(88, 45, 88))
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(40.0, 3.8, 40.0)
	process.direction = Vector3(0.12, -1.0, 0.05)
	process.spread = 7.5
	process.initial_velocity_min = 17.0
	process.initial_velocity_max = 28.0
	process.scale_min = 0.62
	process.scale_max = 0.98
	process.gravity = Vector3(0.0, -5.0, 0.0)
	_rain.process_material = process
	var drop := QuadMesh.new()
	drop.size = Vector2(0.010, 0.19)
	drop.material = _rain_streak_material()
	_rain.draw_pass_1 = drop
	add_child(_rain)
	_rain_splashes = GPUParticles3D.new()
	_rain_splashes.name = "Rain ground contact splashes"
	_rain_splashes.amount = 1300
	_rain_splashes.lifetime = 0.22
	_rain_splashes.preprocess = 0.22
	_rain_splashes.fixed_fps = 30
	_rain_splashes.interpolate = true
	_rain_splashes.fract_delta = true
	_rain_splashes.visibility_aabb = AABB(Vector3(-30,-1,-30),Vector3(60,4,60))
	var splash_process := ParticleProcessMaterial.new()
	splash_process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	splash_process.emission_box_extents = Vector3(26.0,0.018,26.0)
	splash_process.direction = Vector3.UP
	splash_process.spread = 44.0
	splash_process.initial_velocity_min = 0.38
	splash_process.initial_velocity_max = 1.05
	splash_process.scale_min = 0.35
	splash_process.scale_max = 0.88
	splash_process.gravity = Vector3(0,-7.2,0)
	_rain_splashes.process_material = splash_process
	var splash_mesh := QuadMesh.new()
	# A soft forked droplet silhouette replaces uniformly filled rectangular
	# flecks. Its very short lifetime reads as ground contact, not floating mist.
	splash_mesh.size = Vector2(0.040,0.025)
	splash_mesh.material = _rain_contact_material()
	_rain_splashes.draw_pass_1 = splash_mesh
	add_child(_rain_splashes)

func _rain_billboard_vertex_code() -> String:
	# Preserve per-particle scale while facing the camera. ShaderMaterial does
	# not inherit StandardMaterial3D's billboard flag automatically.
	return """
	vec3 particle_scale = vec3(
		length(MODEL_MATRIX[0].xyz),
		length(MODEL_MATRIX[1].xyz),
		length(MODEL_MATRIX[2].xyz)
	);
	mat4 camera_facing = mat4(
		vec4(INV_VIEW_MATRIX[0].xyz*particle_scale.x,0.0),
		vec4(INV_VIEW_MATRIX[1].xyz*particle_scale.y,0.0),
		vec4(INV_VIEW_MATRIX[2].xyz*particle_scale.z,0.0),
		MODEL_MATRIX[3]
	);
	MODELVIEW_MATRIX = VIEW_MATRIX*camera_facing;
"""

func _rain_streak_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded,blend_mix,depth_draw_never,cull_disabled,fog_disabled;
void vertex() {
%s
}
void fragment() {
	vec2 p = UV-vec2(0.5);
	float end_fade = smoothstep(0.0,0.16,UV.y)*smoothstep(0.0,0.16,1.0-UV.y);
	float half_width = mix(0.10,0.32,end_fade);
	float fibre = 1.0-smoothstep(half_width*0.42,half_width,abs(p.x));
	float alpha = end_fade*fibre*0.24;
	if (alpha < 0.025) { discard; }
	ALBEDO = vec3(0.64,0.72,0.78);
	ALPHA = alpha;
}
""" % _rain_billboard_vertex_code()
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_meta("rain_shape","tapered_soft_streak_discarded_card_edges")
	return material

func _rain_contact_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded,blend_mix,depth_draw_never,cull_disabled,fog_disabled;
void vertex() {
%s
}
void fragment() {
	vec2 p = UV*2.0-vec2(1.0);
	float centre_drop = 1.0-smoothstep(0.12,0.52,length(vec2(p.x*2.8,p.y)));
	float left_fork = 1.0-smoothstep(0.10,0.34,length(vec2((p.x+0.48)*2.0,p.y+0.18)));
	float right_fork = 1.0-smoothstep(0.10,0.34,length(vec2((p.x-0.48)*2.0,p.y+0.18)));
	float contact = max(centre_drop,max(left_fork,right_fork)*0.62);
	float alpha = contact*0.18;
	if (alpha < 0.025) { discard; }
	ALBEDO = vec3(0.55,0.64,0.69);
	ALPHA = alpha;
}
""" % _rain_billboard_vertex_code()
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_meta("rain_shape","soft_three_droplet_ground_contact")
	return material

func _build_navigation() -> void:
	var region := NavigationRegion3D.new()
	region.name = "WorldNavigation"
	var navigation := NavigationMesh.new()
	navigation.agent_height = 1.85
	navigation.agent_radius = 0.48
	navigation.agent_max_climb = 0.42
	navigation.agent_max_slope = 42.0
	var vertices := PackedVector3Array()
	var polygons: Array[PackedInt32Array] = []
	var extent := WORLD_HALF_EXTENT
	var cells := roundi(WORLD_SIZE / NAVIGATION_CELL_SIZE)
	var step := WORLD_SIZE / float(cells)
	for z_index in cells:
		for x_index in cells:
			var x0 := -extent + x_index * step
			var x1 := x0 + step
			var z0 := -extent + z_index * step
			var z1 := z0 + step
			var center := Vector2((x0 + x1) * 0.5, (z0 + z1) * 0.5)
			# The river is excluded except for a corridor deliberately narrower than
			# the physical rail-to-rail deck. Clip boundary cells to the corridor so a
			# navigation path cannot hang a horse or villager over open water.
			if absf(center.x - BRIDGE_CENTER.x) < BRIDGE_HALF_LENGTH:
				var corridor_min := BRIDGE_CENTER.z - BRIDGE_NAV_HALF_WIDTH
				var corridor_max := BRIDGE_CENTER.z + BRIDGE_NAV_HALF_WIDTH
				if z1 <= corridor_min or z0 >= corridor_max:
					continue
				z0 = maxf(z0, corridor_min)
				z1 = minf(z1, corridor_max)
			if _terrain_normal(center.x, center.y).dot(Vector3(0,1,0)) < cos(deg_to_rad(42.0)):
				continue
			var base := vertices.size()
			vertices.append(Vector3(x0, _navigation_surface_height(x0,z0), z0))
			vertices.append(Vector3(x1, _navigation_surface_height(x1,z0), z0))
			vertices.append(Vector3(x1, _navigation_surface_height(x1,z1), z1))
			vertices.append(Vector3(x0, _navigation_surface_height(x0,z1), z1))
			polygons.append(PackedInt32Array([base, base + 1, base + 2, base + 3]))
	navigation.vertices = vertices
	for polygon in polygons:
		navigation.add_polygon(polygon)
	region.navigation_mesh = navigation
	add_child(region)

func _navigation_surface_height(x: float, z: float) -> float:
	if absf(z - BRIDGE_CENTER.z) <= BRIDGE_NAV_HALF_WIDTH:
		var left_deck := BRIDGE_CENTER.x - BRIDGE_HALF_LENGTH
		var right_deck := BRIDGE_CENTER.x + BRIDGE_HALF_LENGTH
		if x >= left_deck and x <= right_deck:
			return BRIDGE_DECK_TOP + 0.08
		if x >= left_deck - BRIDGE_APPROACH_LENGTH and x < left_deck:
			var left_t := inverse_lerp(left_deck - BRIDGE_APPROACH_LENGTH, left_deck, x)
			return lerpf(terrain_height(left_deck - BRIDGE_APPROACH_LENGTH, BRIDGE_CENTER.z) + 0.05, BRIDGE_DECK_TOP + 0.08, left_t)
		if x > right_deck and x <= right_deck + BRIDGE_APPROACH_LENGTH:
			var right_t := inverse_lerp(right_deck, right_deck + BRIDGE_APPROACH_LENGTH, x)
			return lerpf(BRIDGE_DECK_TOP + 0.08, terrain_height(right_deck + BRIDGE_APPROACH_LENGTH, BRIDGE_CENTER.z) + 0.05, right_t)
	return terrain_height(x,z) + 0.1

func _build_terrain() -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cells := TERRAIN_CELLS
	var size := WORLD_SIZE
	for z_index in range(cells):
		for x_index in range(cells):
			var x0 := -size * 0.5 + size * x_index / cells
			var x1 := -size * 0.5 + size * (x_index + 1) / cells
			var z0 := -size * 0.5 + size * z_index / cells
			var z1 := -size * 0.5 + size * (z_index + 1) / cells
			var a := Vector3(x0, terrain_height(x0, z0), z0)
			var b := Vector3(x1, terrain_height(x1, z0), z0)
			var c := Vector3(x1, terrain_height(x1, z1), z1)
			var d := Vector3(x0, terrain_height(x0, z1), z1)
			_add_terrain_triangle(surface, a, b, c, size)
			_add_terrain_triangle(surface, a, c, d, size)
	surface.generate_tangents()
	var mesh := surface.commit()
	var terrain := MeshInstance3D.new()
	terrain.name = "SculptedTerrain"
	terrain.mesh = mesh
	terrain.material_override = _materials["terrain"]
	terrain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(terrain)
	var body := StaticBody3D.new()
	body.name = "TerrainCollision"
	var collision := CollisionShape3D.new()
	collision.shape = mesh.create_trimesh_shape()
	body.add_child(collision)
	add_child(body)

func _add_terrain_triangle(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, _size: float) -> void:
	for vertex in [a, b, c]:
		# About one material repeat every 3.8 metres, independent of the total
		# terrain dimensions. Explicit height-field normals avoid faceted triangles.
		surface.set_uv(Vector2(vertex.x, vertex.z) * 0.26)
		surface.set_normal(_terrain_normal(vertex.x, vertex.z))
		surface.add_vertex(vertex)

func _terrain_normal(x: float, z: float) -> Vector3:
	var step := 1.25
	var left := terrain_height(x - step, z)
	var right := terrain_height(x + step, z)
	var back := terrain_height(x, z - step)
	var front := terrain_height(x, z + step)
	return Vector3(left - right, step * 2.0, back - front).normalized()

func _build_river_and_roads() -> void:
	var water_mat := _water_material()
	var water := _mesh_plane("Alder River", Vector3(-86, -2.0, 0), Vector2(26, 590), water_mat)
	add_child(water)
	# The travelled surfaces follow hand-authored control points rather than two
	# ruler-straight ribbons. Each corridor owns a broken shoulder/drainage mesh,
	# a crowned and physically rutted carriageway, and one instanced verge-stone
	# batch. The continuous terrain heightfield remains the walkable collision:
	# raised open trimesh road edges behave as invisible walls to CharacterBody3D.
	add_child(_build_travelled_road(
		"North Road",
		[
			Vector3(2.1,0,-245),Vector3(-1.8,0,-184),Vector3(1.2,0,-126),
			Vector3(-0.9,0,-64),Vector3(0.0,0,4),Vector3(1.35,0,69),
			Vector3(-1.45,0,136),Vector3(0.9,0,198),Vector3(-0.4,0,245),
		],
		3.9, 12, _materials["road_mud"], 7711
	))
	add_child(_build_travelled_road(
		"Kingsmead Street",
		[
			Vector3(-72,0,5.1),Vector3(-56,0,3.7),Vector3(-37,0,4.45),
			Vector3(-18,0,3.45),Vector3(0,0,4.15),Vector3(19,0,4.8),
			Vector3(38,0,3.6),Vector3(56,0,4.45),Vector3(72,0,3.85),
		],
		4.2, 8, _materials["street_cobble"], 7712
	))
	_build_bridge(BRIDGE_CENTER)
	_build_river_details()

func _build_hunting_trail() -> void:
	var trail := Node3D.new()
	trail.name = "Rowan's marked Alderwood hunting trail"
	add_child(trail)
	var points := [Vector3(-4,0,-48),Vector3(12,0,-68),Vector3(37,0,-87),Vector3(62,0,-108),Vector3(82,0,-126)]
	for index in points.size()-1:
		trail.add_child(_terrain_strip("Leaf-softened hunting trail shoulder",points[index],points[index+1],5.2,18,_materials["road_shoulder"],0.025))
		trail.add_child(_terrain_strip("Narrow boot and hoof trail",points[index],points[index+1],2.65,18,_materials["road_mud"],0.048))
	for data in [[Vector3(9,0,-66),0.45],[Vector3(40,0,-89),0.82],[Vector3(66,0,-111),1.05]]:
		var marker := Node3D.new()
		marker.name = "Hunter's forked trail marker"
		var marker_position: Vector3 = data[0]
		marker_position.y = terrain_height(marker_position.x,marker_position.z)
		marker.position = marker_position
		marker.rotation.y = float(data[1])
		marker.add_child(_beveled_block("Weathered waymark post",Vector3(0,1.15,0),Vector3(0.25,2.3,0.25),_materials["dark_wood"],true,0.045))
		var pointer := _beveled_block("Carved Alderwood pointer",Vector3(0.55,1.75,0),Vector3(1.4,0.28,0.16),_materials["wood"],false,0.045)
		pointer.rotation.z = deg_to_rad(-7.0)
		marker.add_child(pointer)
		trail.add_child(marker)

func _build_wet_weather_details() -> void:
	_wet_puddles = Node3D.new()
	_wet_puddles.name = "Rain puddles and roof runoff"
	add_child(_wet_puddles)
	var material := _puddle_material()
	var positions := [
		# Short irregular basins follow the wheel corridor without putting a large
		# pale ellipse directly beneath the evidence camera. Wet road shading owns
		# the continuous film; these meshes are only occasional standing water.
		Vector3(-37,0,4.6),Vector3(-29,0,4.2),Vector3(-21,0,3.8),Vector3(-13,0,3.2),
		Vector3(-5,0,3.7),Vector3(4,0,4.1),Vector3(13,0,4.5),Vector3(22,0,4.0),
		Vector3(31,0,3.8),Vector3(40,0,4.3),Vector3(49,0,4.0),
		Vector3(-20,0,-7),Vector3(20,0,-6),Vector3(-52,0,13),Vector3(52,0,12),
		Vector3(-2,0,-31),Vector3(2,0,42),Vector3(-31,0,25),Vector3(39,0,29),
	]
	for index in positions.size():
		var position: Vector3 = positions[index]
		var street_rut: bool = index < 11
		var puddle: MeshInstance3D = _puddle_mesh(
			0.56+float(index%4)*0.11 if street_rut else 0.55+float(index%4)*0.15,
			0.38+float((index+1)%3)*0.08 if street_rut else 0.44+float((index+1)%3)*0.12,
			material
		)
		puddle.position = Vector3(position.x,terrain_height(position.x,position.z)+0.052,position.z)
		puddle.rotation.y = sin(float(index)*2.17)*0.52+float(index%3)*0.19
		_wet_puddles.add_child(puddle)
	# Fine runoff columns at deep eaves make rainfall visibly interact with roofs.
	for position in [Vector3(-30,1,-12),Vector3(-18,1,-12),Vector3(18,1,-11),Vector3(30,1,-11),Vector3(35,1,34),Vector3(47,1,34)]:
		var runoff := MeshInstance3D.new()
		runoff.name = "Roof eave runoff"
		var stream := CylinderMesh.new()
		stream.top_radius = 0.014; stream.bottom_radius = 0.035; stream.height = 3.7; stream.radial_segments = 10; stream.material = material
		runoff.mesh = stream
		runoff.position = Vector3(position.x,terrain_height(position.x,position.z)+2.15,position.z)
		_wet_puddles.add_child(runoff)

func _puddle_mesh(radius_x: float, radius_z: float, material: Material) -> MeshInstance3D:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segments := 48
	for index in segments:
		var a0 := TAU*index/segments
		var a1 := TAU*(index+1)/segments
		var contour0 := 0.91+sin(a0*3.0+0.7)*0.055+sin(a0*7.0-0.4)*0.028
		var contour1 := 0.91+sin(a1*3.0+0.7)*0.055+sin(a1*7.0-0.4)*0.028
		var edge0 := Vector3(cos(a0)*radius_x,0,sin(a0)*radius_z)*contour0
		var edge1 := Vector3(cos(a1)*radius_x,0,sin(a1)*radius_z)*contour1
		for data in [
			[Vector3.ZERO,Vector2(0.5,0.5)],
			[edge0,Vector2(0.5+cos(a0)*0.5,0.5+sin(a0)*0.5)],
			[edge1,Vector2(0.5+cos(a1)*0.5,0.5+sin(a1)*0.5)],
		]:
			surface.set_normal(Vector3.UP)
			surface.set_uv(data[1])
			surface.add_vertex(data[0])
	var puddle := MeshInstance3D.new()
	puddle.name = "Shallow road puddle"
	puddle.mesh = surface.commit()
	puddle.material_override = material
	puddle.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return puddle

func _puddle_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, diffuse_burley, specular_schlick_ggx;
void fragment() {
	float ripples = sin(UV.x*18.0+TIME*2.2)*sin(UV.y*15.0-TIME*1.7);
	float ripples2 = sin(UV.x*31.0-TIME*1.2+UV.y*7.0);
	float radial = length((UV-vec2(0.5))*2.0);
	float feather = 1.0-smoothstep(0.58,1.0,radial);
	// Thin, dark standing water reveals the underlying mud and reflects the sky;
	// it must not become a self-lit pale decal under overcast exposure.
	ALBEDO = vec3(0.060,0.070,0.072)*(0.98+ripples*0.012);
	ROUGHNESS = 0.085+abs(ripples)*0.035;
	METALLIC = 0.0;
	SPECULAR = 0.96;
	ALPHA = feather*(0.20+ripples2*0.008);
	NORMAL = normalize(NORMAL+vec3(ripples*0.016,0.0,ripples2*0.012));
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	return material

func _build_bridge(position: Vector3) -> void:
	var bridge := Node3D.new()
	bridge.name = "North Bridge"
	bridge.position = position
	add_child(bridge)
	for x in range(-13, 14, 2):
		# Individual box collisions expose a 3 mm vertical end face where the
		# sloped approach meets the first plank. A horse's long body reaches that
		# face before its feet sample the deck height and becomes pinned. Keep the
		# detailed planks visible, but walk on one continuous top-only surface.
		bridge.add_child(_beveled_block("Bridge plank", Vector3(x, 0, 0), Vector3(2.05, 0.35, 8.0), _materials["wood"], false, 0.085))
	bridge.add_child(_continuous_bridge_deck_collision())
	for side in [-4.2, 4.2]:
		bridge.add_child(_beveled_block("Bridge rail", Vector3(0, 1.15, side), Vector3(28, 0.18, 0.18), _materials["dark_wood"], true, 0.035))
		bridge.add_child(_beveled_block("Bridge wheel curb", Vector3(0, 0.28, side * 0.96), Vector3(28, 0.46, 0.28), _materials["dark_wood"], true, 0.045))
	_add_bridge_approach(bridge, -1.0)
	_add_bridge_approach(bridge, 1.0)
	var crossing_link := NavigationLink3D.new()
	crossing_link.name = "North Bridge constrained navigation link"
	crossing_link.start_position = Vector3(-BRIDGE_HALF_LENGTH-BRIDGE_APPROACH_LENGTH,terrain_height(BRIDGE_CENTER.x-BRIDGE_HALF_LENGTH-BRIDGE_APPROACH_LENGTH,BRIDGE_CENTER.z)+0.05-BRIDGE_CENTER.y,0.0)
	crossing_link.end_position = Vector3(BRIDGE_HALF_LENGTH+BRIDGE_APPROACH_LENGTH,terrain_height(BRIDGE_CENTER.x+BRIDGE_HALF_LENGTH+BRIDGE_APPROACH_LENGTH,BRIDGE_CENTER.z)+0.05-BRIDGE_CENTER.y,0.0)
	crossing_link.bidirectional = true
	crossing_link.enter_cost = 1.0
	bridge.add_child(crossing_link)

func _continuous_bridge_deck_collision() -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "Continuous bridge deck surface"
	var top_y := BRIDGE_DECK_TOP-BRIDGE_CENTER.y
	var faces := PackedVector3Array([
		Vector3(-BRIDGE_HALF_LENGTH,top_y,-BRIDGE_HALF_WIDTH),
		Vector3(BRIDGE_HALF_LENGTH,top_y,BRIDGE_HALF_WIDTH),
		Vector3(BRIDGE_HALF_LENGTH,top_y,-BRIDGE_HALF_WIDTH),
		Vector3(-BRIDGE_HALF_LENGTH,top_y,-BRIDGE_HALF_WIDTH),
		Vector3(-BRIDGE_HALF_LENGTH,top_y,BRIDGE_HALF_WIDTH),
		Vector3(BRIDGE_HALF_LENGTH,top_y,BRIDGE_HALF_WIDTH),
	])
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var collision := CollisionShape3D.new()
	collision.name = "Seam-free bridge deck collision"
	collision.shape = shape
	body.add_child(collision)
	return body

func _add_bridge_approach(bridge: Node3D, side: float) -> void:
	var inner_local_x := side * BRIDGE_HALF_LENGTH
	var route_outer_local_x := side * (BRIDGE_HALF_LENGTH + BRIDGE_APPROACH_LENGTH)
	var physical_outer_local_x := side * (BRIDGE_HALF_LENGTH + BRIDGE_APPROACH_LENGTH + BRIDGE_APPROACH_OVERLAP)
	var route_outer_world_x := BRIDGE_CENTER.x + route_outer_local_x
	var physical_outer_world_x := BRIDGE_CENTER.x + physical_outer_local_x
	var inner_y := BRIDGE_DECK_TOP - BRIDGE_CENTER.y
	var route_outer_y := terrain_height(route_outer_world_x, BRIDGE_CENTER.z) + 0.02 - BRIDGE_CENTER.y
	var physical_outer_y := terrain_height(physical_outer_world_x, BRIDGE_CENTER.z) + 0.02 - BRIDGE_CENTER.y
	var columns: Array[Vector2] = []
	if side < 0.0:
		columns = [Vector2(physical_outer_local_x,physical_outer_y),Vector2(route_outer_local_x,route_outer_y),Vector2(inner_local_x,inner_y)]
	else:
		columns = [Vector2(inner_local_x,inner_y),Vector2(route_outer_local_x,route_outer_y),Vector2(physical_outer_local_x,physical_outer_y)]
	# A rotated box presents a vertical end face before its sloped top. The player
	# capsule could climb it, but the horse's wider body hit that face and slid
	# backwards without ever sampling the deck. A short lead-in overlaps the bank
	# before the navigation anchor, followed by the main slope to the planks.
	var half_width := BRIDGE_HALF_WIDTH * 0.91
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for segment_index in range(columns.size()-1):
		var left := columns[segment_index]
		var right := columns[segment_index+1]
		var points := [
			Vector3(left.x,left.y,-half_width), Vector3(left.x,left.y,half_width),
			Vector3(right.x,right.y,-half_width), Vector3(right.x,right.y,half_width),
		]
		# Counter-clockwise when viewed from above, so render normals agree with
		# the walkable face and the mesh remains valid if inspected independently.
		for index in [0,2,3,0,3,1]:
			surface.set_uv(Vector2(points[index].x,points[index].z)*0.22)
			surface.add_vertex(points[index])
	surface.generate_normals()
	surface.generate_tangents()
	var mesh := surface.commit()
	mesh.surface_set_material(0,_materials["wood"])
	var ramp := StaticBody3D.new()
	ramp.name = "West bridge approach" if side < 0.0 else "East bridge approach"
	var visible := MeshInstance3D.new()
	visible.mesh = mesh
	ramp.add_child(visible)
	# One continuous collision surface spans the terrain lead-in and main slope.
	# Separate convex wedges retain a full vertical face at their exact-touch seam;
	# the player capsule can cross it, but a horse can snag there. Backface support
	# makes the correctly wound surface robust without reintroducing internal ends.
	var collision_faces := PackedVector3Array()
	for segment_index in range(columns.size()-1):
		var left := columns[segment_index]
		var right := columns[segment_index+1]
		var points := [
			Vector3(left.x,left.y,-half_width), Vector3(left.x,left.y,half_width),
			Vector3(right.x,right.y,-half_width), Vector3(right.x,right.y,half_width),
		]
		for index in [0,2,3,0,3,1]:
			collision_faces.append(points[index])
	var approach_shape := ConcavePolygonShape3D.new()
	approach_shape.backface_collision = true
	approach_shape.set_faces(collision_faces)
	var collision := CollisionShape3D.new()
	collision.name = "Continuous bridge approach surface"
	collision.shape = approach_shape
	ramp.add_child(collision)
	bridge.add_child(ramp)


func plan_actor_route(start: Vector3, destination: Vector3, clearance: float) -> Array[Vector3]:
	# NavigationAgent3D still resolves every path segment and avoidance still
	# separates moving actors. These authored waypoints supply the topology that
	# the intentionally coarse full-world grid cannot express: door apertures,
	# rotated building footprints, and the one physical river crossing.
	var result: Array[Vector3] = []
	var cursor := start
	var start_house := _enterable_route_house_at(start)
	var start_threshold := _enterable_route_threshold_at(start)
	var target_house := _enterable_route_house_at(destination)
	# Preserve the controller's non-empty-route contract without sending an actor
	# that is already at its semantic target on an unnecessary leave-and-return
	# circuit through a furnished house or stable. Scope the shortcut to the same
	# interior so two close points separated by a facade still use the doorway.
	if (
			not start_house.is_empty()
			and not target_house.is_empty()
			and start_house.get("node") == target_house.get("node")
			and Vector2(start.x,start.z).distance_to(Vector2(destination.x,destination.z)) <= maxf(0.72,clearance)
		):
		result.append(destination)
		return result
	if not start_house.is_empty() and not target_house.is_empty() and start_house.get("node") == target_house.get("node"):
		return _same_enterable_house_route(start_house,start,destination,maxf(0.1,clearance))
	if not start_house.is_empty():
		var start_house_node := start_house.get("node") as Node3D
		var start_local := start_house_node.to_local(start)
		var start_depth := float(start_house.get("depth",0.0))
		# A player can finish a conversation a centimetre inside the facade while
		# already standing in the doorway. Sending that start sideways to the normal
		# interior aisle crosses the open hinge slab. Near-threshold starts instead
		# take the same proven centreline inner→outer route as physical door QA;
		# deeper room starts still reverse the furnished-interior waypoints.
		if start_local.z <= start_depth*0.5-0.72:
			var interior_exit_points := _interior_route_waypoints(start_house_node,start_local)
			interior_exit_points.reverse()
			for exit_waypoint in interior_exit_points:
				_append_unique_route_point(result,exit_waypoint)
		var exit_points := _route_door_points(start_house)
		_append_unique_route_point(result, exit_points[1])
		_append_unique_route_point(result, exit_points[0])
		cursor = exit_points[0]
	elif not start_threshold.is_empty():
		# An interaction can leave the actor between the interior footprint test and
		# the outer ramp lip. First walk straight away from the facade while retaining
		# the current lateral offset, then centre on open ground. A diagonal straight
		# to the door centre can cut across the ramp edge and pin the capsule.
		var threshold_exit_points := _route_door_points(start_threshold)
		var threshold_house := start_threshold.get("node") as Node3D
		var threshold_local := threshold_house.to_local(start)
		var outside_local := threshold_house.to_local(threshold_exit_points[0])
		# The West Farmhouse has a porch post farther out on each side of the ramp.
		# Turning laterally before passing that post drove the exact post-Helena start
		# into the east upright. Follow the clear lane between ramp and post first,
		# then make the lateral turn beyond the post and finally centre in open ground.
		var outside_x := threshold_local.x
		if absf(threshold_local.x) >= 1.12:
			# Keep the full standing capsule away from the segmented ramp edge while
			# remaining inside the real corridor before the porch post. The previous
			# 1.72 m centreline left only 10 cm beyond the exact tangent and the crowned
			# surface edge caught the post-Helena regression start.
			var threshold_clear_x := signf(threshold_local.x)*maxf(absf(threshold_local.x),2.05)
			outside_x = signf(threshold_local.x)*3.35
			# Every enterable porch projection ends before outside_local.z-0.77. Moving
			# at least 1.55 m outward from a side-stalled start also clears the full
			# 0.42 m player capsule from the farmhouse's 0.32 m post collision.
			var post_clear_z := minf(outside_local.z,maxf(threshold_local.z+1.55,outside_local.z-0.77))
			_append_unique_route_point(result,threshold_house.to_global(Vector3(threshold_clear_x,outside_local.y,post_clear_z)))
			_append_unique_route_point(result,threshold_house.to_global(Vector3(outside_x,outside_local.y,post_clear_z)))
		_append_unique_route_point(result,threshold_house.to_global(Vector3(outside_x,outside_local.y,outside_local.z)))
		_append_unique_route_point(result,threshold_exit_points[0])
		cursor = threshold_exit_points[0]

	var travel_destination := destination
	var target_door_points: Array[Vector3] = []
	if not target_house.is_empty():
		target_door_points = _route_door_points(target_house)
		# First reach a centreline staging point beyond every ramp and porch, then
		# cross the threshold longitudinally.  Using the outer ramp point itself as
		# the visibility-graph destination allowed a diagonal final leg to meet the
		# open ramp from its side.  The player's capsule could then catch the top
		# edge before Elian's forge even though the doorway centre was unobstructed.
		travel_destination = _route_door_approach_point(target_house)

	# A schedule target can place an actor beside a parked horse before the first
	# static-building detour begins. NavigationAgent3D knows the coarse navmesh but
	# the idle mount is a CharacterBody, so a direct first segment can pin the actor
	# between the horse and a wall. Walk radially clear of only a nearby parked
	# mount, then continue through the ordinary authored topology. This is a real
	# waypoint: callers still move with CharacterBody collision and never teleport.
	var horse_departure := _parked_horse_departure_point(cursor, travel_destination, clearance)
	if not horse_departure.is_equal_approx(cursor):
		_append_unique_route_point(result, horse_departure)
		cursor = horse_departure

	var travel_anchors := _bridge_route_points(cursor, travel_destination)
	travel_anchors.append(travel_destination)
	var route_planning_failed := false
	for anchor in travel_anchors:
		if not _append_detoured_route_segment(result, cursor, anchor, maxf(0.1,clearance), 0, []):
			route_planning_failed = true
			break
		cursor = anchor
	if route_planning_failed:
		# An empty route is the explicit blocked result consumed by production
		# actors.  Never preserve partial points: exhausting them would eventually
		# make a controller aim directly at the known-obstructed destination.
		return []
	if not target_house.is_empty():
		# Door threshold segments are deliberately explicit. Sending them back
		# through footprint detouring would route the resident around the house it
		# is supposed to enter.
		_append_unique_route_point(result, target_door_points[0])
		_append_unique_route_point(result, target_door_points[1])
		# Once through the aperture, move into the clear left/right aisle before
		# turning toward the bed. A direct doorway-to-bed diagonal crosses the shared
		# domestic bed collision in the inn, farmhouse and cottage.
		var target_house_node := target_house.get("node") as Node3D
		var destination_local := target_house_node.to_local(destination)
		for interior_waypoint in _interior_route_waypoints(target_house_node,destination_local):
			_append_unique_route_point(result,interior_waypoint)
		_append_unique_route_point(result, destination)
	return result


func _interior_route_waypoints(house: Node3D, destination_local: Vector3) -> Array[Vector3]:
	# These are authored clear lanes through the real furnishing footprints. The
	# previous universal `destination.x, z=1` turn crossed the inn tables, forge
	# anvil and farmhouse pantry. Returned points exclude both the door threshold
	# and destination so the same list can be reversed for an interior departure.
	var local_points: Array[Vector3] = []
	match house.name:
		"The Crown & Hearth Inn":
			local_points = [Vector3(-2.30,1.16,3.20),Vector3(-2.30,1.16,destination_local.z)]
		"Elian's Forge":
			local_points = [Vector3(-4.35,1.16,3.05),Vector3(-4.35,1.16,destination_local.z)]
		"West Farmhouse":
			local_points = [Vector3(-1.30,1.16,3.20),Vector3(-1.30,1.16,destination_local.z)]
		"Kingsmead Stable":
			if destination_local.z < 3.65:
				# Enter the centre aisle first. Only a destination physically beyond a
				# stall partition then turns into its side lane. Treating every tiny
				# negative/positive x offset as a stall target sent centre-aisle Osric
				# out to x=±6.4 and then diagonally through the full-length partition.
				local_points = [Vector3(0.0,1.16,3.65)]
				var stable_stall_boundary := 5.32
				if absf(destination_local.x) > stable_stall_boundary:
					var stall_side := signf(destination_local.x)
					local_points.append(Vector3(stall_side*6.40,1.16,3.65))
		"Maud's Cottage":
			# Maud's inward-opening slab and archive screen leave a real dog-leg rather
			# than one safe diagonal. Stage inside the hinge, use the clear channel
			# between slab and screen, cross the screen's front, then descend beside the
			# wall. These points remain valid when reversed for a departure and include
			# the NPC controller's 0.72 m early-corner advancement.
			local_points = [
				Vector3(0.0,1.16,1.00),
				Vector3(-2.20,1.16,1.00),
				Vector3(-1.95,1.16,3.75),
				Vector3(-4.75,1.16,3.75),
				Vector3(-4.75,1.16,destination_local.z),
			]
	var result: Array[Vector3] = []
	for point in local_points:
		_append_unique_route_point(result,house.to_global(point))
	return result


func _same_enterable_house_route(footprint: Dictionary, start: Vector3, destination: Vector3, clearance: float) -> Array[Vector3]:
	# Same-house travel used to bypass every authored route and aim directly at the
	# semantic target. That is only safe in an empty box. Real interiors contain
	# pantry screens, work bays, beds and (in the stable) full-length stall walls.
	var result: Array[Vector3] = []
	var house := footprint.get("node") as Node3D
	if house == null:
		return result
	var local_start := house.to_local(start)
	var local_destination := house.to_local(destination)
	if house.name == "Kingsmead Stable":
		return _same_stable_route(house,footprint,local_start,local_destination,destination,clearance)

	# Route via the same furnishing-safe lanes used by arrivals and departures.
	# Reversing the start lane takes the actor back toward the doorway without
	# crossing furniture; the destination lane then leads into the target bay.
	var start_lane := _interior_route_waypoints(house,local_start)
	start_lane.reverse()
	for point in start_lane:
		_append_unique_route_point(result,point)
	for point in _interior_route_waypoints(house,local_destination):
		_append_unique_route_point(result,point)
	_append_unique_route_point(result,destination)
	return result


func _same_stable_route(
	house: Node3D,
	footprint: Dictionary,
	local_start: Vector3,
	local_destination: Vector3,
	destination: Vector3,
	clearance: float
	) -> Array[Vector3]:
	var result: Array[Vector3] = []
	var half: Vector2 = footprint.get("half_extents",Vector2(9.0,6.0))
	var width := half.x*2.0
	var depth := float(footprint.get("depth",half.y*2.0))
	var partition_x := width*0.28
	var partition_half_width := 0.14
	var stall_boundary := partition_x+partition_half_width+clearance
	var front_aisle_z := depth*0.29-0.55+clearance+0.27
	# Keep a real turning reserve outside the partition, matching the proven
	# ingress lane used by sleep routes. For the authored 18 m stable this is 6.40.
	var side_lane_x := partition_x+partition_half_width+clearance+0.77
	var start_side := -1.0 if local_start.x < -stall_boundary else (1.0 if local_start.x > stall_boundary else 0.0)
	var destination_side := -1.0 if local_destination.x < -stall_boundary else (1.0 if local_destination.x > stall_boundary else 0.0)

	if start_side != 0.0:
		_append_unique_route_point(result,house.to_global(Vector3(start_side*side_lane_x,1.16,front_aisle_z)))
	if start_side != 0.0 or destination_side != 0.0:
		_append_unique_route_point(result,house.to_global(Vector3(0.0,1.16,front_aisle_z)))
	if destination_side != 0.0:
		_append_unique_route_point(result,house.to_global(Vector3(destination_side*side_lane_x,1.16,front_aisle_z)))
	_append_unique_route_point(result,destination)
	return result


func _parked_horse_departure_point(start: Vector3, destination: Vector3, clearance: float) -> Vector3:
	var start_2d := Vector2(start.x,start.z)
	var destination_step := Vector2(destination.x-start.x,destination.z-start.z)
	var selected_horse: CharacterBody3D
	var selected_distance := INF
	for horse_body in horses:
		if not is_instance_valid(horse_body):
			continue
		var controller := horse_body.get_node_or_null("HorseController") as HorseController
		if controller and (controller.rider != null or controller.follow_player):
			continue
		var distance := start_2d.distance_to(Vector2(horse_body.global_position.x,horse_body.global_position.z))
		# A horse planning its own follow route starts at its exact body centre; do
		# not mistake that self-route for an actor trapped beside a parked mount.
		if distance <= 0.35:
			continue
		var departure_radius := maxf(2.75,clearance+2.25)
		if distance >= departure_radius or distance >= selected_distance:
			continue
		var away := (start_2d-Vector2(horse_body.global_position.x,horse_body.global_position.z)).normalized()
		if destination_step.length_squared() > 0.001 and destination_step.normalized().dot(away) > 0.55:
			# The requested route already walks decisively away from the horse.
			continue
		selected_horse = horse_body
		selected_distance = distance
	if selected_horse == null:
		return start
	var horse_center := Vector2(selected_horse.global_position.x,selected_horse.global_position.z)
	var away_from_horse := (start_2d-horse_center).normalized()
	var required_radius := maxf(2.75,clearance+2.25)
	var tangent := Vector2(-away_from_horse.y,away_from_horse.x)
	# A radial point alone is not sufficient: at Kingsmead's hitching station the
	# horse, rail, and merchant crate form a narrow three-sided pocket. Sweep the
	# actor's real standing capsule through an away-biased fan and use the first
	# physically clear tangent. This also protects future authored work areas from
	# creating the same trap without hardcoding a horse, NPC, or location ID.
	var candidate_directions: Array[Vector2] = [
		(away_from_horse+tangent*0.90).normalized(),
		(away_from_horse-tangent*0.90).normalized(),
		away_from_horse,
		(away_from_horse+tangent*1.65).normalized(),
		(away_from_horse-tangent*1.65).normalized(),
	]
	var step_length := maxf(3.20,required_radius+0.45)
	for direction in candidate_directions:
		if direction.dot(away_from_horse) <= 0.25:
			continue
		var point_2d := start_2d+direction*step_length
		var candidate := Vector3(point_2d.x,terrain_height(point_2d.x,point_2d.y)+0.12,point_2d.y)
		if _route_departure_sweep_is_clear(start,candidate,clearance):
			return candidate
	return start


func _route_departure_sweep_is_clear(start: Vector3, candidate: Vector3, clearance: float) -> bool:
	if not is_inside_tree() or get_world_3d() == null:
		return false
	var capsule := CapsuleShape3D.new()
	# Player/NPC physical radii are 0.42/0.38 m. Navigation clearance can be a
	# little wider, but using it as the physical sweep radius would make the query
	# begin overlapped with a horse even while the real CharacterBody has clearance.
	capsule.radius = minf(0.42,maxf(0.38,clearance))
	capsule.height = 1.80
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = capsule
	query.transform = Transform3D(Basis.IDENTITY,start+Vector3.UP*0.90)
	query.motion = candidate-start
	query.collision_mask = 1
	query.collide_with_bodies = true
	query.collide_with_areas = false
	# Keep the query margin below the measured centimetre-scale initial gap at the
	# regression start; a larger margin would report an overlap that the real
	# CharacterBody does not have and reject every otherwise-clear escape fan.
	query.margin = 0.005
	query.exclude = _route_actor_rids_at_start(start)
	var cast_result := get_world_3d().direct_space_state.cast_motion(query)
	return cast_result.size() >= 2 and float(cast_result[0]) >= 0.985


func _route_actor_rids_at_start(start: Vector3) -> Array[RID]:
	var result: Array[RID] = []
	var actors: Array[Node3D] = []
	if is_instance_valid(player):
		actors.append(player)
	for npc in npcs:
		if is_instance_valid(npc):
			actors.append(npc)
	for horse_body in horses:
		if is_instance_valid(horse_body):
			actors.append(horse_body)
	for bandit in bandits:
		if is_instance_valid(bandit):
			actors.append(bandit)
	for actor in actors:
		if actor.global_position.distance_to(start) <= 0.35 and actor is CollisionObject3D:
			result.append((actor as CollisionObject3D).get_rid())
	return result


func _enterable_route_house_at(point: Vector3) -> Dictionary:
	for footprint in _route_footprints:
		if not bool(footprint.get("enterable",false)):
			continue
		var house := footprint.get("node") as Node3D
		if not is_instance_valid(house):
			continue
		var local := house.to_local(point)
		var half: Vector2 = footprint.get("half_extents",Vector2.ZERO)
		if absf(local.x) <= half.x-0.15 and absf(local.z) <= half.y-0.15:
			return footprint
	return {}


func _enterable_route_threshold_at(point: Vector3) -> Dictionary:
	for footprint in _route_footprints:
		if not bool(footprint.get("enterable",false)):
			continue
		var house := footprint.get("node") as Node3D
		if not is_instance_valid(house):
			continue
		var local := house.to_local(point)
		var depth := float(footprint.get("depth",0.0))
		var front := depth*0.5
		# The ramp is 2.4 m wide. Include its controller-clear side-escape corridor
		# out to local +/-3.35 m plus a numeric reserve. This keeps both the wedged
		# starting capsule and the authored lateral-clear waypoint under direct
		# CharacterBody steering rather than snapping either one back to the navmesh.
		if absf(local.x) <= 3.45 and local.z >= front-0.82 and local.z <= front+3.62:
			return footprint
	return {}


func route_point_uses_direct_collision_steering(point: Vector3) -> bool:
	# Interiors and their raised threshold are intentionally absent from the
	# coarse outdoor NavigationMesh.  Its snapped outdoor path can also end more
	# than a metre sideways from a narrow doorway, pinning the actor on the facade
	# before it ever reaches the interior test below.  Honor the authored centre
	# on both sides of every threshold; CharacterBody collision still owns every
	# centimetre of the motion.
	if not _enterable_route_house_at(point).is_empty():
		return true
	if not _enterable_route_threshold_at(point).is_empty():
		return true
	for footprint in _route_footprints:
		if not bool(footprint.get("enterable",false)):
			continue
		var house := footprint.get("node") as Node3D
		if not is_instance_valid(house):
			continue
		for door_point in _route_door_points(footprint):
			if Vector2(point.x,point.z).distance_to(Vector2(door_point.x,door_point.z)) <= 0.45:
				return true
	return false


func _route_door_points(footprint: Dictionary) -> Array[Vector3]:
	var house := footprint.get("node") as Node3D
	var depth := float(footprint.get("depth",0.0))
	var front := depth*0.5
	# Local +Z is every enterable building's frontage. The outside point lies on
	# open ground beyond the authored ramp's outer lip (front + 3.0).  Keeping a
	# full capsule reserve before centring prevents a lateral approach from hitting
	# the closed convex ramp side.  The following direct segment then crosses the
	# ramp longitudinally to the floorboards beyond the open slab.
	return [
		house.to_global(Vector3(0.0,0.72,front+3.55)),
		house.to_global(Vector3(0.0,1.16,front-1.25)),
	]


func _route_door_approach_point(footprint: Dictionary) -> Vector3:
	var house := footprint.get("node") as Node3D
	var depth := float(footprint.get("depth",0.0))
	# One metre beyond the ordinary outside point is clear of the 3 m ramp, porch
	# posts, and the full 0.48 m route capsule.  The following authored points keep
	# movement on the door centreline instead of weakening any physical collision.
	return house.to_global(Vector3(0.0,0.72,depth*0.5+4.55))


func _bridge_route_points(start: Vector3, destination: Vector3) -> Array[Vector3]:
	var west_edge := BRIDGE_CENTER.x-BRIDGE_HALF_LENGTH
	var east_edge := BRIDGE_CENTER.x+BRIDGE_HALF_LENGTH
	# Use the physical horse-safe opening as the single corridor boundary. Wider
	# overlapping bands previously treated the wheel curb/rail as traversable and
	# allowed a direct sideways route through it.
	var start_near_corridor := absf(start.z-BRIDGE_CENTER.z) <= BRIDGE_NAV_HALF_WIDTH
	var west_outer_x := west_edge-BRIDGE_APPROACH_LENGTH
	var east_outer_x := east_edge+BRIDGE_APPROACH_LENGTH
	var start_in_bridge_corridor := start_near_corridor and start.x >= west_outer_x-1.0 and start.x <= east_outer_x+1.0
	var destination_lateral_to_bridge := absf(destination.z-BRIDGE_CENTER.z) > BRIDGE_NAV_HALF_WIDTH
	if start_in_bridge_corridor and destination_lateral_to_bridge:
		# Rails and curbs deliberately prevent a ninety-degree exit from the deck or
		# approach.  Leave longitudinally through the nearest bank lip before the
		# ordinary world route turns toward a north/south destination.
		# The destination bank owns the exit whenever it is unambiguous. Choosing
		# only the nearest half from the actor could leave the deck on the wrong bank
		# and make the final leg cross open water. Fall back to nearest-side behavior
		# only for lateral destinations whose x remains inside the bridge span.
		var exit_west: bool
		if destination.x <= west_edge:
			exit_west = true
		elif destination.x >= east_edge:
			exit_west = false
		else:
			exit_west = start.x < BRIDGE_CENTER.x or (is_equal_approx(start.x,BRIDGE_CENTER.x) and destination.x < BRIDGE_CENTER.x)
		var lateral_exit: Array[Vector3] = []
		if exit_west:
			if start.x > west_edge+0.35:
				lateral_exit.append(Vector3(west_edge+0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z))
			if start.x > west_outer_x+0.35:
				lateral_exit.append(Vector3(west_outer_x,terrain_height(west_outer_x,BRIDGE_CENTER.z)+0.08,BRIDGE_CENTER.z))
		else:
			if start.x < east_edge-0.35:
				lateral_exit.append(Vector3(east_edge-0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z))
			if start.x < east_outer_x-0.35:
				lateral_exit.append(Vector3(east_outer_x,terrain_height(east_outer_x,BRIDGE_CENTER.z)+0.08,BRIDGE_CENTER.z))
		return lateral_exit
	var destination_near_corridor := absf(destination.z-BRIDGE_CENTER.z) <= BRIDGE_NAV_HALF_WIDTH
	# Keep the exact outer bank lips in the full-crossing branch. They are topology
	# anchors themselves, whereas an interior approach destination must stop before
	# the lip instead of crossing it and reversing.
	var destination_on_west_approach := destination_near_corridor and destination.x > west_outer_x+0.35 and destination.x < west_edge
	var destination_on_east_approach := destination_near_corridor and destination.x > east_edge and destination.x < east_outer_x-0.35
	# A corridor actor heading to a destination on an approach must stop on that
	# approach. The generic full-crossing branch used to continue to the outer bank
	# and then append the nearer destination, forcing a needless reverse climb that
	# could strand horses/players midway down the ramp.
	if start_in_bridge_corridor and destination_on_east_approach:
		var east_approach_route: Array[Vector3] = []
		if start.x <= east_edge:
			if start.x < west_edge:
				east_approach_route.append(Vector3(west_edge+0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z))
			east_approach_route.append(Vector3(east_edge-0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z))
		return east_approach_route
	if start_in_bridge_corridor and destination_on_west_approach:
		var west_approach_route: Array[Vector3] = []
		if start.x >= west_edge:
			if start.x > east_edge:
				west_approach_route.append(Vector3(east_edge-0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z))
			west_approach_route.append(Vector3(west_edge+0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z))
		return west_approach_route
	# The inverse river-landing leg ends on an approach rather than the deck.
	# Reach that approach from its open bank lip instead of entering through a
	# long rail side. Cross-bank starts still use the full crossing logic below.
	if not start_in_bridge_corridor and destination_on_west_approach:
		if start.x <= west_edge:
			return [Vector3(west_outer_x,terrain_height(west_outer_x,BRIDGE_CENTER.z)+0.08,BRIDGE_CENTER.z)]
		if start.x > east_edge:
			return [
				Vector3(east_outer_x,terrain_height(east_outer_x,BRIDGE_CENTER.z)+0.08,BRIDGE_CENTER.z),
				Vector3(east_edge-0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z),
				Vector3(west_edge+0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z),
			]
	if not start_in_bridge_corridor and destination_on_east_approach:
		if start.x >= east_edge:
			return [Vector3(east_outer_x,terrain_height(east_outer_x,BRIDGE_CENTER.z)+0.08,BRIDGE_CENTER.z)]
		if start.x < west_edge:
			return [
				Vector3(west_outer_x,terrain_height(west_outer_x,BRIDGE_CENTER.z)+0.08,BRIDGE_CENTER.z),
				Vector3(west_edge+0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z),
				Vector3(east_edge-0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z),
			]
	var destination_on_deck := (
		destination.x >= west_edge and destination.x <= east_edge
		and destination_near_corridor
	)
	# A ferryman or interaction can be the destination on the bridge itself.  The
	# old crossing-only predicates required a target beyond the opposite bank, so
	# an east-bank actor walked down the river cut toward the deck coordinate.
	# Reach the correct bank lip and deck edge first, then let the caller append
	# the exact on-deck destination.
	if destination_on_deck:
		if start.x > east_edge:
			var east_entry: Array[Vector3] = []
			if start.x > east_outer_x+0.35:
				east_entry.append(Vector3(east_outer_x,terrain_height(east_outer_x,BRIDGE_CENTER.z)+0.08,BRIDGE_CENTER.z))
			east_entry.append(Vector3(east_edge-0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z))
			return east_entry
		if start.x < west_edge:
			var west_entry: Array[Vector3] = []
			if start.x < west_outer_x-0.35:
				west_entry.append(Vector3(west_outer_x,terrain_height(west_outer_x,BRIDGE_CENTER.z)+0.08,BRIDGE_CENTER.z))
			west_entry.append(Vector3(west_edge+0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z))
			return west_entry
		return []
	# A horse can request a fresh route while already on an approach or the deck.
	# Preserve only the remaining directional anchors in that case. Requiring the
	# start to be beyond the opposite deck edge discarded the corridor midway and
	# left a repathing horse to seek a direct bank target through the river seam.
	var west_to_east := destination.x > east_edge and (start.x < west_edge or (start_near_corridor and start.x < east_edge))
	var east_to_west := destination.x < west_edge and (start.x > east_edge or (start_near_corridor and start.x > west_edge))
	if not west_to_east and not east_to_west:
		return []
	var west_outer := Vector3(west_outer_x,terrain_height(west_outer_x,BRIDGE_CENTER.z)+0.08,BRIDGE_CENTER.z)
	var west_deck := Vector3(west_edge+0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z)
	var east_deck := Vector3(east_edge-0.5,BRIDGE_DECK_TOP+0.08,BRIDGE_CENTER.z)
	var east_outer := Vector3(east_outer_x,terrain_height(east_outer_x,BRIDGE_CENTER.z)+0.08,BRIDGE_CENTER.z)
	var route: Array[Vector3] = []
	if west_to_east:
		var eastbound: Array[Vector3] = [west_outer,west_deck,east_deck,east_outer]
		for point in eastbound:
			if point.x > start.x+0.35:
				route.append(point)
	else:
		var westbound: Array[Vector3] = [east_outer,east_deck,west_deck,west_outer]
		for point in westbound:
			if point.x < start.x-0.35:
				route.append(point)
	return route


func _append_detoured_route_segment(
	result: Array[Vector3],
	start: Vector3,
	destination: Vector3,
	clearance: float,
	_depth: int,
	_ignored: Array
	) -> bool:
	# A recursive one-blocker-at-a-time detour can create a waypoint inside a
	# second overlapping footprint, then accidentally exempt its parent blocker
	# for the rest of the recursion.  Build one visibility graph from every live
	# hard footprint instead.  Its nodes are the comfortably expanded OBB corners;
	# an edge exists only when the complete segment is clear of every hard OBB.
	# This handles clustered market props, rotated houses, and both parked horses
	# without mutating or teleporting any actor.
	var route := _visibility_route_points(start,destination,clearance)
	if route.is_empty():
		return false
	for point in route:
		_append_unique_route_point(result,point)
	return true


func _visibility_route_points(start: Vector3, destination: Vector3, clearance: float) -> Array[Vector3]:
	var blockers := _route_blocker_candidates(start,destination,clearance)
	var direct: Array[Vector3] = []
	if blockers.is_empty() or _route_visibility_edge_is_clear(start,destination,blockers,clearance,true,true):
		direct.append(destination)
		return direct

	var nodes: Array[Vector3] = [start,destination]
	for footprint in blockers:
		var blocker_node := footprint.get("node") as Node3D
		if not is_instance_valid(blocker_node):
			continue
		var half: Vector2 = footprint.get("half_extents",Vector2.ZERO)
		var expanded := half+Vector2.ONE*(clearance+0.80)
		var local_corners: Array[Vector2] = [
			Vector2(-expanded.x,-expanded.y), Vector2(expanded.x,-expanded.y),
			Vector2(expanded.x,expanded.y), Vector2(-expanded.x,expanded.y),
		]
		for local_corner in local_corners:
			var corner := blocker_node.to_global(Vector3(local_corner.x,0.0,local_corner.y))
			corner.y = terrain_height(corner.x,corner.z)+0.12
			if _route_point_inside_any_hard_blocker(corner,blockers,clearance,blocker_node):
				continue
			var duplicate := false
			for existing in nodes:
				if Vector2(existing.x,existing.z).distance_squared_to(Vector2(corner.x,corner.z)) < 0.0025:
					duplicate = true
					break
			if not duplicate:
				nodes.append(corner)

	var distances: Array[float] = []
	var previous: Array[int] = []
	var visited: Array[bool] = []
	for _index in nodes.size():
		distances.append(INF)
		previous.append(-1)
		visited.append(false)
	distances[0] = 0.0
	for _iteration in nodes.size():
		var current := -1
		var current_distance := INF
		for node_index in nodes.size():
			if not visited[node_index] and distances[node_index] < current_distance:
				current = node_index
				current_distance = distances[node_index]
		if current < 0:
			break
		if current == 1:
			break
		visited[current] = true
		for neighbor in nodes.size():
			if neighbor == current or visited[neighbor]:
				continue
			if not _route_visibility_edge_is_clear(
				nodes[current],nodes[neighbor],blockers,clearance,current == 0 or neighbor == 0,current == 1 or neighbor == 1
			):
				continue
			var edge_length := Vector2(nodes[current].x,nodes[current].z).distance_to(Vector2(nodes[neighbor].x,nodes[neighbor].z))
			var candidate_distance := current_distance+edge_length
			if candidate_distance < distances[neighbor]:
				distances[neighbor] = candidate_distance
				previous[neighbor] = current
	if distances[1] == INF:
		# Fail closed.  Returning the obstructed destination here would turn a
		# planner failure into the exact wall/horse collision this function guards.
		return []

	var reversed_indices: Array[int] = []
	var cursor := 1
	while cursor > 0:
		reversed_indices.append(cursor)
		cursor = previous[cursor]
		if cursor < 0:
			return []
	var route: Array[Vector3] = []
	for reverse_index in range(reversed_indices.size()-1,-1,-1):
		route.append(nodes[reversed_indices[reverse_index]])
	return route


func _route_blocker_candidates(start: Vector3, destination: Vector3, clearance: float) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	# The graph may legitimately detour outside the straight segment's AABB.
	# Include the complete authored blocker set so such an edge cannot enter an
	# obstacle omitted by a corridor prefilter.  The region has a deliberately
	# bounded set of structures/props, keeping this deterministic graph small.
	for footprint in _route_footprints:
		var blocker_node := footprint.get("node") as Node3D
		if not is_instance_valid(blocker_node):
			continue
		var quest_object := footprint.get("quest_object") as QuestInteractable
		if is_instance_valid(quest_object) and quest_object.enabled:
			# The current live clue is an interaction destination, not an obstacle to
			# route around forever.  All other clue/evidence bodies—including already
			# consumed ones—remain physical blockers for later ordered route legs.
			if Vector2(destination.x,destination.z).distance_to(Vector2(quest_object.global_position.x,quest_object.global_position.z)) <= 0.50:
				continue
		candidates.append(footprint)
	for horse_body in horses:
		if not is_instance_valid(horse_body):
			continue
		var controller := horse_body.get_node_or_null("HorseController") as HorseController
		if controller and (controller.rider != null or controller.follow_player):
			continue
		# Following/ridden horses are excluded by state above.  Retain only a tiny
		# exact-centre guard for explicit self-route probes; a different parked horse
		# even 0.1 m away must remain a live blocker.
		if Vector2(start.x,start.z).distance_to(Vector2(horse_body.global_position.x,horse_body.global_position.z)) <= 0.02:
			continue
		candidates.append({
			"node":horse_body,
			"half_extents":Vector2(0.45,1.175),
			"enterable":false,
			"depth":2.35,
			"dynamic_horse":true,
		})
	return candidates


func _route_point_inside_any_hard_blocker(point: Vector3, blockers: Array[Dictionary], clearance: float, owner: Node3D = null) -> bool:
	for footprint in blockers:
		var blocker_node := footprint.get("node") as Node3D
		if not is_instance_valid(blocker_node) or blocker_node == owner:
			continue
		var local := blocker_node.to_local(point)
		var half: Vector2 = footprint.get("half_extents",Vector2.ZERO)
		var hard := half+Vector2.ONE*clearance
		if absf(local.x) < hard.x-0.001 and absf(local.z) < hard.y-0.001:
			return true
	return false


func _route_visibility_edge_is_clear(
	start: Vector3,
	destination: Vector3,
	blockers: Array[Dictionary],
	clearance: float,
	allows_route_start: bool,
	allows_route_destination: bool
	) -> bool:
	for footprint in blockers:
		var blocker_node := footprint.get("node") as Node3D
		if not is_instance_valid(blocker_node):
			continue
		var local_start_3d := blocker_node.to_local(start)
		var local_destination_3d := blocker_node.to_local(destination)
		var local_start := Vector2(local_start_3d.x,local_start_3d.z)
		var local_destination := Vector2(local_destination_3d.x,local_destination_3d.z)
		var half: Vector2 = footprint.get("half_extents",Vector2.ZERO)
		var hard := half+Vector2.ONE*clearance
		if not _route_segment_crosses_open_rect(local_start,local_destination,hard):
			continue
		var start_inside := _route_point_inside_open_rect(local_start,hard)
		var destination_inside := _route_point_inside_open_rect(local_destination,hard)
		# A route may begin/end in an actor-clearance band that it already occupies,
		# but that short escape/approach must still avoid the actual physical body.
		var endpoint_exception := (allows_route_start and start_inside and not destination_inside) or (allows_route_destination and destination_inside and not start_inside)
		if endpoint_exception and not _route_segment_crosses_open_rect(local_start,local_destination,half+Vector2.ONE*0.02):
			continue
		return false
	return true


static func _route_point_inside_open_rect(point: Vector2, half: Vector2) -> bool:
	return absf(point.x) < half.x-0.0001 and absf(point.y) < half.y-0.0001


static func _route_segment_crosses_open_rect(start: Vector2, destination: Vector2, half: Vector2) -> bool:
	# Slab clipping with a strict midpoint test rejects true interior crossings
	# while allowing tangent travel along a safe rectangle boundary or corner.
	var delta := destination-start
	var t_min := 0.0
	var t_max := 1.0
	for axis in 2:
		var origin := start.x if axis == 0 else start.y
		var direction := delta.x if axis == 0 else delta.y
		var extent := half.x if axis == 0 else half.y
		if absf(direction) < 0.000001:
			if absf(origin) >= extent-0.0001:
				return false
			continue
		var near_t := (-extent-origin)/direction
		var far_t := (extent-origin)/direction
		if near_t > far_t:
			var swap := near_t
			near_t = far_t
			far_t = swap
		t_min = maxf(t_min,near_t)
		t_max = minf(t_max,far_t)
		if t_min >= t_max-0.000001:
			return false
	var clipped_start := maxf(0.0,t_min)
	var clipped_finish := minf(1.0,t_max)
	if clipped_start >= clipped_finish-0.000001:
		return false
	var midpoint := start+delta*((clipped_start+clipped_finish)*0.5)
	return _route_point_inside_open_rect(midpoint,half)


func _first_route_blocker(start: Vector3, destination: Vector3, clearance: float, ignored: Array) -> Dictionary:
	var nearest: Dictionary = {}
	var nearest_distance := INF
	for footprint in _route_blocker_candidates(start,destination,clearance):
		var house := footprint.get("node") as Node3D
		if not is_instance_valid(house) or ignored.has(house):
			continue
		var local_start := house.to_local(start)
		var local_destination := house.to_local(destination)
		var half: Vector2 = footprint.get("half_extents",Vector2.ZERO)
		var hard_clearance := half+Vector2.ONE*clearance
		var start_2d := Vector2(local_start.x,local_start.z)
		var destination_2d := Vector2(local_destination.x,local_destination.z)
		# Endpoints can legitimately sit inside the extra route margin while still
		# remaining outside the actor-radius hard footprint. The planner must route
		# to the nearest margin boundary and then approach them; skipping the whole
		# footprint sends a horse straight through the building's core.
		if not route_segment_needs_rect_detour(start_2d,destination_2d,half,clearance):
			continue
		var distance := Vector2(start.x,start.z).distance_squared_to(Vector2(house.global_position.x,house.global_position.z))
		if distance < nearest_distance:
			nearest_distance = distance
			nearest = footprint
	return nearest


func _detour_around_route_blocker(start: Vector3, destination: Vector3, footprint: Dictionary, clearance: float) -> Array[Vector3]:
	var house := footprint.get("node") as Node3D
	var local_start := house.to_local(start)
	var local_destination := house.to_local(destination)
	var a := Vector2(local_start.x,local_start.z)
	var b := Vector2(local_destination.x,local_destination.z)
	var half: Vector2 = footprint.get("half_extents",Vector2.ZERO)
	# Static avoidance expands the visible footprint by 0.40 m before the
	# NavigationAgent radius is applied. A former 0.42 m route reserve therefore
	# left only two centimetres for a horse to turn and ORCA correctly braked it
	# against the first tangent. Keep a real 0.40 m turning/numerical reserve.
	var expanded := half+Vector2.ONE*(clearance+0.80)
	var selected := rectangular_detour_points(a,b,expanded)
	var route: Array[Vector3] = []
	for local_point in selected:
		var point := house.to_global(Vector3(local_point.x,0.0,local_point.y))
		point.y = terrain_height(point.x,point.z)+0.12
		route.append(point)
	return route


static func _route_point_inside_rect(point: Vector2, half: Vector2) -> bool:
	return absf(point.x) <= half.x and absf(point.y) <= half.y


static func _route_project_to_rect_boundary(point: Vector2, half: Vector2) -> Vector2:
	# Keep the candidates strongly typed. A heterogeneous nested Array leaves the
	# projected Vector2 as Variant and can fail only when the route is exercised.
	var projected := Vector2(half.x,point.y)
	var nearest := half.x-point.x
	var candidates: Array[Vector2] = [
		Vector2(-half.x,point.y),
		Vector2(point.x,half.y),
		Vector2(point.x,-half.y),
	]
	var distances: Array[float] = [half.x+point.x,half.y-point.y,half.y+point.y]
	for index in candidates.size():
		if distances[index] < nearest:
			nearest = distances[index]
			projected = candidates[index]
	return projected


static func _route_segment_intersects_rect(start: Vector2, destination: Vector2, half: Vector2) -> bool:
	return _route_rect_crossings(start,destination,half).size() >= 2


static func route_segment_needs_rect_detour(start: Vector2, destination: Vector2, footprint_half: Vector2, clearance: float) -> bool:
	var hard_clearance := footprint_half+Vector2.ONE*clearance
	var start_in_hard := _route_point_inside_rect(start,hard_clearance)
	var destination_in_hard := _route_point_inside_rect(destination,hard_clearance)
	if start_in_hard and destination_in_hard:
		return false
	return start_in_hard or destination_in_hard or _route_segment_intersects_rect(start,destination,hard_clearance)


static func rectangular_detour_points(start: Vector2, destination: Vector2, half: Vector2) -> Array[Vector2]:
	# Follow the expanded rectangle perimeter between the exact entry and exit
	# edges. Dominant-axis corner guesses can cut diagonally through a rotated
	# building before reaching their first waypoint. An endpoint in the extra
	# route margin is projected only as far as the nearest margin edge, then the
	# true endpoint is restored after the perimeter detour.
	var route_start := _route_project_to_rect_boundary(start,half) if _route_point_inside_rect(start,half) else start
	var route_destination := _route_project_to_rect_boundary(destination,half) if _route_point_inside_rect(destination,half) else destination
	var crossings := _route_rect_crossings(route_start,route_destination,half)
	var empty: Array[Vector2] = []
	if crossings.size() < 2:
		return empty
	var entry: Dictionary = crossings[0]
	var exit: Dictionary = crossings[1]
	var corners: Array[Vector2] = [
		Vector2(-half.x,-half.y), Vector2(half.x,-half.y),
		Vector2(half.x,half.y), Vector2(-half.x,half.y),
	]
	var clockwise := _route_perimeter_candidate(entry,exit,corners,1)
	var counterclockwise := _route_perimeter_candidate(entry,exit,corners,-1)
	var clockwise_length := _route_candidate_length(route_start,route_destination,clockwise)
	var counterclockwise_length := _route_candidate_length(route_start,route_destination,counterclockwise)
	var selected: Array[Vector2] = clockwise if clockwise_length <= counterclockwise_length else counterclockwise
	if route_start.distance_squared_to(start) > 0.0001:
		selected.push_front(route_start)
	if route_destination.distance_squared_to(destination) > 0.0001:
		selected.append(destination)
	return selected


static func _route_rect_crossings(start: Vector2, destination: Vector2, half: Vector2) -> Array[Dictionary]:
	var corners: Array[Vector2] = [
		Vector2(-half.x,-half.y), Vector2(half.x,-half.y),
		Vector2(half.x,half.y), Vector2(-half.x,half.y),
	]
	var crossings: Array[Dictionary] = []
	var delta := destination-start
	var length_squared := maxf(delta.length_squared(),0.000001)
	for edge_index in 4:
		var raw: Variant = Geometry2D.segment_intersects_segment(
			start,destination,corners[edge_index],corners[(edge_index+1)%4]
		)
		if raw is not Vector2:
			continue
		var point: Vector2 = raw
		var duplicate := false
		for existing in crossings:
			var existing_point: Vector2 = existing.get("point",Vector2.ZERO)
			if existing_point.distance_squared_to(point) < 0.000001:
				duplicate = true
				break
		if duplicate:
			continue
		var t := clampf((point-start).dot(delta)/length_squared,0.0,1.0)
		crossings.append({"point":point,"edge":edge_index,"t":t})
	# Geometry2D can omit an intersection when a projected route endpoint lies
	# exactly on an edge. That case is essential for clearance-band destinations:
	# the route must reach the expanded perimeter before approaching the true point
	# outside the actor-radius hard footprint. Add exact boundary endpoints with
	# deterministic edge metadata instead of treating the segment as unblocked.
	var endpoints: Array[Dictionary] = [
		{"point":start,"t":0.0},
		{"point":destination,"t":1.0},
	]
	for endpoint_data: Dictionary in endpoints:
		var endpoint: Vector2 = endpoint_data.get("point",Vector2.ZERO)
		var boundary_edge: int = _route_boundary_edge(endpoint,half)
		if boundary_edge < 0:
			continue
		var already_recorded := false
		for existing in crossings:
			var existing_point: Vector2 = existing.get("point",Vector2.ZERO)
			if existing_point.distance_squared_to(endpoint) < 0.000001:
				already_recorded = true
				break
		if not already_recorded:
			crossings.append({"point":endpoint,"edge":boundary_edge,"t":float(endpoint_data.get("t",0.0))})
	# A straight segment has at most two distinct rectangle crossings. Sort every
	# collected entry because one may have been synthesized above.
	for left_index in range(crossings.size()):
		for right_index in range(left_index+1,crossings.size()):
			if float(crossings[left_index].get("t",0.0)) > float(crossings[right_index].get("t",0.0)):
				var swap: Dictionary = crossings[left_index]
				crossings[left_index] = crossings[right_index]
				crossings[right_index] = swap
	return crossings


static func _route_boundary_edge(point: Vector2, half: Vector2) -> int:
	const EDGE_EPSILON := 0.0001
	# Edge numbering matches the clockwise corner array in the crossing and
	# perimeter helpers: bottom, right, top, left. Corners intentionally resolve
	# to the first matching edge so reverse routes remain deterministic.
	if absf(point.y+half.y) <= EDGE_EPSILON and absf(point.x) <= half.x+EDGE_EPSILON:
		return 0
	if absf(point.x-half.x) <= EDGE_EPSILON and absf(point.y) <= half.y+EDGE_EPSILON:
		return 1
	if absf(point.y-half.y) <= EDGE_EPSILON and absf(point.x) <= half.x+EDGE_EPSILON:
		return 2
	if absf(point.x+half.x) <= EDGE_EPSILON and absf(point.y) <= half.y+EDGE_EPSILON:
		return 3
	return -1


static func _route_perimeter_candidate(entry: Dictionary, exit: Dictionary, corners: Array[Vector2], direction: int) -> Array[Vector2]:
	var result: Array[Vector2] = []
	var entry_edge := int(entry.get("edge",0))
	var exit_edge := int(exit.get("edge",0))
	var corner_index := (entry_edge+1)%4 if direction > 0 else entry_edge
	var final_corner := exit_edge if direction > 0 else (exit_edge+1)%4
	for _step in 5:
		result.append(corners[corner_index])
		if corner_index == final_corner:
			break
		corner_index = (corner_index+direction+4)%4
	# Entry/exit face intersections describe the blocked segment, but they are
	# unsafe steering targets: an avoidance agent can consider itself arrived at
	# the face or brake against it before lateral motion begins. Aim directly at
	# the first/last expanded corners. Projected soft-margin endpoints are still
	# restored explicitly by rectangular_detour_points above.
	return result


static func _route_candidate_length(start: Vector2, destination: Vector2, points: Array[Vector2]) -> float:
	var length := 0.0
	var cursor := start
	for point in points:
		length += cursor.distance_to(point)
		cursor = point
	return length+cursor.distance_to(destination)


func _append_unique_route_point(result: Array[Vector3], point: Vector3) -> void:
	if result.is_empty() or Vector2(result[-1].x,result[-1].z).distance_to(Vector2(point.x,point.z)) > 0.08:
		result.append(point)

func _build_village() -> void:
	var buildings := [
		{"name":"The Crown & Hearth Inn", "p":Vector3(-24,0,-18), "s":Vector3(16,7,12), "enter":true},
		{"name":"Elian's Forge", "p":Vector3(24,0,-16), "s":Vector3(12,6,10), "enter":true},
		{"name":"West Farmhouse", "p":Vector3(-45,0,31), "s":Vector3(14,6.5,11), "enter":true},
		{"name":"Kingsmead Stable", "p":Vector3(41,0,28), "s":Vector3(18,6,12), "enter":true},
		{"name":"Maud's Cottage", "p":Vector3(15,0,34), "s":Vector3(11,5.5,9), "enter":true},
		{"name":"Weaver's House", "p":Vector3(-49,0,-9), "s":Vector3(11,6,9), "enter":false},
		{"name":"Miller's House", "p":Vector3(48,0,-8), "s":Vector3(12,6,10), "enter":false},
		{"name":"Guard House", "p":Vector3(-7,0,-43), "s":Vector3(13,7,10), "enter":false},
		{"name":"Riverside Cottage", "p":Vector3(-63,0,48), "s":Vector3(10,5.5,8), "enter":false},
		{"name":"Granary", "p":Vector3(63,0,44), "s":Vector3(14,7,11), "enter":false},
		{"name":"Chandler's House", "p":Vector3(57,0,-36), "s":Vector3(10,5.5,8), "enter":false},
		{"name":"North Lodge", "p":Vector3(-46,0,-48), "s":Vector3(13,6.5,10), "enter":false},
	]
	for data in buildings:
		_build_house(data.name, data.p, data.s, data.enter)
	_build_market(Vector3(28, 0.6, -2))
	_build_well(Vector3(-8, 0.6, 7))
	_build_village_props()

func _add_lighting_infrastructure() -> void:
	# Structure imports are configured for Godot-generated bake UVs. This is an
	# honest scene-level bake target only: until LightmapGIData is assigned the
	# runtime uses SDFGI/dynamic light and does not pretend a bake exists.
	var lightmap := LightmapGI.new()
	lightmap.name = "Kingsmead LightmapGI bake target"
	lightmap.quality = LightmapGI.BAKE_QUALITY_MEDIUM
	lightmap.texel_scale = 0.32
	add_child(lightmap)

func _build_house(house_name: String, position: Vector3, size: Vector3, enterable: bool) -> void:
	var house := Node3D.new()
	house.name = house_name
	position.y = terrain_height(position.x, position.z) + 0.25
	house.position = position
	house.rotation.y = 0.0 if enterable else _building_facing_toward_square(position)
	add_child(house)
	var width := size.x
	var height := size.y
	var depth := size.z
	_route_footprints.append({
		"node":house,
		"half_extents":Vector2(width*0.5,depth*0.5),
		"enterable":enterable,
		"depth":depth,
	})
	_add_building_terrain_blend(house, width, depth, enterable)
	var authored_path := _authored_structure_path(house_name)
	if ResourceLoader.exists(authored_path):
		_add_authored_structure(house, authored_path, house_name, size)
		_add_village_facade_identity(house, house_name, width, height, depth)
		_add_invisible_house_collision(house, width, height, depth, enterable)
		_add_authored_projection_footprints(house,house_name,width,height,depth)
		_add_navigation_footprint(house, width, height, depth, enterable)
		if not enterable:
			_add_building_occluder(house, width, height, depth)
		if enterable:
			# Seamless interiors remain fully present for physics and interaction, but
			# their dense furnishing meshes and local lights do not need to render
			# through several opaque houses. Reveal them well before the player can
			# reach or see through the doorway.
			var interior_root := Node3D.new()
			interior_root.name = "%s furnished interior render budget" % house_name
			house.add_child(interior_root)
			_interior_roots.append(interior_root)
			_add_authored_interior(interior_root, width, depth, house_name)
			_add_indoor_sleep_anchor(house, house_name)
			_add_door(house, Vector3(-0.875, 0.95, depth * 0.5 + 0.22), house_name)
			house.add_child(_entry_ramp(house, width, depth))
		else:
			_add_door(house, Vector3(-0.875, 0.95, depth * 0.5 + 0.22), house_name, false)
		return
	push_error("Missing authored structure asset: %s" % authored_path)

func _authored_structure_path(house_name: String) -> String:
	var spec: Dictionary = STRUCTURE_ASSETS.get(house_name,{})
	return str(spec.get("path",""))

func _building_facing_toward_square(position: Vector3) -> float:
	# Door/front is authored on local +Z. Orient homes toward the nearest main
	# street so Kingsmead reads as a settlement instead of copied parallel boxes.
	if absf(position.x) > absf(position.z - 4.0):
		return -PI * 0.5 if position.x > 0.0 else PI * 0.5
	return PI if position.z > 4.0 else 0.0

func _add_authored_structure(house: Node3D, path: String, house_name: String, target_size: Vector3) -> void:
	var scene := load(path) as PackedScene
	var model := scene.instantiate()
	model.name = "%s authored exterior" % house_name
	model.set_meta("source_asset",path)
	var authored_size: Vector3 = STRUCTURE_ASSETS.get(house_name,{}).get("size",target_size)
	if not authored_size.is_equal_approx(target_size):
		push_error("Authored structure size mismatch for %s: authored=%s requested=%s" % [house_name,authored_size,target_size])
	model.scale = Vector3.ONE
	# Blender +Y frontage is glTF -Z. Rotate once so authored doors align with
	# Kingsmead's existing +Z interaction/collision frontage.
	model.rotation.y = PI
	house.add_child(model)
	# Blender joins the detailed LOD geometry by material during export, so two
	# household-specific object names cannot survive as glTF child names even
	# though their meshes are present in the dedicated files. Preserve an explicit
	# source-backed semantic marker for runtime inspection and accessibility tools.
	var merged_facade_signatures := {
		"Riverside Cottage":"Riverside net and eel-pot shed",
		"Chandler's House":"Chandler's wattle wax workshop",
	}
	if merged_facade_signatures.has(house_name):
		var signature := Node3D.new()
		signature.name = str(merged_facade_signatures[house_name])
		signature.set_meta("source_asset",path)
		signature.set_meta("authored_in_merged_glb",true)
		model.add_child(signature)
	_configure_authored_lods(model,1.0,house_name)

func _add_building_terrain_blend(house: Node3D, width: float, depth: float, enterable: bool) -> void:
	# A terrain-following feathered footprint removes the hard seam where a level
	# authored foundation meets Kingsmead's low relief. It is visual-only: the
	# analytic terrain and authored foundation remain the sole collision owners.
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var divisions := 8
	var extent := Vector2(width+4.8,depth+4.8)
	for x_index in divisions:
		for z_index in divisions:
			var points: Array[Vector3] = []
			var uvs: Array[Vector2] = []
			var colours: Array[Color] = []
			for corner in [[x_index,z_index],[x_index+1,z_index],[x_index+1,z_index+1],[x_index,z_index+1]]:
				var uv := Vector2(float(corner[0])/divisions,float(corner[1])/divisions)
				var local := Vector3((uv.x-0.5)*extent.x,0,(uv.y-0.5)*extent.y)
				var global_flat := house.global_transform*local
				local.y = terrain_height(global_flat.x,global_flat.z)-house.global_position.y+0.052
				var edge := minf(minf(uv.x,1.0-uv.x),minf(uv.y,1.0-uv.y))*2.0
				var feather := smoothstep(0.0,0.32,edge)
				points.append(local); uvs.append(uv*Vector2(extent.x,extent.y)*0.32); colours.append(Color(1,1,1,feather))
			for triangle in [[0,1,2],[0,2,3]]:
				for corner_index in triangle:
					surface.set_uv(uvs[corner_index])
					surface.set_color(colours[corner_index])
					surface.add_vertex(points[corner_index])
	surface.generate_normals()
	surface.generate_tangents()
	var footprint := MeshInstance3D.new()
	footprint.name = "Footprint terrain blend"
	footprint.mesh = surface.commit()
	footprint.material_override = _building_footprint_material(enterable)
	footprint.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	footprint.visibility_range_end = 92.0
	house.add_child(footprint)

func _building_footprint_material(enterable: bool) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode blend_mix,depth_prepass_alpha,cull_back,diffuse_burley,specular_schlick_ggx;
uniform sampler2D grass_albedo : source_color,filter_linear_mipmap_anisotropic,repeat_enable;
uniform sampler2D mud_albedo : source_color,filter_linear_mipmap_anisotropic,repeat_enable;
uniform sampler2D mud_normal : hint_normal,filter_linear_mipmap_anisotropic,repeat_enable;
uniform float wetness : hint_range(0.0,1.0)=0.0;
uniform float threshold_wear : hint_range(0.0,1.0)=0.6;
void fragment(){
	float irregular=0.78+0.22*sin(UV.x*8.7+sin(UV.y*5.1)*2.4)*sin(UV.y*10.9);
	float wear=smoothstep(0.18,0.82,irregular*threshold_wear);
	vec3 grass=texture(grass_albedo,UV).rgb;
	vec3 mud=texture(mud_albedo,UV*1.12).rgb;
	ALBEDO=mix(grass,mud,0.46+wear*0.36)*(1.0-wetness*0.16);
	NORMAL_MAP=texture(mud_normal,UV*1.12).rgb;
	NORMAL_MAP_DEPTH=0.55;
	ROUGHNESS=mix(0.91,0.31,wetness);
	SPECULAR=mix(0.25,0.66,wetness);
	ALPHA=COLOR.a*smoothstep(0.04,0.34,irregular);
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("grass_albedo",load("res://assets/materials/aerial_grass_rock/diff.png"))
	material.set_shader_parameter("mud_albedo",load("res://assets/materials/muddy_tracks/diff.png"))
	material.set_shader_parameter("mud_normal",load("res://assets/materials/muddy_tracks/nor_gl.png"))
	material.set_shader_parameter("threshold_wear",0.82 if enterable else 0.58)
	_register_weather_material(material,1.0)
	return material

func _add_cottage_variant_massing(house: Node3D, house_name: String, width: float, height: float, depth: float) -> void:
	# Three plots intentionally share the licensed original cottage shell, but not
	# its final silhouette. These additions are original project geometry tied to
	# each household's work and terrain. Large side bays own simple collision and
	# navigation footprints; trim remains visual-only and distance culled by the
	# common beveled-block factory.
	if house_name == "Maud's Cottage":
		var archive_x := -width * 0.5 - 1.22
		var archive_depth := depth * 0.48
		house.add_child(_beveled_block(
			"Maud's limewashed archive side bay",
			Vector3(archive_x,1.82,-0.72), Vector3(2.65,3.64,archive_depth),
			_materials["plaster_lime"], true, 0.085
		))
		var archive_roof := _beveled_block(
			"Maud's low archive roof",
			Vector3(archive_x-0.18,3.84,-0.72), Vector3(3.35,0.28,archive_depth+0.72),
			_materials["thatch_dark"], false, 0.075
		)
		archive_roof.rotation.z = deg_to_rad(-9.0)
		house.add_child(archive_roof)
		house.add_child(_navigation_obstacle(
			"Maud archive bay avoidance", Vector3(archive_x,0,-0.72),
			Vector2(2.9,archive_depth+0.45), 4.25
		))
		var porch := _beveled_block(
			"Maud's asymmetrical oak porch hood",
			Vector3(1.05,3.48,depth*0.5+1.12), Vector3(5.2,0.26,2.65),
			_materials["thatch"], false, 0.065
		)
		porch.rotation.x = deg_to_rad(7.5)
		house.add_child(porch)
		for x in [-1.3,3.35]:
			house.add_child(_beveled_block(
					"Maud porch adzed post", Vector3(x,1.68,depth*0.5+1.78),
					Vector3(0.24,3.36,0.24), _materials["dark_wood"], true, 0.045
				))
			house.add_child(_navigation_obstacle(
					"Maud porch post avoidance", Vector3(x,0,depth*0.5+1.78),
					Vector2(0.52,0.52), 3.55
				))
	elif house_name == "Riverside Cottage":
		var shed_x := width * 0.5 + 1.72
		var shed_depth := depth * 0.70
		house.add_child(_beveled_block(
			"Riverside net and eel-pot shed",
			Vector3(shed_x,1.45,-0.45), Vector3(3.25,2.9,shed_depth),
			_materials["wattle"], true, 0.075
		))
		var shed_roof := _beveled_block(
			"Riverside reed lean-to roof",
			Vector3(shed_x+0.18,3.12,-0.45), Vector3(3.8,0.30,shed_depth+0.85),
			_materials["thatch_dark"], false, 0.075
		)
		shed_roof.rotation.z = deg_to_rad(10.5)
		house.add_child(shed_roof)
		house.add_child(_navigation_obstacle(
			"Riverside shed avoidance", Vector3(shed_x,0,-0.45),
			Vector2(3.5,shed_depth+0.45), 3.6
		))
		for z in [-1.65,0.0,1.65]:
			var rack := _beveled_block(
				"Riverside drying rack", Vector3(-width*0.42,2.15,z),
				Vector3(0.14,3.1,0.14), _materials["dark_wood"], false, 0.025
			)
			rack.rotation.z = deg_to_rad(-2.0+z*1.2)
			house.add_child(rack)
	elif house_name == "Chandler's House":
		var workshop_x := -width * 0.5 - 1.48
		var workshop_depth := depth * 0.62
		house.add_child(_beveled_block(
			"Chandler's wattle wax workshop",
			Vector3(workshop_x,1.58,0.62), Vector3(2.9,3.16,workshop_depth),
			_materials["wattle"], true, 0.078
		))
		var workshop_roof := _beveled_block(
			"Chandler's smoke-stained workshop roof",
			Vector3(workshop_x-0.2,3.34,0.62), Vector3(3.55,0.31,workshop_depth+0.78),
			_materials["thatch_dark"], false, 0.075
		)
		workshop_roof.rotation.z = deg_to_rad(-10.0)
		house.add_child(workshop_roof)
		house.add_child(_navigation_obstacle(
			"Chandler workshop avoidance", Vector3(workshop_x,0,0.62),
			Vector2(3.15,workshop_depth+0.48), 3.85
		))
		var vent_x := workshop_x-0.65
		house.add_child(_beveled_block(
			"Chandler's narrow wax-kettle flue", Vector3(vent_x,height*0.62,-0.35),
			Vector3(0.82,height+1.55,0.82), _materials["stone"], false, 0.10
		))
		for x in [-1.65,1.65]:
			house.add_child(_beveled_block(
					"Chandler frontage rack post", Vector3(x,1.42,depth*0.5+1.15),
					Vector3(0.19,2.84,0.19), _materials["dark_wood"], false, 0.035
				))
		house.add_child(_beveled_block(
			"Chandler frontage work shelf", Vector3(0,1.45,depth*0.5+1.15),
			Vector3(4.0,0.16,0.72), _materials["wood"], false, 0.045
		))

func _add_village_facade_identity(house: Node3D, house_name: String, width: float, height: float, depth: float) -> void:
	# The imported buildings provide detailed PBR shells. This pass gives each
	# address a readable, household-specific skyline and frontage so even the
	# cottages that share a source shell never read as duplicated kit pieces.
	var front_z := depth * 0.5 + 0.25
	match house_name:
		"The Crown & Hearth Inn":
			house.add_child(_masonry_chimney("Inn kitchen chimney", Vector3(-width*0.34,height*0.66,-depth*0.22), height*0.78, 1.18))
			house.add_child(_projecting_upper_bay("Inn corner oriel", Vector3(width*0.30,height*0.64,front_z+0.46), Vector2(3.25,2.15)))
			for x in [-5.25,-2.7,4.8]:
				house.add_child(_framed_glazed_opening("Inn leaded casement",Vector3(x,3.04,front_z),Vector2(1.38,1.72),0.0,"hinged"))
		"Elian's Forge":
			house.add_child(_masonry_chimney("Forge broad smoke stack",Vector3(width*0.34,height*0.56,-depth*0.20),height*1.02,1.62))
			house.add_child(_front_work_porch("Forge shoeing canopy",Vector3(-3.2,0,depth*0.5+1.36),5.0,3.05,true))
			house.add_child(_framed_glazed_opening("Forge small cooling casement",Vector3(3.25,3.0,front_z),Vector2(1.18,1.35),0.0,"iron"))
		"West Farmhouse":
			house.add_child(_roof_dormer("Farmhouse hayloft dormer",Vector3(2.25,height*0.81,depth*0.5+0.16),2.65,1.72))
			house.add_child(_masonry_chimney("Farmhouse offset hearth chimney",Vector3(-width*0.32,height*0.61,-depth*0.16),height*0.86,1.0))
			# Keep the adzed uprights aligned with the authored outer porch posts.  The
			# former 4.7 m hood put another pair at x=+/-2.02, leaving less than one
			# player diameter between the 2.4 m ramp and the east upright.  A player
			# finishing Helena's interaction at x=1.62 was therefore physically caged.
			# This wider, still roof-supported porch preserves the visible structure and
			# opens a real capsule-width lane; no collision is disabled or bypassed.
			house.add_child(_front_work_porch("Farmhouse rain porch",Vector3(0,0,depth*0.5+1.18),6.75,2.45,true))
			house.add_child(_framed_glazed_opening("Farmhouse deep-set casement",Vector3(-3.6,2.82,front_z),Vector2(1.35,1.56),0.0,"boarded"))
		"Kingsmead Stable":
			house.add_child(_roof_ventilator("Stable louvred roof lantern",Vector3(-1.8,height+1.0,0),2.35))
			house.add_child(_front_work_porch("Stable tack lean-to",Vector3(5.7,0,depth*0.5+1.24),5.0,2.55,true))
			for x in [-6.45,6.45]:
				house.add_child(_framed_glazed_opening("Stable slatted clerestory",Vector3(x,3.55,front_z),Vector2(1.55,0.82),0.0,"slatted"))
		"Maud's Cottage":
			house.add_child(_roof_dormer("Maud archive dormer",Vector3(-1.65,height*0.83,depth*0.5+0.18),2.15,1.5))
			house.add_child(_masonry_chimney("Maud narrow hearth chimney",Vector3(width*0.31,height*0.64,-depth*0.18),height*0.82,0.82))
			house.add_child(_framed_glazed_opening("Maud herb-room casement",Vector3(2.9,2.68,front_z),Vector2(1.25,1.52),0.0,"hinged"))
		"Weaver's House":
			house.add_child(_projecting_upper_bay("Weaver north-light loom bay",Vector3(-1.9,height*0.67,front_z+0.44),Vector2(3.1,1.85)))
			house.add_child(_roof_dormer("Weaver thread-store dormer",Vector3(2.35,height*0.84,depth*0.5+0.14),1.85,1.38))
			for x in [-3.25,2.9]:
				house.add_child(_framed_glazed_opening("Weaver tall light",Vector3(x,2.76,front_z),Vector2(1.04,1.88),0.0,"hinged"))
		"Miller's House":
			house.add_child(_masonry_chimney("Millhouse gable chimney",Vector3(-width*0.36,height*0.64,-depth*0.16),height*0.82,0.92))
			house.add_child(_roof_dormer("Millhouse sack-hoist dormer",Vector3(1.8,height*0.84,depth*0.5+0.18),2.05,1.52))
			house.add_child(_framed_glazed_opening("Millhouse flour-dusted casement",Vector3(-2.75,2.82,front_z),Vector2(1.3,1.52),0.0,"boarded"))
		"Guard House":
			house.add_child(_guard_watch_gallery(width,height,depth))
			house.add_child(_masonry_chimney("Guard room double flue",Vector3(width*0.32,height*0.67,-depth*0.22),height*0.78,1.02))
			for x in [-3.8,3.8]:
				house.add_child(_framed_glazed_opening("Guard house arrow casement",Vector3(x,3.18,front_z),Vector2(0.72,1.58),0.0,"iron"))
		"Riverside Cottage":
			house.add_child(_masonry_chimney("Riverside low chimney",Vector3(-width*0.29,height*0.62,-depth*0.18),height*0.76,0.78))
			house.add_child(_framed_glazed_opening("Riverside river-facing casement",Vector3(2.45,2.56,front_z),Vector2(1.34,1.42),0.0,"hinged"))
		"Granary":
			house.add_child(_granary_hoist_front(width,height,depth))
			house.add_child(_roof_ventilator("Granary ridge ventilator",Vector3(-3.6,height+0.72,0),1.72))
		"Chandler's House":
			house.add_child(_roof_dormer("Chandler drying-loft dormer",Vector3(2.25,height*0.83,depth*0.5+0.16),2.0,1.46))
			house.add_child(_framed_glazed_opening("Chandler display casement",Vector3(-2.6,2.62,front_z),Vector2(1.58,1.62),0.0,"hinged"))
		"North Lodge":
			house.add_child(_front_work_porch("North Lodge deep traveller porch",Vector3(0,0,depth*0.5+1.38),6.3,2.85,true))
			house.add_child(_masonry_chimney("North Lodge west chimney",Vector3(-width*0.32,height*0.64,-depth*0.15),height*0.88,0.94))
			house.add_child(_masonry_chimney("North Lodge east chimney",Vector3(width*0.34,height*0.70,depth*0.02),height*0.76,0.78))
			house.add_child(_framed_glazed_opening("North Lodge shuttered light",Vector3(3.35,2.92,front_z),Vector2(1.35,1.62),0.0,"boarded"))

func _framed_glazed_opening(opening_name: String, position: Vector3, size: Vector2, yaw: float, detail: String) -> Node3D:
	var opening := Node3D.new()
	opening.name = opening_name
	opening.position = position
	opening.rotation.y = yaw
	opening.set_meta("optical_recess_depth_m",0.30)
	var width := size.x
	var height := size.y
	# The glazing now sits at the wall plane, a full 0.30 m behind the projecting
	# frame. Four separate oak returns expose that depth from oblique street views;
	# the former shallow solid backing read as a painted dark rectangle.
	opening.add_child(_beveled_block("Deep window shadow box",Vector3(0,0,-0.30),Vector3(width-0.18,height-0.18,0.06),_materials["dark_wood"],false,0.025))
	opening.add_child(_beveled_block("Hand-set glazing",Vector3(0,0,-0.255),Vector3(width-0.18,height-0.18,0.038),_materials["glass"],false,0.008))
	var reveal_blocks: Array = []
	for x in [-width*0.5-0.055,width*0.5+0.055]:
		reveal_blocks.append([Vector3(x,0,-0.115),Vector3(0.15,height+0.28,0.28),Vector3.ZERO])
	for y in [-height*0.5-0.055,height*0.5+0.055]:
		reveal_blocks.append([Vector3(0,y,-0.115),Vector3(width+0.28,0.15,0.28),Vector3.ZERO])
	opening.add_child(_merged_beveled_blocks("Recessed window reveal",reveal_blocks,_materials["dark_wood"],58.0))
	var frame_blocks: Array = []
	for x in [-width*0.5-0.10,width*0.5+0.10]:
		frame_blocks.append([Vector3(x,0,0.11),Vector3(0.16,height+0.34,0.16),Vector3.ZERO])
	for y in [-height*0.5-0.10,height*0.5+0.10]:
		frame_blocks.append([Vector3(0,y,0.11),Vector3(width+0.36,0.16,0.16),Vector3.ZERO])
	var iron_blocks: Array = [
		[Vector3(0,0,-0.225),Vector3(0.065,height-0.12,0.055),Vector3.ZERO],
		[Vector3(0,0,-0.225),Vector3(width-0.12,0.055,0.055),Vector3.ZERO],
	]
	opening.add_child(_beveled_block("Projecting stone drip sill",Vector3(0,-height*0.5-0.19,0.15),Vector3(width+0.55,0.16,0.34),_materials["stone"],false,0.04))
	if detail == "boarded" or detail == "hinged":
		var shutter_blocks: Array = []
		for side in [-1.0,1.0]:
			shutter_blocks.append([
				Vector3(side*(width*0.5+0.36),0,0.17),
				Vector3(0.48,height+0.05,0.10),
				Vector3(0,side*deg_to_rad(8.0 if detail == "hinged" else 2.0),0),
			])
		opening.add_child(_merged_beveled_blocks("Paired weathered oak shutters",shutter_blocks,_materials["wood"],48.0))
	elif detail == "slatted":
		for slat_index in 4:
			frame_blocks.append([Vector3(0,-height*0.34+slat_index*height*0.23,0.18),Vector3(width-0.08,0.075,0.09),Vector3.ZERO])
	elif detail == "iron":
		for x in [-width*0.25,width*0.25]:
			iron_blocks.append([Vector3(x,0,-0.215),Vector3(0.055,height-0.06,0.06),Vector3.ZERO])
	opening.add_child(_merged_beveled_blocks("Merged oak casement frame",frame_blocks,_materials["dark_wood"],58.0))
	opening.add_child(_merged_beveled_blocks("Merged leaded window work",iron_blocks,_materials["iron"],48.0))
	return opening

func _merged_beveled_blocks(node_name: String, blocks: Array, material: Material, visibility_end: float) -> MeshInstance3D:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var unit_block := _chamfered_block_mesh(Vector3.ONE,0.07)
	for data in blocks:
		var block_position: Vector3 = data[0]
		var block_size: Vector3 = data[1]
		var block_rotation: Vector3 = data[2]
		var transform := Transform3D(Basis.from_euler(block_rotation).scaled(block_size),block_position)
		surface.append_from(unit_block,0,transform)
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = surface.commit()
	instance.material_override = material
	instance.visibility_range_end = visibility_end
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return instance

func _masonry_chimney(chimney_name: String, position: Vector3, stack_height: float, width: float) -> Node3D:
	var chimney := Node3D.new()
	chimney.name = chimney_name
	chimney.position = position
	chimney.add_child(_beveled_block("Weathered stone chimney shaft",Vector3(0,stack_height*0.5,0),Vector3(width,stack_height,width*0.82),_materials["stone"],false,0.10))
	chimney.add_child(_beveled_block("Overhanging chimney weather course",Vector3(0,stack_height+0.05,0),Vector3(width+0.28,0.22,width+0.08),_materials["stone"],false,0.055))
	for x in [-width*0.22,width*0.22]:
		var pot := MeshInstance3D.new()
		var pot_mesh := CylinderMesh.new()
		pot_mesh.top_radius = width*0.12
		pot_mesh.bottom_radius = width*0.16
		pot_mesh.height = 0.56
		pot_mesh.radial_segments = 20
		pot_mesh.material = _materials["earthenware"]
		pot.name = "Hand-thrown chimney pot"
		pot.mesh = pot_mesh
		pot.position = Vector3(x,stack_height+0.43,0)
		chimney.add_child(pot)
	return chimney

func _roof_dormer(dormer_name: String, position: Vector3, width: float, dormer_height: float) -> Node3D:
	var dormer := Node3D.new()
	dormer.name = dormer_name
	dormer.position = position
	dormer.add_child(_beveled_block("Limewashed dormer cheek",Vector3(0,0.12,0.2),Vector3(width,dormer_height,1.18),_materials["plaster_lime"],false,0.055))
	for side in [-1.0,1.0]:
		var roof_half := _beveled_block("Asymmetric dormer roof pitch",Vector3(side*width*0.24,dormer_height*0.63,0.10),Vector3(width*0.58,0.18,1.62),_materials["thatch_dark"],false,0.045)
		roof_half.rotation.z = side*deg_to_rad(24.0)
		dormer.add_child(roof_half)
	dormer.add_child(_framed_glazed_opening("Inset dormer casement",Vector3(0,0.10,0.82),Vector2(width*0.48,dormer_height*0.56),0.0,"hinged"))
	return dormer

func _projecting_upper_bay(bay_name: String, position: Vector3, size: Vector2) -> Node3D:
	var bay := Node3D.new()
	bay.name = bay_name
	bay.position = position
	bay.add_child(_beveled_block("Jettied plaster bay",Vector3.ZERO,Vector3(size.x,size.y,1.06),_materials["plaster_warm"],false,0.065))
	for x in [-size.x*0.34,0.0,size.x*0.34]:
		bay.add_child(_framed_glazed_opening("Oriel leaded light",Vector3(x,0.10,0.61),Vector2(size.x*0.25,size.y*0.58),0.0,"hinged"))
	for x in [-size.x*0.38,size.x*0.38]:
		var brace := _beveled_block("Oriel carved support brace",Vector3(x,-size.y*0.72,-0.18),Vector3(0.18,size.y*0.72,0.20),_materials["dark_wood"],false,0.035)
		brace.rotation.z = sign(x)*deg_to_rad(27.0)
		bay.add_child(brace)
	bay.add_child(_beveled_block("Oriel weather hood",Vector3(0,size.y*0.62,-0.02),Vector3(size.x+0.55,0.20,1.52),_materials["thatch_dark"],false,0.045))
	return bay

func _front_work_porch(porch_name: String, position: Vector3, porch_width: float, projection: float, navigation_posts: bool) -> Node3D:
	var porch := Node3D.new()
	porch.name = porch_name
	porch.position = position
	var hood := _beveled_block("Uneven porch roof",Vector3(0,3.18,-projection*0.18),Vector3(porch_width+0.55,0.24,projection+0.45),_materials["thatch_dark"],false,0.055)
	hood.rotation.x = deg_to_rad(6.5)
	porch.add_child(hood)
	for x in [-porch_width*0.43,porch_width*0.43]:
		porch.add_child(_beveled_block("Adzed porch upright",Vector3(x,1.54,projection*0.30),Vector3(0.23,3.08,0.23),_materials["dark_wood"],true,0.045))
		porch.add_child(_beveled_block("Porch stone foot",Vector3(x,0.18,projection*0.30),Vector3(0.52,0.36,0.52),_materials["stone"],true,0.08))
		if navigation_posts:
			porch.add_child(_navigation_obstacle("Porch post avoidance",Vector3(x,0,projection*0.30),Vector2(0.62,0.62),3.4))
	porch.add_child(_beveled_block("Porch wall plate",Vector3(0,2.92,-projection*0.42),Vector3(porch_width,0.24,0.24),_materials["dark_wood"],false,0.04))
	return porch

func _roof_ventilator(vent_name: String, position: Vector3, width: float) -> Node3D:
	var vent := Node3D.new()
	vent.name = vent_name
	vent.position = position
	vent.add_child(_beveled_block("Ventilator timber body",Vector3.ZERO,Vector3(width,1.45,1.45),_materials["dark_wood"],false,0.055))
	for y in [-0.38,-0.12,0.14,0.40]:
		vent.add_child(_beveled_block("Ventilator weather louvre",Vector3(0,y,0.78),Vector3(width*0.78,0.10,0.18),_materials["wood"],false,0.018))
	for side in [-1.0,1.0]:
		var roof_half := _beveled_block("Ventilator roof pitch",Vector3(side*width*0.22,0.92,0),Vector3(width*0.58,0.18,1.82),_materials["thatch_dark"],false,0.04)
		roof_half.rotation.z = side*deg_to_rad(27.0)
		vent.add_child(roof_half)
	return vent

func _guard_watch_gallery(width: float, height: float, depth: float) -> Node3D:
	var gallery := Node3D.new()
	gallery.name = "Guard House projecting watch gallery"
	gallery.position = Vector3(0,height*0.67,depth*0.5+0.92)
	gallery.add_child(_beveled_block("Watch gallery deck",Vector3.ZERO,Vector3(width*0.72,0.30,1.85),_materials["dark_wood"],false,0.055))
	for x in [-width*0.31,-width*0.10,width*0.10,width*0.31]:
		gallery.add_child(_beveled_block("Watch gallery baluster",Vector3(x,0.78,0.66),Vector3(0.13,1.38,0.13),_materials["dark_wood"],false,0.022))
	gallery.add_child(_beveled_block("Watch gallery handrail",Vector3(0,1.42,0.66),Vector3(width*0.72,0.17,0.18),_materials["wood"],false,0.03))
	for x in [-width*0.28,width*0.28]:
		var brace := _beveled_block("Watch gallery knee brace",Vector3(x,-0.58,-0.18),Vector3(0.22,1.55,0.22),_materials["dark_wood"],false,0.035)
		brace.rotation.z = sign(x)*deg_to_rad(28.0)
		gallery.add_child(brace)
	return gallery

func _granary_hoist_front(_width: float, height: float, depth: float) -> Node3D:
	var hoist := Node3D.new()
	hoist.name = "Granary projecting sack hoist"
	hoist.position = Vector3(1.6,height*0.67,depth*0.5+0.42)
	hoist.add_child(_beveled_block("Granary loft loading door",Vector3(0,0,0),Vector3(2.35,2.72,0.22),_materials["dark_wood"],false,0.045))
	hoist.add_child(_beveled_block("Granary hoist beam",Vector3(0,1.82,1.18),Vector3(0.22,0.26,2.7),_materials["dark_wood"],false,0.04))
	var wheel := MeshInstance3D.new()
	var wheel_mesh := TorusMesh.new()
	wheel_mesh.inner_radius = 0.30
	wheel_mesh.outer_radius = 0.42
	wheel_mesh.rings = 24
	wheel_mesh.ring_segments = 12
	wheel_mesh.material = _materials["wood"]
	wheel.name = "Granary timber hoist sheave"
	wheel.mesh = wheel_mesh
	wheel.position = Vector3(0,1.55,2.36)
	wheel.rotation.x = PI*0.5
	hoist.add_child(wheel)
	hoist.add_child(_beveled_block("Granary hoist rope",Vector3(0,0.52,2.36),Vector3(0.035,2.10,0.035),_materials["linen"],false,0.008))
	return hoist

func _configure_authored_lods(model: Node, weather_exposure := 1.0, facade_variant := "") -> void:
	for level in 3:
		var lod_root := model.find_child("LOD%d" % level, true, false)
		if lod_root == null:
			continue
		for node in lod_root.find_children("*", "GeometryInstance3D", true, false):
			if node is not GeometryInstance3D:
				continue
			if level == 0:
				# Village streets and the evidence camera regularly hold complete
				# facades at 65-85 m. Keep the shared UV PBR LOD active there; its
				# texture cost is now bounded and fence-clean.
				node.visibility_range_end = 90.0
			elif level == 1:
				node.visibility_range_begin = 90.0
				node.visibility_range_end = 170.0
			else:
				node.visibility_range_begin = 170.0
				node.visibility_range_end = 330.0
			# SELF range fades dither opaque plaster at the transition and made a
			# complete home look skeletal. Adjacent ranges keep non-glass opaque.
			node.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
			_apply_authored_material(node,weather_exposure,facade_variant,level == 0)

func _apply_authored_material(node: GeometryInstance3D, weather_exposure := 1.0, facade_variant := "", detailed_pbr := true) -> void:
	var token := node.name.to_lower()
	if "door_interior" in token or "bay_shadow" in token:
		node.visible = false
		return
	# Imported facade meshes retain Blender material resource names per surface.
	# Bind those semantics directly so fallback Cube mesh names cannot leave flat
	# generator colours on the production structures.
	node.material_override = null
	var mesh_instance := node as MeshInstance3D
	if mesh_instance != null and mesh_instance.mesh != null:
		var mapped_surfaces := 0
		for surface_index in mesh_instance.mesh.get_surface_count():
			var source_material := mesh_instance.mesh.surface_get_material(surface_index)
			var surface_token := "%s %s %s" % [
				token,
				mesh_instance.mesh.resource_name.to_lower(),
				source_material.resource_name.to_lower() if source_material != null else "",
			]
			var binding := _authored_material_binding(surface_token,facade_variant,detailed_pbr)
			var bound_material := _weather_material_variant(
				str(binding["key"]),binding["material"] as Material,weather_exposure
			)
			mesh_instance.set_surface_override_material(surface_index,bound_material)
			mapped_surfaces += 1
			if str(binding["key"]) != "glass":
				mesh_instance.set_meta("aldoria_opaque_surface_%d" % surface_index,true)
			if not facade_variant.is_empty() and detailed_pbr:
				_record_facade_surface_binding(
					facade_variant,surface_token,str(binding["semantic"]),str(binding["key"]),bound_material
				)
		mesh_instance.set_meta("aldoria_pbr_surface_overrides",mapped_surfaces)
		mesh_instance.set_meta("aldoria_facade_variant",facade_variant)
		return
	var fallback := _authored_material_binding(token,facade_variant,detailed_pbr)
	node.material_override = _weather_material_variant(
		str(fallback["key"]),fallback["material"] as Material,weather_exposure
	)

func _authored_material_binding(token: String, facade_variant := "", detailed_pbr := true) -> Dictionary:
	var semantic := _authored_surface_semantic(token)
	var material_key := semantic
	var base_material: Material = _materials.get(semantic,_materials["wood"]) as Material
	if semantic == "stone":
		material_key = "stone"; base_material = _materials["stone"]
	elif semantic == "plaster":
		if "lime_plaster" in token:
			material_key = "plaster_lime"
		elif facade_variant in ["The Crown & Hearth Inn","West Farmhouse","Granary","North Lodge"]:
			material_key = "plaster_warm"
		else:
			material_key = "plaster"
		base_material = _materials[material_key]
	elif semantic == "thatch":
		material_key = "thatch"; base_material = _materials["thatch"]
	elif semantic == "iron":
		material_key = "iron"; base_material = _materials["iron"]
	elif semantic == "glass":
		material_key = "glass"; base_material = _materials["glass"]
	elif semantic == "rug_red":
		material_key = "rug_red"; base_material = _color_material(Color("6d2825"), 0.98)
	elif semantic == "rug_ochre":
		material_key = "rug_ochre"; base_material = _color_material(Color("a37632"), 0.98)
	elif semantic == "cloth":
		material_key = "cloth_blue" if "blue" in token or "dye" in token else "cloth_russet"; base_material = _color_material(Color("29475a"),0.91) if material_key == "cloth_blue" else _color_material(Color("6b3328"),0.94)
	elif semantic == "wattle":
		material_key = "wattle"; base_material = _materials["wattle"]
	elif semantic == "interior_dark":
		material_key = "interior_dark"; base_material = _color_material(Color("17110d"),1.0)
	if not facade_variant.is_empty():
		if detailed_pbr and _materials.has("facade_"+material_key):
			material_key = "facade_"+material_key
			base_material = _materials[material_key]
		elif not detailed_pbr and _materials.has("lod_"+material_key):
			material_key = "lod_"+material_key
			base_material = _materials[material_key]
	return {"semantic":semantic,"key":material_key,"material":base_material}

func _authored_surface_semantic(source_token: String) -> String:
	# Godot may expose the semantic through the node, mesh, or imported material
	# resource name. Normalize all three and use exact generator identities first.
	var token := source_token.to_lower().replace(" ","_").replace("-","_")
	if "leadlight_glass" in token or "_glass" in token:
		return "glass"
	if "lime_plaster" in token or "_plaster" in token or "plaster_" in token:
		return "plaster"
	if "stone_pbr" in token or "_stone" in token or "foundation" in token or "sill" in token:
		return "stone"
	if "thatch_pbr" in token or "_thatch" in token or "_roof" in token or "canopy" in token:
		return "thatch"
	if "iron_pbr" in token or "_iron" in token or "anvil" in token or "_tool" in token or "bracket" in token:
		return "iron"
	if "weathered_wattle" in token or "_wattle" in token:
		return "wattle"
	if "rug_red" in token:
		return "rug_red"
	if "rug_ochre" in token or "rug_gold" in token:
		return "rug_ochre"
	if "_cloth" in token or "awning" in token or "mattress" in token or "pillow" in token:
		return "cloth"
	if "door_interior_dark" in token or "bay_shadow" in token or "_dark" in token:
		return "interior_dark"
	if "timber_pbr" in token or "_timber" in token or "_wood" in token:
		return "wood"
	return "wood"

func _record_facade_surface_binding(house_name: String, source_token: String, semantic: String, material_key: String, material: Material) -> void:
	var entry: Dictionary = _facade_surface_diagnostics.get(house_name,{
		"counts":{},"tokens":[],"materials":{},
	})
	var counts: Dictionary = entry["counts"]
	counts[semantic] = int(counts.get(semantic,0))+1
	entry["counts"] = counts
	var tokens: Array = entry["tokens"]
	if source_token not in tokens and tokens.size() < 12:
		tokens.append(source_token)
	entry["tokens"] = tokens
	var materials: Dictionary = entry["materials"]
	if material is StandardMaterial3D:
		var standard := material as StandardMaterial3D
		materials[semantic] = {
			"key":material_key,
			"albedo":standard.albedo_color,
			"has_albedo_texture":standard.albedo_texture != null,
			"transparency":standard.transparency,
			"cull_mode":standard.cull_mode,
		}
	entry["materials"] = materials
	_facade_surface_diagnostics[house_name] = entry

func facade_material_diagnostics(camera_position: Vector3) -> Dictionary:
	var visible: Dictionary = {}
	for house_name in _facade_surface_diagnostics:
		var house := find_child(str(house_name),true,false) as Node3D
		if house == null:
			continue
		var distance := house.global_position.distance_to(camera_position)
		if distance > 90.0:
			continue
		var entry: Dictionary = (_facade_surface_diagnostics[house_name] as Dictionary).duplicate(true)
		entry["distance"] = distance
		visible[house_name] = entry
	return {
		"houses":visible,
		"weather_cache_size":_weather_material_cache.size(),
		"weather_binding_count":_weather_material_bindings.size(),
		"surface_wetness":_surface_wetness,
	}

func _add_invisible_house_collision(house: Node3D, width: float, height: float, depth: float, enterable: bool) -> void:
	var door_width := 1.75
	if enterable:
		# The ramp is 2.4 m wide. A full-width foundation ended 0.3 m beyond the
		# facade and exposed its 0.9 m vertical face before the slope rose above it
		# on three hillside plots. Split the support around a 2.5 m ramp channel;
		# authored floor collision supports the seamless room beyond the threshold.
		var ramp_channel := 2.5
		var side_width := (width+0.6-ramp_channel)*0.5
		var side_offset := (ramp_channel+side_width)*0.5
		house.add_child(_collision_box("Left foundation collision",Vector3(-side_offset,0.45,0),Vector3(side_width,0.9,depth+0.6)))
		house.add_child(_collision_box("Right foundation collision",Vector3(side_offset,0.45,0),Vector3(side_width,0.9,depth+0.6)))
	else:
		house.add_child(_collision_box("Foundation collision", Vector3(0,0.45,0), Vector3(width+0.6,0.9,depth+0.6)))
	house.add_child(_collision_box("Back wall collision", Vector3(0,height*0.5,-depth*0.5), Vector3(width,height,0.45)))
	house.add_child(_collision_box("Left wall collision", Vector3(-width*0.5,height*0.5,0), Vector3(0.45,height,depth)))
	house.add_child(_collision_box("Right wall collision", Vector3(width*0.5,height*0.5,0), Vector3(0.45,height,depth)))
	house.add_child(_collision_box("Front left collision", Vector3(-(width+door_width)*0.25,height*0.5,depth*0.5), Vector3((width-door_width)*0.5,height,0.45)))
	house.add_child(_collision_box("Front right collision", Vector3((width+door_width)*0.25,height*0.5,depth*0.5), Vector3((width-door_width)*0.5,height,0.45)))
	var doorway_top := 3.45
	house.add_child(_collision_box("Door lintel collision", Vector3(0,(doorway_top+height)*0.5,depth*0.5), Vector3(door_width,maxf(0.35,height-doorway_top),0.5)))

func _add_authored_projection_footprints(house: Node3D, house_name: String, width: float, _height: float, depth: float) -> void:
	# The GLBs are visual-only. Mirror every controller-height extrusion with a
	# matching physics body, avoidance polygon and deterministic route footprint.
	# The universal rear buttresses are generated on every closed-front shell.
	if house_name != "Kingsmead Stable":
		for buttress in [
			["west rear buttress",Vector3(width*0.42,0.70,-depth*0.5-0.42),Vector3(0.82,1.40,0.78)],
			["east rear buttress",Vector3(-width*0.39,0.79,-depth*0.5-0.42),Vector3(0.82,1.58,0.78)],
		]:
			_add_projection_footprint(house,house_name,str(buttress[0]),buttress[1],buttress[2])
	for spec in EXTERIOR_PROJECTION_SPECS.get(house_name,[]):
		_add_projection_footprint(house,house_name,str(spec[0]),spec[1],spec[2])

func _add_projection_footprint(house: Node3D, house_name: String, label: String, position: Vector3, size: Vector3) -> void:
	var footprint := Node3D.new()
	footprint.name = "%s authored projection footprint" % label
	footprint.position = position
	footprint.set_meta("projection_owner",house_name)
	footprint.set_meta("projection_size",size)
	house.add_child(footprint)
	footprint.add_child(_collision_box("Exact projection collision",Vector3.ZERO,size))
	footprint.add_child(_navigation_obstacle("Exact projection avoidance",Vector3.ZERO,Vector2(size.x,size.z),size.y))
	_register_route_footprint(footprint,Vector2(size.x,size.z)*0.5)

func _collision_box(node_name: String, position: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = node_name
	body.position = position
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape
	body.add_child(collision)
	return body

func _add_door(house: Node3D, position: Vector3, house_name: String, functional := true) -> void:
	var door := DoorScript.new()
	door.name = "%s Door" % house_name
	door.door_name = house_name
	door.position = position
	door.enabled = functional
	house.add_child(door)
	var hinge := Node3D.new()
	hinge.name = "Hinge"
	door.add_child(hinge)
	# The slab's StaticBody3D lives under the animated hinge, so the closed state
	# blocks the doorway and the open transform moves the collision out of the
	# aperture. Private doors remain physically closed even though interaction is
	# disabled; otherwise every non-enterable shell has an invisible open hole.
	var slab := _beveled_block("Door slab", Vector3(0.85, 1.25, 0), Vector3(1.7, 2.5, 0.18), _materials["dark_wood"], true, 0.055)
	hinge.add_child(slab)
	# Board seams, oak braces and forged straps give the working door the same
	# close-camera finish as the authored facade instead of one plain cuboid.
	for board_index in 4:
		var board := _beveled_block("Hand-planed door board", Vector3(0.22 + board_index * 0.42, 1.25, 0.115), Vector3(0.39, 2.38, 0.055), _materials["wood"], false, 0.016)
		hinge.add_child(board)
	for y in [0.48, 1.97]:
		var strap := _beveled_block("Forged door strap", Vector3(0.85, y, 0.165), Vector3(1.54, 0.095, 0.045), _materials["iron"], false, 0.012)
		hinge.add_child(strap)
	var brace := _beveled_block("Diagonal oak door brace", Vector3(0.85, 1.25, 0.16), Vector3(1.72, 0.13, 0.08), _materials["dark_wood"], false, 0.022)
	brace.rotation.z = deg_to_rad(-51.0)
	hinge.add_child(brace)
	var ring := MeshInstance3D.new()
	ring.name = "Forged iron pull ring"
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.10
	ring_mesh.outer_radius = 0.145
	ring_mesh.rings = 24
	ring_mesh.ring_segments = 12
	ring_mesh.material = _materials["iron"]
	ring.mesh = ring_mesh
	ring.position = Vector3(1.38, 1.25, 0.23)
	ring.rotation.x = PI * 0.5
	hinge.add_child(ring)
	if not functional:
		door.interaction_prompt = "Private residence"

func _add_authored_interior(house: Node3D, width: float, depth: float, house_name: String) -> void:
	var path := str(INTERIOR_ASSETS.get(house_name,""))
	if path.is_empty() or not ResourceLoader.exists(path):
		push_error("Missing distinct authored interior asset for %s: %s" % [house_name,path])
		return
	var scene := load(path) as PackedScene
	var model := scene.instantiate()
	model.name = "%s distinct authored interior" % house_name
	model.scale = Vector3.ONE
	model.position.y = INTERIOR_MODEL_BASE_Y
	model.rotation.y = PI
	model.set_meta("source_asset",path)
	model.set_meta("weather_exposure",0.0)
	model.set_meta("floor_visual_top",INTERIOR_FLOOR_VISUAL_TOP)
	model.set_meta("inward_shell_expected",true)
	house.add_child(model)
	_configure_authored_lods(model,0.0)
	# These five production stages own distinct responsibilities and must run once
	# for each enterable interior. Previously only the imported backdrop ran, so
	# the purpose-built shells, ceilings and role dressing were absent at runtime.
	_configure_interior_model_identity(model,house_name)
	_add_interior_wall_lining(house,width,depth,house_name)
	_add_interior_floorboards(house,width,depth)
	_add_interior_ceiling(house,width,depth)
	_add_role_specific_room_shell(house,width,depth,house_name)
	_add_interior_dressing(house,width,depth,house_name)
	_add_authored_interior_collisions(house,house_name,width,depth)
	_add_authored_interior_fire(house,house_name,depth)
	var interior_fill := OmniLight3D.new()
	interior_fill.name = "Warm interior fill"
	interior_fill.position = Vector3(0, 3.0, 0)
	interior_fill.light_color = Color("ffd1a0")
	interior_fill.light_energy = 3.25
	interior_fill.omni_range = minf(10.0, maxf(width, depth) * 0.75)
	interior_fill.shadow_enabled = false
	house.add_child(interior_fill)
	# Two low-energy window bounces keep furniture silhouettes and floor joints
	# readable without flattening the room or pretending that a lightmap exists.
	# They are deliberately shadowless indirect fill; the authored hearth remains
	# the warm, shadow-casting key.
	for side in [-1.0,1.0]:
		var window_bounce := OmniLight3D.new()
		window_bounce.name = "Soft side-window bounce"
		window_bounce.position = Vector3(side*width*0.34,2.35,depth*0.08)
		window_bounce.light_color = Color("c5d5d8")
		window_bounce.light_energy = 1.28
		window_bounce.omni_range = minf(6.5,maxf(width,depth)*0.48)
		window_bounce.shadow_enabled = false
		house.add_child(window_bounce)
	var doorway_fill := OmniLight3D.new()
	doorway_fill.name = "Cool doorway and window bounce"
	doorway_fill.position = Vector3(0,2.75,depth*0.31)
	doorway_fill.light_color = Color("b9d2dc")
	doorway_fill.light_energy = 1.72
	doorway_fill.omni_range = minf(8.0,depth*0.62)
	doorway_fill.shadow_enabled = false
	house.add_child(doorway_fill)

func _add_authored_interior_collisions(house: Node3D, house_name: String, width: float, depth: float) -> void:
	var floor_body := _collision_box(
		"Interior floor collision",
		Vector3(0,INTERIOR_FLOOR_COLLISION_CENTER_Y,0),
		Vector3(width-0.8,INTERIOR_FLOOR_COLLISION_HEIGHT,depth-0.8)
	)
	floor_body.set_meta("visual_floor_top",INTERIOR_FLOOR_VISUAL_TOP)
	house.add_child(floor_body)
	var specs: Dictionary = {
		"The Crown & Hearth Inn":[["Inn service counter",Vector3(4.75,1.75,-2.65),Vector3(5.2,1.5,0.9)],["Inn west table",Vector3(-4.6,1.55,1.6),Vector3(3.0,1.15,1.4)],["Inn centre table",Vector3(0,1.55,1.8),Vector3(3.0,1.15,1.4)]],
		"Elian's Forge":[["Forge anvil",Vector3(-2.7,1.65,0.8),Vector3(1.9,1.4,1.0)],["Forge quench trough",Vector3(2.4,1.55,-2.35),Vector3(2.7,1.0,1.35)],["Forge hearth",Vector3(3.7,1.75,depth*0.36),Vector3(3.0,2.5,1.55)]],
		"West Farmhouse":[["Farmhouse pantry",Vector3(-4.7,2.0,1.25),Vector3(2.8,2.8,4.0)],["Farmhouse table",Vector3(1.2,1.55,-0.2),Vector3(3.7,1.15,1.5)],["Farmhouse bed",Vector3(-3.1,1.55,-3.15),Vector3(2.4,1.15,3.35)]],
		# Stall rails are partitions, not two solid rooms. The previous 4.5 m-wide
		# boxes enclosed Osric's bed anchor and forced depenetration through the wall.
		"Kingsmead Stable":[["Stable west stall partition",Vector3(-5.04,2.0,-0.55),Vector3(0.28,2.5,depth*0.58)],["Stable east stall partition",Vector3(5.04,2.0,-0.55),Vector3(0.28,2.5,depth*0.58)],["Stable trough",Vector3(5.4,1.55,-3.5),Vector3(4.4,1.1,1.5)]],
		"Maud's Cottage":[["Maud archive screen",Vector3(-3.25,2.0,0.65),Vector3(0.5,2.8,3.8)],["Maud writing desk",Vector3(-2.7,1.55,-2.3),Vector3(3.1,1.15,1.4)],["Maud document chest",Vector3(2.65,1.55,-2.75),Vector3(2.4,1.2,1.35)]],
	}
	for spec in specs.get(house_name,[]):
		house.add_child(_collision_box(str(spec[0]),spec[1],spec[2]))

func _add_authored_interior_fire(house: Node3D, house_name: String, depth: float) -> void:
	if house_name == "Kingsmead Stable":
		return
	var anchors := {
		"The Crown & Hearth Inn":Vector3(-5.3,1.28,depth*0.38),
		"Elian's Forge":Vector3(3.7,1.28,depth*0.36),
		"West Farmhouse":Vector3(4.7,1.28,depth*0.36),
		"Maud's Cottage":Vector3(3.45,1.28,depth*0.34),
	}
	var anchor: Vector3 = anchors.get(house_name,Vector3(3.65,1.28,depth*0.36))
	_add_hearth_fire(house,anchor)
	if house_name == "The Crown & Hearth Inn":
		# This measured stone surround replaces the hidden merged inn masonry. The
		# 1.55 m opening keeps the flame visible and the lintel clear of a standing
		# character, while the shallow apron remains against the wall edge.
		house.add_child(_beveled_block("Inn worn flagstone hearth apron",anchor+Vector3(0,-0.055,-0.34),Vector3(3.05,0.15,1.35),_materials["stone"],false,0.075))
		for side in [-1.0,1.0]:
			house.add_child(_beveled_block("Inn coursed stone hearth jamb",anchor+Vector3(side*1.02,0.92,0.23),Vector3(0.48,1.95,0.66),_materials["stone"],false,0.085))
		house.add_child(_beveled_block("Inn broad stone hearth lintel",anchor+Vector3(0,1.93,0.23),Vector3(2.52,0.42,0.72),_materials["stone"],false,0.095))
		house.add_child(_beveled_block("Inn smoke-darkened hearth back",anchor+Vector3(0,0.94,0.47),Vector3(1.62,1.95,0.18),_materials["dark_wood"],false,0.035))
	var fire := OmniLight3D.new()
	fire.name = "%s contained fire light" % house_name
	fire.position = anchor+Vector3.UP*0.9
	fire.light_color = Color("ff9d4d")
	fire.light_energy = 4.25
	fire.omni_range = 8.0
	fire.shadow_enabled = true
	house.add_child(fire)

func _configure_interior_model_identity(model: Node3D, house_name: String) -> void:
	# The shared authored furnishing set is a dense backdrop, not the room's
	# identity. Remove pieces that contradict the trade and keep different woven
	# colours in different homes before the original role-specific geometry lands.
	if house_name == "Kingsmead Stable":
		model.visible = false
		return
	for child in model.find_children("*", "GeometryInstance3D", true, false):
		var node := child as GeometryInstance3D
		if node == null:
			continue
		var token := node.name.to_lower()
		if house_name == "The Crown & Hearth Inn" and ("timber_pbr_merged" in token or "stone_pbr_merged" in token):
			# The first inn export joined shelves, pots, benches, tables and structural
			# wood by material. Hiding an individual oversized or floating furnishing
			# is therefore impossible. Suppress both mutually dependent furnishing
			# layers (removing timber alone would leave stone vessels floating) and
			# retain the authored lime-plaster shell. The complete collision-aligned
			# timber setting and masonry hearth are rebuilt below with named geometry.
			node.visible = false
			node.set_meta("scene_side_replacement","collision-aligned inn furnishing and hearth")
		elif house_name == "Elian's Forge" and ("rug" in token or "awning" in token):
			node.visible = false
		elif house_name == "West Farmhouse" and "rug_red" in token:
			node.visible = false
		elif house_name == "Maud's Cottage" and "rug_ochre" in token:
			node.visible = false
		elif house_name == "The Crown & Hearth Inn" and "rug_red" in token:
			node.visible = false

func _add_role_specific_room_shell(house: Node3D, width: float, depth: float, house_name: String) -> void:
	var shell := Node3D.new()
	shell.name = "%s authored room zoning" % house_name
	house.add_child(shell)
	match house_name:
		"The Crown & Hearth Inn":
			# A broad flagstone service lane and real oak screen divide the public
			# taproom from the kitchen without blocking the route from the door.
			for stone_index in 7:
				var stone_x := -width*0.38+stone_index*1.02
				var stone := _beveled_block("Inn irregular service flag",Vector3(stone_x,1.17,-depth*0.31+sin(stone_index*1.7)*0.08),Vector3(0.94,0.07,1.7),_materials["stone"],false,0.035)
				stone.rotation.y = sin(stone_index*1.29)*0.035
				shell.add_child(stone)
			shell.add_child(_beveled_block("Inn carved service screen",Vector3(width*0.27,2.12,-depth*0.22),Vector3(0.26,2.10,depth*0.34),_materials["dark_wood"],true,0.05))
			shell.add_child(_navigation_obstacle("Inn service screen avoidance",Vector3(width*0.27,0,-depth*0.22),Vector2(0.58,depth*0.36),2.7))
		"Elian's Forge":
			# The forge owns a fire-safe stone work apron and an iron-bound coal
			# screen rather than the farmhouse's full timber floor treatment.
			for tile_x in 4:
				for tile_z in 3:
					var tile_position := Vector3(-1.8+tile_x*1.15,1.18,-depth*0.31+tile_z*1.02)
					var tile := _beveled_block("Forge heat-scarred floor slab",tile_position,Vector3(1.08,0.085,0.94),_materials["stone"],false,0.045)
					tile.rotation.y = sin(float(tile_x*7+tile_z)*1.73)*0.045
					shell.add_child(tile)
			shell.add_child(_beveled_block("Forge masonry spark screen",Vector3(width*0.30,2.08,-depth*0.12),Vector3(0.34,2.15,depth*0.36),_materials["stone"],true,0.08))
			shell.add_child(_navigation_obstacle("Forge spark screen avoidance",Vector3(width*0.30,0,-depth*0.12),Vector2(0.7,depth*0.39),2.8))
		"West Farmhouse":
			# A limewashed pantry enclosure and worn stone threshold create a room
			# plan distinct from the open inn and hard-surfaced forge.
			var pantry_x := -width*0.34
			shell.add_child(_beveled_block("Farmhouse limewashed pantry partition",Vector3(pantry_x,2.60,-depth*0.22),Vector3(0.24,3.0,depth*0.42),_materials["plaster_lime"],true,0.055))
			shell.add_child(_navigation_obstacle("Farmhouse pantry partition avoidance",Vector3(pantry_x,0,-depth*0.22),Vector2(0.56,depth*0.44),3.35))
			for stone_index in 4:
				shell.add_child(_beveled_block("Farmhouse worn door flag",Vector3(-1.35+stone_index*0.9,1.17,depth*0.34),Vector3(0.82,0.065,1.25),_materials["stone"],false,0.03))
		"Kingsmead Stable":
			# The domestic set is suppressed above. An earthen centre aisle and
			# load-bearing stall partitions establish a purpose-built stable plan.
			for aisle_index in 7:
				var aisle_z := -depth*0.37+aisle_index*(depth*0.74/6.0)
				var aisle_patch := _beveled_block("Stable compressed earth aisle",Vector3(sin(aisle_index*1.5)*0.08,1.16,aisle_z),Vector3(3.45,0.07,depth*0.13),_materials["mud"],false,0.045)
				aisle_patch.rotation.y = sin(aisle_index*0.91)*0.025
				shell.add_child(aisle_patch)
			for x in [-width*0.28,width*0.28]:
				shell.add_child(_beveled_block("Stable oak stall partition",Vector3(x,2.20,-0.55),Vector3(0.28,2.25,depth*0.58),_materials["dark_wood"],true,0.05))
				shell.add_child(_navigation_obstacle("Stable stall partition avoidance",Vector3(x,0,-0.55),Vector2(0.62,depth*0.60),2.8))
			for lantern_z in [-2.55,2.35]:
				shell.add_child(_beveled_block("Stable forged lantern frame",Vector3(0,4.08,lantern_z),Vector3(0.42,0.62,0.42),_materials["iron"],false,0.045))
				var lantern_light := OmniLight3D.new()
				lantern_light.name = "Stable hooded lantern light"
				lantern_light.position = Vector3(0,3.96,lantern_z)
				lantern_light.light_color = Color("ffc176")
				lantern_light.light_energy = 1.65
				lantern_light.omni_range = 5.2
				lantern_light.shadow_enabled = false
				shell.add_child(lantern_light)
		"Maud's Cottage":
			# The steward's archive occupies a screened side nook with plaster walls
			# and a narrow woven runner instead of another fully open base room.
			var archive_x := -width*0.30
			shell.add_child(_beveled_block("Maud archive limewashed screen",Vector3(archive_x,2.52,-depth*0.20),Vector3(0.23,2.85,depth*0.40),_materials["plaster_warm"],true,0.055))
			shell.add_child(_navigation_obstacle("Maud archive screen avoidance",Vector3(archive_x,0,-depth*0.20),Vector2(0.54,depth*0.42),3.2))
			shell.add_child(_beveled_block("Maud indigo archive runner",Vector3(-width*0.19,1.16,depth*0.20),Vector3(1.35,0.045,depth*0.48),_color_material(Color("394f62"),0.97),false,0.02))

func _add_interior_wall_lining(house: Node3D, width: float, depth: float, house_name: String) -> void:
	# The inn export's plaster mesh is a useful outer shell, but its large joined
	# atlas panels read as metre-wide ceramic tiles at close range. A continuous
	# room-side lime layer hides those joins without changing the authored wall,
	# doorway or collision footprint. Other interiors retain their distinct shell.
	if house_name != "The Crown & Hearth Inn":
		return
	var lining := Node3D.new()
	lining.name = "Inn continuous lime-plaster wall lining"
	house.add_child(lining)
	var floor_top: float = INTERIOR_FLOOR_VISUAL_TOP
	var wall_height := 3.84
	var wall_y := floor_top+wall_height*0.5
	# Sit ahead of the exterior shell's inward timber bands. The former 0.34 m
	# inset left those deep rails visible through the close-camera wall lining.
	var inset := 0.54
	var thickness := 0.065
	lining.add_child(_beveled_block(
		"Inn seamless rear lime-plaster lining",Vector3(0,wall_y,-depth*0.5+inset),
		Vector3(width-1.18,wall_height,thickness),_materials["inn_lime"],false,0.014
	))
	for side in [-1.0,1.0]:
		lining.add_child(_beveled_block(
			"Inn seamless side lime-plaster lining",Vector3(side*(width*0.5-inset),wall_y,0),
			Vector3(thickness,wall_height,depth-1.18),_materials["inn_lime"],false,0.014
		))
	# Keep the 2.5 m front doorway completely open. The two broad returns and
	# lintel cover imported atlas joins without making a false wall across entry.
	var doorway_width := 2.5
	var return_width := (width-doorway_width)*0.5-0.42
	for side in [-1.0,1.0]:
		lining.add_child(_beveled_block(
			"Inn seamless front lime-plaster return",
			Vector3(side*(doorway_width*0.5+return_width*0.5),wall_y,depth*0.5-inset),
			Vector3(return_width,wall_height,thickness),_materials["inn_lime"],false,0.014
		))
	lining.add_child(_beveled_block(
		"Inn lime-plaster doorway lintel",Vector3(0,floor_top+2.43,depth*0.5-inset-0.002),
		Vector3(doorway_width,0.28,thickness+0.004),_materials["inn_lime"],false,0.014
	))

func _add_interior_floorboards(house: Node3D, width: float, depth: float) -> void:
	# One continuous, thin finish surface replaces the stack of thick beveled
	# blocks. Those blocks exposed bright raised rails around every "board" while
	# the scanned plank texture added a second, perpendicular seam pattern. The
	# result was a grid with black trenches. The scan now owns all board detail;
	# collision remains solely in _add_authored_interior_collisions.
	house.add_child(_beveled_block(
		"Continuous hand-adzed oak interior floor",
		Vector3(0,INTERIOR_FLOOR_VISUAL_TOP-0.021,0),
		Vector3(width-0.82,0.042,depth-0.88),_materials["wood"],false,0.012
	))

func _add_interior_ceiling(house: Node3D, width: float, depth: float) -> void:
	# A readable timber soffit covers the exterior roof's unlit backfaces. Broken
	# bays and restrained tie beams keep it from becoming another featureless
	# slab. Earlier 0.32 m-deep beams doubled the roof bands at eye level.
	var ceiling_y := 5.08
	var bay_count := maxi(4,int(floor(width/2.4)))
	var bay_width := (width-0.7)/float(bay_count)
	for bay in bay_count:
		var x := -width*0.5+0.35+bay_width*(float(bay)+0.5)
		var panel_material: Material = _materials["plaster_warm"] if bay%3 != 1 else _materials["wood"]
		house.add_child(_beveled_block("Smoke-darkened ceiling bay",Vector3(x,ceiling_y,0),Vector3(bay_width-0.08,0.065,depth-0.72),panel_material,false,0.014))
	for beam_x in range(1,bay_count,2):
		var x := -width*0.5+0.35+bay_width*float(beam_x)
		house.add_child(_beveled_block("Interior ceiling tie beam",Vector3(x,ceiling_y-0.105,0),Vector3(0.14,0.16,depth-0.52),_materials["dark_wood"],false,0.026))

func _add_hearth_fire(house: Node3D, position: Vector3) -> void:
	var hearth := Node3D.new()
	hearth.name = "Contained ember and log fire"
	hearth.position = position
	house.add_child(hearth)
	for index in 5:
		var coal := MeshInstance3D.new()
		var coal_mesh := SphereMesh.new()
		coal_mesh.radius = 0.17+float(index%2)*0.035
		coal_mesh.height = 0.21+float(index%3)*0.025
		coal_mesh.radial_segments = 18
		coal_mesh.rings = 10
		coal_mesh.material = _materials["ember"]
		coal.mesh = coal_mesh
		coal.position = Vector3(cos(float(index)*2.17)*0.31,0.03,sin(float(index)*2.17)*0.20)
		hearth.add_child(coal)
	for angle in [-0.52,0.52]:
		var log := MeshInstance3D.new()
		var log_mesh := CylinderMesh.new()
		log_mesh.top_radius = 0.11
		log_mesh.bottom_radius = 0.14
		log_mesh.height = 0.95
		log_mesh.radial_segments = 20
		log_mesh.material = _materials["dark_wood"]
		log.mesh = log_mesh
		log.rotation = Vector3(PI*0.5,angle,0)
		log.position.y = 0.13
		hearth.add_child(log)

func _add_interior_dressing(house: Node3D, width: float, depth: float, house_name: String) -> void:
	# Store floor vessels at wall-side anchors instead of intersecting the inn's
	# table settings. Their multi-curve bodies, feet, rims and pulled handles keep
	# them from reading as primitive cylinders or cones at close camera distance.
	var crock_anchors := [
		Vector3(width*0.37,INTERIOR_FLOOR_VISUAL_TOP,depth*0.24),
		Vector3(width*0.34,INTERIOR_FLOOR_VISUAL_TOP,depth*0.32),
		Vector3(-width*0.37,INTERIOR_FLOOR_VISUAL_TOP,-depth*0.31),
	]
	var crock_materials := [
		_color_material(Color("634c3e"),0.94),
		_color_material(Color("8a725b"),0.91),
		_color_material(Color("504b47"),0.88),
	]
	for crock_index in 3:
		var radius: float = [0.25,0.20,0.22][crock_index]
		var height: float = [0.58,0.42,0.46][crock_index]
		house.add_child(_hand_thrown_crock(
			"Hand-thrown storage crock",crock_anchors[crock_index],
			radius,height,crock_materials[crock_index]
		))
	_add_type_specific_interior(house,width,depth,house_name)

func _hand_thrown_crock(node_name: String, floor_position: Vector3, radius: float, height: float, material: Material) -> Node3D:
	var crock := Node3D.new()
	crock.name = node_name
	crock.position = floor_position
	var body := MeshInstance3D.new()
	body.name = "Wheel-thrown crock foot belly shoulder and neck"
	body.mesh = _lathed_profile_mesh([
		Vector2(0.0,-height*0.5),Vector2(radius*0.62,-height*0.5),
		Vector2(radius*0.72,-height*0.45),Vector2(radius*1.02,-height*0.30),
		Vector2(radius*1.10,-height*0.02),Vector2(radius*1.04,height*0.20),
		Vector2(radius*0.88,height*0.33),Vector2(radius*0.68,height*0.39),
		Vector2(radius*0.66,height*0.47),Vector2(radius*0.78,height*0.50),
	],36)
	body.position.y = height*0.5
	body.material_override = material
	crock.add_child(body)
	var rim := MeshInstance3D.new()
	rim.name = "Rolled earthenware crock rim"
	var rim_mesh := TorusMesh.new()
	rim_mesh.inner_radius = radius*0.65
	rim_mesh.outer_radius = radius*0.80
	rim_mesh.rings = 32
	rim_mesh.ring_segments = 12
	rim_mesh.material = material
	rim.mesh = rim_mesh
	rim.position.y = height-0.006
	crock.add_child(rim)
	var slip_band := MeshInstance3D.new()
	slip_band.name = "Smoke-darkened crock shoulder band"
	var slip_mesh := TorusMesh.new()
	slip_mesh.inner_radius = radius*0.89
	slip_mesh.outer_radius = radius*1.01
	slip_mesh.rings = 32
	slip_mesh.ring_segments = 8
	slip_mesh.material = _color_material(Color("3f3833"),0.86)
	slip_band.mesh = slip_mesh
	slip_band.position.y = height*0.70
	crock.add_child(slip_band)
	for side in [-1.0,1.0]:
		var handle := MeshInstance3D.new()
		handle.name = "Pulled earthenware crock handle"
		var handle_mesh := TorusMesh.new()
		handle_mesh.inner_radius = radius*0.22
		handle_mesh.outer_radius = radius*0.31
		handle_mesh.rings = 24
		handle_mesh.ring_segments = 10
		handle_mesh.material = material
		handle.mesh = handle_mesh
		handle.position = Vector3(side*radius*1.02,height*0.67,0)
		handle.rotation.z = PI*0.5
		handle.scale = Vector3(1.0,1.0,1.28)
		crock.add_child(handle)
	return crock

func _add_type_specific_interior(house: Node3D, width: float, depth: float, house_name: String) -> void:
	var dressing := Node3D.new()
	dressing.name = "%s role-specific interior dressing" % house_name
	house.add_child(dressing)
	if house_name == "The Crown & Hearth Inn":
		# The two table settings use the exact centres and smaller bounds owned by
		# the existing physical collision contract. Their 0.76 m top and 0.46 m
		# benches are measured from the authored floor rather than eyeballed in
		# whole-world coordinates.
		_add_inn_trestle_setting(dressing,Vector3(-4.6,0,1.6))
		_add_inn_trestle_setting(dressing,Vector3(0.0,0,1.8))
		for x in [-4.8,-3.55,-2.3]:
			var cask := _barrel(Vector3(x,1.68,-depth*0.30))
			cask.name = "Inn cellar cask"
			dressing.add_child(cask)
		# Align the service counter with its authored collision instead of mirroring
		# it to the opposite side of the room. The framed-and-panelled replacement
		# stays completely inside the existing service-counter collision.
		_add_inn_service_counter(dressing,Vector3(4.75,0,-2.65))
		# Replace the hidden merged structural timber with an explicit framed inner
		# wall. This preserves medieval construction detail without resurrecting any
		# of the rejected merged furniture.
		for post_x in [-width*0.43,-width*0.22,0.0,width*0.22,width*0.43]:
			dressing.add_child(_beveled_block("Inn inner wall oak post",Vector3(post_x,3.02,-depth*0.465),Vector3(0.22,3.72,0.22),_materials["dark_wood"],false,0.045))
		dressing.add_child(_beveled_block("Inn inner wall oak wall-plate",Vector3(0,4.82,-depth*0.445),Vector3(width*0.86,0.13,0.14),_materials["inn_oak"],false,0.024))
	elif house_name == "Elian's Forge":
		var anvil_base := CylinderMesh.new()
		anvil_base.top_radius = 0.38; anvil_base.bottom_radius = 0.48; anvil_base.height = 1.05; anvil_base.radial_segments = 28
		var stump := MeshInstance3D.new(); stump.name = "Forge anvil stump"; stump.mesh = anvil_base; stump.position = Vector3(-2.5,1.55,1.4); stump.material_override = _materials["dark_wood"]; dressing.add_child(stump)
		dressing.add_child(_beveled_block("Forged anvil face",Vector3(-2.5,2.12,1.4),Vector3(1.55,0.28,0.64),_materials["iron"],false,0.09))
		dressing.add_child(_beveled_block("Forge quench trough",Vector3(2.4,1.5,1.55),Vector3(2.2,0.72,1.05),_materials["dark_wood"],false,0.075))
		for tool_index in 7:
			var tool := MeshInstance3D.new(); var tool_mesh := CylinderMesh.new()
			tool_mesh.top_radius = 0.025; tool_mesh.bottom_radius = 0.045; tool_mesh.height = 1.45; tool_mesh.radial_segments = 12; tool_mesh.material = _materials["iron"]
			tool.name = "Hanging forged hand tool"; tool.mesh = tool_mesh; tool.position = Vector3(-4.5+tool_index*0.34,2.55,-depth*0.34); tool.rotation.x = PI*0.5; dressing.add_child(tool)
	elif house_name == "West Farmhouse":
		for x in [-3.4,-2.25,-1.1]:
			var basket := MeshInstance3D.new(); var basket_mesh := CylinderMesh.new()
			basket_mesh.top_radius = 0.48; basket_mesh.bottom_radius = 0.34; basket_mesh.height = 0.68; basket_mesh.radial_segments = 28; basket_mesh.material = _materials["wattle"]
			basket.name = "Woven produce basket"; basket.mesh = basket_mesh; basket.position = Vector3(x,1.38,depth*0.27); dressing.add_child(basket)
		var churn := MeshInstance3D.new(); var churn_mesh := CylinderMesh.new()
		churn_mesh.top_radius = 0.34; churn_mesh.bottom_radius = 0.45; churn_mesh.height = 1.15; churn_mesh.radial_segments = 28; churn_mesh.material = _materials["wood"]
		churn.name = "Farmhouse butter churn"; churn.mesh = churn_mesh; churn.position = Vector3(width*0.31,1.55,1.9); dressing.add_child(churn)
		dressing.add_child(_beveled_block("Farmhouse pantry dresser",Vector3(width*0.28,2.0,-depth*0.3),Vector3(3.4,2.1,0.68),_materials["wood"],false,0.08))
	elif house_name == "Kingsmead Stable":
		for x in [-5.2,0.0,5.2]:
			dressing.add_child(_beveled_block("Stable stall upright",Vector3(x,2.45,-1.2),Vector3(0.30,3.0,0.30),_materials["dark_wood"],false,0.055))
		for z in [-2.25,-0.35]:
			dressing.add_child(_beveled_block("Stable stall rail",Vector3(0,2.3,z),Vector3(width*0.72,0.22,0.22),_materials["wood"],false,0.04))
		dressing.add_child(_beveled_block("Stone watering trough",Vector3(width*0.28,1.5,depth*0.24),Vector3(4.4,0.82,1.25),_materials["stone"],false,0.18))
		for x in [-4.5,4.0]:
			var hay := _hay_bale(Vector3(x,1.52,depth*0.28)); hay.name = "Stable winter hay"; dressing.add_child(hay)
	else:
		# Maud's cottage has a steward's writing corner and archive chest.
		dressing.add_child(_beveled_block("Steward writing desk",Vector3(-2.7,1.72,2.3),Vector3(2.8,0.18,1.15),_materials["wood"],false,0.065))
		for x in [-3.7,-1.7]:
			dressing.add_child(_beveled_block("Writing desk leg",Vector3(x,1.33,2.3),Vector3(0.18,0.75,0.18),_materials["dark_wood"],false,0.035))
		dressing.add_child(_beveled_block("Steward document chest",Vector3(2.9,1.55,2.65),Vector3(2.2,1.05,1.15),_materials["wood"],false,0.085))
		var candle := MeshInstance3D.new(); var candle_mesh := CylinderMesh.new()
		candle_mesh.top_radius = 0.055; candle_mesh.bottom_radius = 0.07; candle_mesh.height = 0.48; candle_mesh.radial_segments = 20; candle_mesh.material = _color_material(Color("c9b97a"),0.82)
		candle.name = "Steward desk candle"; candle.mesh = candle_mesh; candle.position = Vector3(-2.0,2.08,2.3); dressing.add_child(candle)

func _add_inn_service_counter(parent: Node3D, centre: Vector3) -> void:
	var counter := Node3D.new()
	counter.name = "Inn framed service counter"
	parent.add_child(counter)
	var floor_top: float = INTERIOR_FLOOR_VISUAL_TOP
	var counter_top: float = floor_top+1.02
	var counter_width := 5.05
	var counter_depth := 0.84
	# Narrow top boards, visible end cleats and recessed front panels replace the
	# rejected single slab while preserving the authored collision envelope.
	for board_index in 4:
		var board_z: float = centre.z-counter_depth*0.5+0.115+float(board_index)*0.205
		var board := _beveled_block(
			"Inn hand-planed counter board",Vector3(centre.x,counter_top-0.065,board_z),
			Vector3(counter_width-float(board_index%2)*0.035,0.13,0.195),_materials["wood"],false,0.032
		)
		board.rotation.y = sin(float(board_index)*2.11)*0.005
		counter.add_child(board)
	for end_x in [-counter_width*0.5+0.10,counter_width*0.5-0.10]:
		counter.add_child(_beveled_block(
			"Inn counter end cleat",Vector3(centre.x+end_x,counter_top-0.12,centre.z),
			Vector3(0.16,0.16,counter_depth),_materials["dark_wood"],false,0.025
		))
	var front_z: float = centre.z+counter_depth*0.5-0.03
	var panel_width := 1.40
	for panel_index in 3:
		var panel_x: float = centre.x-1.55+float(panel_index)*1.55
		counter.add_child(_beveled_block(
			"Inn recessed service-counter panel",Vector3(panel_x,floor_top+0.49,front_z-0.055),
			Vector3(panel_width,0.65,0.08),_materials["wood"],false,0.035
		))
	for stile_index in 4:
		var stile_x: float = centre.x-2.33+float(stile_index)*1.55
		counter.add_child(_beveled_block(
			"Inn service-counter frame stile",Vector3(stile_x,floor_top+0.49,front_z),
			Vector3(0.13,0.92,0.12),_materials["dark_wood"],false,0.03
		))
	for rail_y in [floor_top+0.08,floor_top+0.90]:
		counter.add_child(_beveled_block(
			"Inn service-counter frame rail",Vector3(centre.x,rail_y,front_z),
			Vector3(4.78,0.13,0.12),_materials["dark_wood"],false,0.03
		))
	counter.add_child(_beveled_block(
		"Inn service-counter foot rail",Vector3(centre.x,floor_top+0.17,centre.z+0.40),
		Vector3(4.45,0.11,0.11),_materials["dark_wood"],false,0.025
	))

func _add_inn_trestle_setting(parent: Node3D, centre: Vector3) -> void:
	# Give every setting and bench its own namespace. Godot rewrites duplicate
	# sibling names to anonymous @Node labels; separate parents keep the authored
	# geometry names stable for runtime inspection and evidence validation.
	var setting := Node3D.new()
	setting.name = "Inn trestle setting %d" % int(round(centre.x*10.0))
	parent.add_child(setting)
	parent = setting
	var floor_top: float = INTERIOR_FLOOR_VISUAL_TOP
	var table_top: float = floor_top+0.76
	var table_thickness: float = 0.075
	# A single joined top keeps one clean furniture silhouette. The former five
	# independently beveled boards produced thick parallel rails and read as a
	# floating slab stack. Breadboard ends, aprons, pegged trestles and braces now
	# carry the authored joinery detail below the continuous working surface.
	parent.add_child(_beveled_block(
		"Inn hand-planed trestle table top",
		Vector3(centre.x,table_top-table_thickness*0.5,centre.z),
		Vector3(1.92,table_thickness,0.70),_materials["inn_oak"],false,0.026
	))
	for end_x in [-0.91,0.91]:
		parent.add_child(_beveled_block(
			"Inn tabletop breadboard end",
			Vector3(centre.x+end_x,table_top-0.054,centre.z),
			Vector3(0.10,0.078,0.71),_materials["inn_oak"],false,0.020
		))
	for apron_z in [-0.285,0.285]:
		parent.add_child(_beveled_block(
			"Inn joined table side apron",
			Vector3(centre.x,table_top-0.125,centre.z+apron_z),
			Vector3(1.64,0.11,0.055),_materials["inn_oak"],false,0.016
		))
	for x_offset in [-0.68,0.68]:
		var leg_height := table_top-table_thickness-floor_top
		var leg_x := centre.x+float(x_offset)
		var trestle := Node3D.new()
		trestle.name = "Inn joined table trestle"
		parent.add_child(trestle)
		for side in [-1.0,1.0]:
			var leg := _beveled_block(
				"Inn splayed trestle leg",
				Vector3(leg_x,floor_top+leg_height*0.5,centre.z+side*0.185),
				Vector3(0.12,leg_height,0.10),_materials["inn_oak"],false,0.022
			)
			leg.rotation.x = side*deg_to_rad(7.0)
			trestle.add_child(leg)
		trestle.add_child(_beveled_block(
			"Inn trestle foot",Vector3(leg_x,floor_top+0.055,centre.z),
			Vector3(0.17,0.075,0.56),_materials["inn_oak"],false,0.018
		))
		trestle.add_child(_beveled_block(
			"Inn trestle shoulder",Vector3(leg_x,table_top-0.15,centre.z),
			Vector3(0.15,0.08,0.52),_materials["inn_oak"],false,0.018
		))
	parent.add_child(_beveled_block(
		"Inn pegged trestle stretcher",
		Vector3(centre.x,floor_top+0.22,centre.z),
		Vector3(1.36,0.075,0.075),_materials["inn_oak"],false,0.018
	))
	# Both benches remain within the existing 1.4 m-deep table collision. They
	# therefore cannot create a visible seat that the controller clips through.
	for side_value in [-1.0,1.0]:
		var side: float = float(side_value)
		var bench_z: float = centre.z+side*0.48
		var seat_top: float = floor_top+0.46
		var seat_thickness := 0.085
		var bench_group := Node3D.new()
		bench_group.name = "Inn bench side %d" % int(side)
		parent.add_child(bench_group)
		bench_group.add_child(_beveled_block(
			"Inn joined oak bench seat",Vector3(centre.x,seat_top-seat_thickness*0.5,bench_z),
			Vector3(1.74,seat_thickness,0.27),_materials["inn_oak"],false,0.025
		))
		bench_group.add_child(_beveled_block(
			"Inn bench joined apron",Vector3(centre.x,seat_top-0.105,bench_z),
			Vector3(1.46,0.09,0.065),_materials["inn_oak"],false,0.017
		))
		for x_offset in [-0.61,0.61]:
			var bench_leg_x: float = centre.x+float(x_offset)
			for leg_side in [-1.0,1.0]:
				var bench_leg := _beveled_block(
					"Inn bench splayed leg",
					Vector3(bench_leg_x,floor_top+0.17,bench_z+leg_side*0.065),
					Vector3(0.105,0.34,0.085),_materials["inn_oak"],false,0.019
				)
				bench_leg.rotation.x = leg_side*deg_to_rad(6.0)
				bench_group.add_child(bench_leg)
		bench_group.add_child(_beveled_block(
			"Inn bench low stretcher",Vector3(centre.x,floor_top+0.20,bench_z),
			Vector3(1.22,0.065,0.065),_materials["inn_oak"],false,0.016
		))
	_add_inn_tableware(parent,centre,table_top)

func _add_inn_tableware(parent: Node3D, centre: Vector3, table_top: float) -> void:
	# Small lathed vessels, plates and iron handles break up the broad horizontal
	# forms without increasing collision complexity.  Every round surface uses
	# enough radial segments to stay smooth at the close interior framing.
	var pewter_material := _color_material(Color("807d74"),0.56)
	var vessel_colours := [Color("60453a"),Color("9a826b"),Color("575356")]
	var slip_colours := [Color("c4aa84"),Color("514945"),Color("b39a76")]
	for vessel_index in 3:
		var vessel_radius: float = [0.070,0.062,0.066][vessel_index]
		var vessel_height: float = [0.20,0.17,0.185][vessel_index]
		var vessel_material := _color_material(vessel_colours[vessel_index],0.84+float(vessel_index)*0.04)
		var vessel := MeshInstance3D.new()
		vessel.name = "Inn wheel-thrown drinking vessel"
		vessel.mesh = _lathed_profile_mesh([
			Vector2(0.0,-vessel_height*0.5),Vector2(vessel_radius*0.62,-vessel_height*0.5),
			Vector2(vessel_radius*0.82,-vessel_height*0.44),Vector2(vessel_radius*1.05,-vessel_height*0.22),
			Vector2(vessel_radius*1.10,vessel_height*0.08),Vector2(vessel_radius*0.88,vessel_height*0.31),
			Vector2(vessel_radius*0.72,vessel_height*0.40),Vector2(vessel_radius*0.84,vessel_height*0.50),
		],36)
		vessel.material_override = vessel_material
		vessel.position = Vector3(
			centre.x-0.52+float(vessel_index)*0.52,
			table_top+vessel_height*0.5,
			centre.z-0.10+float(vessel_index%2)*0.18
		)
		parent.add_child(vessel)
		var rim := MeshInstance3D.new()
		rim.name = "Inn rolled drinking-vessel rim"
		var rim_mesh := TorusMesh.new()
		rim_mesh.inner_radius = vessel_radius*0.70
		rim_mesh.outer_radius = vessel_radius*0.86
		rim_mesh.rings = 28
		rim_mesh.ring_segments = 10
		rim_mesh.material = vessel_material
		rim.mesh = rim_mesh
		rim.position = vessel.position+Vector3(0,vessel_height*0.49,0)
		parent.add_child(rim)
		var slip := MeshInstance3D.new()
		slip.name = "Inn ash-slip vessel shoulder band"
		var slip_mesh := TorusMesh.new()
		slip_mesh.inner_radius = vessel_radius*0.82
		slip_mesh.outer_radius = vessel_radius*0.96
		slip_mesh.rings = 24
		slip_mesh.ring_segments = 8
		slip_mesh.material = _color_material(slip_colours[vessel_index],0.80)
		slip.mesh = slip_mesh
		slip.position = vessel.position+Vector3(0,vessel_height*0.27,0)
		parent.add_child(slip)
		var handle := MeshInstance3D.new()
		handle.name = "Inn pulled earthenware cup handle"
		var handle_mesh := TorusMesh.new()
		handle_mesh.inner_radius = vessel_radius*0.34
		handle_mesh.outer_radius = vessel_radius*0.48
		handle_mesh.rings = 24
		handle_mesh.ring_segments = 10
		handle_mesh.material = vessel_material
		handle.mesh = handle_mesh
		handle.position = vessel.position+Vector3(vessel_radius*0.98,0.0,0.0)
		handle.rotation.z = PI*0.5
		parent.add_child(handle)
	for plate_index in 2:
		var plate := MeshInstance3D.new()
		plate.name = "Inn hammered pewter trencher"
		var plate_mesh := CylinderMesh.new()
		plate_mesh.top_radius = 0.17
		plate_mesh.bottom_radius = 0.15
		plate_mesh.height = 0.018
		plate_mesh.radial_segments = 40
		plate_mesh.material = pewter_material
		plate.mesh = plate_mesh
		plate.position = Vector3(centre.x-0.28+float(plate_index)*0.58,table_top+0.012,centre.z+0.14)
		parent.add_child(plate)

func _add_navigation_footprint(house: Node3D, width: float, height: float, depth: float, enterable: bool) -> void:
	if not enterable:
		house.add_child(_navigation_obstacle("Building avoidance", Vector3.ZERO, Vector2(width + 0.8, depth + 0.8), height + 3.0))
		return
	var wall := 0.7
	house.add_child(_navigation_obstacle("Left wall avoidance", Vector3(-width*0.5,0,0), Vector2(wall, depth), height))
	house.add_child(_navigation_obstacle("Right wall avoidance", Vector3(width*0.5,0,0), Vector2(wall, depth), height))
	house.add_child(_navigation_obstacle("Back wall avoidance", Vector3(0,0,-depth*0.5), Vector2(width, wall), height))
	var doorway := 2.5
	var front_width := (width - doorway) * 0.5
	for x in [-(width + doorway) * 0.25, (width + doorway) * 0.25]:
		house.add_child(_navigation_obstacle("Front wall avoidance", Vector3(x,0,depth*0.5), Vector2(front_width, wall), height))

func _add_indoor_sleep_anchor(house: Node3D, house_name: String) -> void:
	var assignments := {
		"The Crown & Hearth Inn":["agnes", Vector3(-4.4,1.14,-1.15)],
		"Elian's Forge":["elian", Vector3(-3.2,1.14,-2.35)],
		# This centre-rear bedside point is clear of the pantry, table and bed boxes.
		# The former (-3.7, 0.35) target was inside the pantry collision itself.
		"West Farmhouse":["aelis", Vector3(0.0,1.14,-2.0)],
		"Kingsmead Stable":["osric", Vector3(-5.7,1.14,-2.20)],
		"Maud's Cottage":["maud", Vector3(-4.35,1.14,-1.10)],
	}
	if not assignments.has(house_name):
		return
	var assignment: Array = assignments[house_name]
	var npc_id := str(assignment[0])
	var anchor_position: Vector3 = assignment[1]
	var pallet_position := anchor_position+Vector3(0.72,0.035,0.0)
	if assignment.size() >= 3:
		pallet_position = assignment[2]
	var anchor := Marker3D.new()
	anchor.name = "NPC Bed Anchor %s" % npc_id
	anchor.position = anchor_position
	house.add_child(anchor)
	# A dedicated bedroll makes the schedule target an authored place rather than
	# an invisible point at a wall. It remains non-colliding so a sleeping NPC's
	# capsule cannot be rejected from its own anchor.
	var bed := Node3D.new()
	bed.name = "%s indoor sleeping pallet" % npc_id.capitalize()
	bed.position = pallet_position
	bed.add_child(_beveled_block("Oak bed frame",Vector3(0,0.13,0),Vector3(1.78,0.22,0.76),_materials["dark_wood"],false,0.055))
	bed.add_child(_beveled_block("Wool sleeping pallet",Vector3(0,0.28,0),Vector3(1.62,0.16,0.66),_materials["linen"],false,0.075))
	house.add_child(bed)

func _navigation_obstacle(node_name: String, position: Vector3, size: Vector2, height: float) -> NavigationObstacle3D:
	var obstacle := NavigationObstacle3D.new()
	obstacle.name = node_name
	obstacle.position = position
	obstacle.height = height
	obstacle.avoidance_enabled = true
	var half := size * 0.5
	obstacle.vertices = PackedVector3Array([
		Vector3(-half.x,0,-half.y), Vector3(half.x,0,-half.y),
		Vector3(half.x,0,half.y), Vector3(-half.x,0,half.y),
	])
	return obstacle

func _add_building_occluder(house: Node3D, width: float, height: float, depth: float) -> void:
	var instance := OccluderInstance3D.new()
	instance.name = "Building occluder"
	instance.position.y = (height + 2.5) * 0.5
	var occluder := BoxOccluder3D.new()
	occluder.size = Vector3(width, height + 2.5, depth)
	instance.occluder = occluder
	house.add_child(instance)

func _entry_ramp(house: Node3D, _width: float, depth: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = "Walkable entry ramp"
	var half_width := 1.2
	var outer_z := depth * 0.5 + 3.0
	# Meet the physical floor at its exact collision top with a short level landing
	# that spans both sides of the floor's front face.  The previous ramp stayed
	# sloped through the overlap and ended two centimetres below the raised floor,
	# so every doorway still exposed a vertical collision lip. A CharacterBody
	# capsule could settle against that lip even though the meshes overlapped. The
	# symbolic height and 0.72 m landing remove the face instead of masking it with
	# a teleport or a larger controller step allowance.
	var floor_front_z := (depth-0.8)*0.5
	var floor_collision_top := INTERIOR_FLOOR_COLLISION_CENTER_Y+INTERIOR_FLOOR_COLLISION_HEIGHT*0.5
	var landing_outer_z := floor_front_z+0.36
	var inner_z := floor_front_z-0.36
	var slope_segments := 16
	var width_segments := 4
	var ramp_rows: Array[PackedVector3Array] = []
	# Sampling only the two outer corners left one long ramp plane close enough to
	# the nonlinear Forge terrain for floor snapping to alternate between both
	# surfaces. Build a dense top-surface grid from the physical terrain instead.
	# Five lateral samples catch cross-slope curvature, and the roughly 19 cm
	# longitudinal cadence avoids a second floor inside the 0.35 m snap band.
	for row_index in range(slope_segments+1):
		var slope_alpha := float(row_index)/float(slope_segments)
		var local_z := lerpf(outer_z,landing_outer_z,slope_alpha)
		var row := PackedVector3Array()
		for column_index in range(width_segments+1):
			var width_alpha := float(column_index)/float(width_segments)
			var local_x := lerpf(-half_width,half_width,width_alpha)
			var terrain_sample_world := house.to_global(Vector3(local_x,0.0,local_z))
			# Meet terrain exactly at the outer row. A smooth parabolic crown separates
			# the authored slope from the second terrain floor without the former hard
			# taper crease at Forge local z=5.34. It reaches 18 cm only at mid-ramp and
			# returns continuously to the exact level landing.
			var physical_terrain_y := terrain_collision_height(terrain_sample_world.x,terrain_sample_world.z)
			terrain_sample_world.y = physical_terrain_y
			var terrain_surface_y := house.to_local(terrain_sample_world).y
			var outer_edge_y := terrain_surface_y if row_index == 0 else ramp_rows[0][column_index].y
			var nominal_y := lerpf(outer_edge_y,floor_collision_top,slope_alpha)
			var crown_clearance := ENTRY_RAMP_TERRAIN_CLEARANCE*4.0*slope_alpha*(1.0-slope_alpha)
			var vertex_y := floor_collision_top if row_index == slope_segments else maxf(nominal_y,terrain_surface_y)+crown_clearance
			row.append(Vector3(local_x,vertex_y,local_z))
		ramp_rows.append(row)
	# A final floor-level row behind the collision face retains the exact 0.72 m
	# coplanar landing proven by the threshold regression gate.
	var landing_inner_row := PackedVector3Array()
	for column_index in range(width_segments+1):
		var width_alpha := float(column_index)/float(width_segments)
		var local_x := lerpf(-half_width,half_width,width_alpha)
		landing_inner_row.append(Vector3(local_x,floor_collision_top,inner_z))
	ramp_rows.append(landing_inner_row)
	var top_faces := PackedVector3Array()
	for row_index in range(ramp_rows.size()-1):
		var outer_row := ramp_rows[row_index]
		var inner_row := ramp_rows[row_index+1]
		for column_index in range(width_segments):
			top_faces.append_array(PackedVector3Array([
				outer_row[column_index],outer_row[column_index+1],inner_row[column_index+1],
				outer_row[column_index],inner_row[column_index+1],inner_row[column_index],
			]))
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Trimesh collision is one-sided, so keep the two ramp faces counter-clockwise
	# when viewed from above. The old order paired an explicit upward render normal
	# with downward-facing collision and stopped residents at the threshold.
	for vertex in top_faces:
		surface.set_uv(Vector2(vertex.x, vertex.z) * 0.45)
		surface.add_vertex(vertex)
	surface.generate_normals()
	surface.generate_tangents()
	var mesh := surface.commit()
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = mesh
	mesh_instance.material_override = _materials["stone"]
	body.add_child(mesh_instance)
	# Collide only with the authored walking surface. A closed convex wedge adds
	# vertical end and side faces that do not exist visually; those faces trapped
	# the player at all five thresholds and beside the farmhouse porch. The open
	# triangle surface stays free of manufactured side/end walls in both directions.
	var ramp_surface := ConcavePolygonShape3D.new()
	# Retain backface collision for the open outer boundary: runtime traversal
	# proves NPC CharacterBody capsules otherwise catch at route index 1 before
	# acquiring the upward face. The exact terrain-level outer row and the raised
	# segmented crown prevent this dependable two-sided surface from forming the
	# former long overlapping floor-snap trap.
	ramp_surface.backface_collision = true
	ramp_surface.set_faces(top_faces)
	var collision := CollisionShape3D.new()
	collision.name = "Walkable top surface collision"
	collision.shape = ramp_surface
	body.add_child(collision)
	return body

func _build_village_props() -> void:
	var props := Node3D.new()
	props.name = "Village dressing"
	add_child(props)
	if ResourceLoader.exists(VILLAGE_DRESSING_PATH):
		var authored_scene := load(VILLAGE_DRESSING_PATH) as PackedScene
		var authored_dressing := authored_scene.instantiate()
		authored_dressing.name = "Kingsmead authored village dressing"
		authored_dressing.position.y = 0.58
		authored_dressing.set_meta("source_asset",VILLAGE_DRESSING_PATH)
		props.add_child(authored_dressing)
		_configure_authored_lods(authored_dressing,1.0)
	else:
		push_error("Missing authored village dressing asset: %s" % VILLAGE_DRESSING_PATH)
	for position in [Vector3(-31,0,-9), Vector3(-18,0,-8), Vector3(30,0,-8), Vector3(49,0,20), Vector3(-37,0,24), Vector3(15,0,27), Vector3(56,0,36), Vector3(-57,0,-1)]:
		position.y = terrain_height(position.x, position.z) + 0.72
		var barrel := _barrel(position)
		props.add_child(barrel)
		_register_route_footprint(barrel,Vector2(0.62,0.62))
	for position in [Vector3(-28,0,-7), Vector3(27,0,-7), Vector3(35,0,20), Vector3(-39,0,25), Vector3(12,0,29), Vector3(54,0,34)]:
		position.y = terrain_height(position.x, position.z) + 0.45
		var crate := _merchant_crate(position)
		props.add_child(crate)
		_register_route_footprint(crate,Vector2(0.70,0.62))
	for z in [-26.0, 18.0, 55.0]:
		var fence := _fence_run(Vector3(-72, terrain_height(-72, z), z), Vector3(-54, terrain_height(-54, z), z))
		fence.name = "Weathered fence z=%d" % int(z)
		props.add_child(fence)
		_register_route_footprint(fence,Vector2(0.24,9.12))
	# Keep tall street furniture out of the primary carriageway sightline and
	# place it at actual junction/market thresholds.
	for x in [-10.0, 24.0, 55.0]:
		props.add_child(_lantern_post(Vector3(x, terrain_height(x, 10.5), 10.5)))
	for position in [Vector3(-34,0,-22),Vector3(19,0,-20),Vector3(-52,0,27),Vector3(52,0,30)]:
		position.y = terrain_height(position.x,position.z)+0.34
		props.add_child(_woodpile(position))
	for position in [Vector3(-39,0,37),Vector3(35,0,37),Vector3(57,0,50),Vector3(-55,0,-42)]:
		position.y = terrain_height(position.x,position.z)+0.72
		props.add_child(_hay_bale(position))
	var shrub_positions: Array[Vector3] = [
		Vector3(-69,0,-35),Vector3(-65,0,22),Vector3(-56,0,58),Vector3(-38,0,52),
		Vector3(-27,0,43),Vector3(-18,0,-38),Vector3(11,0,-37),Vector3(28,0,45),
		Vector3(45,0,52),Vector3(63,0,19),Vector3(68,0,-26),Vector3(75,0,38),
	]
	_add_hedgerow_shrub_field(props, shrub_positions)
	for data in [[Vector3(7.2,0,24.0),-0.08],[Vector3(-9.0,0,-31.0),PI+0.12]]:
		var cart_position: Vector3 = data[0]
		cart_position.y = terrain_height(cart_position.x, cart_position.z) + 0.92
		props.add_child(_village_cart(cart_position, float(data[1])))
	for data in [[Vector3(-16,0,-7),PI*0.5],[Vector3(18,0,10),-PI*0.5],[Vector3(-7,0,15),0.0],[Vector3(37,0,12),PI]]:
		var bench_position: Vector3 = data[0]
		bench_position.y = terrain_height(bench_position.x, bench_position.z)
		props.add_child(_timber_bench(bench_position,float(data[1])))
	# The road corridor owns its instanced drainage stones. Household work areas
	# below are deliberately clustered by plot instead of evenly scattering game
	# props across empty lawns.
	for data in [[Vector3(-32,0,-12),0.0],[Vector3(46,0,18),PI],[Vector3(-53,0,39),-PI*0.5]]:
		var line_position: Vector3 = data[0]
		line_position.y = terrain_height(line_position.x,line_position.z)
		props.add_child(_village_clothesline(line_position,float(data[1])))
	for data in [[Vector3(-20,0,-8),"Crown & Hearth"],[Vector3(20,0,-7),"Forge"],[Vector3(39,0,20),"Stable"]]:
		var sign_position: Vector3 = data[0]
		sign_position.y = terrain_height(sign_position.x,sign_position.z)
		props.add_child(_hanging_trade_sign(sign_position,str(data[1])))
	for index in 11:
		var angle := float(index)*2.11
		var radius := 4.0+float(index%4)*1.3
		var goods_position := Vector3(28.0+cos(angle)*radius,0,-2.0+sin(angle)*radius)
		goods_position.y = terrain_height(goods_position.x,goods_position.z)+0.44
		props.add_child(_sack(goods_position,Vector3(0.66+float(index%3)*0.08,0.82+float(index%2)*0.1,0.58)))
	_add_street_occupation(props)
	_add_street_edge_life(props)
	_add_plot_paths_and_life(props)

func _add_street_occupation(parent: Node3D) -> void:
	# Foreground occupation is arranged as specific moments along the street, not
	# an even scatter: inn deliveries, forge repair work, market overflow, and a
	# stable grooming point make the road edge feel used throughout the day.
	var inn_delivery := Node3D.new()
	inn_delivery.name = "Crown and Hearth morning delivery"
	inn_delivery.position = Vector3(-17.4,terrain_height(-17.4,-7.2),-7.2)
	inn_delivery.rotation.y = -0.24
	parent.add_child(inn_delivery)
	inn_delivery.add_child(_merchant_crate(Vector3(-1.05,0.46,0.28)))
	inn_delivery.add_child(_barrel(Vector3(0.68,0.72,-0.20)))
	inn_delivery.add_child(_beveled_block("Delivery tally stool",Vector3(1.55,0.46,0.48),Vector3(0.72,0.88,0.72),_materials["wood"],true,0.085))
	inn_delivery.add_child(_navigation_obstacle("Inn delivery occupation avoidance",Vector3(0.18,0,0.05),Vector2(4.1,1.9),1.8))
	_register_route_footprint(inn_delivery,Vector2(2.20,1.10))

	var forge_repair := Node3D.new()
	forge_repair.name = "Forge roadside wheel repair"
	forge_repair.position = Vector3(17.8,terrain_height(17.8,-7.1),-7.1)
	forge_repair.rotation.y = 0.18
	parent.add_child(forge_repair)
	var repair_wheel := MeshInstance3D.new()
	var repair_wheel_mesh := TorusMesh.new()
	repair_wheel_mesh.inner_radius = 0.72
	repair_wheel_mesh.outer_radius = 0.88
	repair_wheel_mesh.rings = 36
	repair_wheel_mesh.ring_segments = 16
	repair_wheel_mesh.material = _materials["dark_wood"]
	repair_wheel.name = "Cart wheel awaiting iron tyre"
	repair_wheel.mesh = repair_wheel_mesh
	repair_wheel.position = Vector3(-1.18,0.91,0.16)
	repair_wheel.rotation = Vector3(PI*0.5,0.14,0.08)
	forge_repair.add_child(repair_wheel)
	forge_repair.add_child(_beveled_block("Forge roadside repair trestle",Vector3(0.85,0.82,0),Vector3(2.55,0.22,0.78),_materials["wood"],true,0.055))
	for iron_index in 5:
		var iron_bar := _beveled_block("Forged cart tyre segment",Vector3(-0.05+iron_index*0.42,1.02,0.02+sin(iron_index)*0.16),Vector3(0.055,0.055,1.08),_materials["iron"],false,0.01)
		iron_bar.rotation.y = -0.16+iron_index*0.08
		forge_repair.add_child(iron_bar)
	forge_repair.add_child(_navigation_obstacle("Forge street work avoidance",Vector3(0,0,0),Vector2(4.6,2.0),1.8))
	_register_route_footprint(forge_repair,Vector2(2.50,1.15))

	var market_overflow := Node3D.new()
	market_overflow.name = "Irregular market overflow goods"
	market_overflow.position = Vector3(20.8,terrain_height(20.8,2.9),2.9)
	market_overflow.rotation.y = -0.42
	parent.add_child(market_overflow)
	market_overflow.add_child(_merchant_crate(Vector3(-1.30,0.45,0.35)))
	market_overflow.add_child(_merchant_crate(Vector3(0.08,0.45,-0.38)))
	for sack_data in [[Vector3(1.25,0.52,0.30),Vector3(0.78,0.96,0.68)],[Vector3(1.92,0.44,-0.20),Vector3(0.66,0.78,0.62)]]:
		var sack_position: Vector3 = sack_data[0]
		var sack_size: Vector3 = sack_data[1]
		market_overflow.add_child(_sack(sack_position,sack_size))
	market_overflow.add_child(_beveled_block("Market reed sorting mat",Vector3(0.35,0.035,1.22),Vector3(3.6,0.045,1.48),_materials["wattle"],false,0.018))
	market_overflow.add_child(_navigation_obstacle("Market overflow avoidance",Vector3(0.2,0,0),Vector2(4.6,2.8),1.5))
	_register_route_footprint(market_overflow,Vector2(2.55,1.55))

	var grooming := Node3D.new()
	grooming.name = "Stable roadside grooming station"
	grooming.position = Vector3(38.6,terrain_height(38.6,17.8),17.8)
	grooming.rotation.y = 0.11
	parent.add_child(grooming)
	grooming.add_child(_beveled_block("Grooming hitching rail",Vector3(0,1.30,0),Vector3(4.8,0.20,0.20),_materials["dark_wood"],true,0.04))
	for x in [-2.05,2.05]:
		grooming.add_child(_beveled_block("Grooming rail upright",Vector3(x,0.88,0),Vector3(0.24,1.76,0.24),_materials["dark_wood"],true,0.045))
	grooming.add_child(_beveled_block("Grooming brush chest",Vector3(-1.25,0.48,1.0),Vector3(1.55,0.82,0.88),_materials["wood"],true,0.065))
	grooming.add_child(_beveled_block("Folded wool horse blanket",Vector3(0.95,0.26,0.95),Vector3(1.85,0.25,0.92),_color_material(Color("675343"),0.98),false,0.06))
	grooming.add_child(_navigation_obstacle("Stable grooming station avoidance",Vector3(0,0,0.42),Vector2(5.1,2.4),2.1))
	_register_route_footprint(grooming,Vector2(2.75,1.40))

func _add_street_edge_life(parent: Node3D) -> void:
	# Five distinct work moments occupy the safe verges, leaving the crowned road
	# and door paths clear. Their uneven spacing follows households rather than a
	# decorative grid and uses only existing original/CC0 material sources.
	var stations := [
		["Inn cordwood and chopping",Vector3(-27.5,0,13.1),0.14,"chopping",Vector2(2.6,1.8)],
		["Weaver delivery handcart",Vector3(-8.5,0,-5.4),-0.10,"delivery",Vector2(2.8,1.7)],
		["Smith charcoal exchange",Vector3(12.5,0,13.0),0.22,"charcoal",Vector2(2.5,1.6)],
		["Stable fodder staging",Vector3(38.5,0,13.2),-0.18,"fodder",Vector2(2.7,1.8)],
		["Mill flour collection",Vector3(57.0,0,-5.2),0.31,"flour",Vector2(2.5,1.6)],
	]
	for station_data in stations:
		var station_position: Vector3 = station_data[1]
		station_position.y = terrain_height(station_position.x,station_position.z)
		var station := _street_work_station(
			str(station_data[0]),station_position,float(station_data[2]),str(station_data[3])
		)
		parent.add_child(station)
		var footprint: Vector2 = station_data[4]
		_register_route_footprint(station,footprint)
		station.add_child(_navigation_obstacle(
			"%s verge occupation avoidance" % station_data[0],
			Vector3.ZERO,footprint*2.0,2.4
		))
	# Short plot-boundary runs close the visually empty yards but retain generous
	# gates at every household path.
	for fence_data in [
		[Vector3(-58,0,15.4),Vector3(-43,0,15.4)],
		[Vector3(-35,0,15.0),Vector3(-20,0,15.0)],
		[Vector3(4,0,15.3),Vector3(18,0,15.3)],
		[Vector3(27,0,15.0),Vector3(43,0,15.0)],
		[Vector3(49,0,14.7),Vector3(63,0,14.7)],
	]:
		var start: Vector3 = fence_data[0]
		var finish: Vector3 = fence_data[1]
		start.y = terrain_height(start.x,start.z)
		finish.y = terrain_height(finish.x,finish.z)
		var boundary := _fence_run(start,finish)
		boundary.name = "Irregular household verge fence"
		parent.add_child(boundary)
		_register_route_footprint(boundary,Vector2(start.distance_to(finish)*0.5+0.15,0.30))
	parent.add_child(_street_verge_tufts())

func _street_work_station(station_name: String, position: Vector3, yaw: float, kind: String) -> Node3D:
	var station := Node3D.new()
	station.name = station_name
	station.position = position
	station.rotation.y = yaw
	match kind:
		"chopping":
			var stump_path := "res://assets/environment/tree_stump_01/tree_stump_01_runtime.glb"
			if ResourceLoader.exists(stump_path):
				var stump := (load(stump_path) as PackedScene).instantiate()
				stump.name = "CC0 weathered chopping stump"
				stump.position = Vector3(-0.55,0,0.10)
				stump.scale = Vector3.ONE*0.72
				_configure_environment_lods(stump)
				station.add_child(stump)
			station.add_child(_woodpile(Vector3(1.05,0.06,0.05)))
			var axe_handle := _beveled_block("Chopping axe ash handle",Vector3(-0.28,0.88,0.08),Vector3(0.075,1.15,0.075),_materials["wood"],false,0.014)
			axe_handle.rotation.z = deg_to_rad(-24.0)
			station.add_child(axe_handle)
			var axe_head := _beveled_block("Hand-forged chopping axe head",Vector3(-0.52,1.36,0.08),Vector3(0.42,0.24,0.11),_materials["iron"],false,0.035)
			axe_head.rotation.z = deg_to_rad(-8.0)
			station.add_child(axe_head)
		"delivery":
			station.add_child(_village_cart(Vector3(0,0.92,0),0.04))
			station.add_child(_merchant_crate(Vector3(-1.65,0.45,-0.65)))
			station.add_child(_sack(Vector3(1.25,0.52,-0.82),Vector3(0.74,0.92,0.66)))
		"charcoal":
			for barrel_data in [[Vector3(-0.80,0.72,0.15),1.0],[Vector3(0.50,0.61,-0.18),0.84]]:
				var barrel := _barrel(barrel_data[0])
				barrel.scale = Vector3.ONE*float(barrel_data[1])
				station.add_child(barrel)
			station.add_child(_beveled_block("Covered charcoal hurdle",Vector3(1.55,0.52,0.10),Vector3(1.35,0.92,1.15),_materials["wattle"],false,0.11))
		"fodder":
			for bale_data in [[Vector3(-1.15,0.72,0.10),0.92],[Vector3(0.05,0.68,-0.28),0.84]]:
				var hay := _hay_bale(bale_data[0])
				hay.scale = Vector3.ONE*float(bale_data[1])
				station.add_child(hay)
			station.add_child(_beveled_block("Fodder cutting trestle",Vector3(1.30,0.72,0),Vector3(1.85,0.16,0.75),_materials["wood"],false,0.04))
		"flour":
			station.add_child(_merchant_crate(Vector3(-1.20,0.45,0.22)))
			for sack_data in [
				[Vector3(0.0,0.50,0.25),Vector3(0.76,0.96,0.68)],
				[Vector3(0.90,0.45,-0.20),Vector3(0.68,0.82,0.62)],
				[Vector3(1.55,0.40,0.34),Vector3(0.60,0.72,0.58)],
			]:
				station.add_child(_sack(sack_data[0],sack_data[1]))
	return station

func _street_verge_tufts() -> MultiMeshInstance3D:
	# Small tapered blade clusters supply grounded edge parallax without alpha
	# cards, repeated rings, individual nodes, or shadow-map cost.
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for blade_index in 5:
		var angle := float(blade_index)*2.399
		var right := Vector3(cos(angle),0,sin(angle))*0.045
		var forward := Vector3(-sin(angle),0,cos(angle))*0.035
		var base := forward*0.35
		var shoulder := Vector3(0,0.14+0.018*float(blade_index%2),0)
		var tip := forward+Vector3(0,0.28+0.025*float(blade_index%3),0)
		for vertex in [base-right,base+right,base+right*0.35+shoulder,base-right,base+right*0.35+shoulder,base-right*0.35+shoulder,base-right*0.35+shoulder,base+right*0.35+shoulder,tip]:
			surface.add_vertex(vertex)
	surface.generate_normals()
	var mesh := surface.commit()
	var material := _color_material(Color("596747"),0.97)
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0,material)
	var random := RandomNumberGenerator.new()
	random.seed = 240519
	var transforms: Array[Transform3D] = []
	var colours: Array[Color] = []
	for index in 220:
		var x := random.randf_range(-67.0,67.0)
		var north_edge := index%2 == 0
		var z := random.randf_range(11.0,15.2) if north_edge else random.randf_range(-7.0,-3.8)
		if absf(x+8.0) < 3.0 or absf(x-24.0) < 3.0:
			continue
		var scale_value := random.randf_range(0.68,1.22)
		var basis := Basis(Vector3.UP,random.randf_range(-PI,PI)).scaled(Vector3(scale_value,random.randf_range(0.78,1.18),scale_value))
		transforms.append(Transform3D(basis,Vector3(x,terrain_height(x,z)+0.025,z)))
		colours.append(Color("52613f").lerp(Color("73805c"),random.randf_range(0.0,1.0)))
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = mesh
	multimesh.instance_count = transforms.size()
	for index in transforms.size():
		multimesh.set_instance_transform(index,transforms[index])
		multimesh.set_instance_color(index,colours[index])
	var tufts := MultiMeshInstance3D.new()
	tufts.name = "Deterministic instanced tapered street-verge tufts"
	tufts.multimesh = multimesh
	tufts.visibility_range_end = 58.0
	tufts.visibility_range_end_margin = 8.0
	tufts.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return tufts


func _register_route_footprint(node: Node3D, half_extents: Vector2) -> void:
	# Small physical work props are not baked into the coarse full-region navmesh.
	# Register their real horizontal bounds with the same authored detour planner as
	# buildings, so NPCs and following horses do not rely on repeatedly colliding
	# with a barrel, crate, or occupied work station before avoidance can react.
	_route_footprints.append({
		"node":node,
		"half_extents":half_extents,
		"enterable":false,
		"depth":half_extents.y*2.0,
	})

func _plot_path_data() -> Array:
	# Each segment begins at a real authored frontage and ends at a road, yard or
	# gate. Shared data also suppresses meadow grass on the worn surface.
	return [
		[Vector3(-24,0,-11.4),Vector3(-23.4,0,0.0),1.65],
		[Vector3(24,0,-10.7),Vector3(23.5,0,0.2),1.55],
		[Vector3(-45,0,36.8),Vector3(-44.1,0,19.5),1.45],
		[Vector3(41,0,34.3),Vector3(40.2,0,17.0),1.75],
		[Vector3(15,0,38.8),Vector3(14.6,0,17.8),1.35],
		[Vector3(-44.3,0,-9),Vector3(-36.5,0,-7.0),1.20],
		[Vector3(42.8,0,-8),Vector3(34.2,0,-5.7),1.35],
		[Vector3(-7,0,-37.8),Vector3(-5.7,0,-26.0),1.30],
		[Vector3(-58.7,0,48),Vector3(-51.3,0,45.8),1.10],
		[Vector3(57.2,0,44),Vector3(49.8,0,40.8),1.60],
		[Vector3(52.8,0,-36),Vector3(45.2,0,-32.5),1.15],
		[Vector3(-46,0,-42.7),Vector3(-44.8,0,-31.4),1.25],
	]

func _add_plot_paths_and_life(parent: Node3D) -> void:
	var paths := Node3D.new()
	paths.name = "Door-to-road trampled household paths"
	parent.add_child(paths)
	_plot_path_clearances = _plot_path_data()
	paths.add_child(_trampled_plot_paths(_plot_path_clearances))
	# Work is clustered where it belongs. This creates readable household stories
	# without filling the square with evenly spaced decorative noise.
	for data in [
		["Inn delivery yard",Vector3(-33,0,-8),0.12,"inn"],
		["Forge charcoal yard",Vector3(33,0,-10),-0.16,"forge"],
		["Westmere kitchen yard",Vector3(-54,0,40),0.42,"farm"],
		["Stable tack yard",Vector3(52,0,35),-0.24,"stable"],
		["Maud herb and archive yard",Vector3(23,0,43),0.28,"herbs"],
		["Riverside drying yard",Vector3(-55,0,54),1.18,"river"],
		["Chandler wax yard",Vector3(48,0,-30),-0.72,"chandler"],
		["Weaver dye staging",Vector3(-41,0,-2),0.34,"weaver"],
	]:
		var origin: Vector3 = data[1]
		origin.y = terrain_height(origin.x,origin.z)
		parent.add_child(_household_work_cluster(str(data[0]),origin,float(data[2]),str(data[3])))

func _trampled_plot_paths(path_data: Array) -> MeshInstance3D:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var path_index := 0
	for data in path_data:
		var start: Vector3 = data[0]
		var finish: Vector3 = data[1]
		var width := float(data[2])
		var direction := (finish-start).normalized()
		var lateral := Vector3(-direction.z,0,direction.x)
		var distance := start.distance_to(finish)
		var segments := maxi(8,ceili(distance/1.25))
		for segment in segments:
			var t0 := float(segment)/segments
			var t1 := float(segment+1)/segments
			var center0 := start.lerp(finish,t0)+lateral*sin(t0*5.7+path_index*1.31)*0.16
			var center1 := start.lerp(finish,t1)+lateral*sin(t1*5.7+path_index*1.31)*0.16
			var half0 := width*(0.48+sin(t0*13.1+path_index)*0.045)
			var half1 := width*(0.48+sin(t1*13.1+path_index)*0.045)
			var left0 := center0+lateral*half0
			var right0 := center0-lateral*half0
			var left1 := center1+lateral*half1
			var right1 := center1-lateral*half1
			left0.y = terrain_height(left0.x,left0.z)+0.029
			right0.y = terrain_height(right0.x,right0.z)+0.029
			left1.y = terrain_height(left1.x,left1.z)+0.029
			right1.y = terrain_height(right1.x,right1.z)+0.029
			_add_strip_triangle(surface,left0,right0,right1,Vector2(0,t0*distance*0.22),Vector2(1,t0*distance*0.22),Vector2(1,t1*distance*0.22))
			_add_strip_triangle(surface,left0,right1,left1,Vector2(0,t0*distance*0.22),Vector2(1,t1*distance*0.22),Vector2(0,t1*distance*0.22))
		path_index += 1
	surface.generate_tangents()
	var path := MeshInstance3D.new()
	path.name = "Merged irregular compacted household paths"
	path.mesh = surface.commit()
	path.material_override = _materials["road_shoulder"]
	path.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	path.visibility_range_end = 84.0
	return path

func _household_work_cluster(cluster_name: String, position: Vector3, yaw: float, kind: String) -> Node3D:
	var cluster := Node3D.new()
	cluster.name = cluster_name
	cluster.position = position
	cluster.rotation.y = yaw
	match kind:
		"inn":
			cluster.add_child(_beveled_block("Inn chopping block",Vector3(1.55,0.48,0.4),Vector3(0.82,0.92,0.72),_materials["wood"],false,0.14))
			cluster.add_child(_beveled_block("Inn delivery hitch rail",Vector3(0,1.18,-1.35),Vector3(5.2,0.18,0.18),_materials["dark_wood"],false,0.035))
			for x in [-2.25,2.25]:
				cluster.add_child(_beveled_block("Inn hitch upright",Vector3(x,0.88,-1.35),Vector3(0.22,1.76,0.22),_materials["dark_wood"],false,0.042))
		"forge":
			cluster.add_child(_beveled_block("Forge charcoal bin",Vector3(-1.55,0.58,0),Vector3(2.25,1.16,1.65),_materials["dark_wood"],false,0.085))
			cluster.add_child(_beveled_block("Forge outdoor workbench",Vector3(1.2,1.02,0.35),Vector3(3.15,0.22,1.05),_materials["wood"],false,0.055))
			for tool_index in 5:
				var tool := _beveled_block("Forge cooling hand tool",Vector3(-0.15+tool_index*0.48,1.28,0.35),Vector3(0.045,0.045,1.05+0.12*(tool_index%2)),_materials["iron"],false,0.008)
				tool.rotation.x = deg_to_rad(8.0+tool_index*3.0)
				cluster.add_child(tool)
			cluster.add_child(_beveled_block("Forge stone quench trough",Vector3(1.6,0.48,-1.4),Vector3(2.15,0.86,1.1),_materials["stone"],false,0.15))
		"farm":
			for bed_z in [-1.45,0.25,1.95]:
				cluster.add_child(_beveled_block("Westmere raised kitchen bed",Vector3(1.35,0.16,bed_z),Vector3(3.4,0.28,1.05),_materials["mud"],false,0.10))
			var kitchen_fence := _fence_run(Vector3(-3.2,0,-2.45),Vector3(3.1,0,-2.45))
			cluster.add_child(kitchen_fence)
			_register_route_footprint(kitchen_fence,Vector2(0.18,3.25))
			cluster.add_child(_navigation_obstacle("Westmere kitchen fence avoidance",Vector3(-0.05,0,-2.45),Vector2(6.6,0.48),2.25))
		"stable":
			cluster.add_child(_beveled_block("Stable stone water trough",Vector3(0,0.52,0.45),Vector3(4.1,0.92,1.28),_materials["stone"],false,0.16))
			cluster.add_child(_beveled_block("Stable hitching rail",Vector3(0,1.30,-1.35),Vector3(6.2,0.22,0.22),_materials["dark_wood"],false,0.042))
			for x in [-2.65,0.0,2.65]:
				cluster.add_child(_beveled_block("Stable hitching upright",Vector3(x,0.98,-1.35),Vector3(0.25,1.96,0.25),_materials["dark_wood"],false,0.05))
			for straw_index in 4:
				var straw := _beveled_block("Loose stable straw bundle",Vector3(-2.0+straw_index*1.1,0.24,1.65+sin(straw_index*1.8)*0.18),Vector3(1.25,0.42,0.76),_materials["thatch"],false,0.15)
				straw.rotation.y = straw_index*0.37
				cluster.add_child(straw)
		"herbs":
			for bed_x in [-1.2,1.2]:
				cluster.add_child(_beveled_block("Maud medicinal herb bed",Vector3(bed_x,0.18,0),Vector3(1.65,0.32,4.2),_materials["mud"],false,0.11))
			var herb_fence := _fence_run(Vector3(-2.65,0,-2.6),Vector3(2.65,0,-2.6))
			cluster.add_child(herb_fence)
			_register_route_footprint(herb_fence,Vector2(0.18,2.75))
			cluster.add_child(_navigation_obstacle("Maud herb fence avoidance",Vector3(0,0,-2.6),Vector2(5.55,0.48),2.25))
		"river":
			for x in [-2.0,0.0,2.0]:
				cluster.add_child(_beveled_block("Riverside net-drying upright",Vector3(x,1.65,0),Vector3(0.18,3.3,0.18),_materials["dark_wood"],false,0.035))
			cluster.add_child(_beveled_block("Riverside net-drying rail",Vector3(0,2.75,0),Vector3(4.5,0.16,0.16),_materials["dark_wood"],false,0.03))
		"chandler":
			cluster.add_child(_beveled_block("Chandler cooling table",Vector3(0,1.02,0),Vector3(3.4,0.2,1.05),_materials["wood"],false,0.05))
			cluster.add_child(_instanced_chandler_candles())
		"weaver":
			cluster.add_child(_village_clothesline(Vector3.ZERO,0.0))
	return cluster

func _instanced_chandler_candles() -> MultiMeshInstance3D:
	var candle_mesh := CylinderMesh.new()
	candle_mesh.top_radius = 0.052
	candle_mesh.bottom_radius = 0.058
	candle_mesh.height = 0.48
	candle_mesh.radial_segments = 10
	candle_mesh.material = _materials["linen"]
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = candle_mesh
	multimesh.instance_count = 9
	for candle_index in 9:
		var scale_value := 0.82+0.09*float(candle_index%4)
		var basis := Basis.IDENTITY.scaled(Vector3(0.84+0.07*float(candle_index%3),scale_value,0.84+0.07*float(candle_index%3)))
		var position := Vector3(-1.2+float(candle_index%5)*0.55,1.28+0.12*scale_value,(-0.22 if candle_index<5 else 0.25))
		multimesh.set_instance_transform(candle_index,Transform3D(basis,position))
	var candles := MultiMeshInstance3D.new()
	candles.name = "Instanced hand-dipped Chandler candles"
	candles.multimesh = multimesh
	candles.visibility_range_end = 38.0
	candles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return candles

func _roadside_stone(position: Vector3, yaw: float, radius: float) -> MeshInstance3D:
	var stone := MeshInstance3D.new()
	stone.name = "Half-buried drainage stone"
	stone.position = position
	stone.rotation.y = yaw
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius*1.25
	mesh.radial_segments = 18
	mesh.rings = 10
	mesh.material = _materials["stone"]
	stone.mesh = mesh
	stone.scale = Vector3(1.35,0.56,0.82)
	stone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	stone.visibility_range_end = 72.0
	return stone

func _village_clothesline(position: Vector3, yaw: float) -> Node3D:
	var line := Node3D.new()
	line.name = "Household washing line"
	line.position = position
	line.rotation.y = yaw
	for x in [-2.25,2.25]:
		line.add_child(_beveled_block("Washing line post",Vector3(x,1.45,0),Vector3(0.16,2.9,0.16),_materials["dark_wood"],false,0.032))
	line.add_child(_beveled_block("Taut flax washing line",Vector3(0,2.62,0),Vector3(4.5,0.028,0.028),_materials["linen"],false,0.006))
	for index in 4:
		var cloth_material := _color_material(Color("8e826a") if index%2 == 0 else Color("6e7771"),0.98)
		cloth_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		var cloth := _draped_linen_panel(
			0.72+float(index%2)*0.16,0.86-float(index%3)*0.08,index,cloth_material
		)
		cloth.position = Vector3(-1.55+float(index)*1.03,2.18-sin(float(index))*0.05,0)
		line.add_child(cloth)
	return line

func _draped_linen_panel(width: float, height: float, variant: int, material: Material) -> MeshInstance3D:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var columns := 8
	var rows := 5
	for row in rows:
		for column in columns:
			var corners := [[column,row],[column+1,row],[column+1,row+1],[column,row+1]]
			var positions: Array[Vector3] = []
			var uvs: Array[Vector2] = []
			for corner in corners:
				var uv := Vector2(float(corner[0])/columns,float(corner[1])/rows)
				var local_x := (uv.x-0.5)*width
				var local_y := -uv.y*height-sin(uv.x*PI)*0.055*uv.y
				var local_z := sin(uv.x*TAU+float(variant)*0.83)*0.028*uv.y+sin(uv.y*PI)*0.018
				positions.append(Vector3(local_x,local_y,local_z))
				uvs.append(uv)
			for triangle in [[0,1,2],[0,2,3]]:
				for vertex_index in triangle:
					surface.set_uv(uvs[vertex_index])
					surface.add_vertex(positions[vertex_index])
	surface.generate_normals()
	surface.generate_tangents()
	var cloth := MeshInstance3D.new()
	cloth.name = "Draped weathered linen on washing line"
	cloth.mesh = surface.commit()
	cloth.material_override = material
	return cloth

func _hanging_trade_sign(position: Vector3, label: String) -> Node3D:
	var sign := Node3D.new()
	sign.name = "%s hanging trade sign" % label
	sign.position = position
	sign.add_child(_beveled_block("Carved sign post",Vector3(0,1.8,0),Vector3(0.18,3.6,0.18),_materials["dark_wood"],false,0.036))
	sign.add_child(_beveled_block("Wrought sign bracket",Vector3(0.7,3.18,0),Vector3(1.55,0.10,0.10),_materials["iron"],false,0.018))
	var board := _beveled_block("Painted oak trade board",Vector3(1.1,2.66,0),Vector3(1.42,0.82,0.12),_materials["wood"],false,0.055)
	board.rotation.z = deg_to_rad(-2.5)
	sign.add_child(board)
	return sign

func _barrel(position: Vector3) -> StaticBody3D:
	var barrel := StaticBody3D.new()
	barrel.name = "Oak barrel"
	barrel.position = position
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = _lathed_profile_mesh([
		Vector2(0.0,-0.675),Vector2(0.46,-0.675),Vector2(0.51,-0.54),
		Vector2(0.56,-0.12),Vector2(0.56,0.12),Vector2(0.51,0.54),
		Vector2(0.46,0.675),Vector2(0.0,0.675),
	],40)
	mesh_instance.material_override = _materials["wood"]
	barrel.add_child(mesh_instance)
	for hoop_y in [-0.48,0.0,0.48]:
		var hoop := MeshInstance3D.new()
		hoop.name = "Forged barrel hoop"
		var hoop_mesh := TorusMesh.new()
		hoop_mesh.inner_radius = 0.505 if hoop_y == 0.0 else 0.47
		hoop_mesh.outer_radius = hoop_mesh.inner_radius+0.038
		hoop_mesh.rings = 36
		hoop_mesh.ring_segments = 10
		hoop_mesh.material = _materials["iron"]
		hoop.mesh = hoop_mesh
		hoop.position.y = hoop_y
		barrel.add_child(hoop)
	var collision := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 0.52
	shape.height = 1.35
	collision.shape = shape
	barrel.add_child(collision)
	return barrel

func _merchant_crate(position: Vector3) -> StaticBody3D:
	var crate := StaticBody3D.new()
	crate.name = "Rope-bound merchant crate"
	crate.position = position
	for x in [-0.48,-0.16,0.16,0.48]:
		crate.add_child(_beveled_block("Crate face plank",Vector3(x,0,0),Vector3(0.29,0.82,1.02),_materials["wood"],false,0.032))
	for z in [-0.47,0.47]:
		crate.add_child(_beveled_block("Crate oak cleat",Vector3(0,0,z),Vector3(1.24,0.16,0.12),_materials["dark_wood"],false,0.025))
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.25,0.9,1.1)
	collision.shape = shape
	crate.add_child(collision)
	return crate

func _village_cart(position: Vector3, yaw: float) -> Node3D:
	var cart := Node3D.new()
	cart.name = "Weathered village handcart"
	cart.position = position
	cart.rotation.y = yaw
	for plank_x in [-0.9,-0.45,0.0,0.45,0.9]:
		cart.add_child(_beveled_block("Hand-built cart bed plank",Vector3(plank_x,0.18,0),Vector3(0.42,0.24,3.5),_materials["wood"],false,0.045))
	for x in [-1.22,1.22]:
		cart.add_child(_beveled_block("Cart side rail",Vector3(x,0.82,0),Vector3(0.16,1.05,3.45),_materials["dark_wood"],false,0.035))
		for z in [-1.45,-0.48,0.48,1.45]:
			cart.add_child(_beveled_block("Cart side stave",Vector3(x,0.7,z),Vector3(0.20,1.25,0.18),_materials["dark_wood"],false,0.035))
		var wheel := MeshInstance3D.new()
		wheel.name = "Iron-bound spoked wheel"
		var wheel_mesh := TorusMesh.new()
		wheel_mesh.inner_radius = 0.72
		wheel_mesh.outer_radius = 0.91
		wheel_mesh.rings = 36
		wheel_mesh.ring_segments = 18
		wheel_mesh.material = _materials["dark_wood"]
		wheel.mesh = wheel_mesh
		wheel.position = Vector3(x,0,-0.15)
		wheel.rotation.z = PI*0.5
		cart.add_child(wheel)
		for spoke_index in 8:
			var spoke := _beveled_block("Oak wheel spoke",Vector3(x,0,-0.15),Vector3(0.08,1.48,0.08),_materials["wood"],false,0.016)
			spoke.rotation.x = spoke_index*PI/4.0
			cart.add_child(spoke)
	for x in [-0.72,0.72]:
		cart.add_child(_beveled_block("Cart shaft",Vector3(x,-0.02,3.45),Vector3(0.15,0.15,4.25),_materials["dark_wood"],false,0.03))
	for sack_position in [Vector3(-0.55,0.75,-0.65),Vector3(0.45,0.72,-0.2),Vector3(0.0,0.72,0.72)]:
		cart.add_child(_sack(sack_position,Vector3(0.82,1.05,0.72)))
	return cart

func _timber_bench(position: Vector3, yaw: float) -> Node3D:
	var bench := Node3D.new()
	bench.name = "Joined-oak street bench"
	bench.position = position
	bench.rotation.y = yaw
	for z in [-0.17,0.17]:
		bench.add_child(_beveled_block("Bench seat plank",Vector3(0,0.86,z),Vector3(2.7,0.16,0.29),_materials["wood"],false,0.035))
	for x in [-1.02,1.02]:
		for z in [-0.22,0.22]:
			bench.add_child(_beveled_block("Bench leg",Vector3(x,0.42,z),Vector3(0.19,0.84,0.19),_materials["dark_wood"],false,0.032))
		bench.add_child(_beveled_block("Bench trestle foot",Vector3(x,0.12,0),Vector3(0.34,0.17,0.82),_materials["dark_wood"],false,0.035))
	return bench

func _woodpile(position: Vector3) -> Node3D:
	var pile := Node3D.new()
	pile.name = "Split winter firewood"
	pile.position = position
	for index in 18:
		var log := MeshInstance3D.new()
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.12+0.018*(index%3)
		mesh.bottom_radius = mesh.top_radius*1.05
		mesh.height = 1.15+0.12*(index%4)
		mesh.radial_segments = 18
		mesh.material = _materials["wood"]
		log.mesh = mesh
		log.rotation.z = PI*0.5
		log.rotation.y = sin(index*1.71)*0.09
		log.position = Vector3((index%3)*0.28-0.28,0.15+float(index/3)*0.24,(index%2)*0.12)
		pile.add_child(log)
	return pile

func _hay_bale(position: Vector3) -> Node3D:
	var bale := Node3D.new()
	bale.name = "Bound hay bale"
	bale.position = position
	var mesh_instance := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.72
	mesh.bottom_radius = 0.76
	mesh.height = 1.35
	mesh.radial_segments = 32
	mesh.rings = 5
	mesh.material = _color_material(Color("9a8247"),0.96)
	mesh_instance.mesh = mesh
	mesh_instance.rotation.z = PI*0.5
	bale.add_child(mesh_instance)
	return bale

func _fence_run(from: Vector3, to: Vector3) -> Node3D:
	var fence := Node3D.new()
	fence.name = "Weathered fence"
	var direction := to - from
	var length := direction.length()
	var midpoint := (from + to) * 0.5
	fence.position = midpoint
	fence.rotation.y = atan2(direction.x, direction.z)
	for z in [-length * 0.5, 0.0, length * 0.5]:
		fence.add_child(_beveled_block("Fence post", Vector3(0, 1.05, z), Vector3(0.24, 2.1, 0.24), _materials["dark_wood"], true, 0.045))
	for y in [0.75, 1.45]:
		fence.add_child(_beveled_block("Fence rail", Vector3(0, y, 0), Vector3(0.18, 0.18, length), _materials["wood"], true, 0.035))
	return fence

func _lantern_post(position: Vector3) -> Node3D:
	var post := Node3D.new()
	post.name = "Human-scale hooded street lantern"
	post.position = position
	post.add_child(_beveled_block("Adzed lantern standard",Vector3(0,1.55,0),Vector3(0.15,3.1,0.15),_materials["dark_wood"],true,0.025))
	post.add_child(_beveled_block("Curved lantern bracket",Vector3(0.30,2.94,0),Vector3(0.72,0.075,0.075),_materials["iron"],false,0.016))
	post.add_child(_beveled_block("Lantern cap",Vector3(0.58,2.79,0),Vector3(0.34,0.10,0.34),_materials["iron"],false,0.035))
	for side in [-1.0,1.0]:
		post.add_child(_beveled_block("Lantern forged stile",Vector3(0.58+side*0.13,2.58,0),Vector3(0.025,0.42,0.025),_materials["iron"],false,0.006))
		post.add_child(_beveled_block("Lantern forged return",Vector3(0.58,2.58,side*0.13),Vector3(0.025,0.42,0.025),_materials["iron"],false,0.006))
	post.add_child(_beveled_block("Lantern warm glass",Vector3(0.58,2.58,0),Vector3(0.22,0.32,0.22),_materials["glass"],false,0.025))
	var light := OmniLight3D.new()
	light.position = Vector3(0.58,2.58,0)
	light.light_color = Color("ffad62")
	light.light_energy = 1.15
	light.omni_range = 5.2
	post.add_child(light)
	return post

func _hedgerow_leaf_material() -> StandardMaterial3D:
	# Reuse the already licensed and manifested CC0 broadleaf maps, but author a
	# new cluster mesh and restrained hedge palette for Kingsmead. Alpha scissor
	# gives stable TAA edges without sorting a cloud of transparent spheres.
	var material := StandardMaterial3D.new()
	var leaf_root := "res://assets/environment/tree_small_02/"
	var albedo_path := leaf_root + "tree_small_02_runtime_tree_small_02_leaves_diff_1k.png"
	var normal_path := leaf_root + "tree_small_02_runtime_tree_small_02_leaves_nor_gl_1k.jpg"
	if ResourceLoader.exists(albedo_path):
		material.albedo_texture = load(albedo_path)
	if ResourceLoader.exists(normal_path):
		material.normal_enabled = true
		material.normal_texture = load(normal_path)
		material.normal_scale = 0.72
	material.albedo_color = Color("889378")
	material.roughness = 0.91
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.44
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	material.vertex_color_use_as_albedo = true
	return material

func _add_hedgerow_shrub_field(
	parent: Node3D,
	positions: Array[Vector3],
	field_name := "Instanced asymmetric Kingsmead hedgerows",
	random_seed := 574903,
	visibility_end := 72.0
) -> void:
	var shrubs := Node3D.new()
	shrubs.name = field_name
	parent.add_child(shrubs)
	var random := RandomNumberGenerator.new()
	random.seed = random_seed
	var branch_transforms: Array[Transform3D] = []
	var leaf_transforms: Array[Transform3D] = []
	var leaf_colors: Array[Color] = []
	for shrub_index in positions.size():
		var base: Vector3 = positions[shrub_index]
		base.y = terrain_height(base.x,base.z)+0.03
		var main_height := random.randf_range(1.15,1.78)
		var crown_offset := Vector3(random.randf_range(-0.18,0.18),0,random.randf_range(-0.16,0.16))
		var trunk_top := base+crown_offset+Vector3(0,main_height,0)
		branch_transforms.append(_branch_transform_between(base+Vector3(0,0.04,0),trunk_top,0.105))
		# Unequal secondary stems carry the silhouette. Their starts, reach, and
		# height are deliberately non-radial so no shrub reads as five repeated lobes.
		for branch_index in 9:
			var angle := random.randf_range(0.0,TAU)+float(shrub_index)*0.29
			var start_height := random.randf_range(0.24,0.76)*main_height
			var reach := random.randf_range(0.62,1.22)
			var start := base+crown_offset*0.35+Vector3(0,start_height,0)
			var finish := start+Vector3(cos(angle)*reach,random.randf_range(0.30,0.82),sin(angle)*reach)
			branch_transforms.append(_branch_transform_between(start,finish,random.randf_range(0.045,0.074)))
		# Leaf clusters sit at branch tips and inside the crown. One shared detailed
		# mesh and one shared far mesh make all twelve shrubs three draw submissions.
		for cluster_index in 16:
			var angle := random.randf_range(0.0,TAU)
			var radius := pow(random.randf(),0.62)*random.randf_range(0.45,1.18)
			var height := random.randf_range(0.42,1.0)*main_height
			var cluster_position := base+crown_offset+Vector3(cos(angle)*radius,height,sin(angle)*radius)
			var scale_value := random.randf_range(0.72,1.16)
			var basis := Basis(Vector3.UP,random.randf_range(0.0,TAU))
			basis = basis.rotated(Vector3.RIGHT,random.randf_range(-0.24,0.24))
			basis = basis.scaled(Vector3(scale_value*random.randf_range(0.82,1.17),scale_value*random.randf_range(0.86,1.13),scale_value))
			leaf_transforms.append(Transform3D(basis,cluster_position))
			var tone := random.randf_range(0.76,0.94)
			leaf_colors.append(Color(tone*0.84,tone*0.91,tone*0.72,1.0))

	var branch_mesh := CylinderMesh.new()
	branch_mesh.top_radius = 0.58
	branch_mesh.bottom_radius = 1.0
	branch_mesh.height = 1.0
	branch_mesh.radial_segments = 9
	branch_mesh.rings = 2
	branch_mesh.material = _materials["shrub_branch"]
	var branch_multimesh := MultiMesh.new()
	branch_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	branch_multimesh.mesh = branch_mesh
	branch_multimesh.instance_count = branch_transforms.size()
	for index in branch_transforms.size():
		branch_multimesh.set_instance_transform(index,branch_transforms[index])
	var branch_instance := MultiMeshInstance3D.new()
	branch_instance.name = "Hedgerow tapered woody branches"
	branch_instance.multimesh = branch_multimesh
	branch_instance.visibility_range_end = visibility_end
	branch_instance.visibility_range_end_margin = 7.0
	branch_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	shrubs.add_child(branch_instance)

	var near_multimesh := MultiMesh.new()
	near_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	near_multimesh.use_colors = true
	near_multimesh.mesh = _hedgerow_leaf_cluster_mesh(5)
	near_multimesh.instance_count = leaf_transforms.size()
	var far_multimesh := MultiMesh.new()
	far_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	far_multimesh.use_colors = true
	far_multimesh.mesh = _hedgerow_leaf_cluster_mesh(2)
	far_multimesh.instance_count = leaf_transforms.size()
	for index in leaf_transforms.size():
		near_multimesh.set_instance_transform(index,leaf_transforms[index])
		near_multimesh.set_instance_color(index,leaf_colors[index])
		far_multimesh.set_instance_transform(index,leaf_transforms[index])
		far_multimesh.set_instance_color(index,leaf_colors[index])
	var near_instance := MultiMeshInstance3D.new()
	near_instance.name = "Hedgerow leaf clusters LOD0"
	near_instance.multimesh = near_multimesh
	near_instance.visibility_range_end = visibility_end if visibility_end > 100.0 else 40.0
	near_instance.visibility_range_end_margin = 5.0
	near_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shrubs.add_child(near_instance)
	var far_instance := MultiMeshInstance3D.new()
	far_instance.name = "Hedgerow leaf clusters LOD1"
	far_instance.multimesh = far_multimesh
	far_instance.visibility_range_begin = visibility_end + 1.0 if visibility_end > 100.0 else 36.0
	far_instance.visibility_range_end = visibility_end + 2.0 if visibility_end > 100.0 else 74.0
	far_instance.visibility_range_begin_margin = 4.0
	far_instance.visibility_range_end_margin = 7.0
	far_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shrubs.add_child(far_instance)

func _branch_transform_between(start: Vector3, finish: Vector3, radius: float) -> Transform3D:
	var direction := finish-start
	var length := maxf(direction.length(),0.01)
	var up := direction/length
	var side := up.cross(Vector3.FORWARD)
	if side.length_squared() < 0.001:
		side = up.cross(Vector3.RIGHT)
	side = side.normalized()
	var forward := side.cross(up).normalized()
	var basis := Basis(side,up,forward).scaled(Vector3(radius,length,radius))
	return Transform3D(basis,(start+finish)*0.5)

func _hedgerow_leaf_cluster_mesh(card_count: int) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for card_index in card_count:
		var yaw := float(card_index)*2.399+0.34
		var tilt := -0.16+float(card_index%3)*0.15
		var orientation := Basis(Vector3.UP,yaw).rotated(Vector3.RIGHT,tilt)
		var center := Vector3(cos(yaw)*0.10,float(card_index%2)*0.07,sin(yaw)*0.10)
		var right := orientation*Vector3.RIGHT*(0.34+float(card_index%2)*0.055)
		var up := orientation*Vector3.UP*(0.43-float(card_index%3)*0.025)
		var normal := (orientation*Vector3.BACK).normalized()
		var vertices := [center-right-up,center+right-up,center+right+up,center-right+up]
		var uvs := [Vector2(0,1),Vector2(1,1),Vector2(1,0),Vector2(0,0)]
		for triangle_index in [[0,1,2],[0,2,3]]:
			for vertex_index in triangle_index:
				surface.set_normal(normal)
				surface.set_uv(uvs[vertex_index])
				surface.set_color(Color.WHITE)
				surface.add_vertex(vertices[vertex_index])
	surface.generate_tangents()
	var mesh := surface.commit()
	mesh.surface_set_material(0,_materials["hedgerow_leaf"])
	return mesh

func _build_market(position: Vector3) -> void:
	var market := Node3D.new()
	market.name = "Kingsmead Market"
	market.position = position
	add_child(market)
	for x in [-6.5, 6.5]:
		var stall := Node3D.new()
		stall.name = "West market stall" if x < 0.0 else "East market stall"
		stall.position = Vector3(x, 0, 0)
		market.add_child(stall)
		for counter_plank in [-0.72,-0.24,0.24,0.72]:
			stall.add_child(_beveled_block("Market counter plank", Vector3(0, 1.25, counter_plank), Vector3(5.2, 0.25, 0.43), _materials["wood"], counter_plank == -0.72, 0.055))
		for px in [-2.2, 2.2]:
			stall.add_child(_beveled_block("Market post", Vector3(px, 2.0, 0), Vector3(0.20, 4.0, 0.20), _materials["dark_wood"], false, 0.04))
		stall.add_child(_market_canvas(Color("7a3f2c") if x < 0.0 else Color("40556a")))
		_register_route_footprint(stall,Vector2(2.85,1.15))

func _market_canvas(color: Color) -> MeshInstance3D:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var strips := 8
	for strip in strips:
		var x0 := lerpf(-2.9,2.9,float(strip)/strips)
		var x1 := lerpf(-2.9,2.9,float(strip+1)/strips)
		for side in 2:
			var z0 := -1.58 if side == 0 else 0.0
			var z1 := 0.0 if side == 0 else 1.58
			var ridge0 := 4.24-absf(x0)*0.018
			var ridge1 := 4.24-absf(x1)*0.018
			var edge0 := 3.82-absf(x0)*0.012
			var edge1 := 3.82-absf(x1)*0.012
			var a := Vector3(x0,edge0,z0)
			var b := Vector3(x1,edge1,z0)
			var c := Vector3(x1,ridge1,z1)
			var d := Vector3(x0,ridge0,z1)
			if side == 1:
				a = Vector3(x0,ridge0,z0); b = Vector3(x1,ridge1,z0)
				c = Vector3(x1,edge1,z1); d = Vector3(x0,edge0,z1)
			_emit_chamfer_quad(surface,a,b,c,d,Vector3.UP)
	var canvas := MeshInstance3D.new()
	canvas.name = "Slightly sagged dyed market canvas"
	canvas.mesh = surface.commit()
	var material := _color_material(color,0.94)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	canvas.material_override = material
	return canvas

func _rubble_wall(position: Vector3, size: Vector3) -> Node3D:
	var wall := Node3D.new()
	wall.name = "Dry-laid broken ruin wall"
	wall.position = position
	var courses := maxi(2,int(size.y/0.68))
	var stones_per_course := maxi(2,int(size.z/1.15)) if size.z > size.x else maxi(2,int(size.x/1.15))
	var along_z := size.z > size.x
	for course in courses:
		var top_loss := clampi(course-(courses-3),0,3)
		for stone_index in maxi(1,stones_per_course-top_loss):
			var phase := float(stone_index)+0.5+float(course%2)*0.46
			var long_position := -((stones_per_course-top_loss)*1.08)*0.5+phase*1.08
			var local := Vector3(0, -size.y*0.5+0.36+course*0.67, long_position) if along_z else Vector3(long_position,-size.y*0.5+0.36+course*0.67,0)
			local += Vector3(sin(phase*2.7)*0.05,cos(phase*1.6)*0.025,sin(phase*1.9)*0.04)
			var stone_size := Vector3(size.x*0.9,0.62,0.98) if along_z else Vector3(0.98,0.62,size.z*0.9)
			wall.add_child(_beveled_block("Irregular ruin stone",local,stone_size,_materials["stone"],true,0.14))
	return wall

func _furrow_row(position: Vector3, length: float, row_index: int) -> MeshInstance3D:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segments := 30
	for segment in segments:
		var z0 := -length*0.5+length*segment/segments
		var z1 := -length*0.5+length*(segment+1)/segments
		var wobble0 := sin(float(segment)*0.71+row_index)*0.08
		var wobble1 := sin(float(segment+1)*0.71+row_index)*0.08
		var a := Vector3(-0.72,0,wobble0+z0)
		var b := Vector3(0,0.32,wobble0+z0)
		var c := Vector3(0,0.32,wobble1+z1)
		var d := Vector3(-0.72,0,wobble1+z1)
		_emit_chamfer_quad(surface,a,b,c,d,Vector3(-0.18,0.98,0).normalized())
		a = Vector3(0,0.32,wobble0+z0); b = Vector3(0.72,0,wobble0+z0)
		c = Vector3(0.72,0,wobble1+z1); d = Vector3(0,0.32,wobble1+z1)
		_emit_chamfer_quad(surface,a,b,c,d,Vector3(0.18,0.98,0).normalized())
	var row := MeshInstance3D.new()
	row.name = "Hand-cut planted earth furrow"
	row.position = position
	row.mesh = surface.commit()
	row.material_override = _materials["mud"]
	return row

func _build_well(position: Vector3) -> void:
	var well := StaticBody3D.new()
	well.name = "Village Well"
	well.position = position
	add_child(well)
	var mesh := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 1.55
	cylinder.bottom_radius = 1.7
	cylinder.height = 1.25
	cylinder.radial_segments = 48
	mesh.mesh = cylinder
	mesh.material_override = _materials["stone"]
	well.add_child(mesh)
	var collision := CollisionShape3D.new()
	var shape := CylinderShape3D.new()
	shape.radius = 1.7
	shape.height = 1.25
	collision.shape = shape
	well.add_child(collision)
	_register_route_footprint(well,Vector2(1.72,1.72))

func _build_landmarks() -> void:
	_build_ruins(Vector3(132, terrain_height(132, -86), -86))
	_build_bandit_camp(Vector3(92, terrain_height(92, -138), -138))
	_build_farm_fields(Vector3(-48, terrain_height(-48, 94), 94))

func _build_ruins(position: Vector3) -> void:
	var ruins := Node3D.new()
	ruins.name = "Old Alderwatch Ruins"
	ruins.position = position
	add_child(ruins)
	if ResourceLoader.exists(ALDERWATCH_RUINS_PATH):
		var scene := load(ALDERWATCH_RUINS_PATH) as PackedScene
		var model := scene.instantiate()
		model.name = "Authored collapsed Alderwatch masonry"
		model.set_meta("source_asset",ALDERWATCH_RUINS_PATH)
		ruins.add_child(model)
		_configure_authored_lods(model,1.0)
	else:
		push_error("Missing authored Alderwatch ruins asset: %s" % ALDERWATCH_RUINS_PATH)
	for data in [
		[Vector3(-6,2,0), Vector3(1.6,4,11)], [Vector3(6,2,-2), Vector3(1.6,4,8)],
		[Vector3(0,1.5,-5), Vector3(11,3,1.5)], [Vector3(-1,4.8,-5), Vector3(3,3,1.5)],
	]:
		var ruin_wall := _collision_box("Alderwatch authored wall collision",data[0],data[1])
		ruins.add_child(ruin_wall)
		var ruin_size: Vector3 = data[1]
		_register_route_footprint(ruin_wall,Vector2(ruin_size.x*0.5,ruin_size.z*0.5))

func _build_bandit_camp(position: Vector3) -> void:
	var camp := Node3D.new()
	camp.name = "Alderwood Bandit Camp"
	camp.position = position
	add_child(camp)
	if ResourceLoader.exists(BANDIT_CAMP_PATH):
		var scene := load(BANDIT_CAMP_PATH) as PackedScene
		var model := scene.instantiate()
		model.name = "Authored lived-in bandit camp"
		model.set_meta("source_asset",BANDIT_CAMP_PATH)
		camp.add_child(model)
		_configure_authored_lods(model,0.82)
	else:
		push_error("Missing authored bandit camp asset: %s" % BANDIT_CAMP_PATH)
	for tent_data in [[Vector3(-5,1.25,-3),-0.16],[Vector3(4,1.25,2),2.82]]:
		# A tent is a shelter, not a solid cuboid. The former full-volume box made
		# the ledger at the west tent's centre visible but physically unreachable.
		# Match the cloth footprint with two side panels and a closed rear panel;
		# the open front remains a real walkable entrance.
		var tent_collision_root := Node3D.new()
		tent_collision_root.name = "Authored open tent collision shell"
		tent_collision_root.position = tent_data[0]
		tent_collision_root.rotation.y = float(tent_data[1])
		camp.add_child(tent_collision_root)
		for side in [-1.0,1.0]:
			var side_panel := _collision_box("Tent canvas side collision",Vector3(side*1.66,0.0,0.0),Vector3(0.18,2.5,5.1))
			tent_collision_root.add_child(side_panel)
			_register_route_footprint(side_panel,Vector2(0.09,2.55))
			tent_collision_root.add_child(_navigation_obstacle("Tent canvas side avoidance",Vector3(side*1.66,0.0,0.0),Vector2(0.22,5.1),2.5))
		var rear_panel := _collision_box("Tent closed rear collision",Vector3(0.0,0.0,-2.50),Vector3(3.5,2.5,0.18))
		tent_collision_root.add_child(rear_panel)
		_register_route_footprint(rear_panel,Vector2(1.75,0.09))
		tent_collision_root.add_child(_navigation_obstacle("Tent rear avoidance",Vector3(0.0,0.0,-2.50),Vector2(3.5,0.22),2.5))
	_add_hearth_fire(camp,Vector3(0,0.22,0))
	var fire := OmniLight3D.new()
	fire.position = Vector3(0, 1.2, 0)
	fire.light_color = Color("ff9b58")
	fire.light_energy = 2.15
	fire.omni_range = 9.0
	fire.shadow_enabled = true
	camp.add_child(fire)

func _camp_tent(position: Vector3, yaw: float) -> Node3D:
	var tent := Node3D.new()
	tent.name = "Weather-stained canvas wedge tent"
	tent.position = position
	tent.rotation.y = yaw
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half_width := 1.75
	var half_depth := 2.55
	var ridge_y := 2.55
	var eave_y := 0.18
	# Subdivide each roof leaf and bow the cloth very slightly between ridge and
	# eave, replacing the two orange-lit rectangular slabs from the old camp.
	for side in [-1.0,1.0]:
		for z_index in 6:
			var z0 := lerpf(-half_depth,half_depth,float(z_index)/6.0)
			var z1 := lerpf(-half_depth,half_depth,float(z_index+1)/6.0)
			var sag0 := sin(PI*float(z_index)/6.0)*0.06
			var sag1 := sin(PI*float(z_index+1)/6.0)*0.06
			var ridge0 := Vector3(0,ridge_y-sag0,z0)
			var ridge1 := Vector3(0,ridge_y-sag1,z1)
			var edge0 := Vector3(side*half_width,eave_y,z0)
			var edge1 := Vector3(side*half_width,eave_y,z1)
			var normal := Vector3(side,0.72,0).normalized()
			for data in [[ridge0,Vector2(0,float(z_index)/6.0)],[edge0,Vector2(1,float(z_index)/6.0)],[edge1,Vector2(1,float(z_index+1)/6.0)],[ridge0,Vector2(0,float(z_index)/6.0)],[edge1,Vector2(1,float(z_index+1)/6.0)],[ridge1,Vector2(0,float(z_index+1)/6.0)]]:
				surface.set_normal(normal)
				surface.set_uv(data[1])
				surface.add_vertex(data[0])
	var cloth_mesh := surface.commit()
	var cloth_material := _color_material(Color("4e4639"),0.96)
	cloth_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	cloth_mesh.surface_set_material(0,cloth_material)
	var cloth := MeshInstance3D.new()
	cloth.name = "Sagged waxed-linen tent fly"
	cloth.mesh = cloth_mesh
	tent.add_child(cloth)
	for z in [-half_depth,half_depth]:
		tent.add_child(_beveled_block("Tent ridge pole",Vector3(0,ridge_y*0.5,z),Vector3(0.12,ridge_y+0.25,0.12),_materials["dark_wood"],false,0.022))
	tent.add_child(_beveled_block("Tent ridge spar",Vector3(0,ridge_y,0),Vector3(0.12,0.12,half_depth*2.16),_materials["dark_wood"],false,0.022))
	return tent

func _build_farm_fields(position: Vector3) -> void:
	var fields := Node3D.new()
	fields.name = "Westmere Fields"
	fields.position = position
	add_child(fields)
	for row in range(-5, 6):
		fields.add_child(_furrow_row(Vector3(row*3.0,0.2,0),45.0,row))

func _spawn_gatherables() -> void:
	var points := [Vector3(-62, 0, 41), Vector3(-56, 0, 48), Vector3(-44, 0, 57), Vector3(-120, 0, 72), Vector3(118, 0, -48), Vector3(142, 0, -76)]
	for index in points.size():
		var plant := GatherableScript.new()
		plant.name = "Feverroot %02d" % index
		plant.position = points[index]
		plant.position.y = terrain_height(plant.position.x, plant.position.z)
		add_child(plant)

func _scatter_environment_assets() -> void:
	var tree_library := _load_forest_tree_library()
	if tree_library.size() < FOREST_TREE_SPECS.size():
		push_error("Alderwood tree library incomplete: loaded %d of %d authored variants" % [tree_library.size(),FOREST_TREE_SPECS.size()])
	var random := RandomNumberGenerator.new()
	random.seed = 42021
	for index in range(60):
		var angle := random.randf_range(0.0,TAU)
		var radius := random.randf_range(68.0,285.0)
		var position := Vector3(cos(angle)*radius,0,sin(angle)*radius)
		if absf(position.x+86.0)<21.0 or (absf(position.x)<11.0 and absf(position.z)<245.0):
			continue
		position.y = terrain_height(position.x,position.z)
		var spec := _choose_forest_tree_spec(tree_library,random)
		var tree := _instantiate_forest_tree(spec,random,"Alderwood Tree %02d" % index)
		tree.position = position
		add_child(tree)
	for position in [Vector3(-78,0,-58),Vector3(-64,0,67),Vector3(-40,0,70),Vector3(-37,0,57),Vector3(39,0,58),Vector3(-32,0,16),Vector3(34,0,12),Vector3(42,0,72),Vector3(74,0,52),Vector3(77,0,-56),Vector3(51,0,-69),Vector3(-32,0,-72)]:
		position.y = terrain_height(position.x,position.z)
		var spec := _choose_forest_tree_spec(tree_library,random)
		var village_tree := _instantiate_forest_tree(spec,random,"Kingsmead shade tree")
		village_tree.position = position
		_disable_card_shadows(village_tree)
		add_child(village_tree)
	_add_forest_clusters(tree_library,random)
	for asset_id in ["dead_tree_trunk", "tree_stump_01", "rock_moss_set_01"]:
		var path := "res://assets/environment/%s/%s_runtime.glb" % [asset_id, asset_id]
		if not ResourceLoader.exists(path):
			continue
		var scene: PackedScene = load(path)
		for index in range(10):
			var object := scene.instantiate()
			var x := -168.0 + index * 37.0 + (17.0 if asset_id == "rock_moss_set_01" else 0.0)
			var z := -126.0 + fmod(float(index * 67), 238.0)
			object.position = Vector3(x, terrain_height(x, z), z)
			object.rotation.y = index * 1.7
			# These imported props contain authored LOD0/1/2 branches. A blanket
			# visibility end made every branch render together, tripling geometry and
			# contributing to Forward+ fence stalls. Preserve the mutually exclusive
			# distance bands used by trees instead.
			_configure_environment_lods(object)
			add_child(object)
	_build_forest_understory_cover()

func _load_forest_tree_library() -> Array[Dictionary]:
	var library: Array[Dictionary] = []
	for source_spec in FOREST_TREE_SPECS:
		var spec: Dictionary = source_spec.duplicate(true)
		var path := str(spec.get("path",""))
		if not ResourceLoader.exists(path):
			continue
		spec["scene"] = load(path) as PackedScene
		library.append(spec)
	return library

func _choose_forest_tree_spec(library: Array[Dictionary], random: RandomNumberGenerator) -> Dictionary:
	if library.is_empty():
		return {}
	var total := 0.0
	for spec in library:
		total += float(spec.get("weight",1.0))
	var choice := random.randf()*maxf(0.001,total)
	for spec in library:
		choice -= float(spec.get("weight",1.0))
		if choice <= 0.0:
			return spec
	return library[-1]

func _instantiate_forest_tree(spec: Dictionary, random: RandomNumberGenerator, node_name: String) -> Node3D:
	var scene := spec.get("scene") as PackedScene
	var tree := scene.instantiate()
	tree.name = node_name
	tree.set_meta("forest_variant",str(spec.get("id","unknown")))
	tree.set_meta("source_asset",str(spec.get("path","")))
	tree.rotation.y = random.randf_range(0.0,TAU)
	var scale_value := random.randf_range(float(spec.get("minimum",0.8)),float(spec.get("maximum",1.2)))
	tree.scale = Vector3(scale_value*random.randf_range(0.90,1.10),scale_value*random.randf_range(0.94,1.14),scale_value*random.randf_range(0.90,1.10))
	_configure_environment_lods(tree)
	_configure_tree_materials(tree)
	_apply_shared_tree_pbr(tree,spec)
	return tree

func _build_forest_understory_cover() -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 73019
	var cluster_centers := [Vector3(-145,0,-102),Vector3(137,0,-108),Vector3(122,0,126),Vector3(-138,0,136)]
	for cluster_index in cluster_centers.size():
		var center: Vector3 = cluster_centers[cluster_index]
		# Explicit production marker: QA can prove the rejected opaque ribbons did
		# not silently return while leaf litter, roots and the scanned forest floor
		# continue to supply realistic close-ground detail.
		var withheld := Node3D.new()
		withheld.name = "Rejected opaque understory withheld from production %d" % cluster_index
		withheld.set_meta("render_enabled",REJECTED_UNDERSTORY_RENDER_ENABLED)
		withheld.set_meta("replacement_requirement","true alpha-cutout leaflet asset")
		withheld.position = center
		add_child(withheld)
		_add_leaf_litter_patch(center,random)
		_add_veteran_root_mass(center+Vector3(4.0,0,-3.0))
		add_child(_terrain_patch(center,35.0,_materials["forest"]))
	add_child(_forest_floor_tufts(cluster_centers))
	add_child(_forest_fern_cover(cluster_centers))

func _forest_shrub_positions(cluster_centers: Array) -> Array[Vector3]:
	# A bounded mid-storey closes the empty eye-level band between 25 cm ferns and
	# mature crowns. Fifty-six shrubs share the existing three-draw-call hedge
	# implementation; no per-shrub scene or material is allocated.
	var random := RandomNumberGenerator.new()
	random.seed = 388117
	var positions: Array[Vector3] = []
	for cluster_index in cluster_centers.size():
		var center: Vector3 = cluster_centers[cluster_index]
		for shrub_index in 14:
			var angle := random.randf_range(0.0,TAU)
			var radius := random.randf_range(8.5,29.0)
			var lateral_jitter := sin(float(shrub_index)*2.41+float(cluster_index))*1.35
			positions.append(center+Vector3(
				cos(angle)*radius-sin(angle)*lateral_jitter,
				0.0,
				sin(angle)*radius+cos(angle)*lateral_jitter
			))
	return positions

func _forest_fern_cover(cluster_centers: Array) -> Node3D:
	# Poly Haven's scanned fern supplies genuine serrated leaf silhouettes and
	# PBR response. Each woodland mass owns three camera-relative MultiMesh LODs;
	# keeping all four masses in one origin-centred LOD0 batch made a distant
	# 6K-triangle source stay active to 360 metres.
	var container := Node3D.new()
	container.name = "Alderwood authored Poly Haven fern LOD cover"
	container.set_meta("source_asset","https://polyhaven.com/a/fern_02")
	container.set_meta("license","CC0-1.0")
	var scene := load("res://assets/environment/fern_02/fern_02_runtime.glb") as PackedScene
	if scene == null:
		push_error("Missing Poly Haven fern_02 runtime scene")
		return container
	var lod_meshes := _understory_lod_meshes(scene)
	if lod_meshes.size() != 3:
		push_error("Poly Haven fern_02 imported without three authored LOD meshes")
		return container
	var fern_material := _fern_runtime_material()
	var ranges := [[0.0,32.0,6.0],[26.0,66.0,8.0],[58.0,110.0,10.0]]
	for cluster_index in cluster_centers.size():
		var center: Vector3 = cluster_centers[cluster_index]
		var random := RandomNumberGenerator.new()
		random.seed = 821143+cluster_index*7919
		var transforms: Array[Transform3D] = []
		for instance_index in 90:
			var angle := random.randf_range(0.0,TAU)
			var radius := sqrt(random.randf())*31.5
			var x := center.x+cos(angle)*radius
			var z := center.z+sin(angle)*radius
			# The scanned source is physically about 0.4 m tall. Mature bracken
			# here ranges 0.7-1.25 m instead of disappearing as moss.
			var scale_value := random.randf_range(1.75,3.05)
			var basis := Basis(Vector3.UP,random.randf_range(-PI,PI)).scaled(Vector3(scale_value,random.randf_range(0.82,1.24)*scale_value,scale_value))
			transforms.append(Transform3D(
				basis,
				Vector3(x-center.x,terrain_height(x,z)+0.026,z-center.z)
			))
		for level in 3:
			var multimesh := MultiMesh.new()
			multimesh.transform_format = MultiMesh.TRANSFORM_3D
			multimesh.mesh = lod_meshes[level] as Mesh
			multimesh.instance_count = transforms.size()
			for transform_index in transforms.size():
				multimesh.set_instance_transform(transform_index,transforms[transform_index])
			var cover := MultiMeshInstance3D.new()
			cover.name = "Alderwood fern cluster %d LOD%d" % [cluster_index,level]
			cover.position = Vector3(center.x,0,center.z)
			cover.multimesh = multimesh
			cover.material_override = fern_material
			cover.visibility_range_begin = ranges[level][0]
			cover.visibility_range_end = ranges[level][1]
			cover.visibility_range_begin_margin = ranges[level][2]
			cover.visibility_range_end_margin = ranges[level][2]
			cover.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			cover.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			cover.set_meta("source_asset","https://polyhaven.com/a/fern_02")
			cover.set_meta("license","CC0-1.0")
			cover.set_meta("lod_level",level)
			cover.set_meta("quality_begin",ranges[level][0])
			cover.set_meta("quality_end",ranges[level][1])
			_understory_cover_instances.append(cover)
			container.add_child(cover)
	return container

func _fern_runtime_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.resource_name = "fern_02 official-alpha wet PBR"
	material.albedo_texture = load("res://assets/environment/fern_02/fern_02_runtime_fern_02_diff_1k.png")
	material.normal_enabled = true
	material.normal_texture = load("res://assets/environment/fern_02/fern_02_runtime_fern_02_nor_gl_1k.jpg")
	material.normal_scale = 0.82
	material.roughness_texture = load("res://assets/environment/fern_02/fern_02_runtime_fern_02_arm_1k.jpg")
	material.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	material.roughness = 0.88
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.46
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_register_weather_material(material,1.0)
	return material

func _forest_floor_tufts(cluster_centers: Array) -> MultiMeshInstance3D:
	# Dense instanced blade clusters restore living ground cover without alpha
	# cards or thousands of scene nodes. The small authored triangle silhouette
	# remains readable near trails and costs one draw submission.
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for blade_index in 7:
		var angle := float(blade_index)*2.399
		var right := Vector3(cos(angle),0,sin(angle))*0.038
		var forward := Vector3(-sin(angle),0,cos(angle))*0.030
		var base := forward*0.30
		var shoulder := Vector3(0,0.12+0.016*float(blade_index%3),0)
		var tip := forward+Vector3(0,0.24+0.025*float(blade_index%4),0)
		for vertex in [base-right,base+right,base+right*0.35+shoulder,base-right,base+right*0.35+shoulder,base-right*0.35+shoulder,base-right*0.35+shoulder,base+right*0.35+shoulder,tip]:
			surface.add_vertex(vertex)
	surface.generate_normals()
	var mesh := surface.commit()
	# Vertex colour supplies the botanical tone. A white base avoids multiplying
	# two dark greens together, which made every small blade a near-black spike
	# under the overcast HDRI.
	var material := _color_material(Color.WHITE,0.98)
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(0,material)
	var random := RandomNumberGenerator.new()
	random.seed = 510731
	var transforms: Array[Transform3D] = []
	var colours: Array[Color] = []
	for index in 1800:
		var center: Vector3 = cluster_centers[index%cluster_centers.size()]
		var angle := random.randf_range(0.0,TAU)
		var radius := sqrt(random.randf())*34.0
		var x := center.x+cos(angle)*radius
		var z := center.z+sin(angle)*radius
		var scale_value := random.randf_range(0.72,1.38)
		var basis := Basis(Vector3.UP,random.randf_range(-PI,PI)).scaled(Vector3(scale_value,random.randf_range(0.76,1.35),scale_value))
		transforms.append(Transform3D(basis,Vector3(x,terrain_height(x,z)+0.022,z)))
		colours.append(Color("4f633f").lerp(Color("7d8961"),random.randf()))
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = mesh
	multimesh.instance_count = transforms.size()
	for index in transforms.size():
		multimesh.set_instance_transform(index,transforms[index])
		multimesh.set_instance_color(index,colours[index])
	var tufts := MultiMeshInstance3D.new()
	tufts.name = "Alderwood instanced tapered forest-floor tufts"
	tufts.multimesh = multimesh
	tufts.visibility_range_end = 360.0
	tufts.visibility_range_end_margin = 10.0
	tufts.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return tufts

func _understory_lod_meshes(scene: PackedScene) -> Array[Mesh]:
	var model := scene.instantiate()
	var meshes: Array[Mesh] = []
	for level in 3:
		var lod_root := model.find_child("LOD%d" % level,true,false)
		if lod_root == null:
			# Blender's environment optimizer prefixes the asset id
			# (for example `fern_02_LOD0`) while original Aldoria foliage uses
			# bare `LOD0`. The suffix-bounded fallback deliberately avoids mesh
			# children such as `fern_02_LOD0_fern_02_a`.
			lod_root = model.find_child("*_LOD%d" % level,true,false)
		var mesh_node: MeshInstance3D = null
		if lod_root:
			var candidates := lod_root.find_children("*","MeshInstance3D",true,false)
			for candidate in candidates:
				var candidate_mesh := candidate as MeshInstance3D
				if candidate_mesh.mesh and (
					mesh_node == null
					or candidate_mesh.mesh.get_aabb().size.y > mesh_node.mesh.get_aabb().size.y
				):
					mesh_node = candidate_mesh
		if mesh_node and mesh_node.mesh:
			meshes.append(mesh_node.mesh)
	model.free()
	return meshes

func _add_understory_lod_multimesh(center: Vector3, cluster_index: int, spec: Dictionary, mesh: Mesh, transforms: Array[Transform3D], custom_data: Array[Color], level: int, material: ShaderMaterial) -> void:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_custom_data = true
	multimesh.mesh = mesh
	multimesh.instance_count = transforms.size()
	for index in transforms.size():
		multimesh.set_instance_transform(index,transforms[index])
		multimesh.set_instance_custom_data(index,custom_data[index])
	var cover := MultiMeshInstance3D.new()
	# Sibling names must be unique. Godot auto-renamed clusters 1-3 to @-prefixed
	# internals, which hid 1,440 valid instances from runtime discovery and QA.
	cover.name = "Alderwood understorey cluster %d %s LOD%d" % [cluster_index,spec.get("id","unknown"),level]
	cover.position = Vector3(center.x,0,center.z)
	cover.multimesh = multimesh
	cover.material_override = material
	var ranges := [[0.0,30.0,6.0],[24.0,56.0,7.0],[50.0,82.0,9.0]]
	cover.visibility_range_begin = ranges[level][0]
	cover.visibility_range_end = ranges[level][1]
	cover.visibility_range_begin_margin = ranges[level][2]
	cover.visibility_range_end_margin = ranges[level][2]
	cover.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	cover.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if level > 0 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	cover.set_meta("understory_variant",str(spec.get("id","unknown")))
	cover.set_meta("understory_cluster",cluster_index)
	cover.set_meta("lod_level",level)
	cover.set_meta("quality_begin",ranges[level][0])
	cover.set_meta("quality_end",ranges[level][1])
	_understory_cover_instances.append(cover)
	add_child(cover)

func _forest_foliage_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode blend_mix,depth_prepass_alpha,cull_disabled,diffuse_burley,specular_schlick_ggx;
uniform sampler2D foliage_albedo : source_color,filter_linear_mipmap_anisotropic;
uniform sampler2D foliage_normal : hint_normal,filter_linear_mipmap_anisotropic;
uniform sampler2D foliage_roughness : hint_default_white,filter_linear_mipmap_anisotropic;
uniform sampler2D foliage_alpha : hint_default_white,filter_linear_mipmap_anisotropic;
uniform float wind_strength : hint_range(0.0,0.2)=0.045;
uniform float wetness : hint_range(0.0,1.0)=0.0;
varying float instance_tone;
void vertex(){
	float weight=clamp(COLOR.r,0.0,1.0);
	float phase=INSTANCE_CUSTOM.r*6.28318;
	instance_tone=INSTANCE_CUSTOM.g;
	VERTEX.xz+=vec2(sin(TIME*1.45+phase),cos(TIME*1.07+phase*1.37))*wind_strength*weight*weight;
}
void fragment(){
	vec4 colour=texture(foliage_albedo,UV);
	float cutout=texture(foliage_alpha,UV).r;
	ALBEDO=colour.rgb*(0.92+instance_tone*0.08)*(1.0-wetness*0.13);
	NORMAL_MAP=texture(foliage_normal,UV).rgb;
	NORMAL_MAP_DEPTH=0.72;
	ROUGHNESS=mix(texture(foliage_roughness,UV).r,0.32,wetness);
	SPECULAR=mix(0.22,0.62,wetness);
	ALPHA=cutout;
	ALPHA_SCISSOR_THRESHOLD=0.34;
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	var root := "res://assets/environment/aldoria_understory/"
	material.set_shader_parameter("foliage_albedo",load(root+"understory_diff.png"))
	material.set_shader_parameter("foliage_normal",load(root+"understory_nor_gl.png"))
	material.set_shader_parameter("foliage_roughness",load(root+"understory_rough.png"))
	material.set_shader_parameter("foliage_alpha",load(root+"understory_alpha.png"))
	_register_weather_material(material,0.92)
	return material

func _add_leaf_litter_patch(center: Vector3, random: RandomNumberGenerator) -> void:
	# Use a small pointed, serrated silhouette instead of the former opaque quad.
	# At close range the outline now reads as a fallen broadleaf rather than a
	# field of brown rectangular cards; per-instance colour supplies natural decay.
	var leaf_surface := SurfaceTool.new()
	leaf_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var outline := PackedVector3Array([
		Vector3(0.0,0.0,-0.22),Vector3(0.045,0.0,-0.17),Vector3(0.070,0.0,-0.13),
		Vector3(0.052,0.0,-0.09),Vector3(0.090,0.0,-0.045),Vector3(0.060,0.0,0.0),
		Vector3(0.075,0.0,0.055),Vector3(0.040,0.0,0.105),Vector3(0.0,0.0,0.19),
		Vector3(-0.040,0.0,0.105),Vector3(-0.075,0.0,0.055),Vector3(-0.060,0.0,0.0),
		Vector3(-0.090,0.0,-0.045),Vector3(-0.052,0.0,-0.09),Vector3(-0.070,0.0,-0.13),
		Vector3(-0.045,0.0,-0.17),
	])
	for edge_index in outline.size():
		for vertex in [Vector3(0,0.006,-0.012),outline[edge_index],outline[(edge_index+1)%outline.size()]]:
			leaf_surface.set_normal(Vector3.UP)
			leaf_surface.set_uv(Vector2(vertex.x*4.6+0.5,vertex.z*2.2+0.5))
			leaf_surface.add_vertex(vertex)
	var leaf_mesh := leaf_surface.commit()
	leaf_mesh.surface_set_material(0,_materials["leaf_litter"])
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = leaf_mesh
	multimesh.instance_count = 260
	for index in 260:
		var angle := random.randf_range(0.0,TAU)
		var radius := sqrt(random.randf())*31.0
		var local_x := cos(angle)*radius
		var local_z := sin(angle)*radius
		var world_x := center.x+local_x
		var world_z := center.z+local_z
		var scale_value := random.randf_range(0.52,1.4)
		var basis := Basis(Vector3.UP,random.randf_range(0.0,TAU)).scaled(Vector3(scale_value,scale_value,scale_value))
		multimesh.set_instance_transform(index,Transform3D(basis,Vector3(local_x,terrain_height(world_x,world_z)+0.075,local_z)))
		var decay: float = random.randf_range(0.0,1.0)
		multimesh.set_instance_color(index,Color("6c5633").lerp(Color("34291e"),decay))
	var litter := MultiMeshInstance3D.new()
	litter.name = "Alderwood copper leaf-litter scatter"
	litter.position = Vector3(center.x,0,center.z)
	litter.multimesh = multimesh
	litter.visibility_range_end = 48.0
	litter.visibility_range_end_margin = 7.0
	litter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(litter)

func _add_veteran_root_mass(position: Vector3) -> void:
	var roots := Node3D.new()
	roots.name = "Mossed veteran tree root mass"
	position.y = terrain_height(position.x,position.z)+0.10
	roots.position = position
	var crown := MeshInstance3D.new()
	var crown_mesh := SphereMesh.new()
	crown_mesh.radius = 0.72
	crown_mesh.height = 1.15
	crown_mesh.radial_segments = 24
	crown_mesh.rings = 14
	crown_mesh.material = _materials["dark_wood"]
	crown.mesh = crown_mesh
	crown.scale = Vector3(1.0,0.56,1.0)
	roots.add_child(crown)
	for index in 6:
		var angle := TAU*float(index)/6.0+0.23
		var root := MeshInstance3D.new()
		root.name = "Tapered exposed root"
		var root_mesh := CylinderMesh.new()
		root_mesh.top_radius = 0.10
		root_mesh.bottom_radius = 0.29
		root_mesh.height = 2.0+float(index%3)*0.34
		root_mesh.radial_segments = 18
		root_mesh.rings = 4
		root_mesh.material = _materials["dark_wood"]
		root.mesh = root_mesh
		root.rotation = Vector3(PI*0.5,angle,0)
		root.position = Vector3(cos(angle)*0.85,0.03,sin(angle)*0.85)
		root.scale = Vector3(1.0,1.0,0.74)
		roots.add_child(root)
	add_child(roots)

func _add_forest_clusters(tree_library: Array[Dictionary], random: RandomNumberGenerator) -> void:
	# Four deliberate woodland masses create an actual canopy and navigable
	# understorey. Uniform scattering alone left only three trees in an entire
	# forest capture despite a high total instance count.
	var centers := [Vector3(-145,0,-102),Vector3(137,0,-108),Vector3(122,0,126),Vector3(-138,0,136)]
	for cluster_index in centers.size():
		var center: Vector3 = centers[cluster_index]
		for tree_index in 92:
			var angle := random.randf_range(0.0,TAU)
			var radius := sqrt(random.randf_range(0.012,1.0))*29.0
			var position := center+Vector3(cos(angle)*radius,0,sin(angle)*radius)
			position.y = terrain_height(position.x,position.z)
			var spec := _choose_forest_tree_spec(tree_library,random)
			var tree := _instantiate_forest_tree(spec,random,"Alderwood Tree cluster %d-%02d" % [cluster_index,tree_index])
			tree.position = position
			add_child(tree)
		_add_cluster_understory(center, cluster_index)
		_add_cluster_saplings(center,cluster_index,tree_library,random)

func _add_cluster_saplings(center: Vector3, cluster_index: int, tree_library: Array[Dictionary], random: RandomNumberGenerator) -> void:
	var sapling_library: Array[Dictionary] = []
	for spec in tree_library:
		if str(spec.get("id","")).contains("alder"):
			sapling_library.append(spec)
	if sapling_library.is_empty():
		sapling_library = tree_library
	var scatter_random := RandomNumberGenerator.new()
	scatter_random.seed = 91031+cluster_index*7919
	for index in 36:
		var angle := scatter_random.randf_range(0.0,TAU)
		var radius := sqrt(scatter_random.randf_range(0.035,1.0))*29.0
		var position := center+Vector3(cos(angle)*radius,0,sin(angle)*radius)
		position.y = terrain_height(position.x,position.z)
		var spec := _choose_forest_tree_spec(sapling_library,random)
		var sapling := _instantiate_forest_tree(spec,random,"Mixed Alderwood broadleaf sapling")
		sapling.position = position
		sapling.rotation.y = scatter_random.randf_range(-PI,PI)
		var scale_value := scatter_random.randf_range(0.28,0.48)
		sapling.scale = Vector3(scale_value*scatter_random.randf_range(0.82,1.18),scale_value*scatter_random.randf_range(0.95,1.25),scale_value*scatter_random.randf_range(0.82,1.18))
		add_child(sapling)

func _add_cluster_understory(center: Vector3, cluster_index: int) -> void:
	var sources := [
		"res://assets/environment/rock_moss_set_01/rock_moss_set_01_runtime.glb",
		"res://assets/environment/dead_tree_trunk/dead_tree_trunk_runtime.glb",
		"res://assets/environment/tree_stump_01/tree_stump_01_runtime.glb",
	]
	var scatter_random := RandomNumberGenerator.new()
	scatter_random.seed = 18041+cluster_index*6271
	for source_index in sources.size():
		var path: String = sources[source_index]
		if not ResourceLoader.exists(path):
			continue
		var scene := load(path) as PackedScene
		for copy_index in 16:
			var object := scene.instantiate()
			var angle := scatter_random.randf_range(0.0,TAU)
			var radius := sqrt(scatter_random.randf_range(0.04,1.0))*31.0
			var position := center+Vector3(cos(angle)*radius,0,sin(angle)*radius)
			position.y = terrain_height(position.x,position.z)
			object.name = "Forest understorey %d-%d-%d" % [cluster_index,source_index,copy_index]
			object.position = position
			object.rotation.y = scatter_random.randf_range(-PI,PI)
			var scale_value: float = scatter_random.randf_range(0.72,1.16)
			object.scale = Vector3(scale_value*scatter_random.randf_range(0.88,1.13),scale_value*scatter_random.randf_range(0.86,1.12),scale_value*scatter_random.randf_range(0.88,1.13))
			object.set_meta("deterministic_scatter_seed",scatter_random.seed)
			_configure_environment_lods(object)
			add_child(object)

func _configure_environment_lods(root: Node) -> void:
	var ranges := [[0.0,40.0,7.0],[34.0,90.0,9.0],[82.0,210.0,13.0]]
	for level in 3:
		var lod_root := root.find_child("LOD%d" % level,true,false)
		if lod_root == null:
			continue
		for node in lod_root.find_children("*","GeometryInstance3D",true,false):
			if node is not GeometryInstance3D:
				continue
			node.visibility_range_begin = ranges[level][0]
			node.visibility_range_end = ranges[level][1]
			node.visibility_range_begin_margin = ranges[level][2]
			node.visibility_range_end_margin = ranges[level][2]
			node.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF

func _configure_tree_materials(root: Node) -> void:
	for child in root.find_children("*","MeshInstance3D",true,false):
		var node := child as MeshInstance3D
		if node == null or node.mesh == null:
			continue
		for surface_index in node.mesh.get_surface_count():
			var source := node.mesh.surface_get_material(surface_index) as StandardMaterial3D
			if source == null:
				continue
			var token := (source.resource_name+" "+node.name).to_lower()
			if "leaf" in token or "twig" in token or "needle" in token:
				node.set_surface_override_material(surface_index,_tree_wind_material(source))
			elif "bark" in token or "trunk" in token or "branch" in token or "wood" in token:
				node.set_surface_override_material(surface_index,_tree_bark_material(source))

func _load_shared_tree_pbr(source_id: String) -> Dictionary:
	var result: Dictionary = {}
	var source_spec: Dictionary = FOREST_SHARED_PBR_SOURCES.get(source_id,{})
	for identity in ["bark","foliage"]:
		var cache_key := "shared:%s:%s" % [source_id,identity]
		if _tree_material_cache.has(cache_key):
			result[identity] = _tree_material_cache[cache_key]
			continue
		var prefix := str(source_spec.get(identity,""))
		if prefix.is_empty():
			continue
		var base := StandardMaterial3D.new()
		base.resource_name = "%s shared %s PBR" % [source_id,identity]
		base.albedo_texture = load(prefix+"_diff_1k."+("png" if identity == "foliage" else "jpg"))
		base.normal_enabled = true
		base.normal_texture = load(prefix+"_nor_gl_1k.jpg")
		base.roughness_texture = load(prefix+"_arm_1k.jpg")
		base.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		if identity == "foliage":
			base.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			base.alpha_scissor_threshold = 0.42
			base.cull_mode = BaseMaterial3D.CULL_DISABLED
			result[identity] = _tree_wind_material(base)
		else:
			result[identity] = _tree_bark_material(base)
		_tree_material_cache[cache_key] = result[identity]
	return result

func _apply_shared_tree_pbr(root: Node, spec: Dictionary) -> void:
	var variant_id := str(spec.get("id",""))
	var source_id := "fir_sapling_medium" if variant_id.begins_with("fir") else "tree_small_02"
	var shared := _load_shared_tree_pbr(source_id)
	for child in root.find_children("*","MeshInstance3D",true,false):
		var node := child as MeshInstance3D
		if node == null or node.mesh == null:
			continue
		var slots := str(node.get_meta("aldoria_material_slots","" )).split("|",false)
		for surface_index in node.mesh.get_surface_count():
			var identity := str(slots[surface_index]) if surface_index < slots.size() else ("foliage" if surface_index == 1 else "bark")
			if shared.has(identity):
				node.set_surface_override_material(surface_index,shared[identity] as Material)

func _tree_material_key(kind: String, source: StandardMaterial3D) -> String:
	# PackedScene instances share imported material Resources. Instance identity is
	# therefore stable inside this world and avoids allocating hundreds of equal
	# shader/material pairs for the same authored tree surface.
	return "%s:%d" % [kind,source.get_instance_id()]

func _tree_wind_shader() -> Shader:
	if is_instance_valid(_tree_wind_shader_cache):
		return _tree_wind_shader_cache
	_tree_wind_shader_cache = Shader.new()
	_tree_wind_shader_cache.code = """
shader_type spatial;
render_mode blend_mix,depth_prepass_alpha,cull_disabled,diffuse_burley,specular_schlick_ggx;
uniform sampler2D source_albedo : source_color,filter_linear_mipmap_anisotropic;
uniform sampler2D source_normal : hint_normal,filter_linear_mipmap_anisotropic;
uniform sampler2D source_roughness : hint_default_white,filter_linear_mipmap_anisotropic;
uniform float wetness : hint_range(0.0,1.0)=0.0;
void vertex(){
	float weight=max(0.18,clamp(COLOR.r,0.0,1.0));
	float phase=MODEL_MATRIX[3].x*0.071+MODEL_MATRIX[3].z*0.053;
	VERTEX.xz+=vec2(sin(TIME*0.72+phase),cos(TIME*0.58+phase))*0.055*weight*weight;
}
void fragment(){
	vec4 source=texture(source_albedo,UV);
	ALBEDO=source.rgb*(1.0-wetness*0.12);
	NORMAL_MAP=texture(source_normal,UV).rgb;
	NORMAL_MAP_DEPTH=0.82;
	ROUGHNESS=mix(texture(source_roughness,UV).r,0.34,wetness);
	SPECULAR=mix(0.2,0.58,wetness);
	ALPHA=source.a;
	ALPHA_SCISSOR_THRESHOLD=0.42;
}
"""
	return _tree_wind_shader_cache

func _tree_wind_material(source: StandardMaterial3D) -> ShaderMaterial:
	var cache_key := _tree_material_key("foliage",source)
	if _tree_material_cache.has(cache_key):
		return _tree_material_cache[cache_key] as ShaderMaterial
	var material := ShaderMaterial.new()
	material.shader = _tree_wind_shader()
	material.set_shader_parameter("source_albedo",source.albedo_texture)
	material.set_shader_parameter("source_normal",source.normal_texture)
	material.set_shader_parameter("source_roughness",source.roughness_texture)
	material.resource_name = "%s cached wet foliage" % source.resource_name
	_tree_material_cache[cache_key] = material
	_register_weather_material(material,1.0)
	return material

func _tree_bark_material(source: StandardMaterial3D) -> StandardMaterial3D:
	var cache_key := _tree_material_key("bark",source)
	if _tree_material_cache.has(cache_key):
		return _tree_material_cache[cache_key] as StandardMaterial3D
	var material := source.duplicate(true) as StandardMaterial3D
	material.resource_name = "%s cached wet bark" % source.resource_name
	_tree_material_cache[cache_key] = material
	# Standard weather bindings preserve the authored normal/albedo maps while
	# gradually darkening the bark and lowering roughness as rain accumulates.
	_register_weather_material(material,1.0)
	return material

func _disable_card_shadows(root: Node) -> void:
	# Fir twig planes cast large opaque splats with the imported alpha material.
	# Keep those cards around the village for silhouette and depth, but let the
	# sun/ambient model light facades cleanly at close range.
	for node in root.find_children("*","GeometryInstance3D",true,false):
		if node is GeometryInstance3D:
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _terrain_patch(center: Vector3, radius: float, material: Material) -> MeshInstance3D:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segments := 36
	center.y = terrain_height(center.x, center.z) + 0.035
	for index in segments:
		var angle0 := TAU * index / segments
		var angle1 := TAU * (index + 1) / segments
		var edge0 := center + Vector3(cos(angle0)*radius,0,sin(angle0)*radius)
		var edge1 := center + Vector3(cos(angle1)*radius,0,sin(angle1)*radius)
		edge0.y = terrain_height(edge0.x,edge0.z) + 0.035
		edge1.y = terrain_height(edge1.x,edge1.z) + 0.035
		_add_strip_triangle(surface, center, edge0, edge1, Vector2.ZERO, Vector2.ONE, Vector2.ONE)
	surface.generate_tangents()
	var patch := MeshInstance3D.new()
	patch.name = "Forest floor material patch"
	patch.mesh = surface.commit()
	patch.material_override = material
	patch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return patch

func _spawn_player() -> void:
	player = PlayerScript.new()
	player.name = "Player"
	player.position = Vector3(0, terrain_height(0, 18) + 2.0, 18)
	add_child(player)

func _spawn_horses() -> void:
	for data in [
		{"id":"alder_courser", "name":"Alder Courser", "p":Vector3(36, 1.5, 20)},
		{"id":"grey_destrier", "name":"Grey Destrier", "p":Vector3(45, 1.5, 20)},
	]:
		var definition := _load_mount_definition(data.id, data.name)
		if definition == null:
			continue
		var body := CharacterBody3D.new()
		body.name = definition.display_name
		body.position = data.p
		var controller := HorseScript.new()
		controller.name = "HorseController"
		controller.definition = definition
		controller.mount_id = definition.id
		controller.display_name = definition.display_name
		body.add_child(controller)
		add_child(body)
		horses.append(body)

func _spawn_npcs() -> void:
	var definitions := [
		["maud","Steward Maud","Village Steward",Vector3(2,1,15),"spoke_maud","maud"],
		["osric","Osric","Stablemaster",OSRIC_INITIAL_SPAWN,"spoke_osric","osric"],
		["elian","Elian","Blacksmith",Vector3(22,1,-10),"spoke_elian","elian"],
		["agnes","Agnes","Innkeeper",Vector3(-22,1,-13),"","agnes"],
		["rowan","Rowan","Hunter",Vector3(-5,1,-52),"","rowan"],
		["tomas","Tomas","Merchant",Vector3(8,1,5),"","tomas"],
		["helena","Helena","Herbalist",Vector3(-52,1,44),"","helena"],
		# Stand at the clear centre of the Guard House frontage. The former (-2,-38)
		# anchor sat exactly on the building's northeast collision corner.
		["bren","Bren","Town Guard",Vector3(-8,1,-35),"","bren"],
		["aelis","Aelis","Farmer",Vector3(-46,1,82),"","aelis"],
		# Spawn at the same clear mill-work anchor used by Corin's data resource.
		# The old (60,37) point sat inside the rotated Granary hard footprint.
		["corin","Corin","Miller",Vector3(58,1,34),"","corin"],
		["mira","Mira","Weaver",Vector3(-42,1,-4),"","mira"],
		["alden","Alden","Ferryman",Vector3(-78,1,8),"","alden"],
	]
	for row in definitions:
		var schedule := _load_npc_schedule(row[0], row[1], row[2])
		if schedule == null:
			continue
		if schedule.home_is_indoor:
			var sleep_anchor := find_child(schedule.sleep_anchor_name, true, false) as Marker3D
			if sleep_anchor == null:
				push_error("Missing indoor sleep anchor for %s: %s" % [schedule.npc_id, schedule.sleep_anchor_name])
			else:
				schedule.home_position = sleep_anchor.global_position
		# Resource anchors store semantic X/Z positions. Resolve their Y against the
		# actual world after buildings, floors, bridge, and terrain exist.  The old
		# literal y=1 left Osric and other indoor workers beneath raised room floors,
		# where the player could stand directly above them but never acquire a valid
		# interaction ray. This changes no X/Z route or collision.
		schedule.work_position = _ground_schedule_position(schedule.work_position)
		schedule.meal_position = _ground_schedule_position(schedule.meal_position)
		if not schedule.home_is_indoor:
			schedule.home_position = _ground_schedule_position(schedule.home_position)
		var npc := NPCScript.new()
		npc.schedule = schedule
		npc.npc_id = schedule.npc_id
		npc.display_name = schedule.display_name
		npc.role = schedule.role
		var spawn_position: Vector3 = row[3]
		# Spawn on the same resolved surface as schedule anchors. This still selects
		# deck/approach/terrain for outdoor actors, but places a spawn whose X/Z is
		# already inside an enterable building on its raised room floor. The former
		# terrain-only assignment created Osric beneath the stable floor; he could
		# receive the correct work target but could never climb through the slab.
		spawn_position = _ground_schedule_position(spawn_position)
		npc.position = spawn_position
		npc.work_position = schedule.work_position
		npc.meal_position = schedule.meal_position
		npc.home_position = schedule.home_position
		npc.quest_flag = row[4]
		npc.visual_variant = row[5]
		npc.dialogue_lines = _dialogue_for(npc.npc_id)
		add_child(npc)
		npcs.append(npc)


func _ground_schedule_position(position: Vector3) -> Vector3:
	var grounded := position
	var enterable := _enterable_route_house_at(position)
	if not enterable.is_empty():
		var house := enterable.get("node") as Node3D
		var local := house.to_local(position)
		local.y = INTERIOR_FLOOR_VISUAL_TOP
		return house.to_global(local)
	grounded.y = _navigation_surface_height(position.x,position.z)
	return grounded


func _load_mount_definition(mount_id: String, expected_name: String) -> MountDefinition:
	var path := "res://data/mounts/%s.tres" % mount_id
	var source := ResourceLoader.load(path) as MountDefinition
	if source == null:
		push_error("Missing or invalid mount definition: %s" % path)
		return null
	if source.id != mount_id or source.display_name != expected_name:
		push_error("Mount definition identity mismatch in %s" % path)
		return null
	return source.duplicate(true) as MountDefinition

func _load_npc_schedule(npc_id: String, expected_name: String, expected_role: String) -> NPCSchedule:
	var path := "res://data/npc_schedules/%s.tres" % npc_id
	var source := ResourceLoader.load(path) as NPCSchedule
	if source == null:
		push_error("Missing or invalid NPC schedule: %s" % path)
		return null
	if source.npc_id != npc_id or source.display_name != expected_name or source.role != expected_role:
		push_error("NPC schedule identity mismatch in %s" % path)
		return null
	return source.duplicate(true) as NPCSchedule

func _spawn_bandits() -> void:
	if not GameFlow.rules.hostile_ai_enabled:
		return
	# Patrol the camp perimeter and approaches. The old arithmetic line placed
	# bandits 0 and 2 at the exact centres of the two tents, where their capsules
	# could press into a canvas/rear panel and leave no legal actor-radius route.
	var authored_patrols := [
		[Vector3(81.5,0,-146.0),Vector3(80.0,0,-136.0),Vector3(85.0,0,-132.5)],
		[Vector3(90.0,0,-130.0),Vector3(96.0,0,-129.0),Vector3(102.0,0,-132.0)],
		[Vector3(103.0,0,-143.5),Vector3(105.0,0,-135.0),Vector3(101.0,0,-130.5)],
		[Vector3(109.0,0,-137.0),Vector3(105.5,0,-146.0),Vector3(96.5,0,-148.0)],
	]
	for index in authored_patrols.size():
		var patrol: Array = authored_patrols[index]
		var bandit := BanditScript.new()
		bandit.bandit_id = "alder_bandit_%d" % index
		var spawn: Vector3 = patrol[0]
		spawn.y = terrain_height(spawn.x,spawn.z)+1.0
		bandit.position = spawn
		bandit.patrol_points = []
		for patrol_position in patrol.slice(1):
			var grounded: Vector3 = patrol_position
			grounded.y = terrain_height(grounded.x,grounded.z)+1.0
			bandit.patrol_points.append(grounded)
		add_child(bandit)
		bandits.append(bandit)

func _spawn_quest_interactions() -> void:
	_add_quest_object("Abandoned Supply Cart", Vector3(-3, terrain_height(-3,-78) + 1.0, -78), "Inspect the abandoned cart", "cart_inspected", "Discovery", "The axle was cut cleanly. Deep hoofprints and several boot tracks lead east into Alderwood.")
	_add_quest_object("Cut Cart Harness", Vector3(-9, terrain_height(-9,-83) + 0.2, -83), "Examine the cut harness", "harness_examined", "Wreckage", "The leather was sliced in one stroke. This was an ambush, not an accident.")
	_add_quest_object("Spilled Grain Trail", Vector3(11, terrain_height(11,-88) + 0.08, -88), "Trace the spilled grain", "grain_trail_found", "Trail", "Crushed oats lead away from the road where the thieves dragged a torn sack through the verge.")
	_add_quest_object("Torn Loomcloth", Vector3(-34, terrain_height(-34,-69) + 0.14, -69), "Recover the torn loomcloth", "loomcloth_scrap_found", "Wreckage", "Mira's blue edge-stitch is packed with fresh road mud. The cart was dragged past this thorn after its axle broke.")
	_add_quest_object("Rowan Trail Fork", Vector3(25, terrain_height(25,-94) + 0.12, -94), "Read Rowan's fork marker", "trail_fork_examined", "Alderwood", "Three fresh cuts on the east-facing limb mark the ravine route Rowan described.")
	_add_quest_object("Broken Bridle Sign", Vector3(36, terrain_height(36,-101) + 0.55, -101), "Inspect the snagged bridle", "broken_bridle_found", "Alderwood", "A brass cheek ring and blue-dyed rein are caught on the thorn. The raiders passed here with the cart horse.")
	_add_quest_object("Alderwood Tracks", Vector3(47, terrain_height(47,-105) + 0.8, -105), "Follow the tracks", "tracks_followed", "Trail", "Broken fern, fresh mud, and a strip of Kingsmead canvas point toward smoke between the pines.")
	_add_quest_object("Cold Raider Fire", Vector3(122, terrain_height(122,-78) + 0.12, -78), "Examine the cold fire", "ruin_fire_examined", "Old Alderwatch", "The ash is less than a day old. Grease and grain husks show the raiders camped here after the ambush.")
	_add_quest_object("Stolen Cart Manifest", Vector3(140, terrain_height(140,-78) + 0.72, -78), "Read the stolen manifest", "stolen_manifest_found", "Old Alderwatch", "Every missing crate is listed beside a crude camp mark: seed grain, lamp oil, and winter medicine.")
	_add_quest_object("Alderwatch Signal Chart", Vector3(208, terrain_height(208,-182) + 0.64, -182), "Study the signal chart", "signal_chart_found", "Alderwatch Beacon", "Charcoal arrows at the ruined signal station link the eastern camp to a false river levy. Someone planned both an overland escape and a smuggler's pickup.")
	_add_quest_object("Abandoned River Landing", Vector3(-104, terrain_height(-104,-168) + 0.42, -168), "Search the abandoned landing", "river_landing_searched", "River Landing", "The mooring cord is old and the skiff marks are rain-softened. No boat collected the raiders; their supplies and defenders remain in Alderwood.")
	_add_quest_object("West Camp Overlook", Vector3(62, terrain_height(62,-119) + 0.35, -119), "Scout the western approach", "west_overlook_scouted", "Camp Overlook", "The western gully reaches the supply stack behind the sentries, but loose stone would betray a careless step.")
	_add_quest_object("East Camp Overlook", Vector3(125, terrain_height(125,-110) + 0.35, -110), "Scout the eastern approach", "east_overlook_scouted", "Camp Overlook", "The eastern rise exposes all four patrol routes and a narrow gap beside the medicine shelter.")
	_add_quest_object("Bandit Ledger", Vector3(87, terrain_height(87,-141) + 0.62, -141), "Read the bandit ledger", "camp_ledger_read", "Bandit Camp", "The entries describe failed harvests, debt, and repeated raids. Need drove them here, but this ambush was deliberate.")
	_add_quest_object("Empty Medicine Cache", Vector3(99, terrain_height(99,-136) + 0.45, -136), "Inspect the medicine cache", "medicine_cache_examined", "Bandit Camp", "Empty feverroot jars explain the desperation. The stolen Kingsmead medicine has not yet been used.")
	_add_quest_object("Stolen Supplies", Vector3(96, terrain_height(96,-139) + 1.0, -139), "Recover the supplies", "supplies_recovered", "Recovered", "The King's seal is intact. These are the missing provisions.", "stolen_supplies")

func _add_quest_object(node_name: String, position: Vector3, prompt: String, flag: String, speaker: String, message: String, item := "") -> void:
	var object := QuestInteractableScript.new()
	object.name = node_name
	object.position = position
	object.interaction_prompt = prompt
	object.quest_flag = flag
	object.speaker = speaker
	object.message = message
	object.item_id = item
	add_child(object)
	_build_quest_prop(object, node_name)

func _build_quest_prop(object: Node3D, prop_name: String) -> void:
	var body := StaticBody3D.new()
	body.name = "%s physical evidence" % prop_name
	object.add_child(body)
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	match prop_name:
		"Abandoned Supply Cart":
			for x in [-1.35,-0.9,-0.45,0.0,0.45,0.9,1.35]:
				body.add_child(_beveled_block("Broken cart bed plank", Vector3(x,1.1,0), Vector3(0.38,0.30,2.0), _materials["wood"], false,0.05))
			body.add_child(_beveled_block("Broken left rail", Vector3(-1.7,1.65,0), Vector3(0.2,1.25,2.2), _materials["dark_wood"], false,0.035))
			body.add_child(_beveled_block("Broken right rail", Vector3(1.7,1.65,0), Vector3(0.2,1.25,2.2), _materials["dark_wood"], false,0.035))
			body.add_child(_beveled_block("Cut cart shaft", Vector3(0,0.85,-3.2), Vector3(0.24,0.24,4.7), _materials["dark_wood"], false,0.045))
			for x in [-1.9, 1.9]:
				body.add_child(_cart_wheel(Vector3(x,0.9,0.25)))
			body.add_child(_sack(Vector3(-0.65,1.65,0.3), Vector3(0.85,1.2,0.75)))
			body.add_child(_sack(Vector3(0.45,1.62,-0.25), Vector3(0.9,1.1,0.72)))
			shape.size = Vector3(4.2, 2.4, 5.8)
			collision.position = Vector3(0,1.0,-1.1)
		"Cut Cart Harness":
			var leather := _color_material(Color("38251a"), 0.92)
			for data in [[Vector3(-0.55,0.13,0.0),-0.22],[Vector3(0.08,0.11,0.08),0.18],[Vector3(0.64,0.10,-0.12),-0.34]]:
				var strap := _beveled_block("Sliced leather harness", data[0], Vector3(0.92,0.08,0.16), leather, false,0.025)
				strap.rotation.y = float(data[1])
				body.add_child(strap)
			var buckle := MeshInstance3D.new()
			var buckle_mesh := TorusMesh.new()
			buckle_mesh.inner_radius = 0.12; buckle_mesh.outer_radius = 0.18; buckle_mesh.rings = 24; buckle_mesh.ring_segments = 12; buckle_mesh.material = _materials["iron"]
			buckle.name = "Forged harness buckle"; buckle.mesh = buckle_mesh; buckle.position = Vector3(0.05,0.18,0.08); buckle.rotation.x = PI*0.5
			body.add_child(buckle)
			shape.size = Vector3(2.1,0.45,1.1); collision.position.y = 0.12
		"Spilled Grain Trail":
			var grains := MultiMeshInstance3D.new()
			grains.name = "Scattered oat and wheat trail"
			var grain_mesh := SphereMesh.new()
			grain_mesh.radius = 0.035; grain_mesh.height = 0.085; grain_mesh.radial_segments = 10; grain_mesh.rings = 6; grain_mesh.material = _color_material(Color("a98b4f"),0.9)
			var grain_multimesh := MultiMesh.new()
			grain_multimesh.transform_format = MultiMesh.TRANSFORM_3D; grain_multimesh.instance_count = 42; grain_multimesh.mesh = grain_mesh
			for index in grain_multimesh.instance_count:
				var z := -2.3 + float(index)*0.112
				var x := sin(float(index)*2.17)*0.42 + sin(float(index)*0.39)*0.18
				grain_multimesh.set_instance_transform(index, Transform3D(Basis.from_euler(Vector3(0,float(index)*1.71,0)),Vector3(x,0.055,z)))
			grains.multimesh = grain_multimesh; grains.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; body.add_child(grains)
			body.add_child(_sack(Vector3(-0.52,0.22,-2.15),Vector3(0.52,0.38,0.34)))
			shape.size = Vector3(1.8,0.35,5.4); collision.position = Vector3(0,0.08,0)
		"Torn Loomcloth":
			var cloth_material := _color_material(Color("29496e"),0.84)
			var cloth := _beveled_block("Mud-stained blue cart canvas",Vector3(0,0.11,0),Vector3(1.65,0.07,0.94),cloth_material,false,0.025)
			cloth.rotation.y = -0.24; body.add_child(cloth)
			for stitch_index in 9:
				var stitch := _beveled_block("Mira blue edge stitch",Vector3(-0.69+float(stitch_index)*0.17,0.154,-0.37),Vector3(0.09,0.018,0.026),_color_material(Color("b8c7c2"),0.74),false,0.006)
				stitch.rotation.y = -0.24; body.add_child(stitch)
			body.add_child(_beveled_block("Thorn caught through canvas",Vector3(0.52,0.36,0.08),Vector3(0.08,0.74,0.08),_materials["dark_wood"],false,0.018))
			shape.size = Vector3(2.2,0.75,1.5); collision.position.y = 0.22
		"Rowan Trail Fork":
			for index in 5:
				var angle := TAU*float(index)/5.0
				body.add_child(_roadside_stone(Vector3(cos(angle)*0.34,0.10,sin(angle)*0.34),angle,0.21+0.025*float(index%2)))
			body.add_child(_beveled_block("Rowan marker post",Vector3(0,0.82,0),Vector3(0.18,1.45,0.18),_materials["dark_wood"],false,0.035))
			var pointer := _beveled_block("Three-notch ravine pointer",Vector3(0.48,1.22,0),Vector3(1.08,0.20,0.14),_materials["wood"],false,0.03)
			pointer.rotation.z = deg_to_rad(-9.0); body.add_child(pointer)
			shape.size = Vector3(1.5,1.8,1.2); collision.position.y = 0.75
		"Broken Bridle Sign":
			var snag := _beveled_block("Thorn snag",Vector3(0,0.65,0),Vector3(0.16,1.3,0.16),_materials["dark_wood"],false,0.03)
			snag.rotation.z = deg_to_rad(-18.0); body.add_child(snag)
			for data in [[Vector3(-0.28,0.58,0),-0.3],[Vector3(0.24,0.82,0.03),0.42]]:
				var rein := _beveled_block("Snagged blue-dyed rein",data[0],Vector3(0.72,0.055,0.10),_color_material(Color("263f58"),0.86),false,0.018)
				rein.rotation.z = float(data[1]); body.add_child(rein)
			var ring := MeshInstance3D.new(); var ring_mesh := TorusMesh.new()
			ring_mesh.inner_radius = 0.09; ring_mesh.outer_radius = 0.14; ring_mesh.rings = 20; ring_mesh.ring_segments = 10; ring_mesh.material = _materials["iron"]
			ring.name = "Brass bridle cheek ring"; ring.mesh = ring_mesh; ring.position = Vector3(0.28,0.72,0.08); ring.rotation.x = PI*0.5; body.add_child(ring)
			shape.size = Vector3(1.4,1.6,0.8); collision.position.y = 0.65
		"Alderwood Tracks":
			for index in 9:
				var print_mesh := MeshInstance3D.new()
				print_mesh.name = "Hoof and boot impression"
				var print_shape := SphereMesh.new()
				print_shape.radius = 0.24 if index % 3 else 0.32
				print_shape.height = 0.09; print_shape.radial_segments = 20; print_shape.rings = 8; print_shape.material = _materials["mud"]
				print_mesh.mesh = print_shape; print_mesh.position = Vector3(sin(index*2.1)*0.65,0.035,-2.8+index*0.7); print_mesh.rotation.y = 0.35+sin(index*1.7)*0.25
				body.add_child(print_mesh)
			body.add_child(_beveled_block("Broken blue cart canvas",Vector3(1.0,0.11,1.2),Vector3(1.1,0.08,0.55),_color_material(Color("29496e"),0.8),false,0.018))
			shape.size = Vector3(3.0,0.5,7.2); collision.position = Vector3(0,0.1,0)
		"Cold Raider Fire":
			for index in 9:
				var angle := TAU*float(index)/9.0
				body.add_child(_roadside_stone(Vector3(cos(angle)*0.72,0.12,sin(angle)*0.72),angle,0.20+0.035*float(index%3)))
			for yaw in [-0.72,0.72]:
				var charred_log := _beveled_block("Cold charred firewood",Vector3(0,0.22,0),Vector3(1.65,0.18,0.18),_color_material(Color("17130f"),1.0),false,0.035)
				charred_log.rotation.y = yaw; body.add_child(charred_log)
			var ash := MeshInstance3D.new(); var ash_mesh := CylinderMesh.new()
			ash_mesh.top_radius = 0.74; ash_mesh.bottom_radius = 0.82; ash_mesh.height = 0.025; ash_mesh.radial_segments = 36; ash_mesh.material = _materials["mud"]
			ash.name = "Cold ash and charcoal bed"; ash.mesh = ash_mesh; ash.position.y = 0.035; ash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF; body.add_child(ash)
			shape.size = Vector3(2.1,0.5,2.1); collision.position.y = 0.12
		"Stolen Cart Manifest":
			body.add_child(_beveled_block("Ruined watch stone",Vector3(0,0.34,0),Vector3(1.55,0.68,1.1),_materials["stone"],false,0.14))
			var parchment := _beveled_block("Stolen cart manifest parchment",Vector3(0,0.72,0),Vector3(1.15,0.025,0.78),_color_material(Color("c7b487"),0.94),false,0.012)
			parchment.rotation.y = 0.18; body.add_child(parchment)
			for z in [-0.21,0.0,0.21]:
				body.add_child(_beveled_block("Manifest ink line",Vector3(0,0.742,z),Vector3(0.78,0.008,0.018),_color_material(Color("352b25"),1.0),false,0.004))
			shape.size = Vector3(1.7,0.9,1.3); collision.position.y = 0.35
		"Alderwatch Signal Chart":
			for beacon_stone in [
				[Vector3(-2.25,0.52,-0.85),Vector3(1.65,1.05,0.72)],
				[Vector3(2.10,0.38,0.72),Vector3(1.35,0.76,0.88)],
				[Vector3(-0.15,0.31,2.15),Vector3(2.55,0.62,0.72)],
			]:
				body.add_child(_beveled_block("Collapsed Alderwatch beacon stone",beacon_stone[0],beacon_stone[1],_materials["stone"],false,0.13))
			var mast := _beveled_block("Splintered signal mast",Vector3(2.85,2.05,-1.75),Vector3(0.28,4.1,0.28),_materials["dark_wood"],false,0.055)
			mast.rotation.z = deg_to_rad(-13.0); body.add_child(mast)
			body.add_child(_beveled_block("Collapsed signal table",Vector3(0,0.48,0),Vector3(2.05,0.22,1.4),_materials["dark_wood"],false,0.07))
			var chart := _beveled_block("Charcoal escape-route chart",Vector3(0,0.62,0),Vector3(1.62,0.035,1.06),_color_material(Color("bcae86"),0.96),false,0.012)
			chart.rotation.y = 0.21; body.add_child(chart)
			for route_index in 5:
				var route_mark := _beveled_block("Charcoal route mark",Vector3(-0.52+float(route_index)*0.26,0.647,-0.25+sin(float(route_index))*0.22),Vector3(0.23,0.012,0.025),_color_material(Color("332b25"),1.0),false,0.005)
				route_mark.rotation.y = 0.21+float(route_index)*0.18; body.add_child(route_mark)
			shape.size = Vector3(6.8,4.5,5.2); collision.position = Vector3(0.45,1.55,0.1)
		"Abandoned River Landing":
			for plank_index in 5:
				var landing_plank := _beveled_block("Rain-darkened landing plank",Vector3(-1.25+float(plank_index)*0.62,0.22,0),Vector3(0.54,0.18,3.8),_materials["dark_wood"],false,0.045)
				landing_plank.rotation.y = 0.04*sin(float(plank_index)*1.9); body.add_child(landing_plank)
			for post_x in [-1.62,1.62]:
				body.add_child(_beveled_block("Abandoned mooring post",Vector3(post_x,0.93,-1.2),Vector3(0.24,1.75,0.24),_materials["dark_wood"],false,0.04))
			var cord_material := _color_material(Color("6e6048"),0.98)
			for knot_index in 4:
				var knot := MeshInstance3D.new(); var knot_mesh := TorusMesh.new()
				knot_mesh.inner_radius = 0.10+float(knot_index)*0.012; knot_mesh.outer_radius = 0.145+float(knot_index)*0.012; knot_mesh.rings = 18; knot_mesh.ring_segments = 10; knot_mesh.material = cord_material
				knot.name = "Knotted smuggler reed cord"; knot.mesh = knot_mesh; knot.position = Vector3(-1.68,0.56+float(knot_index)*0.17,-1.18); knot.rotation.x = PI*0.5; body.add_child(knot)
			body.add_child(_beveled_block("Weathered skiff keel remnant",Vector3(2.55,0.28,0.55),Vector3(0.34,0.34,3.1),_materials["wood"],false,0.08))
			shape.size = Vector3(5.8,1.9,4.6); collision.position = Vector3(0.45,0.62,0)
		"West Camp Overlook", "East Camp Overlook":
			for index in 6:
				var angle := TAU*float(index)/6.0
				body.add_child(_roadside_stone(Vector3(cos(angle)*0.42,0.12,sin(angle)*0.42),angle,0.22+0.03*float(index%3)))
			body.add_child(_beveled_block("Scout's weathered sighting stake",Vector3(0,0.78,0),Vector3(0.14,1.35,0.14),_materials["dark_wood"],false,0.025))
			var ribbon_color := Color("694331") if prop_name.begins_with("West") else Color("3f5463")
			var ribbon := _beveled_block("Overlook marker ribbon",Vector3(0.24,1.12,0),Vector3(0.58,0.08,0.04),_color_material(ribbon_color,0.88),false,0.012)
			ribbon.rotation.z = deg_to_rad(-8.0 if prop_name.begins_with("West") else 8.0); body.add_child(ribbon)
			shape.size = Vector3(1.4,1.7,1.4); collision.position.y = 0.7
		"Bandit Ledger":
			body.add_child(_beveled_block("Bandit camp writing board",Vector3(0,0.42,0),Vector3(1.65,0.18,1.05),_materials["dark_wood"],false,0.06))
			body.add_child(_beveled_block("Bound raider ledger",Vector3(0,0.59,0),Vector3(0.92,0.16,0.68),_color_material(Color("4a2c1f"),0.83),false,0.045))
			for x in [-0.36,0.36]:
				body.add_child(_beveled_block("Ledger leather binding",Vector3(x,0.69,0),Vector3(0.07,0.05,0.72),_color_material(Color("241712"),0.94),false,0.012))
			shape.size = Vector3(1.9,0.9,1.3); collision.position.y = 0.35
		"Empty Medicine Cache":
			body.add_child(_beveled_block("Open medicine coffer",Vector3(0,0.32,0),Vector3(1.5,0.62,1.0),_materials["wood"],false,0.07))
			for index in 4:
				var bowl := MeshInstance3D.new(); var bowl_mesh := CylinderMesh.new()
				bowl_mesh.top_radius = 0.18; bowl_mesh.bottom_radius = 0.11; bowl_mesh.height = 0.20; bowl_mesh.radial_segments = 24; bowl_mesh.material = _color_material(Color("715a49"),0.92)
				bowl.name = "Empty glazed medicine jar"; bowl.mesh = bowl_mesh; bowl.position = Vector3(-0.48+float(index%2)*0.55,0.72,-0.20+float(index/2)*0.43); body.add_child(bowl)
			shape.size = Vector3(1.8,1.0,1.35); collision.position.y = 0.4
		_:
			for data in [[Vector3(-0.8,0.65,0),Vector3(1.35,1.3,1.25)],[Vector3(0.7,0.55,0.45),Vector3(1.15,1.1,1.1)],[Vector3(0.25,0.45,-0.85),Vector3(1.0,0.9,0.9)]]:
				body.add_child(_beveled_block("Sealed supply crate",data[0],data[1],_materials["wood"],false,0.075))
			body.add_child(_sack(Vector3(-0.15,1.55,0.15),Vector3(0.9,1.3,0.82)))
			body.add_child(_sack(Vector3(0.95,1.35,-0.45),Vector3(0.75,1.05,0.7)))
			body.add_child(_beveled_block("Royal seal strap",Vector3(-0.8,1.33,0),Vector3(1.42,0.08,0.25),_color_material(Color("8e2e2b"),0.55),false,0.018))
			shape.size = Vector3(3.4,2.8,3.2); collision.position = Vector3(0,1.2,0)
	collision.shape = shape
	body.add_child(collision)
	# Evidence remains visibly and physically present after inspection.  Register
	# its exact collision centre/half extents so later quest legs route around the
	# cart, track markers, camp supplies, and every other consumed clue instead of
	# relying on repeated CharacterBody impacts.  The current enabled destination
	# is selectively omitted by _route_blocker_candidates above.
	_route_footprints.append({
		"node":collision,
		"half_extents":Vector2(shape.size.x*0.5,shape.size.z*0.5),
		"enterable":false,
		"depth":shape.size.z,
		"quest_object":object,
	})

func _cart_wheel(position: Vector3) -> MeshInstance3D:
	var wheel := MeshInstance3D.new()
	wheel.name = "Iron-bound cart wheel"
	wheel.position = position
	wheel.rotation.z = PI * 0.5
	var mesh := TorusMesh.new()
	mesh.inner_radius = 0.72
	mesh.outer_radius = 0.94
	mesh.rings = 32
	mesh.ring_segments = 18
	mesh.material = _materials["dark_wood"]
	wheel.mesh = mesh
	return wheel

func _sack(position: Vector3, scale: Vector3) -> MeshInstance3D:
	var sack := MeshInstance3D.new()
	sack.name = "Provision sack"
	sack.position = position
	sack.scale = scale
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 28
	mesh.rings = 14
	mesh.material = _color_material(Color("89775c"), 0.96)
	sack.mesh = mesh
	return sack

func _dialogue_for(id: String) -> Array[String]:
	var lines := {
		"maud":["The north-road cart is three bells late. Find it before the village goes hungry.", "Bring back the supplies. What happens to the thieves will be your decision."],
		"osric":["The draft mare returned alone at dawn. Her left rein had been cut, not torn.", "Your coursers are saddled. Treat them calmly and they will carry you through any storm."],
		"elian":["I heard iron on iron past midnight—too far north to be my forge.", "Keep your shield high. Desperate men rarely fight fairly."],
		"agnes":["A warm fire and honest stew are waiting inside.", "Maud has not touched breakfast. That means trouble."],
		"rowan":["Alderwood remembers every careless footstep.", "Bandits use the ravine when they think the guard is watching the road."],
		"tomas":["Bread is four crowns. Rope is six. News is free if you buy both.", "Trade is quiet today; everyone is watching the north road."],
		"helena":["Rain brings feverroot to the surface. Gather only the red-tipped leaves.", "The forest is uneasy. Even the deer keep close to the farms."],
		"bren":["Kingsmead is under the Crown's peace.", "If you find the cart, mark the path. We will follow when the gate is secure."],
		"aelis":["The west field needs another hour before the rain.", "Those supplies carried seed grain. We cannot lose it."],
		"corin":["The mill wheel turns, but without grain it turns for nothing.", "I saw smoke east of the old ruin at first light."],
		"mira":["I weave for merchants, guards, and anyone who pays before winter.", "The missing canvas bears my blue edge-stitch. Look for it in the mud."],
		"alden":["River is high. Keep the horses to the middle of the bridge.", "No boat passed after moonrise. Whoever took the cart stayed on this bank."],
	}
	var selected: Array = lines.get(id, ["Good day, traveller."])
	var result: Array[String] = []
	for line in selected:
		result.append(str(line))
	return result

func _on_time_changed(hour: float) -> void:
	if not is_inside_tree() or not is_instance_valid(_sun) or not is_instance_valid(_environment):
		return
	var solar_phase := clampf(remap(hour,5.5,20.5,0.0,1.0),0.0,1.0)
	var daylight := clampf(sin(solar_phase*PI),0.06,1.0)
	var solar_elevation := lerpf(7.0,63.0,daylight)
	# DirectionalLight3D emits down local -Z. A negative X rotation therefore
	# points daylight toward the ground; the previous positive 66-degree midday
	# rotation sent the key upward and crushed every terrain/forest midtone.
	_sun.rotation_degrees = Vector3(-solar_elevation,lerpf(-58.0,82.0,solar_phase),0.0)
	_sun.light_energy = lerpf(0.03,0.52,daylight)
	_sun.light_color = Color("ffb36b").lerp(Color("fff4dc"), daylight)
	_environment.ambient_light_energy = lerpf(0.22,1.24,daylight)
	# Fade the static HDRI with the authored clock so its daylight horizon cannot
	# remain implausibly bright at night; reflected light and sun share the same
	# daylight envelope.
	_environment.background_energy_multiplier = lerpf(0.04,0.68,daylight)
	if _weather_nodes_can_follow_player():
		_anchor_local_weather(player.global_position)

func lighting_diagnostics() -> Dictionary:
	if not is_instance_valid(_sun) or not is_instance_valid(_environment):
		return {}
	var light_direction := -_sun.global_transform.basis.z.normalized()
	return {
		"hour":WorldClock.hour,
		"sun_energy":_sun.light_energy,
		"ambient_energy":_environment.ambient_light_energy,
		"background_energy":_environment.background_energy_multiplier,
		"sun_direction_y":light_direction.y,
		"ambient_color":_environment.ambient_light_color,
	}

func _process(delta: float) -> void:
	if not is_inside_tree():
		return
	_advance_surface_wetness(delta)
	_visibility_refresh_accumulator += delta
	if _visibility_refresh_accumulator < 0.25:
		return
	_visibility_refresh_accumulator = 0.0
	_refresh_distance_budgets(false)
	# Keep the local weather volumes centred on the player between clock ticks.
	if _weather_nodes_can_follow_player():
		_anchor_local_weather(player.global_position)

func _weather_nodes_can_follow_player() -> bool:
	return is_inside_tree() and is_instance_valid(player) and player.is_inside_tree() \
		and is_instance_valid(_rain) and _rain.is_inside_tree() \
		and is_instance_valid(_rain_splashes) and _rain_splashes.is_inside_tree()

func _anchor_local_weather(anchor: Vector3) -> void:
	# One shared anchor prevents the streak and impact volumes from drifting apart
	# when the player moves quickly or a deterministic capture stages the camera.
	# Splash Y follows the real local terrain rather than the world origin plane.
	if not _weather_nodes_can_follow_player():
		return
	# Most drops now complete their 0.84 s life around the visible ground instead
	# of falling beneath it, giving near/mid-depth density without extra systems.
	_rain.global_position = anchor+Vector3.UP*12.0
	_rain_splashes.global_position = Vector3(
		anchor.x,
		terrain_height(anchor.x,anchor.z)+RAIN_CONTACT_GROUND_OFFSET,
		anchor.z
	)

func _refresh_distance_budgets(force: bool) -> void:
	if not is_inside_tree() or not is_instance_valid(player) or not player.is_inside_tree():
		return
	var reveal_distance := 30.0 if _graphics_performance else 34.0
	var reveal_distance_squared := reveal_distance * reveal_distance
	for interior in _interior_roots:
		if not is_instance_valid(interior):
			continue
		var should_be_visible := interior.global_position.distance_squared_to(player.global_position) <= reveal_distance_squared
		if force or interior.visible != should_be_visible:
			interior.visible = should_be_visible

func _on_weather_changed(value: String) -> void:
	if not is_inside_tree() or not is_instance_valid(_environment):
		return
	_rain_weather_active = value == "rain"
	# Headless acceptance keeps particles off-tree to avoid a dummy-renderer
	# material error, but their production state must still track the weather.
	# Setting `emitting` on the typed placeholder is renderer-free and lets the
	# same state contract be verified without pretending a draw pass occurred.
	if is_instance_valid(_rain):
		_rain.emitting = _rain_weather_active
	if is_instance_valid(_rain_splashes):
		_rain_splashes.emitting = _rain_weather_active
	_wetness_target = 1.0 if value == "rain" else (0.32 if value == "overcast" else 0.0)
	if _wet_puddles and value == "rain":
		_wet_puddles.visible = true
	# Volumetric fog is a weather effect, not a permanent clear-sky tax. SSAO,
	# SSIL, PBR lighting, shadows, and distance fog remain active in clear weather.
	_environment.volumetric_fog_enabled = value != "clear"
	# Keep atmospheric depth without bleaching the wet PBR response into a white
	# veil at normal gameplay distances. Rain remains visibly denser than overcast.
	_environment.fog_density = 0.00118 if value == "rain" else (0.00086 if value == "overcast" else 0.00022)
	_environment.volumetric_fog_density = 0.00205 if value == "rain" else (0.00162 if value == "overcast" else 0.00072)
	GameFlow.show_notice("Rain reaches Kingsmead." if value == "rain" else ("Clouds gather over Alderwood." if value == "overcast" else "The weather clears."))

static func next_surface_wetness(current: float, target: float, delta: float) -> float:
	var rate := WETNESS_ACCUMULATION_RATE if target > current else WETNESS_DRYING_RATE
	return move_toward(current,clampf(target,0.0,1.0),maxf(0.0,delta)*rate)

func _advance_surface_wetness(delta: float) -> void:
	var next := next_surface_wetness(_surface_wetness,_wetness_target,delta)
	if is_equal_approx(next,_surface_wetness):
		return
	_surface_wetness = next
	if absf(_surface_wetness-_last_applied_wetness) >= WETNESS_EPSILON or is_equal_approx(_surface_wetness,_wetness_target):
		_apply_surface_wetness()

func _apply_surface_wetness() -> void:
	_last_applied_wetness = _surface_wetness
	for binding in _weather_material_bindings:
		var material := binding.get("material") as Material
		if material == null:
			continue
		var effective := _surface_wetness*float(binding.get("exposure",1.0))
		if material is ShaderMaterial:
			(material as ShaderMaterial).set_shader_parameter("wetness",effective)
		elif material is StandardMaterial3D:
			var standard := material as StandardMaterial3D
			var dry_roughness := float(binding.get("dry_roughness",standard.roughness))
			var dry_colour: Color = binding.get("dry_colour",standard.albedo_color)
			standard.roughness = lerpf(dry_roughness,maxf(0.26,dry_roughness*0.46),effective)
			standard.albedo_color = dry_colour.darkened(effective*0.15)
	if _wet_puddles:
		_wet_puddles.visible = _rain_weather_active or _surface_wetness > 0.10

func _register_weather_material(material: Material, exposure: float) -> void:
	if material == null:
		return
	for binding in _weather_material_bindings:
		if binding.get("material") == material:
			return
	var record := {"material":material,"exposure":clampf(exposure,0.0,1.0)}
	if material is StandardMaterial3D:
		record["dry_roughness"] = (material as StandardMaterial3D).roughness
		record["dry_colour"] = (material as StandardMaterial3D).albedo_color
	_weather_material_bindings.append(record)

func _weather_material_variant(material_key: String, base_material: Material, exposure: float) -> Material:
	var bucket := snappedf(clampf(exposure,0.0,1.0),0.05)
	var cache_key := "%s:%.2f" % [material_key,bucket]
	if _weather_material_cache.has(cache_key):
		return _weather_material_cache[cache_key]
	var material: Material = base_material
	if not is_equal_approx(bucket,1.0):
		material = base_material.duplicate(true) as Material
	material.resource_name = "%s weather exposure %.2f" % [material_key,bucket]
	_weather_material_cache[cache_key] = material
	_register_weather_material(material,bucket)
	return material

func _exit_tree() -> void:
	set_process(false)
	if WorldClock.time_changed.is_connected(_on_time_changed):
		WorldClock.time_changed.disconnect(_on_time_changed)
	if WorldClock.weather_changed.is_connected(_on_weather_changed):
		WorldClock.weather_changed.disconnect(_on_weather_changed)
	# The dummy-renderer particle placeholders are deliberately kept off-tree,
	# so normal child ownership cannot release their RenderingServer instances.
	# Free only this explicitly tracked headless pair; production particles remain
	# ordinary children and continue through Godot's normal tree teardown.
	if _headless_weather_placeholders:
		if is_instance_valid(_rain):
			_rain.free()
		if is_instance_valid(_rain_splashes):
			_rain_splashes.free()
		_rain = null
		_rain_splashes = null
		_headless_weather_placeholders = false

func _terrain_strip(node_name: String, start: Vector3, finish: Vector3, width: float, segments: int, material: Material, lift: float) -> Node3D:
	var body := Node3D.new()
	body.name = node_name
	var direction := (finish - start).normalized()
	var lateral := Vector3(-direction.z, 0.0, direction.x)
	var distance := start.distance_to(finish)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for index in segments:
		var t0 := float(index) / segments
		var t1 := float(index + 1) / segments
		var center0 := start.lerp(finish, t0)
		var center1 := start.lerp(finish, t1)
		var width0 := width * (0.5 + sin(t0 * 19.0) * 0.018 + sin(t0 * 47.0) * 0.012)
		var width1 := width * (0.5 + sin(t1 * 19.0) * 0.018 + sin(t1 * 47.0) * 0.012)
		var left0 := center0 + lateral * width0
		var right0 := center0 - lateral * width0
		var left1 := center1 + lateral * width1
		var right1 := center1 - lateral * width1
		left0.y = terrain_height(left0.x, left0.z) + lift
		right0.y = terrain_height(right0.x, right0.z) + lift
		left1.y = terrain_height(left1.x, left1.z) + lift
		right1.y = terrain_height(right1.x, right1.z) + lift
		var v0 := t0 * distance * 0.18
		var v1 := t1 * distance * 0.18
		_add_strip_triangle(surface, left0, right0, right1, Vector2(0,v0), Vector2(1.0,v0), Vector2(1.0,v1))
		_add_strip_triangle(surface, left0, right1, left1, Vector2(0,v0), Vector2(1.0,v1), Vector2(0,v1))
	surface.generate_tangents()
	var mesh := surface.commit()
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = mesh
	mesh_instance.material_override = material
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mesh_instance)
	# The analytic terrain already owns continuous collision. An open, slightly
	# lifted trail trimesh turns its lateral edge into an invisible vertical wall
	# for wide horse bodies, so trail strips are deliberately visual-only just like
	# the production travelled-road surfaces below.
	return body

func _build_travelled_road(node_name: String, control_points: Array, half_width: float, subdivisions: int, material: Material, seed: int) -> StaticBody3D:
	var road := StaticBody3D.new()
	road.name = "%s crowned travelled corridor" % node_name
	var samples := _sample_road_curve(control_points,subdivisions)
	var shoulder_mesh := _road_profile_mesh(samples,half_width+3.05,true,float(seed%97)*0.073)
	var shoulder := MeshInstance3D.new()
	shoulder.name = "%s broken verge and drainage" % node_name
	shoulder.mesh = shoulder_mesh
	shoulder.material_override = _materials["road_shoulder"]
	shoulder.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	road.add_child(shoulder)
	var travelled_mesh := _road_profile_mesh(samples,half_width,false,float(seed%131)*0.051)
	var travelled := MeshInstance3D.new()
	travelled.name = "%s crowned wheel-rutted surface" % node_name
	travelled.mesh = travelled_mesh
	travelled.material_override = material
	travelled.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	road.add_child(travelled)
	# Terrain collision already follows the same analytic height function. Do not
	# add an overlapping open concave road collision: CharacterBody3D treats its
	# lateral boundary as a wall and cannot step from the green onto the road.
	_add_road_verge_stones(road,samples,half_width,seed)
	return road

func _sample_road_curve(control_points: Array, subdivisions: int) -> Array[Vector3]:
	var samples: Array[Vector3] = []
	if control_points.size() < 2:
		return samples
	for segment in control_points.size()-1:
		var p0: Vector3 = control_points[maxi(0,segment-1)]
		var p1: Vector3 = control_points[segment]
		var p2: Vector3 = control_points[segment+1]
		var p3: Vector3 = control_points[mini(control_points.size()-1,segment+2)]
		for step_index in subdivisions:
			var t := float(step_index)/float(subdivisions)
			var t2 := t*t
			var t3 := t2*t
			var sample := 0.5*((2.0*p1)+(-p0+p2)*t+(2.0*p0-5.0*p1+4.0*p2-p3)*t2+(-p0+3.0*p1-3.0*p2+p3)*t3)
			sample.y = 0.0
			samples.append(sample)
	var finish: Vector3 = control_points[-1]
	finish.y = 0.0
	samples.append(finish)
	return samples

func _road_profile_mesh(samples: Array[Vector3], base_half_width: float, shoulder: bool, phase: float) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cross_samples: Array = (
		[-1.0,-0.78,-0.63,-0.49,0.0,0.49,0.63,0.78,1.0]
		if shoulder else
		[-1.0,-0.72,-0.54,-0.44,-0.29,0.0,0.29,0.44,0.54,0.72,1.0]
	)
	var rings: Array = []
	var distances: Array[float] = []
	var distance := 0.0
	for ring_index in samples.size():
		if ring_index > 0:
			distance += samples[ring_index].distance_to(samples[ring_index-1])
		distances.append(distance)
		var previous: Vector3 = samples[maxi(0,ring_index-1)]
		var following: Vector3 = samples[mini(samples.size()-1,ring_index+1)]
		var tangent := (following-previous).normalized()
		var lateral := Vector3(-tangent.z,0,tangent.x).normalized()
		var along_noise := sin(distance*0.129+phase)+sin(distance*0.337+phase*1.91)*0.34
		var width := base_half_width*(1.0+along_noise*(0.030 if shoulder else 0.017))
		var center_wander := lateral*sin(distance*0.081+phase*0.77)*(0.20 if shoulder else 0.08)
		var ring: Array[Vector3] = []
		for normalized_offset in cross_samples:
			var cross_offset := float(normalized_offset)
			var position: Vector3 = samples[ring_index]+center_wander+lateral*cross_offset*width
			var absolute_offset := absf(cross_offset)
			var relief := 0.0
			if shoulder:
				var drainage := exp(-pow((absolute_offset-0.76)/0.095,2.0))*0.135
				var verge_bulge := exp(-pow((absolute_offset-0.58)/0.16,2.0))*0.032
				relief = 0.022+verge_bulge-drainage-0.012*pow(absolute_offset,3.0)
			else:
				var crown := 0.096*(1.0-pow(absolute_offset,1.45))
				var rut := exp(-pow((absolute_offset-0.44)/0.075,2.0))*0.082
				var packed_irregularity := sin(distance*0.46+normalized_offset*7.1+phase)*0.006
				relief = 0.052+crown-rut-0.018*pow(absolute_offset,4.0)+packed_irregularity
				# Both spline corridors share one stable height through the market crossing,
				# preventing overlapping concave collisions from forming a tiny step.
				var intersection_weight := (1.0-smoothstep(5.0,12.0,absf(position.x)))*(1.0-smoothstep(5.0,12.0,absf(position.z-4.0)))
				relief = lerpf(relief,0.135,intersection_weight)
			position.y = terrain_height(position.x,position.z)+relief
			ring.append(position)
		rings.append(ring)

	var normals: Array = []
	for ring_index in rings.size():
		var normal_ring: Array[Vector3] = []
		for cross_index in cross_samples.size():
			var cross_previous: Vector3 = rings[ring_index][maxi(0,cross_index-1)]
			var cross_following: Vector3 = rings[ring_index][mini(cross_samples.size()-1,cross_index+1)]
			var along_previous: Vector3 = rings[maxi(0,ring_index-1)][cross_index]
			var along_following: Vector3 = rings[mini(rings.size()-1,ring_index+1)][cross_index]
			var cross_vector := (cross_following-cross_previous).normalized()
			var along_vector := (along_following-along_previous).normalized()
			var normal := cross_vector.cross(along_vector).normalized()
			if normal.y < 0.0:
				normal = -normal
			normal_ring.append(normal)
		normals.append(normal_ring)

	for ring_index in rings.size()-1:
		for cross_index in cross_samples.size()-1:
			var uv_a := Vector2((cross_samples[cross_index]+1.0)*0.5,distances[ring_index]*0.18)
			var uv_b := Vector2((cross_samples[cross_index+1]+1.0)*0.5,distances[ring_index]*0.18)
			var uv_c := Vector2((cross_samples[cross_index+1]+1.0)*0.5,distances[ring_index+1]*0.18)
			var uv_d := Vector2((cross_samples[cross_index]+1.0)*0.5,distances[ring_index+1]*0.18)
			_add_road_triangle(surface,rings[ring_index][cross_index],rings[ring_index][cross_index+1],rings[ring_index+1][cross_index+1],normals[ring_index][cross_index],normals[ring_index][cross_index+1],normals[ring_index+1][cross_index+1],uv_a,uv_b,uv_c)
			_add_road_triangle(surface,rings[ring_index][cross_index],rings[ring_index+1][cross_index+1],rings[ring_index+1][cross_index],normals[ring_index][cross_index],normals[ring_index+1][cross_index+1],normals[ring_index+1][cross_index],uv_a,uv_c,uv_d)
	surface.generate_tangents()
	return surface.commit()

func _add_road_triangle(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, normal_a: Vector3, normal_b: Vector3, normal_c: Vector3, uv_a: Vector2, uv_b: Vector2, uv_c: Vector2) -> void:
	for data in [[a,normal_a,uv_a],[b,normal_b,uv_b],[c,normal_c,uv_c]]:
		surface.set_normal(data[1])
		surface.set_uv(data[2])
		surface.add_vertex(data[0])

func _add_road_verge_stones(parent: Node3D, samples: Array[Vector3], half_width: float, seed: int) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = seed
	var transforms: Array[Transform3D] = []
	for sample_index in range(2,samples.size()-2,3):
		var tangent := (samples[sample_index+1]-samples[sample_index-1]).normalized()
		var lateral := Vector3(-tangent.z,0,tangent.x).normalized()
		for side in [-1.0,1.0]:
			if random.randf() < 0.24:
				continue
			var position: Vector3 = samples[sample_index]+lateral*float(side)*(half_width+random.randf_range(1.65,2.82))
			position.x += random.randf_range(-0.36,0.36)
			position.z += random.randf_range(-0.36,0.36)
			position.y = terrain_height(position.x,position.z)+random.randf_range(0.065,0.13)
			var basis := Basis(Vector3.UP,random.randf_range(0.0,TAU)).scaled(Vector3(random.randf_range(0.66,1.45),random.randf_range(0.48,0.86),random.randf_range(0.7,1.35)))
			transforms.append(Transform3D(basis,position))
	if transforms.is_empty():
		return
	var mesh := _chamfered_block_mesh(Vector3(0.48,0.30,0.39),0.095)
	mesh.surface_set_material(0,_materials["stone"])
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	multimesh.instance_count = transforms.size()
	for index in transforms.size():
		multimesh.set_instance_transform(index,transforms[index])
	var stones := MultiMeshInstance3D.new()
	stones.name = "Half-buried instanced drainage stones"
	stones.multimesh = multimesh
	stones.visibility_range_end = 68.0
	stones.visibility_range_end_margin = 8.0
	stones.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(stones)

func _add_strip_triangle(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, uv_a: Vector2, uv_b: Vector2, uv_c: Vector2) -> void:
	for data in [[a,uv_a], [b,uv_b], [c,uv_c]]:
		var vertex: Vector3 = data[0]
		surface.set_uv(data[1])
		surface.set_normal(_terrain_normal(vertex.x, vertex.z))
		surface.add_vertex(vertex)

func _water_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

uniform vec4 shallow_color : source_color = vec4(0.12, 0.30, 0.29, 0.86);
uniform vec4 deep_color : source_color = vec4(0.025, 0.105, 0.14, 0.92);

void vertex() {
	float broad = sin(VERTEX.z * 0.18 + TIME * 0.72) * 0.055;
	float ripple = sin(VERTEX.x * 0.72 - TIME * 1.15 + VERTEX.z * 0.09) * 0.024;
	VERTEX.y += broad + ripple;
}

void fragment() {
	float wave_x = sin(UV.y * 74.0 + TIME * 1.3) * 0.5 + 0.5;
	float wave_z = sin(UV.x * 39.0 - TIME * 0.9 + UV.y * 21.0) * 0.5 + 0.5;
	float wave = wave_x * 0.55 + wave_z * 0.45;
	ALBEDO = mix(deep_color.rgb, shallow_color.rgb, 0.28 + wave * 0.24);
	ROUGHNESS = 0.14 + wave * 0.08;
	METALLIC = 0.08;
	SPECULAR = 0.9;
	ALPHA = mix(deep_color.a, shallow_color.a, wave);
	NORMAL = normalize(NORMAL + vec3((wave_x - 0.5) * 0.16, 0.0, (wave_z - 0.5) * 0.16));
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	return material

func _build_river_details() -> void:
	var reeds := MultiMeshInstance3D.new()
	reeds.name = "Alder river reeds"
	var reed_mesh := CylinderMesh.new()
	reed_mesh.top_radius = 0.018
	reed_mesh.bottom_radius = 0.035
	reed_mesh.height = 1.25
	reed_mesh.radial_segments = 10
	reed_mesh.material = _materials["leaf_light"]
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = reed_mesh
	multimesh.instance_count = 196
	var random := RandomNumberGenerator.new()
	random.seed = 77124
	for index in multimesh.instance_count:
		var bank_x := -72.8 if index % 2 == 0 else -99.2
		var z := random.randf_range(-275.0, 275.0)
		var x := bank_x + random.randf_range(-1.8, 1.8)
		var y := maxf(-1.95, terrain_height(x, z)) + 0.55
		var basis := Basis(Vector3.UP, random.randf_range(0.0, TAU)).scaled(Vector3(random.randf_range(0.75,1.25), random.randf_range(0.7,1.35), random.randf_range(0.75,1.25)))
		multimesh.set_instance_transform(index, Transform3D(basis, Vector3(x, y, z)))
	reeds.multimesh = multimesh
	reeds.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_river_reeds_instance = reeds
	add_child(reeds)

func _build_ground_cover() -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Short irregular clumps add close parallax without the former field of
	# 18,000 tall spike crosses; the scanned PBR grass remains continuous below.
	for angle in [0.0, PI/3.0, PI*2.0/3.0]:
		var right := Vector3(cos(angle),0,sin(angle)) * 0.021
		var forward := Vector3(-sin(angle),0,cos(angle)) * 0.014
		var left_base := -right
		var right_base := right
		var shoulder_left := left_base * 0.62 + Vector3(0,0.085,0)
		var shoulder_right := right_base * 0.62 + Vector3(0,0.085,0)
		var tip := forward + Vector3(0,0.125,0)
		for vertex in [left_base,right_base,shoulder_right, left_base,shoulder_right,shoulder_left, shoulder_left,shoulder_right,tip]:
			surface.set_uv(Vector2(vertex.x + 0.5, vertex.y))
			surface.add_vertex(vertex)
	surface.generate_normals()
	var blade_mesh := surface.commit()
	var grass_material := StandardMaterial3D.new()
	grass_material.albedo_color = Color("3d512f")
	grass_material.roughness = 0.96
	grass_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	blade_mesh.surface_set_material(0, grass_material)
	var transforms: Array[Transform3D] = []
	var random := RandomNumberGenerator.new()
	random.seed = 918273
	var attempts := 0
	while transforms.size() < 7600 and attempts < 32000:
		attempts += 1
		var angle := random.randf_range(0.0,TAU)
		var radius := sqrt(random.randf_range(0.04,1.0)) * 118.0
		var x := cos(angle)*radius
		var z := sin(angle)*radius
		if not _ground_cover_clear(x,z):
			continue
		var scale_value := random.randf_range(0.62,1.12)
		var basis := Basis(Vector3.UP,random.randf_range(0.0,TAU)).scaled(Vector3(scale_value,random.randf_range(0.72,1.18),scale_value))
		transforms.append(Transform3D(basis,Vector3(x,terrain_height(x,z)+0.035,z)))
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = blade_mesh
	multimesh.instance_count = transforms.size()
	for index in transforms.size():
		multimesh.set_instance_transform(index,transforms[index])
	var grass := MultiMeshInstance3D.new()
	grass.name = "Kingsmead meadow ground cover"
	grass.multimesh = multimesh
	grass.visibility_range_end = 105.0
	grass.visibility_range_end_margin = 8.0
	grass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ground_cover_instance = grass
	add_child(grass)

func _ground_cover_clear(x: float, z: float) -> bool:
	if absf(x) < 5.3 or absf(z-4.0) < 5.6 or absf(x+86.0) < 16.0:
		return false
	var point := Vector2(x,z)
	for path_data in _plot_path_clearances:
		var start_3d: Vector3 = path_data[0]
		var finish_3d: Vector3 = path_data[1]
		var half_width := float(path_data[2])*0.72
		if _distance_to_segment_2d(point,Vector2(start_3d.x,start_3d.z),Vector2(finish_3d.x,finish_3d.z)) <= half_width:
			return false
	for data in [
		[Vector2(-24,-18),Vector2(18,14)], [Vector2(24,-16),Vector2(14,12)],
		[Vector2(-45,31),Vector2(16,13)], [Vector2(41,28),Vector2(20,14)],
		[Vector2(15,34),Vector2(13,11)], [Vector2(-49,-9),Vector2(13,11)],
		[Vector2(48,-8),Vector2(14,12)], [Vector2(-7,-43),Vector2(15,12)],
		[Vector2(-63,48),Vector2(12,10)], [Vector2(63,44),Vector2(16,13)],
		[Vector2(57,-36),Vector2(12,10)], [Vector2(-46,-48),Vector2(15,12)],
	]:
		var center: Vector2 = data[0]
		var size: Vector2 = data[1]
		if absf(x-center.x) < size.x*0.5 and absf(z-center.y) < size.y*0.5:
			return false
	return true

func _distance_to_segment_2d(point: Vector2, start: Vector2, finish: Vector2) -> float:
	var segment := finish-start
	var length_squared := segment.length_squared()
	if length_squared <= 0.0001:
		return point.distance_to(start)
	var along := clampf((point-start).dot(segment)/length_squared,0.0,1.0)
	return point.distance_to(start+segment*along)

func _road_surface_material(asset_id: String, tint: Color) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode blend_mix, depth_prepass_alpha, cull_back, diffuse_burley, specular_schlick_ggx;
uniform sampler2D surface_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surface_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D surface_roughness : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 tint : source_color = vec4(0.5,0.4,0.28,1.0);
uniform float wetness : hint_range(0.0,1.0) = 0.0;
uniform float rut_strength : hint_range(0.0,1.0) = 0.5;
void fragment() {
	vec2 surface_uv = vec2(UV.x*2.8,UV.y);
	vec3 source = texture(surface_albedo,surface_uv).rgb;
	float detail = dot(pow(max(source,vec3(0.015)),vec3(0.55)),vec3(0.333));
	vec3 contrasted = pow(max(source,vec3(0.01)),vec3(0.72));
	float across = clamp(UV.x,0.0,1.0);
	float rut_wander = sin(UV.y*0.37+sin(UV.y*0.11)*1.7)*0.012;
	float rut_distance = min(abs(across-(0.28+rut_wander)),abs(across-(0.72+rut_wander)));
	float wheel_rut = 1.0-smoothstep(0.025,0.105,rut_distance);
	float packed_soil = sin(UV.y*2.7+sin(UV.x*4.1))*0.5+0.5;
	float shallow_basin = smoothstep(0.64,0.91,sin(UV.y*4.3+sin(UV.x*10.7))*sin(UV.y*1.31-UV.x*8.6)*0.5+0.5);
	vec3 textured_base = mix(tint.rgb,contrasted,0.40)*(0.74+detail*0.42+packed_soil*0.07);
	ALBEDO = max(clamp(textured_base,vec3(0.0),vec3(1.0)),tint.rgb*0.54);
	ALBEDO *= 1.0-wheel_rut*0.20*rut_strength;
	NORMAL_MAP = texture(surface_normal,surface_uv).rgb;
	NORMAL_MAP_DEPTH = 1.12;
	float dry_roughness = max(0.72,texture(surface_roughness,surface_uv).r-wheel_rut*0.08*rut_strength);
	float standing_water = wetness*clamp(wheel_rut*rut_strength+shallow_basin*0.34*rut_strength,0.0,1.0);
	ROUGHNESS = mix(dry_roughness,0.14,wetness);
	ROUGHNESS = mix(ROUGHNESS,0.065,standing_water);
	SPECULAR = mix(0.28,0.92,wetness);
	SPECULAR = mix(SPECULAR,0.98,standing_water);
	ALBEDO *= 1.0-wetness*0.22-standing_water*0.06;
	float edge = smoothstep(0.015,0.19,UV.x)*smoothstep(0.015,0.19,1.0-UV.x);
	float broken_edge = 0.86+0.14*sin(UV.y*9.7+sin(UV.y*2.1)*4.0);
	ALPHA = smoothstep(0.12,0.72,edge*broken_edge);
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	var root := "res://assets/materials/%s/" % asset_id
	material.set_shader_parameter("surface_albedo",load(root+"diff.png"))
	material.set_shader_parameter("surface_normal",load(root+"nor_gl.png"))
	material.set_shader_parameter("surface_roughness",load(root+"rough.png"))
	material.set_shader_parameter("tint",tint)
	return material

func _pbr_material(asset_id: String, scale: Vector3) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.uv1_scale = scale
	material.uv1_triplanar = true
	material.uv1_world_triplanar = true
	material.uv1_triplanar_sharpness = 8.0
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var root := "res://assets/materials/%s/" % asset_id
	var albedo_path := _first_existing([root + "diff.png", root + "diff.jpg"])
	var normal_path := _first_existing([root + "nor_gl.png", root + "nor_gl.jpg"])
	var rough_path := _first_existing([root + "rough.png", root + "rough.jpg"])
	if albedo_path:
		material.albedo_texture = load(albedo_path)
	else:
		material.albedo_color = Color("6d7154")
	if normal_path:
		material.normal_enabled = true
		material.normal_texture = load(normal_path)
		material.normal_scale = 1.0
	if rough_path:
		material.roughness_texture = load(rough_path)
		material.roughness = 1.0
	else:
		material.roughness = 0.85
	return material

func _facade_pbr_material(base: Material, uv_repeat: float, tint: Color) -> StandardMaterial3D:
	var material := base.duplicate(true) as StandardMaterial3D
	material.resource_name = "shared UV facade PBR"
	material.uv1_triplanar = false
	material.uv1_world_triplanar = false
	material.uv1_scale = Vector3.ONE*uv_repeat
	material.albedo_color = tint
	material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	material.cull_mode = BaseMaterial3D.CULL_BACK
	if material.normal_enabled:
		material.normal_scale = minf(material.normal_scale,0.82)
	return material

func _terrain_blend_material() -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D grass_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_roughness : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D forest_roughness : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mud_roughness : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float wetness : hint_range(0.0,1.0) = 0.0;

varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 tiled_uv = UV;
	float radial = length(world_position.xz);
	float forest_noise = sin(world_position.x * 0.047) * cos(world_position.z * 0.039) * 0.5 + 0.5;
	float forest_weight = smoothstep(72.0, 138.0, radial) * smoothstep(0.22, 0.78, forest_noise);
	float river_distance = abs(world_position.x + 86.0);
	float bank_weight = (1.0 - smoothstep(3.5, 11.0, abs(river_distance - 14.0))) * 0.82;
	float north_track = (1.0 - smoothstep(4.0, 12.0, abs(world_position.x))) * smoothstep(72.0, 112.0, radial) * 0.38;
	// Carry compacted earth underneath the alpha-feathered road meshes. This
	// broad, low-strength substrate removes the former grey-ribbon-on-green seam
	// while preserving the authored crown, ruts and cobble surface above it.
	float village_extent = 1.0-smoothstep(68.0,84.0,abs(world_position.x));
	float village_street = (1.0-smoothstep(5.2,11.5,abs(world_position.z-4.0)))*village_extent*0.54;
	float village_crossroad = (1.0-smoothstep(5.0,10.5,abs(world_position.x)))*(1.0-smoothstep(62.0,82.0,abs(world_position.z)))*0.38;
	float mud_weight = clamp(max(max(bank_weight, north_track),max(village_street,village_crossroad)), 0.0, 0.88);

	// Sample only layers that contribute at this fragment. Kingsmead's centre is
	// pure grass, so unconditional forest and mud reads wasted six texture fetches
	// per pixel while producing exactly zero visual contribution.
	vec3 grass_source = texture(grass_albedo,tiled_uv).rgb;
	// Preserve the scan response. The former gamma lift and 1.14 gain pushed its
	// ochre channels into mustard yellow under direct daylight.
	vec3 grass_tint = vec3(0.78,0.91,0.88);
	vec3 ground = clamp(mix(grass_source,grass_source*grass_tint,0.58)*0.94,vec3(0.012),vec3(0.78));
	vec3 ground_n = texture(grass_normal, tiled_uv).rgb;
	float dry_roughness = texture(grass_roughness, tiled_uv).r;
	if (forest_weight > 0.001) {
		vec2 forest_uv = tiled_uv * 1.08;
		vec3 forest = clamp(pow(texture(forest_albedo, forest_uv).rgb,vec3(0.86))*1.08,vec3(0.0),vec3(1.0));
		ground = mix(ground, forest, forest_weight);
		ground_n = mix(ground_n, texture(forest_normal, forest_uv).rgb, forest_weight);
		dry_roughness = mix(dry_roughness, texture(forest_roughness, forest_uv).r, forest_weight);
	}
	if (mud_weight > 0.001) {
		vec2 mud_uv = tiled_uv * 0.92;
		vec3 mud = clamp(pow(texture(mud_albedo, mud_uv).rgb,vec3(0.9))*1.08,vec3(0.0),vec3(1.0));
		ground = mix(ground, mud, mud_weight);
		ground_n = mix(ground_n, texture(mud_normal, mud_uv).rgb, mud_weight);
		dry_roughness = mix(dry_roughness, texture(mud_roughness, mud_uv).r, mud_weight);
	}
	float drainage_noise = sin(world_position.x*0.39+sin(world_position.z*0.17)*1.8)*sin(world_position.z*0.31);
	float pooled_water = wetness*mud_weight*smoothstep(0.42,0.93,drainage_noise*0.5+0.5);
	ALBEDO = ground*(1.0-wetness*0.21-pooled_water*0.055);
	NORMAL_MAP = ground_n;
	NORMAL_MAP_DEPTH = 0.72;
	ROUGHNESS = mix(dry_roughness,0.18,wetness);
	ROUGHNESS = mix(ROUGHNESS,0.085,pooled_water);
	SPECULAR = mix(0.28,0.88,wetness);
	SPECULAR = mix(SPECULAR,0.96,pooled_water);
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("grass_albedo", load("res://assets/materials/aerial_grass_rock/diff.png"))
	material.set_shader_parameter("grass_normal", load("res://assets/materials/aerial_grass_rock/nor_gl.png"))
	material.set_shader_parameter("grass_roughness", load("res://assets/materials/aerial_grass_rock/rough.png"))
	material.set_shader_parameter("forest_albedo", load("res://assets/materials/forest_ground_04/diff.png"))
	material.set_shader_parameter("forest_normal", load("res://assets/materials/forest_ground_04/nor_gl.png"))
	material.set_shader_parameter("forest_roughness", load("res://assets/materials/forest_ground_04/rough.png"))
	material.set_shader_parameter("mud_albedo", load("res://assets/materials/muddy_tracks/diff.png"))
	material.set_shader_parameter("mud_normal", load("res://assets/materials/muddy_tracks/nor_gl.png"))
	material.set_shader_parameter("mud_roughness", load("res://assets/materials/muddy_tracks/rough.png"))
	return material

func _color_material(color: Color, roughness: float, metallic := 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = roughness
	material.metallic = metallic
	return material

func _tinted_material(base: Material, tint: Color) -> StandardMaterial3D:
	var material := base.duplicate(true) as StandardMaterial3D
	material.albedo_color = tint
	return material

func _lathed_profile_mesh(profile: Array, radial_segments: int) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for ring_index in profile.size()-1:
		var current: Vector2 = profile[ring_index]
		var next: Vector2 = profile[ring_index+1]
		for segment in radial_segments:
			var angle0 := TAU*segment/radial_segments
			var angle1 := TAU*(segment+1)/radial_segments
			var a := Vector3(cos(angle0)*current.x,current.y,sin(angle0)*current.x)
			var b := Vector3(cos(angle1)*current.x,current.y,sin(angle1)*current.x)
			var c := Vector3(cos(angle1)*next.x,next.y,sin(angle1)*next.x)
			var d := Vector3(cos(angle0)*next.x,next.y,sin(angle0)*next.x)
			for data in [[a,Vector2(float(segment)/radial_segments,float(ring_index)/profile.size())],
				[b,Vector2(float(segment+1)/radial_segments,float(ring_index)/profile.size())],
				[c,Vector2(float(segment+1)/radial_segments,float(ring_index+1)/profile.size())],
				[a,Vector2(float(segment)/radial_segments,float(ring_index)/profile.size())],
				[c,Vector2(float(segment+1)/radial_segments,float(ring_index+1)/profile.size())],
				[d,Vector2(float(segment)/radial_segments,float(ring_index+1)/profile.size())]]:
				surface.set_uv(data[1])
				surface.add_vertex(data[0])
	surface.generate_normals()
	surface.generate_tangents()
	return surface.commit()

func _beveled_block(node_name: String, position: Vector3, size: Vector3, material: Material, collision_enabled: bool, bevel := 0.055) -> Node3D:
	# Visible beams, planks, masonry and furniture use a true chamfered mesh.
	# This replaces the previous one-BoxMesh-fits-all art factory while retaining
	# simple invisible box collisions for stable physics and navigation.
	var root: Node3D = StaticBody3D.new() if collision_enabled else Node3D.new()
	root.name = node_name
	root.position = position
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.mesh = _chamfered_block_mesh(size, bevel)
	mesh_instance.material_override = material
	# Sub-centimetre trim, straps, and narrow furniture slats retain their lit
	# silhouette but no longer multiply draw calls across both shadow splits.
	# Larger beams, masonry, furniture, and structure masses still cast shadows.
	var volume := size.x * size.y * size.z
	mesh_instance.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if volume < 0.04 else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	)
	var longest_axis := maxf(size.x, maxf(size.y, size.z))
	if longest_axis < 0.55:
		mesh_instance.visibility_range_end = 48.0
	elif longest_axis < 1.6:
		mesh_instance.visibility_range_end = 82.0
	elif longest_axis < 3.2:
		mesh_instance.visibility_range_end = 125.0
	root.add_child(mesh_instance)
	if collision_enabled:
		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		collision.shape = shape
		root.add_child(collision)
	return root

func _chamfered_block_mesh(size: Vector3, requested_bevel: float) -> ArrayMesh:
	var h := size * 0.5
	var bevel := minf(requested_bevel, minf(h.x, minf(h.y, h.z)) * 0.42)
	bevel = maxf(bevel, 0.004)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Six broad faces.
	for sx in [-1.0, 1.0]:
		_emit_chamfer_quad(surface,
			Vector3(sx*h.x,-h.y+bevel,-h.z+bevel), Vector3(sx*h.x,h.y-bevel,-h.z+bevel),
			Vector3(sx*h.x,h.y-bevel,h.z-bevel), Vector3(sx*h.x,-h.y+bevel,h.z-bevel), Vector3(sx,0,0))
	for sy in [-1.0, 1.0]:
		_emit_chamfer_quad(surface,
			Vector3(-h.x+bevel,sy*h.y,-h.z+bevel), Vector3(h.x-bevel,sy*h.y,-h.z+bevel),
			Vector3(h.x-bevel,sy*h.y,h.z-bevel), Vector3(-h.x+bevel,sy*h.y,h.z-bevel), Vector3(0,sy,0))
	for sz in [-1.0, 1.0]:
		_emit_chamfer_quad(surface,
			Vector3(-h.x+bevel,-h.y+bevel,sz*h.z), Vector3(h.x-bevel,-h.y+bevel,sz*h.z),
			Vector3(h.x-bevel,h.y-bevel,sz*h.z), Vector3(-h.x+bevel,h.y-bevel,sz*h.z), Vector3(0,0,sz))
	# Twelve softened edges.
	for sy in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_emit_chamfer_quad(surface,
				Vector3(-h.x+bevel,sy*h.y,sz*(h.z-bevel)), Vector3(h.x-bevel,sy*h.y,sz*(h.z-bevel)),
				Vector3(h.x-bevel,sy*(h.y-bevel),sz*h.z), Vector3(-h.x+bevel,sy*(h.y-bevel),sz*h.z), Vector3(0,sy,sz).normalized())
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_emit_chamfer_quad(surface,
				Vector3(sx*h.x,-h.y+bevel,sz*(h.z-bevel)), Vector3(sx*h.x,h.y-bevel,sz*(h.z-bevel)),
				Vector3(sx*(h.x-bevel),h.y-bevel,sz*h.z), Vector3(sx*(h.x-bevel),-h.y+bevel,sz*h.z), Vector3(sx,0,sz).normalized())
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			_emit_chamfer_quad(surface,
				Vector3(sx*h.x,sy*(h.y-bevel),-h.z+bevel), Vector3(sx*h.x,sy*(h.y-bevel),h.z-bevel),
				Vector3(sx*(h.x-bevel),sy*h.y,h.z-bevel), Vector3(sx*(h.x-bevel),sy*h.y,-h.z+bevel), Vector3(sx,sy,0).normalized())
	# Eight small corner facets remove the computer-perfect cuboid highlight.
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				_emit_chamfer_triangle(surface,
					Vector3(sx*h.x,sy*(h.y-bevel),sz*(h.z-bevel)),
					Vector3(sx*(h.x-bevel),sy*h.y,sz*(h.z-bevel)),
					Vector3(sx*(h.x-bevel),sy*(h.y-bevel),sz*h.z), Vector3(sx,sy,sz).normalized())
	return surface.commit()

func _emit_chamfer_quad(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, outward: Vector3) -> void:
	_emit_chamfer_triangle(surface,a,b,c,outward)
	_emit_chamfer_triangle(surface,a,c,d,outward)

func _emit_chamfer_triangle(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, outward: Vector3) -> void:
	var second := b
	var third := c
	if (b-a).cross(c-a).dot(outward) < 0.0:
		second = c
		third = b
	for vertex in [a,second,third]:
		surface.set_normal(outward)
		surface.set_uv(Vector2(vertex.x,vertex.z)*0.35)
		surface.add_vertex(vertex)

func _mesh_plane(node_name: String, position: Vector3, size: Vector2, material: Material) -> MeshInstance3D:
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = node_name
	mesh_instance.position = position
	var mesh := PlaneMesh.new()
	mesh.size = size
	mesh.subdivide_width = 24
	mesh.subdivide_depth = 64
	mesh.material = material
	mesh_instance.mesh = mesh
	return mesh_instance

func _first_existing(paths: Array[String]) -> String:
	for path in paths:
		if ResourceLoader.exists(path):
			return path
	return ""

func _vec3_to_array(value: Vector3) -> Array[float]:
	return [value.x, value.y, value.z]

func _array_to_vec3(value: Array, fallback: Vector3) -> Vector3:
	return Vector3(float(value[0]), float(value[1]), float(value[2])) if value.size() == 3 else fallback
