#!/usr/bin/env python3
"""Rebuild Aldoria's asset manifest from the files that actually ship.

The file is intentionally deterministic: it contains no timestamps and records
are sorted by their runtime path.  It does not download or modify art.  Run it
after any Blender export so checksums always describe the current build.
"""

from __future__ import annotations

import hashlib
import json
import re
import struct
from pathlib import Path
from typing import Any


ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "assets"
MANIFEST = ASSETS / "licenses" / "asset-manifest.json"
CC0_URL = "https://creativecommons.org/publicdomain/zero/1.0/"
POLY_HAVEN_LICENSE = "https://polyhaven.com/license"
MAKEHUMAN_LICENSE = "https://static.makehumancommunity.org/about/license.html"
MAKEHUMAN_CORE_AUTHOR = "Data Collection AB; Joel Palmius; Jonas Hauquier; Aldoria art pipeline"
MAKEHUMAN_CHARACTER_AUTHOR = (
    "Data Collection AB; Joel Palmius; Jonas Hauquier; WDG; Aldoria art pipeline"
)
MAKEHUMAN_VIKING_SOURCE = "https://static.makehumancommunity.org/assets/assetpacks/suits02.html"
MAKEHUMAN_VIKING_AUTHOR = "RehmanPolanski; MakeHuman Community; Aldoria art pipeline"

POLYHAVEN_EQUIPMENT = {
    "kite_shield": {
        "author": "Ulan Cabanilla",
        "page": "https://polyhaven.com/a/kite_shield",
        "bin_url": "https://dl.polyhaven.org/file/ph-assets/Models/gltf/4k/kite_shield/kite_shield.bin",
    },
    "antique_estoc": {
        "author": "James Ray Cock (texturing); Ulan Cabanilla (modeling)",
        "page": "https://polyhaven.com/a/antique_estoc",
        "bin_url": "https://dl.polyhaven.org/file/ph-assets/Models/gltf/8k/antique_estoc/antique_estoc.bin",
    },
}

POLY_HAVEN_AUTHORS = {
    "aerial_grass_rock": "Rob Tuytel",
    "cobblestone_floor_04": "Rob Tuytel",
    "dead_tree_trunk": "Rob Tuytel",
    "farmland_overcast": "Grzegorz Wronkowski",
    "fern_02": "Rico Cilliers (modeling); Rob Tuytel (scanning)",
    "fir_sapling_medium": "Rob Tuytel (photography); Rico Cilliers (modeling)",
    "forest_ground_04": "Rob Tuytel (photography and processing); Rico Cilliers (adjustment)",
    "muddy_tracks": "Amal Kumar",
    "old_stone_wall_02": "Charlotte Baglioni",
    "plastered_wall_03": "Rob Tuytel",
    "rock_moss_set_01": "Kless Gyzen",
    "thatch_roof_angled": "Dimitrios Savva (photography); Rob Tuytel (processing)",
    "tree_small_02": "Rico Cilliers",
    "tree_stump_01": "Rob Tuytel",
    "wood_planks": "Amal Kumar",
}

