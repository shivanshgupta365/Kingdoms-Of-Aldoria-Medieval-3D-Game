#!/usr/bin/env python3
"""Sample real source-derived horse skin coordinates without launching Blender.

The retained .blend is checksum-bound through the asset manifest. The current
shipping GLBs are deterministic derivatives of that source and expose the
actual POSITION/JOINTS_0/WEIGHTS_0 data needed to diagnose physical limb sides.
This tool keeps the measured L/R mapping reviewable in the source-only lane.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import struct
from collections import defaultdict
from pathlib import Path


SOURCE_RECORD_ID = "opengameart-rigged-horse-source"
SOURCE_MANIFEST_FILE = "art-source/external/riggedHorse.blend"
COMPONENT_FORMATS = {
    5120: ("b", 1),
    5121: ("B", 1),
    5122: ("h", 2),
    5123: ("H", 2),
    5125: ("I", 4),
    5126: ("f", 4),
}
TYPE_WIDTHS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
LIMB_GROUPS = (
    "Bone_L", "Bone_L.001", "Bone_L.002",
    "Bone_R", "Bone_R.001", "Bone_R.002",
    "Bone_L.003", "Bone_L.004", "Bone_L.005",
    "Bone_R.003", "Bone_R.004", "Bone_R.005",
)
PHYSICAL_LIMB_PAIRS = (
    ("fore_upper", "Bone_L", "Bone_R"),
    ("fore_cannon", "Bone_L.001", "Bone_R.001"),
    ("fore_hoof", "Bone_L.002", "Bone_R.002"),
    ("hind_upper", "Bone_R.003", "Bone_L.003"),
    ("hind_cannon", "Bone_R.004", "Bone_L.004"),
    ("hind_hoof", "Bone_R.005", "Bone_L.005"),
)
PHYSICAL_HOOF_GROUPS = {
    "fore_l": "Bone_L.002",
    "fore_r": "Bone_R.002",
    "hind_l": "Bone_R.005",
    "hind_r": "Bone_L.005",
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def validate_source_blend_record(root: Path) -> str:
    manifest_path = root / "assets/licenses/asset-manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    records = [
        record
        for record in manifest.get("assets", [])
        if record.get("id") == SOURCE_RECORD_ID
        and record.get("file") == SOURCE_MANIFEST_FILE
    ]
    if len(records) != 1:
        raise RuntimeError(f"expected one checksum-bound horse source record, got {len(records)}")
    source = root / SOURCE_MANIFEST_FILE
    actual = sha256(source)
    if records[0].get("sha256") != actual:
        raise RuntimeError("retained horse blend differs from its reviewed manifest checksum")
    return actual


def _glb_chunks(path: Path) -> tuple[dict, bytes]:
    payload = path.read_bytes()
    magic, version, total = struct.unpack_from("<III", payload, 0)
    if magic != 0x46546C67 or version != 2 or total != len(payload):
        raise RuntimeError(f"invalid GLB: {path}")
    document = None
    binary = None
    offset = 12
    while offset < len(payload):
        length, kind = struct.unpack_from("<II", payload, offset)
        offset += 8
        chunk = payload[offset : offset + length]
        offset += length
        if kind == 0x4E4F534A:
            document = json.loads(chunk)
        elif kind == 0x004E4942:
            binary = chunk
    if document is None or binary is None:
        raise RuntimeError(f"GLB lacks JSON/BIN chunks: {path}")
    return document, binary


def _accessor(document: dict, binary: bytes, index: int) -> list[tuple[float, ...]]:
    accessor = document["accessors"][index]
    view = document["bufferViews"][accessor["bufferView"]]
    component_format, component_size = COMPONENT_FORMATS[accessor["componentType"]]
    width = TYPE_WIDTHS[accessor["type"]]
    stride = int(view.get("byteStride", component_size * width))
    start = int(view.get("byteOffset", 0)) + int(accessor.get("byteOffset", 0))
    unpack_format = "<" + component_format * width
    return [
        struct.unpack_from(unpack_format, binary, start + row * stride)
        for row in range(accessor["count"])
    ]


def sample_lod0_joint_centroids(path: Path, minimum_weight: float = 0.20) -> dict[str, tuple[float, float, float]]:
    """Return actual weighted glTF-space centroids for every horse limb joint."""
    document, binary = _glb_chunks(path)
    lod0 = next(
        node for node in document["nodes"]
        if node.get("name", "").startswith("LOD0_") and "mesh" in node and "skin" in node
    )
    joint_names = [
        document["nodes"][node_index].get("name", "")
        for node_index in document["skins"][lod0["skin"]]["joints"]
    ]
    sums: dict[str, list[float]] = defaultdict(lambda: [0.0, 0.0, 0.0, 0.0])
    for primitive in document["meshes"][lod0["mesh"]]["primitives"]:
        attributes = primitive["attributes"]
        if not all(name in attributes for name in ("POSITION", "JOINTS_0", "WEIGHTS_0")):
            continue
        positions = _accessor(document, binary, attributes["POSITION"])
        joints = _accessor(document, binary, attributes["JOINTS_0"])
        weights = _accessor(document, binary, attributes["WEIGHTS_0"])
        for position, vertex_joints, vertex_weights in zip(positions, joints, weights):
            for joint_index, weight in zip(vertex_joints, vertex_weights):
                if weight < minimum_weight:
                    continue
                name = joint_names[int(joint_index)]
                if name not in LIMB_GROUPS:
                    continue
                sample = sums[name]
                sample[0] += position[0] * weight
                sample[1] += position[1] * weight
                sample[2] += position[2] * weight
                sample[3] += weight
    missing = sorted(set(LIMB_GROUPS) - sums.keys())
    if missing:
        raise RuntimeError(f"{path.name} lacks weighted limb samples: {missing}")
    return {
        name: (sample[0] / sample[3], sample[1] / sample[3], sample[2] / sample[3])
        for name, sample in sums.items()
    }


def sample_lod0_extras(path: Path) -> dict:
    """Return exported final-mesh validation metadata for transition regressions."""
    document, _binary = _glb_chunks(path)
    lod0 = next(
        node for node in document["nodes"]
        if node.get("name", "").startswith("LOD0_") and "mesh" in node
    )
    return dict(lod0.get("extras", {}))


def sample_weighted_hoof_capsule_bounds(
    path: Path,
    minimum_weight: float = 0.35,
    height_band_m: float = 0.13,
) -> dict[str, dict[str, float]]:
    """Measure real lower hoof bands from source-derived skin vertices."""
    document, binary = _glb_chunks(path)
    lod0 = next(
        node for node in document["nodes"]
        if node.get("name", "").startswith("LOD0_") and "mesh" in node and "skin" in node
    )
    joint_names = [
        document["nodes"][node_index].get("name", "")
        for node_index in document["skins"][lod0["skin"]]["joints"]
    ]
    by_group: dict[str, list[tuple[float, float, float]]] = {
        group_name: [] for group_name in PHYSICAL_HOOF_GROUPS.values()
    }
    for primitive in document["meshes"][lod0["mesh"]]["primitives"]:
        attributes = primitive["attributes"]
        if not all(name in attributes for name in ("POSITION", "JOINTS_0", "WEIGHTS_0")):
            continue
        positions = _accessor(document, binary, attributes["POSITION"])
        joints = _accessor(document, binary, attributes["JOINTS_0"])
        weights = _accessor(document, binary, attributes["WEIGHTS_0"])
        for position, vertex_joints, vertex_weights in zip(positions, joints, weights):
            for joint_index, weight in zip(vertex_joints, vertex_weights):
                name = joint_names[int(joint_index)]
                if name in by_group and weight >= minimum_weight:
                    by_group[name].append(position)
    result: dict[str, dict[str, float]] = {}
    for physical_name, group_name in PHYSICAL_HOOF_GROUPS.items():
        points = by_group[group_name]
        if len(points) < 12:
            raise RuntimeError(f"{path.name} lacks weighted hoof sample {group_name}")
        low = min(point[1] for point in points)
        capsule = [point for point in points if point[1] <= low + height_band_m]
        result[physical_name] = {
            "width_x": max(point[0] for point in capsule) - min(point[0] for point in capsule),
            "height_y": max(point[1] for point in capsule) - min(point[1] for point in capsule),
            "length_z": max(point[2] for point in capsule) - min(point[2] for point in capsule),
            "vertex_samples": len(capsule),
        }
    return result


def physical_pair_diagnostics(
    centroids: dict[str, tuple[float, float, float]],
) -> dict[str, dict[str, float]]:
    """Summarize real pair separation, joint-height drift and longitudinal twist."""
    return {
        label: {
            "lateral_separation": centroids[right][0] - centroids[left][0],
            "joint_height_delta": abs(centroids[left][1] - centroids[right][1]),
            "longitudinal_delta": abs(centroids[left][2] - centroids[right][2]),
        }
        for label, left, right in PHYSICAL_LIMB_PAIRS
    }


def physical_chain_longitudinal_diagnostics(
    centroids: dict[str, tuple[float, float, float]],
) -> dict[str, float]:
    """Report measured Blender-Y chain centres from glTF's inverted Z axis."""
    fore_names = ("Bone_L", "Bone_L.001", "Bone_L.002", "Bone_R", "Bone_R.001", "Bone_R.002")
    hind_names = (
        "Bone_R.003", "Bone_R.004", "Bone_R.005",
        "Bone_L.003", "Bone_L.004", "Bone_L.005",
    )
    fore_y = sum(-centroids[name][2] for name in fore_names) / len(fore_names)
    hind_y = sum(-centroids[name][2] for name in hind_names) / len(hind_names)
    return {
        "fore_centre_blender_y": fore_y,
        "hind_centre_blender_y": hind_y,
        "hind_minus_fore_blender_y": hind_y - fore_y,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--mount", choices=("alder_courser", "grey_destrier"), default="alder_courser")
    arguments = parser.parse_args()
    root = arguments.root.resolve()
    glb = root / "assets/animals" / f"{arguments.mount}.glb"
    centroids = sample_lod0_joint_centroids(glb)
    extras = sample_lod0_extras(glb)
    print(json.dumps({
        "source_blend": SOURCE_MANIFEST_FILE,
        "source_blend_sha256": validate_source_blend_record(root),
        "sampled_derivative": str(glb.relative_to(root)),
        "sampled_derivative_sha256": sha256(glb),
        "minimum_weight": 0.20,
        "joint_centroids_gltf": centroids,
        "lod0_validation_extras": extras,
        "physical_pair_diagnostics_gltf": physical_pair_diagnostics(centroids),
        "physical_chain_longitudinal_diagnostics": physical_chain_longitudinal_diagnostics(centroids),
        "weighted_hoof_capsule_bounds_gltf": sample_weighted_hoof_capsule_bounds(glb),
    }, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
