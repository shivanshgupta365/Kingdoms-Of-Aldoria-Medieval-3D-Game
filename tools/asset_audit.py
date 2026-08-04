#!/usr/bin/env python3
"""Strict provenance, model-quality, scene-construction, and QA-evidence gate.

This audit deliberately checks the properties that a filename/manifest-only
audit misses: model orientation, rigging, animation, duplicate character files,
real LOD levels, visible procedural placeholder geometry, and acceptance-run
evidence. It is expected to fail until the realistic vertical slice is real.
"""

from __future__ import annotations

import base64
import hashlib
import json
import math
import plistlib
import re
import struct
import subprocess
import sys
from pathlib import Path
from typing import Any

from PIL import Image, ImageStat

from release_evidence import qa_gate_failures, structural_visual_failures


ROOT = Path(__file__).resolve().parents[1]
MANIFEST_PATH = ROOT / "assets/licenses/asset-manifest.json"
EVIDENCE_DIR = ROOT / "tests/evidence"
EXPORTED_APP = ROOT / "builds/Kingdoms of Aldoria.app"
EXPORTED_BINARY = EXPORTED_APP / "Contents/MacOS/Kingdoms of Aldoria"
EXPORTED_PACK = EXPORTED_APP / "Contents/Resources/Kingdoms of Aldoria.pck"
EXPORT_RUN = EVIDENCE_DIR / "export_run.json"
PERFORMANCE_RUN = EVIDENCE_DIR / "performance_run.json"
ALLOWED_LICENSES = {"CC0-1.0", "CC-BY-4.0", "CC-BY-SA-4.0", "CC-BY", "CC-BY-SA"}
CONTROL_FILES = {
    "assets/licenses/README.md",
    "assets/licenses/asset-manifest.json",
    "assets/ui/crest.svg",
}
ART_SOURCE_CONTROL_FILES = {"art-source/.gdignore"}
FORBIDDEN_WORDS = ("low-poly", "low_poly", "craftpix", "atlas-painted", "placeholder")
NPC_CHARACTER_VARIANTS = (
    "villager_maud", "villager_osric", "villager_elian", "villager_agnes",
    "villager_rowan", "villager_tomas", "villager_helena", "villager_bren",
    "villager_aelis", "villager_corin", "villager_mira", "villager_alden",
)
NPC_CHARACTER_FILES = tuple(f"assets/characters/{variant}.glb" for variant in NPC_CHARACTER_VARIANTS)
HORSE_MODEL_FILES = (
    "assets/animals/alder_courser.glb",
    "assets/animals/grey_destrier.glb",
)
HORSE_REQUIRED_MARKERS = (
    "RiderSeat", "ReinHand_L", "ReinHand_R", "StirrupFoot_L", "StirrupFoot_R",
    "Dismount_L", "Dismount_R", "Dismount_Rear", "CollisionBarrelFront",
    "CollisionBarrelRear", "CollisionTop", "CollisionBottom", "HorseMetadata",
)
HORSE_TEXTURE_FILES = tuple(
    f"assets/animals/textures/{mount_id}_coat_{map_kind}.png"
    for mount_id in ("alder_courser", "grey_destrier")
    for map_kind in ("albedo", "normal", "roughness")
)
REJECTED_RUNTIME_ASSETS = (
    "assets/animals/horse.glb",
    "assets/structures/medieval_interior_set.glb",
)
DISTINCT_INTERIOR_FILES = (
    "assets/structures/kingsmead_inn_interior.glb",
    "assets/structures/blacksmith_forge_interior.glb",
    "assets/structures/westmere_farmhouse_interior.glb",
    "assets/structures/timber_stable_interior.glb",
    "assets/structures/mauds_cottage_interior.glb",
)
DEDICATED_COTTAGE_FILES = (
    "assets/structures/mauds_cottage.glb",
    "assets/structures/riverside_cottage.glb",
    "assets/structures/chandlers_house.glb",
)
UNDERSTORY_MODEL_FILES = tuple(
    f"assets/environment/aldoria_understory/{name}.glb"
    for name in ("bracken_fan_a", "bracken_fan_b", "wood_fern", "nettle_clump")
)
UNDERSTORY_TEXTURE_FILES = tuple(
    f"assets/environment/aldoria_understory/understory_{suffix}.png"
    for suffix in ("diff", "nor_gl", "rough", "alpha")
)
FOREST_VARIANT_FILES = tuple(
    f"assets/environment/alderwood_variants/{name}.glb"
    for name in ("fir_mature_a", "fir_mature_b", "alder_young_a", "alder_mature_a", "alder_mature_b")
)
FOREST_LOD_MAX_RATIOS = {1: 0.55, 2: 0.24}
FOREST_VARIANT_MAX_BYTES = 16 * 1024 * 1024
FOREST_SHARED_PBR_SOURCES = {"fir": "fir_sapling_medium", "alder": "tree_small_02"}
FOREST_WIND_GREEN = {
    "fir_mature_a.glb": 0.66,
    "fir_mature_b.glb": 0.42,
    "alder_young_a.glb": 0.74,
    "alder_mature_a.glb": 0.60,
    "alder_mature_b.glb": 0.36,
}
AUTHORED_WORLD_FILES = (
    *DISTINCT_INTERIOR_FILES,
    *DEDICATED_COTTAGE_FILES,
    *UNDERSTORY_MODEL_FILES,
    *FOREST_VARIANT_FILES,
    "assets/structures/kingsmead_village_dressing.glb",
    "assets/landmarks/alderwatch_ruins.glb",
    "assets/landmarks/alderwood_bandit_camp.glb",
)
NPC_MODEL_RULE = {
    "min_skins": 1,
    "min_animations": 6,
    "upright": True,
    "animation_groups": (("idle",), ("walk",), ("run",), ("work",), ("sit",), ("sleep",), ("talk",)),
    "motion_degrees": {"walk": 15.0, "run": 24.0},
}
MODEL_RULES = {
    "assets/characters/player.glb": {
        "min_skins": 1,
        "min_animations": 23,
        "upright": True,
        "animation_groups": (("idle",), ("walk",), ("run", "sprint"), ("crouch",), ("jump",), ("dodge", "roll"), ("attack", "strike"), ("block", "guard")),
        "exact_animations": (
            "RideIdle", "RideWalk", "RideTrot", "RideGallop",
            "DrawSword", "SheathSword", "CombatIdle", "CombatWalk",
        ),
        "forbidden_exact_animations": ("Sit",),
        "motion_degrees": {
            "walk": 15.0, "run": 24.0, "attack": 24.0, "block": 15.0,
            "dodge": 20.0, "hit": 12.0, "rideidle": 1.0, "ridewalk": 4.0,
            "ridetrot": 8.0, "ridegallop": 12.0,
        },
    },
    **{relative: NPC_MODEL_RULE for relative in NPC_CHARACTER_FILES},
    "assets/characters/bandit.glb": {
        "min_skins": 1,
        "min_animations": 6,
        "upright": True,
        "animation_groups": (("idle",), ("walk",), ("run",), ("attack", "strike"), ("hit", "stagger"), ("death", "die")),
        "motion_degrees": {"walk": 15.0, "run": 24.0, "attack": 24.0, "hit": 12.0, "death": 35.0},
    },
    **{
        relative: {
            "min_skins": 1,
            "min_animations": 4,
            "horse": True,
            "animation_groups": (("idle",), ("walk",), ("trot",), ("gallop", "run")),
            "motion_degrees": {"walk": 10.0, "trot": 18.0, "gallop": 28.0},
        }
        for relative in HORSE_MODEL_FILES
    },
}
REQUIRED_CAPTURES = (
    "player_closeup.png",
    "player_idle_pose.png",
    "player_walk_pose.png",
    "player_run_pose.png",
    "player_block_pose.png",
    "player_move_forward.png",
    "player_strafe_right.png",
    "horse_closeup.png",
    "horse_walk_pose.png",
    "horse_gallop_pose.png",
    "mounted_rider.png",
    "grey_horse_closeup.png",
    "mounted_grey_rider.png",
    "npc_faces.png",
    "npc_faces_02.png",
    "npc_faces_03.png",
    "npc_faces_04.png",
    "village_street.png",
    "forest.png",
    "interior.png",
    "rain.png",
    "combat.png",
)
CAPTURE_SCOPES = {
    "player": (
        "player_closeup", "player_idle_pose", "player_walk_pose", "player_run_pose",
        "player_block_pose", "player_move_forward", "player_strafe_right",
    ),
    "horse": (
        "horse_closeup", "horse_walk_pose", "horse_gallop_pose", "mounted_rider",
        "grey_horse_closeup", "mounted_grey_rider",
    ),
    "npc": ("npc_faces", "npc_faces_02", "npc_faces_03", "npc_faces_04"),
    "world": ("village_street", "forest", "interior", "rain"),
    "combat": ("combat",),
}
REQUIRED_LOGS = {
    "adventure_runtime.log": "mode=adventure",
    "free_roam_runtime.log": "mode=free_roam",
    "macos_export_runtime.log": "",
}
QUEST_ROUTE_LOG = "quest_route_runtime.log"
PERFORMANCE_LOGS = {
    "quality": ("performance_quality.log", "Quality"),
    "performance": ("performance_fast.log", "Performance"),
}
PERFORMANCE_THRESHOLDS = {
    "Quality": {
        "worst_scenario_average_fps": 45.0,
        "p99_slow_frame_fps": 30.0,
        "minimum_fps": 18.0,
    },
    "Performance": {
        "worst_scenario_average_fps": 60.0,
        "p99_slow_frame_fps": 40.0,
        "minimum_fps": 24.0,
    },
}
PERFORMANCE_SCENARIO_SAMPLE_FRAMES = 240
PERFORMANCE_SCENARIO_COUNT = 4
PERFORMANCE_TOTAL_SAMPLE_FRAMES = (
    PERFORMANCE_SCENARIO_SAMPLE_FRAMES * PERFORMANCE_SCENARIO_COUNT
)
EXPECTED_RENDER_SCALES = {"Quality": 1.0, "Performance": 0.72}
EXPECTED_TAA = {"Quality": 1, "Performance": 0}
PERFORMANCE_PATTERN = re.compile(
    r"ALDORIA_PERFORMANCE_MEASURED "
    r"preset=(?P<preset>Quality|Performance) "
    r"resolution=(?P<width>\d+)x(?P<height>\d+) "
    r"window=(?P<window_width>\d+)x(?P<window_height>\d+) "
    r"rendering_method=(?P<rendering_method>[a-z_]+) "
    r"render_scale=(?P<render_scale>[0-9.]+) "
    r"taa=(?P<taa>[01]) "
    r"load_ms=(?P<load_ms>[0-9.]+) "
    r"average_fps=(?P<average_fps>[0-9.]+) "
    r"minimum_fps=(?P<minimum_fps>[0-9.]+) "
    r"p99_slow_frame_fps=(?P<p99_slow_frame_fps>[0-9.]+) "
    r"frames=(?P<frames>\d+) "
    r"worst_scenario=(?P<worst_scenario>[a-z_]+) "
    r"worst_scenario_fps=(?P<worst_scenario_fps>[0-9.]+) "
    r"scenarios=(?P<scenarios>\d+)"
)
PERFORMANCE_SCENARIO_PATTERN = re.compile(
    r"ALDORIA_PERFORMANCE_SCENARIO "
    r"preset=(?P<preset>Quality|Performance) "
    r"name=(?P<name>[a-z_]+) "
    r"average_fps=(?P<average_fps>[0-9.]+) "
    r"minimum_fps=(?P<minimum_fps>[0-9.]+) "
    r"p99_slow_frame_fps=(?P<p99_slow_frame_fps>[0-9.]+) "
    r"frames=(?P<frames>\d+)"
)
GAMEPLAY_ENDURANCE_PATTERN = re.compile(
    r"^ALDORIA_GAMEPLAY_ENDURANCE_(?P<kind>START|HEARTBEAT|FINAL) (?P<fields>[^\r\n]+)$",
    re.MULTILINE,
)
QUEST_ROUTE_PATTERN = re.compile(
    r"^ALDORIA_QUEST_ROUTE_PASS "
    r"distance_m=(?P<distance>[0-9.]+) "
    r"authored_direct_m=(?P<authored_direct>[0-9.]+) "
    r"simulated_seconds=(?P<simulated_seconds>[0-9.]+) "
    r"stages=(?P<stages>\d+) "
    r"interactions=(?P<interactions>\d+) "
    r"teleports=(?P<teleports>\d+) "
    r"outcome=(?P<outcome>[^\s]+)$",
    re.MULTILINE,
)
ENDURANCE_REQUIRED_SECONDS = 1800
ENDURANCE_STALE_LIMIT_SECONDS = 35.0
REQUIRED_GODOT_VERSION_PREFIX = "4.6.2.stable"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _enforce_performance_thresholds(
    preset: str,
    metrics: dict[str, Any],
    failures: list[str],
    *,
    context: str,
) -> None:
    if metrics.get("rendering_method") != "forward_plus":
        failures.append(
            f"{context} {preset} rendering method is "
            f"{metrics.get('rendering_method')}, expected forward_plus"
        )
    thresholds = PERFORMANCE_THRESHOLDS[preset]
    expected_scale = EXPECTED_RENDER_SCALES[preset]
    observed_scale = float(metrics.get("render_scale", -1.0))
    if abs(observed_scale - expected_scale) > 0.011:
        failures.append(
            f"{context} {preset} render scale is {observed_scale:.2f}, "
            f"expected {expected_scale:.2f}"
        )
    expected_taa = EXPECTED_TAA[preset]
    observed_taa = int(metrics.get("taa", -1))
    if observed_taa != expected_taa:
        failures.append(
            f"{context} {preset} TAA state is {observed_taa}, expected {expected_taa}"
        )
    average_floor = thresholds["worst_scenario_average_fps"]
    worst = float(metrics.get("worst_scenario_fps", 0.0))
    if worst < average_floor:
        failures.append(
            f"{context} {preset} slowest-scenario average is below {average_floor:.0f} FPS"
        )
    scenarios = metrics.get("scenarios", {})
    metric_sets = [("combined", metrics), *sorted(scenarios.items())]
    for scope, scoped in metric_sets:
        for metric_name in ("p99_slow_frame_fps", "minimum_fps"):
            floor = thresholds[metric_name]
            actual = float(scoped.get(metric_name, 0.0))
            if actual < floor:
                failures.append(
                    f"{context} {preset} {scope} {metric_name} is below {floor:.0f} FPS"
                )


