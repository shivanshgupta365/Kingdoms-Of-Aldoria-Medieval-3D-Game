extends Node

const ADVENTURE_MODE := 0
const FREE_ROAM_MODE := 1
const BRIDGE_DECK_MIN_Y := 0.52
const QUEST_OBJECT_SPECS := [
	["Abandoned Supply Cart", "cart_inspected", Vector2(-3.0, -78.0)],
	["Cut Cart Harness", "harness_examined", Vector2(-9.0, -83.0)],
	["Spilled Grain Trail", "grain_trail_found", Vector2(11.0, -88.0)],
	["Torn Loomcloth", "loomcloth_scrap_found", Vector2(-34.0, -69.0)],
	["Rowan Trail Fork", "trail_fork_examined", Vector2(25.0, -94.0)],
	["Broken Bridle Sign", "broken_bridle_found", Vector2(36.0, -101.0)],
	["Alderwood Tracks", "tracks_followed", Vector2(47.0, -105.0)],
	["Cold Raider Fire", "ruin_fire_examined", Vector2(122.0, -78.0)],
	["Stolen Cart Manifest", "stolen_manifest_found", Vector2(140.0, -78.0)],
	["Alderwatch Signal Chart", "signal_chart_found", Vector2(208.0, -182.0)],
	["Abandoned River Landing", "river_landing_searched", Vector2(-104.0, -168.0)],
	["West Camp Overlook", "west_overlook_scouted", Vector2(62.0, -119.0)],
	["East Camp Overlook", "east_overlook_scouted", Vector2(125.0, -110.0)],
	["Bandit Ledger", "camp_ledger_read", Vector2(87.0, -141.0)],
	["Empty Medicine Cache", "medicine_cache_examined", Vector2(99.0, -136.0)],
	["Stolen Supplies", "supplies_recovered", Vector2(96.0, -139.0)],
]

var failures: Array[String] = []
var flow: Node
var quest: Node
var save: Node
var critical_gate_markers: Dictionary = {}


func _ready() -> void:
	# Resolve autoloads at runtime so the harness has no early global-identifier
	# compile trap.  The authoritative invocation remains WorldSmoke.tscn;
	# an `extends Node` file is not itself a command-line SceneTree script.
	flow = get_tree().root.get_node("GameFlow")
	quest = get_tree().root.get_node("QuestService")
	save = get_tree().root.get_node("SaveService")
	call_deferred("_run_acceptance")


func _run_acceptance() -> void:
	critical_gate_markers.clear()
	# Every mode loop begins from the same deterministic clean-save contract as
	# the New Game buttons in production.  The helpers clean up again after each
	# mode so one acceptance lane cannot silently depend on another.
	save.clear_mode(ModeRules.GameMode.ADVENTURE)
	save.clear_mode(ModeRules.GameMode.FREE_ROAM)
	var modes: Array[int] = [ADVENTURE_MODE, FREE_ROAM_MODE]
	var marker := "mode=adventure,free_roam"
	var interaction_scope := OS.get_cmdline_args().has("--test-scope=interaction")
	var threshold_scope := OS.get_cmdline_args().has("--test-scope=threshold")
	var systems_scope := OS.get_cmdline_args().has("--test-scope=systems")
	if threshold_scope or systems_scope:
		# Threshold QA is an explicitly requested fast diagnostic lane. Keep the
		# official no-scope acceptance path and its two-mode matrix unchanged. The
		# systems lane similarly owns only physical world-routing and restore gates.
		modes = [ADVENTURE_MODE]
		marker = "mode=adventure"
	for argument in OS.get_cmdline_args():
		if argument == "--test-mode=adventure":
			modes = [ADVENTURE_MODE]
			marker = "mode=adventure"
		elif argument == "--test-mode=free_roam":
			modes = [FREE_ROAM_MODE]
			marker = "mode=free_roam"
	for mode in modes:
		await _audit_mode(mode)
	save.clear_mode(ModeRules.GameMode.ADVENTURE)
	save.clear_mode(ModeRules.GameMode.FREE_ROAM)
	# The acceptance runner creates transient Resource instances in the GameFlow
	# autoload. Release them explicitly before forcing an early process exit so a
	# clean run does not produce false leak diagnostics.
	flow.player = null
	quest.reset()
	await get_tree().process_frame
	if failures.is_empty():
		if interaction_scope:
			print("ALDORIA_INTERACTION_SCOPE_PASS ",marker," production_ray_and_input=verified")
		elif threshold_scope:
			print("ALDORIA_THRESHOLD_SCOPE_PASS ",marker," physical_interiors_and_sleep=verified")
		elif systems_scope:
			print("ALDORIA_SYSTEMS_SCOPE_PASS ",marker," footprints=12 interiors=5 sleep_anchors=5 bridge=bidirectional quest_restore=authoritative")
		else:
			print("ALDORIA_ACCEPTANCE_PASS ", marker, " runtime_interactions=verified")
		await _finish(0)
		return
	for failure in failures:
		printerr("FAIL: ", failure)
	printerr("ALDORIA_ACCEPTANCE_FAIL count=", failures.size())
	await _finish(1)


func _finish(code: int) -> void:
	# All mode worlds/HUDs were queue-freed by _audit_mode. Let queued deletion,
	# RenderingServer frees, and autoload signal disconnects drain before the test
	# process terminates itself.
	flow.player = null
	flow.rules = null
	quest.reset()
	for _frame in range(2):
		await get_tree().process_frame
	var tree := get_tree()
	var timer := tree.create_timer(0.03)
	timer.timeout.connect(tree.quit.bind(code))
	queue_free()


func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


func _audit_mode(mode: int) -> void:
	var mode_name := "Adventure" if mode == ADVENTURE_MODE else "Free Roam"
	quest.reset()
	flow.start_mode(mode)
	# Dynamic loading keeps this QA harness from retaining project GDScript class
	# resources after the tested world has been freed.
	var world_script := load("res://scripts/world/world_builder.gd") as Script
	if world_script == null or not world_script.can_instantiate():
		_expect(false, "%s: production world script failed to compile or instantiate" % mode_name)
		return
	var world = world_script.new()
	world.name = "%sAcceptanceWorld" % mode_name.replace(" ", "")
	add_child(world)
	var hud = load("res://scripts/ui/hud.gd").new()
	hud.name = "%sAcceptanceHUD" % mode_name.replace(" ", "")
	add_child(hud)
	for _frame in range(45):
		await get_tree().physics_frame
	await get_tree().process_frame
	if OS.get_cmdline_args().has("--test-scope=interaction"):
		await _audit_interaction_reach(world,mode_name)
		hud.queue_free()
		world.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
		flow.player = null
		return
	if OS.get_cmdline_args().has("--test-scope=threshold"):
		await _audit_farmhouse_threshold_escape(world,mode_name,true)
		await _audit_physical_interior_traversal(world,mode_name)
		await _audit_indoor_sleep_arrival(world,mode_name)
		hud.queue_free()
		world.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
		flow.player = null
		return
	if OS.get_cmdline_args().has("--test-scope=systems"):
		# This focused lane is deliberately independent of combat, mounted-contact,
		# rendering and capture gates. It proves the remaining production world
		# contracts with real CharacterBody/NPC motion, then restores every mutated
		# actor/door/quest state before freeing the world.
		_audit_navigation_coverage(world,mode_name)
		await _audit_building_footprint_navigation(world,mode_name)
		await _audit_physical_interior_traversal(world,mode_name,true)
		await _audit_indoor_sleep_arrival(world,mode_name)
		await _audit_bridge_corridor_traversal(world,mode_name,false)
		_audit_quest_object_reconciliation(world,mode_name)
		hud.queue_free()
		world.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame
		flow.player = null
		return

	_expect(world.player != null and is_instance_valid(world.player), "%s: player did not spawn" % mode_name)
	if mode == ADVENTURE_MODE and world.player:
		await _audit_draw_sheath(world.player, hud, mode_name)
	_expect(world.npcs.size() == 12, "%s: expected 12 named NPC controllers, got %d" % [mode_name, world.npcs.size()])
	for scheduled_npc in world.npcs:
		var work_house: Dictionary = world.call("_enterable_route_house_at",scheduled_npc.work_position)
		var work_threshold: Dictionary = world.call("_enterable_route_threshold_at",scheduled_npc.work_position)
		_expect(work_house.is_empty() == false or work_threshold.is_empty(), "%s: %s outdoor work anchor occupies an enterable ramp/door threshold" % [mode_name,scheduled_npc.display_name])
		if work_house.is_empty():
			continue
		var work_house_node := work_house.get("node") as Node3D
		var work_floor := work_house_node.find_child("Interior floor collision",true,false) as StaticBody3D
		var work_floor_shape_node := work_floor.find_child("*",true,false) as CollisionShape3D if work_floor else null
		var work_floor_shape := work_floor_shape_node.shape as BoxShape3D if work_floor_shape_node else null
		var work_floor_top := work_floor.global_position.y+work_floor_shape.size.y*0.5 if work_floor and work_floor_shape else -100.0
		_expect(absf(scheduled_npc.work_position.y-work_floor_top) <= 0.03, "%s: %s work anchor is not grounded on its raised interior floor (anchor=%.3f floor=%.3f)" % [mode_name,scheduled_npc.display_name,scheduled_npc.work_position.y,work_floor_top])
	var spawned_alden := _npc_by_id(world,"alden")
	_expect(spawned_alden != null and spawned_alden.global_position.y > 0.40 and absf(spawned_alden.global_position.y-float(world.call("_navigation_surface_height",-78.0,8.0))) < 1.0, "%s: Alden spawned below the physical bridge deck instead of on the authored navigation surface" % mode_name)
	var spawned_osric := _npc_by_id(world,"osric")
	var stable_house := world.get_node_or_null("Kingsmead Stable") as Node3D
	var stable_floor := stable_house.find_child("Interior floor collision",true,false) as StaticBody3D if stable_house else null
	var stable_floor_shape_node := stable_floor.find_child("*",true,false) as CollisionShape3D if stable_floor else null
	var stable_floor_shape := stable_floor_shape_node.shape as BoxShape3D if stable_floor_shape_node else null
	var stable_floor_top := stable_floor.global_position.y+stable_floor_shape.size.y*0.5 if stable_floor and stable_floor_shape else -100.0
	_expect(spawned_osric != null and absf(spawned_osric.global_position.y-stable_floor_top) <= 0.08, "%s: Osric spawned beneath the raised stable floor (npc=%.3f floor=%.3f)" % [mode_name,spawned_osric.global_position.y if spawned_osric else -100.0,stable_floor_top])
	_expect(world.horses.size() == 2, "%s: expected two horse bodies, got %d" % [mode_name, world.horses.size()])
	if world.horses.size() == 2:
		_audit_horse_variants(world.horses, mode_name)
		# Regression for the exact Osric-to-Corin start that formerly pinned the
		# physical quest driver against the idle Alder Courser. The planner must
		# return a walked departure point farther from the horse before the stable
		# footprint detour; it must not move either body to manufacture clearance.
		var parked_horse := world.horses[0] as CharacterBody3D
		var grey_horse := world.horses[1] as CharacterBody3D
		var grey_rotation_before := grey_horse.rotation.y
		grey_horse.rotation.y = 0.63
		var blocked_start := Vector3(35.87184,world.terrain_height(35.87184,18.39539)+0.12,18.39539)
		var corin := _npc_by_id(world,"corin")
		var corin_target := corin.work_position if corin else Vector3(58.0,world.terrain_height(58.0,34.0)+0.12,34.0)
		var horse_position_before := parked_horse.global_position
		var player_position_before: Vector3 = world.player.global_position
		var parked_route: Array[Vector3] = world.plan_actor_route(blocked_start,corin_target,0.48)
		var start_horse_distance := Vector2(blocked_start.x,blocked_start.z).distance_to(Vector2(parked_horse.global_position.x,parked_horse.global_position.z))
		var departure_horse_distance := start_horse_distance
		var departure_uses_clear_tangent := false
		var barrel_route_clearance := _route_polyline_min_distance(blocked_start,parked_route,Vector2(49.0,20.0))
		if not parked_route.is_empty():
			departure_horse_distance = Vector2(parked_route[0].x,parked_route[0].z).distance_to(Vector2(parked_horse.global_position.x,parked_horse.global_position.z))
			departure_uses_clear_tangent = parked_route[0].x < blocked_start.x-0.5 and parked_route[0].z < blocked_start.z-0.25
		_expect(not parked_route.is_empty() and departure_horse_distance >= 2.74 and departure_horse_distance > start_horse_distance+0.8 and departure_uses_clear_tangent, "%s: parked-horse route has no swept southwest clearance departure (start=%.2f departure=%.2f first=%s)" % [mode_name,start_horse_distance,departure_horse_distance,parked_route[0] if not parked_route.is_empty() else Vector3.ZERO])
		_expect(barrel_route_clearance >= 1.09, "%s: stable detour still intersects the oak barrel at (49,20) (clearance=%.3f)" % [mode_name,barrel_route_clearance])
		var stable := world.get_node_or_null("Kingsmead Stable") as Node3D
		_expect(_route_polyline_avoids_oriented_rect(world,blocked_start,parked_route,grey_horse,Vector2(0.45,1.175)+Vector2.ONE*0.48), "%s: Corin route intersects the live rotated Grey Destrier footprint" % mode_name)
		_expect(_route_polyline_avoids_oriented_rect(world,blocked_start,parked_route,stable,Vector2(9.0,6.0)+Vector2.ONE*0.48), "%s: Corin route creates a nested waypoint or segment inside the Stable hard footprint" % mode_name)
		var grey_controller := grey_horse.get_node_or_null("HorseController") as HorseController
		var parked_candidates: Array = world.call("_route_blocker_candidates",blocked_start,corin_target,0.48)
		var parked_dynamic_count := _dynamic_horse_candidate_count(parked_candidates)
		if grey_controller:
			grey_controller.follow_player = true
			var following_candidates: Array = world.call("_route_blocker_candidates",blocked_start,corin_target,0.48)
			grey_controller.follow_player = false
			_expect(parked_dynamic_count == 2 and _dynamic_horse_candidate_count(following_candidates) == 1, "%s: dynamic route blockers do not correctly distinguish parked and following horses" % mode_name)
		else:
			_expect(false, "%s: Grey Destrier has no HorseController for dynamic-blocker coverage" % mode_name)
		grey_horse.rotation.y = grey_rotation_before
		_expect(parked_horse.global_position.is_equal_approx(horse_position_before) and world.player.global_position.is_equal_approx(player_position_before), "%s: route planning moved the player or parked horse" % mode_name)
	# Large collision-bearing scenery omitted from the coarse navigation grid must
	# participate in the authored visibility graph. These exact cross-object legs
	# prevent schedules and horse follow from relying on a collision stall.
	var market_start := Vector3(-8.0,world.terrain_height(-8.0,-35.0)+0.12,-35.0)
	var market_destination := Vector3(40.0,world.terrain_height(40.0,25.0)+0.12,25.0)
	var market_route: Array[Vector3] = world.plan_actor_route(market_start,market_destination,0.48)
	var west_market_stall := world.find_child("West market stall",true,false) as Node3D
	var market_route_clear := not market_route.is_empty() and _route_polyline_avoids_oriented_rect(world,market_start,market_route,west_market_stall,Vector2(2.85,1.15)+Vector2.ONE*0.48)
	if not market_route_clear:
		print("ALDORIA_MARKET_ROUTE_DIAGNOSTIC mode=%s start=%s destination=%s stall=%s route=%s" % [mode_name,market_start,market_destination,west_market_stall.global_transform if west_market_stall else Transform3D.IDENTITY,str(market_route)])
	_expect(market_route_clear, "%s: Bren-to-Osric route still crosses the west market counter" % mode_name)
	var well_start := Vector3(-25.0,world.terrain_height(-25.0,7.0)+0.12,7.0)
	var well_destination := Vector3(10.0,world.terrain_height(10.0,7.0)+0.12,7.0)
	var well_route: Array[Vector3] = world.plan_actor_route(well_start,well_destination,0.48)
	var village_well := world.get_node_or_null("Village Well") as Node3D
	_expect(not well_route.is_empty() and _route_polyline_avoids_oriented_rect(world,well_start,well_route,village_well,Vector2(1.72,1.72)+Vector2.ONE*0.48), "%s: cross-square route still cuts through the village well" % mode_name)
	var fence_start := Vector3(-78.0,world.terrain_height(-78.0,18.0)+0.12,18.0)
	var fence_destination := Vector3(-48.0,world.terrain_height(-48.0,18.0)+0.12,18.0)
	var fence_route: Array[Vector3] = world.plan_actor_route(fence_start,fence_destination,0.48)
	var fence := world.find_child("Weathered fence z=18",true,false) as Node3D
	_expect(not fence_route.is_empty() and _route_polyline_avoids_oriented_rect(world,fence_start,fence_route,fence,Vector2(0.24,9.12)+Vector2.ONE*0.48), "%s: west-field route still cuts through a physical fence" % mode_name)
	await _audit_farmhouse_threshold_escape(world,mode_name,mode == ADVENTURE_MODE)
	var expected_bandits := 4 if mode == ADVENTURE_MODE else 0
	_expect(world.bandits.size() == expected_bandits, "%s: expected %d bandits, got %d" % [mode_name, expected_bandits, world.bandits.size()])
	# Rendering infrastructure is part of the realism contract.  These checks
	# also catch partially constructed worlds when a property/API error aborts
	# `_add_lighting_infrastructure()` but leaves enough gameplay nodes for the
	# older count-only smoke test to print a false pass.
	var lightmaps: Array = world.find_children("*", "LightmapGI", true, false)
	var reflection_probes: Array = world.find_children("*", "ReflectionProbe", true, false)
	var occluders: Array = world.find_children("*", "OccluderInstance3D", true, false)
	_expect(lightmaps.size() >= 1, "%s: world has no LightmapGI bake target" % mode_name)
	# Dynamic ReflectionProbe atlases leak seven texture RIDs on Godot 4.6.2/
	# Metal. The production Quality stack deliberately uses HDRI sky IBL + SSR,
	# SDFGI and SSIL instead; prevent the unstable probes from returning.
	_expect(reflection_probes.is_empty(), "%s: leaking dynamic ReflectionProbe nodes returned (%d)" % [mode_name,reflection_probes.size()])
	var environments: Array = world.find_children("*","WorldEnvironment",true,false)
	var environment: Environment = null
	if not environments.is_empty():
		environment = (environments[0] as WorldEnvironment).environment
	_expect(environment != null, "%s: production WorldEnvironment is missing" % mode_name)
	if environment:
		_expect(environment.background_mode == Environment.BG_SKY and environment.reflected_light_source == Environment.REFLECTION_SOURCE_SKY, "%s: sky reflection source is not active" % mode_name)
		_expect(environment.sky != null and environment.sky.process_mode == Sky.PROCESS_MODE_QUALITY and environment.sky.radiance_size == Sky.RADIANCE_SIZE_256, "%s: filtered 256px Quality sky-radiance IBL is not explicit" % mode_name)
		_expect(environment.ssao_enabled and environment.ssil_enabled and environment.sdfgi_enabled and environment.ssr_enabled, "%s: default Quality reflection/GI stack is incomplete" % mode_name)
	var quality_features: Dictionary = world.graphics_feature_flags("Quality")
	var performance_features: Dictionary = world.graphics_feature_flags("Performance")
	_expect(bool(quality_features.get("ssao")) and bool(quality_features.get("ssil")) and bool(quality_features.get("sdfgi")) and bool(quality_features.get("ssr")), "%s: Quality feature mapping disables the realistic reflection/GI stack" % mode_name)
	_expect(bool(performance_features.get("ssao")) and not bool(performance_features.get("ssil")) and not bool(performance_features.get("sdfgi")) and not bool(performance_features.get("ssr")), "%s: Performance feature mapping is not the authored stable budget" % mode_name)
	if environment:
		world.apply_graphics_preset("Performance")
		_expect(environment.ssao_enabled and not environment.ssil_enabled and not environment.sdfgi_enabled and not environment.ssr_enabled, "%s: applying Performance did not mutate the production Environment correctly" % mode_name)
		world.apply_graphics_preset("Quality")
		_expect(environment.ssao_enabled and environment.ssil_enabled and environment.sdfgi_enabled and environment.ssr_enabled, "%s: applying Quality did not restore the production reflection/GI stack" % mode_name)
	_expect(is_equal_approx(get_viewport().scaling_3d_scale,1.0), "%s: default Quality viewport is not native render scale" % mode_name)
	_expect(occluders.size() >= 1, "%s: world has no authored occlusion infrastructure" % mode_name)
	_audit_runtime_materials(world, mode_name)
	if world.player:
		_expect(world.player.is_on_floor(), "%s: player failed to settle onto terrain collision" % mode_name)
	var interactables := get_tree().get_nodes_in_group("interactable")
	for interactable in interactables:
		if not interactable.is_inside_tree() or not world.is_ancestor_of(interactable):
			continue
		var enabled_value = interactable.get("enabled")
		if enabled_value != null and not bool(enabled_value):
			continue
		_expect(_owns_collision(interactable), "%s: interactable '%s' has no owned raycast collision and is unreachable" % [mode_name, interactable.name])

	var functional_doors := 0
	var quest_objects := 0
	var gatherables: Array[Node] = []
	for interactable in interactables:
		if not interactable.is_inside_tree() or not world.is_ancestor_of(interactable):
			continue
		var script_path: String = str(interactable.get_script().resource_path) if interactable.get_script() else ""
		if script_path.ends_with("door_controller.gd") and interactable.enabled:
			functional_doors += 1
		if script_path.ends_with("quest_interactable.gd") and interactable.enabled:
			quest_objects += 1
		if script_path.ends_with("gatherable.gd"):
			gatherables.append(interactable)
	_expect(functional_doors >= 5, "%s: fewer than five functional enterable-house doors" % mode_name)
	_expect(gatherables.size() >= 6, "%s: expected at least six gatherable world nodes" % mode_name)
	if mode == FREE_ROAM_MODE:
		_expect(quest_objects == 0, "Free Roam: Adventure quest objects remain active")
	else:
		_expect(quest_objects == QUEST_OBJECT_SPECS.size(), "Adventure: expected all %d authored quest interactions, got %d" % [QUEST_OBJECT_SPECS.size(), quest_objects])
	for spec in QUEST_OBJECT_SPECS:
		var object_name := str(spec[0])
		var expected_flag := str(spec[1])
		var expected_position: Vector2 = spec[2]
		var quest_object := world.get_node_or_null(object_name) as QuestInteractable
		if mode == FREE_ROAM_MODE:
			_expect(quest_object == null, "Free Roam: quest object '%s' was spawned" % object_name)
			continue
		_expect(quest_object != null, "Adventure: missing authored quest object '%s'" % object_name)
		if quest_object:
			var horizontal_position := Vector2(quest_object.global_position.x, quest_object.global_position.z)
			_expect(quest_object.quest_flag == expected_flag, "Adventure: quest object '%s' uses flag '%s' instead of '%s'" % [object_name, quest_object.quest_flag, expected_flag])
			_expect(horizontal_position.distance_to(expected_position) < 0.15, "Adventure: quest object '%s' moved from authored position %s to %s" % [object_name, expected_position, horizontal_position])

	_audit_village_architecture(world, mode_name)
	_audit_authored_world_visual_rebuild(world, mode_name)
	await _audit_all_interiors(world, mode_name)
	if mode == ADVENTURE_MODE:
		await _audit_physical_interior_traversal(world, mode_name)
		await _audit_npc_door_lifecycle(world, mode_name)
		await _audit_osric_same_stable_transition(world, mode_name)
	_audit_navigation_coverage(world, mode_name)
	_audit_all_npc_roles_and_schedules(world, mode_name)
	_audit_npc_wander_persistence(world, mode_name)
	await _audit_locked_home_navigation_arrival(world, mode_name)
	if mode == ADVENTURE_MODE:
		await _audit_indoor_sleep_arrival(world, mode_name)
		await _audit_obstacle_aware_routes(world, mode_name)
		await _audit_bridge_corridor_traversal(world, mode_name)
	await _audit_npc_head_gaze(world, mode_name)
	await _audit_both_horses(world, mode_name)
	if mode == ADVENTURE_MODE:
		await _audit_mount_edge_cases(world, mode_name)
	await _audit_weather_and_day_progression(world, mode_name)
	await _audit_save_restore_loop(world, hud, mode, mode_name)
	if mode == ADVENTURE_MODE:
		_audit_quest_object_reconciliation(world, mode_name)
		await _audit_adventure_quest_branches(world, hud, mode_name)
		await _audit_combat_defeat_and_loot(world, mode_name)

	# The original runtime visibly moonwalked even though movement and animation
	# tests passed.  Drive real input through several physics frames and compare
	# the authored model's actual +Z face direction (after its PI wrapper) with
	# horizontal velocity.  Adventure also exercises NPC, bandit, horse and rider
	# headings so a body-transform-only fix cannot conceal a reversed visual.
	if mode == ADVENTURE_MODE and world.player:
		await _audit_player_stances(world, mode_name)
		await _audit_runtime_facing(world, mode_name)
		await _audit_interaction_reach(world, mode_name)
		await _audit_camera_collision(world, mode_name)
		await _audit_shop_mouse_capture(hud, mode_name)
		await _audit_shop_stock_and_sales(world, hud, mode_name)
		_expect(bool(critical_gate_markers.get("facing", false)), "%s: critical facing gate did not complete" % mode_name)
		_expect(bool(critical_gate_markers.get("interaction", false)), "%s: critical interaction-reach gate did not complete" % mode_name)
		_expect(bool(critical_gate_markers.get("camera_collision", false)), "%s: critical camera-collision gate did not complete" % mode_name)

	if world.player and not gatherables.is_empty():
		var gatherable = gatherables[0]
		gatherable.respawn_seconds = 0.01
		var before := int(world.player.inventory.get(gatherable.item_id, 0))
		gatherable.interact(world.player)
		_expect(int(world.player.inventory.get(gatherable.item_id, 0)) == before + gatherable.amount, "%s: gatherable did not update actual player inventory" % mode_name)
		await get_tree().create_timer(0.03).timeout
		_expect(gatherable.enabled, "%s: gatherable did not complete its respawn state transition" % mode_name)

	if mode == FREE_ROAM_MODE and world.player:
		var health_before: float = float(world.player.health)
		world.player.receive_hit(75.0)
		_expect(is_equal_approx(world.player.health, health_before), "Free Roam: actual player still takes damage")
		_expect(not _has_visible_label_text(hud, "HEALTH"), "Free Roam: combat health HUD remains visible")
		_expect(not _has_visible_label_text(hud, "LMB ATTACK"), "Free Roam: combat control hints remain visible")
		_expect(not _has_visible_label_text(hud, "Q HEAVY"), "Free Roam: heavy-attack control hint remains visible")
		_expect(not _combat_gear_visible(world.player), "Free Roam: sword/shield visuals remain visible despite combat being disabled")
	else:
		_expect(_has_visible_label_text(hud, "HEALTH"), "Adventure: combat health HUD is missing")

	for npc in world.npcs:
		_expect(not npc.find_children("*", "NavigationAgent3D", true, false).is_empty(), "%s: NPC '%s' has no navigation agent" % [mode_name, npc.display_name])
	var portrait_variants := {
		"maud":"maud", "osric":"osric", "elian":"elian", "agnes":"agnes",
		"rowan":"rowan", "tomas":"tomas", "helena":"helena", "bren":"bren",
		"aelis":"aelis", "corin":"corin", "mira":"mira", "alden":"alden",
	}
	for npc in world.npcs:
		if portrait_variants.has(npc.npc_id):
			_expect(npc.visual_variant == portrait_variants[npc.npc_id], "%s: NPC %s is not wired to its dedicated named-resident GLB" % [mode_name, npc.npc_id])
			_expect(npc.find_child("NPCVisual", true, false) != null and not npc.find_children("*", "Skeleton3D", true, false).is_empty(), "%s: NPC %s dedicated named-resident GLB failed to instantiate" % [mode_name, npc.npc_id])
	for primitive_name in ["linen coif", "felt cap", "wool travelling hood", "worn work apron", "stitched leather satchel"]:
		_expect(world.find_child("*%s*" % primitive_name, true, false) == null, "%s: rejected runtime primitive NPC accessory remains: %s" % [mode_name, primitive_name])

	hud.queue_free()
	world.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	flow.player = null


