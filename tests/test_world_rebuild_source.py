#!/usr/bin/env python3
"""Static regression contract for the authored world rebuild source."""

from __future__ import annotations

import ast
import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class WorldRebuildSourceTests(unittest.TestCase):
    def test_python_generators_parse(self) -> None:
        for relative in (
            "tools/generate_original_structures.py",
            "tools/generate_original_foliage.py",
            "tools/generate_forest_variants.py",
        ):
            ast.parse((ROOT / relative).read_text(encoding="utf-8"), filename=relative)

    def test_five_interiors_and_three_cottages_are_explicit(self) -> None:
        source = (ROOT / "scripts/world/world_builder.gd").read_text(encoding="utf-8")
        for path in (
            "kingsmead_inn_interior.glb", "blacksmith_forge_interior.glb",
            "westmere_farmhouse_interior.glb", "timber_stable_interior.glb",
            "mauds_cottage_interior.glb", "mauds_cottage.glb",
            "riverside_cottage.glb", "chandlers_house.glb",
        ):
            self.assertEqual(source.count(path), 1, path)
        self.assertNotIn("medieval_interior_set.glb", source)

    def test_rejected_understorey_is_fail_closed_at_runtime(self) -> None:
        source = (ROOT / "scripts/world/world_builder.gd").read_text(encoding="utf-8")
        function = re.search(
            r"func _build_forest_understory_cover\(\).*?(?=\nfunc )", source, re.DOTALL
        )
        self.assertIsNotNone(function)
        runtime = function.group(0)
        self.assertNotIn("UNDERSTORY_VARIANTS", runtime)
        self.assertNotIn("scene.instantiate", runtime)
        self.assertNotIn("_add_understory_lod_multimesh", runtime)
        self.assertIn("REJECTED_UNDERSTORY_RENDER_ENABLED", runtime)
        self.assertIn("true alpha-cutout leaflet asset", runtime)
        for token in ("bracken_fan_a", "bracken_fan_b", "wood_fern", "nettle_clump"):
            self.assertIn(token, source)
        self.assertIn("REJECTED_UNDERSTORY_RENDER_ENABLED := false", source)

    def test_wetness_is_gradual_and_exposure_scoped(self) -> None:
        source = (ROOT / "scripts/world/world_builder.gd").read_text(encoding="utf-8")
        for token in (
            "WETNESS_ACCUMULATION_RATE", "WETNESS_DRYING_RATE",
            "next_surface_wetness", "_advance_surface_wetness",
            "_register_weather_material", "weather_exposure",
        ):
            self.assertIn(token, source)
        weather_handler = re.search(
            r"func _on_weather_changed\(.*?(?=\nfunc )", source, re.DOTALL
        )
        self.assertIsNotNone(weather_handler)
        self.assertNotIn("set_shader_parameter(\"wetness\",wetness)", weather_handler.group(0))

    def test_landmarks_do_not_instantiate_runtime_primitive_visuals(self) -> None:
        source = (ROOT / "scripts/world/world_builder.gd").read_text(encoding="utf-8")
        self.assertIn("alderwatch_ruins.glb", source)
        self.assertIn("alderwood_bandit_camp.glb", source)
        self.assertEqual(source.count("_camp_tent("), 1)
        self.assertEqual(source.count("_rubble_wall("), 1)

    def test_sword_state_has_authored_transitions_and_guarded_locomotion(self) -> None:
        controller = (ROOT / "scripts/actors/player_controller.gd").read_text(encoding="utf-8")
        exporter = (ROOT / "tools/export_mpfb_characters.py").read_text(encoding="utf-8")
        for token in ("DrawSword", "SheathSword", "CombatIdle", "CombatWalk"):
            self.assertIn(f'&"{token}"', controller)
            self.assertIn(f'action("{token}"', exporter)
        self.assertIn("_request_weapon_state", controller)
        self.assertIn("_weapon_transition_active", controller)
        self.assertNotIn('_play_action_animation(&"Block", 0.3)', controller)


if __name__ == "__main__":
    unittest.main()