def _parse_endurance_markers(text: str, failures: list[str]) -> dict[str, Any]:
    result: dict[str, Any] = {"start": [], "heartbeats": [], "final": []}
    for match in GAMEPLAY_ENDURANCE_PATTERN.finditer(text):
        fields: dict[str, str] = {}
        for token in match.group("fields").split():
            if "=" not in token:
                failures.append(f"malformed gameplay endurance marker token: {token}")
                continue
            key, value = token.split("=", 1)
            if not key or not value or key in fields:
                failures.append(f"malformed/duplicate gameplay endurance marker field: {token}")
                continue
            fields[key] = value
        kind = match.group("kind").lower()
        if kind == "start":
            if result["heartbeats"] or result["final"]:
                failures.append("gameplay endurance START marker is not first")
        elif kind == "heartbeat":
            if not result["start"]:
                failures.append("gameplay endurance HEARTBEAT precedes START")
            if result["final"]:
                failures.append("gameplay endurance HEARTBEAT follows FINAL")
        elif not result["start"]:
            failures.append("gameplay endurance FINAL precedes START")
        bucket = "heartbeats" if kind == "heartbeat" else kind
        result[bucket].append(fields)
    if len(result["start"]) != 1:
        failures.append(f"export runtime log must contain exactly one gameplay START marker ({len(result['start'])} found)")
    if len(result["final"]) != 1:
        failures.append(f"export runtime log must contain exactly one gameplay FINAL marker ({len(result['final'])} found)")
    previous_sequence = 0
    previous_elapsed = -1.0
    for heartbeat in result["heartbeats"]:
        try:
            sequence = int(heartbeat.get("seq", 0))
            elapsed = float(heartbeat.get("elapsed", -1.0))
        except ValueError:
            failures.append("gameplay endurance heartbeat has non-numeric sequence/elapsed")
            continue
        if sequence <= previous_sequence or elapsed <= previous_elapsed:
            failures.append("gameplay endurance heartbeat sequence/time is stale or duplicated")
            break
        previous_sequence = sequence
        previous_elapsed = elapsed
    if len(result["final"]) == 1 and result["heartbeats"]:
        final = result["final"][0]
        try:
            if (int(final.get("seq", -1)) < previous_sequence or
                    float(final.get("elapsed", -1.0)) < previous_elapsed):
                failures.append("gameplay endurance FINAL regressed behind its last heartbeat")
        except ValueError:
            failures.append("gameplay endurance FINAL has non-numeric sequence/elapsed")
    return result


def _gameplay_thresholds(seconds: int) -> dict[str, float]:
    return {
        "player_distance": max(600.0, seconds * 0.90),
        "horse_distance": 400.0,
        "input_events": max(100.0, seconds // 12),
        "meaningful_actions": max(40.0, seconds // 20),
        "rider_visible_checks": 120.0,
        "rider_aligned_checks": 120.0,
        "facing_samples": 100.0,
        "clock_advance": seconds * 0.012 * 0.75,
        "weather_changes": 1.0,
        "npc_moved": 6.0,
        "npc_distance": max(200.0, seconds * 0.15),
        "npc_routine_changes": 2.0,
    }


def runtime_source_sha256() -> str:
    digest = hashlib.sha256()
    paths: list[Path] = []
    for directory in ("assets", "data", "scenes", "scripts"):
        base = ROOT / directory
        if base.exists():
            paths.extend(
                path for path in base.rglob("*")
                if path.is_file()
            )
    paths.extend(path for path in (ROOT / "project.godot", ROOT / "export_presets.cfg") if path.is_file())
    for path in sorted(paths, key=lambda item: item.relative_to(ROOT).as_posix()):
        relative = path.relative_to(ROOT).as_posix().encode("utf-8")
        digest.update(len(relative).to_bytes(4, "big"))
        digest.update(relative)
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
    return digest.hexdigest()


def quest_route_source_mtime_ns() -> int:
    """Newest input that can affect the clean-save physical route result.

    The manifest is refreshed after strict QA and changes only provenance
    metadata, so it is intentionally excluded from this log-freshness check.
    """
    paths: list[Path] = []
    for directory in ("assets", "data", "scenes", "scripts"):
        base = ROOT / directory
        if base.exists():
            paths.extend(
                path for path in base.rglob("*")
                if path.is_file() and path != MANIFEST_PATH
            )
    paths.extend(
        path for path in (
            ROOT / "project.godot",
            ROOT / "export_presets.cfg",
            ROOT / "tests" / "quest_route_acceptance.gd",
            ROOT / "tests" / "QuestRouteAcceptance.tscn",
            ROOT / "tests" / "run_strict_qa.sh",
        )
        if path.is_file()
    )
    return max((path.stat().st_mtime_ns for path in paths), default=0)


def _read_model_json(path: Path) -> dict[str, Any]:
    if path.suffix.lower() == ".gltf":
        return json.loads(path.read_text(encoding="utf-8"))
    data = path.read_bytes()
    if len(data) < 20 or data[:4] != b"glTF":
        raise ValueError("not a GLB 2.0 file")
    _magic, version, total_length = struct.unpack_from("<4sII", data, 0)
    if version != 2 or total_length > len(data):
        raise ValueError("invalid GLB header")
    offset = 12
    while offset + 8 <= total_length:
        chunk_length, chunk_type = struct.unpack_from("<II", data, offset)
        offset += 8
        chunk = data[offset : offset + chunk_length]
        offset += chunk_length
        if chunk_type == 0x4E4F534A:  # JSON
            return json.loads(chunk.rstrip(b" \t\r\n\x00"))
    raise ValueError("GLB JSON chunk missing")


def _read_glb_with_binary(path: Path) -> tuple[dict[str, Any], bytes]:
    data = path.read_bytes()
    document: dict[str, Any] | None = None
    binary = b""
    offset = 12
    total_length = struct.unpack_from("<I", data, 8)[0]
    while offset + 8 <= total_length:
        chunk_length, chunk_type = struct.unpack_from("<II", data, offset)
        offset += 8
        chunk = data[offset : offset + chunk_length]
        offset += chunk_length
        if chunk_type == 0x4E4F534A:
            document = json.loads(chunk.rstrip(b" \t\r\n\x00"))
        elif chunk_type == 0x004E4942:
            binary = chunk
    if document is None:
        raise ValueError("GLB JSON chunk missing")
    return document, binary


def _float_accessor_values(document: dict[str, Any], binary: bytes, accessor_index: int) -> list[tuple[float, ...]]:
    accessor = document["accessors"][accessor_index]
    if int(accessor.get("componentType", 0)) != 5126 or "bufferView" not in accessor:
        return []
    components = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}.get(str(accessor.get("type")), 0)
    if components == 0:
        return []
    view = document["bufferViews"][int(accessor["bufferView"])]
    offset = int(view.get("byteOffset", 0)) + int(accessor.get("byteOffset", 0))
    stride = int(view.get("byteStride", components * 4))
    values: list[tuple[float, ...]] = []
    for index in range(int(accessor.get("count", 0))):
        values.append(struct.unpack_from("<" + "f" * components, binary, offset + index * stride))
    return values


def _animation_motion_metrics(path: Path) -> dict[str, tuple[float, float]]:
    document, binary = _read_glb_with_binary(path)
    metrics: dict[str, tuple[float, float]] = {}
    for animation in document.get("animations", []):
        max_rotation_degrees = 0.0
        max_translation = 0.0
        for channel in animation.get("channels", []):
            target_path = channel.get("target", {}).get("path")
            sampler = animation.get("samplers", [])[int(channel.get("sampler", 0))]
            values = _float_accessor_values(document, binary, int(sampler.get("output", 0)))
            if len(values) < 2:
                continue
            first = values[0]
            if target_path == "rotation" and len(first) == 4:
                for value in values[1:]:
                    dot = abs(sum(first[index] * value[index] for index in range(4)))
                    dot = min(1.0, max(-1.0, dot))
                    max_rotation_degrees = max(max_rotation_degrees, math.degrees(2.0 * math.acos(dot)))
            elif target_path == "translation" and len(first) == 3:
                for value in values[1:]:
                    max_translation = max(max_translation, math.dist(first, value))
        metrics[str(animation.get("name", "")).lower()] = (max_rotation_degrees, max_translation)
    return metrics


def _identity() -> list[list[float]]:
    return [[1.0, 0.0, 0.0, 0.0], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.0], [0.0, 0.0, 0.0, 1.0]]


def _multiply(a: list[list[float]], b: list[list[float]]) -> list[list[float]]:
    return [[sum(a[row][k] * b[k][column] for k in range(4)) for column in range(4)] for row in range(4)]


def _node_matrix(node: dict[str, Any]) -> list[list[float]]:
    if "matrix" in node:
        values = [float(value) for value in node["matrix"]]
        return [[values[column * 4 + row] for column in range(4)] for row in range(4)]
    tx, ty, tz = (list(node.get("translation", [0.0, 0.0, 0.0])) + [0.0, 0.0, 0.0])[:3]
    sx, sy, sz = (list(node.get("scale", [1.0, 1.0, 1.0])) + [1.0, 1.0, 1.0])[:3]
    x, y, z, w = (list(node.get("rotation", [0.0, 0.0, 0.0, 1.0])) + [0.0, 0.0, 0.0, 1.0])[:4]
    length = math.sqrt(x * x + y * y + z * z + w * w) or 1.0
    x, y, z, w = x / length, y / length, z / length, w / length
    rotation = [
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w), 0.0],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w), 0.0],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y), 0.0],
        [0.0, 0.0, 0.0, 1.0],
    ]
    scale = [[sx, 0.0, 0.0, 0.0], [0.0, sy, 0.0, 0.0], [0.0, 0.0, sz, 0.0], [0.0, 0.0, 0.0, 1.0]]
    transform = _multiply(rotation, scale)
    transform[0][3], transform[1][3], transform[2][3] = float(tx), float(ty), float(tz)
    return transform


def _transform_point(matrix: list[list[float]], point: tuple[float, float, float]) -> tuple[float, float, float]:
    x, y, z = point
    return tuple(sum(matrix[row][column] * value for column, value in enumerate((x, y, z, 1.0))) for row in range(3))  # type: ignore[return-value]