func _audit_farmhouse_threshold_escape(world, mode_name: String, drive_physical: bool) -> void:
	# Reproduce the exact post-Helena threshold start. The first three points must
	# pass the east porch post before turning laterally and finally centring on the
	# ordinary exterior door approach; a direct diagonal catches the capsule on the
	# post or on the crowned ramp edge.
	var farmhouse := world.get_node_or_null("West Farmhouse") as Node3D
	_expect(farmhouse != null, "%s: West Farmhouse threshold fixture is missing" % mode_name)
	if farmhouse == null:
		return
	var threshold_start := Vector3(-43.37918,world.terrain_height(-43.37918,37.75896)+0.12,37.75896)
	var cold_fire_destination := Vector3(122.0,world.terrain_height(122.0,-78.0)+0.12,-78.0)
	var threshold_route: Array[Vector3] = world.plan_actor_route(threshold_start,cold_fire_destination,0.48)
	var threshold_escape_ok := threshold_route.size() >= 4
	var first_local := Vector3.ZERO
	var second_local := Vector3.ZERO
	var third_local := Vector3.ZERO
	var fourth_local := Vector3.ZERO
	var post_clearance := -1.0
	if threshold_escape_ok:
		first_local = farmhouse.to_local(threshold_route[0])
		second_local = farmhouse.to_local(threshold_route[1])
		third_local = farmhouse.to_local(threshold_route[2])
		fourth_local = farmhouse.to_local(threshold_route[3])
		var east_post_world := farmhouse.to_global(Vector3(3.0,1.75,7.25))
		post_clearance = _route_polyline_min_distance(threshold_start,threshold_route.slice(0,2),Vector2(east_post_world.x,east_post_world.z))
		threshold_escape_ok = (
			first_local.x >= 1.98
			and first_local.x <= 2.12
			and first_local.z >= 8.20
			and second_local.x >= 3.25
			and second_local.z >= 8.20
			and third_local.x >= 3.25
			and third_local.z >= 9.0
			and absf(fourth_local.x) <= 0.05
			and fourth_local.z >= 9.0
			and post_clearance >= 0.62
			and bool(world.route_point_uses_direct_collision_steering(threshold_route[0]))
			and bool(world.route_point_uses_direct_collision_steering(threshold_route[1]))
			and bool(world.route_point_uses_direct_collision_steering(threshold_route[2]))
		)
	_expect(threshold_escape_ok, "%s: West Farmhouse threshold route does not pass the porch post before turning laterally and centring (route=%s local=%s/%s/%s/%s post_clearance=%.3f)" % [mode_name,str(threshold_route.slice(0,mini(4,threshold_route.size()))),first_local,second_local,third_local,fourth_local,post_clearance])
	if not drive_physical or not threshold_escape_ok:
		return
	var player: PlayerController = world.player
	_expect(player != null and is_instance_valid(player), "%s: farmhouse threshold fixture has no production player" % mode_name)
	if player == null or not is_instance_valid(player):
		return
	var original_player_transform: Transform3D = player.global_transform
	var original_player_velocity: Vector3 = player.velocity
	var original_player_yaw: float = player.yaw
	# Freeze residents and remove only their actor collision while the deterministic
	# player fixture runs. Restore both properties exactly even when a route leg
	# fails, so the following official acceptance gates see the production state.
	var npc_physics_states: Dictionary = {}
	var npc_collision_layers: Dictionary = {}
	var npc_collision_masks: Dictionary = {}
	for npc in world.npcs:
		npc_physics_states[npc] = npc.is_physics_processing()
		npc_collision_layers[npc] = npc.collision_layer
		npc_collision_masks[npc] = npc.collision_mask
		npc.set_physics_process(false)
		npc.collision_layer = 0
		npc.collision_mask = 0
	player.global_position = threshold_start+Vector3.UP*1.2
	player.velocity = Vector3.ZERO
	for _settle in range(10):
		await get_tree().physics_frame
	var physical_escape_ok := true
	for route_index in range(4):
		if not await _drive_player_to(player,threshold_route[route_index],180,false):
			physical_escape_ok = false
			_print_player_threshold_collision_diagnostics(player,farmhouse,threshold_route[route_index],"farmhouse_escape_%d" % route_index)
			break
	var final_local := farmhouse.to_local(player.global_position)
	_expect(physical_escape_ok and final_local.z >= 8.50 and absf(final_local.x) <= 0.55, "%s: production player could not physically escape the West Farmhouse threshold route (local=%s route=%s)" % [mode_name,final_local,str(threshold_route.slice(0,4))])
	player.global_transform = original_player_transform
	player.velocity = original_player_velocity
	player.yaw = original_player_yaw
	for npc in npc_physics_states:
		if not is_instance_valid(npc):
			continue
		npc.collision_layer = int(npc_collision_layers[npc])
		npc.collision_mask = int(npc_collision_masks[npc])
		npc.set_physics_process(bool(npc_physics_states[npc]))
	_release_movement()


func _audit_all_interiors(world, mode_name: String) -> void:
	var expected_houses: Array[String] = [
		"The Crown & Hearth Inn",
		"Elian's Forge",
		"West Farmhouse",
		"Kingsmead Stable",
		"Maud's Cottage",
	]
	var original_player_position: Vector3 = world.player.global_position
	for house_name in expected_houses:
		var house := world.get_node_or_null(house_name) as Node3D
		_expect(house != null, "%s: missing required enterable structure %s" % [mode_name, house_name])
		if house == null:
			continue
		var door := house.find_child("%s Door" % house_name, true, false) as DoorController
		var interior := house.find_child("%s furnished interior render budget" % house_name, true, false) as Node3D
		var room_zoning := house.find_child("%s authored room zoning" % house_name, true, false) as Node3D
		_expect(door != null and door.enabled, "%s: %s has no functional production door" % [mode_name, house_name])
		_expect(interior != null, "%s: %s has no furnished seamless interior root" % [mode_name, house_name])
		_expect(room_zoning != null, "%s: %s has no role-specific wall/floor zoning" % [mode_name, house_name])
		if door:
			# The exact camera target and production E path exercise opening and closing
			# below in `_audit_interaction_reach`. Do not call the handler directly here:
			# that bypasses the player policy and an immediate second call now correctly
			# represents an ignored attempt to reverse a moving slab.
			var door_definition := door.get_interaction_definition()
			_expect(door_definition != null and door_definition.enabled and door_definition.maximum_distance > 0.0, "%s: %s door has no enabled interaction definition" % [mode_name, house_name])
		if interior:
			world.player.global_position = house.global_position + Vector3(0.0, 1.6, 0.0)
			world.call("_refresh_distance_budgets", true)
			_expect(interior.visible, "%s: %s interior is hidden while the player is inside" % [mode_name, house_name])
			var furnishings := interior.find_children("*", "GeometryInstance3D", true, false)
			var collisions := interior.find_children("*", "CollisionShape3D", true, false)
			_expect(furnishings.size() >= 8, "%s: %s interior is not materially furnished (geometry=%d)" % [mode_name, house_name, furnishings.size()])
			_expect(not collisions.is_empty(), "%s: %s interior has no physical furnishing/floor collision" % [mode_name, house_name])
			var model := interior.find_child("%s distinct authored interior" % house_name,true,false) as Node3D
			var floor_body := interior.find_child("Interior floor collision",true,false) as StaticBody3D
			var floor_shape := floor_body.find_child("*",true,false) as CollisionShape3D if floor_body else null
			var box_shape := floor_shape.shape as BoxShape3D if floor_shape else null
			var visual_top := float(model.get_meta("floor_visual_top",-100.0)) if model else -100.0
			var collision_top := floor_body.position.y+box_shape.size.y*0.5 if floor_body and box_shape else -200.0
			_expect(model != null and bool(model.get_meta("inward_shell_expected",false)), "%s: %s lacks the authored inward wall/ceiling shell contract" % [mode_name,house_name])
			_expect(box_shape != null and absf(visual_top-collision_top) <= 0.02, "%s: %s visual floor and collision differ by more than 2 cm (visual=%.3f collision=%.3f)" % [mode_name,house_name,visual_top,collision_top])
	world.player.global_position = original_player_position
	world.call("_refresh_distance_budgets", true)


func _audit_building_footprint_navigation(world, mode_name: String) -> void:
	var player: PlayerController = world.player
	var original_transform := player.global_transform
	var original_velocity := player.velocity
	var original_yaw := player.yaw
	# Moving actors are not part of this matrix. Preserve them in place and remove
	# only their collision while the production player proves every authored house
	# footprint. Static facade projections, work props and terrain remain live.
	var actor_states: Dictionary = {}
	var controller_process_states: Dictionary = {}
	var actors: Array = []
	actors.append_array(world.npcs)
	actors.append_array(world.horses)
	actors.append_array(world.bandits)
	for actor_candidate in actors:
		var actor := actor_candidate as CollisionObject3D
		if actor == null:
			continue
		var actor_velocity := Vector3.ZERO
		if actor is CharacterBody3D:
			actor_velocity = (actor as CharacterBody3D).velocity
		actor_states[actor] = {
			"layer":actor.collision_layer,
			"mask":actor.collision_mask,
			"transform":actor.global_transform,
			"velocity":actor_velocity,
			"physics":actor.is_physics_processing(),
		}
		actor.set_physics_process(false)
		var horse_controller := actor.get_node_or_null("HorseController") as HorseController
		if horse_controller:
			controller_process_states[horse_controller] = horse_controller.is_physics_processing()
			horse_controller.set_physics_process(false)
		actor.collision_layer = 0
		actor.collision_mask = 0
	var completed := 0
	for house_name in WorldBuilder.STRUCTURE_ASSETS:
		var house := world.get_node_or_null(str(house_name)) as Node3D
		var source_spec: Dictionary = WorldBuilder.STRUCTURE_ASSETS.get(house_name,{})
		var size: Vector3 = source_spec.get("size",Vector3.ZERO)
		_expect(house != null and size.x > 0.0 and size.z > 0.0, "%s: footprint matrix is missing %s or its authored dimensions" % [mode_name,house_name])
		if house == null or size.x <= 0.0 or size.z <= 0.0:
			continue
		var half := Vector2(size.x,size.z)*0.5
		# Cross the exact local front-to-back axis. A direct segment intersects the
		# building core, so a valid visibility route must contain a lateral corner
		# outside the controller-expanded OBB before returning behind the house.
		var start := house.to_global(Vector3(0.0,0.0,half.y+5.50))
		var destination := house.to_global(Vector3(0.0,0.0,-half.y-3.50))
		start.y = world.terrain_height(start.x,start.z)+2.0
		destination.y = world.terrain_height(destination.x,destination.z)+0.12
		var route: Array[Vector3] = world.plan_actor_route(start,destination,0.48)
		var route_clear := not route.is_empty() and _route_polyline_avoids_oriented_rect(world,start,route,house,half+Vector2.ONE*0.48)
		var has_lateral_corner := false
		for point in route:
			var local_point := house.to_local(point)
			if absf(local_point.x) >= half.x+1.20:
				has_lateral_corner = true
				break
		_expect(route_clear and has_lateral_corner, "%s: %s planner route crosses the building core or lacks a controller-clear lateral detour (route=%s)" % [mode_name,house_name,str(route)])
		if not route_clear or not has_lateral_corner:
			continue
		player.global_position = start
		player.velocity = Vector3.ZERO
		for _settle in range(8):
			await get_tree().physics_frame
		var physically_completed := true
		for route_index in route.size():
			if await _drive_player_to(player,route[route_index],600,true):
				continue
			physically_completed = false
			_print_player_threshold_collision_diagnostics(player,house,route[route_index],"building_footprint_%s_leg_%d" % [str(house_name).to_snake_case(),route_index])
			break
		var remaining := Vector2(player.global_position.x,player.global_position.z).distance_to(Vector2(destination.x,destination.z))
		_expect(physically_completed and remaining <= 0.65, "%s: PlayerController failed to navigate around %s without teleporting (remaining=%.2f route=%s)" % [mode_name,house_name,remaining,str(route)])
		if physically_completed and remaining <= 0.65:
			completed += 1
	_expect(completed == WorldBuilder.STRUCTURE_ASSETS.size(), "%s: physical building-footprint matrix completed %d/%d addresses" % [mode_name,completed,WorldBuilder.STRUCTURE_ASSETS.size()])
	player.global_transform = original_transform
	player.velocity = original_velocity
	player.yaw = original_yaw
	for actor in actor_states:
		if is_instance_valid(actor):
			var saved_actor: Dictionary = actor_states[actor]
			actor.global_transform = saved_actor.get("transform",actor.global_transform)
			if actor is CharacterBody3D:
				(actor as CharacterBody3D).velocity = saved_actor.get("velocity",Vector3.ZERO)
			actor.collision_layer = int(saved_actor.get("layer",actor.collision_layer))
			actor.collision_mask = int(saved_actor.get("mask",actor.collision_mask))
			actor.set_physics_process(bool(saved_actor.get("physics",true)))
	for controller in controller_process_states:
		if is_instance_valid(controller):
			controller.set_physics_process(bool(controller_process_states[controller]))
	_release_movement()


func _audit_physical_interior_traversal(world, mode_name: String, use_production_door_input := false) -> void:
	var player: PlayerController = world.player
	var original_transform := player.global_transform
	var original_velocity := player.velocity
	# Isolate door collision from the legitimate schedule behavior that lets a
	# resident open its home while the player is testing the closed slab.
	var npc_physics_states: Dictionary = {}
	var npc_collision_states: Dictionary = {}
	for npc in world.npcs:
		npc_physics_states[npc] = npc.is_physics_processing()
		if npc is CollisionObject3D:
			npc_collision_states[npc] = [npc.collision_layer,npc.collision_mask]
			npc.collision_layer = 0
			npc.collision_mask = 0
		npc.set_physics_process(false)
	var houses := {
		"The Crown & Hearth Inn":12.0,
		"Elian's Forge":10.0,
		"West Farmhouse":11.0,
		"Kingsmead Stable":12.0,
		"Maud's Cottage":9.0,
	}
	for house_name in houses:
		var house := world.get_node_or_null(house_name) as Node3D
		if house == null:
			continue
		var depth := float(houses[house_name])
		var door := house.find_child("%s Door" % house_name, true, false) as DoorController
		if door == null:
			continue
		var ramp := house.find_child("Walkable entry ramp",true,false) as StaticBody3D
		var ramp_collision := ramp.find_child("Walkable top surface collision",true,false) as CollisionShape3D if ramp else null
		var ramp_shape := ramp_collision.shape as ConcavePolygonShape3D if ramp_collision else null
		_expect(ramp_shape != null and ramp_shape.backface_collision, "%s: %s threshold ramp lost the two-sided outer-edge acquisition required by NPC CharacterBody traversal" % [mode_name,house_name])
		if ramp_shape:
			var ramp_faces := ramp_shape.get_faces()
			var floor_body := house.find_child("Interior floor collision",true,false) as StaticBody3D
			var floor_collision := floor_body.find_child("*",true,false) as CollisionShape3D if floor_body else null
			var floor_shape := floor_collision.shape as BoxShape3D if floor_collision else null
			var floor_top := floor_body.position.y+floor_shape.size.y*0.5 if floor_body and floor_shape else -100.0
			var floor_front_z := floor_shape.size.z*0.5 if floor_shape else -100.0
			var floor_level_z_values: Array[float] = []
			var longitudinal_rows: Dictionary = {}
			var centreline_rows: Dictionary = {}
			var ramp_outer_z := -100.0
			for face_vertex in ramp_faces:
				var row_key := roundi(face_vertex.z*1000.0)
				longitudinal_rows[row_key] = true
				if absf(face_vertex.x) <= 0.001:
					centreline_rows[row_key] = face_vertex
				ramp_outer_z = maxf(ramp_outer_z,face_vertex.z)
				if absf(face_vertex.y-floor_top) <= 0.001:
					floor_level_z_values.append(face_vertex.z)
			var terrain_clearance_ok := true
			var terrain_transition_ok := true
			var outer_transition_vertices := 0
			for face_vertex in ramp_faces:
				var face_vertex_world := house.to_global(face_vertex)
				var sampled_terrain_y: float = float(world.terrain_collision_height(face_vertex_world.x,face_vertex_world.z))
				var terrain_clearance: float = face_vertex_world.y-sampled_terrain_y
				if absf(face_vertex.z-ramp_outer_z) <= 0.001:
					outer_transition_vertices += 1
					terrain_transition_ok = terrain_transition_ok and absf(terrain_clearance) <= 0.005
				else:
					terrain_clearance_ok = terrain_clearance_ok and terrain_clearance >= 0.015
			var landing_min_z := 100.0
			var landing_max_z := -100.0
			for floor_level_z in floor_level_z_values:
				landing_min_z = minf(landing_min_z,floor_level_z)
				landing_max_z = maxf(landing_max_z,floor_level_z)
			var ramp_meets_floor := floor_level_z_values.size() >= 6 and landing_min_z <= floor_front_z-0.30 and landing_max_z >= floor_front_z+0.30
			var centreline_keys: Array = centreline_rows.keys()
			centreline_keys.sort()
			var maximum_centreline_incline := 0.0
			for row_index in range(centreline_keys.size()-1):
				var first_row: Vector3 = centreline_rows[centreline_keys[row_index]]
				var second_row: Vector3 = centreline_rows[centreline_keys[row_index+1]]
				var horizontal_run := absf(second_row.z-first_row.z)
				if horizontal_run > 0.001:
					maximum_centreline_incline = maxf(maximum_centreline_incline,rad_to_deg(atan2(absf(second_row.y-first_row.y),horizontal_run)))
			_expect(ramp_meets_floor, "%s: %s ramp does not form a coplanar landing across the floor threshold (level z=%s floor y=%.3f z=%.3f)" % [mode_name,house_name,str(floor_level_z_values),floor_top,floor_front_z])
			_expect(ramp_faces.size() >= 400 and longitudinal_rows.size() >= 18 and centreline_rows.size() >= 18, "%s: %s ramp is not segmented densely enough to follow nonlinear terrain (faces=%d rows=%d centre=%d)" % [mode_name,house_name,ramp_faces.size(),longitudinal_rows.size(),centreline_rows.size()])
			_expect(maximum_centreline_incline <= 42.0, "%s: %s ramp crown creates a hard or unwalkable centreline incline (maximum=%.2f degrees)" % [mode_name,house_name,maximum_centreline_incline])
			_expect(terrain_transition_ok and outer_transition_vertices >= 6, "%s: %s ramp does not meet physical terrain continuously at its outer edge" % [mode_name,house_name])
			_expect(terrain_clearance_ok, "%s: %s segmented ramp still falls into physical terrain after its transition" % [mode_name,house_name])
		var door_slab := door.find_child("Door slab",true,false) as StaticBody3D
		_expect(door_slab != null and not door_slab.find_children("*","CollisionShape3D",true,false).is_empty(), "%s: %s door has no hinge-owned physical slab" % [mode_name,house_name])
		door.set_open_state(false, false)
		player.global_position = house.to_global(Vector3(0.0, 2.0, depth * 0.5 + 2.55))
		player.velocity = Vector3.ZERO
		player.yaw = 0.0
		for _settle in range(10):
			await get_tree().physics_frame
		var inside_target := house.to_global(Vector3(0.0, 1.16, depth * 0.5 - 1.65))
		var crossed_closed_door := await _drive_player_to(player,inside_target,90,false)
		var closed_local := house.to_local(player.global_position)
		_expect(not door.is_open and not crossed_closed_door and closed_local.z > depth*0.5+0.30, "%s: closed %s door did not physically block PlayerController (local=%s)" % [mode_name,house_name,closed_local])
		if use_production_door_input:
			# The focused systems gate opens every one of the five doors from the
			# controller's actual camera ray and E action. The ordinary full smoke lane
			# retains its faster direct-state setup because `_audit_interaction_reach`
			# separately exercises the same production policy in its complete matrix.
			var acquired_closed_door := _aim_production_interaction_target(player,door)
			_expect(acquired_closed_door, "%s: production camera could not acquire the closed %s door after physical contact" % [mode_name,house_name])
			if acquired_closed_door:
				await _tap_action(&"interact")
				var opened_settled := await _wait_for_door_transition(door)
				_expect(opened_settled and door.is_open, "%s: production E did not open and settle the %s door" % [mode_name,house_name])
		else:
			door.set_open_state(true, false)
			for _flush in range(3):
				await get_tree().physics_frame
		var entered := await _drive_player_to(player, inside_target, 240, false)
		var inside_local := house.to_local(player.global_position)
		if not entered:
			_print_player_threshold_collision_diagnostics(player,house,inside_target,"outside_to_inside")
		_expect(entered and inside_local.z < depth * 0.5 - 1.0 and absf(inside_local.x) < 1.05, "%s: controller could not walk outside→door→inside for %s (local=%s)" % [mode_name, house_name, inside_local])
		var outside_target := house.to_global(Vector3(0.0,0.20,depth*0.5+2.45))
		var exited := await _drive_player_to(player,outside_target,240,false)
		var outside_local := house.to_local(player.global_position)
		if not exited:
			_print_player_threshold_collision_diagnostics(player,house,outside_target,"inside_to_outside")
		_expect(exited and outside_local.z > depth * 0.5 + 1.45 and absf(outside_local.x) < 1.15, "%s: controller could not walk inside→door→outside for %s (local=%s)" % [mode_name, house_name, outside_local])
		door.set_open_state(false, false)
	player.global_transform = original_transform
	player.velocity = original_velocity
	for npc in npc_physics_states:
		if is_instance_valid(npc):
			if npc_collision_states.has(npc):
				npc.collision_layer = int(npc_collision_states[npc][0])
				npc.collision_mask = int(npc_collision_states[npc][1])
			npc.set_physics_process(bool(npc_physics_states[npc]))
	_release_movement()


