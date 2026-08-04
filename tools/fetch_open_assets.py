#!/usr/bin/env python3
"""Fetch the exact CC0 Poly Haven files used by Aldoria and record provenance."""

from __future__ import annotations

import hashlib
import json
import os
import ssl
import urllib.parse
import urllib.request
from pathlib import Path

import certifi

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets"
MANIFEST_PATH = ASSETS / "licenses" / "asset-manifest.json"
API = "https://api.polyhaven.com/files/{asset_id}"
SSL_CONTEXT = ssl.create_default_context(cafile=certifi.where())
HEADERS = {"User-Agent": "AldoriaOpenAssetFetcher/1.0 (+https://polyhaven.com/license)"}

TEXTURES = [
    "aerial_grass_rock",
    "forest_ground_04",
    "muddy_tracks",
    "cobblestone_floor_04",
    "plastered_wall_03",
    "old_stone_wall_02",
    "wood_planks",
    "thatch_roof_angled",
]

MODELS = ["tree_small_02", "dead_tree_trunk", "tree_stump_01", "rock_moss_set_01", "fern_02"]

POLY_HAVEN_AUTHORS = {
    "aerial_grass_rock": "Rob Tuytel",
    "forest_ground_04": "Rob Tuytel (photography and processing); Rico Cilliers (adjustment)",
    "muddy_tracks": "Amal Kumar",
    "cobblestone_floor_04": "Rob Tuytel",
    "plastered_wall_03": "Rob Tuytel",
    "old_stone_wall_02": "Charlotte Baglioni",
    "wood_planks": "Amal Kumar",
    "thatch_roof_angled": "Dimitrios Savva (photography); Rob Tuytel (processing)",
    "tree_small_02": "Rico Cilliers",
    "dead_tree_trunk": "Rob Tuytel",
    "tree_stump_01": "Rob Tuytel",
    "rock_moss_set_01": "Kless Gyzen",
    "fern_02": "Rico Cilliers (modeling); Rob Tuytel (scanning)",
}

LOCAL_SOURCES = [
    {
        "id": "opengameart-rigged-horse-source",
        "category": "source-model",
        "author": "Lyndon Daniels; rigged and submitted by ChadM",
        "source": "https://opengameart.org/content/rigged-horse",
        "download_url": "https://opengameart.org/sites/default/files/riggedHorse.blend",
        "license": "CC0-1.0",
        "license_url": "https://creativecommons.org/publicdomain/zero/1.0/",
        "file": "art-source/external/riggedHorse.blend",
        "modifications": "Source retained outside Godot import; separately sculpted, textured, rigged, animated and exported by tools/export_horse.py as assets/animals/alder_courser.glb and assets/animals/grey_destrier.glb. The obsolete shared horse.glb is not a shipping runtime asset.",
        "attribution": "Rigged Horse by Lyndon Daniels and ChadM, OpenGameArt, CC0.",
    },
]


def read_json(url: str) -> dict:
    request = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(request, context=SSL_CONTEXT) as response:
        return json.load(response)


def download(url: str, destination: Path, expected_md5: str = "") -> bool:
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists() and (not expected_md5 or md5(destination) == expected_md5):
        return True
    temporary = destination.with_suffix(destination.suffix + ".part")
    print(f"download {url}\n      -> {destination.relative_to(ROOT)}", flush=True)
    request = urllib.request.Request(url, headers=HEADERS)
    try:
        with urllib.request.urlopen(request, context=SSL_CONTEXT) as response, temporary.open("wb") as output:
            while chunk := response.read(1024 * 1024):
                output.write(chunk)
    except Exception as exc:
        temporary.unlink(missing_ok=True)
        print(f"skip unavailable asset ({exc})", flush=True)
        return False
    if not temporary.exists():
        return False
    if expected_md5 and md5(temporary) != expected_md5:
        temporary.unlink(missing_ok=True)
        print(f"skip MD5 mismatch for {url}", flush=True)
        return False
    temporary.replace(destination)
    return True