def _model_bounds(document: dict[str, Any]) -> tuple[tuple[float, float, float], tuple[float, float, float]] | None:
    nodes = document.get("nodes", [])
    meshes = document.get("meshes", [])
    accessors = document.get("accessors", [])
    parents: dict[int, int] = {}
    for parent_index, node in enumerate(nodes):
        for child in node.get("children", []):
            parents[int(child)] = parent_index
    cache: dict[int, list[list[float]]] = {}

    def world_matrix(index: int) -> list[list[float]]:
        if index in cache:
            return cache[index]
        local = _node_matrix(nodes[index])
        cache[index] = _multiply(world_matrix(parents[index]), local) if index in parents else local
        return cache[index]

    points: list[tuple[float, float, float]] = []
    for node_index, node in enumerate(nodes):
        mesh_index = node.get("mesh")
        if mesh_index is None or int(mesh_index) >= len(meshes):
            continue
        matrix = world_matrix(node_index)
        for primitive in meshes[int(mesh_index)].get("primitives", []):
            accessor_index = primitive.get("attributes", {}).get("POSITION")
            if accessor_index is None or int(accessor_index) >= len(accessors):
                continue
            accessor = accessors[int(accessor_index)]
            low, high = accessor.get("min"), accessor.get("max")
            if not low or not high or len(low) < 3 or len(high) < 3:
                continue
            for x in (float(low[0]), float(high[0])):
                for y in (float(low[1]), float(high[1])):
                    for z in (float(low[2]), float(high[2])):
                        points.append(_transform_point(matrix, (x, y, z)))
    if not points:
        return None
    return (
        tuple(min(point[axis] for point in points) for axis in range(3)),
        tuple(max(point[axis] for point in points) for axis in range(3)),
    )


def _lod_levels(document: dict[str, Any], record: dict[str, Any]) -> set[int]:
    levels: set[int] = set()
    pattern = re.compile(r"(?:^|[_\-.])lod[_\-. ]*(\d+)", re.IGNORECASE)
    for entry in [*document.get("nodes", []), *document.get("meshes", [])]:
        match = pattern.search(str(entry.get("name", "")))
        if match:
            levels.add(int(match.group(1)))
        extension = entry.get("extensions", {}).get("MSFT_lod", {})
        if extension.get("ids"):
            levels.update(range(len(extension["ids"]) + 1))
    for entry in record.get("lods", []):
        if not isinstance(entry, dict) or not entry.get("file"):
            continue
        path = ROOT / str(entry["file"])
        if path.exists():
            levels.add(int(entry.get("level", len(levels))))
    return levels


def _lod_triangle_counts(document: dict[str, Any]) -> dict[int, int]:
    counts: dict[int, int] = {}
    meshes = document.get("meshes", [])
    accessors = document.get("accessors", [])
    node_levels = _lod_node_levels(document)
    for node_index, node in enumerate(document.get("nodes", [])):
        mesh_index = node.get("mesh")
        level = node_levels.get(node_index)
        if level is None or not isinstance(mesh_index, int) or mesh_index >= len(meshes):
            continue
        for primitive in meshes[mesh_index].get("primitives", []):
            accessor_index = primitive.get("indices")
            if not isinstance(accessor_index, int):
                accessor_index = primitive.get("attributes", {}).get("POSITION")
            if not isinstance(accessor_index, int) or accessor_index >= len(accessors):
                continue
            element_count = int(accessors[accessor_index].get("count", 0))
            mode = int(primitive.get("mode", 4))
            triangles = element_count // 3 if mode == 4 else max(0, element_count - 2) if mode in (5, 6) else 0
            counts[level] = counts.get(level, 0) + triangles
    return counts


def _lod_node_levels(document: dict[str, Any]) -> dict[int, int]:
    """Resolve mesh LOD markers from nodes or their ancestor hierarchy."""
    nodes = document.get("nodes", [])
    parents: dict[int, int] = {}
    for parent_index, node in enumerate(nodes):
        for child in node.get("children", []):
            if isinstance(child, int):
                parents[child] = parent_index
    pattern = re.compile(r"(?:^|[_\-. ])lod[_\-. ]*(\d+)(?:$|[_\-. ])", re.IGNORECASE)
    levels: dict[int, int] = {}
    for node_index in range(len(nodes)):
        current: int | None = node_index
        seen: set[int] = set()
        while current is not None and current not in seen:
            seen.add(current)
            match = pattern.search(str(nodes[current].get("name", "")))
            if match:
                levels[node_index] = int(match.group(1))
                break
            current = parents.get(current)
    return levels


def _accessor_bytes(document: dict[str, Any], binary: bytes, accessor_index: int) -> bytes:
    accessors = document.get("accessors", [])
    if accessor_index < 0 or accessor_index >= len(accessors):
        return b""
    accessor = accessors[accessor_index]
    if "bufferView" not in accessor or accessor.get("sparse"):
        return b""
    component_bytes = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
    type_components = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16}
    size = component_bytes.get(int(accessor.get("componentType", 0)), 0) * type_components.get(str(accessor.get("type", "")), 0)
    if size <= 0:
        return b""
    views = document.get("bufferViews", [])
    view_index = int(accessor["bufferView"])
    if view_index >= len(views):
        return b""
    view = views[view_index]
    offset = int(view.get("byteOffset", 0)) + int(accessor.get("byteOffset", 0))
    stride = int(view.get("byteStride", size))
    payload = bytearray()
    for index in range(int(accessor.get("count", 0))):
        start = offset + index * stride
        payload.extend(binary[start : start + size])
    return bytes(payload)


def _lod_geometry_digest(document: dict[str, Any], binary: bytes, level: int) -> str:
    digest = hashlib.sha256()
    matched = 0
    meshes = document.get("meshes", [])
    levels = _lod_node_levels(document)
    for node_index, node in enumerate(document.get("nodes", [])):
        mesh_index = node.get("mesh")
        if levels.get(node_index) != level or not isinstance(mesh_index, int) or mesh_index >= len(meshes):
            continue
        for primitive in meshes[mesh_index].get("primitives", []):
            position = primitive.get("attributes", {}).get("POSITION")
            if not isinstance(position, int):
                continue
            indices = primitive.get("indices")
            position_payload = _accessor_bytes(document, binary, position)
            index_payload = _accessor_bytes(document, binary, indices) if isinstance(indices, int) else b""
            digest.update(struct.pack("<II", len(position_payload), len(index_payload)))
            digest.update(position_payload)
            digest.update(index_payload)
            matched += 1
    return digest.hexdigest() if matched else ""


def _embedded_image_records(document: dict[str, Any], binary: bytes) -> list[tuple[str, str, int]]:
    records: list[tuple[str, str, int]] = []
    views = document.get("bufferViews", [])
    for index, entry in enumerate(document.get("images", [])):
        payload = b""
        view_index = entry.get("bufferView")
        if isinstance(view_index, int) and view_index < len(views):
            view = views[view_index]
            start = int(view.get("byteOffset", 0))
            payload = binary[start : start + int(view.get("byteLength", 0))]
        else:
            uri = str(entry.get("uri", ""))
            if uri.startswith("data:") and "," in uri:
                metadata, encoded = uri.split(",", 1)
                if ";base64" in metadata:
                    try:
                        payload = base64.b64decode(encoded, validate=True)
                    except ValueError:
                        payload = b""
        if payload:
            records.append((str(entry.get("name", f"image_{index}")), hashlib.sha256(payload).hexdigest(), len(payload)))
    return records


def _forest_lod_failures(relative: str, document: dict[str, Any]) -> list[str]:
    failures: list[str] = []
    levels = _lod_levels(document, {})
    if levels != {0, 1, 2}:
        failures.append(f"forest variant lacks exact LOD0/LOD1/LOD2 hierarchy: {relative}")
    counts = _lod_triangle_counts(document)
    lod0 = counts.get(0, 0)
    if lod0 <= 0:
        failures.append(f"forest variant has no measurable LOD0 triangles: {relative}")
        return failures
    previous = lod0
    for level, maximum in FOREST_LOD_MAX_RATIOS.items():
        triangles = counts.get(level, 0)
        ratio = triangles / lod0
        if triangles <= 0:
            failures.append(f"forest variant has no measurable LOD{level} triangles: {relative}")
        elif ratio > maximum:
            failures.append(f"forest variant LOD{level}/LOD0 ratio {ratio:.3f} exceeds {maximum:.2f}: {relative}")
        if triangles >= previous:
            failures.append(f"forest variant LOD{level} is not simpler than the preceding level: {relative}")
        previous = triangles
    return failures


def _normalized_component_range(
    document: dict[str, Any], binary: bytes, accessor_index: int, component: int = 0,
) -> tuple[float, float] | None:
    """Read one normalized integer accessor component without materializing it."""
    accessors = document.get("accessors", [])
    if accessor_index < 0 or accessor_index >= len(accessors):
        return None
    accessor = accessors[accessor_index]
    component_type = int(accessor.get("componentType", 0))
    if component_type not in (5121, 5123) or not accessor.get("normalized") or "bufferView" not in accessor:
        return None
    components = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}.get(str(accessor.get("type")), 0)
    if components <= component:
        return None
    views = document.get("bufferViews", [])
    view_index = int(accessor["bufferView"])
    if view_index >= len(views):
        return None
    component_size = 1 if component_type == 5121 else 2
    fmt = "<B" if component_type == 5121 else "<H"
    maximum_integer = 255.0 if component_type == 5121 else 65535.0
    view = views[view_index]
    base = int(view.get("byteOffset", 0)) + int(accessor.get("byteOffset", 0))
    stride = int(view.get("byteStride", components * component_size))
    count = int(accessor.get("count", 0))
    if count <= 0:
        return None
    low = 1.0
    high = 0.0
    for index in range(count):
        offset = base + index * stride + component * component_size
        if offset + component_size > len(binary):
            return None
        value = struct.unpack_from(fmt, binary, offset)[0] / maximum_integer
        low = min(low, value)
        high = max(high, value)
    return low, high


def _forest_placeholder_failures(
    relative: str, document: dict[str, Any], binary: bytes | None = None,
) -> list[str]:
    failures: list[str] = []
    for forbidden in ("materials", "textures", "images", "samplers"):
        if document.get(forbidden):
            failures.append(f"geometry-only forest variant contains glTF {forbidden}: {relative}")
    expected_source = FOREST_SHARED_PBR_SOURCES["fir" if Path(relative).name.startswith("fir_") else "alder"]
    meshes = document.get("meshes", [])
    levels = _lod_node_levels(document)
    matched = 0
    identities: set[str] = set()
    for node_index, node in enumerate(document.get("nodes", [])):
        mesh_index = node.get("mesh")
        if levels.get(node_index) not in (0, 1, 2) or not isinstance(mesh_index, int) or mesh_index >= len(meshes):
            continue
        matched += 1
        extras = node.get("extras", {})
        pbr_source = str(extras.get("aldoria_pbr_source", ""))
        shared_slots = [slot for slot in str(extras.get("aldoria_material_slots", "")).split("|") if slot]
        source_slots = [slot for slot in str(extras.get("aldoria_source_material_slots", "")).split("|") if slot]
        primitives = meshes[mesh_index].get("primitives", [])
        if pbr_source != expected_source:
            failures.append(
                f"forest placeholder PBR source is {pbr_source or 'missing'}, expected {expected_source}: {relative}"
            )
        if len(shared_slots) != len(primitives) or len(source_slots) != len(primitives):
            failures.append(
                f"forest placeholder surface identities do not match {len(primitives)} primitive groups: {relative}"
            )
        if any(slot not in {"bark", "foliage"} for slot in shared_slots):
            failures.append(f"forest placeholder has unknown shared material identity: {relative}")
        identities.update(shared_slots)
        for primitive in primitives:
            if "material" in primitive:
                failures.append(f"forest placeholder primitive still references an embedded material: {relative}")
            attributes = primitive.get("attributes", {})
            for attribute in ("POSITION", "NORMAL", "TANGENT", "TEXCOORD_0", "COLOR_0"):
                if attribute not in attributes:
                    failures.append(f"forest placeholder primitive lacks {attribute}: {relative}")
            extra_colors = sorted(key for key in attributes if key.startswith("COLOR_") and key != "COLOR_0")
            if extra_colors:
                failures.append(
                    f"forest placeholder primitive carries redundant colour attributes {extra_colors}: {relative}"
                )
            extra_uvs = sorted(key for key in attributes if key.startswith("TEXCOORD_") and key != "TEXCOORD_0")
            if extra_uvs:
                failures.append(
                    f"forest placeholder primitive carries redundant UV attributes {extra_uvs}: {relative}"
                )
            color_accessor = attributes.get("COLOR_0")
            if binary is not None and isinstance(color_accessor, int):
                accessors = document.get("accessors", [])
                accessor = accessors[color_accessor] if 0 <= color_accessor < len(accessors) else {}
                if int(accessor.get("componentType", 0)) != 5121 or not accessor.get("normalized"):
                    failures.append(f"forest placeholder WindWeight is not compact normalized byte COLOR_0: {relative}")
                red_range = _normalized_component_range(document, binary, color_accessor, 0)
                if red_range is None:
                    failures.append(f"forest placeholder primitive has an unreadable normalized WindWeight: {relative}")
                elif red_range[1] - red_range[0] < (2.0 / 255.0):
                    failures.append(
                        f"forest placeholder primitive has constant WindWeight {red_range[0]:.3f}: {relative}"
                    )
                green_range = _normalized_component_range(document, binary, color_accessor, 1)
                expected_green = FOREST_WIND_GREEN.get(Path(relative).name)
                if green_range is None or expected_green is None:
                    failures.append(f"forest placeholder primitive has unreadable wind identity data: {relative}")
                elif green_range[1] - green_range[0] > (2.0 / 255.0) or abs(green_range[0] - expected_green) > (2.0 / 255.0):
                    failures.append(
                        f"forest placeholder primitive wind identity {green_range} does not match {expected_green:.2f}: {relative}"
                    )
    if matched == 0:
        failures.append(f"forest placeholder audit found no LOD mesh nodes: {relative}")
    if identities != {"bark", "foliage"}:
        failures.append(f"forest placeholder lacks exact bark/foliage surface identities: {relative}")
    return failures