func _print_player_threshold_collision_diagnostics(player: PlayerController, house: Node3D, target: Vector3, direction_label: String) -> void:
	# Failure-only evidence from the final production move_and_slide frame. Keep
	# collider identity, contact point and normal together so a retry can
	# distinguish ramp, terrain, facade, door slab and furnishing collisions.
	var slide_contacts: Array[String] = []
	for collision_index in range(player.get_slide_collision_count()):
		var collision := player.get_slide_collision(collision_index)
		var collider: Object = collision.get_collider()
		slide_contacts.append("collider=%s normal=%s position=%s" % [
			_collision_collider_identity(collider),
			collision.get_normal(),
			collision.get_position(),
		])
	var space := player.get_world_3d().direct_space_state
	var forward_query := PhysicsRayQueryParameters3D.create(
		player.global_position+Vector3.UP*0.84,
		target+Vector3.UP*0.84
	)
	forward_query.exclude = [player.get_rid()]
	forward_query.collision_mask = player.collision_mask
	forward_query.collide_with_areas = false
	forward_query.collide_with_bodies = true
	var forward_hit := space.intersect_ray(forward_query)
	var floor_query := PhysicsRayQueryParameters3D.create(
		player.global_position+Vector3.UP*0.45,
		player.global_position+Vector3.DOWN*0.65
	)
	floor_query.exclude = [player.get_rid()]
	floor_query.collision_mask = player.collision_mask
	floor_query.collide_with_areas = false
	floor_query.collide_with_bodies = true
	var floor_hit := space.intersect_ray(floor_query)
	printerr("ALDORIA_THRESHOLD_COLLISION_DIAGNOSTIC house=%s direction=%s player_global=%s player_local=%s target_global=%s target_local=%s velocity=%s on_floor=%s on_wall=%s slide_contacts=%s forward_hit=%s floor_hit=%s" % [
		house.name,
		direction_label,
		player.global_position,
		house.to_local(player.global_position),
		target,
		house.to_local(target),
		player.velocity,
		player.is_on_floor(),
		player.is_on_wall(),
		str(slide_contacts),
		_collision_hit_summary(forward_hit),
		_collision_hit_summary(floor_hit),
	])


func _collision_hit_summary(hit: Dictionary) -> String:
	if hit.is_empty():
		return "none"
	return "collider=%s normal=%s position=%s" % [
		_collision_collider_identity(hit.get("collider") as Object),
		hit.get("normal",Vector3.ZERO),
		hit.get("position",Vector3.ZERO),
	]


func _collision_collider_identity(collider: Object) -> String:
	if collider == null:
		return "null"
	if collider is Node:
		var collider_node := collider as Node
		var collider_path := str(collider_node.get_path()) if collider_node.is_inside_tree() else "<off-tree>"
		return "%s path=%s class=%s" % [collider_node.name,collider_path,collider_node.get_class()]
	return "%s class=%s" % [str(collider),collider.get_class()]


func _drive_player_to(player: PlayerController, target: Vector3, maximum_frames: int, sprinting: bool) -> bool:
	Input.action_release("move_forward")
	Input.action_release("sprint")
	for _frame in range(maximum_frames):
		var offset := target - player.global_position
		offset.y = 0.0
		# The traversal gate below requires the capsule root to be at least one
		# metre beyond the facade.  A 0.72 m early-success radius could return at
		# 0.93 m and then falsely reject an otherwise unobstructed crossing.
		if offset.length() <= 0.50:
			_release_movement()
			return true
		player.yaw = PlayerController._yaw_for_forward(offset.normalized())
		Input.action_press("move_forward")
		if sprinting:
			Input.action_press("sprint")
		await get_tree().physics_frame
	_release_movement()
	return false


func _audit_npc_door_lifecycle(world, mode_name: String) -> void:
	var forge := world.get_node_or_null("Elian's Forge") as Node3D
	var door: DoorController = forge.find_child("Elian's Forge Door",true,false) as DoorController if forge else null
	var idle := _npc_by_id(world,"tomas")
	var routed := _npc_by_id(world,"elian")
	var player: PlayerController = world.player
	if forge == null or door == null or idle == null or routed == null or player == null:
		_expect(false, "%s: NPC door-lifecycle fixtures are incomplete" % mode_name)
		return
	var clock_was_processing := WorldClock.is_processing()
	WorldClock.set_process(false)
	var npc_states: Dictionary = {}
	var npc_physics: Dictionary = {}
	for npc in world.npcs:
		npc_states[npc] = npc.serialize_state()
		npc_physics[npc] = npc.is_physics_processing()
		npc.set_physics_process(false)
		npc.set("_managed_door",null)
		npc.set("_managed_door_should_close",false)
	var player_transform := player.global_transform
	var player_velocity := player.velocity
	var player_physics := player.is_physics_processing()
	var player_layer := player.collision_layer
	var player_mask := player.collision_mask
	var door_was_open := door.is_open
	door.set_open_state(false,false)
	# A Continue/load may reposition an NPC that was managing a doorway in the
	# previous live state. Restore must discard that transient ownership before the
	# saved door state is applied by WorldBuilder.
	routed.set("_managed_door",door)
	routed.set("_managed_door_should_close",true)
	routed.restore_state(npc_states[routed])
	_expect(routed.get("_managed_door") == null and not bool(routed.get("_managed_door_should_close")), "%s: NPC restore retained stale route-door ownership" % mode_name)

	# Merely standing beside a house cannot make its door relevant. Tomas receives
	# a completed zero-length route while inside the old radial opening distance.
	idle.global_position = forge.to_global(Vector3(-0.875,1.16,6.45))
	idle.velocity = Vector3.ZERO
	idle.set("_schedule_refresh",999.0)
	idle.set("_wander_timer",999.0)
	idle.call("_set_navigation_destination",idle.global_position,true)
	var idle_route: Array = idle.get("_route_points")
	idle.set("_route_index",idle_route.size())
	idle.set_physics_process(true)
	for _frame in range(75):
		await get_tree().physics_frame
	_expect(not door.is_open and idle.get("_managed_door") == null, "%s: idle NPC opened unrelated Elian's Forge door" % mode_name)
	idle.set_physics_process(false)
	idle.restore_state(npc_states[idle])

	# Route Elian from the yard to his authored indoor bed. A non-colliding player
	# fixture occupies the aperture: Elian must open and pass the relevant door,
	# but must defer closure until that occupancy is removed.
	player.set_physics_process(false)
	player.collision_layer = 0
	player.collision_mask = 0
	player.global_position = forge.to_global(Vector3(0.0,1.16,door.position.z))
	player.velocity = Vector3.ZERO
	routed.global_position = forge.to_global(Vector3(0.0,1.16,8.80))
	routed.velocity = Vector3.ZERO
	routed.set("_schedule_refresh",999.0)
	routed.set("_wander_timer",999.0)
	routed.call("_set_navigation_destination",routed.home_position,true)
	routed.set_physics_process(true)
	var opened_relevant_door := false
	var physically_passed := false
	for _frame in range(900):
		await get_tree().physics_frame
		opened_relevant_door = opened_relevant_door or door.is_open
		var routed_local := forge.to_local(routed.global_position)
		if routed_local.z < 4.10:
			physically_passed = true
			break
	_expect(opened_relevant_door and physically_passed, "%s: routed Elian did not open and physically pass the relevant Forge door (local=%s)" % [mode_name,forge.to_local(routed.global_position)])
	for _frame in range(90):
		await get_tree().physics_frame
	_expect(door.is_open, "%s: NPC closed the Forge door while its aperture was occupied" % mode_name)
	player.global_position = forge.to_global(Vector3(0.0,1.16,10.5))
	var closed_after_clear := false
	for _frame in range(180):
		await get_tree().physics_frame
		if not door.is_open:
			closed_after_clear = true
			break
	_expect(closed_after_clear, "%s: NPC-opened Forge door remained open after route and occupancy cleared" % mode_name)

	routed.set_physics_process(false)
	player.global_transform = player_transform
	player.velocity = player_velocity
	player.collision_layer = player_layer
	player.collision_mask = player_mask
	player.set_physics_process(player_physics)
	for npc in world.npcs:
		npc.restore_state(npc_states[npc])
		npc.set("_managed_door",null)
		npc.set("_managed_door_should_close",false)
		npc.set_physics_process(bool(npc_physics[npc]))
	door.set_open_state(door_was_open,false)
	WorldClock.set_process(clock_was_processing)


func _audit_osric_same_stable_transition(world, mode_name: String) -> void:
	var stable := world.get_node_or_null("Kingsmead Stable") as Node3D
	var osric := _npc_by_id(world,"osric")
	var door: DoorController = stable.find_child("Kingsmead Stable Door",true,false) as DoorController if stable else null
	if stable == null or osric == null or door == null:
		_expect(false, "%s: Osric same-stable route fixtures are incomplete" % mode_name)
		return
	var clock_was_processing := WorldClock.is_processing()
	WorldClock.set_process(false)
	var original_states: Dictionary = {}
	var original_physics: Dictionary = {}
	for npc in world.npcs:
		original_states[npc] = npc.serialize_state()
		original_physics[npc] = npc.is_physics_processing()
		npc.set_physics_process(false)
	var door_was_open := door.is_open
	door.set_open_state(false,false)
	var already_home: Array[Vector3] = world.plan_actor_route(osric.home_position,osric.home_position,0.45)
	_expect(already_home.size() == 1 and already_home[0].is_equal_approx(osric.home_position), "%s: zero-length same-stable route sends an arrived resident through an aisle loop (route=%s)" % [mode_name,already_home])
	osric.global_position = osric.home_position
	osric.velocity = Vector3.ZERO
	osric.set("_schedule_refresh",999.0)
	osric.set("_wander_timer",999.0)
	var planned: Array[Vector3] = world.plan_actor_route(osric.home_position,osric.work_position,0.45)
	var local_route: Array[Vector3] = []
	for point in planned:
		local_route.append(stable.to_local(point))
	var authored_stall_to_aisle := local_route.size() >= 3
	if authored_stall_to_aisle:
		authored_stall_to_aisle = (
			local_route[0].x <= -6.30 and local_route[0].z >= 3.55
			and absf(local_route[1].x) <= 0.05 and local_route[1].z >= 3.55
			and Vector2(local_route[-1].x,local_route[-1].z).distance_to(Vector2(stable.to_local(osric.work_position).x,stable.to_local(osric.work_position).z)) <= 0.05
		)
	_expect(authored_stall_to_aisle, "%s: Osric same-stable route omits the stall-to-front-aisle transition (route=%s)" % [mode_name,local_route])
	osric.call("_set_navigation_destination",osric.work_position,true)
	osric.set_physics_process(true)
	var reached_work := false
	for _frame in range(1200):
		await get_tree().physics_frame
		if Vector2(osric.global_position.x,osric.global_position.z).distance_to(Vector2(osric.work_position.x,osric.work_position.z)) < 1.05:
			reached_work = true
			break
	_expect(reached_work and not bool(osric.get("_route_blocked")), "%s: Osric could not physically transition from sleep stall to work aisle (local=%s)" % [mode_name,stable.to_local(osric.global_position)])
	_expect(not door.is_open, "%s: Osric same-stable route incorrectly opened the exterior stable door" % mode_name)

	osric.set_physics_process(false)
	for npc in world.npcs:
		npc.restore_state(original_states[npc])
		npc.set("_managed_door",null)
		npc.set("_managed_door_should_close",false)
		npc.set_physics_process(bool(original_physics[npc]))
	door.set_open_state(door_was_open,false)
	WorldClock.set_process(clock_was_processing)


func _release_movement() -> void:
	# Every controller-driving helper owns the complete movement input state.
	# Releasing all travel actions prevents a failed/early-returning route from
	# leaking synthetic input into the following physical acceptance gate.
	for action in [&"move_forward", &"move_back", &"move_left", &"move_right", &"sprint"]:
		Input.action_release(action)


func _audit_indoor_sleep_arrival(world, mode_name: String) -> void:
	var assignments := {
		"agnes":["The Crown & Hearth Inn",12.0],
		"elian":["Elian's Forge",10.0],
		"aelis":["West Farmhouse",11.0],
		"osric":["Kingsmead Stable",12.0],
		"maud":["Maud's Cottage",9.0],
	}
	var original_clock := WorldClock.serialize()
	var original_states: Dictionary = {}
	var original_doors: Dictionary = {}
	var original_schedule_refresh: Dictionary = {}
	WorldClock.call("_set_weather", "clear")
	WorldClock.set_time(22.0)
	for npc_id in assignments:
		var npc := _npc_by_id(world, npc_id)
		var house := world.get_node_or_null(str(assignments[npc_id][0])) as Node3D
		if npc == null or house == null:
			continue
		original_states[npc_id] = npc.serialize_state()
		original_schedule_refresh[npc_id] = float(npc.get("_schedule_refresh"))
		var door := house.find_child("%s Door" % house.name, true, false) as DoorController
		if door:
			original_doors[npc_id] = door.is_open
			door.set_open_state(true, false)
		var depth := float(assignments[npc_id][1])
		# Begin on ordinary bank/yard terrain outside the ramp, then traverse its
		# complete physical lead-in. Staging inside a solid wedge starts a capsule in
		# penetration and tests depenetration rather than a resident walking home.
		npc.global_position = house.to_global(Vector3(0.0, 2.0, depth * 0.5 + 3.75))
		npc.velocity = Vector3.ZERO
		npc.set("_schedule_refresh", 999.0)
		npc.set("_wander_timer", 999.0)
		npc.call("_apply_schedule_target", 22.0, true)
	for _frame in range(1200):
		await get_tree().physics_frame
	var sleep_animation_count := 0
	for npc_id in assignments:
		var npc := _npc_by_id(world, npc_id)
		if npc == null:
			continue
		var horizontal_distance := Vector2(npc.global_position.x,npc.global_position.z).distance_to(Vector2(npc.home_position.x,npc.home_position.z))
		var diagnostic_house := world.get_node_or_null(str(assignments[npc_id][0])) as Node3D
		var diagnostic_agent := npc.get("_agent") as NavigationAgent3D
		var diagnostic_route: Array = npc.get("_route_points")
		var diagnostic_local_route: Array[String] = []
		if diagnostic_house:
			for point in diagnostic_route:
				if point is Vector3:
					diagnostic_local_route.append(str(diagnostic_house.to_local(point)))
		var diagnostic_door: DoorController = null
		var diagnostic_hinge: Node3D = null
		if diagnostic_house:
			diagnostic_door = diagnostic_house.find_child("%s Door" % diagnostic_house.name,true,false) as DoorController
			if diagnostic_door:
				diagnostic_hinge = diagnostic_door.get_node_or_null("Hinge") as Node3D
		print("ALDORIA_INDOOR_ROUTE_DIAGNOSTIC id=%s local=%s home=%s velocity=%s route_index=%s route=%s agent_target=%s finished=%s door_open=%s hinge_y=%s" % [
			npc_id,
			diagnostic_house.to_local(npc.global_position) if diagnostic_house else npc.global_position,
			diagnostic_house.to_local(npc.home_position) if diagnostic_house else npc.home_position,
			npc.velocity,
			npc.get("_route_index"),
			diagnostic_local_route,
			diagnostic_house.to_local(diagnostic_agent.target_position) if diagnostic_house and diagnostic_agent else Vector3.ZERO,
			diagnostic_agent.is_navigation_finished() if diagnostic_agent else true,
			diagnostic_door.is_open if diagnostic_door else false,
			diagnostic_hinge.rotation.y if diagnostic_hinge else 0.0,
		])
		_expect(horizontal_distance < 1.05, "%s: %s failed to physically navigate through its door to the indoor bed anchor (%.2fm away)" % [mode_name,npc_id,horizontal_distance])
		if str(npc.get("_active_animation")) == "Sleep":
			sleep_animation_count += 1
		npc.restore_state(original_states[npc_id])
		npc.set("_schedule_refresh",float(original_schedule_refresh.get(npc_id,0.0)))
		var house := world.get_node_or_null(str(assignments[npc_id][0])) as Node3D
		var door := house.find_child("%s Door" % house.name, true, false) as DoorController
		if door:
			door.set_open_state(bool(original_doors.get(npc_id,false)), false)
	_expect(sleep_animation_count == assignments.size(), "%s: only %d/%d indoor residents reached their authored Sleep state" % [mode_name,sleep_animation_count,assignments.size()])
	WorldClock.restore(original_clock)


func _audit_obstacle_aware_routes(world, mode_name: String) -> void:
	var house := world.get_node_or_null("Guard House") as Node3D
	var npc := _npc_by_id(world, "bren")
	if house == null or npc == null or world.horses.is_empty():
		return
	# This gate authors a one-off production route, not a schedule transition.
	# Pause the clock emitter so its quarter-second schedule signal cannot replace
	# the target midway through the physical traversal; `_schedule_refresh` alone
	# does not suppress that independent signal.
	var clock_was_processing := WorldClock.is_processing()
	WorldClock.set_process(false)
	var original_npc := npc.serialize_state()
	var original_npc_schedule_refresh := float(npc.get("_schedule_refresh"))
	var npc_start := house.to_global(Vector3(-10.5,2.0,0.0))
	var npc_target := house.to_global(Vector3(10.5,0.2,0.0))
	npc_start.y = world.terrain_height(npc_start.x,npc_start.z)+0.08
	npc_target.y = world.terrain_height(npc_target.x,npc_target.z)+0.08
	npc.global_position = npc_start
	npc.velocity = Vector3.ZERO
	npc.set("_schedule_refresh",999.0)
	npc.set("_wander_timer",999.0)
	npc.set("_schedule_period","home")
	npc.set("_target",npc_target)
	var npc_agent := npc.find_child("NavigationAgent3D",true,false) as NavigationAgent3D
	if npc_agent:
		npc_agent.target_position = npc_target
	var npc_lateral := 0.0
	# The expanded collision-safe detour is roughly 35 m at the resident's 2 m/s
	# walk speed; allow the complete production route rather than timing out at 12s.
	for _frame in range(1200):
		await get_tree().physics_frame
		npc_lateral = maxf(npc_lateral,absf(house.to_local(npc.global_position).z))
		if Vector2(npc.global_position.x,npc.global_position.z).distance_to(Vector2(npc_target.x,npc_target.z)) < 1.0:
			break
	var npc_remaining := Vector2(npc.global_position.x,npc.global_position.z).distance_to(Vector2(npc_target.x,npc_target.z))
	print("ALDORIA_GUARD_NPC_ROUTE_DIAGNOSTIC local=%s target=%s velocity=%s route_index=%s route=%s agent_target=%s finished=%s" % [
		house.to_local(npc.global_position), house.to_local(npc_target), npc.velocity,
		npc.get("_route_index"), npc.get("_route_points"),
		house.to_local(npc_agent.target_position) if npc_agent else Vector3.ZERO,
		npc_agent.is_navigation_finished() if npc_agent else true,
	])
	_expect(npc_remaining < 1.25 and npc_lateral > 5.25, "%s: NPC route crossed/stalled on Guard House instead of steering around it (remaining=%.2f lateral=%.2f)" % [mode_name,npc_remaining,npc_lateral])
	npc.restore_state(original_npc)
	npc.set("_schedule_refresh",original_npc_schedule_refresh)

	var horse_body: CharacterBody3D = world.horses[1]
	var horse := horse_body.get_node("HorseController") as HorseController
	var original_horse_transform := horse_body.global_transform
	var original_horse_stamina := horse.stamina
	var original_player_transform: Transform3D = world.player.global_transform
	var original_player_velocity: Vector3 = world.player.velocity
	world.player.set_physics_process(false)
	world.player.global_position = npc_target
	world.player.velocity = Vector3.ZERO
	horse_body.global_position = npc_start
	horse_body.velocity = Vector3.ZERO
	horse.velocity = Vector3.ZERO
	horse.set_follow(true,false)
	var horse_lateral := 0.0
	for _frame in range(900):
		await get_tree().physics_frame
		horse_lateral = maxf(horse_lateral,absf(house.to_local(horse_body.global_position).z))
		if Vector2(horse_body.global_position.x,horse_body.global_position.z).distance_to(Vector2(world.player.global_position.x,world.player.global_position.z)) < HorseController.FOLLOW_STOP_DISTANCE + 0.6:
			break
	var horse_remaining := Vector2(horse_body.global_position.x,horse_body.global_position.z).distance_to(Vector2(world.player.global_position.x,world.player.global_position.z))
	var horse_agent := horse.find_child("MountNavigationAgent3D",true,false) as NavigationAgent3D
	var horse_collisions: Array[String] = []
	for collision_index in horse_body.get_slide_collision_count():
		var collision := horse_body.get_slide_collision(collision_index)
		var collider := collision.get_collider() as Node
		horse_collisions.append("%s normal=%s" % [collider.get_path() if collider else "<unknown>",collision.get_normal()])
	print("ALDORIA_GUARD_HORSE_ROUTE_DIAGNOSTIC local=%s target=%s velocity=%s route_index=%s route=%s agent_target=%s finished=%s follow=%s last_motion=%s collisions=%s" % [
		house.to_local(horse_body.global_position), house.to_local(world.player.global_position), horse.velocity,
		horse.get("_follow_route_index"), horse.get("_follow_route_points"),
		house.to_local(horse_agent.target_position) if horse_agent else Vector3.ZERO,
		horse_agent.is_navigation_finished() if horse_agent else true, horse.follow_player,
		horse_body.get_last_motion(), horse_collisions,
	])
	_expect(horse_remaining < HorseController.FOLLOW_STOP_DISTANCE + 0.8 and horse_lateral > 5.55, "%s: recalled horse crossed/stalled on Guard House instead of steering around it (remaining=%.2f lateral=%.2f)" % [mode_name,horse_remaining,horse_lateral])
	horse.set_follow(false,false)
	horse_body.global_transform = original_horse_transform
	horse_body.velocity = Vector3.ZERO
	horse.velocity = Vector3.ZERO
	horse.stamina = original_horse_stamina
	world.player.global_transform = original_player_transform
	world.player.velocity = original_player_velocity
	world.player.set_physics_process(true)
	WorldClock.set_process(clock_was_processing)


func _audit_bridge_corridor_traversal(world, mode_name: String, include_recalled_horse := true) -> void:
	var bridge_link := world.find_child("North Bridge constrained navigation link",true,false) as NavigationLink3D
	_expect(bridge_link != null and bridge_link.bidirectional, "%s: bridge has no constrained bidirectional navigation link" % mode_name)
	var continuous_deck := world.find_child("Continuous bridge deck surface",true,false) as StaticBody3D
	_expect(continuous_deck != null and continuous_deck.find_child("Seam-free bridge deck collision",true,false) is CollisionShape3D, "%s: bridge lacks the seam-free top-only deck collision" % mode_name)
	for plank_candidate in world.find_children("Bridge plank","Node3D",true,false):
		_expect(plank_candidate.find_children("*","CollisionShape3D",true,false).is_empty(), "%s: an individual bridge plank reintroduced a vertical collision seam" % mode_name)
	var region := world.find_child("WorldNavigation",true,false) as NavigationRegion3D
	if region:
		var corridor_vertices := 0
		var outside_vertices := 0
		for vertex in region.navigation_mesh.vertices:
			# Ignore the -100/-70 seam shared with ordinary bank polygons; internal
			# river-band vertices belong only to the clipped bridge corridor.
			if vertex.x > -99.9 and vertex.x < -70.1:
				corridor_vertices += 1
				if vertex.z < 4.64 or vertex.z > 11.36:
					outside_vertices += 1
		_expect(corridor_vertices >= 12 and outside_vertices == 0, "%s: bridge navigation is not clipped inside the physical rail corridor (vertices=%d outside=%d)" % [mode_name,corridor_vertices,outside_vertices])
	var player: PlayerController = world.player
	var original_transform := player.global_transform
	var original_velocity := player.velocity
	var west := Vector3(-113.0,world.terrain_height(-113.0,8.0)+2.0,8.0)
	var east := Vector3(-59.0,world.terrain_height(-59.0,8.0)+0.2,8.0)
	player.global_position = west
	player.velocity = Vector3.ZERO
	for _settle in range(12):
		await get_tree().physics_frame
	var east_crossing := await _drive_player_across_bridge(player,east,900)
	_expect(bool(east_crossing.get("reached",false)) and int(east_crossing.get("deck_samples",0)) >= 4 and float(east_crossing.get("minimum_deck_y",-INF)) >= BRIDGE_DECK_MIN_Y and float(east_crossing.get("maximum_centerline_error",INF)) < 3.35, "%s: physical bridge west→east failed/deviated/fell to riverbed (position=%s evidence=%s)" % [mode_name,player.global_position,east_crossing])
	var west_crossing := await _drive_player_across_bridge(player,west,900)
	_expect(bool(west_crossing.get("reached",false)) and int(west_crossing.get("deck_samples",0)) >= 4 and float(west_crossing.get("minimum_deck_y",-INF)) >= BRIDGE_DECK_MIN_Y and float(west_crossing.get("maximum_centerline_error",INF)) < 3.35, "%s: physical bridge east→west failed/deviated/fell to riverbed (position=%s evidence=%s)" % [mode_name,player.global_position,west_crossing])
	if not include_recalled_horse:
		# Horse-follow and mounted-contact behavior own separate release lanes. The
		# focused systems gate stops after proving the constrained nav corridor and
		# PlayerController collision in both directions, avoiding an art dependency.
		player.global_transform = original_transform
		player.velocity = original_velocity
		_release_movement()
		return

	# Route a production recalled horse across both directions. Unlike the player
	# pass, this consumes NavigationAgent3D path positions and the live bridge link;
	# a merely well-shaped NavigationMesh resource cannot satisfy arrival.
	var horse_body: CharacterBody3D = world.horses[1]
	var horse := horse_body.get_node("HorseController") as HorseController
	var original_horse_transform := horse_body.global_transform
	var original_horse_stamina := horse.stamina
	player.set_physics_process(false)
	player.global_position = east
	player.velocity = Vector3.ZERO
	horse_body.global_position = Vector3(-112.5,world.terrain_height(-112.5,8.0)+0.08,8.0)
	horse_body.velocity = Vector3.ZERO
	horse.velocity = Vector3.ZERO
	horse.set_follow(true,false)
	var horse_east := await _wait_for_horse_bridge_arrival(horse_body,horse,player.global_position,1050)
	_expect(bool(horse_east.get("reached",false)) and int(horse_east.get("deck_samples",0)) >= 4 and float(horse_east.get("minimum_deck_y",-INF)) >= BRIDGE_DECK_MIN_Y and float(horse_east.get("maximum_centerline_error",INF)) < 3.35, "%s: recalled horse did not navigate west→east on the physical deck (evidence=%s)" % [mode_name,horse_east])
	player.global_position = west
	var horse_west := await _wait_for_horse_bridge_arrival(horse_body,horse,player.global_position,1050)
	_expect(bool(horse_west.get("reached",false)) and int(horse_west.get("deck_samples",0)) >= 4 and float(horse_west.get("minimum_deck_y",-INF)) >= BRIDGE_DECK_MIN_Y and float(horse_west.get("maximum_centerline_error",INF)) < 3.35, "%s: recalled horse did not navigate east→west on the physical deck (evidence=%s)" % [mode_name,horse_west])
	horse.set_follow(false,false)
	horse_body.global_transform = original_horse_transform
	horse_body.velocity = Vector3.ZERO
	horse.velocity = Vector3.ZERO
	horse.stamina = original_horse_stamina
	player.global_transform = original_transform
	player.velocity = original_velocity
	player.set_physics_process(true)
	_release_movement()


