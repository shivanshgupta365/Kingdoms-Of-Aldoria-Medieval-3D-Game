#!/usr/bin/env python3
"""Binary GLB acceptance for the two shipping mounted-contact horse assets."""

from __future__ import annotations

import hashlib
import json
import struct
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
ANIMALS = ROOT / "assets/animals"
MOUNTS = ("alder_courser", "grey_destrier")
CONTACT_MARKERS = {
    "RiderSeat", "SaddleSeatContact", "SaddleThighSurface_L", "SaddleThighSurface_R",
    "ReinHand_L", "ReinHand_R", "StirrupFoot_L", "StirrupFoot_R", "HorseMetadata",
}
EXACT_METADATA = {
    "aldoria_max_rein_grip_error_m": 0.12,
    "aldoria_max_stirrup_sole_error_m": 0.10,
    "aldoria_max_pelvis_seat_error_m": 0.05,
    "aldoria_min_thigh_saddle_clearance_m": 0.025,
    "aldoria_max_thigh_saddle_clearance_m": 0.16,
    "aldoria_requires_pelvis_saddle_thigh_audit": True,
    "aldoria_mounted_contact_contract": "mounted_contact_v1",
}
EXPECTED_SIDECAR_HASHES = {
    "alder_courser_alder_courser_coat_albedo.png": "b6950d8b949e489caae2c35d1322ad01b02e30114b5801ad2f341c2c4a2fc7dc",
    "alder_courser_alder_courser_coat_normal.png": "d9feed88f118656abab6d79a7417c93206ba05df7473ed34042f634cbd9a7fe3",
    "alder_courser_alder_courser_coat_roughness.png": "5eb7b70d99dbd493702bf5ea5553f19a019007d3ca02acdf23b76dc486028a5f",
    "alder_courser_alder_courser_original_hair_strand_alpha.png": "05b86e1b71a53f31f7088a7dbff86dc964a14e53829be2f471ab53656c2bfa70",
    "grey_destrier_grey_destrier_coat_albedo.png": "cded27c14280dff1bab440e9a407e2beb18f8b3c3e1108c59d1e8e21044b06c8",
    "grey_destrier_grey_destrier_coat_normal.png": "fa866adbb7b70860b742077659eab278b01b1379cd290920efc39df8fd27dd40",
    "grey_destrier_grey_destrier_coat_roughness.png": "eb073cc4fd3f3b21a1d878bd35b63a1f46963657a2e3f3d6e6860c481a72c0e8",
    "grey_destrier_grey_destrier_original_hair_strand_alpha.png": "25f5b6748bb6e7cc2b25e115b0a28e5167b6b173e0f8aab6804c631e23f2807b",
}


def glb_json(path: Path) -> dict:
    payload = path.read_bytes()
    magic, version, total = struct.unpack_from("<III", payload, 0)
    if magic != 0x46546C67 or version != 2 or total != len(payload):
        raise AssertionError(f"invalid GLB header: {path}")
    offset = 12
    while offset < len(payload):
        length, kind = struct.unpack_from("<II", payload, offset)
        offset += 8
        chunk = payload[offset : offset + length]
        offset += length
        if kind == 0x4E4F534A:
            return json.loads(chunk)
    raise AssertionError(f"missing GLB JSON chunk: {path}")


def quaternion_x_axis(rotation: list[float]) -> tuple[float, float, float]:
    x, y, z, w = rotation
    return (1.0 - 2.0 * y * y - 2.0 * z * z, 2.0 * x * y + 2.0 * z * w, 2.0 * x * z - 2.0 * y * w)


class HorseGlbContactContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.documents = {mount: glb_json(ANIMALS / f"{mount}.glb") for mount in MOUNTS}

    def test_assets_are_distinct_nontrivial_glbs(self) -> None:
        payloads = [(ANIMALS / f"{mount}.glb").read_bytes() for mount in MOUNTS]
        self.assertNotEqual(hashlib.sha256(payloads[0]).digest(), hashlib.sha256(payloads[1]).digest())
        for payload in payloads:
            self.assertGreater(len(payload), 10_000_000)

    def test_godot_sidecars_have_exact_files_hashes_uids_and_manifest_records(self) -> None:
        manifest = json.loads((ROOT / "assets/licenses/asset-manifest.json").read_text())
        records = {record.get("file"): record for record in manifest.get("assets", [])}
        for filename, expected_hash in EXPECTED_SIDECAR_HASHES.items():
            sidecar = ANIMALS / filename
            self.assertTrue(sidecar.is_file(), filename)
            self.assertEqual(hashlib.sha256(sidecar.read_bytes()).hexdigest(), expected_hash, filename)
            import_metadata = sidecar.with_suffix(sidecar.suffix + ".import")
            self.assertTrue(import_metadata.is_file(), filename)
            self.assertIn('uid="uid://', import_metadata.read_text(encoding="utf-8"), filename)
            record = records.get(f"assets/animals/{filename}")
            self.assertIsNotNone(record, filename)
            self.assertEqual(record.get("sha256"), expected_hash, filename)

    def test_exact_contact_markers_metadata_and_outward_axes(self) -> None:
        for mount, document in self.documents.items():
            nodes = {node.get("name", ""): node for node in document.get("nodes", [])}
            self.assertFalse(CONTACT_MARKERS - nodes.keys(), mount)
            metadata = nodes["HorseMetadata"].get("extras", {})
            self.assertEqual(metadata.get("aldoria_mount_id"), mount)
            for key, expected in EXACT_METADATA.items():
                self.assertEqual(metadata.get(key), expected, f"{mount}:{key}")
            for name in ("SaddleThighSurface_L", "SaddleThighSurface_R"):
                node = nodes[name]
                lateral = node.get("translation", [0.0, 0.0, 0.0])[0]
                axis = quaternion_x_axis(node.get("rotation", [0.0, 0.0, 0.0, 1.0]))
                self.assertGreater(lateral * axis[0], 0.0, f"{mount}:{name} +X is not outward")

    def test_anatomy_lods_skin_animations_and_pbr_are_present(self) -> None:
        required_animations = {"HorseIdle", "HorseWalk", "HorseTrot", "HorseGallop"}
        for mount, document in self.documents.items():
            nodes = document.get("nodes", [])
            lod0 = next(node for node in nodes if node.get("name", "").startswith("LOD0_"))
            extras = lod0.get("extras", {})
            self.assertEqual(extras.get("aldoria_body_source_revision"), "realistic_equine_anatomy_v2")
            self.assertNotIn("aldoria_original_anatomical_shell", extras)
            self.assertNotIn("aldoria_shell_source_surface_replacement_fraction", extras)
            self.assertNotIn("aldoria_shell_anatomical_volume_count", extras)
            self.assertGreaterEqual(extras.get("aldoria_anatomy_changed_vertex_fraction", 0.0), 0.42)
            self.assertGreaterEqual(extras.get("aldoria_anatomy_max_displacement_source_units", 0.0), 0.08)
            regions = set(str(extras.get("aldoria_anatomy_regions", "")).split("|"))
            self.assertTrue({"muzzle", "jaw", "arched_neck", "withers", "croup", "separated_cannons", "shaped_hoof"} <= regions)
            for level in range(3):
                self.assertTrue(any(node.get("name", "").startswith(f"LOD{level}_") for node in nodes))
            animations = {animation.get("name") for animation in document.get("animations", [])}
            self.assertTrue(required_animations <= animations)
            self.assertGreaterEqual(len(document.get("skins", [])), 1)
            material_names = {material.get("name", "") for material in document.get("materials", [])}
            self.assertTrue(any("Coat_PBR_2K" in name for name in material_names))
            self.assertTrue(any("Saddle_Leather_PBR" in name for name in material_names))
            self.assertGreaterEqual(len(document.get("textures", [])), 4)


if __name__ == "__main__":
    unittest.main()
