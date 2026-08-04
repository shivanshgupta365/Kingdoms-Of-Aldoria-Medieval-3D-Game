#!/usr/bin/env python3
"""Source regression contract for visible mounted hand/foot contact correction."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PLAYER = ROOT / "scripts/actors/player_controller.gd"
HORSE_EXPORTER = ROOT / "tools/export_horse.py"


class MountedContactPoseSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source = PLAYER.read_text(encoding="utf-8")
        cls.horse_exporter = HORSE_EXPORTER.read_text(encoding="utf-8")

    def test_export_contract_requires_credible_grip_sole_seat_and_thigh_contact(self) -> None:
        for token in (
            "MAX_REIN_GRIP_ERROR_M = 0.12",
            "MAX_STIRRUP_SOLE_ERROR_M = 0.10",
            "MAX_PELVIS_SEAT_ERROR_M = 0.05",
            "MIN_THIGH_SADDLE_CLEARANCE_M = 0.025",
            "MAX_THIGH_SADDLE_CLEARANCE_M = 0.16",
            'metadata["aldoria_requires_pelvis_saddle_thigh_audit"] = True',
        ):
            self.assertIn(token, self.horse_exporter)
        measurement = re.search(
            r"func mounted_attachment_errors\(\).*?(?=\nfunc )", self.source, re.DOTALL
        )
        self.assertIsNotNone(measurement)
        body = measurement.group(0)
        self.assertIn(
            "rider_marker.global_position.distance_to(horse_marker.global_position)", body
        )
        self.assertIn(".dot(outward)", body)
        self.assertNotIn("get_bone_global_pose", body)

    def test_all_four_anatomical_two_bone_chains_target_authored_markers(self) -> None:
        solver_pass = re.search(
            r"func _run_mounted_contact_solver_pass\(\).*?(?=\nfunc _correct_mounted_pelvis_contact)",
            self.source,
            re.DOTALL,
        )
        self.assertIsNotNone(solver_pass)
        body = solver_pass.group(0)
        for chain in (
            '[&"thigh_l", &"calf_l", &"foot_l", definition.rider_sole_left_marker, definition.stirrup_foot_left_marker]',
            '[&"thigh_r", &"calf_r", &"foot_r", definition.rider_sole_right_marker, definition.stirrup_foot_right_marker]',
            '[&"upperarm_l", &"lowerarm_l", &"hand_l", definition.rider_grip_left_marker, definition.rein_hand_left_marker]',
            '[&"upperarm_r", &"lowerarm_r", &"hand_r", definition.rider_grip_right_marker, definition.rein_hand_right_marker]',
        ):
            self.assertIn(chain, body)
        self.assertLess(body.index('definition.rider_sole_left_marker'), body.index('definition.rider_grip_left_marker'))
        self.assertIn("var rider_marker := _rider_marker(chain[3])", body)
        self.assertIn("float(current_errors[contact_label]) <= contact_limit", body)
        self.assertIn("mounted_horse.get_contact_marker(chain[4])", body)
        self.assertIn(
            "_skeleton.global_transform.affine_inverse() * target_marker.global_position", body
        )
        self.assertIn(
            "_solve_two_bone_contact(root_index, middle_index, rider_marker, target)", body
        )

    def test_solver_orders_pelvis_thigh_sole_and_grip_corrections(self) -> None:
        solver = re.search(
            r"func _solve_mounted_contact_pose\(\).*?(?=\nfunc _run_mounted_contact_solver_pass)",
            self.source,
            re.DOTALL,
        )
        solver_pass = re.search(
            r"func _run_mounted_contact_solver_pass\(\).*?(?=\nfunc _correct_mounted_pelvis_contact)",
            self.source,
            re.DOTALL,
        )
        pelvis = re.search(
            r"func _correct_mounted_pelvis_contact\(\).*?(?=\nfunc _correct_mounted_thigh_clearance)",
            self.source,
            re.DOTALL,
        )
        thighs = re.search(
            r"func _correct_mounted_thigh_clearance\(\).*?(?=\nfunc _solve_two_bone_contact)",
            self.source,
            re.DOTALL,
        )
        self.assertIsNotNone(solver)
        self.assertIsNotNone(solver_pass)
        self.assertIsNotNone(pelvis)
        self.assertIsNotNone(thighs)
        self.assertNotIn("_run_mounted_contact_solver_pass()", solver.group(0))
        self.assertIn("var authored := mounted_attachment_errors()", solver.group(0))
        self.assertLess(
            solver.group(0).index("_mounted_contact_errors_within_limits(authored)"),
            solver.group(0).index("_correct_mounted_pelvis_contact()"),
        )
        self.assertIn("rider_pelvis_seat_marker", pelvis.group(0))
        self.assertIn("saddle_seat_contact_marker", pelvis.group(0))
        self.assertIn("world_delta.length() <= MOUNTED_PELVIS_SEAT_TOLERANCE_M", pelvis.group(0))
        self.assertIn(
            "_visual.position += global_transform.basis.inverse() * world_delta",
            pelvis.group(0),
        )
        self.assertIn("_visual.force_update_transform()", pelvis.group(0))
        self.assertIn("_refresh_rider_contact_marker_transforms()", pelvis.group(0))
        self.assertNotIn("set_bone_global_pose_override", pelvis.group(0))
        for token in (
            "rider_inner_thigh_left_marker", "rider_inner_thigh_right_marker",
            "saddle_thigh_left_marker", "saddle_thigh_right_marker",
            "get_contact_marker_outward_axis", ".global_position",
        ):
            self.assertIn(token, thighs.group(0))
        self.assertIn("clearance >= MOUNTED_MIN_THIGH_CLEARANCE_M", thighs.group(0))
        self.assertIn("clearance <= MOUNTED_MAX_THIGH_CLEARANCE_M", thighs.group(0))

    def test_solver_rotates_chain_bones_without_moving_or_hiding_rider(self) -> None:
        solver = re.search(
            r"func _solve_two_bone_contact\([^)]*\).*?(?=\nfunc _rotate_chain_joint_toward)",
            self.source,
            re.DOTALL,
        )
        rotate = re.search(
            r"func _rotate_chain_joint_toward\([^)]*\).*?(?=\nstatic func shortest_arc_rotation)",
            self.source,
            re.DOTALL,
        )
        self.assertIsNotNone(solver)
        self.assertIsNotNone(rotate)
        body = solver.group(0)
        self.assertIn("rider_marker.global_position", body)
        self.assertIn("_rotate_chain_joint_toward(middle_index, rider_marker, target)", body)
        self.assertIn("_rotate_chain_joint_toward(root_index, rider_marker, target)", body)
        self.assertIn("_skeleton.set_bone_global_pose_override(joint_index, joint_pose, 1.0, true)", rotate.group(0))
        for source in (body, rotate.group(0)):
            self.assertNotIn("global_position =", source)
            self.assertNotIn("visible = false", source)

    def test_contact_layer_runs_after_animation_sampling(self) -> None:
        process = re.search(r"func _process\(.*?(?=\nfunc )", self.source, re.DOTALL)
        mounted_update = re.search(
            r"func _update_mounted_animation\(.*?(?=\nstatic func mounted_animation_for_gait)",
            self.source,
            re.DOTALL,
        )
        self.assertIsNotNone(process)
        self.assertIsNotNone(mounted_update)
        self.assertIn("_solve_mounted_contact_pose()", process.group(0))
        self.assertIn("_animator.seek", mounted_update.group(0))
        self.assertNotIn("_solve_mounted_contact_pose()", mounted_update.group(0))
        self.assertLess(
            process.group(0).index("_update_mounted_animation(false)"),
            process.group(0).index("_solve_mounted_contact_pose()"),
        )


if __name__ == "__main__":
    unittest.main()
