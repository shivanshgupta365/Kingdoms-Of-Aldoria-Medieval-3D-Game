#!/usr/bin/env python3
"""Non-render regression tests for forest LOD and embedded-image gates."""

from __future__ import annotations

import importlib.util
import struct
import sys
import types
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))

import asset_audit  # noqa: E402


def load_forest_generator():
    """Load pure GLB helpers without requiring Blender in CPython tests."""
    module_name = "aldoria_forest_generator_test_module"
    spec = importlib.util.spec_from_file_location(module_name, ROOT / "tools/generate_forest_variants.py")
    if spec is None or spec.loader is None:
        raise RuntimeError("unable to load forest generator")
    module = importlib.util.module_from_spec(spec)
    previous = sys.modules.get("bpy")
    sys.modules["bpy"] = types.ModuleType("bpy")
    try:
        spec.loader.exec_module(module)
    finally:
        if previous is None:
            sys.modules.pop("bpy", None)
        else:
            sys.modules["bpy"] = previous
    return module


def hierarchy_document(index_counts: tuple[int, int, int]) -> dict:
    return {
        "nodes": [
            {"name": "LOD0", "children": [1]}, {"name": "variant_mesh", "mesh": 0},
            {"name": "LOD1", "children": [3]}, {"name": "variant_mesh", "mesh": 1},
            {"name": "LOD2", "children": [5]}, {"name": "variant_mesh", "mesh": 2},
        ],
        "meshes": [
            {"primitives": [{"indices": 0}]},
            {"primitives": [{"indices": 1}]},
            {"primitives": [{"indices": 2}]},
        ],
        "accessors": [
            {"count": count, "componentType": 5123, "type": "SCALAR"}
            for count in index_counts
        ],
    }