func _drive_player_across_bridge(player: PlayerController, target: Vector3, maximum_frames: int) -> Dictionary:
	var minimum_deck_y := INF
	var maximum_centerline_error := 0.0
	var deck_samples := 0
	Input.action_release("move_forward")
	Input.action_release("sprint")
	for _frame in range(maximum_frames):
		var offset := target-player.global_position
		offset.y = 0.0
		if offset.length() <= 0.72:
			_release_movement()
			return {"reached":true,"minimum_deck_y":minimum_deck_y,"maximum_centerline_error":maximum_centerline_error,"deck_samples":deck_samples}
		if player.global_position.x >= -100.0 and player.global_position.x <= -72.0:
			deck_samples += 1
			minimum_deck_y = minf(minimum_deck_y,player.global_position.y)
			maximum_centerline_error = maxf(maximum_centerline_error,absf(player.global_position.z-8.0))
		player.yaw = PlayerController._yaw_for_forward(offset.normalized())
		Input.action_press("move_forward")
		Input.action_press("sprint")
		await get_tree().physics_frame
	_release_movement()
	return {"reached":false,"minimum_deck_y":minimum_deck_y,"maximum_centerline_error":maximum_centerline_error,"deck_samples":deck_samples}


func _wait_for_horse_bridge_arrival(horse_body: CharacterBody3D, horse: HorseController, target: Vector3, maximum_frames: int) -> Dictionary:
	var minimum_deck_y := INF
	var maximum_centerline_error := 0.0
	var deck_samples := 0
	for _frame in range(maximum_frames):
		if horse_body.global_position.x >= -100.0 and horse_body.global_position.x <= -72.0:
			deck_samples += 1
			minimum_deck_y = minf(minimum_deck_y,horse_body.global_position.y)
			maximum_centerline_error = maxf(maximum_centerline_error,absf(horse_body.global_position.z-8.0))
		var remaining := Vector2(horse_body.global_position.x,horse_body.global_position.z).distance_to(Vector2(target.x,target.z))
		if remaining < HorseController.FOLLOW_STOP_DISTANCE+0.8:
			return {"reached":true,"minimum_deck_y":minimum_deck_y,"maximum_centerline_error":maximum_centerline_error,"remaining":remaining,"deck_samples":deck_samples}
		await get_tree().physics_frame
	var agent := horse.get("_navigation_agent") as NavigationAgent3D
	var collisions: Array[String] = []
	for collision_index in horse_body.get_slide_collision_count():
		var collision := horse_body.get_slide_collision(collision_index)
		var collider := collision.get_collider() as Node
		collisions.append("%s normal=%s" % [collider.get_path() if collider else "<unknown>",collision.get_normal()])
	return {
		"reached":false,
		"minimum_deck_y":minimum_deck_y,
		"maximum_centerline_error":maximum_centerline_error,
		"remaining":Vector2(horse_body.global_position.x,horse_body.global_position.z).distance_to(Vector2(target.x,target.z)),
		"deck_samples":deck_samples,
		"position":horse_body.global_position,
		"last_motion":horse_body.get_last_motion(),
		"route_index":horse.get("_follow_route_index"),
		"route":horse.get("_follow_route_points"),
		"agent_target":agent.target_position if agent else Vector3.ZERO,
		"agent_finished":agent.is_navigation_finished() if agent else true,
		"collisions":collisions,
	}


func _audit_village_architecture(world, mode_name: String) -> void:
	# Each address owns a named silhouette/frontage signature. This protects the
	# visible anti-repetition pass from being reduced back to a shared cottage shell
	# while still allowing the detailed source models to evolve independently.
	var signatures := {
		"The Crown & Hearth Inn":"Inn corner oriel",
		"Elian's Forge":"Forge broad smoke stack",
		"West Farmhouse":"Farmhouse hayloft dormer",
		"Kingsmead Stable":"Stable louvred roof lantern",
		"Maud's Cottage":"Maud archive dormer",
		"Weaver's House":"Weaver north-light loom bay",
		"Miller's House":"Millhouse sack-hoist dormer",
		"Guard House":"Guard House projecting watch gallery",
		"Riverside Cottage":"Riverside net and eel-pot shed",
		"Granary":"Granary projecting sack hoist",
		"Chandler's House":"Chandler's wattle wax workshop",
		"North Lodge":"North Lodge deep traveller porch",
	}
	for house_name in signatures:
		var house := world.get_node_or_null(house_name) as Node3D
		_expect(house != null, "%s: missing village address %s" % [mode_name,house_name])
		if house:
			var marker_name := str(signatures[house_name])
			var marker := house.find_child(marker_name,true,false) as Node3D
			_expect(marker != null, "%s: %s lost distinct facade signature '%s'" % [mode_name,house_name,marker_name])
			if marker and house_name in ["Riverside Cottage","Chandler's House"]:
				_expect(bool(marker.get_meta("authored_in_merged_glb",false)) and str(marker.get_meta("source_asset","")).ends_with(".glb"), "%s: %s facade signature is not tied to its authored merged GLB" % [mode_name,house_name])
	var street_moments := [
		"Crown and Hearth morning delivery",
		"Forge roadside wheel repair",
		"Irregular market overflow goods",
		"Stable roadside grooming station",
	]
	for marker_name in street_moments:
		var marker := world.find_child(marker_name,true,false) as Node3D
		_expect(marker != null, "%s: missing occupied street moment '%s'" % [mode_name,marker_name])
		if marker:
			_expect(not marker.find_children("*","CollisionShape3D",true,false).is_empty(), "%s: street moment '%s' has no physical occupation" % [mode_name,marker_name])
			_expect(not marker.find_children("*","NavigationObstacle3D",true,false).is_empty(), "%s: street moment '%s' has no navigation avoidance" % [mode_name,marker_name])

func _audit_authored_world_visual_rebuild(world, mode_name: String) -> void:
	var interior_paths := {
		"The Crown & Hearth Inn":"res://assets/structures/kingsmead_inn_interior.glb",
		"Elian's Forge":"res://assets/structures/blacksmith_forge_interior.glb",
		"West Farmhouse":"res://assets/structures/westmere_farmhouse_interior.glb",
		"Kingsmead Stable":"res://assets/structures/timber_stable_interior.glb",
		"Maud's Cottage":"res://assets/structures/mauds_cottage_interior.glb",
	}
	var observed_interiors: Dictionary = {}
	for house_name in interior_paths:
		var house := world.get_node_or_null(house_name) as Node3D
		var model: Node3D = null
		if house:
			model = house.find_child("%s distinct authored interior" % house_name,true,false) as Node3D
		_expect(model != null, "%s: %s distinct authored interior model is missing" % [mode_name,house_name])
		if model:
			var path := str(model.get_meta("source_asset",""))
			observed_interiors[path] = true
			_expect(path == str(interior_paths[house_name]), "%s: %s loaded wrong interior asset %s" % [mode_name,house_name,path])
			_expect(model.scale.is_equal_approx(Vector3.ONE), "%s: %s interior uses runtime scale %s" % [mode_name,house_name,model.scale])
			_expect(is_zero_approx(float(model.get_meta("weather_exposure",-1.0))), "%s: %s interior is not marked fully sheltered" % [mode_name,house_name])
	_expect(observed_interiors.size() == 5, "%s: five enterable houses do not own five distinct interior assets" % mode_name)

	var cottage_paths := {
		"Maud's Cottage":"res://assets/structures/mauds_cottage.glb",
		"Riverside Cottage":"res://assets/structures/riverside_cottage.glb",
		"Chandler's House":"res://assets/structures/chandlers_house.glb",
	}
	var observed_cottages: Dictionary = {}
	for house_name in cottage_paths:
		var house := world.get_node_or_null(house_name) as Node3D
		var model: Node3D = null
		if house:
			model = house.find_child("%s authored exterior" % house_name,true,false) as Node3D
		_expect(model != null, "%s: %s dedicated authored exterior is missing" % [mode_name,house_name])
		if model:
			var path := str(model.get_meta("source_asset",""))
			observed_cottages[path] = true
			_expect(path == str(cottage_paths[house_name]) and model.scale.is_equal_approx(Vector3.ONE), "%s: %s still uses a shared/scaled cottage shell" % [mode_name,house_name])
	_expect(observed_cottages.size() == 3, "%s: dedicated cottages do not resolve to three unique source assets" % mode_name)
	var projection_count := 0
	for house_name in WorldBuilder.EXTERIOR_PROJECTION_SPECS:
		var house := world.get_node_or_null(house_name) as Node3D
		if house == null:
			continue
		for footprint in house.find_children("* authored projection footprint","Node3D",true,false):
			projection_count += 1
			_expect(footprint.find_child("Exact projection collision",true,false) is StaticBody3D, "%s: %s projection has no exact collision" % [mode_name,footprint.name])
			_expect(footprint.find_child("Exact projection avoidance",true,false) is NavigationObstacle3D, "%s: %s projection has no navigation footprint" % [mode_name,footprint.name])
	_expect(projection_count >= 30, "%s: authored exterior projection coverage is incomplete (%d)" % [mode_name,projection_count])

	var footprint_count := 0
	for footprint in world.find_children("Footprint terrain blend","MeshInstance3D",true,false):
		if footprint is MeshInstance3D:
			footprint_count += 1
	_expect(footprint_count == 12, "%s: expected one feathered terrain footprint per building, got %d" % [mode_name,footprint_count])
	var dressing := world.find_child("Kingsmead authored village dressing",true,false) as Node3D
	_expect(dressing != null and str(dressing.get_meta("source_asset","")) == "res://assets/structures/kingsmead_village_dressing.glb", "%s: authored village dressing asset is missing" % mode_name)

	var variant_lods: Dictionary = {}
	var understorey_clusters: Dictionary = {}
	var lod0_understorey_instances := 0
	for cover_node in world.find_children("Alderwood understorey *","MultiMeshInstance3D",true,false):
		var cover := cover_node as MultiMeshInstance3D
		var variant := str(cover.get_meta("understory_variant",""))
		var level := int(cover.get_meta("lod_level",-1))
		if not variant_lods.has(variant):
			variant_lods[variant] = {}
		variant_lods[variant][level] = true
		_expect(cover.visibility_range_fade_mode == GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF, "%s: understorey %s LOD%d has hard distance pop" % [mode_name,variant,level])
		if level == 0 and cover.multimesh:
			lod0_understorey_instances += cover.multimesh.instance_count
			understorey_clusters[int(cover.get_meta("understory_cluster",-1))] = true
	_expect(variant_lods.size() == 4, "%s: understorey does not expose four distinct authored variants" % mode_name)
	for variant in variant_lods:
		var levels: Dictionary = variant_lods[variant]
		_expect(levels.size() == 3, "%s: understorey %s lacks a complete three-level LOD set" % [mode_name,variant])
	_expect(lod0_understorey_instances == 1920, "%s: authored understorey distribution changed from 1,920 plants (%d)" % [mode_name,lod0_understorey_instances])
	_expect(understorey_clusters.size() == 4 and not understorey_clusters.has(-1), "%s: understorey runtime names/metadata do not expose all four forest clusters" % mode_name)

	var tree_variants: Dictionary = {}
	var faded_tree_found := false
	for child in world.get_children():
		if child is not Node3D or not child.has_meta("forest_variant"):
			continue
		tree_variants[str(child.get_meta("forest_variant"))] = true
		for geometry in child.find_children("*","GeometryInstance3D",true,false):
			if (geometry as GeometryInstance3D).visibility_range_fade_mode == GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF:
				faded_tree_found = true
	_expect(tree_variants.size() >= 5, "%s: forest silhouette distribution uses fewer than five authored/source variants" % mode_name)
	_expect(faded_tree_found, "%s: tree LODs do not use overlapping self-fade transitions" % mode_name)
	var tree_material_cache: Dictionary = world.get("_tree_material_cache")
	var wet_bark_found := false
	for cached_material in tree_material_cache.values():
		if cached_material is StandardMaterial3D and "cached wet bark" in (cached_material as StandardMaterial3D).resource_name:
			wet_bark_found = true
	_expect(tree_material_cache.size() > 0 and tree_material_cache.size() < 32, "%s: tree materials are not bounded/reused (cache=%d)" % [mode_name,tree_material_cache.size()])
	_expect(wet_bark_found, "%s: shared tree PBR cache has no weather-responsive bark" % mode_name)

	var ruins := world.find_child("Authored collapsed Alderwatch masonry",true,false) as Node3D
	var camp := world.find_child("Authored lived-in bandit camp",true,false) as Node3D
	_expect(ruins != null and str(ruins.get_meta("source_asset","")) == "res://assets/landmarks/alderwatch_ruins.glb", "%s: authored Alderwatch ruin asset is missing" % mode_name)
	_expect(camp != null and str(camp.get_meta("source_asset","")) == "res://assets/landmarks/alderwood_bandit_camp.glb", "%s: authored bandit camp asset is missing" % mode_name)


func _audit_all_npc_roles_and_schedules(world, mode_name: String) -> void:
	var expected := {
		"maud":"Village Steward", "osric":"Stablemaster", "elian":"Blacksmith",
		"agnes":"Innkeeper", "rowan":"Hunter", "tomas":"Merchant",
		"helena":"Herbalist", "bren":"Town Guard", "aelis":"Farmer",
		"corin":"Miller", "mira":"Weaver", "alden":"Ferryman",
	}
	var seen: Dictionary = {}
	for npc in world.npcs:
		_expect(expected.has(npc.npc_id), "%s: unexpected NPC id %s" % [mode_name, npc.npc_id])
		_expect(not seen.has(npc.npc_id), "%s: duplicate NPC id %s" % [mode_name, npc.npc_id])
		seen[npc.npc_id] = true
		_expect(npc.role == str(expected.get(npc.npc_id, "")), "%s: NPC %s role mismatch (%s)" % [mode_name, npc.npc_id, npc.role])
		_expect(npc.schedule != null, "%s: NPC %s has no NPCSchedule resource" % [mode_name, npc.npc_id])
		if npc.schedule == null:
			continue
		var schedule_asset := load("res://data/npc_schedules/%s.tres" % npc.npc_id) as NPCSchedule
		_expect(schedule_asset != null and npc.schedule.npc_id == schedule_asset.npc_id and npc.schedule.display_name == schedule_asset.display_name and npc.schedule.role == schedule_asset.role and npc.schedule.work_position == schedule_asset.work_position and npc.schedule.meal_position == schedule_asset.meal_position and npc.schedule.sleep_anchor_name == schedule_asset.sleep_anchor_name and npc.schedule.home_is_indoor == schedule_asset.home_is_indoor and is_equal_approx(npc.schedule.work_start, schedule_asset.work_start) and is_equal_approx(npc.schedule.meal_start, schedule_asset.meal_start) and is_equal_approx(npc.schedule.home_start, schedule_asset.home_start), "%s: NPC %s does not consume its authored schedule resource" % [mode_name, npc.npc_id])
		var expected_home := schedule_asset.home_position
		if schedule_asset.home_is_indoor:
			var sleep_anchor := world.find_child(schedule_asset.sleep_anchor_name, true, false) as Marker3D
			_expect(sleep_anchor != null, "%s: NPC %s has no authored indoor bed anchor '%s'" % [mode_name, npc.npc_id, schedule_asset.sleep_anchor_name])
			if sleep_anchor:
				expected_home = sleep_anchor.global_position
				var house := sleep_anchor.get_parent() as Node3D
				var local_anchor := house.to_local(sleep_anchor.global_position)
				_expect(absf(local_anchor.x) < 8.5 and absf(local_anchor.z) < 5.5 and local_anchor.y > 0.9, "%s: NPC %s bed anchor is not physically inside its furnished house" % [mode_name, npc.npc_id])
				_expect(house.find_child("*%s indoor sleeping pallet*" % npc.npc_id.capitalize(), true, false) != null, "%s: NPC %s indoor anchor has no visible sleeping pallet" % [mode_name, npc.npc_id])
		_expect(npc.schedule.home_position.distance_to(expected_home) < 0.001 and npc.home_position.distance_to(expected_home) < 0.001, "%s: NPC %s runtime home did not resolve to its authored sleep destination" % [mode_name, npc.npc_id])
		_expect(npc.schedule.npc_id == npc.npc_id and npc.schedule.display_name == npc.display_name and npc.schedule.role == npc.role, "%s: NPC %s schedule metadata is not wired to the controller" % [mode_name, npc.npc_id])
		for sample in [[8.0, npc.work_position, "work"], [12.25, npc.meal_position, "meal"], [22.0, npc.home_position, "home"]]:
			var hour: float = sample[0]
			var expected_target: Vector3 = sample[1]
			_expect(npc.schedule.target_for_hour(hour).distance_to(expected_target) < 0.001, "%s: NPC %s %s schedule target mismatch" % [mode_name, npc.npc_id, sample[2]])
			# This assertion validates the controller's authored schedule anchors,
			# independent of the normal same-band guard that preserves live wander.
			npc.call("_apply_schedule_target", hour, true)
			var runtime_target: Vector3 = npc.get("_target")
			_expect(runtime_target.distance_to(expected_target) < 0.001, "%s: NPC %s controller did not consume its %s schedule" % [mode_name, npc.npc_id, sample[2]])
	for npc_id in expected:
		_expect(seen.has(npc_id), "%s: required NPC role is absent: %s" % [mode_name, npc_id])
		var mercy_reaction := NPCController.outcome_reaction_for(npc_id, "Mercy")
		var justice_reaction := NPCController.outcome_reaction_for(npc_id, "Justice")
		_expect(not mercy_reaction.is_empty() and not justice_reaction.is_empty() and mercy_reaction != justice_reaction, "%s: NPC %s lacks distinct Mercy/Justice consequence dialogue" % [mode_name, npc_id])


func _audit_navigation_coverage(world, mode_name: String) -> void:
	var region := world.find_child("WorldNavigation", true, false) as NavigationRegion3D
	_expect(region != null and region.navigation_mesh != null, "%s: world navigation region/mesh is missing" % mode_name)
	if region == null or region.navigation_mesh == null:
		return
	var vertices := region.navigation_mesh.vertices
	_expect(region.navigation_mesh.get_polygon_count() >= 2400, "%s: navigation mesh is too sparse for the 600m region (polygons=%d)" % [mode_name, region.navigation_mesh.get_polygon_count()])
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	for vertex in vertices:
		min_x = minf(min_x, vertex.x)
		max_x = maxf(max_x, vertex.x)
		min_z = minf(min_z, vertex.z)
		max_z = maxf(max_z, vertex.z)
	_expect(min_x <= -295.0 and max_x >= 295.0 and min_z <= -295.0 and max_z >= 295.0, "%s: navigation does not span the authored 600x600m region (x %.1f..%.1f z %.1f..%.1f)" % [mode_name, min_x, max_x, min_z, max_z])
	for anchor in [Vector2(0, 0), Vector2(41, 28), Vector2(92, -138), Vector2(-86, 8)]:
		var nearest := INF
		for vertex in vertices:
			nearest = minf(nearest, Vector2(vertex.x, vertex.z).distance_to(anchor))
		_expect(nearest <= 9.0, "%s: navigation misses required village/stable/camp/bridge anchor %s (nearest %.2fm)" % [mode_name, anchor, nearest])


func _audit_runtime_materials(world: Node, mode_name: String) -> void:
	for node in world.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		for surface in mesh_instance.mesh.get_surface_count():
			_expect(mesh_instance.get_active_material(surface) != null, "%s: runtime mesh '%s' surface %d has no material" % [mode_name, str(world.get_path_to(mesh_instance)), surface])


func _audit_npc_head_gaze(world, mode_name: String) -> void:
	var original_player_position: Vector3 = world.player.global_position
	for npc in world.npcs:
		var skeleton := npc.get("_skeleton") as Skeleton3D
		var head_index: int = int(npc.get("_head_bone_index"))
		_expect(skeleton != null and head_index >= 0 and skeleton.get_bone_name(head_index) == &"head", "%s: NPC %s has no live head bone for contextual gaze" % [mode_name, npc.npc_id])
	var subject: NPCController = world.npcs[0]
	var subject_skeleton := subject.get("_skeleton") as Skeleton3D
	var subject_head_index: int = int(subject.get("_head_bone_index"))
	var head_position := subject_skeleton.global_transform * subject_skeleton.get_bone_global_pose(subject_head_index).origin
	# First let the real controller return its gaze layer to neutral and retain
	# the actual animated-bone pose. Private angle fields alone are not proof that
	# Skeleton3D received the layered rotation.
	world.player.global_position = head_position + Vector3(0.0, 0.0, 40.0)
	for _step in 12:
		subject.call("_update_head_look", 0.18)
	await get_tree().process_frame
	subject.call("_update_head_look", 0.18)
	var neutral_bone_rotation := subject_skeleton.get_bone_pose_rotation(subject_head_index)
	# NPCs have already begun following their schedules when this check runs, so
	# an arbitrary world-space offset can land directly in a turned NPC's local
	# forward direction and falsely report no gaze response. Place the target at a
	# deliberate off-axis angle in the live rig's coordinate frame instead.
	var rig_basis := subject_skeleton.global_transform.basis.orthonormalized()
	var target_head_position := head_position + rig_basis.x * 2.4 + rig_basis.z * 2.2
	world.player.global_position = target_head_position - Vector3.UP * 1.5
	for _step in 4:
		subject.call("_update_head_look", 0.18)
	await get_tree().process_frame
	subject.call("_update_head_look", 0.18)
	var yaw: float = float(subject.get("_head_yaw"))
	var pitch: float = float(subject.get("_head_pitch"))
	_expect(absf(yaw) > 0.02 or absf(pitch) > 0.02, "%s: NPC head gaze did not react to a nearby off-axis player" % mode_name)
	var gazed_bone_rotation := subject_skeleton.get_bone_pose_rotation(subject_head_index)
	var gaze_bone_delta := neutral_bone_rotation.angle_to(gazed_bone_rotation)
	_expect(gaze_bone_delta > 0.025, "%s: NPC gaze fields changed but the live Skeleton3D head bone did not rotate (delta=%.4f)" % [mode_name, gaze_bone_delta])
	world.player.global_position = head_position + Vector3(0.0, 0.0, 40.0)
	for _step in 12:
		subject.call("_update_head_look", 0.18)
	await get_tree().process_frame
	subject.call("_update_head_look", 0.18)
	var returned_bone_rotation := subject_skeleton.get_bone_pose_rotation(subject_head_index)
	var returned_delta := neutral_bone_rotation.angle_to(returned_bone_rotation)
	_expect(returned_delta < maxf(0.025, gaze_bone_delta * 0.45), "%s: NPC head bone did not return toward neutral after player left gaze range (delta=%.4f gaze=%.4f)" % [mode_name, returned_delta, gaze_bone_delta])
	world.player.global_position = original_player_position


