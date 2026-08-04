#!/usr/bin/env python3
"""Source-only guardrails for the NPC corrupt-atlas runtime remediation."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "scripts/actors/npc_controller.gd").read_text(encoding="utf-8")


def gd_function(name: str) -> str:
    match = re.search(
        rf"^(?:static )?func {re.escape(name)}\(.*?(?=^(?:static )?func |\Z)",
        SOURCE,
        re.MULTILINE | re.DOTALL,
    )
    if match is None:
        raise AssertionError(f"missing GDScript function {name}")
    return match.group(0)


class NPCRuntimeMaterialSourceTests(unittest.TestCase):
    def test_all_residents_have_unique_safe_garment_finishes(self) -> None:
        block = re.search(
            r"const NPC_GARMENT_FINISHES := \{(.*?)\n\}",
            SOURCE,
            re.DOTALL,
        )
        self.assertIsNotNone(block)
        resident_ids = {
            "maud", "osric", "elian", "agnes", "rowan", "tomas",
            "helena", "bren", "aelis", "corin", "mira", "alden",
        }
        entries = set(re.findall(r'^\s*"([a-z]+)": \{', block.group(1), re.MULTILINE))
        self.assertEqual(entries, resident_ids)
        seeds = re.findall(r'"seed":(\d+)', block.group(1))
        self.assertEqual(len(seeds), 12)
        self.assertEqual(len(set(seeds)), 12)

    def test_tunic_identity_is_exact_and_npc_only(self) -> None:
        identity = gd_function("is_npc_tunic_surface_identity")
        self.assertIn('lowered_mesh.contains("villager_")', identity)
        self.assertIn('ends_with("_body_rehmanpolanski_viking_tunic")', identity)
        self.assertIn('lowered_material.begins_with("villager_")', identity)
        self.assertNotIn('"player_', identity)

    def test_clean_wool_is_deterministic_opaque_and_bounded(self) -> None:
        pixel = gd_function("clean_wool_pixel")
        texture = gd_function("create_clean_wool_texture")
        self.assertIn("posmod(x*17+y*31+seed*13,29)", pixel)
        self.assertIn("clampf(", pixel)
        self.assertIn(",0.82,0.98)", pixel)
        self.assertIn(",1.0)", pixel)
        self.assertIn("Image.create_empty(96,96,false,Image.FORMAT_RGBA8)", texture)
        self.assertIn("image.generate_mipmaps()", texture)

    def test_runtime_replaces_tunic_albedo_and_disables_black_normal(self) -> None:
        finish = gd_function("_apply_visual_material_finish")
        sanitizer = gd_function("sanitize_npc_tunic_material")
        self.assertIn("is_npc_tunic_surface_identity", finish)
        self.assertIn("sanitize_npc_tunic_material(", finish)
        self.assertIn("mesh_instance.scale = Vector3(outline_scale.x,1.0,outline_scale.y)", finish)
        self.assertIn("material.albedo_texture = clean_wool_texture", sanitizer)
        self.assertIn("material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED", sanitizer)
        self.assertIn("material.normal_texture = null", sanitizer)
        self.assertIn("material.normal_enabled = false", sanitizer)
        self.assertIn("material = StandardMaterial3D.new()", finish)
        self.assertIn('material.resource_name = "%s_clean_runtime_tunic" % npc_id', finish)
        self.assertNotIn("assets/animals", finish)
        self.assertNotIn("player.glb", finish)

    def test_body_keeps_photographed_albedo_but_drops_proven_corrupt_maps(self) -> None:
        skin = gd_function("sanitize_npc_skin_material")
        self.assertIn("material.normal_texture = null", skin)
        self.assertIn("material.normal_enabled = false", skin)
        self.assertIn("material.roughness_texture = null", skin)
        self.assertIn("material.metallic_texture = null", skin)
        self.assertIn("material.roughness = 0.83", skin)
        self.assertNotIn("albedo_texture", skin)

    def test_exporter_marks_generated_normal_dirty_before_packing(self) -> None:
        exporter = (ROOT / "tools/export_mpfb_characters.py").read_text(encoding="utf-8")
        skin_start = exporter.index("def _warm_skin_material")
        skin_end = exporter.index("def _finish_hair_material", skin_start)
        skin = exporter[skin_start:skin_end]
        self.assertLess(
            skin.index("normal_image.pixels.foreach_set(normal_pixels)"),
            skin.index("normal_image.update()"),
        )
        self.assertLess(
            skin.index("roughness_image.pixels.foreach_set(roughness_pixels)"),
            skin.index("roughness_image.update()"),
        )
        tunic_start = exporter.index("def _finish_viking_material")
        tunic_end = exporter.index("def _finish_eye_material", tunic_start)
        tunic = exporter[tunic_start:tunic_end]
        self.assertLess(
            tunic.index("normal_image.pixels.foreach_set(normal_pixels)"),
            tunic.index("normal_image.update()"),
        )


if __name__ == "__main__":
    unittest.main()
