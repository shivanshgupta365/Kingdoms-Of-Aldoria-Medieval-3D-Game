#!/usr/bin/env python3
"""Focused source contract for realistic horse anatomy and mounted contacts."""

from __future__ import annotations

import ast
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
EXPORTER = ROOT / "tools/export_horse.py"


def function(source: str, name: str) -> str:
    tree = ast.parse(source)
    for node in tree.body:
        if isinstance(node, ast.FunctionDef) and node.name == name:
            return ast.get_source_segment(source, node) or ""
    raise AssertionError(f"missing function {name}")


class HorseContactExportSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source = EXPORTER.read_text(encoding="utf-8")
        ast.parse(cls.source, filename=str(EXPORTER))

    def test_anatomy_revision_is_material_and_precedes_the_gate(self) -> None:
        review = function(self.source, "review_equine_body_anatomy")
        for token in (
            "muzzle", "jaw", "poll", "neck", "withers", "shoulder",
            "belly", "croup", "cannon", "hoof",
            "MIN_ANATOMY_CHANGED_VERTEX_FRACTION",
            "MIN_ANATOMY_MAX_DISPLACEMENT_SOURCE_UNITS",
            'type="SUBSURF"',
            'body["aldoria_body_source_revision"] = REQUIRED_BODY_SOURCE_REVISION',
        ):
            self.assertIn(token, review)
        repair = function(self.source, "repair_visuals")
        self.assertLess(repair.index("review_equine_body_anatomy(body)"), repair.index("validate_source_body_topology(body)"))
        self.assertLess(repair.index("validate_source_body_topology(body)"), repair.index("shape_body(body, spec)"))

    def test_exact_saddle_markers_and_outward_axes_are_authored(self) -> None:
        markers = function(self.source, "create_markers")
        for token in (
            'create_marker(rig, "SaddleSeatContact", spec.saddle_seat_contact)',
            'create_marker(rig, "SaddleThighSurface_L", spec.saddle_thigh_left, -1.0)',
            'create_marker(rig, "SaddleThighSurface_R", spec.saddle_thigh_right, 1.0)',
            'metadata["aldoria_mount_id"] = spec.mount_id',
            'metadata["aldoria_mounted_contact_contract"] = "mounted_contact_v1"',
        ):
            self.assertIn(token, markers)
        validator = function(self.source, "validate_created_contact_markers")
        self.assertIn("local +X does not point physically outward", validator)
        for key in (
            "aldoria_max_rein_grip_error_m",
            "aldoria_max_stirrup_sole_error_m",
            "aldoria_max_pelvis_seat_error_m",
            "aldoria_min_thigh_saddle_clearance_m",
            "aldoria_max_thigh_saddle_clearance_m",
        ):
            self.assertIn(key, validator)

    def test_both_horses_have_distinct_physical_contact_coordinates(self) -> None:
        self.assertIn("saddle_seat_contact=(0.0, 0.19, 1.406)", self.source)
        self.assertIn("saddle_seat_contact=(0.0, 0.30, 1.466)", self.source)
        self.assertIn("saddle_thigh_left=(-0.033, 0.27, 1.393)", self.source)
        self.assertIn("saddle_thigh_left=(-0.045, 0.38, 1.453)", self.source)

    def test_ride_clip_minimax_rein_and_stirrup_markers_keep_runtime_handedness(self) -> None:
        # These source-space tuples are the minimax samples across the current
        # RideIdle/RideWalk/RideTrot/RideGallop rider markers. They are not visual
        # tack guesses and must move whenever those production clips move.
        for token in (
            "rein_left=(-0.27373, 0.34344, 1.48715)",
            "rein_right=(0.27373, 0.34344, 1.48715)",
            "foot_left=(-0.36030, 0.40958, 0.75863)",
            "foot_right=(0.36030, 0.40958, 0.75863)",
            "rein_left=(-0.27373, 0.45344, 1.54715)",
            "rein_right=(0.27373, 0.45344, 1.54715)",
            "foot_left=(-0.36030, 0.51958, 0.81863)",
            "foot_right=(0.36030, 0.51958, 0.81863)",
        ):
            self.assertIn(token, self.source)

        markers = function(self.source, "create_markers")
        for token in (
            'create_marker(rig, "ReinHand_L", spec.rein_left)',
            'create_marker(rig, "ReinHand_R", spec.rein_right)',
            'create_marker(rig, "StirrupFoot_L", spec.foot_left)',
            'create_marker(rig, "StirrupFoot_R", spec.foot_right)',
        ):
            self.assertIn(token, markers)

        # HorseVisual turns the imported horse 180 degrees relative to the player
        # rig, so Godot's logical left limb intentionally targets the exporter's
        # opposite-named horse marker. Both mount resources must agree.
        for resource_name in ("alder_courser.tres", "grey_destrier.tres"):
            resource = (ROOT / "data/mounts" / resource_name).read_text(encoding="utf-8")
            for token in (
                'rein_hand_left_marker = &"ReinHand_R"',
                'rein_hand_right_marker = &"ReinHand_L"',
                'stirrup_foot_left_marker = &"StirrupFoot_R"',
                'stirrup_foot_right_marker = &"StirrupFoot_L"',
            ):
                self.assertIn(token, resource)

    def test_godot_uid_sidecars_are_restored_from_embedded_images(self) -> None:
        sync = function(self.source, "write_godot_texture_sidecars")
        self.assertIn('f"{spec.mount_id}_{name}.png"', sync)
        self.assertIn("original_hair_strand_alpha", sync)
        self.assertIn("bufferView", sync)
        self.assertIn("write_bytes(png)", sync)
        export = function(self.source, "export_variant")
        self.assertGreater(export.index("write_godot_texture_sidecars(spec)"), export.index("bpy.ops.export_scene.gltf"))

    def test_modifiers_are_rest_space_ordered_and_final_lods_are_validated(self) -> None:
        apply_modifier = function(self.source, "_apply_modifier")
        self.assertIn("modifier_move_to_index", apply_modifier)
        validation = function(self.source, "validate_export_meshes")
        self.assertEqual(validation.count("obj.data.validate"), 2)
        self.assertIn("MAX_LOD_TRIANGLES[level]", validation)
        export = function(self.source, "export_variant")
        self.assertLess(export.index("build_final_contact_tack(body, spec)"), export.index("create_actions(rig, spec)"))
        self.assertLess(export.index("build_lods(spec)"), export.index("validate_export_meshes(lods, spec)"))

    def test_marker_only_reins_and_stirrups_bound_exact_contacts_without_geometry(self) -> None:
        bounds = function(self.source, "validate_marker_only_tack_bounds")
        final_tack = function(self.source, "build_final_contact_tack")
        for token in (
            "spec.bit_left",
            "spec.bit_right",
            "spec.rein_left",
            "spec.rein_right",
            "spec.foot_left",
            "spec.foot_right",
            "spec.saddle_thigh_left",
            "spec.saddle_thigh_right",
            "validate_rein_curve_points(path, bit, hand, spec, side_name)",
            "(hand - bit).length > 2.05",
            "foot.x * side < 0.28",
            "abs(foot.y - surface.y) > 0.18",
            "0.50 <= (surface - foot).length <= 0.78",
        ):
            self.assertIn(token, bounds)
        for token in (
            "validate_marker_only_tack_bounds(spec)",
            'body["aldoria_complete_visible_tack"] = False',
            'body["aldoria_visible_head_tack_suppressed"] = True',
            'body["aldoria_marker_only_reins"] = True',
            'body["aldoria_marker_only_stirrups"] = True',
            '"bridle|reins|stirrup_leathers|forged_stirrups"',
        ):
            self.assertIn(token, final_tack)
        for rejected in (
            "build_curved_reins(",
            "validate_final_stirrup_geometry(",
            "strap_mesh(",
            "stirrup_mesh(",
            "Stirrup_Leather_",
            "Forged_Stirrup_",
            "aldoria_visible_reins",
            "aldoria_exact_contact_stirrups",
        ):
            self.assertNotIn(rejected, final_tack)

        markers = function(self.source, "create_markers")
        for token in (
            'metadata["aldoria_curved_bit_to_hand_reins"] = False',
            'metadata["aldoria_complete_visible_tack"] = False',
            'metadata["aldoria_visible_head_tack_suppressed"] = True',
            'metadata["aldoria_marker_only_reins"] = True',
            'metadata["aldoria_marker_only_stirrups"] = True',
        ):
            self.assertIn(token, markers)


if __name__ == "__main__":
    unittest.main()