func _audit_npc_wander_persistence(world, mode_name: String) -> void:
	var subject: NPCController = world.npcs[0]
	var original_weather: String = WorldClock.weather
	WorldClock.weather = "clear"
	subject.call("_apply_schedule_target", 8.0, true)
	var update_count: int = int(subject.get("_schedule_target_updates"))
	var wander_target: Vector3 = subject.work_position + Vector3(1.7, 0.0, -1.1)
	subject.set("_target", wander_target)
	var agent := subject.get("_agent") as NavigationAgent3D
	agent.target_position = wander_target
	for sample_hour in [8.01, 8.04, 8.08, 9.0, 11.95]:
		subject.call("_on_time_changed", sample_hour)
	var persisted_target: Vector3 = subject.get("_target")
	_expect(persisted_target.distance_to(wander_target) < 0.001, "%s: repeated work-band clock updates erased NPC wander target" % mode_name)
	_expect(int(subject.get("_schedule_target_updates")) == update_count, "%s: NPC repathed without a schedule-band change" % mode_name)
	subject.call("_on_time_changed", 12.25)
	var meal_target: Vector3 = subject.get("_target")
	_expect(meal_target.distance_to(subject.meal_position) < 0.001 and int(subject.get("_schedule_target_updates")) == update_count + 1, "%s: NPC did not repath once at a real work-to-meal schedule change" % mode_name)
	_expect(not bool(subject.call("_can_wander_at_work")), "%s: NPC can still wander during its meal hold" % mode_name)
	subject.call("_on_time_changed", 22.0)
	_expect(not bool(subject.call("_can_wander_at_work")), "%s: NPC can still wander after reaching its sleep/home period" % mode_name)
	WorldClock.weather = "rain"
	subject.call("_on_weather_changed", "rain")
	var rain_target: Vector3 = subject.get("_target")
	_expect(not bool(subject.call("_can_wander_at_work")) and rain_target.distance_to(subject.home_position) < 0.001, "%s: rain shelter can be overwritten by work wandering" % mode_name)
	WorldClock.weather = original_weather
	subject.call("_apply_schedule_target", WorldClock.hour, true)


func _audit_locked_home_navigation_arrival(world, mode_name: String) -> void:
	var locked_homes := {
		"rowan": "North Lodge",
		"tomas": "Miller's House",
		"helena": "Riverside Cottage",
		"alden": "Riverside Cottage",
		"bren": "Guard House",
		"corin": "Granary",
		"mira": "Weaver's House",
	}
	var original_clock: Dictionary = WorldClock.serialize()
	var original_states: Dictionary = {}
	WorldClock.call("_set_weather", "clear")
	WorldClock.set_time(22.0)
	for npc_id in locked_homes:
		var npc: NPCController = _npc_by_id(world, npc_id)
		var house := world.get_node_or_null(str(locked_homes[npc_id])) as Node3D
		_expect(npc != null and house != null, "%s: missing locked-home QA subject %s" % [mode_name, npc_id])
		if npc == null or house == null:
			continue
		original_states[npc_id] = npc.serialize_state()
		var local_anchor := house.to_local(npc.home_position)
		var obstacle := house.find_child("Building avoidance", true, false) as NavigationObstacle3D
		var outside_footprint := false
		if obstacle and obstacle.vertices.size() >= 3:
			var half_x := absf(obstacle.vertices[1].x)
			var half_z := absf(obstacle.vertices[2].z)
			outside_footprint = absf(local_anchor.x) > half_x + 0.2 or absf(local_anchor.z) > half_z + 0.2
		_expect(outside_footprint, "%s: %s home anchor remains inside the locked %s avoidance footprint" % [mode_name, npc_id, locked_homes[npc_id]])
		var outward := npc.home_position - house.global_position
		outward.y = 0.0
		outward = outward.normalized()
		var arrival_start := npc.home_position + outward * 1.7
		arrival_start.y = world.terrain_height(arrival_start.x, arrival_start.z) + 0.08
		npc.global_position = arrival_start
		npc.velocity = Vector3.ZERO
		npc.call("_apply_schedule_target", 22.0, true)
	# All seven agents travel concurrently; this is a real NavigationAgent3D
	# arrival check, not merely equality between resource and target vectors.
	for _frame in range(100):
		await get_tree().physics_frame
	for npc_id in locked_homes:
		var npc: NPCController = _npc_by_id(world, npc_id)
		if npc == null:
			continue
		var horizontal_distance := Vector2(npc.global_position.x, npc.global_position.z).distance_to(Vector2(npc.home_position.x, npc.home_position.z))
		var npc_agent := npc.find_child("NavigationAgent3D", true, false) as NavigationAgent3D
		var arrival_limit := npc_agent.target_desired_distance + 0.30 if npc_agent else 0.95
		_expect(horizontal_distance < arrival_limit, "%s: %s failed to navigate to reachable locked-home exterior (%.2fm away; declared limit %.2fm)" % [mode_name, npc_id, horizontal_distance, arrival_limit])
		npc.restore_state(original_states[npc_id])
	WorldClock.restore(original_clock)


func _audit_both_horses(world, mode_name: String) -> void:
	var player: PlayerController = world.player
	var ids: Dictionary = {}
	var stage := Vector3(0.0, world.terrain_height(0.0, 110.0) + 0.12, 110.0)
	for index in world.horses.size():
		var horse_body: CharacterBody3D = world.horses[index]
		var horse := horse_body.get_node_or_null("HorseController") as HorseController
		_expect(horse != null, "%s: horse %d has no production controller" % [mode_name, index])
		if horse == null:
			continue
		_expect(not ids.has(horse.mount_id), "%s: duplicate horse id %s" % [mode_name, horse.mount_id])
		ids[horse.mount_id] = true
		var mount_asset := load("res://data/mounts/%s.tres" % horse.mount_id) as MountDefinition
		_expect(mount_asset != null and horse.definition != null and horse.definition.id == mount_asset.id and horse.definition.display_name == mount_asset.display_name and is_equal_approx(horse.definition.walk_speed, mount_asset.walk_speed) and is_equal_approx(horse.definition.trot_speed, mount_asset.trot_speed) and is_equal_approx(horse.definition.gallop_speed, mount_asset.gallop_speed) and is_equal_approx(horse.definition.max_stamina, mount_asset.max_stamina), "%s: %s does not consume its authored mount resource" % [mode_name, horse.display_name])
		var expected_visual_path := "res://assets/animals/%s.glb" % horse.mount_id
		_expect(horse.resolved_visual_scene_path() == expected_visual_path, "%s: %s resolved a shared/fallback horse visual instead of %s" % [mode_name, horse.display_name, expected_visual_path])
		_expect(horse.required_markers_resolved(), "%s: %s did not resolve its authored seat, rein, stirrup, dismount and collision markers" % [mode_name, horse.display_name])
		var original_position := horse_body.global_position
		var horse_stage := stage + Vector3(float(index) * 5.0, 0.0, 0.0)
		horse_stage.y = world.terrain_height(horse_stage.x, horse_stage.z) + 1.15
		horse_body.global_position = horse_stage
		horse.brake_for_dismount()
		horse_body.rotation.y = 0.0
		# Production mounting begins beside the barrel.  Staging the player's
		# capsule at the horse body's exact centre made physics eject the first
		# subject and correctly caused `can_begin_mount()` to reject an airborne
		# actor, cascading into every Alder gait and dismount assertion.
		var player_stage := horse_stage + Vector3(1.55, 0.0, 0.0)
		player_stage.y = world.terrain_height(player_stage.x, player_stage.z) + 1.15
		player.global_position = player_stage
		player.velocity = Vector3.ZERO
		player.set("_action_animation_time", 0.0)
		player.dodge_timer = 0.0
		player.attack_window = 0.0
		for _ground_frame in range(45):
			await get_tree().physics_frame
			if player.is_on_floor() and horse_body.is_on_floor():
				break
		horse.interact(player)
		for _frame in range(2):
			await get_tree().physics_frame
		var visual := player.find_child("CharacterVisual", true, false) as Node3D
		_expect(player.mounted_horse == horse and horse.rider == player, "%s: %s cannot be mounted through production interaction" % [mode_name, horse.display_name])
		_expect(visual != null and player.mounted_rider_visual_ready(), "%s: rider vanished on %s" % [mode_name, horse.display_name])
		_expect(horse.selected_gait == HorseController.Gait.WALK, "%s: %s did not begin at an accessible walking gait" % [mode_name, horse.display_name])
		var maximum_seat_error := 0.0
		Input.action_press("move_forward")
		for _frame in range(36):
			await get_tree().physics_frame
			maximum_seat_error = maxf(maximum_seat_error, player.global_position.distance_to(horse.get_rider_position()))
		var walk_speed := Vector2(horse_body.velocity.x, horse_body.velocity.z).length()
		var walk_cadence_error := horse.gait_ground_speed_error()
		await _tap_action("sprint")
		for _frame in range(36):
			await get_tree().physics_frame
			maximum_seat_error = maxf(maximum_seat_error, player.global_position.distance_to(horse.get_rider_position()))
		var trot_speed := Vector2(horse_body.velocity.x, horse_body.velocity.z).length()
		var trot_cadence_error := horse.gait_ground_speed_error()
		await _tap_action("sprint")
		for _frame in range(48):
			await get_tree().physics_frame
			maximum_seat_error = maxf(maximum_seat_error, player.global_position.distance_to(horse.get_rider_position()))
		var gallop_speed := Vector2(horse_body.velocity.x, horse_body.velocity.z).length()
		var gallop_cadence_error := horse.gait_ground_speed_error()
		_audit_mounted_attachment_contacts(player, horse, mode_name, horse.display_name)
		print("ALDORIA_GAIT_DIAGNOSTIC horse=%s phase=before_slower gait=%d stamina=%.3f crouch_pressed=%s" % [horse.display_name,horse.selected_gait,horse.stamina,Input.is_action_pressed("crouch")])
		await _tap_action("crouch")
		print("ALDORIA_GAIT_DIAGNOSTIC horse=%s phase=after_slower gait=%d stamina=%.3f crouch_pressed=%s" % [horse.display_name,horse.selected_gait,horse.stamina,Input.is_action_pressed("crouch")])
		Input.action_release("move_forward")
		_expect(walk_speed > 0.3 and trot_speed > walk_speed + 1.5 and gallop_speed > trot_speed + 2.5, "%s: %s real gait inputs did not produce walk/trot/gallop speeds (%.2f/%.2f/%.2f)" % [mode_name, horse.display_name, walk_speed, trot_speed, gallop_speed])
		_expect(maxf(walk_cadence_error, maxf(trot_cadence_error, gallop_cadence_error)) <= 0.08, "%s: %s gait playback cadence does not match ground speed (errors=%.3f/%.3f/%.3f m/s)" % [mode_name, horse.display_name, walk_cadence_error, trot_cadence_error, gallop_cadence_error])
		_expect(horse.selected_gait == HorseController.Gait.TROT, "%s: %s slower-gait input did not return gallop to trot" % [mode_name, horse.display_name])
		_expect(maximum_seat_error < 0.05, "%s: rider has a one-frame lag behind the %s saddle (max_error=%.3f)" % [mode_name, horse.display_name, maximum_seat_error])
		_expect(not player.dismount() and player.mounted_horse == horse, "%s: %s allowed an unsafe high-speed dismount" % [mode_name, horse.display_name])
		horse.stamina = 0.0
		horse.call("_enforce_stamina_gait")
		_expect(horse.selected_gait == HorseController.Gait.WALK, "%s: exhausted %s did not demote to walk" % [mode_name, horse.display_name])
		horse.increase_gait()
		_expect(horse.selected_gait == HorseController.Gait.WALK, "%s: exhausted %s immediately accelerated back to trot" % [mode_name, horse.display_name])
		horse.stamina = HorseController.GAIT_RECOVERY_STAMINA
		horse.call("_enforce_stamina_gait")
		horse.increase_gait()
		_expect(horse.selected_gait == HorseController.Gait.TROT, "%s: recovered %s could not unlock trot" % [mode_name, horse.display_name])
		for _brake_frame in range(180):
			if horse.horizontal_speed() <= PlayerController.DISMOUNT_MAX_HORIZONTAL_SPEED:
				break
			await get_tree().physics_frame
		_expect(horse.horizontal_speed() <= PlayerController.DISMOUNT_MAX_HORIZONTAL_SPEED, "%s: %s did not slow enough to permit dismount" % [mode_name, horse.display_name])
		_expect(player.dismount(), "%s: %s rejected a safe stopped dismount" % [mode_name, horse.display_name])
		_expect(player.mounted_horse == null and horse.rider == null and visual != null and player.mounted_rider_visual_ready(), "%s: %s dismount failed or hid the player" % [mode_name, horse.display_name])
		_expect(horse.horizontal_speed() < 0.01 and Vector2(horse_body.velocity.x, horse_body.velocity.z).length() < 0.01, "%s: %s retained motion after dismount" % [mode_name, horse.display_name])
		_expect(not horse.find_children("*", "NavigationAgent3D", true, false).is_empty(), "%s: %s has no navigation agent for follow/recall" % [mode_name, horse.display_name])
		var follow_before: bool = horse.follow_player
		horse.toggle_follow()
		_expect(horse.follow_player != follow_before, "%s: %s follow/wait state did not toggle" % [mode_name, horse.display_name])
		horse.toggle_follow()
		horse_body.global_position = original_position
		horse_body.velocity = Vector3.ZERO
	_expect(ids.has("alder_courser") and ids.has("grey_destrier"), "%s: required two named horse definitions are not both live" % mode_name)


func _audit_mount_edge_cases(world, mode_name: String) -> void:
	var player: PlayerController = world.player
	var horse_body: CharacterBody3D = world.horses[0]
	var horse: HorseController = horse_body.get_node("HorseController")
	var other_body: CharacterBody3D = world.horses[1]
	var other: HorseController = other_body.get_node("HorseController")
	var original_player_transform := player.global_transform
	var original_horse_transform := horse_body.global_transform
	var original_other_transform := other_body.global_transform
	var original_mounts_enabled: bool = GameFlow.rules.mounts_enabled
	var stage := Vector3(188.0, world.terrain_height(188.0, 188.0) + 48.0, 188.0)
	var qa_floor := StaticBody3D.new()
	qa_floor.name = "QA safe dismount floor"
	var floor_collision := CollisionShape3D.new()
	var floor_shape := BoxShape3D.new()
	floor_shape.size = Vector3(18.0, 0.4, 18.0)
	floor_collision.shape = floor_shape
	qa_floor.add_child(floor_collision)
	add_child(qa_floor)
	qa_floor.global_position = stage + Vector3(0.0, -0.2, 0.0)
	horse.set_follow(false, false)
	other.set_follow(false, false)
	horse.brake_for_dismount()
	horse_body.global_position = stage + Vector3(0.0, 0.08, 0.0)
	horse_body.rotation.y = 0.0
	player.global_position = stage + Vector3(1.9, 0.08, 0.0)
	player.velocity = Vector3.ZERO
	player.set("_action_animation_time", 0.0)
	player.dodge_timer = 0.0
	player.attack_window = 0.0
	for _frame in range(20):
		await get_tree().physics_frame
	_expect(player.is_on_floor(), "%s: mount edge-case stage could not establish grounded player" % mode_name)

	GameFlow.rules.mounts_enabled = false
	horse.interact(player)
	_expect(player.mounted_horse == null and horse.get_interaction_prompt(player).is_empty(), "%s: mounts_enabled=false did not block the production horse interaction" % mode_name)
	GameFlow.rules.mounts_enabled = true
	player.velocity.y = 2.0
	horse.interact(player)
	_expect(player.mounted_horse == null, "%s: airborne player was allowed to mount" % mode_name)
	player.velocity = Vector3.ZERO
	player.global_position = stage + Vector3(1.9, 0.08, 0.0)
	for _frame in range(4):
		await get_tree().physics_frame

	player.attack_cooldown = 0.0
	player.attack_window = 0.0
	player.set("_stagger_timer", 0.0)
	player.set("_action_animation_time", 0.0)
	_expect(player.can_begin_mount(horse), "%s: grounded idle player was rejected before the guarded mount transition (floor=%s velocity=%s dodge=%.3f stagger=%.3f action=%.3f)" % [mode_name, player.is_on_floor(), player.velocity, player.dodge_timer, float(player.get("_stagger_timer")), float(player.get("_action_animation_time"))])
	horse.interact(player)
	_expect(player.mounted_horse == horse and horse.rider == player, "%s: guarded production interaction could not mount" % mode_name)
	player.call("_attack", false)
	_expect(is_zero_approx(player.attack_cooldown) and is_zero_approx(player.attack_window), "%s: mounted attack guard allowed a forbidden strike" % mode_name)
	var rider_visual := player.find_child("CharacterVisual", true, false) as Node3D
	_expect(rider_visual != null and player.mounted_rider_visual_ready(), "%s: guarded mount transition hid the rider" % mode_name)
	var camera_rid: RID = player.get("_mount_camera_rid")
	_expect(camera_rid.is_valid() and camera_rid == horse_body.get_rid(), "%s: mounted camera did not exclude the horse collision body" % mode_name)
	var boom := player.find_child("CameraBoom", true, false) as SpringArm3D
	var boom_before: float = boom.spring_length if boom else 0.0
	await get_tree().physics_frame
	await get_tree().process_frame
	_expect(boom != null and boom.spring_length > boom_before and boom.spring_length < PlayerController.MOUNT_CAMERA_BOOM_LENGTH, "%s: mounted camera boom snapped instead of easing toward its riding distance" % mode_name)

	var blockers: Array[StaticBody3D] = []
	for raw_candidate in horse.get_dismount_candidates():
		var candidate: Vector3 = raw_candidate
		var radial := candidate - horse_body.global_position
		radial.y = 0.0
		radial = radial.normalized()
		var blocker := StaticBody3D.new()
		blocker.name = "QA dismount clearance blocker"
		var blocker_collision := CollisionShape3D.new()
		var blocker_shape := BoxShape3D.new()
		blocker_shape.size = Vector3(1.4, 3.0, 0.22)
		blocker_collision.shape = blocker_shape
		blocker.add_child(blocker_collision)
		add_child(blocker)
		blocker.global_position = candidate - radial * 0.30 + Vector3.UP * 1.5
		blocker.look_at(blocker.global_position + radial, Vector3.UP)
		blockers.append(blocker)
	for _frame in range(4):
		await get_tree().physics_frame
	_expect(not player.dismount() and player.mounted_horse == horse and horse.rider == player, "%s: blocked dismount clipped the rider into nearby geometry" % mode_name)
	for blocker in blockers:
		blocker.queue_free()
	for _frame in range(3):
		await get_tree().physics_frame
	_expect(player.dismount(), "%s: clear dismount fallback remained locked after obstacles were removed" % mode_name)
	_expect(player.mounted_horse == null and horse.rider == null and horse.horizontal_speed() < 0.01, "%s: clear dismount did not stop and release the horse" % mode_name)

	# The last-ridden horse remains preferred even when the other horse is closer,
	# and recall is no longer limited to the former 24-metre radius.
	horse_body.global_position = stage + Vector3(40.0, 0.0, 0.0)
	other_body.global_position = player.global_position + Vector3(3.0, 0.0, 0.0)
	horse.set_follow(false, false)
	other.set_follow(false, false)
	player.call("_whistle_for_horse")
	_expect(horse.follow_player and not other.follow_player, "%s: distant whistle did not recall the preferred last-ridden horse" % mode_name)
	player.call("_whistle_for_horse")
	_expect(not horse.follow_player, "%s: second whistle did not put the preferred horse into wait" % mode_name)

	GameFlow.rules.mounts_enabled = original_mounts_enabled
	player.global_transform = original_player_transform
	player.velocity = Vector3.ZERO
	horse_body.global_transform = original_horse_transform
	horse.brake_for_dismount()
	other_body.global_transform = original_other_transform
	other.brake_for_dismount()
	qa_floor.queue_free()
	for _frame in range(3):
		await get_tree().physics_frame


func _audit_weather_and_day_progression(world, mode_name: String) -> void:
	var original := WorldClock.serialize()
	WorldClock.day = 7
	WorldClock.hour = 23.99
	WorldClock.call("_process", 2.0)
	_expect(WorldClock.day == 8 and WorldClock.hour < 0.1, "%s: day/night clock did not cross midnight deterministically (day=%d hour=%.3f)" % [mode_name, WorldClock.day, WorldClock.hour])
	WorldClock.call("_set_weather", "rain")
	await get_tree().process_frame
	var wetness_before := float(world.get("_surface_wetness"))
	world.call("_advance_surface_wetness",2.0)
	var rain_wetness := float(world.get("_surface_wetness"))
	var rain := world.get("_rain") as GPUParticles3D
	var splashes := world.get("_rain_splashes") as GPUParticles3D
	var puddles := world.get("_wet_puddles") as Node3D
	_expect(WorldClock.weather == "rain" and bool(world.get("_rain_weather_active")), "%s: rain weather did not enable the production weather state" % mode_name)
	# Dummy-renderer tests intentionally retain typed off-tree placeholders.  Only
	# claim rendered emission when the real particle node is attached; visual
	# captures remain the authority for the actual rain/splash draw passes.
	_expect(rain != null and (not rain.is_inside_tree() or rain.emitting), "%s: attached rain volume did not emit" % mode_name)
	_expect(splashes != null and (not splashes.is_inside_tree() or splashes.emitting), "%s: attached ground-splash volume did not emit" % mode_name)
	_expect(puddles != null and puddles.visible, "%s: rain weather did not reveal wet puddles" % mode_name)
	_expect(rain_wetness > wetness_before and rain_wetness < 1.0, "%s: wet surfaces jumped or failed to accumulate gradually (before=%.3f rain=%.3f)" % [mode_name,wetness_before,rain_wetness])
	for npc in world.npcs:
		npc.call("_on_weather_changed", "rain")
		var shelter_target: Vector3 = npc.get("_target")
		_expect(shelter_target.distance_to(npc.home_position) < 0.001, "%s: NPC %s did not shelter at home in rain" % [mode_name, npc.npc_id])
	WorldClock.call("_set_weather", "clear")
	await get_tree().process_frame
	world.call("_advance_surface_wetness",0.5)
	var drying_wetness := float(world.get("_surface_wetness"))
	_expect(not bool(world.get("_rain_weather_active")) and not rain.emitting and not splashes.emitting, "%s: clear weather did not disable active rain emission" % mode_name)
	_expect(drying_wetness < rain_wetness and drying_wetness > 0.0 and puddles.visible, "%s: soaked surfaces did not retain a gradual drying tail" % mode_name)
	world.call("_advance_surface_wetness",120.0)
	_expect(is_zero_approx(float(world.get("_surface_wetness"))) and not puddles.visible, "%s: clear weather never completed bounded surface drying" % mode_name)
	WorldClock.restore(original)


