#!/usr/bin/env python3
"""Fast source contract for collision, shelter, and shared forest PBR fixes."""

from __future__ import annotations

import ast
import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
WORLD = ROOT / "scripts/world/world_builder.gd"
GENERATOR = ROOT / "tools/generate_original_structures.py"
WORLD_SMOKE = ROOT / "tests/world_smoke.gd"
QUEST_ROUTE = ROOT / "tests/quest_route_acceptance.gd"
HELENA_SCHEDULE = ROOT / "data/npc_schedules/helena.tres"


class WorldRuntimeContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.world = WORLD.read_text(encoding="utf-8")
        cls.generator = GENERATOR.read_text(encoding="utf-8")
        cls.world_smoke = WORLD_SMOKE.read_text(encoding="utf-8")
        cls.quest_route = QUEST_ROUTE.read_text(encoding="utf-8")
        cls.helena_schedule = HELENA_SCHEDULE.read_text(encoding="utf-8")

    def test_generator_parses_and_has_complete_inward_shells(self) -> None:
        ast.parse(self.generator, filename=str(GENERATOR))
        for token in (
            "interior_wall_x", "interior_wall_y", "Inside_Face",
            "Ceiling_Inside_Face", "front_openings", "back_openings",
        ):
            self.assertIn(token, self.generator)
        self.assertGreaterEqual(self.generator.count("build_interior_asset("), 6)
        self.assertNotIn("medieval_interior_set", self.generator)

    def test_floor_collision_matches_authored_top(self) -> None:
        for token in (
            "INTERIOR_FLOOR_VISUAL_TOP := INTERIOR_MODEL_BASE_Y+INTERIOR_FLOOR_LOCAL_TOP",
            "INTERIOR_FLOOR_COLLISION_CENTER_Y := INTERIOR_FLOOR_VISUAL_TOP-INTERIOR_FLOOR_COLLISION_HEIGHT*0.5",
            'floor_body.set_meta("visual_floor_top",INTERIOR_FLOOR_VISUAL_TOP)',
        ):
            self.assertIn(token, self.world)
        self.assertNotIn('Vector3(0,1.0,0),Vector3(width-0.8,0.18', self.world)

    def test_projection_physics_navigation_and_routes_share_specs(self) -> None:
        for token in (
            "EXTERIOR_PROJECTION_SPECS", "_add_authored_projection_footprints",
            "Exact projection collision", "Exact projection avoidance",
            "_register_route_footprint(footprint",
        ):
            self.assertIn(token, self.world)
        table = re.search(r"const EXTERIOR_PROJECTION_SPECS := \{(.*?)\n\}", self.world, re.DOTALL)
        self.assertIsNotNone(table)
        for house in (
            "The Crown & Hearth Inn", "Elian's Forge", "West Farmhouse",
            "Kingsmead Stable", "Maud's Cottage", "Weaver's House",
            "Miller's House", "Guard House", "Riverside Cottage", "Granary",
            "Chandler's House", "North Lodge",
        ):
            self.assertIn(f'"{house}"', table.group(1))

    def test_shared_tree_pbr_is_cached_and_weather_aware(self) -> None:
        for token in (
            "FOREST_SHARED_PBR_SOURCES", "_load_shared_tree_pbr",
            "_apply_shared_tree_pbr", "_tree_material_cache",
            "_tree_wind_shader_cache", "cached wet bark",
            "_register_weather_material(material,1.0)",
        ):
            self.assertIn(token, self.world)
        self.assertIn('model.set_meta("weather_exposure",0.0)', self.world)
        self.assertIn("next_surface_wetness", self.world)
        self.assertNotIn("medieval_interior_set.glb", self.world)

    def test_understory_mesh_lookup_uses_typed_find_children(self) -> None:
        self.assertNotIn('find_child("*","MeshInstance3D",true,false)', self.world)
        self.assertIn('find_children("*","MeshInstance3D",true,false)', self.world)

    def test_understory_instance_data_crosses_shader_stages_via_varying(self) -> None:
        self.assertIn("varying float instance_tone;", self.world)
        self.assertIn("instance_tone=INSTANCE_CUSTOM.g;", self.world)
        self.assertIn("0.92+instance_tone*0.08", self.world)
        self.assertNotIn("0.92+INSTANCE_CUSTOM.g*0.08", self.world)

    def test_entry_ramps_have_only_a_walkable_surface(self) -> None:
        ramp = re.search(
            r"func _entry_ramp\(.*?(?=\nfunc )", self.world, re.DOTALL
        )
        self.assertIsNotNone(ramp)
        self.assertIn("ConcavePolygonShape3D.new()", ramp.group(0))
        self.assertIn("backface_collision = true", ramp.group(0))
        self.assertIn('collision.name = "Walkable top surface collision"', ramp.group(0))
        self.assertNotIn("ConvexPolygonShape3D.new()", ramp.group(0))

    def test_entry_ramp_meets_and_overlaps_physical_floor_top(self) -> None:
        ramp_match = re.search(
            r"func _entry_ramp\(.*?(?=\nfunc )", self.world, re.DOTALL
        )
        self.assertIsNotNone(ramp_match)
        ramp = ramp_match.group(0)
        for token in (
            "var floor_front_z := (depth-0.8)*0.5",
            "var floor_collision_top := INTERIOR_FLOOR_COLLISION_CENTER_Y+INTERIOR_FLOOR_COLLISION_HEIGHT*0.5",
            "var landing_outer_z := floor_front_z+0.36",
            "var inner_z := floor_front_z-0.36",
            "var vertex_y := floor_collision_top if row_index == slope_segments else maxf(nominal_y,terrain_surface_y)+crown_clearance",
            "landing_inner_row.append(Vector3(local_x,floor_collision_top,inner_z))",
        ):
            self.assertIn(token, ramp)
        self.assertNotIn("Vector3(-half_width, 1.18, inner_z)", ramp)
        self.assertNotIn("Vector3(half_width, 1.18, inner_z)", ramp)

    def test_entry_ramp_samples_nonlinear_terrain_in_two_axes(self) -> None:
        ramp_match = re.search(
            r"func _entry_ramp\(.*?(?=\nfunc )", self.world, re.DOTALL
        )
        self.assertIsNotNone(ramp_match)
        ramp = ramp_match.group(0)
        for token in (
            "ENTRY_RAMP_TERRAIN_CLEARANCE := 0.18",
            "var slope_segments := 16",
            "var width_segments := 4",
            "var ramp_rows: Array[PackedVector3Array] = []",
            "var physical_terrain_y := terrain_collision_height(terrain_sample_world.x,terrain_sample_world.z)",
            "var crown_clearance := ENTRY_RAMP_TERRAIN_CLEARANCE*4.0*slope_alpha*(1.0-slope_alpha)",
            "var vertex_y := floor_collision_top if row_index == slope_segments else maxf(nominal_y,terrain_surface_y)+crown_clearance",
            "top_faces.append_array(PackedVector3Array([",
            "for vertex in top_faces:",
            "ramp_surface.set_faces(top_faces)",
        ):
            self.assertIn(token, self.world if token.startswith("ENTRY_RAMP") else ramp)
        self.assertNotIn("outer_left_world", ramp)
        self.assertNotIn("outer_right_world", ramp)
        self.assertNotIn("backface_collision = false", ramp)
        self.assertNotIn("minf(slope_alpha*8.0", ramp)

    def test_ramp_height_reconstructs_the_physical_terrain_triangles(self) -> None:
        collision_height = re.search(
            r"func terrain_collision_height\(.*?(?=\nfunc )",
            self.world,
            re.DOTALL,
        )
        self.assertIsNotNone(collision_height)
        for token in (
            "const TERRAIN_CELLS := 128",
            "const TERRAIN_CELL_SIZE := WORLD_SIZE/TERRAIN_CELLS",
            "var cells := TERRAIN_CELLS",
        ):
            self.assertIn(token, self.world)
        for token in (
            "if local_x >= local_z:",
            "return a_y*(1.0-local_x)+b_y*(local_x-local_z)+c_y*local_z",
            "return a_y*(1.0-local_z)+c_y*local_x+d_y*(local_z-local_x)",
        ):
            self.assertIn(token, collision_height.group(0))

    def test_threshold_scope_runs_only_physical_traversal_and_sleep(self) -> None:
        scope = re.search(
            r'if OS\.get_cmdline_args\(\)\.has\("--test-scope=threshold"\):(.*?)(?=\n\t_expect\()',
            self.world_smoke,
            re.DOTALL,
        )
        self.assertIsNotNone(scope)
        self.assertIn(
            "await _audit_farmhouse_threshold_escape(world,mode_name,true)",
            scope.group(1),
        )
        self.assertIn(
            "await _audit_physical_interior_traversal(world,mode_name)",
            scope.group(1),
        )
        self.assertIn(
            "await _audit_indoor_sleep_arrival(world,mode_name)",
            scope.group(1),
        )
        self.assertLess(
            scope.group(1).index("_audit_farmhouse_threshold_escape"),
            scope.group(1).index("_audit_physical_interior_traversal"),
        )
        self.assertLess(
            scope.group(1).index("_audit_physical_interior_traversal"),
            scope.group(1).index("_audit_indoor_sleep_arrival"),
        )
        self.assertIn("ALDORIA_THRESHOLD_SCOPE_PASS", self.world_smoke)

    def test_farmhouse_threshold_escape_preserves_exact_route_and_physics_contract(self) -> None:
        helper = re.search(
            r"func _audit_farmhouse_threshold_escape\(.*?(?=\nfunc )",
            self.world_smoke,
            re.DOTALL,
        )
        self.assertIsNotNone(helper)
        body = helper.group(0)
        for token in (
            "Vector3(-43.37918,world.terrain_height(-43.37918,37.75896)+0.12,37.75896)",
            "var threshold_escape_ok := threshold_route.size() >= 4",
            "first_local.x >= 1.98",
            "first_local.x <= 2.12",
            "first_local.z >= 8.20",
            "second_local.x >= 3.25",
            "second_local.z >= 8.20",
            "third_local.x >= 3.25",
            "third_local.z >= 9.0",
            "absf(fourth_local.x) <= 0.05",
            "fourth_local.z >= 9.0",
            "post_clearance >= 0.62",
            "route_point_uses_direct_collision_steering(threshold_route[0])",
            "route_point_uses_direct_collision_steering(threshold_route[1])",
            "route_point_uses_direct_collision_steering(threshold_route[2])",
            "if not drive_physical or not threshold_escape_ok:",
            "var original_player_transform: Transform3D = player.global_transform",
            "var original_player_velocity: Vector3 = player.velocity",
            "var original_player_yaw: float = player.yaw",
            "npc.set_physics_process(false)",
            "npc.collision_layer = 0",
            "npc.collision_mask = 0",
            '"farmhouse_escape_%d" % route_index',
            "player.global_transform = original_player_transform",
            "player.velocity = original_player_velocity",
            "player.yaw = original_player_yaw",
            "npc.collision_layer = int(npc_collision_layers[npc])",
            "npc.collision_mask = int(npc_collision_masks[npc])",
            "npc.set_physics_process(bool(npc_physics_states[npc]))",
        ):
            self.assertIn(token, body)
        self.assertIn(
            "await _audit_farmhouse_threshold_escape(world,mode_name,mode == ADVENTURE_MODE)",
            self.world_smoke,
        )

    def test_farmhouse_porch_leaves_a_real_capsule_width_escape_lane(self) -> None:
        self.assertIn(
            '_front_work_porch("Farmhouse rain porch",Vector3(0,0,depth*0.5+1.18),6.75,2.45,true)',
            self.world,
        )
        ramp_edge = 1.2
        procedural_post_left_edge = 6.75 * 0.43 - 0.23 * 0.5
        self.assertGreaterEqual(
            procedural_post_left_edge - ramp_edge,
            0.84,
            "Farmhouse porch must leave at least one full 0.42 m-radius player diameter beside the ramp",
        )

    def test_enterable_routes_stage_beyond_ramp_before_crossing_door(self) -> None:
        planner = re.search(r"func plan_actor_route\(.*?(?=\nfunc )", self.world, re.DOTALL)
        approach = re.search(r"func _route_door_approach_point\(.*?(?=\nfunc )", self.world, re.DOTALL)
        self.assertIsNotNone(planner)
        self.assertIsNotNone(approach)
        self.assertIn("travel_destination = _route_door_approach_point(target_house)", planner.group(0))
        self.assertIn("_append_unique_route_point(result, target_door_points[0])", planner.group(0))
        self.assertIn("depth*0.5+4.55", approach.group(0))
        self.assertIn("if start_local.z <= start_depth*0.5-0.72:", planner.group(0))
        self.assertLess(
            planner.group(0).index("if start_local.z <= start_depth*0.5-0.72:"),
            planner.group(0).index("_append_unique_route_point(result, exit_points[1])"),
        )

    def test_schedule_anchors_are_grounded_to_real_interior_or_world_surfaces(self) -> None:
        grounding = re.search(r"func _ground_schedule_position\(.*?(?=\nfunc )", self.world, re.DOTALL)
        self.assertIsNotNone(grounding)
        for token in (
            "schedule.work_position = _ground_schedule_position(schedule.work_position)",
            "schedule.meal_position = _ground_schedule_position(schedule.meal_position)",
            "schedule.home_position = _ground_schedule_position(schedule.home_position)",
            "spawn_position = _ground_schedule_position(spawn_position)",
            "local.y = INTERIOR_FLOOR_VISUAL_TOP",
            "grounded.y = _navigation_surface_height(position.x,position.z)",
        ):
            self.assertIn(token, self.world)
        self.assertIn("work anchor is not grounded on its raised interior floor", self.world_smoke)
        self.assertIn("Osric spawned beneath the raised stable floor", self.world_smoke)
        self.assertIn("outdoor work anchor occupies an enterable ramp/door threshold", self.world_smoke)
        self.assertIn("work_position = Vector3(-52, 1, 38.5)", self.helena_schedule)

    def test_quest_route_stalls_emit_actionable_collision_evidence(self) -> None:
        for token in (
            "const AUTHORED_ROUTE_POINT_REACH := 0.35",
            "if distance_to_route_point > AUTHORED_ROUTE_POINT_REACH:",
            "_print_route_stall_diagnostic(waypoint,target,destination,route_points,route_index,authored_next,agent_next,direct_collision_steering)",
            "ALDORIA_QUEST_ROUTE_COLLISION_DIAGNOSTIC",
            "player.get_slide_collision_count()",
            "collision.get_normal()",
            "forward_collider=",
            "nearby_actors=",
        ):
            self.assertIn(token, self.quest_route)

    def test_open_player_traversal_prints_failure_only_collision_evidence(self) -> None:
        traversal = re.search(
            r"func _audit_physical_interior_traversal\(.*?(?=\nfunc )",
            self.world_smoke,
            re.DOTALL,
        )
        diagnostic = re.search(
            r"func _print_player_threshold_collision_diagnostics\(.*?(?=\nfunc )",
            self.world_smoke,
            re.DOTALL,
        )
        self.assertIsNotNone(traversal)
        self.assertIsNotNone(diagnostic)
        for token in (
            'if not entered:\n\t\t\t_print_player_threshold_collision_diagnostics(player,house,inside_target,"outside_to_inside")',
            'if not exited:\n\t\t\t_print_player_threshold_collision_diagnostics(player,house,outside_target,"inside_to_outside")',
        ):
            self.assertIn(token, traversal.group(0))
        for token in (
            "get_slide_collision_count()",
            "collision.get_normal()",
            "collision.get_position()",
            "_collision_collider_identity(collider)",
            "space.intersect_ray(forward_query)",
            "space.intersect_ray(floor_query)",
            "ALDORIA_THRESHOLD_COLLISION_DIAGNOSTIC",
        ):
            self.assertIn(token, diagnostic.group(0))

    def test_enterable_routes_follow_authored_clear_interior_lanes(self) -> None:
        for token in (
            "_interior_route_waypoints", "Vector3(-2.30,1.16,3.20)",
            "Vector3(-4.35,1.16,3.05)", "Vector3(-1.30,1.16,3.20)",
            "Vector3(0.0,1.16,3.65)", "Vector3(0.0,1.16,1.00)",
            "Vector3(-2.20,1.16,1.00)", "Vector3(-1.95,1.16,3.75)",
            "Vector3(-4.75,1.16,3.75)",
        ):
            self.assertIn(token, self.world)
        self.assertNotIn('"Stable west stalls"', self.world)
        self.assertNotIn('"Stable east stalls"', self.world)
        self.assertIn('"Stable west stall partition"', self.world)
        self.assertIn('"aelis", Vector3(0.0,1.14,-2.0)', self.world)

    def test_stable_centre_aisle_target_does_not_cross_a_stall_partition(self) -> None:
        route = re.search(
            r"func _interior_route_waypoints\(.*?(?=\nfunc )",
            self.world,
            re.DOTALL,
        )
        self.assertIsNotNone(route)
        body = route.group(0)
        self.assertIn("var stable_stall_boundary := 5.32", body)
        self.assertIn("if absf(destination_local.x) > stable_stall_boundary:", body)
        self.assertIn("local_points.append(Vector3(stall_side*6.40,1.16,3.65))", body)
        self.assertNotIn("var stall_side := -1.0 if destination_local.x < 0.0 else 1.0", body)

    def test_colliding_household_fences_are_registered_with_route_planner(self) -> None:
        cluster = re.search(
            r"func _household_work_cluster\(.*?(?=\nfunc )",
            self.world,
            re.DOTALL,
        )
        self.assertIsNotNone(cluster)
        body = cluster.group(0)
        for token in (
            "var kitchen_fence := _fence_run",
            "_register_route_footprint(kitchen_fence,Vector2(0.18,3.25))",
            "var herb_fence := _fence_run",
            "_register_route_footprint(herb_fence,Vector2(0.18,2.75))",
        ):
            self.assertIn(token, body)

    def test_bandit_tents_have_real_open_entrances_not_solid_boxes(self) -> None:
        camp = re.search(
            r"func _build_bandit_camp\(.*?(?=\nfunc )",
            self.world,
            re.DOTALL,
        )
        self.assertIsNotNone(camp)
        body = camp.group(0)
        for token in (
            '"Authored open tent collision shell"',
            '"Tent canvas side collision"',
            '"Tent closed rear collision"',
            "_register_route_footprint(side_panel,Vector2(0.09,2.55))",
            "_register_route_footprint(rear_panel,Vector2(1.75,0.09))",
        ):
            self.assertIn(token, body)
        self.assertNotIn('Vector3(3.5,2.5,5.1))', body)

    def test_bandit_patrols_are_authored_outside_tent_centres(self) -> None:
        spawn = re.search(
            r"func _spawn_bandits\(.*?(?=\nfunc )",
            self.world,
            re.DOTALL,
        )
        self.assertIsNotNone(spawn)
        body = spawn.group(0)
        self.assertIn("var authored_patrols := [", body)
        self.assertIn("for index in authored_patrols.size():", body)
        self.assertIn("for patrol_position in patrol.slice(1):", body)
        self.assertNotIn("Vector3(88 + index * 4", body)

    def test_maud_route_clears_archive_screen_before_turning_inward(self) -> None:
        route = re.search(
            r'"Maud\'s Cottage":\n(.*?)(?=\n\tvar result:)',
            self.world,
            re.DOTALL,
        )
        self.assertIsNotNone(route)
        for token in (
            "Vector3(0.0,1.16,1.00)",
            "Vector3(-2.20,1.16,1.00)",
            "Vector3(-1.95,1.16,3.75)",
            "Vector3(-4.75,1.16,3.75)",
            "Vector3(-4.75,1.16,destination_local.z)",
        ):
            self.assertIn(token, route.group(1))
        self.assertNotIn("Vector3(-4.35,1.16,2.35)", route.group(1))
        self.assertNotIn("Vector3(-4.75,1.16,3.85)", route.group(1))

        # Mirror the strict physical contract numerically. The controller may
        # advance each corner 0.72 m early: the middle channel must still fit the
        # 0.38 m capsule between the open slab and screen, the front crossing must
        # remain beyond the screen, and the wall-side lane must fit the capsule.
        lane_x = -4.75
        channel_left_x = -2.20
        channel_right_x = -1.95
        screen_cross_z = 3.75
        capsule = 0.38
        screen_left_edge = -3.25 - 0.50 * 0.5
        screen_front_edge = 0.65 + 3.80 * 0.5
        wall_inner_edge = -5.50 + 0.45 * 0.5
        screen_right_edge = -3.25 + 0.50 * 0.5
        open_slab_left_bound = -1.70
        self.assertGreaterEqual(channel_left_x - (screen_right_edge + capsule), 0.04)
        self.assertGreaterEqual(open_slab_left_bound - channel_right_x, 0.20)
        self.assertGreaterEqual(screen_cross_z - (screen_front_edge + capsule), 0.42)
        self.assertGreaterEqual(lane_x - wall_inner_edge, capsule)

    def test_threshold_side_escape_passes_porch_post_before_lateral_turn(self) -> None:
        route = re.search(
            r"elif not start_threshold\.is_empty\(\):.*?(?=\n\tvar travel_destination)",
            self.world,
            re.DOTALL,
        )
        self.assertIsNotNone(route)
        for token in (
            "threshold_clear_x", "post_clear_z",
            "maxf(absf(threshold_local.x),2.05)",
            "threshold_local.z+1.55", "outside_local.z-0.77",
            "Vector3(threshold_clear_x,outside_local.y,post_clear_z)",
            "Vector3(outside_x,outside_local.y,post_clear_z)",
        ):
            self.assertIn(token, route.group(0))
        self.assertLess(
            route.group(0).index("Vector3(threshold_clear_x,outside_local.y,post_clear_z)"),
            route.group(0).index("Vector3(outside_x,outside_local.y,post_clear_z)"),
        )

    def test_stable_doorway_and_merged_facades_remain_discoverable(self) -> None:
        self.assertNotIn(
            '["front hitching rail",Vector3(0.0,1.62,8.0),Vector3(15.3,0.24,0.24)]',
            self.world,
        )
        for token in (
            '"west front hitching rail"', '"east front hitching rail"',
            '"Riverside net and eel-pot shed"',
            '"Chandler\'s wattle wax workshop"',
            'signature.set_meta("authored_in_merged_glb",true)',
        ):
            self.assertIn(token, self.world)

    def test_rejected_understory_clusters_never_enter_production_tree(self) -> None:
        runtime = re.search(
            r"func _build_forest_understory_cover\(\).*?(?=\nfunc )",
            self.world,
            re.DOTALL,
        )
        self.assertIsNotNone(runtime)
        self.assertNotIn("UNDERSTORY_VARIANTS", runtime.group(0))
        self.assertNotIn("_add_understory_lod_multimesh", runtime.group(0))
        self.assertIn("Rejected opaque understory withheld from production", runtime.group(0))
        self.assertIn('withheld.set_meta("render_enabled",REJECTED_UNDERSTORY_RENDER_ENABLED)', runtime.group(0))


if __name__ == "__main__":
    unittest.main()