def _lod0_body_geometry_digest(path: Path) -> str:
    document, binary = _read_glb_with_binary(path)
    digest = hashlib.sha256()
    matches = 0
    meshes = document.get("meshes", [])
    for node in document.get("nodes", []):
        name = str(node.get("name", "")).lower()
        mesh_index = node.get("mesh")
        if not name.startswith("lod0_") or not name.endswith("_body"):
            continue
        if not isinstance(mesh_index, int) or mesh_index >= len(meshes):
            continue
        for primitive in meshes[mesh_index].get("primitives", []):
            accessor_index = primitive.get("attributes", {}).get("POSITION")
            if not isinstance(accessor_index, int):
                continue
            for position in _float_accessor_values(document, binary, accessor_index):
                digest.update(struct.pack("<" + "f" * len(position), *position))
            matches += 1
    return digest.hexdigest() if matches else ""


def _audit_manifest_and_assets(failures: list[str]) -> list[dict[str, Any]]:
    if not MANIFEST_PATH.exists():
        failures.append("missing asset manifest")
        return []
    try:
        manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    except Exception as exc:
        failures.append(f"unreadable asset manifest: {exc}")
        return []
    records = manifest.get("assets", [])
    seen: set[str] = set()
    synthetic_polyhaven_sources: dict[str, list[str]] = {}
    for record in records:
        relative = str(record.get("file", ""))
        path = ROOT / relative
        seen.add(relative)
        if not path.exists():
            failures.append(f"missing file: {relative}")
            continue
        if not record.get("author") or not record.get("source") or record.get("license") not in ALLOWED_LICENSES:
            failures.append(f"incomplete or disallowed license metadata: {relative}")
        if str(record.get("author", "")).lower() in {"unknown", "community", "open source community"}:
            failures.append(f"non-specific attribution author: {relative}")
        if record.get("runtime_status") == "obsolete-awaiting-removal":
            failures.append(f"obsolete shared horse asset remains in shipping asset tree: {relative}")
        source = str(record.get("source", ""))
        if "/a/polyhaven-" in source:
            synthetic_polyhaven_sources.setdefault(source, []).append(relative)
        expected = str(record.get("sha256", ""))
        if not expected:
            failures.append(f"missing checksum: {relative}")
        elif sha256(path) != expected:
            failures.append(f"checksum mismatch: {relative}")
        if any(word in relative.lower() for word in FORBIDDEN_WORDS):
            failures.append(f"forbidden legacy/placeholder reference: {relative}")
        if path.suffix.lower() in {".png", ".jpg", ".jpeg", ".webp"}:
            try:
                with Image.open(path) as image:
                    if max(image.size) > 4096:
                        failures.append(f"texture exceeds 4K limit: {relative} ({image.size})")
            except Exception as exc:
                failures.append(f"unreadable texture: {relative} ({exc})")
        if record.get("category") in {"environment-model", "generated-model"} and path.suffix.lower() in {".glb", ".gltf"}:
            try:
                document = _read_model_json(path)
                levels = _lod_levels(document, record)
                if len(levels) < 2:
                    failures.append(f"no real multi-level LOD geometry: {relative} (levels={sorted(levels)})")
            except Exception as exc:
                failures.append(f"unreadable model for LOD audit: {relative} ({exc})")

    for relative in HORSE_TEXTURE_FILES:
        path = ROOT / relative
        if not path.is_file():
            failures.append(f"required dedicated 2K horse PBR map missing: {relative}")
            continue
        if relative not in seen:
            failures.append(f"dedicated horse PBR map has no provenance record: {relative}")
        try:
            with Image.open(path) as image:
                if image.size != (2048, 2048):
                    failures.append(f"horse PBR map is not exactly 2048x2048: {relative} ({image.size})")
        except Exception as exc:
            failures.append(f"unreadable dedicated horse PBR map: {relative} ({exc})")

    if synthetic_polyhaven_sources:
        affected = sum(len(files) for files in synthetic_polyhaven_sources.values())
        failures.append(
            f"{affected} Poly Haven records use synthetic rather than canonical asset-page source URLs "
            f"({len(synthetic_polyhaven_sources)} distinct bad URLs)"
        )

    for path in (ROOT / "assets").rglob("*"):
        if not path.is_file():
            continue
        relative = str(path.relative_to(ROOT))
        if relative.endswith(".import") or relative.startswith("assets/.godot/") or relative in CONTROL_FILES:
            continue
        if relative not in seen:
            failures.append(f"unmanifested runtime asset: {relative}")
    art_source = ROOT / "art-source"
    if art_source.exists():
        for path in art_source.rglob("*"):
            if not path.is_file():
                continue
            relative = path.relative_to(ROOT).as_posix()
            if relative not in ART_SOURCE_CONTROL_FILES and relative not in seen:
                failures.append(f"unmanifested retained source asset: {relative}")
    return records


def _audit_runtime_models(failures: list[str]) -> None:
    character_hashes: dict[str, list[str]] = {}
    npc_geometry_hashes: dict[str, list[str]] = {}
    horse_geometry_hashes: dict[str, list[str]] = {}
    horse_file_hashes: dict[str, list[str]] = {}
    horse_width_length_ratios: dict[str, float] = {}
    for relative, rules in MODEL_RULES.items():
        path = ROOT / relative
        if not path.exists():
            failures.append(f"required runtime model missing: {relative}")
            continue
        character_hashes.setdefault(sha256(path), []).append(relative)
        if relative in HORSE_MODEL_FILES:
            horse_file_hashes.setdefault(sha256(path), []).append(relative)
        try:
            document = _read_model_json(path)
        except Exception as exc:
            failures.append(f"runtime model cannot be inspected: {relative} ({exc})")
            continue
        if relative in NPC_CHARACTER_FILES:
            try:
                geometry_digest = _lod0_body_geometry_digest(path)
                if not geometry_digest:
                    failures.append(f"named resident has no inspectable LOD0 body geometry: {relative}")
                else:
                    npc_geometry_hashes.setdefault(geometry_digest, []).append(relative)
            except Exception as exc:
                failures.append(f"unable to hash named-resident body geometry: {relative} ({exc})")
            triangle_counts = _lod_triangle_counts(document)
            if not all(level in triangle_counts for level in (0, 1, 2)):
                failures.append(f"named resident lacks authored LOD0/LOD1/LOD2 triangle counts: {relative}")
            elif (triangle_counts[1] >= triangle_counts[0] * 0.72 or
                  triangle_counts[2] >= triangle_counts[0] * 0.45):
                failures.append(
                    f"named-resident LOD reductions are ineffective: {relative} "
                    f"(triangles={triangle_counts})"
                )
        if relative in HORSE_MODEL_FILES:
            mount_id = Path(relative).stem
            try:
                geometry_digest = _lod0_body_geometry_digest(path)
                if not geometry_digest:
                    failures.append(f"horse has no inspectable dedicated LOD0 body geometry: {relative}")
                else:
                    horse_geometry_hashes.setdefault(geometry_digest, []).append(relative)
            except Exception as exc:
                failures.append(f"unable to hash dedicated horse geometry: {relative} ({exc})")
            triangle_counts = _lod_triangle_counts(document)
            if not all(level in triangle_counts for level in (0, 1, 2)):
                failures.append(f"horse lacks authored LOD0/LOD1/LOD2 triangle counts: {relative}")
            elif (triangle_counts[1] >= triangle_counts[0] * 0.60 or
                  triangle_counts[2] >= triangle_counts[0] * 0.32):
                failures.append(
                    f"horse LOD reductions are ineffective: {relative} (triangles={triangle_counts})"
                )
            node_names = {str(node.get("name", "")) for node in document.get("nodes", [])}
            for marker_name in HORSE_REQUIRED_MARKERS:
                if marker_name not in node_names:
                    failures.append(f"horse GLB lacks authored attachment marker {marker_name}: {relative}")
            metadata = next(
                (node for node in document.get("nodes", []) if str(node.get("name", "")) == "HorseMetadata"),
                {},
            )
            extras = metadata.get("extras", {}) if isinstance(metadata, dict) else {}
            if extras.get("aldoria_mount_id") != mount_id:
                failures.append(f"horse metadata identity does not match file: {relative} ({extras})")
            for stride_key in ("aldoria_walk_stride_m", "aldoria_trot_stride_m", "aldoria_gallop_stride_m"):
                if float(extras.get(stride_key, 0.0)) <= 0.5:
                    failures.append(f"horse metadata lacks production stride {stride_key}: {relative}")
            coat_materials = [
                material for material in document.get("materials", [])
                if mount_id in str(material.get("name", "")).lower()
                and "coat" in str(material.get("name", "")).lower()
            ]
            if len(coat_materials) != 1:
                failures.append(f"horse does not expose exactly one dedicated coat material: {relative}")
            else:
                coat = coat_materials[0]
                pbr = coat.get("pbrMetallicRoughness", {})
                if "baseColorTexture" not in pbr:
                    failures.append(f"horse coat has no 2K albedo texture binding: {relative}")
                if "normalTexture" not in coat:
                    failures.append(f"horse coat has no tangent normal texture binding: {relative}")
                if "metallicRoughnessTexture" not in pbr:
                    failures.append(f"horse coat has no roughness texture binding: {relative}")
            image_names = " ".join(
                str(image.get("name") or image.get("uri", "")).lower()
                for image in document.get("images", [])
            )
            for token in ("albedo", "normal", "roughness"):
                if mount_id not in image_names or token not in image_names:
                    failures.append(f"horse GLB does not embed its dedicated {token} image identity: {relative}")
        skins = len(document.get("skins", []))
        animations = len(document.get("animations", []))
        if skins < int(rules["min_skins"]):
            failures.append(f"model is not skinned/rigged: {relative} (skins={skins})")
        if animations < int(rules["min_animations"]):
            failures.append(f"insufficient authored animations: {relative} ({animations} < {rules['min_animations']})")
        animation_names = [str(animation.get("name", "")).lower() for animation in document.get("animations", [])]
        animation_name_set = set(animation_names)
        for alternatives in rules.get("animation_groups", ()):
            if not any(any(token in name for token in alternatives) for name in animation_names):
                failures.append(f"missing semantic animation {alternatives}: {relative}")
        for required_name in rules.get("exact_animations", ()):
            if str(required_name).lower() not in animation_name_set:
                failures.append(f"missing exact production animation {required_name}: {relative}")
        for forbidden_name in rules.get("forbidden_exact_animations", ()):
            if str(forbidden_name).lower() in animation_name_set:
                failures.append(f"obsolete production animation fallback remains ({forbidden_name}): {relative}")
        try:
            motion = _animation_motion_metrics(path)
            for token, minimum_degrees in rules.get("motion_degrees", {}).items():
                matching = [metrics for name, metrics in motion.items() if token in name]
                maximum_rotation = max((metrics[0] for metrics in matching), default=0.0)
                maximum_translation = max((metrics[1] for metrics in matching), default=0.0)
                # Significant root travel can be valid for dodge/death clips;
                # otherwise require meaningful skeletal rotation instead of a
                # renamed near-static action.
                if maximum_rotation < float(minimum_degrees) and maximum_translation < 0.18:
                    failures.append(
                        f"animation is near-static rather than production motion: {relative} {token} "
                        f"(rotation={maximum_rotation:.1f}deg, translation={maximum_translation:.3f}m)"
                    )
        except Exception as exc:
            failures.append(f"unable to inspect animation deformation/motion: {relative} ({exc})")
        bounds = _model_bounds(document)
        if bounds is None:
            failures.append(f"model has no inspectable POSITION bounds: {relative}")
            continue
        low, high = bounds
        spans = tuple(high[index] - low[index] for index in range(3))
        if rules.get("upright"):
            if spans[1] < 1.35 or spans[1] < spans[2] * 1.35:
                failures.append(f"character is not upright on Godot Y axis: {relative} (XYZ spans={spans})")
            if low[1] < -0.12 or low[1] > 0.2:
                failures.append(f"character feet are not grounded near Y=0: {relative} (minY={low[1]:.3f})")
        if rules.get("horse"):
            if spans[1] < 1.15 or low[1] < -0.18 or low[1] > 0.3:
                failures.append(f"horse is not upright/grounded on Godot Y axis: {relative} (bounds={bounds})")
            horse_width_length_ratios[relative] = spans[0] / max(0.001, spans[2])
    for digest, files in character_hashes.items():
        character_files = [file for file in files if file.startswith("assets/characters/")]
        if len(character_files) > 1:
            failures.append(f"duplicate character GLBs share hash {digest[:12]}: {', '.join(character_files)}")
    for digest, files in npc_geometry_hashes.items():
        if len(files) > 1:
            failures.append(
                f"named residents reuse LOD0 body geometry {digest[:12]}: {', '.join(files)}"
            )
    for digest, files in horse_file_hashes.items():
        if len(files) > 1:
            failures.append(f"dedicated horse GLBs are byte-identical {digest[:12]}: {', '.join(files)}")
    for digest, files in horse_geometry_hashes.items():
        if len(files) > 1:
            failures.append(f"dedicated horses reuse LOD0 body geometry {digest[:12]}: {', '.join(files)}")
    if all(relative in horse_width_length_ratios for relative in HORSE_MODEL_FILES):
        ratio_delta = abs(
            horse_width_length_ratios[HORSE_MODEL_FILES[0]]
            - horse_width_length_ratios[HORSE_MODEL_FILES[1]]
        )
        if ratio_delta < 0.08:
            failures.append(
                f"horse body proportions are not materially distinct (width/length ratio delta={ratio_delta:.3f})"
            )