func _audit_save_restore_loop(world, hud: Node, mode: int, mode_name: String) -> void:
	save.clear_mode(mode)
	_expect(not save.has_save(mode), "%s: clean-save acceptance did not start clean" % mode_name)
	var player: PlayerController = world.player
	var horse_body: CharacterBody3D = world.horses[0]
	var horse: HorseController = horse_body.get_node("HorseController")
	var second_horse_body: CharacterBody3D = world.horses[1]
	var second_horse: HorseController = second_horse_body.get_node("HorseController")
	var original_player: Dictionary = player.serialize()
	var original_world: Dictionary = world.serialize()
	var original_quest: Dictionary = quest.serialize()
	var original_clock: Dictionary = WorldClock.serialize()
	var expected_gold := 61 + mode
	var expected_horse_position := Vector3(33.0 + mode, world.terrain_height(33.0 + mode, 24.0) + 1.0, 24.0)
	var expected_horse_rotation := 0.73
	var expected_second_rotation := -0.42
	var expected_yaw := 0.61
	var expected_pitch := -0.37
	var expected_health := 63.0 - float(mode) * 4.0
	var merchant: NPCController = _npc_by_id(world, "tomas")
	var merchant_stock: Array[Dictionary] = merchant.get("_merchant_stock")
	var expected_merchant_stock := 2 + mode
	var stock_entry: Dictionary = merchant_stock[0]
	stock_entry["stock"] = expected_merchant_stock
	merchant_stock[0] = stock_entry
	var saved_npc := world.npcs[0] as NPCController
	var expected_npc_position := saved_npc.global_position + Vector3(1.25, 0.0, -0.75)
	saved_npc.global_position = expected_npc_position
	saved_npc.set("_line_index", 3 + mode)
	var gatherable: Gatherable = null
	for child in world.get_children():
		if child is Gatherable:
			gatherable = child
			break
	var expected_respawn := 31.5 + mode
	if gatherable:
		gatherable.restore_state({"enabled": false, "respawn_remaining": expected_respawn})
	var saved_door: DoorController = null
	for child in world.find_children("*", "DoorController", true, false):
		var candidate := child as DoorController
		if candidate.enabled:
			saved_door = candidate
			break
	if saved_door:
		saved_door.set_open_state(true)
	var saved_bandit: BanditController = world.bandits[0] if not world.bandits.is_empty() else null
	if saved_bandit:
		saved_bandit.restore_state({
			"position": [saved_bandit.global_position.x, saved_bandit.global_position.y, saved_bandit.global_position.z],
			"state": int(BanditController.State.DEAD), "health": 0.0, "looted": true,
		})
	var quest_object := world.get_node_or_null("Abandoned Supply Cart") as QuestInteractable
	if quest_object:
		quest_object.enabled = false
		quest_object.interaction_prompt = "Already inspected"
	player.gold = expected_gold
	horse_body.global_position = expected_horse_position
	horse_body.rotation.y = expected_horse_rotation
	horse.stamina = 37.0 + mode
	second_horse_body.rotation.y = expected_second_rotation
	second_horse.stamina = 46.0 + mode
	second_horse.follow_player = true
	player.global_position = expected_horse_position
	player.yaw = expected_yaw
	player.pitch = expected_pitch
	player.health = expected_health
	player.weapon_drawn = false
	player.mount(horse, true)
	WorldClock.set_time(16.5)
	WorldClock.call("_set_weather", "overcast")
	WorldClock.set("_weather_timer", 47.25)
	var payload := {
		"player": player.serialize(),
		"world": world.serialize(),
		"quest": quest.serialize(),
		"clock": WorldClock.serialize(),
	}
	_expect(save.save_game(payload), "%s: production save service rejected a full world payload" % mode_name)
	player.dismount(true)
	player.gold = 0
	player.global_position = Vector3.ZERO
	horse_body.global_position = Vector3.ZERO
	horse_body.rotation.y = 0.0
	horse.stamina = horse.definition.max_stamina
	second_horse_body.rotation.y = 0.0
	second_horse.stamina = second_horse.definition.max_stamina
	second_horse.follow_player = false
	var mutated_stock_entry: Dictionary = merchant_stock[0]
	mutated_stock_entry["stock"] = 0
	merchant_stock[0] = mutated_stock_entry
	saved_npc.global_position = Vector3.ZERO
	saved_npc.set("_line_index", 0)
	if gatherable:
		gatherable.restore_state({"enabled": true, "respawn_remaining": 0.0})
	if saved_door:
		saved_door.set_open_state(false)
	if saved_bandit:
		saved_bandit.restore_state({"state": int(BanditController.State.PATROL), "health": 85.0, "looted": false})
	if quest_object:
		quest_object.enabled = true
	WorldClock.set_time(2.0)
	WorldClock.set("_weather_timer", 2.0)
	var restored: Dictionary = save.load_game(mode)
	_expect(not restored.is_empty(), "%s: production save could not be loaded" % mode_name)
	player.restore(restored.get("player", {}))
	quest.restore(restored.get("quest", {}))
	world.restore(restored.get("world", {}))
	WorldClock.restore(restored.get("clock", {}))
	hud.call("sync_restored_player_state")
	var rider_visual := player.find_child("CharacterVisual", true, false) as Node3D
	var body_collision := player.get("_body_collision") as CollisionShape3D
	_expect(player.gold == expected_gold and is_equal_approx(player.yaw, expected_yaw) and is_equal_approx(player.pitch, expected_pitch) and is_equal_approx(player.health, expected_health) and not player.weapon_drawn, "%s: player/camera/health/weapon state did not round-trip through production save/load" % mode_name)
	var restored_vitals := hud.get("_vitals_panel") as Control
	_expect(is_zero_approx(float(hud.get("_recent_damage_remaining"))) and restored_vitals != null and not restored_vitals.visible, "%s: wounded Continue was misclassified as fresh combat damage" % mode_name)
	_expect(horse_body.global_position.distance_to(expected_horse_position) < 0.01, "%s: horse state did not round-trip through production save/load" % mode_name)
	_expect(is_equal_approx(horse_body.rotation.y, expected_horse_rotation) and is_equal_approx(horse.stamina, 37.0 + mode), "%s: ridden horse rotation/stamina did not persist" % mode_name)
	_expect(is_equal_approx(second_horse_body.rotation.y, expected_second_rotation) and is_equal_approx(second_horse.stamina, 46.0 + mode) and second_horse.follow_player, "%s: waiting horse rotation/stamina/follow state did not persist" % mode_name)
	_expect(player.mounted_horse == horse and horse.rider == player and rider_visual != null and player.mounted_rider_visual_ready(), "%s: saved mounted relation did not restore a visible rider" % mode_name)
	_expect(saved_npc.global_position.distance_to(expected_npc_position) < 0.01 and int(saved_npc.get("_line_index")) == 3 + mode, "%s: NPC position/dialogue line did not persist" % mode_name)
	var restored_stock: Array = merchant.get("_merchant_stock")
	_expect(int(restored_stock[0].get("stock", -1)) == expected_merchant_stock, "%s: merchant stock did not persist" % mode_name)
	if gatherable:
		_expect(not gatherable.enabled and absf(float(gatherable.get("_respawn_remaining")) - expected_respawn) < 0.1, "%s: gatherable availability/respawn remainder did not persist" % mode_name)
	if saved_door:
		var hinge := saved_door.get_node_or_null("Hinge") as Node3D
		_expect(saved_door.is_open and hinge != null and is_equal_approx(hinge.rotation.y, deg_to_rad(saved_door.open_angle)), "%s: door open transform did not persist" % mode_name)
	if saved_bandit:
		_expect(saved_bandit.state == BanditController.State.DEAD and bool(saved_bandit.get("_looted")) and not saved_bandit.is_in_group("damageable") and not saved_bandit.interaction.enabled, "%s: defeated/looted bandit respawned after load" % mode_name)
	if quest_object:
		_expect(quest_object.enabled and quest_object.interaction_prompt == "Inspect the abandoned cart", "%s: quest flags did not repair an inconsistent disabled world clue" % mode_name)
	_expect(is_equal_approx(WorldClock.hour, 16.5) and WorldClock.weather == "overcast" and absf(float(WorldClock.get("_weather_timer")) - 47.25) < 0.1, "%s: clock/weather cycle did not round-trip through production save/load" % mode_name)
	await get_tree().physics_frame
	await get_tree().process_frame
	_expect(player.global_position.distance_to(horse.get_rider_position()) < 0.05 and body_collision != null and body_collision.disabled, "%s: restored rider overlaps the horse or has active body collision" % mode_name)
	player.restore(original_player)
	quest.restore(original_quest)
	world.restore(original_world)
	WorldClock.restore(original_clock)
	hud.call("sync_restored_player_state")
	await get_tree().process_frame
	save.clear_mode(mode)


func _audit_quest_object_reconciliation(world, mode_name: String) -> void:
	var original_quest: Dictionary = quest.serialize()
	var original_world_objects: Array = world.serialize().get("quest_objects",[])
	var progressed_flags: Dictionary = {}
	var inverse_world_objects: Array[Dictionary] = []
	var authored_prompts: Dictionary = {}
	var subjects: Dictionary = {}
	for index in QUEST_OBJECT_SPECS.size():
		var object_name := str(QUEST_OBJECT_SPECS[index][0])
		var flag := str(QUEST_OBJECT_SPECS[index][1])
		var subject := world.get_node_or_null(object_name) as QuestInteractable
		_expect(subject != null, "%s: quest reconciliation subject is missing: %s" % [mode_name,object_name])
		if subject == null:
			continue
		subjects[object_name] = subject
		authored_prompts[object_name] = subject.interaction_prompt
		var consumed := index % 2 == 0
		if consumed:
			progressed_flags[flag] = true
		# Feed the exact inverse of quest authority to WorldBuilder.restore: every
		# consumed clue claims to be live, and every unearned clue claims to be gone.
		inverse_world_objects.append({
			"id":object_name,
			"enabled":consumed,
			"prompt":str(authored_prompts[object_name]) if consumed else "Already inspected",
		})
	quest.restore({"schema_version":3,"active":true,"completed":false,"stage":0,"flags":progressed_flags,"outcome":""})
	world.restore({"quest_objects":inverse_world_objects})
	var consumed_count := 0
	var required_count := 0
	for index in QUEST_OBJECT_SPECS.size():
		var object_name := str(QUEST_OBJECT_SPECS[index][0])
		var subject := subjects.get(object_name) as QuestInteractable
		if subject == null:
			continue
		var consumed := index % 2 == 0
		if consumed:
			consumed_count += 1
			_expect(not subject.enabled and subject.interaction_prompt == "Already inspected", "%s: restore resurrected consumed quest clue %s" % [mode_name,object_name])
		else:
			required_count += 1
			_expect(subject.enabled and subject.interaction_prompt == str(authored_prompts[object_name]), "%s: restore disabled unearned quest clue %s or retained stale prompt '%s'" % [mode_name,object_name,subject.interaction_prompt])
	_expect(consumed_count == 8 and required_count == 8, "%s: quest reconciliation matrix did not cover all 16 world clues (%d consumed, %d unearned)" % [mode_name,consumed_count,required_count])
	quest.restore(original_quest)
	world.restore({"quest_objects":original_world_objects})


func _audit_adventure_quest_branches(world, hud: Node, mode_name: String) -> void:
	var maud: NPCController = _npc_by_id(world, "maud")
	var osric: NPCController = _npc_by_id(world, "osric")
	var elian: NPCController = _npc_by_id(world, "elian")
	var mira: NPCController = _npc_by_id(world, "mira")
	var agnes: NPCController = _npc_by_id(world, "agnes")
	var tomas: NPCController = _npc_by_id(world, "tomas")
	var alden: NPCController = _npc_by_id(world, "alden")
	var corin: NPCController = _npc_by_id(world, "corin")
	var helena: NPCController = _npc_by_id(world, "helena")
	var rowan: NPCController = _npc_by_id(world, "rowan")
	var bren: NPCController = _npc_by_id(world, "bren")
	var aelis: NPCController = _npc_by_id(world, "aelis")
	var required_npcs := [maud, osric, elian, mira, agnes, tomas, alden, corin, helena, rowan, bren, aelis]
	var missing_npc := false
	for npc_index in required_npcs.size():
		_expect(required_npcs[npc_index] != null, "%s: required quest NPC is missing at chain index %d" % [mode_name, npc_index])
		missing_npc = missing_npc or required_npcs[npc_index] == null
	if missing_npc:
		return

	var objects: Dictionary = {}
	var authored_prompts: Dictionary = {}
	for spec in QUEST_OBJECT_SPECS:
		var object_name := str(spec[0])
		var object := world.get_node_or_null(object_name) as QuestInteractable
		_expect(object != null, "%s: environmental quest chain is missing '%s'" % [mode_name, object_name])
		if object:
			objects[object_name] = object
			authored_prompts[object_name] = object.interaction_prompt
	if objects.size() != QUEST_OBJECT_SPECS.size():
		return

	var cart: QuestInteractable = objects["Abandoned Supply Cart"]
	var harness: QuestInteractable = objects["Cut Cart Harness"]
	var grain: QuestInteractable = objects["Spilled Grain Trail"]
	var loomcloth: QuestInteractable = objects["Torn Loomcloth"]
	var trail_fork: QuestInteractable = objects["Rowan Trail Fork"]
	var bridle: QuestInteractable = objects["Broken Bridle Sign"]
	var tracks: QuestInteractable = objects["Alderwood Tracks"]
	var ruin_fire: QuestInteractable = objects["Cold Raider Fire"]
	var manifest: QuestInteractable = objects["Stolen Cart Manifest"]
	var signal_chart: QuestInteractable = objects["Alderwatch Signal Chart"]
	var river_landing: QuestInteractable = objects["Abandoned River Landing"]
	var west_overlook: QuestInteractable = objects["West Camp Overlook"]
	var east_overlook: QuestInteractable = objects["East Camp Overlook"]
	var ledger: QuestInteractable = objects["Bandit Ledger"]
	var medicine: QuestInteractable = objects["Empty Medicine Cache"]
	var supplies: QuestInteractable = objects["Stolen Supplies"]

	# Every future clue must remain available when discovered early. The previous
	# three-object flow only protected cart/tracks and could still soft-lock any
	# newly authored one-shot clue before its service stage accepted the flag.
	quest.reset()
	for object_name in objects:
		var object: QuestInteractable = objects[object_name]
		object.enabled = true
		object.interaction_prompt = str(authored_prompts[object_name])
		object.interact(world.player)
		_expect(object.enabled, "%s: early click consumed future quest object '%s'" % [mode_name, object_name])
	for spec in QUEST_OBJECT_SPECS:
		_expect(not quest.flags.has(str(spec[1])), "%s: early click incorrectly recorded future flag '%s'" % [mode_name, spec[1]])
	_expect(not quest.active and quest.flags.is_empty(), "%s: early quest-object sweep started or polluted the quest" % mode_name)
	var early_payload := {
		"player": world.player.serialize(),
		"world": world.serialize(),
		"quest": quest.serialize(),
		"clock": WorldClock.serialize(),
	}
	_expect(save.save_game(early_payload), "%s: early-discovery quest state could not be saved" % mode_name)
	var early_reload: Dictionary = save.load_game(ADVENTURE_MODE)
	quest.restore(early_reload.get("quest", {}))
	world.restore(early_reload.get("world", {}))
	for object_name in objects:
		_expect((objects[object_name] as QuestInteractable).enabled, "%s: save/reload made early-discovered '%s' unavailable" % [mode_name, object_name])
	_expect(not quest.active and quest.flags.is_empty(), "%s: save/reload promoted early-discovery state" % mode_name)
	save.clear_mode(ADVENTURE_MODE)

	for outcome_index in 2:
		var outcome := "Mercy" if outcome_index == 0 else "Justice"
		quest.reset()
		save.clear_mode(ADVENTURE_MODE)
		for object_name in objects:
			var object: QuestInteractable = objects[object_name]
			object.enabled = true
			object.interaction_prompt = str(authored_prompts[object_name])
		var gold_before: int = world.player.gold
		var reward_id := "kingsmead_favour" if outcome == "Mercy" else "royal_writ"
		var reward_before := int(world.player.inventory.get(reward_id, 0))
		var supplies_before := int(world.player.inventory.get("stolen_supplies", 0))

		maud.interact(world.player)
		_expect(quest.active and quest.stage == 1 and get_tree().paused and str(hud.get("_modal_kind")) == "dialogue", "%s: %s branch did not start through Steward Maud's gameplay-locking dialogue" % [mode_name, outcome])
		osric.interact(world.player)
		_expect(quest.stage == 1 and bool(quest.flags.get("spoke_osric", false)), "%s: %s branch skipped or lost Osric's harness evidence" % [mode_name, outcome])
		elian.interact(world.player)
		_expect(quest.stage == 1 and bool(quest.flags.get("spoke_elian", false)), "%s: %s branch advanced before the complete village timeline" % [mode_name, outcome])
		mira.interact(world.player)
		agnes.interact(world.player)
		tomas.interact(world.player)
		alden.interact(world.player)
		_expect(quest.stage == 1 and bool(quest.flags.get("spoke_alden", false)), "%s: %s branch advanced before the miller's final timeline evidence" % [mode_name, outcome])
		corin.interact(world.player)
		_expect(quest.stage == 2 and bool(quest.flags.get("spoke_corin", false)), "%s: %s branch did not complete the seven-witness investigation" % [mode_name, outcome])
		cart.interact(world.player)
		_expect(quest.stage == 3 and not cart.enabled, "%s: %s branch did not inspect and consume the abandoned cart" % [mode_name, outcome])

		harness.interact(world.player)
		_expect(quest.stage == 3 and not harness.enabled and grain.enabled and bool(quest.flags.get("harness_examined", false)) and not bool(quest.flags.get("grain_trail_found", false)), "%s: %s branch did not hold after only one wreck clue" % [mode_name, outcome])
		var wreck_payload := {
			"player": world.player.serialize(),
			"world": world.serialize(),
			"quest": quest.serialize(),
			"clock": WorldClock.serialize(),
		}
		_expect(save.save_game(wreck_payload), "%s: %s partial wreck-clue state could not be saved" % [mode_name, outcome])
		harness.enabled = true
		grain.enabled = false
		quest.reset()
		var wreck_reload: Dictionary = save.load_game(ADVENTURE_MODE)
		quest.restore(wreck_reload.get("quest", {}))
		world.restore(wreck_reload.get("world", {}))
		_expect(quest.stage == 3 and not harness.enabled and grain.enabled and bool(quest.flags.get("harness_examined", false)) and not bool(quest.flags.get("grain_trail_found", false)), "%s: %s partial wreck-clue save/reload lost sibling availability" % [mode_name, outcome])
		grain.interact(world.player)
		_expect(quest.stage == 3 and not grain.enabled and loomcloth.enabled, "%s: %s branch advanced before recovering Mira's loomcloth" % [mode_name, outcome])
		loomcloth.interact(world.player)
		_expect(quest.stage == 4 and not loomcloth.enabled, "%s: %s branch did not finish the wreck search" % [mode_name, outcome])
		rowan.interact(world.player)
		_expect(quest.stage == 5 and bool(quest.flags.get("spoke_rowan", false)), "%s: %s branch did not receive Rowan's route interpretation" % [mode_name, outcome])
		trail_fork.interact(world.player)
		_expect(quest.stage == 5 and not trail_fork.enabled and bridle.enabled, "%s: %s branch advanced before both Rowan trail signs" % [mode_name, outcome])
		bridle.interact(world.player)
		_expect(quest.stage == 6 and not bridle.enabled, "%s: %s branch did not complete Rowan's marked route" % [mode_name, outcome])
		tracks.interact(world.player)
		_expect(quest.stage == 6 and not tracks.enabled, "%s: %s branch advanced before Helena identified the alder-ridge plants" % [mode_name, outcome])
		helena.interact(world.player)
		_expect(quest.stage == 7 and bool(quest.flags.get("spoke_helena_tracks", false)), "%s: %s branch did not confirm the alder-ridge route with Helena" % [mode_name, outcome])
		ruin_fire.interact(world.player)
		_expect(quest.stage == 7 and not ruin_fire.enabled and manifest.enabled, "%s: %s branch advanced before both Alderwatch clues" % [mode_name, outcome])
		manifest.interact(world.player)
		_expect(quest.stage == 7 and not manifest.enabled and signal_chart.enabled, "%s: %s branch advanced before finding Alderwatch's signal chart" % [mode_name, outcome])
		signal_chart.interact(world.player)
		_expect(quest.stage == 8 and not signal_chart.enabled, "%s: %s branch did not complete the Old Alderwatch search" % [mode_name, outcome])

		alden.interact(world.player)
		_expect(quest.stage == 8 and bool(quest.flags.get("spoke_alden_manifest", false)), "%s: %s branch skipped the ferryman's forged-levy reading" % [mode_name, outcome])
		river_landing.interact(world.player)
		_expect(quest.stage == 8 and not river_landing.enabled, "%s: %s branch advanced before both camp overlooks" % [mode_name, outcome])
		west_overlook.interact(world.player)
		_expect(quest.stage == 8 and not west_overlook.enabled and east_overlook.enabled and bool(quest.flags.get("west_overlook_scouted", false)) and not bool(quest.flags.get("east_overlook_scouted", false)), "%s: %s branch did not hold after one camp overlook" % [mode_name, outcome])
		var overlook_payload := {
			"player": world.player.serialize(),
			"world": world.serialize(),
			"quest": quest.serialize(),
			"clock": WorldClock.serialize(),
		}
		_expect(save.save_game(overlook_payload), "%s: %s partial overlook state could not be saved" % [mode_name, outcome])
		west_overlook.enabled = true
		east_overlook.enabled = false
		quest.reset()
		var overlook_reload: Dictionary = save.load_game(ADVENTURE_MODE)
		quest.restore(overlook_reload.get("quest", {}))
		world.restore(overlook_reload.get("world", {}))
		_expect(quest.stage == 8 and not west_overlook.enabled and east_overlook.enabled and bool(quest.flags.get("west_overlook_scouted", false)) and not bool(quest.flags.get("east_overlook_scouted", false)), "%s: %s partial overlook save/reload lost sibling availability" % [mode_name, outcome])
		east_overlook.interact(world.player)
		_expect(quest.stage == 9 and not east_overlook.enabled, "%s: %s branch did not complete two-sided camp scouting" % [mode_name, outcome])
		ledger.interact(world.player)
		_expect(quest.stage == 9 and not ledger.enabled and medicine.enabled, "%s: %s branch advanced before both camp evidence objects" % [mode_name, outcome])
		medicine.interact(world.player)
		_expect(quest.stage == 9 and not medicine.enabled, "%s: %s branch advanced before Tomas authenticated the ledger" % [mode_name, outcome])
		tomas.interact(world.player)
		_expect(quest.stage == 10 and bool(quest.flags.get("spoke_tomas_ledger", false)), "%s: %s branch did not unlock stage-10 recovery after authenticating the ledger" % [mode_name, outcome])

		# Stage 10 supports both authored infiltration resolutions. Standing recovery
		# is rejected while defenders live, and crouching is rejected as soon as any
		# defender is investigating, chasing, or attacking.
		var branch_bandit_states: Array[int] = []
		for bandit in world.bandits:
			branch_bandit_states.append(bandit.state)
			bandit.state = BanditController.State.PATROL
		supplies.interact(world.player)
		_expect(quest.stage == 10 and supplies.enabled and int(world.player.inventory.get("stolen_supplies", 0)) == supplies_before, "%s: %s branch allowed unsecured standing recovery at stage 10" % [mode_name, outcome])
		var alert_bandit: BanditController = world.bandits[0]
		# This branch test calls interactables directly while dialogue keeps the
		# SceneTree paused, so PlayerController's normal physics tick cannot resolve
		# the raw crouch action. Set the same resolved stance that production input
		# owns; raw-input-vs-mounted behavior is covered by the focused unit test.
		world.player.call("_set_crouching", true)
		for blocked_state in [BanditController.State.INVESTIGATE, BanditController.State.CHASE, BanditController.State.ATTACK]:
			alert_bandit.state = blocked_state
			supplies.interact(world.player)
			_expect(quest.stage == 10 and supplies.enabled and int(world.player.inventory.get("stolen_supplies", 0)) == supplies_before, "%s: %s branch allowed stealth recovery while a defender was in %s" % [mode_name, outcome, BanditController.State.keys()[blocked_state]])
		alert_bandit.state = BanditController.State.PATROL

		if outcome == "Mercy":
			_expect(quest.can_recover_supplies(world.player), "%s: stealth route stayed blocked for a crouched player with unaware defenders" % mode_name)
			supplies.interact(world.player)
		else:
			world.player.call("_set_crouching", false)
			for bandit in world.bandits:
				bandit.state = BanditController.State.DEAD
			_expect(quest.can_recover_supplies(world.player), "%s: combat route stayed blocked after every camp defender was defeated" % mode_name)
			supplies.interact(world.player)
		world.player.call("_set_crouching", false)
		for index in world.bandits.size():
			world.bandits[index].state = branch_bandit_states[index]
		_expect(quest.stage == 11 and not supplies.enabled and int(world.player.inventory.get("stolen_supplies", 0)) == supplies_before + 1, "%s: %s branch did not recover supplies into the consequence stage" % [mode_name, outcome])

		bren.interact(world.player)
		_expect(quest.stage == 11 and bool(quest.flags.get("spoke_bren_after_recovery", false)) and not bool(quest.flags.get("spoke_aelis_after_recovery", false)), "%s: %s branch passed judgement before Bren and Aelis both heard the evidence" % [mode_name, outcome])
		aelis.interact(world.player)
		osric.interact(world.player)
		helena.interact(world.player)
		_expect(quest.stage == 11 and bool(quest.flags.get("spoke_helena_after_recovery", false)), "%s: %s branch passed judgement before the recovery debrief was complete" % [mode_name, outcome])
		corin.interact(world.player)
		_expect(quest.stage == 12 and quest.flags.size() == 33 and bool(quest.flags.get("spoke_corin_after_recovery", false)), "%s: %s branch did not unlock judgement after all 33 live progression flags" % [mode_name, outcome])
		maud.interact(world.player)
		await get_tree().process_frame
		var choice_panel := hud.get("_choice_panel") as Control
		var choice_values: Array = hud.get("_choice_values")
		var choice_buttons: Array = hud.get("_choice_buttons")
		_expect(choice_panel != null and choice_panel.visible and choice_values == ["Mercy", "Justice"] and get_tree().paused and str(hud.get("_modal_kind")) == "choice", "%s: %s branch did not present a gameplay-locking final choice at stage 12" % [mode_name, outcome])
		if choice_buttons.size() > outcome_index:
			(choice_buttons[outcome_index] as Button).grab_focus()
			await get_tree().process_frame
			_expect(get_viewport().gui_get_focus_owner() == choice_buttons[outcome_index], "%s: %s choice could not receive keyboard/gamepad focus" % [mode_name, outcome])
			await _tap_ui_action(&"ui_accept")
		else:
			_expect(false, "%s: %s choice button is missing" % [mode_name, outcome])
		await get_tree().process_frame
		var expected_gold_delta := 12 if outcome == "Mercy" else 35
		_expect(quest.completed and quest.outcome == outcome, "%s: %s outcome was not recorded" % [mode_name, outcome])
		_expect(not get_tree().paused and str(hud.get("_modal_kind")).is_empty(), "%s: %s choice did not restore gameplay input after resolution" % [mode_name, outcome])
		_expect(world.player.gold == gold_before + expected_gold_delta and int(world.player.inventory.get(reward_id, 0)) == reward_before + 1, "%s: %s consequence reward was not applied" % [mode_name, outcome])

		for reaction_npc in [maud, bren, aelis]:
			var reaction_lines: Array[String] = []
			var capture_reaction := func(_speaker: String, text: String) -> void:
				reaction_lines.append(text)
			GameFlow.dialogue_requested.connect(capture_reaction, CONNECT_ONE_SHOT)
			reaction_npc.interact(world.player)
			await get_tree().process_frame
			var expected_reaction := NPCController.outcome_reaction_for(reaction_npc.npc_id, outcome)
			_expect(reaction_lines.size() == 1 and reaction_lines[0] == expected_reaction, "%s: %s did not deliver the live %s consequence reaction" % [mode_name, reaction_npc.display_name, outcome])
			await _tap_ui_action(&"interact")
			_expect(not get_tree().paused and str(hud.get("_modal_kind")).is_empty(), "%s: completed-quest dialogue did not restore input after %s" % [mode_name, reaction_npc.display_name])
			if GameFlow.dialogue_requested.is_connected(capture_reaction):
				GameFlow.dialogue_requested.disconnect(capture_reaction)
		save.clear_mode(ADVENTURE_MODE)


