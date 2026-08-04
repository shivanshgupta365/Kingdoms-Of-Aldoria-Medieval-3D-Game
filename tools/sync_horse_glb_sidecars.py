#!/usr/bin/env python3
"""Restore Godot-required horse texture sidecars from embedded GLB images."""

from __future__ import annotations

import argparse
import hashlib
import json
import struct
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
ANIMAL_ROOT = ROOT / "assets/animals"
MOUNTS = ("alder_courser", "grey_destrier")
EXPECTED_IMAGE_SUFFIXES = {
    "coat_albedo", "coat_normal", "coat_roughness", "original_hair_strand_alpha",
}


def glb_chunks(path: Path) -> tuple[dict, bytes]:
    payload = path.read_bytes()
    magic, version, total = struct.unpack_from("<III", payload, 0)
    if magic != 0x46546C67 or version != 2 or total != len(payload):
        raise RuntimeError(f"invalid GLB header: {path}")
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
        raise RuntimeError(f"GLB lacks JSON or BIN chunk: {path}")
    return document, binary


def embedded_sidecars(mount: str) -> dict[Path, bytes]:
    document, binary = glb_chunks(ANIMAL_ROOT / f"{mount}.glb")
    resolved: dict[Path, bytes] = {}
    suffixes: set[str] = set()
    for image in document.get("images", []):
        name = str(image.get("name", ""))
        prefix = f"{mount}_"
        if not name.startswith(prefix):
            continue
        suffix = name.removeprefix(prefix)
        if suffix not in EXPECTED_IMAGE_SUFFIXES:
            continue
        if image.get("mimeType") != "image/png" or "bufferView" not in image or image.get("uri"):
            raise RuntimeError(f"{mount} image {name} is not an embedded PNG")
        view = document["bufferViews"][int(image["bufferView"])]
        start = int(view.get("byteOffset", 0))
        end = start + int(view["byteLength"])
        payload = binary[start:end]
        if not payload.startswith(b"\x89PNG\r\n\x1a\n"):
            raise RuntimeError(f"{mount} image {name} has an invalid PNG signature")
        resolved[ANIMAL_ROOT / f"{mount}_{name}.png"] = payload
        suffixes.add(suffix)
    if suffixes != EXPECTED_IMAGE_SUFFIXES:
        raise RuntimeError(f"{mount} embedded image contract differs: {sorted(suffixes)}")
    return resolved


def sync(check_only: bool) -> None:
    for mount in MOUNTS:
        for destination, payload in embedded_sidecars(mount).items():
            if check_only:
                if not destination.is_file() or destination.read_bytes() != payload:
                    raise RuntimeError(f"Godot horse texture sidecar differs or is missing: {destination}")
            else:
                destination.write_bytes(payload)
            print("HORSE_SIDECAR_OK", destination.relative_to(ROOT), hashlib.sha256(payload).hexdigest())


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    sync(args.check)


if __name__ == "__main__":
    main()
