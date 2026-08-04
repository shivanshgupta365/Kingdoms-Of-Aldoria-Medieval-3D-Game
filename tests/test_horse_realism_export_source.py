#!/usr/bin/env python3
"""Static fail-closed contract for realistic horse export source."""

from __future__ import annotations

import ast
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
EXPORTER = ROOT / "tools/export_horse.py"


def py_function(source: str, name: str) -> str:
    tree = ast.parse(source)
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == name:
            return ast.get_source_segment(source, node) or ""
    raise AssertionError(f"missing Python function {name}")


class HorseRealismExportSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source = EXPORTER.read_text(encoding="utf-8")
        ast.parse(cls.source, filename=str(EXPORTER))

    def test_provenance_is_checksum_bound_and_fail_closed(self) -> None:
        validation = py_function(self.source, "validate_source_provenance")
        for token in (
            "SOURCE_RECORD_ID",
            "SOURCE_MANIFEST_FILE",
            "ALLOWED_SOURCE_LICENSES",
            "file_sha256(SOURCE)",
            'record.get("runtime_status") != "source-only"',
        ):
            self.assertIn(token, validation)
        main = py_function(self.source, "main")
        self.assertLess(main.index("validate_source_provenance()"), main.index("for spec in HORSES"))

    def test_crude_body_cannot_be_promoted_by_subdivision_or_materials(self) -> None:
        validation = py_function(self.source, "validate_source_body_topology")
        repair = py_function(self.source, "repair_visuals")
        for token in (
            "REQUIRED_BODY_SOURCE_REVISION",
            "MIN_REVIEWED_BODY_VERTICES",
            "MIN_REVIEWED_BODY_POLYGONS",
            "MIN_REVIEWED_QUAD_FRACTION",
            "REQUIRED_CLOSEUP_ANATOMY_REVISION",
            "body.data.uv_layers",
            "unreviewed crude base",
            "close-camera facial, limb and hoof landmark revision",
        ):
            self.assertIn(token, validation)
        self.assertLess(
            repair.index("validate_source_body_topology(body)"),
            repair.index("shape_body(body, spec)"),
        )

    def test_native_body_and_groom_path_is_fail_closed(self) -> None:
        repair = py_function(self.source, "repair_visuals")
        ordered = (
            "review_equine_body_anatomy(body)",
            "validate_source_body_topology(body)",
            "shape_body(body, spec)",
            "validate_bind_pose_anatomy(body, rig, spec)",
            "back_height = measured_back_height(body)",
            "prepare_native_eye(",
            "dense_tapered_groom(body, spec, solid_hair, hair)",
            "authored_tack(spec, leather, cloth, iron, back_height)",
        )
        for first, second in zip(ordered, ordered[1:]):
            self.assertLess(repair.index(first), repair.index(second))
        for forbidden in (
            "build_anatomical_shell",
            "rebuild_equine_armature",
            "tubular_groom",
            "curved_alpha_groom(spec, hair)",
            "bpy.data.objects.remove(body",
            "bpy.data.objects.remove(source_body",
        ):
            self.assertNotIn(forbidden, repair)
        self.assertNotIn("prepare_native_groom(", repair)
        self.assertNotIn("source_mane", repair)
        self.assertNotIn("source_tail", repair)
        self.assertIn('body["aldoria_native_source_groom_retained"] = False', repair)
        self.assertIn('body["aldoria_native_blade_groom_suppressed"] = True', repair)
        self.assertIn('type="TRIANGULATE"', repair)
        self.assertIn("body.data.calc_tangents", repair)

        native_groom = py_function(self.source, "prepare_native_groom")
        for token in (
            'bpy.ops.object.convert(target="MESH")',
            'obj["aldoria_native_source_groom"] = True',
            "_apply_anatomy_revision(point)",
            "_apply_variant_proportions(point, spec)",
            "assign_rigid_weight(obj, bone_name)",
            "polygon.use_smooth = True",
        ):
            self.assertIn(token, native_groom)

        native_eye = py_function(self.source, "prepare_native_eye")
        self.assertIn('obj["aldoria_native_source_eye"] = True', native_eye)
        self.assertIn('assign_rigid_weight(obj, "Bone.002")', native_eye)

        review = py_function(self.source, "review_equine_body_anatomy")
        shape = py_function(self.source, "shape_body")
        closeup = py_function(self.source, "_apply_closeup_landmark_revision")
        self.assertNotIn("vertex_groups.remove", review)
        self.assertNotIn("vertex_groups.remove", shape)
        self.assertIn("_apply_closeup_landmark_revision(vertex.co, dominant_group)", review)
        for token in (
            "face", "muzzle", "cheek", "brow", "throat", "crest",
            "gaskin", "elbow", "cannon", "fetlock", "hoof",
            "Define toe/heel", "warped pancake", "bearing_band",
        ):
            self.assertIn(token, closeup)
        for token in (
            'type="CORRECTIVE_SMOOTH"',
            'corrective.smooth_type = "LENGTH_WEIGHTED"',
            "corrective.iterations = 3",
        ):
            self.assertIn(token, shape)

    def test_layered_three_dimensional_fibre_groom_replaces_ribbons(self) -> None:
        material = py_function(self.source, "hair_groom_material")
        texture = py_function(self.source, "build_hair_alpha_texture")
        groom = py_function(self.source, "dense_tapered_groom")
        for token in (
            'texture.outputs["Alpha"]',
            'principled.inputs["Alpha"]',
            'material["aldoria_opaque_card_rejected"] = True',
        ):
            self.assertIn(token, material)
        self.assertIn("alpha = 0.0", texture)
        self.assertIn("image.pack()", texture)
        self.assertIn("tapered_curve_strand", groom)
        self.assertIn("_dorsal_surface_height(body", groom)
        self.assertIn('assign_rigid_weight(strand, "Bone")', groom)
        self.assertIn('strand["aldoria_runtime_visible_root_weight"] = "Bone"', groom)
        self.assertIn('mane_count = 54 if spec.mane_style == "pulled" else 68', groom)
        self.assertIn('tail_count = 58 if spec.mane_style == "pulled" else 72', groom)
        self.assertIn("validate_dense_groom_bounds(result, spec)", groom)
        self.assertIn("fall = (1.18", groom)
        self.assertIn("root_radius = 0.082", groom)
        self.assertIn("crest + 0.045", groom)
        self.assertIn("croup_surface + 0.025", groom)
        self.assertIn("length = (4.72", groom)
        self.assertIn("1.46 + direction.y * 0.16", groom)
        self.assertIn("aldoria_surface_offset_root", groom)
        self.assertIn("core_material", groom)
        self.assertIn("fibre_material", groom)
        self.assertNotIn("curved_strand_ribbon", groom)
        repair = py_function(self.source, "repair_visuals")
        self.assertIn("dense_tapered_groom(body, spec, solid_hair, hair)", repair)
        self.assertNotIn("prepare_native_groom(", repair)
        self.assertNotIn("source_mane", repair)
        self.assertNotIn("source_tail", repair)
        self.assertNotIn("curved_alpha_groom(spec, hair)", repair)
        self.assertIn('body["aldoria_layered_three_dimensional_groom"] = True', repair)
        self.assertIn('body["aldoria_native_blade_groom_suppressed"] = True', repair)
        for forbidden in ("ManeCard", "TailCard", "Mane_Card_Thickness", "Tail_Card_Thickness"):
            self.assertNotIn(forbidden, self.source)

    def test_bind_pose_limb_order_non_crossing_and_hoof_capsules_are_gated(self) -> None:
        reset = py_function(self.source, "reset_rig_to_bind_pose")
        revision = py_function(self.source, "_apply_anatomy_revision")
        closeup = py_function(self.source, "_apply_closeup_landmark_revision")
        symmetry = py_function(self.source, "symmetrize_weighted_limb_joint_heights")
        anatomy = py_function(self.source, "validate_bind_pose_anatomy")
        idle = py_function(self.source, "validate_horse_idle_bind_pose")
        export = py_function(self.source, "export_variant")
        for token in (
            "rig.animation_data.action = None",
            "pose_bone.matrix_basis = identity",
            "pose_bone.scale = Vector((1.0, 1.0, 1.0))",
        ):
            self.assertIn(token, reset)
        side_mapping = py_function(self.source, "_source_limb_side_sign")
        longitudinal_mapping = py_function(self.source, "_source_limb_is_fore")
        self.assertIn("_source_limb_side_sign(dominant_group) * 0.16 * upper_leg", revision)
        self.assertIn("_source_limb_is_fore(dominant_group)", revision)
        self.assertIn("_source_limb_is_fore(dominant_group)", closeup)
        self.assertIn('(".003", ".004", ".005")', longitudinal_mapping)
        self.assertIn('group_name.startswith("Bone_R")', side_mapping)
        self.assertIn('group_name.startswith("Bone_L")', side_mapping)
        self.assertIn("point.y += (-0.10 if fore else 0.08) * upper_leg", revision)
        self.assertNotIn("point.y += (-0.24 if left else 0.20)", revision)
        self.assertNotIn("point.y += (0.24 if left else -0.20)", revision)
        self.assertIn("1.0 + 0.08 * hoof", revision)
        self.assertIn("1.0 + 0.04 * hoof", closeup)
        self.assertIn("1.0 - 0.24 * bearing_band", closeup)
        self.assertIn("final_max > 0.08", symmetry)
        self.assertIn("membership.weight * group_corrections.get", symmetry)
        for token in (
            '"fore_l": ("Bone_L", "Bone_L.001", "Bone_L.002")',
            '"fore_r": ("Bone_R", "Bone_R.001", "Bone_R.002")',
            '"hind_l": ("Bone_R.003", "Bone_R.004", "Bone_R.005")',
            '"hind_r": ("Bone_L.003", "Bone_L.004", "Bone_L.005")',
            "joint order",
            "crosses the sagittal plane",
            "longitudinally twisted",
            "fore/hind bind chains overlap",
            "hoof capsule is warped",
            "aldoria_bind_pose_non_crossing",
        ):
            self.assertIn(token, anatomy)
        self.assertIn('idle.get("aldoria_bind_pose_frame", -1)', idle)
        self.assertIn("HorseIdle frame 1 twists limb", idle)
        self.assertLess(export.index("reset_rig_to_bind_pose(rig)"), export.index("repair_visuals(rig, spec)"))
        self.assertLess(export.index("create_actions(rig, spec)"), export.index("validate_horse_idle_bind_pose(rig, spec)"))

    def test_rejected_tack_geometry_is_removed_while_contact_bounds_remain(self) -> None:
        points = py_function(self.source, "curved_bit_to_hand_points")
        reins = py_function(self.source, "build_curved_reins")
        tack = py_function(self.source, "authored_tack")
        marker_bounds = py_function(self.source, "validate_marker_only_tack_bounds")
        final_tack = py_function(self.source, "build_final_contact_tack")
        sheet = py_function(self.source, "curved_sheet")
        export = py_function(self.source, "export_variant")
        self.assertIn("_cubic_bezier", points)
        self.assertIn("math.sin(math.pi * t)", points)
        self.assertIn("points[0] = bit.copy()", points)
        self.assertIn("points[-1] = hand.copy()", points)
        self.assertIn("validate_rein_curve_points(path, bit, hand, spec, side_name)", reins)
        self.assertIn('assign_rigid_weight(rein, "Bone")', reins)
        self.assertIn('rein["aldoria_bit_to_hand_curve"] = True', reins)
        self.assertIn('rein["aldoria_bind_stable_weight"] = "Bone"', reins)
        for rejected_piece in (
            "Quilted_Saddle_Pad", "Saddle_Knee_Flap_L",
            "Saddle_Knee_Flap_R", "Anatomical_Girth",
        ):
            self.assertNotIn(rejected_piece, tack)
        for rejected in ("Raised_Pommel", "Raised_Cantle", "saddle_roll_mesh("):
            self.assertNotIn(rejected, tack)
        self.assertIn("validate_authored_saddle_bounds(result, spec, back_height)", tack)
        self.assertIn("columns, rows = 14, 18", sheet)
        self.assertIn("0.28 + 0.72", sheet)
        self.assertIn("seat_dish = -crown * 0.18", sheet)
        self.assertIn("pommel_rise = crown * 0.34", sheet)
        self.assertIn("cantle_rise = crown * 0.62", sheet)
        self.assertIn("skirt_samples = 10", sheet)
        self.assertIn('obj["aldoria_integrated_saddle_skirts"] = True', sheet)
        self.assertIn('name="Saddle_Soft_Perimeter"', sheet)
        self.assertIn("bevel.segments = 2", sheet)

        for token in (
            "spec.bit_left",
            "spec.bit_right",
            "spec.rein_left",
            "spec.rein_right",
            "curved_bit_to_hand_points(bit, hand, side)",
            "validate_rein_curve_points(path, bit, hand, spec, side_name)",
            "(hand - bit).length > 2.05",
            "exceeds muzzle-hand bounds",
            "spec.foot_left",
            "spec.foot_right",
            "spec.saddle_thigh_left",
            "spec.saddle_thigh_right",
            "foot.x * side < 0.28",
            "abs(foot.y - surface.y) > 0.18",
            "0.50 <= (surface - foot).length <= 0.78",
        ):
            self.assertIn(token, marker_bounds)
        self.assertIn("validate_marker_only_tack_bounds(spec)", final_tack)
        for token in (
            'body["aldoria_complete_visible_tack"] = False',
            'body["aldoria_visible_head_tack_suppressed"] = True',
            'body["aldoria_marker_only_reins"] = True',
            'body["aldoria_marker_only_stirrups"] = True',
            '"bridle|reins|stirrup_leathers|forged_stirrups"',
        ):
            self.assertIn(token, final_tack)
        for rejected in (
            "build_curved_reins(",
            "strap_mesh(",
            "stirrup_mesh(",
            "Stirrup_Leather_",
            "Forged_Stirrup_",
            "bpy.ops.object.join",
        ):
            self.assertNotIn(rejected, final_tack)
        self.assertIn("build_final_contact_tack(body, spec)", export)
        seating = py_function(self.source, "seat_tack_on_final_back")
        self.assertIn("back_top - 0.04 - seat_underside", seating)
        self.assertNotIn("Saddle_Textile", seating)
        self.assertIn('"compact_leather_seat_only"', seating)

        saddle_bounds = py_function(self.source, "validate_authored_saddle_bounds")
        for token in (
            "seat_width < 1.76",
            "seat_length < 2.02",
            "seat_width > 2.18",
            "seat_length > 2.48",
            "exceeds restrained medieval seat bounds",
            "saddle sits implausibly high above the back",
            "saddle must be one compact contoured leather seat",
            "aldoria_pad_and_frame_geometry_rejected",
            "aldoria_saddle_coverage_validated",
        ):
            self.assertIn(token, saddle_bounds)
        self.assertIn("width = 0.96 if heavy else 0.90", tack)
        self.assertIn("length = 1.14 if heavy else 1.04", tack)

        rein_bounds = py_function(self.source, "validate_rein_curve_points")
        for token in (
            "rigid oversized segment",
            "reverses away from the rider hand",
            "escapes lateral tack bounds",
            "escapes longitudinal tack bounds",
            "rises above/behind the head",
        ):
            self.assertIn(token, rein_bounds)

    def test_pbr_fibre_detail_and_m2_geometry_ceiling_are_explicit(self) -> None:
        coat = py_function(self.source, "coat_material")
        validation = py_function(self.source, "validate_export_meshes")
        for token in (
            'principled.inputs["Coat Weight"]',
            'principled.inputs["Coat Roughness"]',
            'principled.inputs["Anisotropic IOR Level"]',
            'material["aldoria_short_fibre_pbr"] = True',
        ):
            self.assertIn(token, coat)
        for token in (
            "MAX_LOD_TRIANGLES[level]",
            "exceeds the M2 triangle budget",
            'obj["aldoria_triangle_count"]',
            'obj["aldoria_m2_triangle_budget"]',
        ):
            self.assertIn(token, validation)
        self.assertIn("MAX_LOD_TRIANGLES = (125_000, 68_000, 32_000)", self.source)

    def test_contact_limits_and_audit_requirements_are_embedded(self) -> None:
        validation = py_function(self.source, "validate_mount_contact_contract")
        markers = py_function(self.source, "create_markers")
        for token in (
            "MAX_REIN_GRIP_ERROR_M > 0.12",
            "MAX_STIRRUP_SOLE_ERROR_M > 0.10",
            "MAX_PELVIS_SEAT_ERROR_M > 0.05",
            "MIN_THIGH_SADDLE_CLEARANCE_M",
            "MAX_THIGH_SADDLE_CLEARANCE_M",
            "bit-to-hand rein length is implausible",
            "stirrup soles do not visibly straddle",
        ):
            self.assertIn(token, validation)
        for key in (
            "aldoria_max_rein_grip_error_m",
            "aldoria_max_stirrup_sole_error_m",
            "aldoria_max_pelvis_seat_error_m",
            "aldoria_min_thigh_saddle_clearance_m",
            "aldoria_max_thigh_saddle_clearance_m",
            "aldoria_requires_pelvis_saddle_thigh_audit",
        ):
            self.assertIn(key, markers)


if __name__ == "__main__":
    unittest.main()
