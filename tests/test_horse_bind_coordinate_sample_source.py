#!/usr/bin/env python3
"""Regression for real source-derived horse bind coordinates and side labels."""

from __future__ import annotations

import ast
import unittest
from pathlib import Path

from tools.diagnose_horse_bind_coordinates import (
    physical_chain_longitudinal_diagnostics,
    physical_pair_diagnostics,
    sample_lod0_extras,
    sample_lod0_joint_centroids,
    sample_weighted_hoof_capsule_bounds,
    validate_source_blend_record,
)


ROOT = Path(__file__).resolve().parents[1]
EXPORTER = ROOT / "tools/export_horse.py"


def function(source: str, name: str) -> str:
    tree = ast.parse(source)
    for node in tree.body:
        if isinstance(node, ast.FunctionDef) and node.name == name:
            return ast.get_source_segment(source, node) or ""
    raise AssertionError(f"missing function {name}")


class HorseBindCoordinateSampleTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source_hash = validate_source_blend_record(ROOT)
        cls.samples = {
            mount: sample_lod0_joint_centroids(ROOT / "assets/animals" / f"{mount}.glb")
            for mount in ("alder_courser", "grey_destrier")
        }
        cls.hoof_samples = {
            mount: sample_weighted_hoof_capsule_bounds(ROOT / "assets/animals" / f"{mount}.glb")
            for mount in ("alder_courser", "grey_destrier")
        }
        cls.extras = {
            mount: sample_lod0_extras(ROOT / "assets/animals" / f"{mount}.glb")
            for mount in ("alder_courser", "grey_destrier")
        }
        cls.exporter = EXPORTER.read_text(encoding="utf-8")

    def test_sample_is_checksum_bound_to_the_real_retained_blend(self) -> None:
        self.assertEqual(
            self.source_hash,
            "9cca670b93a74d50e89263e50d55ab035a6c46aa7d2b21e354bdac6987037f4a",
        )

    def test_real_skin_sample_proves_base_fore_and_mirrored_suffix_sides(self) -> None:
        for mount, sample in self.samples.items():
            for left_name, right_name in (
                ("Bone_L", "Bone_R"),
                ("Bone_L.001", "Bone_R.001"),
                ("Bone_L.002", "Bone_R.002"),
                ("Bone_R.003", "Bone_L.003"),
                ("Bone_R.004", "Bone_L.004"),
                ("Bone_R.005", "Bone_L.005"),
            ):
                self.assertLess(sample[left_name][0], -0.04, f"{mount}:{left_name}")
                self.assertGreater(sample[right_name][0], 0.04, f"{mount}:{right_name}")
                self.assertGreater(
                    sample[right_name][0] - sample[left_name][0],
                    0.18,
                    f"{mount}:{left_name}/{right_name}",
                )
                self.assertLess(
                    abs(sample[left_name][1] - sample[right_name][1]),
                    0.12,
                    f"{mount}:{left_name}/{right_name} joint height",
                )
                self.assertLess(
                    abs(sample[left_name][2] - sample[right_name][2]),
                    0.15,
                    f"{mount}:{left_name}/{right_name} longitudinal twist",
                )

    def test_corrected_derivatives_stay_under_the_exported_height_solve_limit(self) -> None:
        for mount, sample in self.samples.items():
            diagnostics = physical_pair_diagnostics(sample)
            if self.extras[mount].get("aldoria_bind_height_symmetry_solved"):
                self.assertLess(
                    diagnostics["fore_upper"]["joint_height_delta"],
                    0.025,
                    f"{mount}: corrected derivative exceeds normalized solve residual",
                )
            else:
                # During the serialized two-mount transition only the not-yet
                # regenerated derivative may retain the old source asymmetry.
                self.assertEqual(mount, "grey_destrier")
                self.assertGreater(diagnostics["fore_upper"]["joint_height_delta"], 0.08)
            self.assertLess(diagnostics["fore_cannon"]["joint_height_delta"], 0.02, mount)
            self.assertLess(diagnostics["fore_hoof"]["joint_height_delta"], 0.02, mount)

    def test_real_sample_proves_base_chains_are_fore_and_suffix_chains_are_hind(self) -> None:
        for mount, sample in self.samples.items():
            longitudinal = physical_chain_longitudinal_diagnostics(sample)
            self.assertLess(longitudinal["fore_centre_blender_y"], -0.35, mount)
            self.assertGreater(longitudinal["hind_centre_blender_y"], 0.45, mount)
            self.assertGreater(longitudinal["hind_minus_fore_blender_y"], 0.85, mount)

    def test_real_weighted_hoof_samples_are_available_for_all_physical_limbs(self) -> None:
        for mount, hooves in self.hoof_samples.items():
            self.assertEqual(set(hooves), {"fore_l", "fore_r", "hind_l", "hind_r"})
            for physical_name, bounds in hooves.items():
                self.assertGreater(bounds["vertex_samples"], 500, f"{mount}:{physical_name}")
                self.assertGreater(bounds["width_x"], 0.10, f"{mount}:{physical_name}")
                self.assertGreater(bounds["length_z"], bounds["width_x"], f"{mount}:{physical_name}")
                self.assertLess(bounds["height_y"], bounds["length_z"], f"{mount}:{physical_name}")
                self.assertGreaterEqual(
                    bounds["length_z"] / bounds["width_x"],
                    1.05,
                    f"{mount}:{physical_name} sampled length/width",
                )
                self.assertTrue(
                    0.32 <= bounds["height_y"] / bounds["width_x"] <= 1.15,
                    f"{mount}:{physical_name} sampled height/width",
                )

    def test_exporter_uses_the_measured_source_side_mapping(self) -> None:
        longitudinal_mapping = function(self.exporter, "_source_limb_is_fore")
        mapping = function(self.exporter, "_source_limb_side_sign")
        symmetry = function(self.exporter, "symmetrize_weighted_limb_joint_heights")
        hoof_refinement = function(self.exporter, "refine_weighted_hoof_capsules")
        validation = function(self.exporter, "validate_bind_pose_anatomy")
        repair = function(self.exporter, "repair_visuals")
        for token in (
            'return -1.0 if group_name.startswith("Bone_R") else 1.0',
            'return -1.0 if group_name.startswith("Bone_L") else 1.0',
        ):
            self.assertIn(token, mapping)
        self.assertIn(
            'return not any(suffix in group_name for suffix in (".003", ".004", ".005"))',
            longitudinal_mapping,
        )
        self.assertIn(
            '"fore_l": ("Bone_L", "Bone_L.001", "Bone_L.002")',
            validation,
        )
        self.assertIn(
            '"fore_r": ("Bone_R", "Bone_R.001", "Bone_R.002")',
            validation,
        )
        self.assertIn(
            '"hind_l": ("Bone_R.003", "Bone_R.004", "Bone_R.005")',
            validation,
        )
        self.assertIn(
            '"hind_r": ("Bone_L.003", "Bone_L.004", "Bone_L.005")',
            validation,
        )
        for token in (
            "for _iteration in range(8)",
            "membership.weight * group_corrections.get",
            "final_max > 0.08",
            "weighted limb-height solve did not converge",
            'body["aldoria_bind_height_symmetry_solved"] = True',
        ):
            self.assertIn(token, symmetry)
        for token in (
            "target_length = 1.02",
            "target_height = 0.52",
            "target_minimum_length_ratio = 1.55",
            "target_length / target_minimum_length_ratio",
            "target_width * target_minimum_length_ratio",
            "length > 1.06",
            "height > 0.62",
            "hoof refinement has unrealistic proportions",
            'body["aldoria_weighted_hoof_capsules_refined"] = True',
        ):
            self.assertIn(token, hoof_refinement)
        self.assertLess(
            repair.index("refine_weighted_hoof_capsules(body, spec)"),
            repair.index("symmetrize_weighted_limb_joint_heights(body, spec)"),
        )
        self.assertLess(
            repair.index("symmetrize_weighted_limb_joint_heights(body, spec)"),
            repair.index("validate_bind_pose_anatomy(body, rig, spec)"),
        )

        actions = function(self.exporter, "create_actions")
        self.assertIn(
            'upper_legs = ("Bone_R.003", "Bone_R", "Bone_L.003", "Bone_L")',
            actions,
        )


if __name__ == "__main__":
    unittest.main()
