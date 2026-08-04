#!/usr/bin/env python3
"""Focused static guards for the world and production capture visual blockers."""

from __future__ import annotations

import json
import re
import struct
import unittest
from pathlib import Path

from PIL import Image


ROOT = Path(__file__).resolve().parents[1]
WORLD = ROOT / "scripts/world/world_builder.gd"
CAPTURE = ROOT / "tests/visual_capture.gd"


def glb_json(path: Path) -> dict:
    payload = path.read_bytes()
    offset = 12
    while offset + 8 <= len(payload):
        length, chunk_type = struct.unpack_from("<II", payload, offset)
        offset += 8
        chunk = payload[offset : offset + length]
        offset += length
        if chunk_type == 0x4E4F534A:
            return json.loads(chunk.rstrip(b"\x00 ").decode("utf-8"))
    raise AssertionError(f"missing JSON chunk in {path}")


def gd_function(source: str, name: str) -> str:
    match = re.search(rf"func {re.escape(name)}\(.*?(?=\nfunc |\Z)", source, re.DOTALL)
    if match is None:
        raise AssertionError(f"missing GDScript function {name}")
    return match.group(0)


class WorldVisualBlockerSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.world = WORLD.read_text(encoding="utf-8")
        cls.capture = CAPTURE.read_text(encoding="utf-8")

    def test_each_interior_production_stage_is_wired_once(self) -> None:
        build = gd_function(self.world, "_add_authored_interior")
        for call in (
            "_configure_interior_model_identity(model,house_name)",
            "_add_interior_wall_lining(house,width,depth,house_name)",
            "_add_interior_floorboards(house,width,depth)",
            "_add_interior_ceiling(house,width,depth)",
            "_add_role_specific_room_shell(house,width,depth,house_name)",
            "_add_interior_dressing(house,width,depth,house_name)",
        ):
            self.assertEqual(build.count(call), 1, call)
        self.assertNotIn("var zoning_marker", build)

        asset_table = re.search(
            r"const INTERIOR_ASSETS := \{(.*?)\n\}", self.world, re.DOTALL
        )
        self.assertIsNotNone(asset_table)
        self.assertEqual(asset_table.group(1).count('"res://'), 5)

    def test_floor_collision_has_one_owner(self) -> None:
        floorboards = gd_function(self.world, "_add_interior_floorboards")
        collisions = gd_function(self.world, "_add_authored_interior_collisions")
        self.assertNotIn("_collision_box", floorboards)
        self.assertEqual(collisions.count('"Interior floor collision"'), 1)

    def test_rejected_opaque_understory_is_fail_closed(self) -> None:
        runtime = gd_function(self.world, "_build_forest_understory_cover")
        self.assertIn("REJECTED_UNDERSTORY_RENDER_ENABLED := false", self.world)
        self.assertIn("Rejected opaque understory withheld from production", runtime)
        self.assertIn("true alpha-cutout leaflet asset", runtime)
        for forbidden in (
            "UNDERSTORY_VARIANTS",
            "scene.instantiate",
            "_understory_lod_meshes",
            "_add_understory_lod_multimesh",
        ):
            self.assertNotIn(forbidden, runtime)
        for retained in ("_add_leaf_litter_patch", "_add_veteran_root_mass", "_terrain_patch"):
            self.assertIn(retained, runtime)

    def test_rain_particles_are_thin_short_and_varied(self) -> None:
        environment = gd_function(self.world, "_build_environment")
        for token in (
            "_rain.amount = 26000",
            "_rain.lifetime = 0.84",
            "_rain.preprocess = 0.84",
            "_rain.randomness = 0.68",
            "_rain.fixed_fps = 30",
            "process.emission_box_extents = Vector3(40.0, 3.8, 40.0)",
            "process.spread = 7.5",
            "process.initial_velocity_min = 17.0",
            "process.initial_velocity_max = 28.0",
            "process.scale_min = 0.62",
            "process.scale_max = 0.98",
            "splash_process.scale_min = 0.35",
            "splash_process.scale_max = 0.88",
            "_rain_splashes.preprocess = 0.22",
            "drop.size = Vector2(0.010, 0.19)",
            "drop.material = _rain_streak_material()",
            "splash_mesh.size = Vector2(0.040,0.025)",
            "splash_mesh.material = _rain_contact_material()",
        ):
            self.assertIn(token, environment)
        self.assertNotIn("StandardMaterial3D.new()", environment)
        streak = gd_function(self.world, "_rain_streak_material")
        contact = gd_function(self.world, "_rain_contact_material")
        for token in (
            "smoothstep(0.0,0.16,UV.y)",
            "float fibre = 1.0-smoothstep",
            "if (alpha < 0.025) { discard; }",
            "tapered_soft_streak_discarded_card_edges",
        ):
            self.assertIn(token, streak)
        for token in (
            "centre_drop", "left_fork", "right_fork",
            "soft_three_droplet_ground_contact",
            "if (alpha < 0.025) { discard; }",
        ):
            self.assertIn(token, contact)
        preset = gd_function(self.world, "apply_graphics_preset")
        self.assertIn("_rain.amount = 9200 if performance else 26000", preset)
        self.assertIn("_rain_splashes.amount = 480 if performance else 1300", preset)

    def test_puddles_are_dark_irregular_basins_outside_capture_foreground(self) -> None:
        build = gd_function(self.world, "_build_wet_weather_details")
        mesh = gd_function(self.world, "_puddle_mesh")
        material = gd_function(self.world, "_puddle_material")
        self.assertNotIn("Vector3(-48,0,4.9)", build)
        self.assertIn("Vector3(-37,0,4.6)", build)
        self.assertIn("0.56+float(index%4)*0.11", build)
        self.assertIn("0.38+float((index+1)%3)*0.08", build)
        self.assertIn("var segments := 48", mesh)
        self.assertIn("sin(a0*3.0+0.7)", mesh)
        self.assertIn("sin(a0*7.0-0.4)", mesh)
        self.assertIn("vec3(0.060,0.070,0.072)", material)
        self.assertIn("ALPHA = feather*(0.20+ripples2*0.008)", material)
        self.assertNotIn("EMISSION", material)

    def test_wet_capture_reaches_full_production_state(self) -> None:
        rain = gd_function(self.capture, "_capture_rain_view")
        self.assertIn('world.call("_advance_surface_wetness", 14.0)', rain)
        self.assertIn('world.get("_surface_wetness")', rain)
        self.assertIn("captured_wetness < 0.999", rain)
        self.assertIn("wetness=%.3f", rain)
        self.assertIn('world.call("_anchor_local_weather",rain_camera)', rain)
        self.assertIn("contact_error=%.3f", rain)
        self.assertIn('await _capture("rain.png", 28)', rain)
        self.assertNotIn('await _capture("rain.png", 70)', rain)

    def test_weather_contact_and_street_substrate_are_explicit(self) -> None:
        weather_anchor = gd_function(self.world, "_anchor_local_weather")
        for token in (
            "RAIN_CONTACT_GROUND_OFFSET := 0.035",
            "terrain_height(anchor.x,anchor.z)+RAIN_CONTACT_GROUND_OFFSET",
            "village_street", "village_crossroad",
        ):
            self.assertIn(token, self.world)
        self.assertIn("_rain_splashes.global_position", weather_anchor)
        self.assertIn("_rain.global_position", weather_anchor)
        self.assertIn("anchor+Vector3.UP*12.0", weather_anchor)

    def test_interior_has_layered_non_shadowing_bounce(self) -> None:
        interior = gd_function(self.world, "_add_authored_interior")
        self.assertIn('window_bounce.name = "Soft side-window bounce"', interior)
        self.assertIn("interior_fill.light_energy = 3.25", interior)
        self.assertIn("window_bounce.light_energy = 1.28", interior)
        self.assertIn("doorway_fill.light_energy = 1.72", interior)
        self.assertIn("window_bounce.shadow_enabled = false", interior)

    def test_inn_replaces_indivisible_merged_furnishings(self) -> None:
        identity = gd_function(self.world, "_configure_interior_model_identity")
        inn = gd_function(self.world, "_add_type_specific_interior")
        counter = gd_function(self.world, "_add_inn_service_counter")
        setting = gd_function(self.world, "_add_inn_trestle_setting")
        fire = gd_function(self.world, "_add_authored_interior_fire")
        self.assertIn('"timber_pbr_merged" in token or "stone_pbr_merged" in token', identity)
        self.assertIn('node.set_meta("scene_side_replacement"', identity)
        for centre in ("Vector3(-4.6,0,1.6)", "Vector3(0.0,0,1.8)"):
            self.assertIn(centre, inn)
        self.assertIn("_add_inn_service_counter(dressing,Vector3(4.75,0,-2.65))", inn)
        self.assertNotIn('"Inn serving counter carcass"', inn)
        for token in (
            "for board_index in 4",
            '"Inn hand-planed counter board"',
            '"Inn recessed service-counter panel"',
            '"Inn service-counter frame stile"',
            '"Inn service-counter frame rail"',
            '"Inn service-counter foot rail"',
            "INTERIOR_FLOOR_VISUAL_TOP",
        ):
            self.assertIn(token, counter)
        for token in (
            "INTERIOR_FLOOR_VISUAL_TOP", "floor_top+0.76", "floor_top+0.46",
            '"Inn joined oak bench seat"', '"Inn hand-planed trestle table top"',
            "var bench_z: float", "var seat_top: float",
            '"Inn trestle setting %d"', '"Inn bench side %d"',
            '"Inn tabletop breadboard end"', '"Inn pegged trestle stretcher"',
            '"Inn joined table side apron"', '"Inn splayed trestle leg"',
            '"Inn trestle foot"', '"Inn trestle shoulder"',
            '"Inn bench joined apron"', '"Inn bench low stretcher"',
        ):
            self.assertIn(token, setting)
        self.assertNotIn("for board_index", setting)
        self.assertNotIn('"Inn joined oak bench companion plank"', setting)
        tableware = gd_function(self.world, "_add_inn_tableware")
        for token in (
            '"Inn wheel-thrown drinking vessel"', '"Inn pulled earthenware cup handle"',
            '"Inn rolled drinking-vessel rim"', '"Inn hammered pewter trencher"',
            "radial_segments = 40",
        ):
            self.assertIn(token, tableware)
        self.assertIn('"Inn worn flagstone hearth apron"', fire)
        self.assertIn('"Inn broad stone hearth lintel"', fire)

        document = glb_json(ROOT / "assets/structures/kingsmead_inn_interior.glb")
        names = {str(node.get("name", "")) for node in document.get("nodes", [])}
        for level in range(3):
            self.assertIn(f"LOD{level}_Timber_PBR_Merged", names)
            self.assertIn(f"LOD{level}_Stone_PBR_Merged", names)
            self.assertIn(f"LOD{level}_Lime_Plaster_PBR_Merged", names)
        self.assertNotIn('"plaster_pbr_merged" in token', identity)

    def test_forest_floor_uses_serrated_leaves_and_denser_licensed_props(self) -> None:
        litter = gd_function(self.world, "_add_leaf_litter_patch")
        understory = gd_function(self.world, "_add_cluster_understory")
        saplings = gd_function(self.world, "_add_cluster_saplings")
        clusters = gd_function(self.world, "_add_forest_clusters")
        tufts = gd_function(self.world, "_forest_floor_tufts")
        ferns = gd_function(self.world, "_forest_fern_cover")
        lod_loader = gd_function(self.world, "_understory_lod_meshes")
        shrub_positions = gd_function(self.world, "_forest_shrub_positions")
        shrub_field = gd_function(self.world, "_add_hedgerow_shrub_field")
        self.assertIn("PackedVector3Array", litter)
        self.assertIn("multimesh.use_colors = true", litter)
        self.assertNotIn("QuadMesh.new()", litter)
        self.assertIn("scatter_random.seed = 18041+cluster_index*6271", understory)
        self.assertIn("for copy_index in 16", understory)
        self.assertIn("sqrt(scatter_random.randf_range(0.04,1.0))*31.0", understory)
        self.assertIn("scatter_random.randf_range(-PI,PI)", understory)
        self.assertIn("scatter_random.seed = 91031+cluster_index*7919", saplings)
        self.assertIn("for index in 36", saplings)
        self.assertIn("for tree_index in 92", clusters)
        for token in ("for index in 1800", "Mesh.PRIMITIVE_TRIANGLES",
                      "multimesh.use_colors = true",
                      'tufts.visibility_range_end = 360.0',
                      "_color_material(Color.WHITE,0.98)",
                      'Color("4f633f").lerp(Color("7d8961")'):
            self.assertIn(token, tufts)
        for token in ('load("res://assets/environment/fern_02/fern_02_runtime.glb")',
                      "var lod_meshes := _understory_lod_meshes(scene)",
                      "for cluster_index in cluster_centers.size()",
                      "for instance_index in 90", "for level in 3",
                      "var ranges := [[0.0,32.0,6.0],[26.0,66.0,8.0],[58.0,110.0,10.0]]",
                      "cover.material_override = fern_material",
                      'cover.set_meta("quality_begin",ranges[level][0])',
                      "random.randf_range(1.75,3.05)",
                      'cover.set_meta("license","CC0-1.0")'):
            self.assertIn(token, ferns)
        self.assertNotIn("cover.visibility_range_end = 360.0", ferns)
        self.assertIn('model.find_child("*_LOD%d" % level,true,false)', lod_loader)
        self.assertNotIn("QuadMesh.new()", tufts)
        self.assertNotIn("QuadMesh.new()", ferns)
        self.assertNotIn("TAU*float(index)/16.0", saplings)
        for token in (
            "random.seed = 388117",
            "for shrub_index in 14",
            "random.randf_range(8.5,29.0)",
        ):
            self.assertIn(token, shrub_positions)
        for token in (
            "field_name := ",
            "random_seed := 574903",
            "visibility_end := 72.0",
            "branch_instance.visibility_range_end = visibility_end",
        ):
            self.assertIn(token, shrub_field)
        build_cover = gd_function(self.world, "_build_forest_understory_cover")
        self.assertNotIn("_add_hedgerow_shrub_field", build_cover)
        weights = re.search(
            r"const FOREST_TREE_SPECS := \[(.*?)\n\]",
            self.world,
            re.DOTALL,
        )
        self.assertIsNotNone(weights)
        fir_weight = sum(
            float(value)
            for value in re.findall(
                r'"id":"fir[^"]*".*?"weight":([0-9.]+)',
                weights.group(1),
            )
        )
        alder_weight = sum(
            float(value)
            for value in re.findall(
                r'"id":"alder[^"]*".*?"weight":([0-9.]+)',
                weights.group(1),
            )
        )
        self.assertAlmostEqual(fir_weight, 0.30, places=5)
        self.assertAlmostEqual(alder_weight, 0.70, places=5)
        for source in ("rock_moss_set_01", "dead_tree_trunk", "tree_stump_01"):
            self.assertIn(source, understory)

    def test_runtime_foliage_uses_official_nontrivial_alpha(self) -> None:
        paths = (
            "assets/environment/tree_small_02/tree_small_02_runtime_tree_small_02_leaves_diff_1k.png",
            "assets/environment/fir_sapling_medium/fir_sapling_medium_runtime_fir_sapling_medium_twigs_diff_1k.png",
            "assets/environment/fern_02/fern_02_runtime_fern_02_diff_1k.png",
        )
        for relative in paths:
            with self.subTest(relative=relative), Image.open(ROOT / relative) as image:
                self.assertEqual(image.mode, "RGBA")
                alpha = image.getchannel("A")
                minimum, maximum = alpha.getextrema()
                self.assertLessEqual(minimum, 8)
                self.assertGreaterEqual(maximum, 247)
                opaque = sum(value >= 128 for value in alpha.get_flattened_data())
                coverage = opaque / float(alpha.width * alpha.height)
                self.assertGreaterEqual(coverage, 0.01)
                self.assertLessEqual(coverage, 0.90)

    def test_official_alpha_repack_is_in_fetch_and_release_pipelines(self) -> None:
        repack = (ROOT / "tools/repack_foliage_alpha.py").read_text(encoding="utf-8")
        fetch = (ROOT / "tools/fetch_open_assets.py").read_text(encoding="utf-8")
        release = (ROOT / "tools/release_pipeline.py").read_text(encoding="utf-8")
        refresh = (ROOT / "tools/refresh_asset_manifest.py").read_text(encoding="utf-8")
        for token in (
            "tree_small_02_leaves_alpha_1k.png",
            "fir_sapling_medium_twigs_alpha_1k.png",
            "fern_02_alpha_1k.png",
            'Image.merge("RGBA"',
            "Official alpha checksum mismatch",
        ):
            self.assertIn(token, repack)
        self.assertIn("repack_foliage_alpha()", fetch)
        self.assertEqual(release.count('"repack_foliage_alpha.py"'), 2)
        self.assertIn('"res://tools/repack_foliage_alpha.py"', refresh)

    def test_facade_windows_have_real_optical_depth(self) -> None:
        window = gd_function(self.world, "_framed_glazed_opening")
        for token in (
            'opening.set_meta("optical_recess_depth_m",0.30)',
            '"Deep window shadow box"',
            '"Recessed window reveal"',
            "var reveal_blocks: Array",
            'Vector3(0,0,-0.255)',
            'Vector3(0,0,-0.225)',
        ):
            self.assertIn(token, window)
        self.assertNotIn('Vector3(0,0,0.035)', window)

    def test_wet_surfaces_pool_locally_instead_of_uniform_gloss(self) -> None:
        road = gd_function(self.world, "_road_surface_material")
        terrain = gd_function(self.world, "_terrain_blend_material")
        puddle = gd_function(self.world, "_puddle_material")
        for token in (
            "float shallow_basin",
            "float standing_water = wetness*clamp(wheel_rut*rut_strength+shallow_basin*0.34*rut_strength,0.0,1.0)",
            "mix(ROUGHNESS,0.065,standing_water)",
            "mix(SPECULAR,0.98,standing_water)",
        ):
            self.assertIn(token, road)
        for token in (
            "float drainage_noise",
            "float pooled_water = wetness*mud_weight",
            "mix(ROUGHNESS,0.085,pooled_water)",
            "mix(SPECULAR,0.96,pooled_water)",
        ):
            self.assertIn(token, terrain)
        self.assertIn("SPECULAR = 0.96", puddle)
        self.assertIn("feather*(0.20+ripples2*0.008)", puddle)

    def test_capture_framing_avoids_old_obstructions(self) -> None:
        village = gd_function(self.capture, "_capture_village_view")
        interior = gd_function(self.capture, "_capture_interior_view")
        combat = gd_function(self.capture, "_capture_combat")
        self.assertIn("WorldClock.set_time(11.45)", village)
        self.assertIn("Vector3(-40.0, camera_ground + 2.18, 7.6)", village)
        self.assertNotIn("Vector3(-60.0, camera_ground + 2.65, 9.0)", village)
        forest = gd_function(self.capture, "_capture_forest_view")
        self.assertIn("Vector3(-145.0,world.terrain_height(-145.0,-102.0),-102.0)", forest)
        self.assertIn("Vector3(3.60, 2.35, -0.85)", interior)
        self.assertIn("Vector3(-4.55, 1.70, 3.65)", interior)
        self.assertNotIn("Vector3(-4.55, 2.30, 3.55)", interior)
        for token in (
            "visible_merged_furnishings", "replacement_tables != 2",
            "replacement_benches != 4", "ALDORIA_INN_VISUAL_REPLACEMENT",
        ):
            self.assertIn(token, interior)
        self.assertIn('_set_actor_animation(player, "AttackHeavy", 0.50)', combat)
        self.assertIn('_set_actor_animation(bandit, "Hit", 0.31)', combat)
        self.assertIn("Vector3(-2.65, 1.85, 3.55)", combat)


if __name__ == "__main__":
    unittest.main()
