#!/usr/bin/env python3
"""Fail-closed source checks for the horse defects seen in fresh captures."""

from __future__ import annotations

import ast
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
EXPORTER = ROOT / "tools/export_horse.py"


def function(source: str, name: str) -> str:
    tree = ast.parse(source)
    node = next(
        candidate
        for candidate in tree.body
        if isinstance(candidate, (ast.FunctionDef, ast.AsyncFunctionDef))
        and candidate.name == name
    )
    return ast.get_source_segment(source, node) or ""


class HorseVisualHardRejectSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source = EXPORTER.read_text(encoding="utf-8")
        ast.parse(cls.source)

    def test_mane_and_tail_have_export_time_visibility_bounds(self) -> None:
        groom = function(self.source, "dense_tapered_groom")
        gate = function(self.source, "validate_dense_groom_bounds")
        self.assertIn("validate_dense_groom_bounds(result, spec)", groom)
        for token in (
            "len(mane) < 50", "len(tail) < 54",
            "mane_high.z - mane_low.z < 1.28",
            "tail_high.z - tail_low.z < 4.18",
            "tail_high.y - tail_low.y < 1.18",
            "> 0.78",
            "mane spreads into an angular blade silhouette",
            "tail collapses into a near-invisible centreline cord",
            '{group.name for group in obj.vertex_groups} != {"Bone"}',
            "source inverse bind that can hide it at runtime",
        ):
            self.assertIn(token, gate)

    def test_saddle_has_both_minimum_and_maximum_silhouette_gates(self) -> None:
        gate = function(self.source, "validate_authored_saddle_bounds")
        tack = function(self.source, "authored_tack")
        self.assertIn("seat_width < 1.76", gate)
        self.assertIn("seat_width > 2.18", gate)
        self.assertIn("seat_length > 2.48", gate)
        self.assertIn("exceeds restrained medieval seat bounds", gate)
        self.assertIn("len(tack) != 1", gate)
        self.assertIn("width = 0.96 if heavy else 0.90", tack)
        self.assertIn("length = 1.14 if heavy else 1.04", tack)
        self.assertIn("saddle_thickness = 0.040", tack)
        sheet = function(self.source, "curved_sheet")
        for token in (
            "seat_dish = -crown * 0.18",
            "pommel_rise = crown * 0.34",
            "cantle_rise = crown * 0.62",
            "skirt_samples = 10",
            'obj["aldoria_integrated_saddle_skirts"] = True',
            '"pommel|seat_dish|cantle|knee_skirts"',
        ):
            self.assertIn(token, sheet)
        for rejected in ("Quilted_Saddle_Pad", "Saddle_Knee_Flap", "Anatomical_Girth"):
            self.assertNotIn(rejected, tack)

    def test_bay_coat_rejects_crimson_and_preserves_fibre_response(self) -> None:
        textures = function(self.source, "build_coat_textures")
        material = function(self.source, "coat_material")
        self.assertIn("0.185 + fibre * 0.034", textures)
        self.assertIn("max(0.020, channel * (1.0 - 0.36 * point_mask)", textures)
        self.assertIn("0.59 + height[index] * 0.040", textures)
        self.assertIn("max(0.54, roughness)", textures)
        self.assertIn('normal_map.inputs["Strength"].default_value = 0.78', material)
        self.assertIn('principled.inputs["Coat Weight"].default_value = 0.08', material)
        self.assertIn('material["aldoria_crushed_black_response_rejected"] = True', material)
        self.assertIn('material["aldoria_flat_crimson_coat_rejected"] = True', material)

    def test_leg_and_hoof_corrections_are_not_toy_proportions(self) -> None:
        silhouette = function(self.source, "refine_closeup_silhouette")
        hoof = function(self.source, "refine_weighted_hoof_capsules")
        self.assertIn("lower_belly * 1.02", silhouette)
        self.assertIn("lower_leg * 0.060", silhouette)
        self.assertIn("lower_leg * 0.11 - cannon * 0.07 + fetlock * 0.06", silhouette)
        self.assertIn('body["aldoria_closeup_limb_thickness_gain"] = 0.11', silhouette)
        self.assertIn("head * 0.30", silhouette)
        self.assertIn("muzzle * 0.20", silhouette)
        self.assertIn("point.z += muzzle * 0.22", silhouette)
        self.assertIn("target_minimum_length_ratio = 1.55", hoof)
        self.assertIn("1.42 <= length_ratio <= 2.05", hoof)
        self.assertIn("target_width * 0.80", hoof)
        self.assertIn("toe * 0.08 * bearing", hoof)
        self.assertIn("- 0.055 * vertical", hoof)

    def test_mount_profiles_are_materially_distinct_without_marker_changes(self) -> None:
        self.assertIn("body_width_scale=0.88", self.source)
        self.assertIn("body_length_scale=0.98", self.source)
        self.assertIn("body_width_scale=1.20", self.source)
        self.assertIn("body_length_scale=0.92", self.source)
        self.assertIn("saddle_seat_contact=(0.0, 0.19, 1.406)", self.source)
        self.assertIn("saddle_seat_contact=(0.0, 0.30, 1.466)", self.source)


if __name__ == "__main__":
    unittest.main()
