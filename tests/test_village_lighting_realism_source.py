#!/usr/bin/env python3
"""Fast guards for the Kingsmead exposure and foreground-composition pass."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
WORLD = ROOT / "scripts/world/world_builder.gd"


def gd_function(source: str, name: str) -> str:
    match = re.search(rf"func {re.escape(name)}\(.*?(?=\nfunc |\Z)", source, re.DOTALL)
    if match is None:
        raise AssertionError(f"missing GDScript function {name}")
    return match.group(0)


class VillageLightingRealismSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.world = WORLD.read_text(encoding="utf-8")

    def test_daylight_key_points_down_and_keeps_overcast_fill(self) -> None:
        clock = gd_function(self.world, "_on_time_changed")
        for token in (
            "var solar_elevation := lerpf(7.0,63.0,daylight)",
            "Vector3(-solar_elevation",
            "lerpf(0.22,1.24,daylight)",
            "lerpf(0.04,0.68,daylight)",
        ):
            self.assertIn(token, clock)
        self.assertNotIn("Vector3(angle, -32.0, 0.0)", clock)
        environment = gd_function(self.world, "_build_environment")
        self.assertIn("Environment.AMBIENT_SOURCE_COLOR", environment)
        self.assertIn("Color(0.94,0.97,1.0)", environment)
        self.assertIn("_environment.ssao_intensity = 0.72", environment)

    def test_street_material_preserves_dry_midtones(self) -> None:
        road = gd_function(self.world, "_road_surface_material")
        self.assertIn("tint.rgb*0.54", road)
        self.assertIn("wheel_rut*0.20*rut_strength", road)
        self.assertIn('Color("989286")', self.world)

    def test_rejected_card_hedges_stay_out_of_street_evidence_corridor(self) -> None:
        props = gd_function(self.world, "_build_village_props")
        for rejected in (
            "Vector3(-29,0,14)",
            "Vector3(-18,0,15)",
            "Vector3(2,0,15)",
            "Vector3(31,0,14)",
        ):
            self.assertNotIn(rejected, props)

    def test_exterior_glbs_receive_per_surface_poly_haven_pbr(self) -> None:
        add_structure = gd_function(self.world, "_add_authored_structure")
        configure = gd_function(self.world, "_configure_authored_lods")
        apply_material = gd_function(self.world, "_apply_authored_material")
        binding = gd_function(self.world, "_authored_material_binding")
        semantic_resolver = gd_function(self.world, "_authored_surface_semantic")
        self.assertIn("_configure_authored_lods(model,1.0,house_name)", add_structure)
        self.assertIn("_apply_authored_material(node,weather_exposure,facade_variant,level == 0)", configure)
        for token in (
            "mesh.surface_get_material(surface_index)",
            "source_material.resource_name.to_lower()",
            "set_surface_override_material(",
            '"aldoria_pbr_surface_overrides"',
        ):
            self.assertIn(token, apply_material)
        for semantic in (
            '"stone_pbr" in token',
            '"_plaster" in token',
            '"thatch_pbr" in token',
            '"iron_pbr" in token',
            '"leadlight_glass" in token',
            '"_cloth" in token',
            '"weathered_wattle" in token',
        ):
            self.assertIn(semantic, semantic_resolver)
        self.assertIn('"plaster_warm"', binding)
        self.assertIn('"plaster_lime"', binding)

    def test_facade_pbr_is_shared_uv_mapped_and_only_used_by_lod0(self) -> None:
        materials = gd_function(self.world, "_build_materials")
        facade = gd_function(self.world, "_facade_pbr_material")
        binding = gd_function(self.world, "_authored_material_binding")
        for key in (
            "facade_stone",
            "facade_plaster",
            "facade_plaster_warm",
            "facade_plaster_lime",
            "facade_wood",
            "facade_thatch",
            "lod_stone",
            "lod_plaster",
            "lod_wood",
            "lod_thatch",
        ):
            self.assertIn(f'_materials["{key}"]', materials)
        self.assertIn("material.uv1_triplanar = false", facade)
        self.assertIn("material.uv1_world_triplanar = false", facade)
        self.assertIn('"facade_"+material_key', binding)
        self.assertIn('"lod_"+material_key', binding)
        self.assertIn("detailed_pbr", binding)

    def test_facade_pbr_covers_village_view_without_translucent_lod_dither(self) -> None:
        configure = gd_function(self.world, "_configure_authored_lods")
        for token in (
            "node.visibility_range_end = 90.0",
            "node.visibility_range_begin = 90.0",
            "node.visibility_range_end = 170.0",
            "node.visibility_range_begin = 170.0",
            "GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED",
        ):
            self.assertIn(token, configure)
        self.assertNotIn("node.visibility_range_end = 58.0", configure)
        self.assertNotIn("VISIBILITY_RANGE_FADE_SELF", configure)

    def test_overcast_key_fill_ratio_preserves_shaded_facades(self) -> None:
        environment = gd_function(self.world, "_build_environment")
        clock = gd_function(self.world, "_on_time_changed")
        self.assertIn("_sun.light_energy = 0.52", environment)
        self.assertIn("_environment.ambient_light_energy = 1.24", environment)
        self.assertIn("lerpf(0.03,0.52,daylight)", clock)
        self.assertIn("lerpf(0.22,1.24,daylight)", clock)
        self.assertIn("_sun.light_angular_distance = 3.0", environment)
        self.assertIn("_sun.shadow_opacity = 0.42", environment)
        self.assertIn("_sun.shadow_blur = 1.8", environment)

    def test_non_glass_facades_force_opaque_materials(self) -> None:
        facade = gd_function(self.world, "_facade_pbr_material")
        apply_material = gd_function(self.world, "_apply_authored_material")
        self.assertIn("BaseMaterial3D.TRANSPARENCY_DISABLED", facade)
        self.assertIn("BaseMaterial3D.CULL_BACK", facade)
        self.assertIn('str(binding["key"]) != "glass"', apply_material)
        self.assertIn('"aldoria_opaque_surface_%d"', apply_material)

    def test_village_capture_asserts_live_clock_lighting_values(self) -> None:
        capture_source = (ROOT / "tests/visual_capture.gd").read_text(encoding="utf-8")
        village = gd_function(capture_source, "_capture_village_view")
        diagnostics = gd_function(self.world, "lighting_diagnostics")
        for token in (
            "world.lighting_diagnostics()",
            "sun_energy < 0.46",
            "ambient_energy < 1.12",
            "background_energy < 0.60",
            "sun_direction_y >= -0.25",
            "ALDORIA_OVERCAST_LIGHTING",
        ):
            self.assertIn(token, village)
        for token in (
            '"sun_energy":_sun.light_energy',
            '"ambient_energy":_environment.ambient_light_energy',
            '"sun_direction_y":light_direction.y',
        ):
            self.assertIn(token, diagnostics)

    def test_visible_facades_report_exact_runtime_bindings_and_cache_state(self) -> None:
        capture_source = (ROOT / "tests/visual_capture.gd").read_text(encoding="utf-8")
        village = gd_function(capture_source, "_capture_village_view")
        apply_material = gd_function(self.world, "_apply_authored_material")
        recorder = gd_function(self.world, "_record_facade_surface_binding")
        diagnostics = gd_function(self.world, "facade_material_diagnostics")
        self.assertIn("_record_facade_surface_binding(", apply_material)
        for token in (
            '"counts":{}',
            '"tokens":[]',
            '"has_albedo_texture":standard.albedo_texture != null',
            '"transparency":standard.transparency',
            '"cull_mode":standard.cull_mode',
        ):
            self.assertIn(token, recorder)
        for token in (
            '"weather_cache_size":_weather_material_cache.size()',
            '"weather_binding_count":_weather_material_bindings.size()',
            '"surface_wetness":_surface_wetness',
        ):
            self.assertIn(token, diagnostics)
        for token in (
            'world.facade_material_diagnostics(village_camera)',
            '["stone","plaster","wood","thatch"]',
            '"ALDORIA_FACADE_BINDINGS',
            '"ALDORIA_FACADE_CACHE',
            '"has_albedo_texture"',
        ):
            self.assertIn(token, village)

    def test_street_has_distinct_grounded_work_stations_and_plot_fences(self) -> None:
        props = gd_function(self.world, "_build_village_props")
        edge = gd_function(self.world, "_add_street_edge_life")
        station = gd_function(self.world, "_street_work_station")
        self.assertIn("_add_street_edge_life(props)", props)
        for identity in (
            "Inn cordwood and chopping",
            "Weaver delivery handcart",
            "Smith charcoal exchange",
            "Stable fodder staging",
            "Mill flour collection",
        ):
            self.assertIn(identity, edge)
        for kind in ('"chopping":', '"delivery":', '"charcoal":', '"fodder":', '"flour":'):
            self.assertIn(kind, station)
        self.assertEqual(edge.count("Irregular household verge fence"), 1)
        self.assertIn("_register_route_footprint(station,footprint)", edge)
        self.assertIn("_navigation_obstacle(", edge)
        self.assertIn("_street_verge_tufts()", edge)

    def test_street_tufts_are_deterministic_batched_geometry_not_cards(self) -> None:
        tufts = gd_function(self.world, "_street_verge_tufts")
        for token in (
            "random.seed = 240519",
            "for index in 220",
            "multimesh.use_colors = true",
            "multimesh.instance_count = transforms.size()",
            "visibility_range_end = 58.0",
            "SHADOW_CASTING_SETTING_OFF",
        ):
            self.assertIn(token, tufts)
        self.assertNotIn("QuadMesh.new()", tufts)
        self.assertNotIn("TorusMesh.new()", tufts)
        self.assertNotIn("scene.instantiate()", tufts)

    def test_far_facade_palette_is_readable_and_natural(self) -> None:
        materials = gd_function(self.world, "_build_materials")
        for colour in (
            'Color("8f887e")',
            'Color("c4b8a8")',
            'Color("c6b59b")',
            'Color("bfc2b4")',
            'Color("86654b")',
            'Color("82786a")',
        ):
            self.assertIn(colour, materials)

    def test_plaster_tints_are_bounded_gains_not_dark_multipliers(self) -> None:
        materials = gd_function(self.world, "_build_materials")
        self.assertIn("Color(1.08,1.035,0.97)", materials)
        self.assertIn("Color(1.055,1.07,1.015)", materials)
        self.assertNotIn('Color("d6c3a0")', materials)
        self.assertNotIn('Color("c8c9b2")', materials)

    def test_terrain_keeps_natural_scan_response_without_mustard_gain(self) -> None:
        terrain = gd_function(self.world, "_terrain_blend_material")
        self.assertIn("vec3 grass_tint = vec3(0.78,0.91,0.88)", terrain)
        self.assertIn("mix(grass_source,grass_source*grass_tint,0.58)*0.94", terrain)
        self.assertNotIn("pow(texture(grass_albedo", terrain)
        self.assertNotIn("*1.14", terrain)

    def test_tall_foreground_props_are_human_scale_and_repositioned(self) -> None:
        props = gd_function(self.world, "_build_village_props")
        lantern = gd_function(self.world, "_lantern_post")
        self.assertIn("for x in [-10.0, 24.0, 55.0]", props)
        self.assertNotIn("for x in [-34.0, 18.0, 52.0]", props)
        self.assertIn("Vector3(0.15,3.1,0.15)", lantern)
        self.assertIn("Vector3(0.22,0.32,0.22)", lantern)
        self.assertNotIn("Vector3(0.52, 0.72, 0.52)", lantern)

    def test_washing_is_draped_and_interior_floor_is_continuous(self) -> None:
        line = gd_function(self.world, "_village_clothesline")
        cloth = gd_function(self.world, "_draped_linen_panel")
        floor = gd_function(self.world, "_add_interior_floorboards")
        self.assertIn("_draped_linen_panel(", line)
        self.assertNotIn("QuadMesh.new()", line)
        self.assertIn("columns := 8", cloth)
        self.assertIn("surface.generate_normals()", cloth)
        self.assertIn("Continuous hand-adzed oak interior floor", floor)
        self.assertEqual(floor.count("_beveled_block("), 1)
        self.assertNotIn("for board_index", floor)
        self.assertNotIn("floorboard seam bed", floor)


if __name__ == "__main__":
    unittest.main()