func _audit_combat_defeat_and_loot(world, mode_name: String) -> void:
	if world.bandits.is_empty():
		_expect(false, "%s: no bandit exists for combat/loot acceptance" % mode_name)
		return
	var player: PlayerController = world.player
	var bandit: BanditController = world.bandits[-1]
	bandit.set_physics_process(false)
	var stage := Vector3(0.0, world.terrain_height(0.0, 110.0) + 0.1, 110.0)
	player.global_position = stage
	player.velocity = Vector3.ZERO
	player.rotation.y = 0.0
	player.weapon_drawn = true
	bandit.global_position = stage + Vector3(0.0, 0.0, -1.6)
	bandit.health = 85.0
	var gold_before := player.gold
	var tokens_before := int(player.inventory.get("bandit_token", 0))
	var blocker := StaticBody3D.new()
	blocker.name = "QA melee line-of-sight wall"
	var blocker_collision := CollisionShape3D.new()
	var blocker_shape := BoxShape3D.new()
	blocker_shape.size = Vector3(2.4, 2.4, 0.32)
	blocker_collision.shape = blocker_shape
	blocker.add_child(blocker_collision)
	add_child(blocker)
	blocker.global_position = stage + Vector3(0.0, 1.0, -0.8)
	for _frame in range(3):
		await get_tree().physics_frame
	_expect(not bool(player.call("_has_melee_line_of_sight", bandit)) and not bool(bandit.call("_has_melee_line_of_sight", player)), "%s: melee line-of-sight accepted a solid wall" % mode_name)
	player.attack_cooldown = 0.0
	player.stamina = player.MAX_STAMINA
	player.call("_attack", true)
	_expect(is_equal_approx(bandit.health, 85.0), "%s: player sword damaged a bandit through a wall" % mode_name)
	blocker.queue_free()
	for _frame in range(3):
		await get_tree().physics_frame
	_expect(bool(player.call("_has_melee_line_of_sight", bandit)) and bool(bandit.call("_has_melee_line_of_sight", player)), "%s: unobstructed melee targets failed line-of-sight" % mode_name)
	for _strike in 3:
		player.attack_cooldown = 0.0
		player.stamina = player.MAX_STAMINA
		player.call("_attack", true)
	await get_tree().physics_frame
	await get_tree().process_frame
	var body_collision := bandit.get("_body_collision") as CollisionShape3D
	var loot_collision := bandit.get("_loot_collision") as CollisionShape3D
	var navigation_agent := bandit.get("_agent") as NavigationAgent3D
	_expect(bandit.state == BanditController.State.DEAD and bandit.is_in_group("interactable") and not bandit.is_in_group("damageable"), "%s: production heavy combat did not defeat/transition the bandit" % mode_name)
	_expect(body_collision != null and body_collision.disabled and navigation_agent != null and not navigation_agent.avoidance_enabled, "%s: defeated bandit remained a physical/navigation obstacle" % mode_name)
	_expect(loot_collision != null and not loot_collision.disabled, "%s: defeated bandit lost its separate aimed loot volume" % mode_name)
	bandit.interact(player)
	await get_tree().physics_frame
	await get_tree().process_frame
	_expect(player.gold == gold_before + 7 and int(player.inventory.get("bandit_token", 0)) == tokens_before + 1, "%s: defeated bandit loot was not awarded" % mode_name)
	_expect(loot_collision.disabled and not bandit.is_in_group("interactable"), "%s: looted corpse kept intercepting interaction rays" % mode_name)
	bandit.interact(player)
	_expect(player.gold == gold_before + 7 and int(player.inventory.get("bandit_token", 0)) == tokens_before + 1, "%s: bandit could be looted more than once" % mode_name)


func _audit_player_stances(world, mode_name: String) -> void:
	var player: PlayerController = world.player
	var original_transform := player.global_transform
	# Use an isolated authored physics floor rather than a sampled terrain point.
	# This gate validates the controller, not triangle-edge grounding variance.
	var stage := Vector3(178.0, world.terrain_height(178.0, 178.0) + 48.0, 178.0)
	var stance_floor := StaticBody3D.new()
	stance_floor.name = "QA grounded stance floor"
	var floor_collision := CollisionShape3D.new()
	var floor_shape := BoxShape3D.new()
	floor_shape.size = Vector3(8.0, 0.4, 8.0)
	floor_collision.shape = floor_shape
	stance_floor.add_child(floor_collision)
	add_child(stance_floor)
	stance_floor.global_position = stage + Vector3(0.0, -0.2, 0.0)
	player.global_position = stage + Vector3.UP * 0.08
	player.velocity = Vector3.ZERO
	player.set("_action_animation_time", 0.0)
	Input.action_release("crouch")
	for _frame in range(20):
		await get_tree().physics_frame
	var body_collision := player.get("_body_collision") as CollisionShape3D
	var capsule := body_collision.shape as CapsuleShape3D if body_collision else null
	var pivot := player.get("_camera_pivot") as Node3D
	var animator := player.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var standing_height := capsule.height if capsule else 0.0
	var standing_camera_height := pivot.global_position.y - player.global_position.y if pivot else 0.0
	Input.action_press("crouch")
	for _frame in range(14):
		await get_tree().physics_frame
	var crouched_camera_height := pivot.global_position.y - player.global_position.y if pivot else 99.0
	_expect(player.is_crouching() and capsule != null and capsule.height < standing_height - 0.4 and body_collision.position.y < standing_height * 0.5, "%s: crouch did not lower the real player capsule" % mode_name)
	_expect(crouched_camera_height < standing_camera_height - 0.3, "%s: crouch did not lower the third-person camera (standing=%.2f crouched=%.2f)" % [mode_name, standing_camera_height, crouched_camera_height])
	_expect(animator != null and animator.has_animation(&"Crouch") and animator.current_animation == &"Crouch", "%s: crouch input did not play the authored Crouch animation" % mode_name)
	Input.action_release("crouch")
	for _frame in range(14):
		await get_tree().physics_frame
	_expect(not player.is_crouching() and capsule != null and is_equal_approx(capsule.height, standing_height), "%s: player failed to restore standing collision after crouch" % mode_name)
	_expect(player.is_on_floor(), "%s: grounded jump gate could not establish floor contact" % mode_name)
	player.set("_action_animation_time", 0.0)
	var jump_pressed := InputEventAction.new()
	jump_pressed.action = &"jump"
	jump_pressed.pressed = true
	Input.parse_input_event(jump_pressed)
	await get_tree().physics_frame
	# SceneTree.physics_frame is emitted before node physics callbacks. Sample on
	# the following process frame so the production controller has consumed the
	# real input event and moved once.
	await get_tree().process_frame
	var jump_lifted := player.velocity.y > 0.1
	var jump_animation_active := animator != null and animator.has_animation(&"Jump") and animator.current_animation == &"Jump"
	var jump_released := InputEventAction.new()
	jump_released.action = &"jump"
	jump_released.pressed = false
	Input.parse_input_event(jump_released)
	_expect(jump_lifted, "%s: grounded jump input did not produce upward velocity" % mode_name)
	_expect(jump_animation_active, "%s: accepted grounded jump did not play the authored Jump animation" % mode_name)
	player.global_transform = original_transform
	player.velocity = Vector3.ZERO
	player.set("_action_animation_time", 0.0)
	player.call("_set_crouching", false)
	stance_floor.queue_free()


func _npc_by_id(world, npc_id: String) -> NPCController:
	for npc in world.npcs:
		if npc.npc_id == npc_id:
			return npc
	return null


func _audit_runtime_facing(world, mode_name: String) -> void:
	var player: CharacterBody3D = world.player
	var stage: Vector3 = Vector3(0.0, world.terrain_height(0.0, 72.0) + 0.08, 72.0)
	for movement in [
		["move_forward", "W/forward"],
		["move_back", "S/back"],
		["move_left", "A/left strafe"],
		["move_right", "D/right strafe"],
	]:
		player.global_position = stage
		player.velocity = Vector3.ZERO
		player.yaw = 0.0
		player.rotation.y = 0.0
		for _frame in range(3):
			await get_tree().physics_frame
		Input.action_press(movement[0])
		await get_tree().physics_frame
		await get_tree().process_frame
		_expect(_horizontal(player.velocity).length() > 0.1, "%s: %s produced no first-frame player travel" % [mode_name, movement[1]])
		_expect(_visual_velocity_dot(player, "CharacterVisual") > 0.9, "%s: player visual initially faces backward/sideways during %s (dot=%.3f)" % [mode_name, movement[1], _visual_velocity_dot(player, "CharacterVisual")])
		for _frame in range(23):
			await get_tree().physics_frame
		Input.action_release(movement[0])
		_expect(_horizontal(player.velocity).length() > 0.4, "%s: %s produced no player travel" % [mode_name, movement[1]])
		_expect(_visual_velocity_dot(player, "CharacterVisual") > 0.9, "%s: player visual faces backward/sideways during %s (dot=%.3f)" % [mode_name, movement[1], _visual_velocity_dot(player, "CharacterVisual")])
	player.global_position = stage
	player.velocity = Vector3.ZERO
	player.yaw = 0.0
	player.rotation.y = 0.0
	Input.action_press("move_forward")
	for _frame in range(12):
		await get_tree().physics_frame
	Input.action_release("move_forward")
	Input.action_press("move_back")
	await get_tree().physics_frame
	await get_tree().process_frame
	Input.action_release("move_back")
	_expect(player.velocity.z > 0.1 and _visual_velocity_dot(player, "CharacterVisual") > 0.9, "%s: rapid W-to-S reversal retained a moonwalk frame (velocity=%s dot=%.3f)" % [mode_name, player.velocity, _visual_velocity_dot(player, "CharacterVisual")])

	# Navigation-driven NPC heading.
	if not world.npcs.is_empty():
		var npc: NPCController = world.npcs[0]
		var original_npc_state := npc.serialize_state()
		var original_schedule_refresh := float(npc.get("_schedule_refresh"))
		var original_wander_timer := float(npc.get("_wander_timer"))
		npc.global_position = stage + Vector3(12.0, 0.0, 0.0)
		npc.velocity = Vector3.ZERO
		var npc_target: Vector3 = npc.global_position + Vector3(0.0, 0.0, -10.0)
		# Keep the synthetic route authoritative for the duration of this gate.
		# A long earlier acceptance sequence can leave the four-second schedule
		# timer near zero, which replaced this target on the first measured frame.
		npc.set("_schedule_refresh", 999.0)
		npc.set("_wander_timer", 999.0)
		npc.set("_schedule_period", "home")
		npc.set("_was_fleeing", false)
		npc.set("_target", npc_target)
		var agent := npc.find_child("NavigationAgent3D", true, false) as NavigationAgent3D
		if agent:
			agent.target_position = npc_target
		for _frame in range(36):
			await get_tree().physics_frame
		_expect(_horizontal(npc.velocity).length() > 0.15, "%s: NPC facing gate could not establish travel" % mode_name)
		_expect(_visual_velocity_dot(npc, "NPCVisual") > 0.9, "%s: NPC visual faces backward/sideways in schedule travel (dot=%.3f)" % [mode_name, _visual_velocity_dot(npc, "NPCVisual")])
		npc.restore_state(original_npc_state)
		npc.set("_schedule_refresh", original_schedule_refresh)
		npc.set("_wander_timer", original_wander_timer)

	# Chase-driven bandit heading.
	if not world.bandits.is_empty():
		var bandit: CharacterBody3D = world.bandits[0]
		player.global_position = stage
		bandit.global_position = stage + Vector3(0.0, 0.0, 11.0)
		bandit.velocity = Vector3.ZERO
		for _frame in range(32):
			await get_tree().physics_frame
		_expect(_horizontal(bandit.velocity).length() > 0.2, "%s: bandit facing gate could not establish chase travel" % mode_name)
		_expect(_visual_velocity_dot(bandit, "BanditVisual") > 0.9, "%s: bandit visual faces backward/sideways in chase (dot=%.3f)" % [mode_name, _visual_velocity_dot(bandit, "BanditVisual")])

	# Mounted horse and the rider body must share the horse's travel heading.
	if not world.horses.is_empty():
		var horse_body: CharacterBody3D = world.horses[0]
		var horse := horse_body.get_node_or_null("HorseController") as HorseController
		if horse:
			horse_body.global_position = stage + Vector3(4.0, 0.0, 0.0)
			horse_body.velocity = Vector3.ZERO
			horse_body.rotation.y = 0.0
			player.global_position = horse_body.global_position
			horse.interact(player)
			var mounted_visual := player.find_child("CharacterVisual", true, false) as Node3D
			for _frame in range(3):
				await get_tree().physics_frame
			_audit_live_mounted_animation(player, horse, &"RideIdle", mode_name, "stationary")
			var maximum_seat_error := 0.0
			Input.action_press("move_forward")
			for _frame in range(30):
				await get_tree().physics_frame
				maximum_seat_error = maxf(maximum_seat_error, player.global_position.distance_to(horse.get_rider_position()))
			_audit_live_mounted_animation(player, horse, &"RideWalk", mode_name, "forward walk")
			await _tap_action(&"sprint")
			for _frame in range(18):
				await get_tree().physics_frame
				maximum_seat_error = maxf(maximum_seat_error, player.global_position.distance_to(horse.get_rider_position()))
			_audit_live_mounted_animation(player, horse, &"RideTrot", mode_name, "forward trot")
			await _tap_action(&"sprint")
			for _frame in range(18):
				await get_tree().physics_frame
				maximum_seat_error = maxf(maximum_seat_error, player.global_position.distance_to(horse.get_rider_position()))
			_audit_live_mounted_animation(player, horse, &"RideGallop", mode_name, "forward gallop")
			Input.action_release("move_forward")
			var horse_velocity: Vector3 = horse_body.velocity
			_expect(_horizontal(horse_velocity).length() > 0.4, "%s: mounted facing gate produced no horse travel" % mode_name)
			_expect(_visual_velocity_dot(horse_body, "HorseVisual") > 0.9, "%s: horse visual faces backward/sideways while ridden (dot=%.3f)" % [mode_name, _visual_velocity_dot(horse_body, "HorseVisual")])
			_expect(mounted_visual != null and player.mounted_rider_visual_ready(), "%s: rider visual vanished during horse travel" % mode_name)
			_expect(not _combat_gear_visible(player), "%s: sword/shield remain visible while mounted" % mode_name)
			_audit_mounted_leg_pose(player, horse_body, mode_name)
			_expect(maximum_seat_error < 0.35, "%s: rider stopped following seat during forward travel (max_error=%.3f player=%s seat=%s horse=%s)" % [mode_name, maximum_seat_error, player.global_transform, horse.get_rider_position(), horse_body.global_transform])
			var rider_forward: Vector3 = _horizontal(-player.global_transform.basis.z).normalized()
			var travel_forward: Vector3 = _horizontal(horse_velocity).normalized()
			_expect(rider_forward.dot(travel_forward) > 0.9, "%s: mounted rider body faces backward/sideways (dot=%.3f)" % [mode_name, rider_forward.dot(travel_forward)])
			# Keep the selected forward gait at Gallop and reverse through real input.
			# The horse must back at walk speed and the player must choose RideWalk,
			# never a reversed RideGallop/RideTrot clip.
			Input.action_press("move_back")
			for _frame in range(105):
				await get_tree().physics_frame
				maximum_seat_error = maxf(maximum_seat_error, player.global_position.distance_to(horse.get_rider_position()))
			Input.action_release("move_back")
			_expect(horse.selected_gait == HorseController.Gait.GALLOP and horse.is_backing_up(), "%s: reverse test did not retain selected gallop while physically backing" % mode_name)
			_audit_live_mounted_animation(player, horse, &"RideWalk", mode_name, "reverse from selected gallop")
			var steering_start := horse_body.rotation.y
			Input.action_press("move_forward")
			Input.action_press("move_right")
			for _frame in range(24):
				await get_tree().physics_frame
				maximum_seat_error = maxf(maximum_seat_error, player.global_position.distance_to(horse.get_rider_position()))
			Input.action_release("move_right")
			Input.action_release("move_forward")
			_expect(absf(angle_difference(steering_start, horse_body.rotation.y)) > 0.08, "%s: mounted horse did not steer under forward+D input" % mode_name)
			_expect(maximum_seat_error < 0.35, "%s: rider lost seat alignment while horse turned (max_error=%.3f player=%s seat=%s horse=%s)" % [mode_name, maximum_seat_error, player.global_transform, horse.get_rider_position(), horse_body.global_transform])
			horse.brake_for_dismount()
			player.dismount()
	critical_gate_markers["facing"] = true


func _horizontal(vector: Vector3) -> Vector3:
	return Vector3(vector.x, 0.0, vector.z)


func _audit_live_mounted_animation(player: PlayerController, horse: HorseController, expected: StringName, mode_name: String, phase_name: String) -> void:
	var rider_animator := player.find_child("AnimationPlayer", true, false) as AnimationPlayer
	_expect(rider_animator != null and rider_animator.current_animation == expected, "%s: production mounted transition %s did not select %s (active=%s)" % [mode_name,phase_name,expected,rider_animator.current_animation if rider_animator else "missing"])
	var horse_sync := horse.rider_animation_sync_state()
	_expect(bool(horse_sync.get("valid", false)), "%s: horse animation did not expose live phase/rate during %s" % [mode_name,phase_name])
	if rider_animator == null or rider_animator.current_animation_length <= 0.0001 or not bool(horse_sync.get("valid", false)):
		return
	var rider_phase := fposmod(rider_animator.current_animation_position / rider_animator.current_animation_length, 1.0)
	var phase_error := PlayerController.normalized_phase_distance(rider_phase, float(horse_sync.get("normalized_phase", 0.0)))
	var expected_speed := PlayerController.synchronized_animation_speed_scale(float(horse_sync.get("normalized_rate", 0.0)), rider_animator.current_animation_length)
	var speed_error := absf(rider_animator.speed_scale - expected_speed)
	_expect(phase_error <= 0.035, "%s: rider/horse normalized phase drifted during %s (error=%.4f)" % [mode_name,phase_name,phase_error])
	_expect(speed_error <= 0.015, "%s: rider/horse normalized playback rate diverged during %s (error=%.4f)" % [mode_name,phase_name,speed_error])


func _visual_velocity_dot(actor: Node3D, visual_name: String) -> float:
	var travel: Vector3 = _horizontal(actor.velocity)
	var visual := actor.find_child(visual_name, true, false) as Node3D
	if visual == null:
		# BanditController's wrapper is currently left at Godot's default Node3D
		# name; do not silently substitute its CollisionShape3D.
		visual = actor.get_node_or_null("Node3D") as Node3D
	if visual == null or travel.length_squared() < 0.0001:
		return -1.0
	# MPFB/horse source meshes face glTF +Z; the visual wrapper rotates PI so
	# this authored axis should point along runtime travel in world space.
	var authored_forward: Vector3 = _horizontal(visual.global_transform.basis.z).normalized()
	return authored_forward.dot(travel.normalized())


func _audit_interaction_reach(world, mode_name: String) -> void:
	if world.horses.is_empty():
		return
	var player: CharacterBody3D = world.player
	var horse_body: CharacterBody3D = world.horses[0]
	var horse := horse_body.get_node_or_null("HorseController") as HorseController
	if horse == null:
		return
	# Isolate the interaction lane well above world geometry.  The former z=72
	# stage sat behind a real house slab, so the test failed on an unrelated
	# occluder.  This still uses the production camera ray, target collision,
	# normal 2.4/2.6 m distances, and the real E action path.
	var stage: Vector3 = Vector3(210.0, world.terrain_height(210.0, 210.0) + 48.0, 210.0)
	var interaction_floor := StaticBody3D.new()
	interaction_floor.name = "QA interaction and mount floor"
	var interaction_floor_collision := CollisionShape3D.new()
	var interaction_floor_shape := BoxShape3D.new()
	interaction_floor_shape.size = Vector3(12.0, 0.4, 12.0)
	interaction_floor_collision.shape = interaction_floor_shape
	interaction_floor.add_child(interaction_floor_collision)
	add_child(interaction_floor)
	interaction_floor.global_position = stage + Vector3(0.0, -0.2, 0.0)
	player.global_position = stage + Vector3.UP * 0.08
	player.velocity = Vector3.ZERO
	player.yaw = 0.0
	player.pitch = 0.0
	player.rotation.y = 0.0
	# Keep the horse outside the door ray until the door acquisition has been
	# completed; overlapping both targets made the result physics-order dependent.
	horse_body.global_position = stage + Vector3(10.0, 0.0, 0.0)
	horse_body.velocity = Vector3.ZERO
	for _frame in range(6):
		await get_tree().physics_frame
	var rays: Array[Node] = player.find_children("*", "RayCast3D", true, false)
	var ray: RayCast3D = null
	for candidate in rays:
		# Player now also owns a downward surface-footstep ray.  Select the
		# production interaction ray by its camera parent instead of depending on
		# child insertion order.
		if candidate is RayCast3D and candidate.get_parent() is Camera3D:
			ray = candidate as RayCast3D
			break
	_expect(ray != null, "%s: player has no interaction ray" % mode_name)
	if ray == null:
		return

	# First stage a functional enterable-house door 2.4m in front and exercise
	# its real state transition through the same target chosen by the ray.
	var door: DoorController = null
	for candidate in get_tree().get_nodes_in_group("interactable"):
		if candidate is DoorController and world.is_ancestor_of(candidate) and candidate.enabled:
			door = candidate as DoorController
			break
	_expect(door != null, "%s: no functional door available for interaction reach gate" % mode_name)
	if door:
		var door_transform: Transform3D = door.global_transform
		# Door slabs are hinged from x=0 and occupy local x=0..1.7. Offset the
		# controller by -0.85 so the production slab is centred on the ray.
		door.global_position = stage + Vector3(-0.85, 0.0, -2.4)
		var initial_motion_settled := await _wait_for_door_transition(door)
		_expect(initial_motion_settled, "%s: staged production door retained a stuck pre-existing transition" % mode_name)
		for _frame in range(3):
			await get_tree().physics_frame
		ray.force_raycast_update()
		player.call("_update_interaction")
		var door_target: Node = player.get("_nearby")
		_expect(ray.get_collider() != player, "%s: interaction ray collides with the player's own body" % mode_name)
		_expect(door_target == door, "%s: camera interaction ray cannot acquire a door 2.4m in front (origin=%s end=%s collider=%s)" % [mode_name, ray.global_position, ray.to_global(ray.target_position), str(ray.get_collider())])
		var definition: Interactable = door.get_interaction_definition()
		var original_maximum_distance := definition.maximum_distance
		var original_requires_los := definition.requires_line_of_sight
		definition.maximum_distance = 2.0
		ray.force_raycast_update()
		player.call("_update_interaction")
		_expect(player.get("_nearby") == null, "%s: production targeting ignored a door-specific maximum interaction distance" % mode_name)
		definition.maximum_distance = 4.2
		ray.force_raycast_update()
		player.call("_update_interaction")
		_expect(player.get("_nearby") == door, "%s: production targeting did not reacquire an in-range door" % mode_name)

		var blocker := StaticBody3D.new()
		blocker.name = "QA interaction line-of-sight blocker"
		var blocker_collision := CollisionShape3D.new()
		var blocker_shape := BoxShape3D.new()
		# Use a broad slab on the known isolated test stage. The camera sits behind
		# the player and aims through this z interval toward the door; the generous
		# vertical span also keeps the test deterministic while the airborne player
		# settles under gravity between physics frames.
		blocker_shape.size = Vector3(4.0, 5.0, 2.0)
		blocker_collision.shape = blocker_shape
		blocker.add_child(blocker_collision)
		add_child(blocker)
		blocker.global_position = stage + Vector3(0.0, 1.0, -1.2)
		for _frame in range(3):
			await get_tree().physics_frame
		ray.force_raycast_update()
		player.call("_update_interaction")
		_expect(ray.get_collider() == blocker and player.get("_nearby") == null, "%s: production targeting ignored required line of sight (collider=%s target=%s)" % [mode_name, str(ray.get_collider()), str(player.get("_nearby"))])
		blocker.queue_free()
		for _frame in range(2):
			await get_tree().physics_frame
		definition.maximum_distance = original_maximum_distance
		definition.requires_line_of_sight = original_requires_los
		ray.force_raycast_update()
		player.call("_update_interaction")
		door_target = player.get("_nearby")
		# Normalize a schedule-opened door through the same exact-target E path. This
		# is setup by production input, not a direct handler/state mutation.
		if door_target == door and door.is_open:
			await _tap_action("interact")
			var normalized_closed := await _wait_for_door_transition(door)
			_expect(normalized_closed and not door.is_open, "%s: schedule-opened door did not close and settle through production E" % mode_name)
			ray.force_raycast_update()
			player.call("_update_interaction")
			door_target = player.get("_nearby")
			_expect(door_target == door, "%s: production targeting did not reacquire the settled closed door" % mode_name)
		if door_target == door:
			await _tap_action("interact")
			_expect(door.is_open, "%s: reachable closed door did not open through production E (nearby=%s pressed=%s)" % [mode_name, str(player.get("_nearby")), Input.is_action_pressed("interact")])
			var opened_settled := await _wait_for_door_transition(door)
			_expect(opened_settled and door.is_open, "%s: production-opened door did not remain open after its authored transition" % mode_name)
			# The slab rotates away from its closed centre while opening. Re-orbit the
			# production camera toward the live collision shape just as a player must look
			# at the now-open door before deliberately closing it.
			var aimed_open_door := _aim_production_interaction_target(player,door)
			door_target = player.get("_nearby")
			var live_door_shape := _interaction_target_shape(door)
			_expect(door_target == door, "%s: production targeting did not reacquire the settled open door before close (aimed=%s ray_collider=%s camera=%s ray_end=%s door=%s shape=%s)" % [mode_name,aimed_open_door,str(ray.get_collider()),str((player.get("_camera") as Camera3D).global_position),str(ray.to_global(ray.target_position)),str(door.global_position),str(live_door_shape.global_position if live_door_shape else Vector3.ZERO)])
			if door_target == door:
				await _tap_action("interact")
				_expect(not door.is_open, "%s: settled open door did not close through a fresh production E" % mode_name)
				var closed_settled := await _wait_for_door_transition(door)
				_expect(closed_settled and not door.is_open, "%s: production-closed door did not settle closed" % mode_name)
		door.global_transform = door_transform
		# Let PhysicsServer flush the restored door transform before testing the
		# next target.  A forced ray update in the same tick still saw the old slab.
		for _frame in range(3):
			await get_tree().physics_frame

	# Then stage a horse at normal third-person interaction distance.
	horse_body.global_position = player.global_position + Vector3(0.0, 0.0, -2.6)
	horse_body.velocity = Vector3.ZERO
	for _frame in range(3):
		await get_tree().physics_frame
	ray.force_raycast_update()
	player.call("_update_interaction")
	var nearby: Node = player.get("_nearby")
	_expect(nearby == horse, "%s: camera interaction ray cannot reach a horse 2.6m in front (origin=%s end=%s collider=%s)" % [mode_name, ray.global_position, ray.to_global(ray.target_position), str(ray.get_collider())])
	if nearby == horse:
		await _tap_action("interact")
		# Mounting happens from the player's interaction branch near the end of a
		# physics tick. Give the normal mounted branch enough ticks to apply its
		# production seat transform regardless of SceneTree process ordering.
		for _frame in range(3):
			await get_tree().physics_frame
		_expect(player.mounted_horse == horse and horse.rider == player, "%s: reachable horse interaction did not mount through E (nearby=%s mounted=%s rider=%s)" % [mode_name, str(player.get("_nearby")), str(player.mounted_horse), str(horse.rider)])
		var rider_visual := player.find_child("CharacterVisual", true, false) as Node3D
		_expect(rider_visual != null and player.mounted_rider_visual_ready(), "%s: mounted rider CharacterVisual vanished" % mode_name)
		_expect(player.global_position.distance_to(horse.get_rider_position()) < 0.3, "%s: mounted rider is not aligned to the horse seat (rider=%s seat=%s)" % [mode_name, player.global_position, horse.get_rider_position()])
		_audit_live_mounted_animation(player, horse, &"RideIdle", mode_name, "interaction mount idle")
		var expected_dismount: Vector3 = horse.get_dismount_position()
		await _tap_action("interact")
		_expect(player.mounted_horse == null and horse.rider == null, "%s: E did not dismount the rider" % mode_name)
		_expect(rider_visual != null and player.mounted_rider_visual_ready(), "%s: rider visual remained hidden after dismount" % mode_name)
		_expect(player.global_position.distance_to(expected_dismount) < 0.35, "%s: dismount did not place player beside horse (player=%s expected=%s)" % [mode_name, player.global_position, expected_dismount])
	interaction_floor.queue_free()
	critical_gate_markers["interaction"] = true


