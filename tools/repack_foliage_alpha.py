#!/usr/bin/env python3
"""Restore official Poly Haven alpha maps to runtime foliage sidecars.

Poly Haven's compact glTF packages keep foliage colour in JPEG files and publish
the cutout masks separately. Blender can preserve the material's alpha mode
while still exporting an RGB-only PNG, which makes every foliage card opaque.
This deterministic post-export step downloads the official CC0 1K masks and
re-packs them into the runtime diffuse PNGs used by Godot's foliage overrides.
"""

from __future__ import annotations

import hashlib
import os
import ssl
import urllib.request
from dataclasses import dataclass
from pathlib import Path

import certifi
from PIL import Image


ROOT = Path(__file__).resolve().parents[1]
SSL_CONTEXT = ssl.create_default_context(cafile=certifi.where())
HEADERS = {
    "User-Agent": "AldoriaFoliageAlphaRepacker/1.0 (+https://polyhaven.com/license)"
}


@dataclass(frozen=True)
class FoliageAlphaSpec:
    asset_id: str
    runtime_diffuse: str
    source_alpha: str
    alpha_url: str
    alpha_md5: str


FOLIAGE_ALPHA_SPECS = (
    FoliageAlphaSpec(
        asset_id="tree_small_02",
        runtime_diffuse=(
            "assets/environment/tree_small_02/"
            "tree_small_02_runtime_tree_small_02_leaves_diff_1k.png"
        ),
        source_alpha=(
            "assets/environment/tree_small_02/textures/"
            "tree_small_02_leaves_alpha_1k.png"
        ),
        alpha_url=(
            "https://dl.polyhaven.org/file/ph-assets/Models/png/1k/"
            "tree_small_02/tree_small_02_leaves_alpha_1k.png"
        ),
        alpha_md5="63199ba87a9e8928424bd8c3b8017bd0",
    ),
    FoliageAlphaSpec(
        asset_id="fir_sapling_medium",
        runtime_diffuse=(
            "assets/environment/fir_sapling_medium/"
            "fir_sapling_medium_runtime_fir_sapling_medium_twigs_diff_1k.png"
        ),
        source_alpha=(
            "assets/environment/fir_sapling_medium/textures/"
            "fir_sapling_medium_twigs_alpha_1k.png"
        ),
        alpha_url=(
            "https://dl.polyhaven.org/file/ph-assets/Models/png/1k/"
            "fir_sapling_medium/fir_sapling_medium_twigs_alpha_1k.png"
        ),
        alpha_md5="02ab808c8b2ff77ad9fdb2f92892db80",
    ),
    FoliageAlphaSpec(
        asset_id="fern_02",
        runtime_diffuse=(
            "assets/environment/fern_02/"
            "fern_02_runtime_fern_02_diff_1k.png"
        ),
        source_alpha="assets/environment/fern_02/textures/fern_02_alpha_1k.png",
        alpha_url=(
            "https://dl.polyhaven.org/file/ph-assets/Models/png/1k/"
            "fern_02/fern_02_alpha_1k.png"
        ),
        alpha_md5="1421e5e36946c23a7ddcc907de89025c",
    ),
)


def md5(path: Path) -> str:
    digest = hashlib.md5(usedforsecurity=False)
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def ensure_official_alpha(spec: FoliageAlphaSpec) -> Path:
    destination = ROOT / spec.source_alpha
    if destination.exists() and md5(destination) == spec.alpha_md5:
        return destination
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = destination.with_suffix(destination.suffix + ".download")
    request = urllib.request.Request(spec.alpha_url, headers=HEADERS)
    with urllib.request.urlopen(request, context=SSL_CONTEXT) as response:
        temporary.write_bytes(response.read())
    if md5(temporary) != spec.alpha_md5:
        temporary.unlink(missing_ok=True)
        raise RuntimeError(f"Official alpha checksum mismatch for {spec.asset_id}")
    os.replace(temporary, destination)
    return destination


def repack_runtime_diffuse(spec: FoliageAlphaSpec, alpha_path: Path) -> Path:
    diffuse_path = ROOT / spec.runtime_diffuse
    if not diffuse_path.exists():
        raise FileNotFoundError(diffuse_path)
    with Image.open(diffuse_path) as source_image:
        colour = source_image.convert("RGB")
    with Image.open(alpha_path) as source_alpha:
        alpha = source_alpha.convert("L")
    if colour.size != alpha.size:
        raise RuntimeError(
            f"Foliage colour/alpha size mismatch for {spec.asset_id}: "
            f"{colour.size} != {alpha.size}"
        )
    alpha_minimum, alpha_maximum = alpha.getextrema()
    if alpha_minimum > 8 or alpha_maximum < 247:
        raise RuntimeError(
            f"Foliage alpha lacks transparent/opaque range for {spec.asset_id}: "
            f"{alpha_minimum}..{alpha_maximum}"
        )
    opaque_pixels = sum(value >= 128 for value in alpha.get_flattened_data())
    coverage = opaque_pixels / float(alpha.width * alpha.height)
    if not 0.01 <= coverage <= 0.90:
        raise RuntimeError(
            f"Implausible foliage coverage for {spec.asset_id}: {coverage:.4f}"
        )
    red, green, blue = colour.split()
    rgba = Image.merge("RGBA", (red, green, blue, alpha))
    temporary = diffuse_path.with_suffix(".tmp.png")
    rgba.save(temporary, format="PNG", optimize=True, compress_level=9)
    os.replace(temporary, diffuse_path)
    return diffuse_path


def main() -> int:
    for spec in FOLIAGE_ALPHA_SPECS:
        alpha_path = ensure_official_alpha(spec)
        runtime_path = repack_runtime_diffuse(spec, alpha_path)
        with Image.open(runtime_path) as image:
            alpha_range = image.getchannel("A").getextrema()
        print(
            "ALDORIA_FOLIAGE_ALPHA_PASS "
            f"asset={spec.asset_id} mode=RGBA alpha={alpha_range[0]}..{alpha_range[1]} "
            f"sha256={sha256(runtime_path)}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