STRUCTURES = {
    "assets/structures/kingsmead_inn.glb": (
        "aldoria-original-kingsmead-inn",
        "Original Blender-authored Kingsmead inn with UVs, named PBR material slots, "
        "enterable layout, and independently simplified embedded LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/blacksmith_forge.glb": (
        "aldoria-original-blacksmith-forge",
        "Original Blender-authored blacksmith and forge with UVs, named PBR material slots, "
        "enterable layout, and independently simplified embedded LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/village_cottage.glb": (
        "aldoria-original-village-cottage",
        "Original Blender-authored village cottage with UVs, named PBR material slots, "
        "enterable layout, and independently simplified embedded LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/timber_stable.glb": (
        "aldoria-original-timber-stable",
        "Original Blender-authored timber stable with UVs, named PBR material slots, "
        "enterable layout, and independently simplified embedded LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/westmere_farmhouse.glb": (
        "aldoria-original-westmere-farmhouse",
        "Original Blender-authored farmhouse with UVs, named PBR material slots, "
        "enterable layout, and independently simplified embedded LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/weavers_house.glb": (
        "aldoria-original-weavers-house",
        "Original Blender-authored weaver's home with an asymmetric roofline, cloth-worker details, "
        "UVs, PBR material slots, and independently simplified embedded LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/riverside_millhouse.glb": (
        "aldoria-original-riverside-millhouse",
        "Original Blender-authored miller's dwelling with riverside trade details, UVs, PBR material "
        "slots, and independently simplified embedded LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/kingsmead_guard_house.glb": (
        "aldoria-original-kingsmead-guard-house",
        "Original Blender-authored defensive guard house with stone-and-timber detailing, UVs, PBR "
        "material slots, and independently simplified embedded LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/raised_granary.glb": (
        "aldoria-original-raised-granary",
        "Original Blender-authored raised grain store with structural timber detailing, UVs, PBR "
        "material slots, and independently simplified embedded LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/alderwood_north_lodge.glb": (
        "aldoria-original-alderwood-north-lodge",
        "Original Blender-authored woodland lodge with an irregular medieval silhouette, UVs, PBR "
        "material slots, and independently simplified embedded LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/mauds_cottage.glb": (
        "aldoria-original-mauds-cottage",
        "Dedicated steward cottage with archive bay, asymmetric dormer and LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/riverside_cottage.glb": (
        "aldoria-original-riverside-cottage",
        "Dedicated flood-plinth cottage with net shed, river porch and LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/chandlers_house.glb": (
        "aldoria-original-chandlers-house",
        "Dedicated wax workshop dwelling with ventilated work bay and LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/kingsmead_inn_interior.glb": (
        "aldoria-original-kingsmead-inn-interior",
        "Distinct authored inn taproom and service interior with independent LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/blacksmith_forge_interior.glb": (
        "aldoria-original-blacksmith-forge-interior",
        "Distinct authored forge workroom with independent LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/westmere_farmhouse_interior.glb": (
        "aldoria-original-westmere-farmhouse-interior",
        "Distinct authored farmhouse domestic and pantry interior with independent LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/timber_stable_interior.glb": (
        "aldoria-original-timber-stable-interior",
        "Distinct authored stable aisle, stalls and tack room with independent LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/mauds_cottage_interior.glb": (
        "aldoria-original-mauds-cottage-interior",
        "Distinct authored steward archive and living interior with independent LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/structures/kingsmead_village_dressing.glb": (
        "aldoria-original-kingsmead-village-dressing",
        "Authored world-space trade clutter and street occupation with independent LOD0/LOD1/LOD2 geometry.",
    ),
}

ORIGINAL_WORLD_MODELS = {
    "assets/landmarks/alderwatch_ruins.glb": (
        "aldoria-original-alderwatch-ruins", "res://tools/generate_original_structures.py",
        "Authored collapsed masonry, arch fragments and rubble with independent LOD0/LOD1/LOD2 geometry.",
    ),
    "assets/landmarks/alderwood_bandit_camp.glb": (
        "aldoria-original-alderwood-bandit-camp", "res://tools/generate_original_structures.py",
        "Authored worn tents, camp furniture and fire ring with independent LOD0/LOD1/LOD2 geometry.",
    ),
    **{
        f"assets/environment/aldoria_understory/{name}.glb": (
            f"aldoria-original-understory-{name}", "res://tools/generate_original_foliage.py",
            "Original curved PBR forest-floor foliage with wind weights and independent LOD0/LOD1/LOD2 geometry.",
        )
        for name in ("bracken_fan_a", "bracken_fan_b", "wood_fern", "nettle_clump")
    },
    **{
        f"assets/environment/alderwood_variants/{name}.glb": (
            f"aldoria-derived-tree-{name}", "res://tools/generate_forest_variants.py",
            "Silhouette and age derivative of a local CC0 tree source with preserved PBR materials, wind weights and LOD0/LOD1/LOD2 geometry.",
        )
        for name in ("fir_mature_a", "fir_mature_b", "alder_young_a", "alder_mature_a", "alder_mature_b")
    },
}

ORIGINAL_UNDERSTORY_TEXTURES = {
    "assets/environment/aldoria_understory/understory_diff.png": "original analytical foliage albedo and alpha",
    "assets/environment/aldoria_understory/understory_nor_gl.png": "original analytical foliage tangent-space normal map",
    "assets/environment/aldoria_understory/understory_rough.png": "original analytical foliage roughness map",
    "assets/environment/aldoria_understory/understory_alpha.png": "original serrated foliage opacity map",
}

CHARACTER_VARIANTS = (
    "player", "villager_maud", "villager_osric", "villager_elian",
    "villager_agnes", "villager_rowan", "villager_tomas", "villager_helena",
    "villager_bren", "villager_aelis", "villager_corin", "villager_mira",
    "villager_alden", "bandit",
)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_glb_json(path: Path) -> dict[str, Any]:
    data = path.read_bytes()
    if data[:4] != b"glTF":
        return {}
    offset = 12
    total = struct.unpack_from("<I", data, 8)[0]
    while offset + 8 <= total:
        length, kind = struct.unpack_from("<II", data, offset)
        offset += 8
        chunk = data[offset : offset + length]
        offset += length
        if kind == 0x4E4F534A:
            return json.loads(chunk.rstrip(b" \t\r\n\x00"))
    return {}


def clean_id(path: Path) -> str:
    return re.sub(r"[^a-z0-9]+", "-", path.stem.lower()).strip("-")


def record(
    path: Path,
    *,
    record_id: str,
    category: str,
    author: str,
    source: str,
    license_name: str,
    license_url: str,
    modifications: str,
    download_url: str | None = None,
    attribution: str | None = None,
    lods: list[str] | None = None,
    runtime_status: str | None = None,
) -> dict[str, Any]:
    relative = path.relative_to(ROOT).as_posix()
    item: dict[str, Any] = {
        "id": record_id,
        "category": category,
        "author": author,
        "source": source,
        "download_url": download_url or source,
        "license": license_name,
        "license_url": license_url,
        "file": relative,
        "sha256": sha256(path),
        "modifications": modifications,
    }
    if attribution:
        item["attribution"] = attribution
    if lods:
        item["lods"] = lods
    if runtime_status:
        item["runtime_status"] = runtime_status
    return item


def previous_download_urls() -> dict[str, str]:
    if not MANIFEST.exists():
        return {}
    try:
        data = json.loads(MANIFEST.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    return {
        str(item.get("file")): str(item.get("download_url"))
        for item in data.get("assets", [])
        if item.get("file") and str(item.get("download_url", "")).startswith("https://")
    }


def polyhaven_asset_id(path: Path) -> str | None:
    relative = path.relative_to(ASSETS).parts
    if len(relative) >= 2 and relative[0] == "materials":
        return relative[1]
    if len(relative) >= 2 and relative[0] == "environment":
        return relative[1]
    return None


def current_character_textures() -> set[str]:
    current: set[str] = set()
    for variant in CHARACTER_VARIANTS:
        path = ASSETS / "characters" / f"{variant}.glb"
        if not path.exists():
            continue
        for image in read_glb_json(path).get("images", []):
            name = str(image.get("name") or Path(str(image.get("uri", ""))).stem)
            if name:
                current.add(f"assets/characters/{variant}_{name}.png")
    return current


def add_original_assets(records: list[dict[str, Any]]) -> None:
    for relative, (record_id, modifications) in STRUCTURES.items():
        path = ROOT / relative
        if not path.exists():
            continue
        category = "generated-model"
        records.append(record(
            path,
            record_id=record_id,
            category=category,
            author="Aldoria original art pipeline",
            source="res://tools/generate_original_structures.py",
            download_url="res://tools/generate_original_structures.py",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=modifications,
            lods=["LOD0", "LOD1", "LOD2"],
        ))
    for relative, (record_id, generator, modifications) in ORIGINAL_WORLD_MODELS.items():
        path = ROOT / relative
        if not path.exists():
            continue
        records.append(record(
            path,
            record_id=record_id,
            category="generated-model",
            author="Aldoria original art pipeline",
            source=generator,
            download_url=generator,
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=modifications,
            lods=["LOD0", "LOD1", "LOD2"],
        ))
    for relative, modifications in ORIGINAL_UNDERSTORY_TEXTURES.items():
        path = ROOT / relative
        if not path.exists():
            continue
        records.append(record(
            path,
            record_id=f"aldoria-understory-texture-{clean_id(path)}",
            category="generated-texture",
            author="Aldoria original art pipeline",
            source="res://tools/generate_original_foliage.py",
            download_url="res://tools/generate_original_foliage.py",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=modifications,
        ))
    # Godot writes the GLB's embedded understory images beside each imported
    # model. They are required runtime dependencies, not disposable cache
    # files, so bind every extracted sidecar to the same original-art source.
    understory_root = ASSETS / "environment" / "aldoria_understory"
    shared_understory = set(ORIGINAL_UNDERSTORY_TEXTURES)
    for path in sorted(understory_root.glob("*.png")):
        relative = path.relative_to(ROOT).as_posix()
        if relative in shared_understory:
            continue
        records.append(record(
            path,
            record_id=f"aldoria-understory-runtime-texture-{clean_id(path)}",
            category="generated-texture",
            author="Aldoria original art pipeline",
            source="res://tools/generate_original_foliage.py",
            download_url="res://tools/generate_original_foliage.py",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=(
                "Godot-extracted runtime dependency from the current original Aldoria understory GLB; "
                "the exporter embeds and may repack the authored albedo/alpha, normal, or roughness map."
            ),
            runtime_status="referenced",
        ))


def add_quarantined_research(records: list[dict[str, Any]]) -> None:
    """Checksum-bind non-runtime candidate research retained under .gdignore."""
    quarantine = ROOT / "art-source/quarantine/horse_candidates/blendswap_28627"
    for path in sorted(item for item in quarantine.glob("*") if item.is_file()):
        records.append(record(
            path,
            record_id=f"aldoria-quarantined-horse-research-{clean_id(path)}-{path.suffix.lower().lstrip('.')}",
            category="source-research-metadata",
            author="Aldoria provenance research",
            source="https://blendswap.com/blend/28627",
            download_url="https://blendswap.com/blend/28627",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=(
                "Aldoria-authored provenance and rejection record only; no candidate binary was downloaded, "
                "accepted, imported, or used by the production game."
            ),
            attribution=(
                "Research references Horse by Tarnyloo and rig/setup by fdoss001 on BlendSwap; "
                "the unverified candidate remains quarantined and production-ineligible."
            ),
            runtime_status="quarantined-research-only",
        ))


def add_polyhaven_equipment_sources(records: list[dict[str, Any]]) -> None:
    source_root = ROOT / "art-source/external/polyhaven"
    for asset_id, metadata in POLYHAVEN_EQUIPMENT.items():
        asset_root = source_root / asset_id
        if not asset_root.exists():
            continue
        for path in sorted(item for item in asset_root.rglob("*") if item.is_file()):
            if path.suffix.lower() == ".gltf":
                category = "source-model"
                download_url = (
                    f"https://dl.polyhaven.org/file/ph-assets/Models/gltf/1k/"
                    f"{asset_id}/{asset_id}_1k.gltf"
                )
                modifications = (
                    "Official Poly Haven 1K glTF retained under art-source/.gdignore. The Aldoria Blender "
                    "exporter fits its pivot, axis and scale, bone-parents it to the player, embeds its PBR "
                    "materials in player.glb, and derives independent LOD1/LOD2 meshes from the original LOD0."
                )
            elif path.suffix.lower() == ".bin":
                category = "source-model-dependency"
                download_url = str(metadata["bin_url"])
                modifications = "Unmodified official geometry dependency of the retained Poly Haven 1K glTF."
            else:
                category = "source-texture"
                download_url = (
                    f"https://dl.polyhaven.org/file/ph-assets/Models/jpg/1k/"
                    f"{asset_id}/{path.name}"
                )
                modifications = (
                    "Unmodified official Poly Haven 1K PBR source texture retained for deterministic player "
                    "equipment export; the runtime copy is embedded in player.glb."
                )
            records.append(record(
                path,
                record_id=f"polyhaven-equipment-{asset_id}-{clean_id(path)}-{path.suffix.lower().lstrip('.')}",
                category=category,
                author=str(metadata["author"]),
                source=str(metadata["page"]),
                download_url=download_url,
                license_name="CC0-1.0",
                license_url=POLY_HAVEN_LICENSE,
                modifications=modifications,
                attribution=f"{asset_id} by {metadata['author']}, Poly Haven, CC0.",
                runtime_status="source-only",
            ))


def add_character_assets(records: list[dict[str, Any]]) -> None:
    for variant in CHARACTER_VARIANTS:
        path = ASSETS / "characters" / f"{variant}.glb"
        if not path.exists():
            continue
        modifications = (
            "Generated from MPFB 2 and the official MakeHuman system-assets pack. The player keeps the "
            "RehmanPolanski CC0 Viking clothing and receives a photographed-skin PBR finish with derived "
            "micro-normal and roughness response, tuned CC0 eyes, a complete shaven-head silhouette with the "
            "bundled alpha-card hair excluded from the runtime mesh, and garment relief, "
            "and two official Poly Haven CC0 "
            "PBR equipment assets: antique_estoc and kite_shield. Their original 1K normal and ARM maps are "
            "retained; the estoc keeps its diffuse, while the shield's painted diffuse is replaced by a clean "
            "derived weathered-oak albedo. Their pivots/scale/axis are fitted to the rig, the estoc is guard-aligned "
            "and blade-down at rest, and the shield is forearm mounted. Skinning, 23 semantic animations including "
            "DrawSword/SheathSword, guarded CombatIdle/CombatWalk, and original gait-specific "
            "RideIdle/RideWalk/RideTrot/RideGallop saddle motion, smooth "
            "normals, grounding, bundled CC0 MakeHuman hand-proportion targets, and embedded independently "
            "simplified LOD0/LOD1/LOD2 geometry are preserved. "
            "No Female Warrior mesh or paid marketplace asset is used."
            if variant == "player" else
            "Generated from MPFB 2 and the official MakeHuman system-assets pack as one dedicated named-resident "
            "GLB; deterministic body and face profiles, a distinct complete source signature, UV/skin-weight-"
            "preserving Viking tunic silhouette shaping, a resident-specific modeled role layer, skinning, 16 semantic "
            "animations with differentiated relaxed poses, smooth normals, grounding, and embedded independently "
            "simplified LOD0/LOD1/LOD2 geometry were authored or processed by the Aldoria Blender pipeline. "
            "No Female Warrior mesh or paid marketplace asset is used."
        )
        records.append(record(
            path,
            record_id=f"aldoria-mpfb-{variant}",
            category="generated-model",
            author=(
                MAKEHUMAN_CHARACTER_AUTHOR + "; James Ray Cock; Ulan Cabanilla"
                if variant == "player" else MAKEHUMAN_CHARACTER_AUTHOR
            ),
            source=MAKEHUMAN_LICENSE,
            download_url="res://tools/export_mpfb_characters.py",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=modifications,
            attribution=(
                "MakeHuman/MPFB and RehmanPolanski Viking graphical assets, CC0; antique_estoc by James Ray "
                "Cock and Ulan Cabanilla, Poly Haven, CC0; kite_shield by Ulan Cabanilla, Poly Haven, CC0; "
                "Aldoria modifications are dedicated to CC0."
                if variant == "player" else
                "MakeHuman/MPFB graphical assets are CC0; Aldoria modifications are dedicated to CC0."
            ),
            lods=["LOD0", "LOD1", "LOD2"],
        ))

    used_textures = current_character_textures()
    character_texture_paths = (
        path for path in (ASSETS / "characters").iterdir()
        if path.is_file() and path.suffix.lower() in {".png", ".jpg", ".jpeg"}
    )
    for path in sorted(character_texture_paths):
        relative = path.relative_to(ROOT).as_posix()
        lowered_name = path.name.lower()
        download_url = "res://tools/export_mpfb_characters.py"
        polyhaven_equipment_id = next((asset_id for asset_id in POLYHAVEN_EQUIPMENT
                                       if asset_id in lowered_name), None)
        is_shield = "shield_oak_" in lowered_name
        is_exported_skin_atlas = (
            relative in used_textures and "skinned" in lowered_name and
            "diffuse" in lowered_name
        )
        is_skin_derivative = is_exported_skin_atlas or any(token in lowered_name for token in (
            "weathered_skin_diffuse", "skin_micro_normal", "skin_roughness",
        ))
        is_hair_derivative = any(token in lowered_name for token in (
            "hair_strands_diffuse", "hair_strand_normal",
        ))
        is_authored_wool = any(token in lowered_name for token in (
            "dyed_wool_woven_normal", "undyed_wool_woven_normal",
        ))
        is_tunic = "mycenaean_tunic" in lowered_name
        is_viking = any(token in lowered_name for token in (
            "viking", "tunic_viking", "pantsviking", "bootsviking",
        ))
        if polyhaven_equipment_id:
            metadata = POLYHAVEN_EQUIPMENT[polyhaven_equipment_id]
            author = str(metadata["author"])
            source = str(metadata["page"])
            source_filename = path.name.removeprefix("player_")
            if "weathered_oak" in lowered_name:
                author = f"{author}; Aldoria art pipeline"
                download_url = "res://tools/export_mpfb_characters.py"
                modifications = (
                    "Runtime albedo procedurally derived from the official Poly Haven kite_shield CC0 diffuse. "
                    "The rejected red/white paint is removed and replaced with subdued aged-oak planks while "
                    "the source mesh, UVs, normal map and ARM material remain unchanged."
                )
            else:
                download_url = (
                    "https://dl.polyhaven.org/file/ph-assets/Models/jpg/1k/"
                    f"{polyhaven_equipment_id}/{source_filename}"
                )
                modifications = (
                    "Godot-extracted runtime PBR dependency embedded by the Aldoria player exporter from the "
                    f"official Poly Haven 1K {polyhaven_equipment_id} CC0 source."
                ) if relative in used_textures else (
                    f"Unused retained extraction from an earlier {polyhaven_equipment_id} player import."
                )
        elif is_shield:
            author = "Aldoria original art pipeline"
            source = "res://tools/export_mpfb_characters.py"
            if "oak_normal" in lowered_name:
                modifications = (
                    "Original procedurally authored shield normal map derived from Aldoria's aged-oak height field."
                )
            elif "oak_roughness" in lowered_name:
                modifications = (
                    "Original procedurally authored shield roughness map describing plank seams, knots and worn grain."
                )
            else:
                modifications = (
                    "Original procedurally authored aged-oak albedo with vertical planks, restrained grain, knots and wear."
                )
        elif is_viking:
            author = MAKEHUMAN_VIKING_AUTHOR
            source = MAKEHUMAN_VIKING_SOURCE
            if "micro_normal" in lowered_name:
                modifications = (
                    "Runtime micro-normal procedurally derived by the Aldoria exporter from the current "
                    "CC0 RehmanPolanski Viking garment albedo; source seams, mail and weave remain the "
                    "dominant relief signal and no third-party texture is introduced."
                )
            else:
                modifications = (
                    "Godot-extracted runtime dependency from the RehmanPolanski Viking clothing set; "
                    "the Aldoria export repacks the explicitly CC0 source image and applies a restrained "
                    "shadow-detail lift for its rigged player GLB."
                ) if relative in used_textures else (
                    "Unused retained extraction from an earlier RehmanPolanski Viking clothing export."
                )
        elif is_skin_derivative:
            author = MAKEHUMAN_CORE_AUTHOR
            source = MAKEHUMAN_LICENSE
            if "skin_micro_normal" in lowered_name:
                modifications = (
                    "Runtime micro-normal derived from the current CC0 MakeHuman skin atlas by the Aldoria exporter; "
                    "it retains source facial detail and adds no third-party identity data."
                )
            elif "skin_roughness" in lowered_name:
                modifications = (
                    "Runtime roughness map derived from the current CC0 MakeHuman skin atlas by the Aldoria exporter "
                    "to remove the former uniform plastic response."
                )
            else:
                modifications = (
                    "Runtime albedo derived from the current CC0 MakeHuman skin atlas with restrained exposure, "
                    "warmth and high-pass detail recovery for the Godot Forward+ close camera."
                )
        elif is_hair_derivative:
            author = MAKEHUMAN_CORE_AUTHOR
            source = MAKEHUMAN_LICENSE
            modifications = (
                "Runtime strand normal derived from the current CC0 MakeHuman hair texture to preserve "
                "strand breakup under soft and directional light."
                if "hair_strand_normal" in lowered_name else
                "Runtime strand albedo derived from the current CC0 MakeHuman hair texture with a restrained "
                "chestnut value remap so the source detail remains legible in Godot."
            )
        elif is_authored_wool:
            author = "Aldoria original art pipeline"
            source = "res://tools/export_mpfb_characters.py"
            modifications = (
                "Original procedural woven micro-normal authored for the modeled wool collar, mantle, or cloak; "
                "it adds no third-party texture data and is dedicated to CC0."
            )
        else:
            author = (
                "WDG; Aldoria art pipeline"
                if is_tunic else MAKEHUMAN_CORE_AUTHOR
            )
            source = MAKEHUMAN_LICENSE
            if relative in used_textures:
                modifications = (
                    "Godot-extracted runtime dependency from the current MPFB/MakeHuman-derived GLB; "
                    "the Aldoria export may tint, repack, or rename the CC0 source image."
                )
            else:
                modifications = (
                    "Unreferenced MakeHuman-origin extraction retained from an earlier MPFB character pass; "
                    "not referenced by the current runtime GLBs."
                )
        records.append(record(
            path,
            record_id=f"aldoria-character-texture-{clean_id(path)}",
            category="generated-texture" if relative in used_textures else "source-texture-archive",
            author=author,
            source=source,
            download_url=download_url,
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=modifications,
            attribution=(
                f"{polyhaven_equipment_id} by {POLYHAVEN_EQUIPMENT[polyhaven_equipment_id]['author']}, "
                "Poly Haven, CC0."
                if polyhaven_equipment_id else (
                    "Aldoria original procedural equipment texture, CC0."
                    if is_shield else (
                        "RehmanPolanski Viking clothing, MakeHuman Community, CC0."
                        if is_viking else (
                            "Aldoria original procedural wool texture, CC0."
                            if is_authored_wool else "MakeHuman/MPFB graphical asset, CC0."
                        )
                    )
                )
            ),
            runtime_status="referenced" if relative in used_textures else "unused-retained",
        ))


def add_obsolete_character_archive(records: list[dict[str, Any]]) -> None:
    archive = ROOT / "art-source/archive/obsolete-character-clones"
    if not archive.exists():
        return
    for path in sorted(item for item in archive.iterdir() if item.is_file()):
        is_model = path.suffix.lower() == ".glb"
        records.append(record(
            path,
            record_id=f"aldoria-obsolete-character-clone-{clean_id(path)}",
            category="source-model-archive" if is_model else "source-import-metadata-archive",
            author=MAKEHUMAN_CHARACTER_AUTHOR,
            source=MAKEHUMAN_LICENSE,
            download_url="res://tools/export_mpfb_characters.py",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=(
                "Obsolete generic MPFB villager clone retained outside the runtime asset tree for reversible "
                "historical reference after dedicated named-resident GLBs replaced it."
                if is_model else
                "Godot import metadata retained beside its obsolete generic MPFB source GLB for reversible "
                "historical reference; it is excluded from runtime imports."
            ),
            attribution="MakeHuman/MPFB graphical assets are CC0; Aldoria modifications are dedicated to CC0.",
            runtime_status="obsolete-archived",
        ))


def add_obsolete_runtime_archives(records: list[dict[str, Any]]) -> None:
    """Record rejected runtime derivatives after their reversible source-only move."""
    archives = (
        (
            ROOT / "art-source/archive/obsolete-horse-runtime",
            "aldoria-obsolete-horse-runtime",
            "Lyndon Daniels; ChadM; Aldoria art pipeline",
            "https://opengameart.org/content/rigged-horse",
            "Rigged Horse by Lyndon Daniels and ChadM, OpenGameArt, CC0; modified by Aldoria.",
            "Rejected shared/tinted horse runtime derivative archived outside Godot's runtime tree after two dedicated mounts replaced it.",
        ),
        (
            ROOT / "art-source/archive/obsolete-shared-interior",
            "aldoria-obsolete-shared-interior",
            "Aldoria original art pipeline",
            "res://tools/generate_original_structures.py",
            "Aldoria original art pipeline, CC0.",
            "Rejected shared interior kit archived outside Godot's runtime tree after five dedicated interiors replaced it.",
        ),
    )
    for archive, record_prefix, author, source, attribution, description in archives:
        if not archive.exists():
            continue
        for path in sorted(item for item in archive.iterdir() if item.is_file()):
            records.append(record(
                path,
                record_id=f"{record_prefix}-{clean_id(path)}",
                category=(
                    "source-import-metadata-archive" if path.suffix.lower() == ".import"
                    else "source-model-archive" if path.suffix.lower() == ".glb"
                    else "source-texture-archive"
                ),
                author=author,
                source=source,
                download_url=source,
                license_name="CC0-1.0",
                license_url=CC0_URL,
                modifications=description,
                attribution=attribution,
                runtime_status="obsolete-archived",
            ))


def add_horse_assets(records: list[dict[str, Any]]) -> None:
    source_path = ROOT / "art-source/external/riggedHorse.blend"
    if source_path.exists():
        records.append(record(
            source_path,
            record_id="opengameart-rigged-horse-source",
            category="source-model",
            author="Lyndon Daniels; rigged and submitted by ChadM",
            source="https://opengameart.org/content/rigged-horse",
            download_url="https://opengameart.org/sites/default/files/riggedHorse.blend",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications="Original CC0 Blender source retained under art-source/.gdignore and excluded from Godot imports.",
            attribution="Rigged Horse by Lyndon Daniels and ChadM, OpenGameArt, CC0.",
            runtime_status="source-only",
        ))
    for mount_id, identity in (
        ("alder_courser", "lean seal-bay courser"),
        ("grey_destrier", "heavy dapple-grey destrier"),
    ):
        horse = ASSETS / "animals" / f"{mount_id}.glb"
        if not horse.exists():
            continue
        records.append(record(
            horse,
            record_id=f"aldoria-cc0-{mount_id}-runtime",
            category="generated-model",
            author="Lyndon Daniels; ChadM; Aldoria art pipeline",
            source="https://opengameart.org/content/rigged-horse",
            download_url="res://tools/export_horse.py",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=(
                f"Materially distinct {identity} derivative retaining the continuous native CC0 skinned body and "
                "its smooth deformation weights, with direct regional anatomy/proportion revision, non-destructive "
                "silhouette subdivision, original eye, mane and tail geometry retained and conformed to the revised body, "
                "with a visible alpha strand overlay and dedicated 2K coat albedo/normal/roughness set, measured-back "
                "minimal curved saddle/pad deliberately seated into the rest back, unstable visible head tack and "
                "hanging supports suppressed, horse-specific invisible rider/contact/dismount/collision markers, "
                "four stride-authored locomotion animations, grounding, and "
                "independent LOD0/LOD1/LOD2 geometry."
            ),
            attribution="Rigged Horse by Lyndon Daniels and ChadM, OpenGameArt, CC0; modified by Aldoria.",
            lods=["LOD0", "LOD1", "LOD2"],
        ))
    for path in sorted((ASSETS / "animals" / "textures").glob("*.png")):
        mount_id = "alder_courser" if path.name.startswith("alder_courser_") else "grey_destrier"
        map_kind = next((token for token in ("albedo", "normal", "roughness") if token in path.stem), "pbr")
        records.append(record(
            path,
            record_id=f"aldoria-{mount_id}-coat-{map_kind}-2k",
            category="generated-texture",
            author="Aldoria original art pipeline",
            source="res://tools/export_horse.py",
            download_url="res://tools/export_horse.py",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=(
                f"Original 2048x2048 {map_kind} map generated for the materially distinct {mount_id} coat; "
                "used with the dedicated runtime GLB and never as a runtime tint substitute."
            ),
        ))
    for path in sorted((ASSETS / "animals").glob("*.png")):
        mount_id = next(
            (candidate for candidate in ("alder_courser", "grey_destrier") if path.name.startswith(f"{candidate}_{candidate}_")),
            None,
        )
        if mount_id is None:
            continue
        map_kind = next((token for token in ("albedo", "normal", "roughness", "hair") if token in path.stem), "embedded")
        records.append(record(
            path,
            record_id=f"aldoria-{mount_id.replace('_', '-')}-godot-sidecar-{map_kind}",
            category="generated-texture",
            author="Aldoria original art pipeline",
            source="res://tools/export_horse.py",
            download_url="res://tools/sync_horse_glb_sidecars.py",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications=(
                "Godot UID-bound runtime sidecar restored byte-for-byte from the current horse GLB's embedded "
                "original albedo, normal, roughness, or procedural groom image; required for deterministic import."
            ),
            runtime_status="referenced",
        ))
    # Keep an explicit record while the renderer lane has not yet produced both
    # replacements. These files must be removed after the new GLBs import; they
    # are not accepted as either horse's production identity.
    legacy_model = ASSETS / "animals" / "horse.glb"
    if legacy_model.exists():
        records.append(record(
            legacy_model,
            record_id="aldoria-obsolete-shared-horse-runtime",
            category="source-model-archive",
            author="Lyndon Daniels; ChadM; Aldoria art pipeline",
            source="https://opengameart.org/content/rigged-horse",
            download_url="res://tools/export_horse.py",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications="Obsolete shared/tinted horse derivative retained only until both dedicated mounts export successfully.",
            attribution="Rigged Horse by Lyndon Daniels and ChadM, OpenGameArt, CC0; modified by Aldoria.",
            runtime_status="obsolete-awaiting-removal",
        ))
    for path in sorted((ASSETS / "animals").glob("*.png")):
        if any(path.name.startswith(f"{mount_id}_{mount_id}_") for mount_id in ("alder_courser", "grey_destrier")):
            continue
        records.append(record(
            path,
            record_id=f"aldoria-obsolete-horse-texture-{clean_id(path)}",
            category="source-texture-archive",
            author="Aldoria original art pipeline",
            source="res://tools/export_horse.py",
            download_url="res://tools/export_horse.py",
            license_name="CC0-1.0",
            license_url=CC0_URL,
            modifications="Obsolete 512px shared fibre texture retained only until both dedicated 2K coat sets export successfully.",
            runtime_status="obsolete-awaiting-removal",
        ))


def add_polyhaven_assets(records: list[dict[str, Any]], downloads: dict[str, str]) -> None:
    for base in (ASSETS / "materials", ASSETS / "environment"):
        if not base.exists():
            continue
        for path in sorted(item for item in base.rglob("*") if item.is_file() and item.suffix != ".import"):
            asset_id = polyhaven_asset_id(path)
            if asset_id in {"aldoria_understory", "alderwood_variants"}:
                continue
            if not asset_id or asset_id not in POLY_HAVEN_AUTHORS:
                raise RuntimeError(f"No exact Poly Haven provenance mapping for {path.relative_to(ROOT)}")
            relative = path.relative_to(ROOT).as_posix()
            source = f"https://polyhaven.com/a/{asset_id}"
            is_runtime_model = path.name.endswith("_runtime.glb")
            is_raw_model = path.suffix == ".gltf"
            is_model_dependency = path.suffix == ".bin" or (
                "textures" in path.parts and base.name == "environment"
            )
            is_runtime_dependency = "_runtime_" in path.name
            has_runtime_derivative = (
                ASSETS / "environment" / asset_id / f"{asset_id}_runtime.glb"
            ).exists()
            if is_runtime_model:
                category = "generated-model"
                if asset_id == "fir_sapling_medium":
                    generator = "res://tools/optimize_fir_asset.py"
                elif asset_id == "tree_small_02":
                    generator = "res://tools/optimize_tree_asset.py"
                else:
                    generator = "res://tools/optimize_environment_assets.py"
                modifications = "Blender-optimized runtime derivative with independently simplified embedded LOD0/LOD1/LOD2 geometry and preserved CC0 PBR material assignments."
                lods = ["LOD0", "LOD1", "LOD2"]
                download_url = generator
            elif is_runtime_dependency:
                category = "generated-texture"
                if asset_id == "fir_sapling_medium":
                    generator = "res://tools/optimize_fir_asset.py"
                elif asset_id == "tree_small_02":
                    generator = "res://tools/optimize_tree_asset.py"
                else:
                    generator = "res://tools/optimize_environment_assets.py"
                if path.name.endswith("_diff_1k.png") and asset_id in {
                    "fir_sapling_medium", "tree_small_02", "fern_02",
                }:
                    generator = "res://tools/repack_foliage_alpha.py"
                    modifications = (
                        "Runtime diffuse extracted from the optimized CC0 Poly Haven derivative and "
                        "deterministically repacked with the official separate 1K Poly Haven alpha map."
                    )
                else:
                    modifications = (
                        "Runtime texture dependency extracted from the optimized CC0 Poly Haven derivative; "
                        "lossless compression may be applied."
                    )
                lods = None
                download_url = generator
            elif is_raw_model:
                category = "source-model" if has_runtime_derivative else "environment-model"
                modifications = (
                    "Original Poly Haven 1K glTF retained as source; runtime uses the sibling optimized *_runtime.glb."
                    if has_runtime_derivative else
                    "Original Poly Haven 1K glTF currently instantiated at runtime; no optimized sibling exists yet."
                )
                lods = None
                download_url = downloads.get(relative, source)
            elif is_model_dependency:
                category = "source-model-dependency" if has_runtime_derivative else "environment-model-dependency"
                modifications = (
                    "Unmodified dependency of the retained source-only Poly Haven 1K glTF."
                    if has_runtime_derivative else
                    "Unmodified dependency of the Poly Haven 1K glTF currently instantiated at runtime."
                )
                lods = None
                download_url = downloads.get(relative, source)
            elif path.suffix.lower() in {".hdr", ".exr"}:
                category = "hdri"
                modifications = "Original Poly Haven 2K HDRI used for physically based sky lighting and reflections."
                lods = None
                download_url = downloads.get(relative, source)
            else:
                category = "pbr-material"
                modifications = "Poly Haven CC0 PBR map downloaded at 1K/2K and imported with Godot VRAM compression; no visual redesign."
                lods = None
                download_url = downloads.get(relative, source)
            records.append(record(
                path,
                record_id=f"polyhaven-{asset_id}-{clean_id(path)}-{path.suffix.lower().lstrip('.')}",
                category=category,
                author=POLY_HAVEN_AUTHORS[asset_id],
                source=source,
                download_url=download_url,
                license_name="CC0-1.0",
                license_url=POLY_HAVEN_LICENSE,
                modifications=modifications,
                attribution=f"{asset_id} by {POLY_HAVEN_AUTHORS[asset_id]}, Poly Haven, CC0.",
                lods=lods,
                runtime_status="source-only" if category.startswith("source-") else "runtime",
            ))


def validate_coverage(records: list[dict[str, Any]]) -> None:
    covered = {item["file"] for item in records}
    excluded = {
        "assets/licenses/README.md",
        "assets/licenses/asset-manifest.json",
        "assets/ui/crest.svg",
    }
    shipping = {
        path.relative_to(ROOT).as_posix()
        for path in ASSETS.rglob("*")
        if path.is_file() and path.suffix != ".import" and path.name != ".DS_Store"
    } - excluded
    retained_source = {
        path.relative_to(ROOT).as_posix()
        for path in (ROOT / "art-source").rglob("*")
        if path.is_file() and path.relative_to(ROOT).as_posix() != "art-source/.gdignore"
    }
    missing = sorted((shipping | retained_source) - covered)
    duplicate_files = sorted({item["file"] for item in records if sum(other["file"] == item["file"] for other in records) > 1})
    duplicate_ids = sorted({item["id"] for item in records if sum(other["id"] == item["id"] for other in records) > 1})
    if missing or duplicate_files or duplicate_ids:
        raise RuntimeError(
            f"Manifest refresh is incomplete: missing={missing}, duplicate_files={duplicate_files}, duplicate_ids={duplicate_ids}"
        )


def main() -> None:
    downloads = previous_download_urls()
    records: list[dict[str, Any]] = []
    add_original_assets(records)
    add_polyhaven_equipment_sources(records)
    add_character_assets(records)
    add_obsolete_character_archive(records)
    add_obsolete_runtime_archives(records)
    add_quarantined_research(records)
    add_horse_assets(records)
    add_polyhaven_assets(records, downloads)
    validate_coverage(records)
    records.sort(key=lambda item: (item["file"], item["id"]))
    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST.write_text(json.dumps({
        "schema_version": 2,
        "policy": "Only original, CC0, CC-BY, or explicitly free commercial-use assets are accepted.",
        "generation": "Run tools/refresh_asset_manifest.py after every asset export; records are deterministic and checksum-bound.",
        "assets": records,
    }, indent=2) + "\n", encoding="utf-8")
    print(f"ALDORIA_MANIFEST_REFRESH_PASS ({len(records)} records)")


if __name__ == "__main__":
    main()