func _audit_horse_variants(horses: Array[CharacterBody3D], mode_name: String) -> void:
	var first := horses[0].get_node_or_null("HorseController") as HorseController
	var second := horses[1].get_node_or_null("HorseController") as HorseController
	if first == null or second == null:
		return
	_expect(first.resolved_visual_scene_path() == "res://assets/animals/alder_courser.glb" and second.resolved_visual_scene_path() == "res://assets/animals/grey_destrier.glb", "%s: horse identities do not resolve the two dedicated production GLBs" % mode_name)
	_expect(first.required_markers_resolved() and second.required_markers_resolved(), "%s: one or both horses fell back from authored attachment markers" % mode_name)
	var first_signature := _horse_geometry_signature(horses[0])
	var second_signature := _horse_geometry_signature(horses[1])
	var first_bounds: Vector3 = first_signature.get("bounds", Vector3.ZERO)
	var second_bounds: Vector3 = second_signature.get("bounds", Vector3.ZERO)
	_expect(first_bounds.length_squared() > 0.1 and second_bounds.length_squared() > 0.1 and first_bounds.distance_to(second_bounds) > 0.08, "%s: courser/destrier do not retain materially distinct baked LOD0 geometry (first=%s second=%s)" % [mode_name, first_bounds, second_bounds])
	_expect(bool(first_signature.get("authored_tack", false)) and bool(second_signature.get("authored_tack", false)), "%s: one or both horse GLBs lack authored saddle/leather/iron material surfaces" % mode_name)
	_expect(not bool(first_signature.get("primitive", true)) and not bool(second_signature.get("primitive", true)), "%s: a production horse still contains runtime primitive tack" % mode_name)


func _horse_geometry_signature(root: Node) -> Dictionary:
	var result := {"bounds": Vector3.ZERO, "authored_tack": false, "primitive": false}
	var material_names: Array[String] = []
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		if mesh_instance.mesh is BoxMesh or mesh_instance.mesh is CylinderMesh or mesh_instance.mesh is TorusMesh or mesh_instance.mesh is SphereMesh:
			result["primitive"] = true
		if str(mesh_instance.name).begins_with("LOD0_"):
			result["bounds"] = mesh_instance.mesh.get_aabb().size
		for surface in range(mesh_instance.mesh.get_surface_count()):
			var material := mesh_instance.mesh.surface_get_material(surface)
			if material:
				material_names.append(str(material.resource_name).to_lower())
	var joined_materials := "|".join(material_names)
	result["authored_tack"] = joined_materials.contains("saddle_textile") and joined_materials.contains("saddle_leather") and joined_materials.contains("forged_iron")
	return result


func _audit_mounted_attachment_contacts(player: PlayerController, horse: HorseController, mode_name: String, phase_name: String) -> void:
	var seat_transform := horse.get_rider_transform()
	_expect(player.global_position.distance_to(seat_transform.origin) < 0.05, "%s: %s rider root is not on the animated authored seat transform" % [mode_name, phase_name])
	var errors := player.mounted_attachment_errors()
	_expect(errors.size() == 7, "%s: %s mounted contact audit could not resolve the complete hands/reins, feet/stirrups, pelvis/seat, and thigh/saddle contract" % [mode_name, phase_name])
	for label in ["rein_left", "rein_right"]:
		_expect(float(errors.get(label, INF)) <= PlayerController.MOUNTED_REIN_GRIP_TOLERANCE_M, "%s: %s %s misses its authored rein grip contact (error=%.3fm limit=%.3fm)" % [mode_name, phase_name, label, float(errors.get(label, INF)), PlayerController.MOUNTED_REIN_GRIP_TOLERANCE_M])
	for label in ["stirrup_left", "stirrup_right"]:
		_expect(float(errors.get(label, INF)) <= PlayerController.MOUNTED_STIRRUP_SOLE_TOLERANCE_M, "%s: %s %s misses its authored stirrup sole contact (error=%.3fm limit=%.3fm)" % [mode_name, phase_name, label, float(errors.get(label, INF)), PlayerController.MOUNTED_STIRRUP_SOLE_TOLERANCE_M])
	_expect(float(errors.get("pelvis_seat", INF)) <= PlayerController.MOUNTED_PELVIS_SEAT_TOLERANCE_M, "%s: %s pelvis misses its authored saddle-seat contact (error=%.3fm limit=%.3fm)" % [mode_name, phase_name, float(errors.get("pelvis_seat", INF)), PlayerController.MOUNTED_PELVIS_SEAT_TOLERANCE_M])
	for label in ["thigh_left_clearance", "thigh_right_clearance"]:
		var clearance := float(errors.get(label, INF))
		_expect(clearance >= PlayerController.MOUNTED_MIN_THIGH_CLEARANCE_M and clearance <= PlayerController.MOUNTED_MAX_THIGH_CLEARANCE_M, "%s: %s %s is outside the authored saddle-clearance interval (clearance=%.3fm min=%.3fm max=%.3fm)" % [mode_name, phase_name, label, clearance, PlayerController.MOUNTED_MIN_THIGH_CLEARANCE_M, PlayerController.MOUNTED_MAX_THIGH_CLEARANCE_M])


func _audit_mounted_leg_pose(player: CharacterBody3D, horse_body: CharacterBody3D, mode_name: String) -> void:
	var skeletons := player.find_children("*", "Skeleton3D", true, false)
	var skeleton := skeletons[0] as Skeleton3D if not skeletons.is_empty() else null
	if skeleton == null:
		_expect(false, "%s: mounted rider has no Skeleton3D for anatomical pose validation" % mode_name)
		return
	var bone_names: Array[StringName] = [&"pelvis", &"calf_l", &"calf_r", &"foot_l", &"foot_r"]
	var local_points: Dictionary = {}
	for bone_name in bone_names:
		var bone_index := skeleton.find_bone(bone_name)
		if bone_index < 0:
			_expect(false, "%s: mounted rider is missing required %s bone" % [mode_name, bone_name])
			return
		var bone_world: Vector3 = skeleton.global_transform * skeleton.get_bone_global_pose(bone_index).origin
		local_points[bone_name] = horse_body.global_transform.affine_inverse() * bone_world
	var pelvis: Vector3 = local_points[&"pelvis"]
	var left_calf: Vector3 = local_points[&"calf_l"]
	var right_calf: Vector3 = local_points[&"calf_r"]
	var left_foot: Vector3 = local_points[&"foot_l"]
	var right_foot: Vector3 = local_points[&"foot_r"]
	var foot_separation := absf(left_foot.x - right_foot.x)
	var calf_separation := absf(left_calf.x - right_calf.x)
	var feet_straddle := left_foot.x * right_foot.x < 0.0
	# A legitimate riding pose must put the legs on opposite sides of the barrel,
	# with both calves and feet visibly separated and below the seated pelvis.
	# This rejects the prior regression where the torso was visible but both legs
	# were swallowed inside the horse mesh.
	_expect(feet_straddle and foot_separation >= 0.46 and calf_separation >= 0.34,
		"%s: mounted legs do not straddle horse (pelvis=%s calves=%s/%s feet=%s/%s foot_sep=%.3f calf_sep=%.3f)" % [mode_name, pelvis, left_calf, right_calf, left_foot, right_foot, foot_separation, calf_separation])
	_expect(left_foot.y < pelvis.y - 0.48 and right_foot.y < pelvis.y - 0.48,
		"%s: mounted feet are embedded too high in horse (pelvis=%s left_foot=%s right_foot=%s)" % [mode_name, pelvis, left_foot, right_foot])


func _audit_draw_sheath(player: CharacterBody3D, hud: Node, mode_name: String) -> void:
	var vitals := hud.get("_vitals_panel") as Control
	_expect(not bool(player.weapon_drawn) and not _combat_gear_visible(player), "%s: peaceful Adventure did not begin sheathed" % mode_name)
	_expect(vitals != null and not vitals.visible, "%s: health/stamina are visible outside combat" % mode_name)
	await _tap_action("draw_weapon")
	await get_tree().process_frame
	_expect(bool(player.get("_weapon_transition_active")) and player.get("_active_animation") == &"DrawSword", "%s: draw input did not enter the authored DrawSword transition" % mode_name)
	for _frame in 50:
		await get_tree().physics_frame
	_expect(bool(player.weapon_drawn) and _combat_gear_visible(player), "%s: draw input did not reveal sword and shield" % mode_name)
	_expect(vitals != null and vitals.visible, "%s: drawing a weapon did not reveal combat vitals" % mode_name)
	player.call("_update_visual_animation")
	_expect(player.get("_active_animation") == &"CombatIdle", "%s: drawn player returned to relaxed Idle instead of CombatIdle" % mode_name)
	await _tap_action("draw_weapon")
	await get_tree().process_frame
	_expect(bool(player.get("_weapon_transition_active")) and player.get("_active_animation") == &"SheathSword", "%s: sheath input did not enter the authored SheathSword transition" % mode_name)
	for _frame in 50:
		await get_tree().physics_frame
	_expect(not bool(player.weapon_drawn) and not _combat_gear_visible(player), "%s: sheath input did not hide sword and shield" % mode_name)
	_expect(vitals != null and not vitals.visible, "%s: sheathing after peaceful combat posture did not hide vitals" % mode_name)


func _combat_gear_visible(player: Node) -> bool:
	var found := false
	for node in player.find_children("*", "GeometryInstance3D", true, false):
		var lowered := str(node.name).to_lower()
		if lowered.contains("sword") or lowered.contains("shield"):
			found = true
			if (node as GeometryInstance3D).visible:
				return true
	return false if found else false


func _audit_shop_mouse_capture(hud: Node, mode_name: String) -> void:
	GameFlow.show_shop("QA Merchant", [{"id":"travellers_bread", "price":4, "stock":1}])
	await get_tree().process_frame
	var shop_panel := hud.get("_shop_panel") as Control
	_expect(shop_panel != null and shop_panel.visible, "%s: shop request did not open its market panel" % mode_name)
	_expect(get_tree().paused and str(hud.get("_modal_kind")) == "shop", "%s: opening shop did not lock gameplay input" % mode_name)
	_expect(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "%s: opening shop did not release mouse capture" % mode_name)
	hud.call("_close_shop")
	await get_tree().process_frame
	_expect(shop_panel != null and not shop_panel.visible, "%s: shop close did not hide market panel" % mode_name)
	_expect(not get_tree().paused and str(hud.get("_modal_kind")).is_empty(), "%s: shop close did not unlock gameplay" % mode_name)
	# The headless display server intentionally ignores OS cursor capture. The
	# same assertion runs during the required real-renderer acceptance pass.
	if DisplayServer.get_name() != "headless":
		_expect(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "%s: shop close did not recapture the mouse" % mode_name)


func _audit_shop_stock_and_sales(world, hud: Node, mode_name: String) -> void:
	var merchant: NPCController = _npc_by_id(world, "tomas")
	_expect(merchant != null, "%s: persistent merchant is missing" % mode_name)
	if merchant == null:
		return
	var player: PlayerController = world.player
	var original_inventory: Dictionary = player.inventory.duplicate(true)
	var original_gold: int = player.gold
	var original_merchant: Dictionary = merchant.serialize_state()
	var sellable_ids: Array[String] = []
	for item_id in GameFlow.item_catalog:
		var definition := GameFlow.item_definition(str(item_id))
		if definition and definition.category != "quest":
			sellable_ids.append(str(item_id))
			player.inventory[str(item_id)] = maxi(1, int(player.inventory.get(str(item_id), 0)))
	merchant.interact(player)
	await get_tree().process_frame
	var displayed_stock: Array = hud.get("_shop_stock")
	var displayed_ids: Dictionary = {}
	var feverroot_index := -1
	for index in displayed_stock.size():
		var item_id := str(displayed_stock[index].get("id", ""))
		displayed_ids[item_id] = true
		if item_id == "feverroot":
			feverroot_index = index
	for item_id in sellable_ids:
		_expect(displayed_ids.has(item_id), "%s: market cannot sell non-quest inventory item %s" % [mode_name, item_id])
	_expect(feverroot_index >= 0, "%s: market did not create a sell row for gathered feverroot" % mode_name)
	if feverroot_index < 0:
		hud.call("_close_shop")
		merchant.restore_state(original_merchant)
		player.inventory = original_inventory
		player.gold = original_gold
		return
	var feverroot_before := int(player.inventory.get("feverroot", 0))
	hud.call("_sell_shop_item", feverroot_index)
	displayed_stock = hud.get("_shop_stock")
	var stock_after_sale := int(displayed_stock[feverroot_index].get("stock", -1))
	_expect(int(player.inventory.get("feverroot", 0)) == feverroot_before - 1 and stock_after_sale == 1, "%s: selling a non-quest item did not update player and authoritative merchant stock" % mode_name)
	hud.call("_close_shop")
	merchant.interact(player)
	await get_tree().process_frame
	displayed_stock = hud.get("_shop_stock")
	var reopened_stock := -1
	for entry in displayed_stock:
		if str(entry.get("id", "")) == "feverroot":
			reopened_stock = int(entry.get("stock", -1))
	_expect(reopened_stock == stock_after_sale, "%s: merchant restocked when the shop was merely reopened" % mode_name)
	var persisted_world: Dictionary = world.serialize()
	for entry in merchant.get("_merchant_stock"):
		if str(entry.get("id", "")) == "feverroot":
			entry["stock"] = 99
	world.restore(persisted_world)
	hud.call("_close_shop")
	merchant.interact(player)
	await get_tree().process_frame
	displayed_stock = hud.get("_shop_stock")
	var reloaded_stock := -1
	for entry in displayed_stock:
		if str(entry.get("id", "")) == "feverroot":
			reloaded_stock = int(entry.get("stock", -1))
	_expect(reloaded_stock == stock_after_sale, "%s: merchant stock did not survive a world save/reload round trip" % mode_name)
	hud.call("_close_shop")
	merchant.restore_state(original_merchant)
	player.inventory = original_inventory
	player.gold = original_gold
	hud.refresh_inventory()


func _audit_camera_collision(world, mode_name: String) -> void:
	var player: CharacterBody3D = world.player
	var boom := player.find_child("CameraBoom", true, false) as SpringArm3D
	_expect(boom != null, "%s: player has no SpringArm3D camera collision boom" % mode_name)
	if boom == null:
		return
	player.set_physics_process(false)
	var stage := Vector3(-210.0, world.terrain_height(-210.0, -210.0) + 48.0, -210.0)
	player.global_position = stage
	player.velocity = Vector3.ZERO
	player.yaw = 0.0
	player.pitch = 0.0
	player.rotation.y = 0.0
	player.call("_update_camera")
	var pivot := player.get("_camera_pivot") as Node3D
	if pivot:
		pivot.force_update_transform()
	boom.force_update_transform()
	var wall := StaticBody3D.new()
	wall.name = "QA camera collision wall"
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(4.0, 4.0, 0.5)
	collision.shape = shape
	wall.add_child(collision)
	add_child(wall)
	# Godot's spring arm extends behind the player on local +Z.
	wall.global_position = boom.global_position + boom.global_transform.basis.z.normalized() * 2.15
	for _frame in range(6):
		await get_tree().physics_frame
		await get_tree().process_frame
	var hit_length := boom.get_hit_length()
	var query := PhysicsRayQueryParameters3D.create(boom.global_position, boom.global_position + boom.global_transform.basis.z.normalized() * boom.spring_length)
	query.exclude = [player.get_rid()]
	var ray_hit := player.get_world_3d().direct_space_state.intersect_ray(query)
	_expect(hit_length > 0.05 and hit_length < boom.spring_length - 1.0, "%s: camera boom did not shorten against a wall (hit=%.3f spring=%.3f ray_collider=%s boom=%s wall=%s)" % [mode_name, hit_length, boom.spring_length, str(ray_hit.get("collider")), boom.global_position, wall.global_position])
	wall.queue_free()
	for _frame in range(2):
		await get_tree().physics_frame
	player.set_physics_process(true)
	critical_gate_markers["camera_collision"] = true


func _tap_action(action: StringName) -> void:
	var pressed := InputEventAction.new()
	pressed.action = action
	pressed.pressed = true
	Input.parse_input_event(pressed)
	await get_tree().physics_frame
	# SceneTree's physics_frame signal resumes this coroutine before actor
	# _physics_process callbacks. Keep the action pressed through a process frame
	# so every controller priority observes the edge deterministically.
	await get_tree().process_frame
	var released := InputEventAction.new()
	released.action = action
	released.pressed = false
	Input.parse_input_event(released)
	await get_tree().physics_frame
	await get_tree().process_frame


func _wait_for_door_transition(door: DoorController) -> bool:
	# Bound on both simulation and real time. The authored tween is 0.55 s; ninety
	# physics ticks and two wall-clock seconds leave ample scheduling margin while
	# ensuring a broken/stalled tween cannot hang strict QA.
	var physics_ticks := 0
	var deadline_ms := Time.get_ticks_msec() + 2000
	while door.is_transitioning() and physics_ticks < 90 and Time.get_ticks_msec() < deadline_ms:
		await get_tree().physics_frame
		await get_tree().process_frame
		physics_ticks += 1
	var settled := not door.is_transitioning()
	if settled:
		# Tween completion updates the scene transform in the process phase, while the
		# interaction ray queries PhysicsServer. Give the moved slab a bounded sync
		# window before attempting to acquire its new open/closed collision position.
		for _frame in 3:
			await get_tree().physics_frame
	return settled


func _aim_production_interaction_target(player: PlayerController, target: Node3D) -> bool:
	var target_shape := _interaction_target_shape(target)
	var camera := player.get("_camera") as Camera3D
	if target_shape == null or camera == null:
		return false
	# Shoulder-camera orbit changes the camera origin as yaw changes. Broad NPC and
	# horse colliders converge in three iterations, but a 0.18 m door edge needs a
	# few more fixed-point corrections to model a precise mouse/controller aim.
	for _iteration in 12:
		var aim := target_shape.global_position-camera.global_position
		if aim.length_squared() <= 0.0001:
			return false
		var horizontal := Vector2(aim.x,aim.z).length()
		player.yaw = atan2(-aim.x,-aim.z)
		player.pitch = clampf(atan2(aim.y,horizontal),-1.0,0.5)
		player.call("_update_camera",0.0)
	player.call("_update_interaction")
	return player.get("_nearby") == target


func _interaction_target_shape(target: Node3D) -> CollisionShape3D:
	for candidate in target.find_children("*", "CollisionShape3D", true, false):
		var shape := candidate as CollisionShape3D
		if shape and not shape.disabled and shape.shape != null:
			return shape
	return null


func _tap_ui_action(action: StringName) -> void:
	var pressed := InputEventAction.new()
	pressed.action = action
	pressed.pressed = true
	Input.parse_input_event(pressed)
	await get_tree().process_frame
	var released := InputEventAction.new()
	released.action = action
	released.pressed = false
	Input.parse_input_event(released)
	await get_tree().process_frame


func _owns_collision(interactable: Node) -> bool:
	if interactable is CollisionObject3D:
		return true
	for child in interactable.find_children("*", "CollisionObject3D", true, false):
		if child is CollisionObject3D:
			return true
	return false


func _route_polyline_min_distance(start: Vector3, route: Array[Vector3], obstacle: Vector2) -> float:
	var minimum := INF
	var cursor := Vector2(start.x,start.z)
	for point in route:
		var finish := Vector2(point.x,point.z)
		var segment := finish-cursor
		var length_squared := segment.length_squared()
		var along := 0.0 if length_squared <= 0.0001 else clampf((obstacle-cursor).dot(segment)/length_squared,0.0,1.0)
		minimum = minf(minimum,obstacle.distance_to(cursor+segment*along))
		cursor = finish
	return minimum


func _route_polyline_avoids_oriented_rect(world: Node, start: Vector3, route: Array[Vector3], obstacle: Node3D, hard_half: Vector2) -> bool:
	if obstacle == null:
		return false
	var cursor := start
	for point in route:
		var local_start := obstacle.to_local(cursor)
		var local_finish := obstacle.to_local(point)
		if bool(world.call("_route_segment_crosses_open_rect",Vector2(local_start.x,local_start.z),Vector2(local_finish.x,local_finish.z),hard_half)):
			return false
		cursor = point
	return true


func _dynamic_horse_candidate_count(candidates: Array) -> int:
	var count := 0
	for candidate in candidates:
		if candidate is Dictionary and bool(candidate.get("dynamic_horse",false)):
			count += 1
	return count


func _has_visible_label_text(root: Node, needle: String) -> bool:
	var normalized := needle.to_upper()
	for child in root.find_children("*", "Label", true, false):
		if child is Label and child.is_visible_in_tree() and normalized in child.text.to_upper():
			return true
	return false