def _audit_authored_world_rebuild(failures: list[str]) -> None:
    for relative in REJECTED_RUNTIME_ASSETS:
        if (ROOT / relative).exists():
            failures.append(f"rejected legacy asset remains in the runtime tree: {relative}")
    for relative in (*AUTHORED_WORLD_FILES, *UNDERSTORY_TEXTURE_FILES):
        if not (ROOT / relative).is_file():
            failures.append(f"missing authored world rebuild asset: {relative}")
    for group_name, paths in (
        ("distinct interiors", DISTINCT_INTERIOR_FILES),
        ("dedicated cottages", DEDICATED_COTTAGE_FILES),
        ("understorey variants", UNDERSTORY_MODEL_FILES),
    ):
        hashes: dict[str, list[str]] = {}
        for relative in paths:
            path = ROOT / relative
            if not path.is_file():
                continue
            hashes.setdefault(sha256(path), []).append(relative)
            try:
                levels = _lod_levels(_read_model_json(path), {"lods": ["LOD0", "LOD1", "LOD2"]})
                if levels != {0, 1, 2}:
                    failures.append(f"{group_name} asset lacks exact LOD0/LOD1/LOD2 hierarchy: {relative}")
            except Exception as exc:
                failures.append(f"unreadable {group_name} asset: {relative} ({exc})")
        for digest, duplicates in hashes.items():
            if len(duplicates) > 1:
                failures.append(f"{group_name} reuse byte-identical output {digest[:12]}: {', '.join(duplicates)}")

    forest_geometry: dict[str, list[str]] = {}
    for relative in FOREST_VARIANT_FILES:
        path = ROOT / relative
        if not path.is_file():
            continue
        if path.stat().st_size > FOREST_VARIANT_MAX_BYTES:
            failures.append(
                f"forest variant exceeds {FOREST_VARIANT_MAX_BYTES // (1024 * 1024)} MiB practical GLB limit: "
                f"{relative} ({path.stat().st_size} bytes)"
            )
        try:
            document, binary = _read_glb_with_binary(path)
            failures.extend(_forest_lod_failures(relative, document))
            failures.extend(_forest_placeholder_failures(relative, document, binary))
            per_file_digests: dict[str, int] = {}
            for level in (0, 1, 2):
                digest = _lod_geometry_digest(document, binary, level)
                if not digest:
                    failures.append(f"forest variant LOD{level} geometry cannot be hashed: {relative}")
                    continue
                forest_geometry.setdefault(digest, []).append(f"{relative}:LOD{level}")
                if digest in per_file_digests:
                    failures.append(
                        f"forest variant reuses identical geometry for LOD{per_file_digests[digest]} and LOD{level}: {relative}"
                    )
                per_file_digests[digest] = level
        except Exception as exc:
            failures.append(f"unreadable forest variant asset: {relative} ({exc})")
    for digest, occurrences in forest_geometry.items():
        files = {occurrence.split(":LOD", 1)[0] for occurrence in occurrences}
        if len(files) > 1:
            failures.append(f"forest variants reuse geometry {digest[:12]}: {', '.join(occurrences)}")

    world_path = ROOT / "scripts/world/world_builder.gd"
    world = world_path.read_text(encoding="utf-8", errors="replace") if world_path.exists() else ""
    if "medieval_interior_set.glb" in world:
        failures.append("runtime still references the rejected shared medieval interior set")
    understorey_match = re.search(
        r"func _build_forest_understory_cover\(\).*?(?=\nfunc )", world, re.DOTALL
    )
    if understorey_match and "SurfaceTool.new()" in understorey_match.group(0):
        failures.append("forest understorey still builds faceted foliage through runtime SurfaceTool geometry")
    for call, description in (
        ("_camp_tent(", "procedural camp tent"),
        ("_rubble_wall(", "procedural rubble wall"),
    ):
        if world.count(call) > 1:
            failures.append(f"runtime still instantiates {description} visuals")
    for token, description in (
        ("INTERIOR_ASSETS", "five-asset interior mapping"),
        ("UNDERSTORY_VARIANTS", "four-variant PBR understorey mapping"),
        ("FOREST_TREE_SPECS", "weighted forest silhouette library"),
        ("FOREST_SHARED_PBR_SOURCES", "shared original-tree PBR source mapping"),
        ("_load_shared_tree_pbr", "shared original-tree PBR loader"),
        ("_apply_shared_tree_pbr", "placeholder surface PBR binding"),
        ("_tree_material_cache", "shared tree material cache"),
        ("VISIBILITY_RANGE_FADE_SELF", "overlapping LOD fade"),
        ("next_surface_wetness", "gradual wetness state"),
        ("weather_exposure", "exposure-scoped material handling"),
        ("ALDERWATCH_RUINS_PATH", "authored Alderwatch ruins"),
        ("BANDIT_CAMP_PATH", "authored bandit camp"),
        ("Footprint terrain blend", "building-to-terrain blending"),
    ):
        if token not in world:
            failures.append(f"world rebuild source lacks {description}")

    structure_generator = (ROOT / "tools/generate_original_structures.py").read_text(encoding="utf-8", errors="replace")
    for token in (
        "build_interior_asset", "detail_mauds_cottage", "detail_riverside_cottage",
        "detail_chandlers_house", "build_village_dressing", "build_alderwatch_ruins",
        "build_alderwood_bandit_camp",
    ):
        if token not in structure_generator:
            failures.append(f"original structure generator lacks {token}")
    foliage_generator = ROOT / "tools/generate_original_foliage.py"
    forest_generator = ROOT / "tools/generate_forest_variants.py"
    if not foliage_generator.is_file() or "WindWeight" not in foliage_generator.read_text(encoding="utf-8", errors="replace"):
        failures.append("original foliage generator with wind weights is missing")
    if not forest_generator.is_file() or "VARIANTS" not in forest_generator.read_text(encoding="utf-8", errors="replace"):
        failures.append("derived forest silhouette generator is missing")
def _audit_scene_construction(failures: list[str]) -> None:
    world_path = ROOT / "scripts/world/world_builder.gd"
    if not world_path.exists():
        failures.append("world builder script missing")
        return
    world = world_path.read_text(encoding="utf-8")
    player_controller_path = ROOT / "scripts/actors/player_controller.gd"
    if not player_controller_path.is_file():
        failures.append("player controller script missing")
    else:
        player_controller = player_controller_path.read_text(encoding="utf-8")
        for clip_name in ("RideIdle", "RideWalk", "RideTrot", "RideGallop"):
            if f'&"{clip_name}"' not in player_controller:
                failures.append(f"player controller does not select exact mounted clip {clip_name}")
        for clip_name in ("DrawSword", "SheathSword", "CombatIdle", "CombatWalk"):
            if f'&"{clip_name}"' not in player_controller:
                failures.append(f"player controller does not select exact authored combat clip {clip_name}")
        for required_token in ("_request_weapon_state", "_weapon_transition_active"):
            if required_token not in player_controller:
                failures.append(f"player controller lacks authored draw/sheath state path: {required_token}")
        for required_token in ("mounted_horse.is_backing_up()", "rider_animation_sync_state()", "synchronized_animation_speed_scale"):
            if required_token not in player_controller:
                failures.append(f"player controller lacks mounted reverse/phase synchronization path: {required_token}")
        for obsolete_token in ('&"MountedIdle"', '&"MountedWalk"', '&"MountedTrot"', '&"MountedGallop"', '_animator.play(&"Sit"'):
            if obsolete_token in player_controller:
                failures.append(f"player controller retains obsolete mounted animation fallback: {obsolete_token}")
        visual_capture_path = ROOT / "tests/visual_capture.gd"
        if visual_capture_path.is_file():
            visual_capture = visual_capture_path.read_text(encoding="utf-8")
            for forbidden_force in ("_set_actor_animation(player, expected_animation", "_set_actor_animation(horse_body, horse_animation"):
                if forbidden_force in visual_capture:
                    failures.append(f"visual capture manually forces a mounted production clip: {forbidden_force}")
    horse_controller_path = ROOT / "scripts/actors/horse_controller.gd"
    mount_definition_path = ROOT / "scripts/core/mount_definition.gd"
    if not horse_controller_path.is_file() or not mount_definition_path.is_file():
        failures.append("dedicated horse controller/resource source is missing")
    else:
        horse_controller = horse_controller_path.read_text(encoding="utf-8")
        mount_definition = mount_definition_path.read_text(encoding="utf-8")
        for forbidden_token in (
            '"res://assets/animals/horse.glb"', "_apply_coat_tint", "_grey_fibre_material",
            "_build_tack", "TorusMesh.new()", "CylinderMesh.new()", "SurfaceTool.new()",
        ):
            if forbidden_token in horse_controller:
                failures.append(f"horse controller retains shared/tinted/runtime-primitive art path: {forbidden_token}")
        for required_token in (
            "definition.visual_scene", "_resolve_authored_markers", "get_rider_transform",
            "animation_speed_scale_for_ground_speed", "gait_ground_speed_error",
        ):
            if required_token not in horse_controller:
                failures.append(f"horse controller lacks dedicated horse runtime contract: {required_token}")
        for required_field in (
            "visual_scene", "walk_stride_m", "trot_stride_m", "gallop_stride_m",
            "body_collision_size", "rider_seat_marker", "rein_hand_left_marker",
            "stirrup_foot_left_marker", "dismount_left_marker",
        ):
            if f"var {required_field}" not in mount_definition:
                failures.append(f"MountDefinition lacks dedicated horse field: {required_field}")
    # Small procedural meshes are legitimate for rain particles, water, reeds,
    # and collision helpers. The failure is using one visible BoxMesh factory as
    # the primary art pipeline for buildings, interiors, landmarks, and props.
    if len(re.findall(r"\b_box\(", world)) > 4:
        failures.append("world is still primarily assembled through the placeholder _box() factory")
    if world.count('_materials["forest"]') <= 1:
        failures.append("forest terrain material is loaded but never applied; terrain blending is absent")
    navigation_match = re.search(r"func _build_navigation\(\).*?(?=\nfunc )", world, re.DOTALL)
    if navigation_match and navigation_match.group(0).count("Vector3(") <= 4:
        failures.append("navigation mesh is a flat four-corner polygon rather than terrain/obstacle-aware navigation")
    if "LightmapGI" not in world:
        failures.append("world has no LightmapGI/lightmap workflow")
    for token, description in (
        ("PanoramaSkyMaterial.new()", "CC0 HDRI panorama lighting"),
        ("Sky.PROCESS_MODE_QUALITY", "quality-filtered sky radiance"),
        ("Sky.RADIANCE_SIZE_256", "fixed-budget sky radiance map"),
        ("Environment.REFLECTION_SOURCE_SKY", "sky image-based reflections"),
        ("graphics_feature_flags", "data-driven Quality/Performance reflection mapping"),
        ('_environment.ssr_enabled = bool(features["ssr"])', "Quality SSR application"),
    ):
        if token not in world:
            failures.append(f"world has no {description}")
    if "ReflectionProbe.new()" in world:
        failures.append("world recreates the Godot 4.6.2 Metal dynamic-probe texture leak")
    if "OccluderInstance3D" not in world:
        failures.append("world has no authored occlusion geometry")
    structure_tokens = ("building", "house", "inn", "blacksmith", "forge", "farmhouse", "stable", "cottage")
    authored_structures = {
        path
        for base in (ROOT / "assets", ROOT / "scenes")
        if base.exists()
        for path in base.rglob("*")
        if path.is_file()
        and path.suffix.lower() in {".glb", ".gltf", ".tscn"}
        and any(token in path.stem.lower() for token in structure_tokens)
    }
    if len(authored_structures) < 5:
        failures.append(f"fewer than five authored structure assets/scenes exist ({len(authored_structures)} found)")
    gatherable_path = ROOT / "scripts/world/gatherable.gd"
    if gatherable_path.exists() and "QuadMesh.new()" in gatherable_path.read_text(encoding="utf-8"):
        failures.append("gatherables still use crossed-quad placeholder visuals")
    npc_path = ROOT / "scripts/actors/npc_controller.gd"
    if npc_path.exists():
        npc_source = npc_path.read_text(encoding="utf-8", errors="replace")
        for primitive in ("SphereMesh.new()", "QuadMesh.new()", "TorusMesh.new()"):
            if primitive in npc_source:
                failures.append(
                    f"NPC role visuals still construct rejected runtime primitive accessory: {primitive}"
                )
        for forbidden_identity_shortcut in (
            '_visual.scale = signature["scale"]', 'material.albedo_color *= dye',
            'material.albedo_color *= skin_tint', 'material.albedo_color *= hair_tint',
            "set_bone_pose_scale",
        ):
            if forbidden_identity_shortcut in npc_source:
                failures.append(
                    f"NPC identity still depends on clone-defining runtime deformation/tint: "
                    f"{forbidden_identity_shortcut}"
                )
        for resident in NPC_CHARACTER_VARIANTS:
            resident_id = resident.removeprefix("villager_")
            if f'"{resident_id}": {{"asset":"{resident}"}}' not in npc_source:
                failures.append(f"NPC controller lacks dedicated asset mapping for {resident_id}")
            if f'"{resident_id}"' not in world:
                failures.append(f"world does not spawn named resident {resident_id}")


