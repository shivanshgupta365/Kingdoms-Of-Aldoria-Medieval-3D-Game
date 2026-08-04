#!/usr/bin/env python3
"""Guards for the rejected inn floor, wall, furniture, and pottery defects."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
WORLD = ROOT / "scripts/world/world_builder.gd"
CAPTURE = ROOT / "tests/visual_capture.gd"


def gd_function(source: str, name: str) -> str:
    match = re.search(rf"func {re.escape(name)}\(.*?(?=\nfunc |\Z)", source, re.DOTALL)
    if match is None:
        raise AssertionError(f"missing GDScript function {name}")
    return match.group(0)


class InteriorHardRejectSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.world = WORLD.read_text(encoding="utf-8")
        cls.capture = CAPTURE.read_text(encoding="utf-8")

    def test_floor_is_one_thin_finish_without_raised_grid_geometry(self) -> None:
        floor = gd_function(self.world, "_add_interior_floorboards")
        self.assertEqual(floor.count("_beveled_block("), 1)
        self.assertIn('"Continuous hand-adzed oak interior floor"', floor)
        self.assertIn("Vector3(width-0.82,0.042,depth-0.88)", floor)
        for rejected in (
            "for board_index",
            "Hand adzed interior floorboard",
            "floorboard seam bed",
            "y_offset",
        ):
            self.assertNotIn(rejected, floor)
        self.assertNotIn("_collision_box", floor)

    def test_inn_wall_lining_is_continuous_and_preserves_the_doorway(self) -> None:
        build = gd_function(self.world, "_add_authored_interior")
        lining = gd_function(self.world, "_add_interior_wall_lining")
        self.assertEqual(build.count("_add_interior_wall_lining(house,width,depth,house_name)"), 1)
        for token in (
            'house_name != "The Crown & Hearth Inn"',
            '"Inn seamless rear lime-plaster lining"',
            '"Inn seamless side lime-plaster lining"',
            '"Inn seamless front lime-plaster return"',
            "var doorway_width := 2.5",
            '"Inn lime-plaster doorway lintel"',
        ):
            self.assertIn(token, lining)
        self.assertNotIn("_collision_box", lining)

    def test_wall_and_ceiling_bands_are_recessed_slim_and_sparse(self) -> None:
        lining = gd_function(self.world, "_add_interior_wall_lining")
        ceiling = gd_function(self.world, "_add_interior_ceiling")
        inn = gd_function(self.world, "_add_type_specific_interior")
        for token in (
            "var inset := 0.54",
            "var wall_height := 3.84",
            "Vector3(doorway_width,0.28,thickness+0.004)",
        ):
            self.assertIn(token, lining)
        self.assertNotIn("Vector3(doorway_width,0.72", lining)
        self.assertIn("Vector3(bay_width-0.08,0.065,depth-0.72)", ceiling)
        self.assertIn("for beam_x in range(1,bay_count,2)", ceiling)
        self.assertIn("Vector3(0.14,0.16,depth-0.52)", ceiling)
        self.assertIn("Vector3(width*0.86,0.13,0.14)", inn)

    def test_close_interior_materials_are_neutral_and_less_relief_heavy(self) -> None:
        materials = gd_function(self.world, "_build_materials")
        for token in (
            'Color(0.76,0.72,0.67)',
            "inn_oak.normal_scale = 0.58",
            "inn_oak.roughness = 0.88",
            'Color(1.14,1.105,1.04)',
            "inn_lime.normal_scale = 0.48",
            "inn_lime.roughness = 0.92",
        ):
            self.assertIn(token, materials)

    def test_joined_furniture_keeps_replacement_counts_without_slab_stacks(self) -> None:
        setting = gd_function(self.world, "_add_inn_trestle_setting")
        self.assertEqual(setting.count('"Inn hand-planed trestle table top"'), 1)
        self.assertEqual(setting.count('"Inn joined oak bench seat"'), 1)
        self.assertIn("for side_value in [-1.0,1.0]", setting)
        self.assertNotIn("for board_index", setting)
        self.assertNotIn("companion plank", setting)
        for token in (
            '"Inn tabletop breadboard end"',
            '"Inn joined table side apron"',
            '"Inn splayed trestle leg"',
            '"Inn trestle foot"',
            '"Inn trestle shoulder"',
            '"Inn bench joined apron"',
        ):
            self.assertIn(token, setting)
        self.assertIn('replacement_tables != 2', self.capture)
        self.assertIn('replacement_benches != 4', self.capture)

    def test_inn_furniture_is_human_scaled_and_not_layered_rail_sized(self) -> None:
        setting = gd_function(self.world, "_add_inn_trestle_setting")
        for token in (
            "var table_thickness: float = 0.075",
            "Vector3(1.92,table_thickness,0.70)",
            "Vector3(1.64,0.11,0.055)",
            "Vector3(0.12,leg_height,0.10)",
            "Vector3(1.74,seat_thickness,0.27)",
            "Vector3(1.46,0.09,0.065)",
            "Vector3(0.105,0.34,0.085)",
        ):
            self.assertIn(token, setting)
        for rejected in (
            "Vector3(2.55,table_thickness,0.86)",
            "Vector3(2.20,seat_thickness,0.34)",
            "var seat_thickness := 0.12",
        ):
            self.assertNotIn(rejected, setting)
        self.assertGreaterEqual(setting.count('_materials["inn_oak"]'), 8)

    def test_pottery_has_profiled_bodies_rims_handles_and_floor_contact(self) -> None:
        dressing = gd_function(self.world, "_add_interior_dressing")
        crock = gd_function(self.world, "_hand_thrown_crock")
        tableware = gd_function(self.world, "_add_inn_tableware")
        self.assertIn("INTERIOR_FLOOR_VISUAL_TOP", dressing)
        self.assertNotIn("Vector3(2.8,1.38,1.65)", dressing)
        for token in (
            '"Wheel-thrown crock foot belly shoulder and neck"',
            "Vector2(0.0,-height*0.5)",
            "],36)",
            '"Rolled earthenware crock rim"',
            '"Pulled earthenware crock handle"',
            "rim_mesh.rings = 32",
        ):
            self.assertIn(token, crock)
        for token in (
            "],36)",
            '"Inn rolled drinking-vessel rim"',
            '"Inn pulled earthenware cup handle"',
        ):
            self.assertIn(token, tableware)

    def test_tableware_is_small_varied_and_has_visible_vertical_handles(self) -> None:
        tableware = gd_function(self.world, "_add_inn_tableware")
        for token in (
            "var vessel_colours :=",
            "var slip_colours :=",
            "[0.070,0.062,0.066]",
            "[0.20,0.17,0.185]",
            '"Inn ash-slip vessel shoulder band"',
            "handle.rotation.z = PI*0.5",
            "plate_mesh.top_radius = 0.17",
        ):
            self.assertIn(token, tableware)
        for rejected in (
            "Vector2(0.0,-0.16)",
            "plate_mesh.top_radius = 0.25",
            "handle.rotation.y = PI*0.5",
        ):
            self.assertNotIn(rejected, tableware)


if __name__ == "__main__":
    unittest.main()
