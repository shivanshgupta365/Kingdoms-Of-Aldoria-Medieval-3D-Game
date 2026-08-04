#!/usr/bin/env python3
"""Focused static contract for the realistic MPFB character export lane.

This deliberately parses source without importing bpy or launching Blender.
Generated GLBs and close-camera visual approval remain separate release gates.
"""

from __future__ import annotations

import ast
import copy
import os
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
EXPORTER = ROOT / "tools/export_mpfb_characters.py"
CHECKED_EXPORTER = ROOT / "tools/export_mpfb_characters_checked.sh"


class CharacterRealismExportSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source = EXPORTER.read_text(encoding="utf-8")
        cls.tree = ast.parse(cls.source)
        cls.constants: dict[str, object] = {}
        cls.functions: dict[str, str] = {}
        for node in cls.tree.body:
            if (isinstance(node, ast.Assign) and len(node.targets) == 1 and
                    isinstance(node.targets[0], ast.Name) and
                    node.targets[0].id in {
                        "GARMENT_ARCHETYPES", "CHARACTER_SPECS", "VILLAGER_VARIANTS",
                        "RIDER_ANATOMY_MARKER_BONES", "PLAYER_ACTION_CONTRACT",
                        "HEAD_FINISH_PROFILES", "GARMENT_CONSTRUCTION_PROFILES",
                        "REPLACED_SOURCE_HAIR_VARIANTS",
                        "RIG_BONE_ALIASES",
                        "CHARACTER_LOD_RATIOS",
                        "CAPTURED_VILLAGER_HEAD_BOUNDS",
                        "CAPTURED_MAUD_FAILED_GROUP_FRAME",
                    }):
                cls.constants[node.targets[0].id] = ast.literal_eval(node.value)
            if isinstance(node, ast.FunctionDef):
                cls.functions[node.name] = ast.get_source_segment(cls.source, node) or ""

    def _runtime_validator(self, document: dict):
        namespace = {
            "Path": Path,
            "RIDER_ANATOMY_MARKER_BONES": self.constants["RIDER_ANATOMY_MARKER_BONES"],
            "PLAYER_ACTION_CONTRACT": self.constants["PLAYER_ACTION_CONTRACT"],
            "VILLAGER_VARIANTS": self.constants["VILLAGER_VARIANTS"],
            "CHARACTER_SPECS": self.constants["CHARACTER_SPECS"],
            "HEAD_FINISH_PROFILES": self.constants["HEAD_FINISH_PROFILES"],
            "REPLACED_SOURCE_HAIR_VARIANTS":
                self.constants["REPLACED_SOURCE_HAIR_VARIANTS"],
            "HAIR_ASSETS": {
                name: spec["hair"]
                for name, spec in self.constants["CHARACTER_SPECS"].items()
            },
            "_read_glb_json": lambda _path: document,
        }
        exec(self.functions["validate_exported_character_glb"], namespace)
        return namespace["validate_exported_character_glb"]

    def _passing_player_document(self) -> dict:
        marker_bones = self.constants["RIDER_ANATOMY_MARKER_BONES"]
        nodes: list[dict] = []
        bone_indices: dict[str, int] = {}
        for bone_name in marker_bones.values():
            bone_indices[bone_name] = len(nodes)
            nodes.append({"name": bone_name, "children": []})
        for marker_name, bone_name in marker_bones.items():
            marker_index = len(nodes)
            nodes.append({
                "name": marker_name,
                "extras": {
                    "aldoria_rider_anatomy_marker": True,
                    "aldoria_anatomy_bone": bone_name,
                },
            })
            nodes[bone_indices[bone_name]]["children"].append(marker_index)
        nodes.extend({"name": f"LOD0_player_90_{name}"} for name in (
            "player_visible_irises",
            "player_body_rehmanpolanski_viking_tunic",
            "player_body_rehmanpolanski_viking_pants",
            "player_authored_hair_close_crop_surface",
            "player_garment_identity_collar_1",
            "player_foot_l_rolled_ankle_binding",
            "player_foot_r_rolled_ankle_binding",
            "player_foot_l_handsewn_vamp_toe_cap",
            "player_foot_r_handsewn_vamp_toe_cap",
            "player_polyhaven_kite_shield_00_kite_shield_body",
            "player_kite_shield_forearm_retention_strap_1",
            "player_kite_shield_forearm_retention_strap_2",
        ))
        return {
            "nodes": nodes,
            "skins": [{"joints": list(bone_indices.values())}],
            "animations": [{"name": name}
                           for name in self.constants["PLAYER_ACTION_CONTRACT"]],
            "materials": [
                {
                    "name": "player_body.body",
                    "pbrMetallicRoughness": {
                        "baseColorTexture": {"index": 0},
                        "metallicFactor": 0.0,
                        "roughnessFactor": 0.86,
                    },
                    "extensions": {"KHR_materials_specular": {"specularFactor": 0.16}},
                },
                {
                    "name": "player_Natural_Brown_Eyes",
                    "pbrMetallicRoughness": {
                        "baseColorTexture": {"index": 3},
                        "metallicFactor": 0.0,
                        "roughnessFactor": 0.48,
                    },
                    "extensions": {
                        "KHR_materials_specular": {"specularFactor": 0.10},
                    },
                },
                {
                    "name": "player_Padded_Gambeson_Wool",
                    "pbrMetallicRoughness": {
                        "baseColorFactor": [0.036, 0.024, 0.013, 1.0],
                        "metallicFactor": 0.0,
                        "roughnessFactor": 0.88,
                    },
                    "normalTexture": {"index": 4, "scale": 0.42},
                },
                {
                    "name": "player_Riveted_Chainmail",
                    "pbrMetallicRoughness": {"metallicFactor": 0.82, "roughnessFactor": 0.56},
                },
                {
                    "name": "player_Vegetable_Tanned_Bracer",
                    "pbrMetallicRoughness": {"metallicFactor": 0.0, "roughnessFactor": 0.88},
                },
                {
                    "name": "player_Dark_Brown_Iris",
                    "pbrMetallicRoughness": {
                        "baseColorFactor": [0.018, 0.0045, 0.0012, 1.0],
                        "metallicFactor": 0.0,
                        "roughnessFactor": 0.64,
                    },
                },
                {
                    "name": "player_Black_Pupil",
                    "pbrMetallicRoughness": {
                        "baseColorFactor": [0.00045, 0.00025, 0.00018, 1.0],
                        "metallicFactor": 0.0,
                        "roughnessFactor": 0.72,
                    },
                },
                {
                    "name": "player_body.rehmanpolanski_viking_tunic",
                    "pbrMetallicRoughness": {
                        "baseColorTexture": {"index": 6},
                        "metallicFactor": 0.0,
                        "roughnessFactor": 0.70,
                    },
                    "normalTexture": {"index": 7, "scale": 0.44},
                },
            ],
        }

    def test_all_villagers_select_six_role_distinct_garment_archetypes(self) -> None:
        archetypes = self.constants["GARMENT_ARCHETYPES"]
        specs = self.constants["CHARACTER_SPECS"]
        villagers = self.constants["VILLAGER_VARIANTS"]
        selected = {specs[name]["garment_archetype"] for name in villagers}
        self.assertEqual(6, len(archetypes))
        self.assertEqual(set(archetypes), selected)
        for profile in archetypes.values():
            self.assertTrue({
                "hem_flare", "shoulder", "length", "waist", "front_drop",
                "side_gore", "cuff_radius", "trim_rows",
            }.issubset(profile))

    def test_every_resident_has_unique_authored_head_and_garment_identity(self) -> None:
        profiles = self.constants["HEAD_FINISH_PROFILES"]
        garment_profiles = self.constants["GARMENT_CONSTRUCTION_PROFILES"]
        residents = ("player", *self.constants["VILLAGER_VARIANTS"])
        self.assertEqual(set(residents), set(profiles))
        self.assertEqual(set(residents), set(garment_profiles))
        signatures = {
            (
                profile["hair_style"], profile["beard_style"],
                profile["headwear_style"], profile["coverage"],
                profile["tail_length"], profile["strand_ridges"],
            )
            for profile in profiles.values()
        }
        self.assertEqual(len(residents), len(signatures))
        for profile in garment_profiles.values():
            self.assertGreaterEqual(profile["collar_rows"], 1)
            self.assertIn(profile["shoulder_seams"], (1, 2))

    def test_actual_mpfb_neck_01_alias_resolves_and_mismatch_fails_closed(self) -> None:
        namespace = {"RIG_BONE_ALIASES": self.constants["RIG_BONE_ALIASES"]}
        exec(self.functions["resolve_required_bone_aliases"], namespace)
        resolve = namespace["resolve_required_bone_aliases"]
        actual_player_bones = {
            "neck_01", "spine_03", "spine_02", "clavicle_l", "clavicle_r",
        }
        resolved = resolve(
            actual_player_bones,
            ("neck", "upper_chest", "mid_chest",
             "left_clavicle", "right_clavicle"),
        )
        self.assertEqual("neck_01", resolved["neck"])
        self.assertEqual("spine_03", resolved["upper_chest"])
        with self.assertRaises(RuntimeError):
            resolve(
                actual_player_bones - {"neck_01"},
                ("neck", "upper_chest"),
            )
        with self.assertRaises(RuntimeError):
            resolve(
                actual_player_bones | {"neck"},
                ("neck", "upper_chest"),
            )

        garment = self.functions["_add_garment_construction_details"]
        self.assertIn("resolve_required_bone_aliases(", garment)
        self.assertIn('neck_name = resolved["neck"]', garment)
        self.assertIn("{neck_name: 0.58, spine_name: 0.42}", garment)
        self.assertNotIn('required = ("neck", "spine_03"', garment)

    def test_head_landmark_bounds_accept_realistic_frame_and_reject_eye_occlusion(self) -> None:
        namespace: dict[str, object] = {}
        exec(self.functions["validate_head_finish_landmarks"], namespace)
        validate = namespace["validate_head_finish_landmarks"]
        frame = {
            "radius_x": 0.082, "radius_y": 0.092, "radius_z": 0.102,
            "head_top_z": 1.690, "brow_clear_z": 1.590,
            "eye_z": 1.558, "mouth_z": 1.478, "chin_z": 1.434,
        }
        self.assertIsNone(validate(frame))
        eye_occluding = dict(frame, brow_clear_z=1.570)
        with self.assertRaises(RuntimeError):
            validate(eye_occluding)
        mushroom = dict(frame, radius_x=0.118)
        with self.assertRaises(RuntimeError):
            validate(mushroom)

        eye_namespace: dict[str, object] = {}
        exec(self.functions["visible_eye_landmarks_from_extents"], eye_namespace)
        visible_eye = eye_namespace["visible_eye_landmarks_from_extents"]
        captured = self.constants["CAPTURED_VILLAGER_HEAD_BOUNDS"]
        failed_live = self.constants["CAPTURED_MAUD_FAILED_GROUP_FRAME"]
        self.assertAlmostEqual(
            failed_live["group_crown"] - failed_live["brow"],
            failed_live["clearance"], places=6,
        )
        self.assertLess(failed_live["clearance"], 0.070)
        self.assertEqual(24, failed_live["crown_support"])
        maud_crown, maud_eye_min, maud_eye_max = captured["villager_maud"]
        centre, visible_top, radius = visible_eye(
            0.0295, maud_eye_min, maud_eye_max,
        )
        self.assertAlmostEqual(1.5732215047, centre, places=9)
        self.assertAlmostEqual(0.0070, radius, places=9)
        self.assertAlmostEqual(1.5802215047, visible_top, places=9)
        maud_brow = visible_top + 0.0205
        captured_clearance = maud_crown - maud_brow
        self.assertGreater(captured_clearance, 0.070)
        self.assertAlmostEqual(0.0792203879, captured_clearance, places=9)
        self.assertEqual(set(self.constants["VILLAGER_VARIANTS"]), set(captured))
        for variant, (crown, eye_min, eye_max) in captured.items():
            _centre, eye_top, _radius = visible_eye(0.0295, eye_min, eye_max)
            self.assertGreaterEqual(
                crown - (eye_top + 0.0205), 0.070,
                f"{variant} captured brow-to-crown clearance",
            )

        frame_source = self.functions["_measured_head_frame"]
        self.assertIn("visible_eye_landmarks_from_extents(", frame_source)
        self.assertIn("head_top_z = max(point.z for point in upper_head)", frame_source)
        self.assertIn("body_world_points", frame_source)
        self.assertNotIn("group_y_min - 0.012 <= point.y <= group_y_max + 0.012", frame_source)
        self.assertIn("abs(point.x - eye_x) <= 0.145", frame_source)
        self.assertIn("MPFB_CROWN_REFINEMENT", frame_source)
        self.assertIn("lift = 0.0705 - initial_clearance", frame_source)
        self.assertIn("t * t * (3.0 - 2.0 * t)", frame_source)
        self.assertIn("face_candidates", frame_source)
        self.assertIn("eye_z - 0.160 <= point.z <= eye_top_z + 0.030", frame_source)
        self.assertIn("eye_z - 0.040 <= point.z <= eye_z + 0.180", frame_source)
        self.assertIn("point.z >= head_top_z - 0.004", frame_source)
        self.assertIn("Authored head crown is unsupported", frame_source)
        self.assertIn("MPFB_HEAD_LANDMARKS", frame_source)
        self.assertIn('f"crown_support={len(crown_support)}"', frame_source)
        self.assertNotIn("int(len(crown_heights) * 0.995)", frame_source)
        self.assertNotIn("eye_top_z = max(point.z for point in eye_points)", frame_source)
        export_variant = self.functions["export_variant"]
        self.assertIn('"head-landmark-probe-only" in sys.argv', export_variant)
        self.assertIn('"MPFB_HEAD_LANDMARK_PROBE_PASS"', export_variant)

    def test_checked_blender_wrapper_rejects_zero_exit_tracebacks(self) -> None:
        wrapper = CHECKED_EXPORTER.read_text(encoding="utf-8")
        for token in (
            "--python-exit-code 1",
            "blender_status=${pipestatus[1]}",
            "traceback_with_zero_exit",
            "missing_completion_sentinel",
            "MPFB_BATCH_WRAPPER_PASS",
        ):
            self.assertIn(token, wrapper)
        self.assertIn('print("MPFB_BATCH_COMPLETE"', self.functions["export_all_characters"])
        with tempfile.TemporaryDirectory() as temporary:
            fake_blender = Path(temporary) / "fake-blender"
            fake_blender.write_text(
                "#!/bin/zsh\n"
                "print 'Traceback (most recent call last):'\n"
                "print 'RuntimeError: simulated Blender script failure'\n"
                "exit 0\n",
                encoding="utf-8",
            )
            fake_blender.chmod(0o755)
            environment = {**os.environ, "BLENDER_BIN": str(fake_blender)}
            failed = subprocess.run(
                [str(CHECKED_EXPORTER), "player"],
                cwd=ROOT, env=environment, text=True,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                check=False,
            )
            self.assertEqual(91, failed.returncode, failed.stdout)
            self.assertIn("traceback_with_zero_exit", failed.stdout)

            fake_blender.write_text(
                "#!/bin/zsh\n"
                "print 'MPFB_BATCH_COMPLETE 1 player'\n"
                "exit 0\n",
                encoding="utf-8",
            )
            passed = subprocess.run(
                [str(CHECKED_EXPORTER), "player"],
                cwd=ROOT, env=environment, text=True,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                check=False,
            )
            self.assertEqual(0, passed.returncode, passed.stdout)
            self.assertIn("MPFB_BATCH_WRAPPER_PASS", passed.stdout)

    def test_authored_finish_is_measured_smooth_skinned_and_not_primitives(self) -> None:
        frame = self.functions["_measured_head_frame"]
        landmark_validator = self.functions["validate_head_finish_landmarks"]
        shell = self.functions["_add_head_shell"]
        head_finish = self.functions["_add_authored_head_finish"]
        garment = self.functions["_add_garment_construction_details"]
        author = self.functions["author_medieval_finish"]
        for token in (
            'body.vertex_groups.get("head")', "assignment.weight >= 0.24",
            "eye_object.matrix_world", '"brow_clear_z": brow_clear_z',
            '"face_points": face_points', "validate_head_finish_landmarks(frame)",
        ):
            self.assertIn(token, frame)
        for token in (
            'float(frame["brow_clear_z"]) <= float(frame["eye_z"]) + 0.020',
            'float(frame["head_top_z"]) - float(frame["brow_clear_z"]) < 0.070',
            "Authored facial landmark order is invalid",
        ):
            self.assertIn(token, landmark_validator)
        for token in ("((64, 20) if is_hair else (48, 14))",
                      "t ** 1.52", "temple", "centre_dip", "radial_scale",
                      "polygon.use_smooth = True",
                      "_skin_original_mesh(obj, rig, weights", "SOLIDIFY",
                      "violated authored brow/face clearance",
                      "front_edge_above_visible_eye_top_plus_20_5mm",
                      "rounded_crown_asymmetric_hairline_embedded_clumps",
                      'mesh.uv_layers.new(name="Scalp fibre UV")'):
            self.assertIn(token, shell)
        hair_material = self.functions["_authored_hair_material"]
        for token in ("authored_hair_fibre_albedo", "fine", "medium", "broad",
                      "authored_hair_micro_normal", "ShaderNodeNormalMap",
                      'default_value = 0.38', "normal_image.pack()",
                      "authored_hair_directional_roughness",
                      "roughness_image.pack()", "Anisotropic IOR Level",
                      "Anisotropic Rotation",
                      "natural_brown_directional_microtexture_and_roughness",
                      "natural_chestnut_brown_no_black_crush"):
            self.assertIn(token, hair_material)
        for token in ("_add_weighted_tube_bundle",
                      "authored_facial_hair", "authored_headwear",
                      '"source_license"', "_nearest_face_surface_y",
                      "facial hair violated mouth/chin clearance"):
            self.assertIn(token, head_finish)
        self.assertNotIn("authored_hair_strand_ridges", head_finish)
        self.assertIn("min(coverage, 1.48)", head_finish)
        self.assertIn("(0.925, 0.925, 0.925)", head_finish)
        self.assertIn("(1.020, 1.020, 1.015)", head_finish)
        for body in (shell, head_finish, garment):
            self.assertNotIn("primitive_uv_sphere_add", body)
            self.assertNotIn("primitive_cube_add", body)
            self.assertNotIn("primitive_cone_add", body)
        for token in ("front_y(", "garment_identity_collar",
                      "garment_identity_lacing_and_seams",
                      "_add_weighted_tube_bundle"):
            self.assertIn(token, garment)
        self.assertIn('"forearm_"', author)
        self.assertIn('"lowerarm_"', author)
        self.assertIn("_player_forearm_layer_occlusion_indices", author)

        forearm_mask = self.functions["_player_forearm_layer_occlusion_indices"]
        for token in (
            'f"lowerarm_{side}"', 'f"forearm_{side}"',
            "fraction > 0.925", "(point - nearest).length <= 0.095",
            "implausibly sparse",
        ):
            self.assertIn(token, forearm_mask)

    def test_all_hair_profiles_have_non_degenerate_cluster_topology_at_lod_targets(self) -> None:
        namespace: dict[str, object] = {}
        exec(self.functions["ellipsoid_cluster_face_indices"], namespace)
        topology = namespace["ellipsoid_cluster_face_indices"]
        ratios = self.constants["CHARACTER_LOD_RATIOS"]
        self.assertEqual((1.0, 0.52, 0.24), ratios)
        for profile in self.constants["HEAD_FINISH_PROFILES"].values():
            clusters = 14 if profile["hair_style"] == "coiled_crown" else 1
            for ratio in ratios:
                # Exercise the same single-pole topology at deterministic
                # source/LOD-equivalent resolutions for every identity.
                segments = max(8, round(20 * ratio))
                rings = max(4, round(10 * ratio))
                faces = topology(segments, rings, clusters)
                self.assertTrue(faces)
                self.assertTrue(all(len(face) == len(set(face)) for face in faces))
                maximum = clusters * (2 + (rings - 1) * segments) - 1
                self.assertTrue(all(0 <= index <= maximum
                                    for face in faces for index in face))
        cluster_source = self.functions["_add_ellipsoid_clusters"]
        self.assertIn("for ring in range(1, rings)", cluster_source)
        self.assertIn("ellipsoid_cluster_face_indices(", cluster_source)
        self.assertNotIn("for ring in range(rings + 1)", cluster_source)
        lod_builder = self.functions["build_lods_preserving_bind"]
        self.assertIn("CHARACTER_LOD_RATIOS[1:]", lod_builder)
        self.assertIn("validate_mesh_topology(duplicate)", lod_builder)

    def test_player_close_crop_is_connected_measured_and_cannot_regress_to_dome(self) -> None:
        profile = self.constants["HEAD_FINISH_PROFILES"]["player"]
        self.assertEqual("natural_close_crop", profile["hair_style"])
        self.assertEqual(0.0, profile["tail_length"])
        crop = self.functions["_add_player_natural_close_crop"]
        for token in (
            "rows, segments = 26, 96",
            'scalp_points = frame["scalp_points"]',
            "_fit_to_measured_scalp(",
            "one continuous measured-scalp short-hair surface",
            "max_theta = (",
            "temple", "centre_dip", "irregular",
            "surface_offset = 0.00115",
            "expected_vertices = 1 + rows * segments",
            "faces = scalp_surface_face_indices(rows, segments)",
            "0.0010 <= min(offset_samples)",
            "max(offset_samples) <= 0.0020",
            "escaped 1-2 mm scalp offset",
            "hairline became ruler-straight",
            "len(face) not in (3, 4)",
            "feathered_forehead_temples_sides_and_nape",
            "shared_connected_skinned_mesh_1.0_0.52_0.24",
            "continuous_measured_scalp_open_surface_no_primitive_no_helmet",
        ):
            self.assertIn(token, crop)
        for forbidden in (
            "SOLIDIFY", "_add_head_shell(", "primitive_uv_sphere_add",
            "primitive_ico_sphere_add", "clump", "shingle", "apex",
        ):
            self.assertNotIn(forbidden, crop)
        topology = self.functions["scalp_surface_face_indices"]
        self.assertIn("single crown pole", topology)
        self.assertIn("faces.append((0, first_ring + segment, first_ring + nxt))", topology)
        self.assertIn("for row in range(rows - 1)", topology)
        topology_namespace: dict[str, object] = {}
        exec(topology, topology_namespace)
        faces = topology_namespace["scalp_surface_face_indices"](26, 96)
        self.assertEqual(26 * 96, len(faces))
        self.assertEqual(96, sum(len(face) == 3 for face in faces))
        self.assertEqual(25 * 96, sum(len(face) == 4 for face in faces))
        self.assertEqual(1 + 26 * 96 - 1, max(index for face in faces for index in face))
        fitter = self.functions["_fit_to_measured_scalp"]
        self.assertIn("[:6]", fitter)
        self.assertIn("target.lerp(measured_surface, 0.72)", fitter)
        self.assertEqual(
            (0.20, 0.105, 0.060),
            self.constants["CHARACTER_SPECS"]["player"]["hair_color"],
        )
        self.assertIn('"scalp_points": upper_head', self.functions["_measured_head_frame"])
        head_finish = self.functions["_add_authored_head_finish"]
        player_branch = head_finish.split('if variant == "player":', 1)[1].split(
            "else:", 1
        )[0]
        self.assertIn("_add_player_natural_close_crop(", player_branch)
        self.assertNotIn("_add_head_shell(", player_branch)

    def test_tunic_and_boot_deformation_consume_archetype_profiles(self) -> None:
        tunic = self.functions["_shape_viking_tunic"]
        boots = self.functions["_shape_viking_boots"]
        hose = self.functions["_shape_viking_hose"]
        for token in (
            'GARMENT_ARCHETYPES.get(archetype_name)', 'archetype["waist"]',
            'archetype["front_drop"]', 'archetype["side_gore"]',
            'obj["garment_archetype"] = archetype_name',
        ):
            self.assertIn(token, tunic)
        for token in ("sole_spread", "ankle_taper", "toe_length", 'obj["footwear_finish"]'):
            self.assertIn(token, boots)
        for token in ("fitted_ankle", "shaped_calf",
                      "articulated_knee_compression_folds", "front_weight"):
            self.assertIn(token, hose)

    def test_role_layers_use_normalized_armature_skin_not_torso_bone_parenting(self) -> None:
        finish = self.functions["author_medieval_finish"]
        mantle_start = finish.index("def add_cloth_mantle")
        harness_start = finish.index("def add_leather_work_harness")
        role_start = finish.index("# Role-authored silhouette cues")
        mantle = finish[mantle_start:harness_start]
        harness = finish[harness_start:role_start]
        for body in (mantle, harness):
            self.assertIn("skin_weights", body)
            self.assertIn("_skin_original_mesh", body)
            self.assertNotIn("bone_parent_keep_world", body)
        self.assertIn('"clavicle_l"', harness)
        self.assertIn('"spine_02"', harness)
        self.assertIn('"pelvis"', harness)
        production_tail = finish[role_start:]
        self.assertNotIn("add_cloth_mantle(", production_tail)
        self.assertIn("elif role_layer:", production_tail)
        self.assertIn("rejected sheet", production_tail)

    def test_npc_realism_pass_removes_clone_artifacts_and_pale_eyes(self) -> None:
        finish = self.functions["author_medieval_finish"]
        viking = self.functions["_finish_viking_material"]
        skin = self.functions["_warm_skin_material"]
        hair = self.functions["_finish_hair_material"]
        irises = self.functions["_add_visible_irises"]
        self.assertEqual(13, len(self.constants["REPLACED_SOURCE_HAIR_VARIANTS"]))
        self.assertIn("variant in REPLACED_SOURCE_HAIR_VARIANTS", finish)
        self.assertIn("bpy.data.objects.remove(source_hair, do_unlink=True)", finish)
        self.assertIn("_add_authored_head_finish(", finish)
        self.assertIn("_add_visible_irises(variant, rig, eye_object", finish)
        self.assertIn('bpy.data.objects.new(f"{variant}_visible_irises"', irises)
        self.assertIn('variant.startswith("villager_")', viking)
        self.assertIn("dye_strength = 0.76", viking)
        self.assertIn("lifted = max(0.18, lifted)", viking)
        self.assertIn("source_alpha < 0.96", viking)
        self.assertIn("pixels[offset + 3] = 1.0", viking)
        self.assertIn('exposure = 0.72 if variant == "player" else 0.90 + african_weight * 0.12', skin)
        self.assertIn('normal_map.inputs["Strength"].default_value = 0.38', hair)
        self.assertIn('principled.inputs["Roughness"].default_value = 0.88', hair)
        validator = self.functions["validate_exported_character_glb"]
        for token in (
            "if variant in VILLAGER_VARIANTS",
            'f"{variant}_visible_irises"',
            'CHARACTER_SPECS[variant]["role_layer"]',
            "retained rejected rigid role plate",
            'material.get("name") == f"{variant}_Natural_Brown_Eyes"',
            "if variant in REPLACED_SOURCE_HAIR_VARIANTS",
            "retained rejected source hair mesh",
        ):
            self.assertIn(token, validator)

    def test_controlled_topology_finish_adds_hem_cuffs_soles_and_cross_laces(self) -> None:
        tunic_finish = self.functions["_add_tunic_finish_details"]
        boot_finish = self.functions["_add_boot_finish_details"]
        author = self.functions["author_medieval_finish"]
        for token in ("handsewn_hem", "stitched_cuff", "ring_segments=6", "_add_weighted_tube"):
            self.assertIn(token, tunic_finish)
        for token in (
            "stitched_sole_welt", "cross_lace", "range(4)", "ring_segments=7",
            "rolled_ankle_binding", "handsewn_vamp_toe_cap",
        ):
            self.assertIn(token, boot_finish)
        self.assertIn("_add_tunic_finish_details", author)
        self.assertIn("_add_boot_finish_details", author)
        self.assertIn("_shape_viking_hose", author)

    def test_player_cc0_shield_uses_forearm_attachment_and_visible_straps(self) -> None:
        author = self.functions["author_medieval_finish"]
        for token in (
            'import_gear("kite_shield"',
            '"forearm_l" if "forearm_l" in rig.data.bones',
            "forearm_centred_with_visible_leather_retention_straps",
            "kite_shield_forearm_retention_strap",
            "two_point_forearm_retention",
        ):
            self.assertIn(token, author)

    def test_skin_and_braid_defaults_reject_wax_and_rigid_tail_parenting(self) -> None:
        skin = self.functions["_set_non_waxy_skin_response"]
        braid = self.functions["_add_player_tied_braid"]
        binder = self.functions["_skin_original_mesh"]
        self.assertIn('(\"Subsurface Weight\", \"Subsurface\")', skin)
        self.assertIn('default_value = 0.0', skin)
        self.assertIn('material["aldoria_skin_sss_default"] = 0.0', skin)
        self.assertIn("_skin_original_mesh(braid, rig, vertex_weights", braid)
        self.assertIn('"head": 0.72', braid)
        self.assertIn('"clavicle_r"', braid)
        self.assertNotIn('parent_type = "BONE"', braid)
        self.assertNotIn("primitive_torus_add", braid)
        self.assertIn('obj.parent_type = "OBJECT"', binder)
        self.assertIn("rig.matrix_world.inverted()", binder)
        self.assertIn("[:4]", binder)

    def test_player_face_eye_and_hair_finish_fail_closed(self) -> None:
        body = self.functions["configure_body"]
        skin = self.functions["_warm_skin_material"]
        eye = self.functions["_finish_eye_material"]
        visible_irises = self.functions["_add_visible_irises"]
        hair_finish = self.functions["_finish_hair_material"]
        author = self.functions["author_medieval_finish"]
        player_spec = self.constants["CHARACTER_SPECS"]["player"]
        self.assertEqual(player_spec["hair"], "braid01.mhclo")
        for token in (
            '"l-hand-scale-decr", "value": 0.24',
            '"r-hand-scale-decr", "value": 0.24',
            '"l-hand-fingers-diameter-decr", "value": 0.14',
            '"r-hand-fingers-diameter-decr", "value": 0.14',
            '"l-eye-bag-incr"', '"mouth-laugh-lines-out"',
        ):
            self.assertIn(token, body)
        for token in (
            'exposure = 0.72 if variant == "player"',
            'new_luminance = min(0.74',
            'roughness = min(0.88, max(0.68',
            'normal_map.inputs["Strength"].default_value = 0.24',
        ):
            self.assertIn(token, skin)
        for token in (
            '"brown_eye", "brown eye", "iris", "eye"',
            'f"{variant}_brown_iris_sclera_diffuse"',
            'principled.inputs["Roughness"].default_value = 0.48',
            'principled.inputs["Specular IOR Level"].default_value = 0.05',
            'principled.inputs["Coat Weight"].default_value = 0.0',
            'principled.inputs["Emission Strength"].default_value = 0.0',
            'material.name = f"{variant}_Natural_Brown_Eyes"',
            '"opaque_textured_iris_glossy_non_emissive"',
        ):
            self.assertIn(token, eye)
        for token in (
            "visible_cornea_y = min(point.y for point in points)",
            "centre_y = visible_cornea_y - 0.0022",
            "outer_radius = min(0.0070",
            "inner_radius = outer_radius * 0.40",
            'bpy.data.objects.new(f"{variant}_visible_irises"',
            '"two_dark_irises_two_black_pupils"',
            "_skin_original_mesh(irises",
        ):
            self.assertIn(token, visible_irises)
        self.assertIn('strand_texture.outputs["Alpha"]', hair_finish)
        self.assertIn('material.surface_render_method = "DITHERED"', hair_finish)
        self.assertNotIn('_force_opaque_material(material)', hair_finish)
        self.assertNotIn("_shape_player_hair_crown", author)
        self.assertIn("_finish_eye_material(material, variant)", author)
        self.assertIn("_add_visible_irises", author)
        self.assertNotIn("_add_player_tied_braid(", author)
        self.assertIn("bpy.data.objects.remove(source_hair, do_unlink=True)", author)
        self.assertIn("_add_authored_head_finish(", author)
        self.assertNotIn("_add_player_fitted_coif", author)

    def test_player_restores_fitted_source_garment_without_rejected_overlays(self) -> None:
        tunic = self.functions["_shape_viking_tunic"]
        finish = self.functions["_finish_viking_material"]
        author = self.functions["author_medieval_finish"]
        self.assertIn('variant == "player"', tunic)
        self.assertIn("width_scale -= 0.072", tunic)
        self.assertIn('"waist_taper_and_geometric_hanging_folds"', tunic)
        for token in (
            'f"{variant}_viking_{garment}_preserved_diffuse"',
            'f"{variant}_viking_{garment}_micro_normal"',
            'principled.inputs["Roughness"].default_value',
            "_force_opaque_material(material)",
        ):
            self.assertIn(token, finish)
        self.assertIn("_add_tunic_finish_details", author)
        self.assertNotIn("_add_player_layered_torso_finish(", author)
        self.assertNotIn("_add_player_forearm_bracers(", author)
        self.assertNotIn('bpy.data.objects.new("player_hairline_wisps"', author)

    def test_export_enforces_four_weights_and_audits_sampler_warnings(self) -> None:
        limiter = self.functions["limit_deform_weights_to_four"]
        topology = self.functions["validate_mesh_topology"]
        lod_builder = self.functions["build_lods_preserving_bind"]
        sampler = self.functions["_validate_material_sampler_contract"]
        exporter = self.functions["export_variant"]
        self.assertIn("assignments[:4]", limiter)
        self.assertIn('add([vertex.index], weight / total, "REPLACE")', limiter)
        self.assertIn("limit_deform_weights_to_four(lod0, rig)", lod_builder)
        self.assertIn("validate_mesh_topology(lod0)", lod_builder)
        self.assertIn("validate_mesh_topology(duplicate)", lod_builder)
        self.assertIn("math.isfinite", topology)
        self.assertIn("Zero-area polygons remain", topology)
        self.assertIn("Mesh remains invalid after repair", topology)
        self.assertIn("Mixed image sampler state", sampler)
        self.assertIn("single_rgba_node_color_alpha", sampler)
        self.assertIn("_validate_material_sampler_contract()", exporter)

    def test_player_rider_markers_are_exact_bone_bound_anatomy_contract(self) -> None:
        self.assertEqual(
            {
                "RiderGrip_L": "hand_l",
                "RiderGrip_R": "hand_r",
                "RiderSole_L": "foot_l",
                "RiderSole_R": "foot_r",
                "RiderPelvisSeat": "pelvis",
                "RiderInnerThigh_L": "thigh_l",
                "RiderInnerThigh_R": "thigh_r",
            },
            self.constants["RIDER_ANATOMY_MARKER_BONES"],
        )
        creator = self.functions["create_rider_anatomy_markers"]
        validator = self.functions["validate_rider_anatomy_markers"]
        self.assertIn("bpy.data.objects.new(marker_name, None)", creator)
        self.assertIn('marker.parent_type = "BONE"', creator)
        self.assertIn("marker.parent_bone = bone_name", creator)
        self.assertIn('marker["aldoria_rider_anatomy_marker"] = True', creator)
        self.assertIn('marker["aldoria_runtime_contract"] = "mounted_contact_v1"', creator)
        self.assertIn("validate_rider_anatomy_markers(rig, markers)", creator)
        self.assertIn('marker.type != "EMPTY"', validator)
        self.assertIn('marker.parent_type != "BONE"', validator)
        self.assertIn("distance > 0.085", validator)
        self.assertIn('by_name["RiderInnerThigh_L"]', validator)
        self.assertIn('by_name["RiderInnerThigh_R"]', validator)

    def test_player_export_preserves_and_fail_closes_rider_marker_metadata(self) -> None:
        exporter = self.functions["export_variant"]
        glb_validator = self.functions["validate_exported_character_glb"]
        self.assertIn('create_rider_anatomy_markers(rig) if variant == "player"', exporter)
        self.assertIn("marker.select_set(True)", exporter)
        self.assertIn("export_extras=True", exporter)
        self.assertIn("validate_exported_character_glb(destination, variant, rest_only)", exporter)
        for token in (
            "joint_indices", "parents.get(marker_index) != bone_index",
            'extras.get("aldoria_rider_anatomy_marker") is not True',
            'extras.get("aldoria_anatomy_bone") != bone_name',
            'material.get("name") == f"{variant}_body.body"',
            '"baseColorTexture" not in skin_pbr',
            '"metallicRoughnessTexture" in skin_pbr',
            '"normalTexture" in skin_material',
            'skin_pbr.get("metallicFactor", 1.0) > 0.05',
            'skin_specular > 0.20',
            'skin_pbr.get("roughnessFactor", 0.0) < 0.82',
            "len(animations) != len(PLAYER_ACTION_CONTRACT)",
        ):
            self.assertIn(token, glb_validator)

    def test_glb_validator_rejects_missing_eye_and_fitted_tunic_contract(self) -> None:
        validator = self.functions["validate_exported_character_glb"]
        for token in (
            '"player_visible_irises"',
            '"player_body_rehmanpolanski_viking_tunic"',
            '"player_body_rehmanpolanski_viking_pants"',
            '"player_authored_hair_close_crop_surface"',
            '"player_garment_identity_collar_1"',
            '"player_foot_l_rolled_ankle_binding"',
            '"player_polyhaven_kite_shield_"',
            '"player_kite_shield_forearm_retention_strap_1"',
            'forbidden_headgear = ("braid01", "helmet", "nasal", "hood")',
            'material.get("name") == "player_Natural_Brown_Eyes"',
            '"baseColorTexture" not in eye_pbr',
            "eye_specular > 0.12",
            "eye_clearcoat > 0.001",
            '"emissiveTexture" in eye_material',
            'materials_by_name.get("player_Dark_Brown_Iris")',
            'materials_by_name.get("player_Black_Pupil")',
            'materials_by_name.get("player_body.rehmanpolanski_viking_tunic")',
            '"baseColorTexture" not in tunic_pbr',
            'tunic_pbr.get("roughnessFactor", 0.0) < 0.65',
            'max(iris_color[:3]) > 0.05',
        ):
            self.assertIn(token, validator)

    def test_glb_realism_gate_executes_pass_and_rejection_paths(self) -> None:
        passing = self._passing_player_document()
        self._runtime_validator(passing)(Path("synthetic-player.glb"), "player", False)

        failure_mutations = (
            lambda doc: doc["materials"][0].update(
                {"normalTexture": {"index": 20, "scale": 0.24}}),
            lambda doc: doc["materials"][0]["pbrMetallicRoughness"].update(
                {"metallicRoughnessTexture": {"index": 21}}),
            lambda doc: doc["materials"][1]["pbrMetallicRoughness"].pop("baseColorTexture"),
            lambda doc: doc["materials"][1].update({"emissiveFactor": [0.4, 0.4, 0.4]}),
            lambda doc: doc["materials"][7]["pbrMetallicRoughness"].pop(
                "baseColorTexture"),
            lambda doc: doc["materials"][5]["pbrMetallicRoughness"].update(
                {"baseColorFactor": [0.8, 0.8, 0.8, 1.0]}),
            lambda doc: doc["materials"].append({
                "name": "player_rejected_helmet",
                "pbrMetallicRoughness": {"metallicFactor": 0.8},
            }),
            lambda doc: doc["nodes"].__setitem__(
                next(index for index, node in enumerate(doc["nodes"])
                     if "player_visible_irises" in node.get("name", "")),
                {"name": "removed_readable_irises"},
            ),
        )
        for mutate in failure_mutations:
            rejected = copy.deepcopy(passing)
            mutate(rejected)
            with self.assertRaises(RuntimeError):
                self._runtime_validator(rejected)(
                    Path("synthetic-rejected-player.glb"), "player", False)


if __name__ == "__main__":
    unittest.main()