def _audit_export_configuration(failures: list[str]) -> None:
    path = ROOT / "export_presets.cfg"
    if not path.is_file():
        failures.append("missing macOS export preset")
        return
    text = path.read_text(encoding="utf-8", errors="replace")
    required = {
        'name="macOS Apple Silicon"': "macOS Apple Silicon export preset is missing",
        'platform="macOS"': "first export target is not macOS",
        'export_path="builds/Kingdoms of Aldoria.app"': "macOS export path is not the canonical self-contained app",
        'binary_format/architecture="universal"': "macOS export preset must use Godot 4.6.2's official universal template",
        'application/bundle_identifier="com.aldoria.kingdoms"': "macOS bundle identifier is missing or unstable",
    }
    for token, message in required.items():
        if token not in text:
            failures.append(message)
    release_pipeline = (ROOT / "tools/release_pipeline.py").read_text(encoding="utf-8", errors="replace")
    for token, message in {
        '"-thin", "arm64"': "release pipeline does not thin the official template to arm64",
        '"--deep", "--sign", "-"': "release pipeline does not re-sign the thinned app",
        'REQUIRED_GODOT_VERSION_PREFIX = "4.6.2.stable"': (
            "release pipeline does not pin the required Godot 4.6.2 stable editor"
        ),
    }.items():
        if token not in release_pipeline:
            failures.append(message)
    exclude = re.search(r'^exclude_filter="([^"]*)"', text, re.MULTILINE)
    excluded = exclude.group(1) if exclude else ""
    for token in ("builds/*", "art-source/*", "tools/*", "tests/*"):
        if token not in excluded:
            failures.append(f"export preset does not exclude non-runtime content: {token}")
    project_path = ROOT / "project.godot"
    if project_path.is_file():
        project_text = project_path.read_text(encoding="utf-8")
        if "textures/vram_compression/import_s3tc_bptc=false" not in project_text:
            failures.append("Apple Silicon target imports duplicate S3TC texture payloads")
        if "textures/vram_compression/import_etc2_astc=true" not in project_text:
            failures.append("Apple Silicon target is missing its ASTC texture payload")


def _audit_ambiguous_reference_archives(failures: list[str]) -> None:
    art_source = ROOT / "art-source"
    if not art_source.exists():
        return
    for path in art_source.rglob("*"):
        normalized = re.sub(r"[^a-z0-9]", "", path.name.casefold())
        if "femalewarrior" in normalized:
            failures.append(
                f"ambiguous-rights female-warrior source must remain outside the production project: "
                f"{path.relative_to(ROOT).as_posix()}"
            )


def _audit_data_resources(failures: list[str]) -> None:
    required = [
        "data/modes/adventure.tres",
        "data/modes/free_roam.tres",
        "data/modes/adventure_rules.tres",
        "data/modes/free_roam_rules.tres",
        "data/quests/bell_at_dawn.tres",
        "data/mounts/alder_courser.tres",
        "data/mounts/grey_destrier.tres",
    ]
    required.extend(f"data/items/{name}.tres" for name in (
        "travellers_bread", "hemp_rope", "dried_venison", "iron_sword",
        "round_shield", "feverroot", "bandit_token", "stolen_supplies",
        "kingsmead_favour", "royal_writ",
    ))
    required.extend(f"data/npc_schedules/{name}.tres" for name in (
        "maud", "osric", "elian", "agnes", "rowan", "tomas", "helena",
        "bren", "aelis", "corin", "mira", "alden",
    ))
    for relative in required:
        if not (ROOT / relative).is_file():
            failures.append(f"missing data-driven resource: {relative}")
    runtime_sources = {
        "scripts/autoload/game_flow.gd": ("res://data/modes/adventure.tres", "res://data/items/"),
        "scripts/autoload/quest_service.gd": ("res://data/quests/bell_at_dawn.tres",),
        "scripts/world/world_builder.gd": ("res://data/mounts/", "res://data/npc_schedules/"),
    }
    for relative, tokens in runtime_sources.items():
        text = (ROOT / relative).read_text(encoding="utf-8", errors="replace")
        for token in tokens:
            if token not in text:
                failures.append(f"runtime does not consume data resource path {token} in {relative}")


def _runtime_source_mtime_ns() -> int:
    newest = 0
    for directory in ("assets", "data", "scenes", "scripts"):
        base = ROOT / directory
        if not base.exists():
            continue
        for path in base.rglob("*"):
            if not path.is_file():
                continue
            newest = max(newest, path.stat().st_mtime_ns)
    for path in (ROOT / "project.godot", ROOT / "export_presets.cfg"):
        if path.exists():
            newest = max(newest, path.stat().st_mtime_ns)
    return newest