def md5(path: Path) -> str:
    digest = hashlib.md5()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def choose_texture(files: dict, key: str) -> dict | None:
    value = files.get(key, {})
    for resolution in ("2k", "1k"):
        for extension in ("png", "jpg"):
            candidate = value.get(resolution, {}).get(extension)
            if candidate:
                return candidate
    return None


def add_record(
    records: list[dict],
    record_id: str,
    category: str,
    path: Path,
    url: str,
    canonical_asset_id: str,
) -> None:
    record = {
            "id": record_id,
            "category": category,
            "author": POLY_HAVEN_AUTHORS[canonical_asset_id],
            "source": f"https://polyhaven.com/a/{canonical_asset_id}",
            "download_url": url,
            "license": "CC0-1.0",
            "license_url": "https://polyhaven.com/license",
            "file": str(path.relative_to(ROOT)),
            "sha256": sha256(path),
            "modifications": "Imported and VRAM-compressed by Godot; no visual redesign.",
        }
    records.append(record)


def fetch_texture(asset_id: str, records: list[dict]) -> None:
    files = read_json(API.format(asset_id=asset_id))
    destination = ASSETS / "materials" / asset_id
    for role, candidates in {
        "diff": ["Diffuse", f"{asset_id}_diff", "diff"],
        "nor_gl": ["nor_gl", f"{asset_id}_nor_gl"],
        "rough": ["Rough", "rough_ao", f"{asset_id}_rough", "rough"],
    }.items():
        descriptor = None
        for candidate in candidates:
            descriptor = choose_texture(files, candidate)
            if descriptor:
                break
        if not descriptor:
            continue
        extension = Path(urllib.parse.urlparse(descriptor["url"]).path).suffix or ".png"
        path = destination / f"{role}{extension}"
        if download(descriptor["url"], path, descriptor.get("md5", "")):
            add_record(
                records,
                f"polyhaven-{asset_id}-{role}",
                "pbr-material",
                path,
                descriptor["url"],
                asset_id,
            )


def fetch_model(asset_id: str, records: list[dict]) -> None:
    files = read_json(API.format(asset_id=asset_id))
    descriptor = files["gltf"]["1k"]["gltf"]
    root = ASSETS / "environment" / asset_id
    gltf_path = root / f"{asset_id}.gltf"
    if download(descriptor["url"], gltf_path, descriptor.get("md5", "")):
        add_record(
            records,
            f"polyhaven-{asset_id}-gltf",
            "source-model",
            gltf_path,
            descriptor["url"],
            asset_id,
        )
    for relative, included in descriptor.get("include", {}).items():
        path = root / relative
        if download(included["url"], path, included.get("md5", "")):
            add_record(
                records,
                f"polyhaven-{asset_id}-{relative.replace('/', '-')}",
                "source-model-dependency",
                path,
                included["url"],
                asset_id,
            )


def main() -> None:
    records: list[dict] = []
    for asset_id in TEXTURES:
        fetch_texture(asset_id, records)
    for asset_id in MODELS:
        fetch_model(asset_id, records)
    for source in LOCAL_SOURCES:
        path = ROOT / source["file"]
        if path.exists():
            record = dict(source)
            record["sha256"] = sha256(path)
            records.append(record)
    # The downloader deliberately does not try to infer provenance for Blender
    # derivatives or Godot-extracted textures. The deterministic refresh tool
    # inventories the actual final files, canonicalizes Poly Haven page URLs,
    # and records the current MakeHuman/MPFB, horse, structure, and runtime LOD
    # lineage without reviving obsolete Female Warrior attribution.
    from repack_foliage_alpha import main as repack_foliage_alpha
    from refresh_asset_manifest import main as refresh_manifest

    repack_foliage_alpha()
    refresh_manifest()


if __name__ == "__main__":
    main()
