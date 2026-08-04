#!/usr/bin/env python3
"""Static contract for the dedicated Aldoria horse source pipeline.

This suite intentionally does not import bpy or start Godot. The renderer-bound
export and runtime assertions remain in asset_audit.py/world_smoke.gd.
"""

from __future__ import annotations

import ast
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class HorseSourceContractTests(unittest.TestCase):
    def test_export_source_is_valid_and_declares_two_baked_identities(self) -> None:
        source = (ROOT / "tools/export_horse.py").read_text(encoding="utf-8")
        ast.parse(source)
        self.assertIn('mount_id="alder_courser"', source)
        self.assertIn('mount_id="grey_destrier"', source)
        self.assertIn("TEXTURE_SIZE = 2048", source)
        self.assertIn("def shape_body", source)
        self.assertIn("def dense_tapered_groom", source)
        self.assertIn("def prepare_native_groom", source)
        self.assertIn("def build_curved_reins", source)
        self.assertIn("def build_final_contact_tack", source)
        self.assertIn("def validate_marker_only_tack_bounds", source)
        self.assertIn("def validate_bind_pose_anatomy", source)
        self.assertIn("def symmetrize_weighted_limb_joint_heights", source)
        self.assertIn("def refine_weighted_hoof_capsules", source)
        self.assertIn("def validate_horse_idle_bind_pose", source)
        self.assertIn("def validate_authored_saddle_bounds", source)
        self.assertIn("def validate_rein_curve_points", source)
        self.assertIn("def authored_tack", source)
        self.assertIn('create_marker(rig, "RiderSeat"', source)
        self.assertIn('create_marker(rig, "ReinHand_L"', source)
        self.assertIn('create_marker(rig, "StirrupFoot_L"', source)
        self.assertIn('create_marker(rig, "CollisionBarrelFront"', source)
        self.assertIn('action("HorseGallop", 24', source)
        self.assertIn("validate_source_provenance()", source)
        self.assertIn("validate_source_body_topology(body)", source)
        self.assertIn("validate_mount_contact_contract(spec)", source)
        export = source[source.index("def export_variant"):source.index("def main")]
        self.assertIn("build_final_contact_tack(body, spec)", export)
        repair = source[source.index("def repair_visuals"):source.index("def create_actions")]
        self.assertIn("dense_tapered_groom(body, spec, solid_hair, hair)", repair)
        self.assertNotIn("prepare_native_groom(", repair)
        self.assertIn("source_groom_objects = [", repair)
        self.assertIn("bpy.data.objects.remove(source_groom, do_unlink=True)", repair)
        self.assertNotIn("source_mane", repair)
        self.assertNotIn("source_tail", repair)
        self.assertIn('body["aldoria_native_source_groom_retained"] = False', repair)
        self.assertIn('body["aldoria_native_blade_groom_suppressed"] = True', repair)
        self.assertLess(
            repair.index("refine_weighted_hoof_capsules(body, spec)"),
            repair.index("symmetrize_weighted_limb_joint_heights(body, spec)"),
        )
        self.assertLess(
            repair.index("symmetrize_weighted_limb_joint_heights(body, spec)"),
            repair.index("validate_bind_pose_anatomy(body, rig, spec)"),
        )
        self.assertNotIn("curved_alpha_groom(spec, hair)", repair)
        self.assertNotIn("def card_bundle", source)
        self.assertNotIn("ManeCard", source)
        self.assertNotIn("TailCard", source)
        self.assertNotIn('DESTINATION = ROOT / "assets/animals/horse.glb"', source)

        final_tack = source[
            source.index("def build_final_contact_tack"):
            source.index("def validate_mount_contact_contract")
        ]
        self.assertIn("validate_marker_only_tack_bounds(spec)", final_tack)
        self.assertIn('body["aldoria_visible_head_tack_suppressed"] = True', final_tack)
        self.assertIn('body["aldoria_marker_only_reins"] = True', final_tack)
        self.assertIn('body["aldoria_marker_only_stirrups"] = True', final_tack)
        for rejected in (
            "build_curved_reins(",
            "strap_mesh(",
            "stirrup_mesh(",
            "Stirrup_Leather_",
            "Forged_Stirrup_",
        ):
            self.assertNotIn(rejected, final_tack)

    def test_mount_resources_use_different_models_and_physics(self) -> None:
        alder = (ROOT / "data/mounts/alder_courser.tres").read_text(encoding="utf-8")
        grey = (ROOT / "data/mounts/grey_destrier.tres").read_text(encoding="utf-8")
        self.assertIn("res://assets/animals/alder_courser.glb", alder)
        self.assertIn("res://assets/animals/grey_destrier.glb", grey)
        self.assertIn("walk_stride_m = 1.75", alder)
        self.assertIn("walk_stride_m = 1.85", grey)
        self.assertIn("body_collision_size = Vector3(0.88", alder)
        self.assertIn("body_collision_size = Vector3(1.02", grey)
        self.assertNotEqual(alder, grey)

    def test_runtime_has_no_shared_tint_or_primitive_tack_path(self) -> None:
        controller = (ROOT / "scripts/actors/horse_controller.gd").read_text(encoding="utf-8")
        for forbidden in (
            '"res://assets/animals/horse.glb"',
            "_apply_coat_tint",
            "_grey_fibre_material",
            "_build_tack",
            "TorusMesh.new()",
            "CylinderMesh.new()",
            "SurfaceTool.new()",
        ):
            self.assertNotIn(forbidden, controller)
        for required in (
            "definition.visual_scene",
            "_resolve_authored_markers",
            "get_rider_transform",
            "animation_speed_scale_for_ground_speed",
            "gait_ground_speed_error",
        ):
            self.assertIn(required, controller)

    def test_manifest_and_audit_require_both_horses_and_six_pbr_maps(self) -> None:
        refresh = (ROOT / "tools/refresh_asset_manifest.py").read_text(encoding="utf-8")
        audit = (ROOT / "tools/asset_audit.py").read_text(encoding="utf-8")
        for mount_id in ("alder_courser", "grey_destrier"):
            self.assertIn(mount_id, refresh)
            self.assertIn(mount_id, audit)
        self.assertIn("HORSE_TEXTURE_FILES", audit)
        self.assertIn("horse body proportions are not materially distinct", audit)
        self.assertIn("obsolete shared horse asset remains", audit)


if __name__ == "__main__":
    unittest.main()
