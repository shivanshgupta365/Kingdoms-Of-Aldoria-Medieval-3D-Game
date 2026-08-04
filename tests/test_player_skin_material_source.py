#!/usr/bin/env python3
"""Fail-closed contract for the player's photographed skin material."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PLAYER = ROOT / "scripts/actors/player_controller.gd"
EXPORTER = ROOT / "tools/export_mpfb_characters.py"


def gd_function(source: str, name: str) -> str:
    match = re.search(
        rf"(?ms)^(?:static )?func {re.escape(name)}\b.*?(?=^(?:static )?func |\Z)",
        source,
    )
    if match is None:
        raise AssertionError(f"Missing GDScript function: {name}")
    return match.group(0)


class PlayerSkinMaterialSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.player = PLAYER.read_text(encoding="utf-8")
        cls.exporter = EXPORTER.read_text(encoding="utf-8")

    def test_runtime_preserves_albedo_and_removes_only_proven_corrupt_maps(self) -> None:
        sanitizer = gd_function(self.player, "sanitize_player_skin_material")
        for token in (
            "material.albedo_color = Color.WHITE",
            "material.normal_texture = null",
            "material.normal_enabled = false",
            "material.roughness_texture = null",
            "material.metallic_texture = null",
            "material.metallic = 0.0",
            "material.metallic_specular = 0.18",
            "material.roughness = 0.86",
            "material.subsurf_scatter_strength = 0.012",
        ):
            self.assertIn(token, sanitizer)
        self.assertNotIn("albedo_texture", sanitizer)

    def test_player_assignment_calls_sanitizer_and_audits_result(self) -> None:
        apply_materials = gd_function(self.player, "_apply_character_materials")
        self.assertIn("sanitize_player_skin_material(material)", apply_materials)
        for token in (
            "active.normal_enabled",
            "active.normal_texture != null",
            "active.roughness_texture != null",
            "active.metallic_texture != null",
            "active.metallic_specular > 0.20",
            "active.subsurf_scatter_strength > 0.015",
        ):
            self.assertIn(token, apply_materials)
        hair_branch = apply_materials.split('elif lowered.contains("ponytail")', 1)[1].split(
            'elif lowered.contains("shield_iron")', 1
        )[0]
        self.assertNotIn("albedo_color", hair_branch)
        self.assertIn("material.roughness = 0.76", hair_branch)
        self.assertIn("material.metallic = 0.0", hair_branch)

    def test_exporter_disconnects_corrupt_player_auxiliary_maps(self) -> None:
        start = self.exporter.index("def _warm_skin_material")
        end = self.exporter.index("def _finish_hair_material", start)
        skin = self.exporter[start:end]
        self.assertIn('if variant == "player":', skin)
        self.assertIn('default_value = 0.86', skin)
        self.assertIn('default_value = 0.08', skin)
        self.assertIn('"proven_corrupt_maps_disconnected"', skin)
        player_branch = skin[skin.index('if variant == "player":'):skin.index("else:", skin.index('if variant == "player":'))]
        self.assertNotIn('links.new(normal_texture.outputs["Color"]', player_branch)
        self.assertNotIn('links.new(roughness_texture.outputs["Color"]', player_branch)


if __name__ == "__main__":
    unittest.main()
