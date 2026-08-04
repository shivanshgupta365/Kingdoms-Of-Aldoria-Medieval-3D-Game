#!/usr/bin/env python3
"""Static regression contract for the fail-closed mounted-contact runtime."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PLAYER = ROOT / "scripts/actors/player_controller.gd"
HORSE = ROOT / "scripts/actors/horse_controller.gd"
DEFINITION = ROOT / "scripts/core/mount_definition.gd"
VISUAL_CAPTURE = ROOT / "tests/visual_capture.gd"
MOUNTED_CAPTURE = ROOT / "tests/mounted_rider_capture.gd"
WORLD_SMOKE = ROOT / "tests/world_smoke.gd"
MOUNT_DEFINITIONS = (
    ROOT / "data/mounts/alder_courser.tres",
    ROOT / "data/mounts/grey_destrier.tres",
)


def function(source: str, name: str) -> str:
    match = re.search(rf"func {re.escape(name)}\([^\n]*\).*?(?=\nfunc |\nstatic func |\Z)", source, re.DOTALL)
    if match is None:
        raise AssertionError(f"missing function {name}")
    return match.group(0)


class MountedRuntimeContractSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.player = PLAYER.read_text(encoding="utf-8")
        cls.horse = HORSE.read_text(encoding="utf-8")
        cls.definition = DEFINITION.read_text(encoding="utf-8")
        cls.capture_harnesses = {
            path.name: path.read_text(encoding="utf-8")
            for path in (VISUAL_CAPTURE, MOUNTED_CAPTURE, WORLD_SMOKE)
        }
        cls.mount_definitions = {
            path.name: path.read_text(encoding="utf-8")
            for path in MOUNT_DEFINITIONS
        }

    def test_exact_runtime_limits_replace_loose_thresholds(self) -> None:
        for token in (
            "MOUNTED_REIN_GRIP_TOLERANCE_M := 0.12",
            "MOUNTED_STIRRUP_SOLE_TOLERANCE_M := 0.10",
            "MOUNTED_PELVIS_SEAT_TOLERANCE_M := 0.05",
            "MOUNTED_MIN_THIGH_CLEARANCE_M := 0.025",
            "MOUNTED_MAX_THIGH_CLEARANCE_M := 0.16",
            "MOUNTED_PELVIS_MAX_STEP_M := 0.45",
        ):
            self.assertIn(token, self.player)
        self.assertNotIn("MOUNTED_REIN_HAND_TOLERANCE_M := 0.70", self.player)
        self.assertNotIn("MOUNTED_STIRRUP_FOOT_TOLERANCE_M := 0.58", self.player)

    def test_named_anatomy_and_saddle_markers_are_the_only_contact_contract(self) -> None:
        for token in (
            "RiderGrip_L", "RiderGrip_R", "RiderSole_L", "RiderSole_R",
            "RiderPelvisSeat", "RiderInnerThigh_L", "RiderInnerThigh_R",
            "SaddleSeatContact", "SaddleThighSurface_L", "SaddleThighSurface_R",
            "HorseMetadata",
        ):
            self.assertIn(token, self.definition)
        measured = function(self.player, "mounted_attachment_errors")
        self.assertIn("rider_marker.global_position.distance_to(horse_marker.global_position)", measured)
        self.assertIn(".dot(outward)", measured)
        self.assertNotIn("get_bone_global_pose", measured)

    def test_horse_requires_exact_metadata_before_mounting(self) -> None:
        required = function(self.horse, "_required_marker_names")
        for token in (
            "saddle_seat_contact_marker", "saddle_thigh_left_marker",
            "saddle_thigh_right_marker", "metadata_marker",
        ):
            self.assertIn(token, required)
        metadata = function(self.horse, "_resolve_contact_contract_metadata")
        for token in (
            '_horse_metadata.get_meta("extras", null)',
            "imported_extras is Dictionary",
            "authored_extras.get(\"aldoria_mount_id\", \"\")",
            "aldoria_max_rein_grip_error_m",
            "aldoria_max_stirrup_sole_error_m",
            "aldoria_max_pelvis_seat_error_m",
            "aldoria_min_thigh_saddle_clearance_m",
            "aldoria_max_thigh_saddle_clearance_m",
            "aldoria_requires_pelvis_saddle_thigh_audit",
        ):
            self.assertIn(token, metadata)
        self.assertNotIn('_horse_metadata.get_meta("aldoria_mount_id"', metadata)
        self.assertIn("authored_extras.has(metadata_name)", metadata)
        self.assertIn("absf(value - exact_value) > 0.000001", metadata)

    def test_solver_is_ordered_bounded_and_remeasured_once(self) -> None:
        solve = function(self.player, "_solve_mounted_contact_pose")
        self.assertNotIn("_run_mounted_contact_solver_pass()", solve)
        self.assertIn("var authored := mounted_attachment_errors()", solve)
        self.assertLess(
            solve.index("_mounted_contact_errors_within_limits(authored)"),
            solve.index("_correct_mounted_pelvis_contact()"),
        )
        self.assertIn("return _mounted_contact_errors_within_limits(mounted_attachment_errors())", solve)

    def test_forced_mounted_pose_skips_standing_idle_crossfade(self) -> None:
        update = function(self.player, "_update_mounted_animation")
        self.assertIn("_skeleton.clear_bones_global_pose_override()", update)
        self.assertIn("_animator.play(target, 0.0 if force else 0.12)", update)
        self.assertIn("_mounted_pose_sample_grace_frames = 2", update)
        self.assertNotIn("_solve_mounted_contact_pose()", update)
        self.assertLess(
            update.index("_skeleton.clear_bones_global_pose_override()"),
            update.index("_animator.play(target, 0.0 if force else 0.12)"),
        )

    def test_forced_pose_grace_prevents_standing_pose_ik_seed(self) -> None:
        process = function(self.player, "_process")
        self.assertIn("if _mounted_pose_sample_grace_frames > 0:", process)
        self.assertIn("_mounted_pose_sample_grace_frames -= 1", process)
        self.assertLess(
            process.index("if _mounted_pose_sample_grace_frames > 0:"),
            process.index("_solve_mounted_contact_pose()"),
        )
        self.assertLess(process.index("_align_to_mounted_horse()"), process.index("_solve_mounted_contact_pose()"))
        self.assertLess(process.index("_update_mounted_animation(false)"), process.index("_solve_mounted_contact_pose()"))
        self.assertNotIn("_abort_mounted_contact_failure()", process)

    def test_mount_failure_and_dismount_restore_never_hide_the_actors(self) -> None:
        mount = function(self.player, "mount")
        self.assertLess(mount.index("_mounted_contact_contract_failure"), mount.index("mounted_horse = resolved_horse"))
        self.assertIn("ensure_mount_visual_visible()", mount)
        self.assertIn("_ensure_mounted_rider_visible()", mount)
        self.assertIn("_update_mounted_animation(true)", mount)
        self.assertNotIn("mounted_attachment_errors()", mount)
        self.assertNotIn("visible = false", mount)
        dismount = function(self.player, "dismount")
        for token in (
            "_set_mount_camera_exclusion(null)",
            "_ensure_mounted_rider_visible()",
            "ensure_mount_visual_visible()",
            '_animator.play(&"Idle"',
            '_body_collision.set_deferred("disabled", false)',
            "_set_combat_gear_visible",
            "horse.set_rider(null)",
        ):
            self.assertIn(token, dismount)
        self.assertIn("_pre_mount_grounded_transform.origin", dismount)
        self.assertIn("_visual.position = _pre_mount_visual_position", dismount)
        self.assertIn("_mounted_pose_sample_grace_frames = 0", dismount)
        rejected = function(self.player, "_restore_rejected_mount")
        self.assertIn("_visual.position = _pre_mount_visual_position", rejected)
        self.assertIn("_mounted_pose_sample_grace_frames = 0", rejected)

    def test_saddle_visual_offset_is_saved_bounded_and_reversible(self) -> None:
        mount = function(self.player, "mount")
        pelvis = function(self.player, "_correct_mounted_pelvis_contact")
        self.assertIn("_pre_mount_visual_position = _visual.position", mount)
        self.assertIn("world_delta.length() > MOUNTED_PELVIS_MAX_STEP_M", pelvis)
        self.assertIn(
            "_visual.position += global_transform.basis.inverse() * world_delta",
            pelvis,
        )
        self.assertIn("_visual.force_update_transform()", pelvis)
        self.assertIn("_refresh_rider_contact_marker_transforms()", pelvis)
        self.assertNotIn("set_bone_global_pose_override", pelvis)

    def test_mounted_runtime_requires_a_renderable_rider_not_a_child_flag(self) -> None:
        ensure = function(self.player, "_ensure_mounted_rider_visible")
        for token in (
            "visible = true",
            "_visual.visible = true",
            'find_children("*", "MeshInstance3D"',
            "_is_combat_gear_name",
            "mesh.visible = true",
        ):
            self.assertIn(token, ensure)

        ready = function(self.player, "mounted_rider_visual_ready")
        for token in (
            "not visible",
            "not _visual.visible",
            "_visual.is_visible_in_tree()",
            "mesh.mesh == null",
            "mesh.is_visible_in_tree()",
        ):
            self.assertIn(token, ready)

        mount = function(self.player, "mount")
        self.assertLess(
            mount.index("_ensure_mounted_rider_visible()"),
            mount.index("mounted_horse = resolved_horse"),
        )
        self.assertIn("if not mounted_rider_visual_ready()", mount)

        physics = function(self.player, "_physics_process")
        self.assertLess(
            physics.index("_ensure_mounted_rider_visible()"),
            physics.index("_align_to_mounted_horse()"),
        )
        self.assertIn("_abort_mounted_visibility_failure()", physics)

        dedicated = self.capture_harnesses[MOUNTED_CAPTURE.name]
        for token in (
            "var mounted_ok := player.mount(horse)",
            "player.mounted_rider_visual_ready()",
            "rider_visual.is_visible_in_tree()",
            "_has_visible_mesh(rider_visual)",
        ):
            self.assertIn(token, dedicated)
        self.assertNotIn("player.global_position = horse.get_rider_position()", dedicated)
        self.assertNotIn("player.rotation.y = horse.get_body_rotation_y()", dedicated)

        for name, source in self.capture_harnesses.items():
            with self.subTest(harness=name):
                self.assertIn("player.mounted_rider_visual_ready()", source)

    def test_horse_marker_handedness_mapping_remains_exact_for_both_mounts(self) -> None:
        # The imported horse coordinates are mirrored relative to the rider rig;
        # both authored definitions intentionally use the same swapped mapping.
        expected = (
            'rein_hand_left_marker = &"ReinHand_R"',
            'rein_hand_right_marker = &"ReinHand_L"',
            'stirrup_foot_left_marker = &"StirrupFoot_R"',
            'stirrup_foot_right_marker = &"StirrupFoot_L"',
            'saddle_thigh_left_marker = &"SaddleThighSurface_R"',
            'saddle_thigh_right_marker = &"SaddleThighSurface_L"',
        )
        for name, source in self.mount_definitions.items():
            with self.subTest(mount=name):
                for token in expected:
                    self.assertIn(token, source)

    def test_all_capture_harnesses_enforce_the_seven_point_contact_contract(self) -> None:
        required = (
            'errors.size() == 7',
            '"pelvis_seat"',
            '"thigh_left_clearance"',
            '"thigh_right_clearance"',
            "MOUNTED_REIN_GRIP_TOLERANCE_M",
            "MOUNTED_STIRRUP_SOLE_TOLERANCE_M",
            "MOUNTED_PELVIS_SEAT_TOLERANCE_M",
            "MOUNTED_MIN_THIGH_CLEARANCE_M",
            "MOUNTED_MAX_THIGH_CLEARANCE_M",
        )
        forbidden = (
            "MOUNTED_REIN_HAND_TOLERANCE_M",
            "MOUNTED_STIRRUP_FOOT_TOLERANCE_M",
            'errors.size() == 4',
            'contact_errors.size() == 4',
        )
        for name, source in self.capture_harnesses.items():
            with self.subTest(harness=name):
                for token in required:
                    self.assertIn(token, source)
                for token in forbidden:
                    self.assertNotIn(token, source)


if __name__ == "__main__":
    unittest.main()