class ForestAssetAuditTests(unittest.TestCase):
    def test_parent_lod_markers_drive_triangle_counts(self) -> None:
        document = hierarchy_document((300, 150, 60))
        self.assertEqual(asset_audit._lod_node_levels(document), {0: 0, 1: 0, 2: 1, 3: 1, 4: 2, 5: 2})
        self.assertEqual(asset_audit._lod_triangle_counts(document), {0: 100, 1: 50, 2: 20})
        self.assertEqual(asset_audit._forest_lod_failures("forest.glb", document), [])

    def test_nearly_identical_lods_fail_exact_ratio_gate(self) -> None:
        failures = asset_audit._forest_lod_failures("forest.glb", hierarchy_document((300, 294, 291)))
        self.assertTrue(any("LOD1/LOD0 ratio" in failure for failure in failures))
        self.assertTrue(any("LOD2/LOD0 ratio" in failure for failure in failures))

    def test_geometry_digest_uses_payload_not_names(self) -> None:
        positions = struct.pack("<9f", 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0)
        indices = struct.pack("<3H", 0, 1, 2)
        binary = positions + indices
        document = {
            "nodes": [{"name": "LOD0", "children": [1]}, {"name": "renamable_mesh", "mesh": 0}],
            "meshes": [{"primitives": [{"attributes": {"POSITION": 0}, "indices": 1}]}],
            "bufferViews": [
                {"byteOffset": 0, "byteLength": len(positions)},
                {"byteOffset": len(positions), "byteLength": len(indices)},
            ],
            "accessors": [
                {"bufferView": 0, "componentType": 5126, "type": "VEC3", "count": 3},
                {"bufferView": 1, "componentType": 5123, "type": "SCALAR", "count": 3},
            ],
        }
        digest = asset_audit._lod_geometry_digest(document, binary, 0)
        document["nodes"][1]["name"] = "different_name"
        self.assertEqual(asset_audit._lod_geometry_digest(document, binary, 0), digest)
        changed = bytearray(binary)
        changed[0:4] = struct.pack("<f", 0.25)
        self.assertNotEqual(asset_audit._lod_geometry_digest(document, bytes(changed), 0), digest)

    def test_embedded_image_hashes_expose_duplicates(self) -> None:
        payload = b"identical-image-payload"
        document = {
            "bufferViews": [{"byteOffset": 0, "byteLength": len(payload)}],
            "images": [{"name": "bark", "bufferView": 0}, {"name": "bark_copy", "bufferView": 0}],
        }
        records = asset_audit._embedded_image_records(document, payload)
        self.assertEqual(len(records), 2)
        self.assertEqual(records[0][1], records[1][1])

    def test_geometry_only_placeholder_contract_passes(self) -> None:
        attributes = {name: 0 for name in ("POSITION", "NORMAL", "TANGENT", "TEXCOORD_0", "COLOR_0")}
        document = {"nodes": [], "meshes": []}
        for level in range(3):
            parent_index = len(document["nodes"])
            document["nodes"].append({"name": f"LOD{level}", "children": [parent_index + 1]})
            document["nodes"].append({
                "name": f"LOD{level}_fir_mature_a_mesh",
                "mesh": level,
                "extras": {
                    "aldoria_pbr_source": "fir_sapling_medium",
                    "aldoria_material_slots": "bark|foliage",
                    "aldoria_source_material_slots": "fir_branches|fir_twigs",
                },
            })
            document["meshes"].append({"primitives": [
                {"attributes": dict(attributes)}, {"attributes": dict(attributes)},
            ]})
        self.assertEqual(asset_audit._forest_placeholder_failures("fir_mature_a.glb", document), [])

    def test_embedded_material_or_image_fails_placeholder_contract(self) -> None:
        document = {"materials": [{}], "images": [{"bufferView": 0}], "nodes": [], "meshes": []}
        failures = asset_audit._forest_placeholder_failures("alder_mature_a.glb", document)
        self.assertTrue(any("glTF materials" in failure for failure in failures))
        self.assertTrue(any("glTF images" in failure for failure in failures))

    def test_compactor_bakes_byte_wind_and_prunes_uv1_and_fake_color(self) -> None:
        generator = load_forest_generator()
        binary = bytearray()
        views: list[dict] = []
        accessors: list[dict] = []

        def add_accessor(payload: bytes, component_type: int, value_type: str, count: int, normalized: bool = False) -> int:
            while len(binary) % 4:
                binary.append(0)
            offset = len(binary)
            binary.extend(payload)
            views.append({"buffer": 0, "byteOffset": offset, "byteLength": len(payload), "target": 34962})
            accessor = {
                "bufferView": len(views) - 1,
                "componentType": component_type,
                "count": count,
                "type": value_type,
            }
            if normalized:
                accessor["normalized"] = True
            accessors.append(accessor)
            return len(accessors) - 1

        primitives = []
        for primitive_index in range(3):
            positions = add_accessor(
                struct.pack("<9f", 0.0, 0.0, 0.0, 1.0, 0.5, 0.0, 0.0, 1.0, 0.0),
                5126, "VEC3", 3,
            )
            normals = add_accessor(struct.pack("<9f", *(0.0, 1.0, 0.0) * 3), 5126, "VEC3", 3)
            tangents = add_accessor(struct.pack("<12f", *(1.0, 0.0, 0.0, 1.0) * 3), 5126, "VEC4", 3)
            uv0 = add_accessor(struct.pack("<6f", 0.0, 0.0, 1.0, 0.0, 0.0, 1.0), 5126, "VEC2", 3)
            uv1 = add_accessor(struct.pack("<6f", 0.1, 0.1, 0.9, 0.1, 0.1, 0.9), 5126, "VEC2", 3)
            fake_color = add_accessor(bytes([255] * 12), 5121, "VEC4", 3, True)
            green = round(0.60 * 65535)
            wind_values = ((0, green, 0, 65535), (32768, green, 0, 65535), (65535, green, 0, 65535))
            wind = add_accessor(b"".join(struct.pack("<4H", *value) for value in wind_values), 5123, "VEC4", 3, True)
            indices = add_accessor(struct.pack("<3H", 0, 1, 2), 5123, "SCALAR", 3)
            primitives.append({
                "attributes": {
                    "POSITION": positions,
                    "NORMAL": normals,
                    "TANGENT": tangents,
                    "TEXCOORD_0": uv0,
                    "TEXCOORD_1": uv1,
                    "COLOR_0": fake_color,
                    "COLOR_1": wind,
                },
                "indices": indices,
                "material": primitive_index,
            })
        document = {
            "asset": {"version": "2.0"},
            "buffers": [{"byteLength": len(binary)}],
            "bufferViews": views,
            "accessors": accessors,
            "meshes": [{"primitives": primitives}],
            "materials": [{}, {}, {}],
            "textures": [{}],
            "images": [{}],
            "samplers": [{}],
        }

        compact, compact_binary = generator.compact_placeholder_document(document, bytes(binary), 0.60)
        for forbidden in ("materials", "textures", "images", "samplers"):
            self.assertNotIn(forbidden, compact)
        self.assertLess(len(compact_binary), len(binary))
        for primitive in compact["meshes"][0]["primitives"]:
            attributes = primitive["attributes"]
            self.assertNotIn("material", primitive)
            self.assertEqual(
                set(attributes),
                {"POSITION", "NORMAL", "TANGENT", "TEXCOORD_0", "COLOR_0"},
            )
            color_accessor = compact["accessors"][attributes["COLOR_0"]]
            self.assertEqual(color_accessor["componentType"], 5121)
            self.assertTrue(color_accessor["normalized"])
            values = generator._accessor_values(compact, compact_binary, attributes["COLOR_0"])
            self.assertGreater(max(value[0] for value in values), min(value[0] for value in values))
            self.assertTrue(all(abs(value[1] - 0.60) <= 2.0 / 255.0 for value in values))

    def test_redundant_second_uv_fails_placeholder_contract(self) -> None:
        attributes = {name: 0 for name in ("POSITION", "NORMAL", "TANGENT", "TEXCOORD_0", "TEXCOORD_1", "COLOR_0")}
        document = {
            "nodes": [
                {"name": "LOD0", "children": [1]},
                {"name": "LOD0_fir_mesh", "mesh": 0, "extras": {
                    "aldoria_pbr_source": "fir_sapling_medium",
                    "aldoria_material_slots": "bark|foliage",
                    "aldoria_source_material_slots": "fir_branches|fir_twigs",
                }},
            ],
            "meshes": [{"primitives": [{"attributes": attributes}, {"attributes": attributes}]}],
        }
        failures = asset_audit._forest_placeholder_failures("fir_mature_a.glb", document)
        self.assertTrue(any("redundant UV attributes" in failure for failure in failures))

    def test_constant_normalized_wind_weight_fails(self) -> None:
        payload = struct.pack("<8H", *(65535 for _ in range(8)))
        attributes = {name: 0 for name in ("POSITION", "NORMAL", "TANGENT", "TEXCOORD_0", "COLOR_0")}
        document = {
            "nodes": [
                {"name": "LOD0", "children": [1]},
                {"name": "LOD0_alder_mesh", "mesh": 0, "extras": {
                    "aldoria_pbr_source": "tree_small_02",
                    "aldoria_material_slots": "bark|foliage",
                    "aldoria_source_material_slots": "branch|leaves",
                }},
            ],
            "meshes": [{"primitives": [{"attributes": attributes}, {"attributes": attributes}]}],
            "bufferViews": [{"byteOffset": 0, "byteLength": len(payload)}],
            "accessors": [{
                "bufferView": 0, "componentType": 5123, "normalized": True,
                "type": "VEC4", "count": 2,
            }],
        }
        failures = asset_audit._forest_placeholder_failures("alder_mature_a.glb", document, payload)
        self.assertTrue(any("constant WindWeight" in failure for failure in failures))

    def test_generator_declares_applied_reduction_and_hard_limits(self) -> None:
        source = (ROOT / "tools/generate_forest_variants.py").read_text(encoding="utf-8")
        for token in (
            "LOD_EXPORT_RATIOS", "LOD_AUDIT_LIMITS", "modifier_apply", "validate_mesh_data",
            "PLACEHOLDER_EXPORT_MODE", "export_materials=PLACEHOLDER_EXPORT_MODE",
            "ALDER_LOD_EXPORT_RATIOS", "FOREST_MAX_BYTES", "compact_placeholder_export",
            'export_vertex_color="NONE"', "export_all_vertex_colors=False",
            'export_vertex_color_name="WindWeight"', "aldoria_material_slots",
            "validate_placeholder_export", 'type="BYTE_COLOR"', "color_attributes.remove",
            "render_color_index", 'semantic.startswith("TEXCOORD_")', '"componentType": 5121',
        ):
            self.assertIn(token, source)


if __name__ == "__main__":
    unittest.main()