def _audit_exported_app(failures: list[str]) -> dict[str, str]:
    if not EXPORTED_BINARY.is_file() or not EXPORTED_PACK.is_file():
        failures.append("missing self-contained exported app: builds/Kingdoms of Aldoria.app")
        return {}
    details = {
        "app_binary_sha256": sha256(EXPORTED_BINARY),
        "pack_sha256": sha256(EXPORTED_PACK),
    }
    try:
        result = subprocess.run(
            ["/usr/bin/lipo", "-archs", str(EXPORTED_BINARY)],
            check=False,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
        architectures = result.stdout.strip().split()
        if result.returncode != 0 or architectures != ["arm64"]:
            failures.append(f"exported macOS executable is not arm64-only (architectures={architectures})")
        else:
            details["architecture"] = "arm64"
    except OSError as exc:
        failures.append(f"unable to inspect exported executable architecture: {exc}")
    try:
        signature = subprocess.run(
            ["/usr/bin/codesign", "--verify", "--deep", "--strict", str(EXPORTED_APP)],
            check=False,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
        if signature.returncode != 0:
            failures.append(f"exported macOS app signature is invalid: {signature.stdout.strip()}")
    except OSError as exc:
        failures.append(f"unable to verify exported app signature: {exc}")
    info_plist = EXPORTED_APP / "Contents" / "Info.plist"
    try:
        with info_plist.open("rb") as stream:
            metadata = plistlib.load(stream)
        if metadata.get("LSArchitecturePriority") != ["arm64"]:
            failures.append("exported app metadata does not declare arm64 as its only architecture priority")
        if metadata.get("LSMinimumSystemVersionByArchitecture") != {"arm64": "11.00"}:
            failures.append("exported app metadata retains non-arm64 minimum-system entries")
        expected_identity = {
            "CFBundleDisplayName": "Kingdoms of Aldoria",
            "CFBundleExecutable": "Kingdoms of Aldoria",
            "CFBundleIdentifier": "com.aldoria.kingdoms",
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": "0.1.0",
        }
        for key, expected in expected_identity.items():
            if metadata.get(key) != expected:
                failures.append(
                    f"exported app metadata {key} is {metadata.get(key)!r}, expected {expected!r}"
                )
    except (OSError, plistlib.InvalidFileException) as exc:
        failures.append(f"unable to inspect exported app architecture metadata: {exc}")
    if EXPORTED_PACK.stat().st_mtime_ns < _runtime_source_mtime_ns():
        failures.append("exported PCK predates current runtime source/assets; final app is stale")
    if not EXPORT_RUN.is_file():
        failures.append("missing checksum-bound export record: tests/evidence/export_run.json")
    else:
        try:
            export_run = json.loads(EXPORT_RUN.read_text(encoding="utf-8"))
            if export_run.get("generated_by") != "tools/release_pipeline.py":
                failures.append("export record was not generated by tools/release_pipeline.py")
            if export_run.get("release_harness_sha256") != sha256(ROOT / "tools/release_pipeline.py"):
                failures.append("release pipeline changed after export")
            godot_version = str(export_run.get("godot_version", ""))
            if not (
                godot_version == REQUIRED_GODOT_VERSION_PREFIX
                or godot_version.startswith(REQUIRED_GODOT_VERSION_PREFIX + ".")
            ):
                failures.append(
                    f"export record used unsupported Godot version: {godot_version!r}"
                )
            else:
                details["godot_version"] = godot_version
            if export_run.get("runtime_source_sha256") != runtime_source_sha256():
                failures.append("exported app belongs to a different runtime source tree")
            for key in ("app_binary_sha256", "pack_sha256", "architecture"):
                if export_run.get(key) != details.get(key):
                    failures.append(f"export record does not match the canonical app ({key})")
        except Exception as exc:
            failures.append(f"unreadable checksum-bound export record: {exc}")
    return details


def _read_performance_evidence(failures: list[str]) -> dict[str, dict[str, Any]]:
    measured: dict[str, dict[str, Any]] = {}
    for key, (name, expected_preset) in PERFORMANCE_LOGS.items():
        path = EVIDENCE_DIR / name
        if not path.is_file():
            failures.append(f"missing raw 1080p renderer measurement: tests/evidence/{name}")
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        folded = text.casefold()
        for token in ("SCRIPT ERROR", "ERROR:", "CRASH", "FATAL", "WARNING:"):
            if token.casefold() in folded:
                failures.append(f"performance log is not clean ({token}): tests/evidence/{name}")
                break
        matches = list(PERFORMANCE_PATTERN.finditer(text))
        if len(matches) != 1:
            failures.append(f"performance log must contain exactly one measured marker: tests/evidence/{name}")
            continue
        values = matches[0].groupdict()
        if values["preset"] != expected_preset:
            failures.append(f"performance log measured wrong preset: tests/evidence/{name}")
        if (int(values["width"]), int(values["height"])) != (1920, 1080):
            failures.append(f"performance viewport is not 1920x1080: tests/evidence/{name}")
        if (int(values["window_width"]), int(values["window_height"])) != (1920, 1080):
            failures.append(f"performance window is not 1920x1080: tests/evidence/{name}")
        if values["rendering_method"] != "forward_plus":
            failures.append(
                f"performance renderer is {values['rendering_method']}, expected forward_plus: "
                f"tests/evidence/{name}"
            )
        scenario_matches = list(PERFORMANCE_SCENARIO_PATTERN.finditer(text))
        expected_scenarios = {"village", "forest", "camp_rain", "inn_interior"}
        if len(expected_scenarios) != PERFORMANCE_SCENARIO_COUNT:
            failures.append("release performance scenario contract is internally inconsistent")
        scenarios: dict[str, dict[str, Any]] = {}
        for scenario_match in scenario_matches:
            scenario = scenario_match.groupdict()
            if scenario["preset"] != expected_preset:
                failures.append(f"performance scenario measured wrong preset: tests/evidence/{name}")
            scenario_name = scenario["name"]
            if scenario_name in scenarios:
                failures.append(f"duplicate performance scenario {scenario_name}: tests/evidence/{name}")
            scenario_frames = int(scenario["frames"])
            if scenario_frames != PERFORMANCE_SCENARIO_SAMPLE_FRAMES:
                failures.append(
                    f"performance scenario {scenario_name} measured {scenario_frames} frames, "
                    f"expected {PERFORMANCE_SCENARIO_SAMPLE_FRAMES}: tests/evidence/{name}"
                )
            scenarios[scenario_name] = {
                "average_fps": float(scenario["average_fps"]),
                "minimum_fps": float(scenario["minimum_fps"]),
                "p99_slow_frame_fps": float(scenario["p99_slow_frame_fps"]),
                "frames": scenario_frames,
            }
        if set(scenarios) != expected_scenarios:
            failures.append(f"performance scenarios incomplete: tests/evidence/{name}")
        if int(values["scenarios"]) != len(expected_scenarios):
            failures.append(f"performance scenario count is incorrect: tests/evidence/{name}")
        if int(values["frames"]) != PERFORMANCE_TOTAL_SAMPLE_FRAMES:
            failures.append(
                f"performance summary measured {values['frames']} frames, "
                f"expected {PERFORMANCE_TOTAL_SAMPLE_FRAMES}: tests/evidence/{name}"
            )
        worst_name = min(scenarios, key=lambda item: scenarios[item]["average_fps"]) if scenarios else ""
        if values["worst_scenario"] != worst_name:
            failures.append(f"performance worst-scenario name mismatch: tests/evidence/{name}")
        if scenarios and abs(float(values["worst_scenario_fps"]) - scenarios[worst_name]["average_fps"]) > 0.011:
            failures.append(f"performance worst-scenario FPS mismatch: tests/evidence/{name}")
        measured[key] = {
            "average_fps": float(values["average_fps"]),
            "minimum_fps": float(values["minimum_fps"]),
            "p99_slow_frame_fps": float(values["p99_slow_frame_fps"]),
            "rendering_method": values["rendering_method"],
            "render_scale": float(values["render_scale"]),
            "taa": int(values["taa"]),
            "frames": int(values["frames"]),
            "worst_scenario": values["worst_scenario"],
            "worst_scenario_fps": float(values["worst_scenario_fps"]),
            "scenarios": scenarios,
            "source_log_sha256": sha256(path),
        }
        _enforce_performance_thresholds(
            expected_preset,
            measured[key],
            failures,
            context=f"raw renderer log tests/evidence/{name}",
        )
    return measured


def _audit_evidence(failures: list[str]) -> None:
    failures.extend(qa_gate_failures(ROOT))
    capture_run_path = EVIDENCE_DIR / "visual_capture_run.json"
    capture_run: dict[str, Any] = {}
    if not capture_run_path.is_file():
        failures.append("missing frozen-source visual capture manifest: tests/evidence/visual_capture_run.json")
    else:
        try:
            capture_run = json.loads(capture_run_path.read_text(encoding="utf-8"))
            if capture_run.get("generated_by") != "tools/capture_visual_evidence.py":
                failures.append("visual capture manifest was not produced by the frozen-source harness")
            if capture_run.get("capture_harness_sha256") != sha256(ROOT / "tools/capture_visual_evidence.py"):
                failures.append("visual capture harness changed after evidence generation")
            if capture_run.get("capture_scene_script_sha256") != sha256(ROOT / "tests/visual_capture.gd"):
                failures.append("visual capture scene changed after evidence generation")
            if capture_run.get("runtime_source_sha256") != runtime_source_sha256():
                failures.append("visual captures belong to a different runtime source tree")
            capture_records = capture_run.get("captures", {})
            expected_capture_records = {
                f"tests/evidence/{name}" for name in REQUIRED_CAPTURES
            }
            if not isinstance(capture_records, dict) or set(capture_records) != expected_capture_records:
                failures.append(
                    f"visual capture manifest must contain exactly {len(REQUIRED_CAPTURES)} required images"
                )
            for name in REQUIRED_CAPTURES:
                path = EVIDENCE_DIR / name
                if path.is_file() and capture_records.get(f"tests/evidence/{name}") != sha256(path):
                    failures.append(f"visual capture checksum mismatch: tests/evidence/{name}")
            if capture_run.get("scopes") != list(CAPTURE_SCOPES):
                failures.append("visual capture manifest has an incomplete or reordered scope set")
            expected_log_records = {
                f"tests/evidence/capture_{scope}_runtime.log" for scope in CAPTURE_SCOPES
            }
            observed_log_records = capture_run.get("logs", {})
            if not isinstance(observed_log_records, dict) or set(observed_log_records) != expected_log_records:
                failures.append("visual capture manifest has an incomplete or extra runtime-log set")
            for scope, items in CAPTURE_SCOPES.items():
                name = f"capture_{scope}_runtime.log"
                path = EVIDENCE_DIR / name
                if not path.is_file() or capture_run.get("logs", {}).get(f"tests/evidence/{name}") != sha256(path):
                    failures.append(f"visual capture runtime-log checksum mismatch: tests/evidence/{name}")
                    continue
                log_text = path.read_text(encoding="utf-8", errors="replace")
                folded = log_text.casefold()
                for token in ("SCRIPT ERROR", "ERROR:", "CRASH", "FATAL", "WARNING:", "CAPTURE FAIL"):
                    if token.casefold() in folded:
                        failures.append(f"visual capture runtime log is not clean ({token}): tests/evidence/{name}")
                        break
                for item in items:
                    marker = f"ALDORIA_CAPTURE_COMPLETE scope={scope} item={item} count=1"
                    if log_text.count(marker) != 1:
                        failures.append(f"visual capture runtime log lacks one completion marker for {scope}/{item}")
                if scope == "npc":
                    expected_pages = [
                        "page=1 ids=maud,osric,elian",
                        "page=2 ids=agnes,rowan,tomas",
                        "page=3 ids=helena,bren,aelis",
                        "page=4 ids=corin,mira,alden",
                    ]
                    observed_pages = re.findall(r"ALDORIA_NPC_CONTACT_SHEET (page=\d+ ids=[a-z,]+)", log_text)
                    if observed_pages != expected_pages:
                        failures.append(
                            "NPC visual evidence does not cover all 12 named residents exactly once "
                            f"in authored order: {observed_pages}"
                        )
                elif scope == "horse":
                    alder_subjects = log_text.count("ALDORIA_HORSE_VISUAL_SUBJECT mount_id=alder_courser")
                    grey_subjects = log_text.count("ALDORIA_HORSE_VISUAL_SUBJECT mount_id=grey_destrier")
                    if alder_subjects != 4 or grey_subjects != 2:
                        failures.append(
                            "horse visual evidence did not render both production mounts "
                            f"(alder={alder_subjects}/4 grey={grey_subjects}/2)"
                        )
        except Exception as exc:
            failures.append(f"unreadable frozen-source visual capture manifest: {exc}")
    # Keep final verification bound to the same complete structural visual gate
    # used before export. This prevents later commands from silently omitting
    # motion/facing, mounted-rider, rain, reflection-stack, or Metal checks.
    failures.extend(
        structural_visual_failures(
            ROOT,
            required_captures=REQUIRED_CAPTURES,
            scoped_items=CAPTURE_SCOPES,
        )
    )
    review_path = EVIDENCE_DIR / "visual_review.json"
    if not review_path.exists():
        failures.append("missing independent visual-review decision: tests/evidence/visual_review.json")
    else:
        try:
            review = json.loads(review_path.read_text(encoding="utf-8"))
            if review.get("approved") is not True:
                blockers = review.get("blockers", [])
                failures.append("independent visual review is not approved" + (f": {'; '.join(map(str, blockers))}" if blockers else ""))
            else:
                blockers = review.get("blockers")
                if not isinstance(blockers, list):
                    failures.append("independent visual review blockers must be an array")
                elif blockers:
                    failures.append("approved independent visual review must have no blockers")
                if not str(review.get("reviewer", "")).strip():
                    failures.append("independent visual review has no reviewer identity")
                if not capture_run_path.is_file() or review.get("capture_run_sha256") != sha256(capture_run_path):
                    failures.append("independent visual review is not bound to the current frozen capture run")
                item_reviews = review.get("items")
                expected_items = set(REQUIRED_CAPTURES)
                if not isinstance(item_reviews, dict) or set(item_reviews) != expected_items:
                    failures.append(
                        f"independent visual review must itemize exactly {len(REQUIRED_CAPTURES)} required captures"
                    )
                else:
                    for name in REQUIRED_CAPTURES:
                        decision = item_reviews.get(name)
                        if not isinstance(decision, dict):
                            failures.append(f"visual review item is not an object: {name}")
                            continue
                        if decision.get("approved") is not True:
                            failures.append(f"visual review item is not approved: {name}")
                        if not str(decision.get("review", "")).strip():
                            failures.append(f"visual review item has no written assessment: {name}")
        except Exception as exc:
            failures.append(f"unreadable independent visual-review decision: {exc}")

    bad_log_tokens = ("SCRIPT ERROR", "ERROR:", "CRASH", "FATAL", "WARNING:")
    runtime_log_hashes: dict[str, list[str]] = {}
    gameplay_markers: dict[str, Any] = {}
    for name, required_mode_marker in REQUIRED_LOGS.items():
        path = EVIDENCE_DIR / name
        if not path.exists():
            failures.append(f"missing acceptance runtime log: tests/evidence/{name}")
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        folded = text.casefold()
        runtime_log_hashes.setdefault(sha256(path), []).append(name)
        for token in bad_log_tokens:
            if token.casefold() in folded:
                failures.append(f"runtime log is not clean ({token}): tests/evidence/{name}")
                break
        if required_mode_marker and ("ALDORIA_ACCEPTANCE_PASS" not in text or required_mode_marker not in text):
            failures.append(f"runtime log lacks its mode-specific acceptance marker: tests/evidence/{name}")
        if not required_mode_marker and len(text.strip()) < 80:
            failures.append(f"exported-app runtime log is too short to establish a launch/run: tests/evidence/{name}")
        if not required_mode_marker and (
            "ALDORIA_ENDURANCE_START" not in text or "ALDORIA_ENDURANCE_PASS" not in text
        ):
            failures.append("exported-app runtime log lacks supervised endurance start/pass markers")
        if not required_mode_marker:
            gameplay_markers = _parse_endurance_markers(text, failures)
    quest_route_path = EVIDENCE_DIR / QUEST_ROUTE_LOG
    if not quest_route_path.is_file():
        failures.append(f"missing clean-save quest-route log: tests/evidence/{QUEST_ROUTE_LOG}")
    else:
        if quest_route_path.stat().st_mtime_ns < quest_route_source_mtime_ns():
            failures.append(
                "quest-route runtime log predates current runtime or route-harness source; rerun strict QA"
            )
        route_text = quest_route_path.read_text(encoding="utf-8", errors="replace")
        route_folded = route_text.casefold()
        runtime_log_hashes.setdefault(sha256(quest_route_path), []).append(QUEST_ROUTE_LOG)
        for token in bad_log_tokens:
            if token.casefold() in route_folded:
                failures.append(
                    f"quest-route runtime log is not clean ({token}): tests/evidence/{QUEST_ROUTE_LOG}"
                )
                break
        route_markers = list(QUEST_ROUTE_PATTERN.finditer(route_text))
        if len(route_markers) != 1:
            failures.append(
                "quest-route runtime log must contain exactly one complete "
                f"ALDORIA_QUEST_ROUTE_PASS marker ({len(route_markers)} found)"
            )
        else:
            route = route_markers[0].groupdict()
            if int(route["stages"]) != 13:
                failures.append("quest-route evidence does not cover all 13 chapters")
            if int(route["interactions"]) != 33:
                failures.append("quest-route evidence does not cover all 33 progression interactions")
            if int(route["teleports"]) != 0:
                failures.append("quest-route evidence used teleportation")
            if float(route["distance"]) < 2500.0 or float(route["authored_direct"]) < 2500.0:
                failures.append("quest-route evidence is shorter than the authored 2.5 km acceptance route")
            if float(route["simulated_seconds"]) <= 0.0:
                failures.append("quest-route evidence has no measured simulated traversal time")
            if not route["outcome"]:
                failures.append("quest-route evidence has no completed outcome")
    for names in runtime_log_hashes.values():
        if len(names) > 1:
            failures.append(f"runtime evidence logs are duplicate files: {', '.join(names)}")

    measured = _read_performance_evidence(failures)
    app_details = _audit_exported_app(failures)
    performance_run: dict[str, Any] = {}
    if not PERFORMANCE_RUN.is_file():
        failures.append("missing checksum-bound performance run: tests/evidence/performance_run.json")
    else:
        try:
            performance_run = json.loads(PERFORMANCE_RUN.read_text(encoding="utf-8"))
            if performance_run.get("generated_by") != "tools/release_pipeline.py":
                failures.append("performance run was not generated by tools/release_pipeline.py")
            if performance_run.get("release_harness_sha256") != sha256(ROOT / "tools/release_pipeline.py"):
                failures.append("release pipeline changed after performance measurement")
            if performance_run.get("performance_probe_sha256") != sha256(ROOT / "scripts/acceptance/performance_probe.gd"):
                failures.append("performance probe changed after measurement")
            if performance_run.get("thresholds") != PERFORMANCE_THRESHOLDS:
                failures.append("performance run used different average/p99/minimum thresholds")
            if performance_run.get("runtime_source_sha256") != runtime_source_sha256():
                failures.append("performance measurements belong to a different runtime source tree")
            if capture_run and performance_run.get("runtime_source_sha256") != capture_run.get("runtime_source_sha256"):
                failures.append("performance measurements and visual captures use different runtime sources")
            for key in ("app_binary_sha256", "pack_sha256", "architecture", "godot_version"):
                if app_details and performance_run.get(key) != app_details.get(key):
                    failures.append(f"performance measurements belong to a different exported app ({key})")
            for _key, (name, _preset) in PERFORMANCE_LOGS.items():
                path = EVIDENCE_DIR / name
                if path.is_file() and performance_run.get("logs", {}).get(f"tests/evidence/{name}") != sha256(path):
                    failures.append(f"performance raw-log checksum mismatch: tests/evidence/{name}")
            if Path(str(performance_run.get("process_executable", ""))).resolve() != EXPORTED_BINARY.resolve():
                failures.append("performance run did not supervise the canonical exported executable")
            for preset in PERFORMANCE_THRESHOLDS:
                proof = performance_run.get("launch_proofs", {}).get(preset, {})
                if Path(str(proof.get("process_executable", ""))).resolve() != EXPORTED_BINARY.resolve():
                    failures.append(f"{preset} performance launch did not use the canonical exported executable")
                if int(proof.get("liveness_samples", 0)) < 1:
                    failures.append(f"{preset} performance launch lacks exact-process liveness evidence")
        except Exception as exc:
            failures.append(f"unreadable checksum-bound performance run: {exc}")
    endurance_path = EVIDENCE_DIR / "endurance_report.json"
    endurance: dict[str, Any] = {}
    if not endurance_path.exists():
        failures.append("missing supervised 30-minute evidence: tests/evidence/endurance_report.json")
    else:
        try:
            endurance = json.loads(endurance_path.read_text(encoding="utf-8"))
            if endurance.get("generated_by") != "tools/release_pipeline.py" or endurance.get("status") != "pass":
                failures.append("endurance report was not produced by the supervised release harness")
            if endurance.get("release_harness_sha256") != sha256(ROOT / "tools/release_pipeline.py"):
                failures.append("release pipeline changed after endurance measurement")
            if endurance.get("endurance_driver_sha256") != sha256(ROOT / "scripts/acceptance/endurance_driver.gd"):
                failures.append("endurance driver changed after the supervised run")
            if int(endurance.get("target_seconds", 0)) < 1800 or int(endurance.get("uninterrupted_seconds", 0)) < 1800:
                failures.append("supervised exported-app run is shorter than 30 minutes")
            runtime_path = EVIDENCE_DIR / "macos_export_runtime.log"
            if runtime_path.exists() and endurance.get("runtime_log_sha256") != sha256(runtime_path):
                failures.append("exported-app runtime log changed after endurance measurement")
            if endurance.get("runtime_source_sha256") != runtime_source_sha256():
                failures.append("endurance evidence belongs to a different runtime source tree")
            for key in ("app_binary_sha256", "pack_sha256", "architecture", "godot_version"):
                if app_details and endurance.get(key) != app_details.get(key):
                    failures.append(f"endurance evidence belongs to a different exported app ({key})")
            if int(endurance.get("liveness_samples", 0)) < 3:
                failures.append("endurance evidence lacks repeated exact-process liveness samples")
            if float(endurance.get("cpu_seconds_delta", 0.0)) < 1.0 or int(endurance.get("cpu_progress_observations", 0)) < 3:
                failures.append("endurance evidence lacks exported-process execution progress")
            if Path(str(endurance.get("process_executable", ""))).resolve() != EXPORTED_BINARY.resolve():
                failures.append("endurance evidence did not supervise the canonical exported executable")
            endurance_target = int(endurance.get("target_seconds", 0))
            start_markers = gameplay_markers.get("start", [])
            if len(start_markers) == 1:
                start = start_markers[0]
                if int(start.get("version", 0)) != 1:
                    failures.append("gameplay endurance START uses unsupported marker version")
                if int(start.get("target_seconds", 0)) != endurance_target:
                    failures.append(
                        "gameplay endurance START target does not match endurance report"
                    )
                if int(start.get("test_mode", -1)) != 0:
                    failures.append("gameplay endurance evidence used the test driver")
                if int(start.get("npc_count", -1)) < 12:
                    failures.append("gameplay endurance world has fewer than 12 named NPCs")
                if int(start.get("horse_count", -1)) < 2:
                    failures.append("gameplay endurance world has fewer than two rideable horses")
            if int(endurance.get("heartbeat_count", 0)) < endurance_target // 12:
                failures.append("endurance evidence has too few gameplay heartbeats")
            if float(endurance.get("max_heartbeat_observation_gap_seconds", 999.0)) > ENDURANCE_STALE_LIMIT_SECONDS:
                failures.append("endurance evidence contains a stale gameplay heartbeat gap")
            final_markers = gameplay_markers.get("final", [])
            heartbeats = gameplay_markers.get("heartbeats", [])
            if int(endurance.get("heartbeat_count", -1)) != len(heartbeats):
                failures.append("endurance report heartbeat count does not match raw runtime markers")
            if len(final_markers) == 1:
                final = final_markers[0]
                if (
                    final.get("status") != "complete"
                    or final.get("reason") != "target_elapsed"
                    or float(final.get("elapsed", 0.0)) < ENDURANCE_REQUIRED_SECONDS
                ):
                    failures.append("gameplay endurance FINAL marker does not establish completion")
                progress = endurance.get("gameplay_progress", {})
                for field, minimum in _gameplay_thresholds(endurance_target).items():
                    if float(final.get(field, -1.0)) < minimum:
                        failures.append(f"raw gameplay endurance progress is below threshold ({field})")
                    if abs(float(progress.get(field, -1.0)) - float(final.get(field, -2.0))) > 0.011:
                        failures.append(f"endurance report gameplay metric does not match raw FINAL marker ({field})")
                for field in ("rider_failures", "facing_failures"):
                    if int(final.get(field, -1)) != 0 or int(progress.get(field, -1)) != 0:
                        failures.append(f"endurance evidence contains gameplay failures ({field})")
                for field in ("mounts", "dismounts"):
                    if int(final.get(field, 0)) < 1 or int(progress.get(field, 0)) < 1:
                        failures.append(f"endurance evidence lacks successful {field}")
        except Exception as exc:
            failures.append(f"unreadable endurance report: {exc}")

    report_path = EVIDENCE_DIR / "performance_report.json"
    if not report_path.exists():
        failures.append("missing M2/8GB performance and 30-minute-run report: tests/evidence/performance_report.json")
        return
    try:
        report = json.loads(report_path.read_text(encoding="utf-8"))
        if report.get("generated_by") != "tools/release_pipeline.py":
            failures.append("performance report was not derived by tools/release_pipeline.py")
        if report.get("resolution") != "1920x1080":
            failures.append("performance report resolution is not 1920x1080")
        if app_details and report.get("godot_version") != app_details.get("godot_version"):
            failures.append("performance report Godot version does not match the exported app record")
        if report.get("runtime_source_sha256") != runtime_source_sha256():
            failures.append("performance report belongs to a different runtime source tree")
        if not EXPORT_RUN.is_file() or report.get("export_run_sha256") != sha256(EXPORT_RUN):
            failures.append("performance report export-record checksum mismatch")
        if not PERFORMANCE_RUN.is_file() or report.get("performance_run_sha256") != sha256(PERFORMANCE_RUN):
            failures.append("performance report measured-run checksum mismatch")
        if int(report.get("uninterrupted_seconds", 0)) < 1800:
            failures.append("uninterrupted exported-app run is shorter than 30 minutes")
        quality = report.get("quality", {})
        performance = report.get("performance", {})
        _enforce_performance_thresholds("Quality", quality, failures, context="performance report")
        _enforce_performance_thresholds("Performance", performance, failures, context="performance report")
        if report.get("performance_thresholds") != PERFORMANCE_THRESHOLDS:
            failures.append("performance report used different average/p99/minimum thresholds")
        if performance_run and report.get("performance_launch_proofs") != performance_run.get("launch_proofs"):
            failures.append("performance report exported-process launch proof mismatch")
        if str(report.get("hardware", "")).lower().find("m2") < 0 or str(report.get("memory", "")).lower().find("8") < 0:
            failures.append("performance report does not identify the required M2/8GB test hardware")
        for key, section in (("quality", quality), ("performance", performance)):
            raw = measured.get(key)
            if raw is None:
                continue
            for metric in ("average_fps", "minimum_fps", "p99_slow_frame_fps", "render_scale", "taa", "frames", "worst_scenario_fps"):
                if abs(float(section.get(metric, -1.0)) - float(raw[metric])) > 0.011:
                    failures.append(f"performance report {key}.{metric} does not match its raw renderer log")
            if section.get("rendering_method") != raw["rendering_method"]:
                failures.append(f"performance report {key}.rendering_method does not match its raw renderer log")
            if section.get("worst_scenario") != raw["worst_scenario"] or section.get("scenarios") != raw["scenarios"]:
                failures.append(f"performance report {key} scenario evidence does not match its raw renderer log")
            if section.get("source_log_sha256") != raw["source_log_sha256"]:
                failures.append(f"performance report {key} raw-log checksum mismatch")
        report_endurance = report.get("endurance", {})
        if endurance:
            if report_endurance.get("source_report_sha256") != sha256(endurance_path):
                failures.append("performance report endurance checksum mismatch")
            for key in (
                "runtime_log_sha256", "runtime_source_sha256", "app_binary_sha256", "pack_sha256",
                "architecture", "godot_version", "liveness_samples", "cpu_seconds_delta",
                "cpu_progress_observations", "heartbeat_count",
                "max_heartbeat_observation_gap_seconds", "heartbeat_stale_limit_seconds", "gameplay_progress",
            ):
                if report_endurance.get(key) != endurance.get(key):
                    failures.append(f"performance report endurance metadata mismatch ({key})")
    except Exception as exc:
        failures.append(f"unreadable performance report: {exc}")


def main() -> int:
    failures: list[str] = []
    records = _audit_manifest_and_assets(failures)
    _audit_runtime_models(failures)
    _audit_authored_world_rebuild(failures)
    _audit_scene_construction(failures)
    _audit_export_configuration(failures)
    _audit_ambiguous_reference_archives(failures)
    _audit_data_resources(failures)
    _audit_evidence(failures)
    if failures:
        for failure in failures:
            print(f"FAIL: {failure}")
        print(f"ALDORIA_ASSET_AUDIT_FAIL ({len(failures)} failures)")
        return 1
    print(f"ALDORIA_ASSET_AUDIT_PASS ({len(records)} manifest records; strict visual/runtime gates satisfied)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
