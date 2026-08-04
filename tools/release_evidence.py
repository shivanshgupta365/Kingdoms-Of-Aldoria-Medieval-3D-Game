#!/usr/bin/env python3
"""Checksum-bound QA and pre-export visual evidence helpers.

The release commands are intentionally callable one stage at a time.  This
module makes those entry points preserve the same ordering guarantees as the
full orchestrator: current runtime QA must exist before capture/export, and a
capture set must be structurally valid before it can reach visual approval.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Mapping, Sequence

from PIL import Image, ImageStat


QA_SCHEMA_VERSION = 1
QA_RUN_RELATIVE = Path("tests/evidence/qa_run.json")
ASSET_MANIFEST_RELATIVE = Path("assets/licenses/asset-manifest.json")
EVIDENCE_HARNESS_RELATIVE = Path("tools/release_evidence.py")
QA_STAGES = (
    "editor_compile",
    "unit_runtime",
    "hud_navigation",
    "adventure_runtime",
    "free_roam_runtime",
    "quest_route_runtime",
    "endurance_driver",
    "endurance_parser",
)
QA_LOG_PATTERNS: Mapping[str, str | None] = {
    "tests/evidence/editor_compile.log": None,
    "tests/evidence/unit_runtime.log": r"^ALDORIA_TESTS_PASS\s*$",
    "tests/evidence/hud_navigation.log": (
        r"^ALDORIA_HUD_NAVIGATION_PASS "
        r"pause,controls_rebinding,compass,reference,dialogue,choice,shop "
        r"keyboard_gamepad_focus=verified\s*$"
    ),
    "tests/evidence/adventure_runtime.log": (
        r"^ALDORIA_ACCEPTANCE_PASS\s+mode=adventure "
        r"runtime_interactions=verified\s*$"
    ),
    "tests/evidence/free_roam_runtime.log": (
        r"^ALDORIA_ACCEPTANCE_PASS\s+mode=free_roam "
        r"runtime_interactions=verified\s*$"
    ),
    "tests/evidence/quest_route_runtime.log": (
        r"^ALDORIA_QUEST_ROUTE_PASS .*stages=13 interactions=33 teleports=0.*$"
    ),
    "tests/evidence/endurance_driver.log": (
        r"^ALDORIA_GAMEPLAY_ENDURANCE_FINAL status=pass .*$"
    ),
    "tests/evidence/endurance_parser.log": (
        r"^ALDORIA_ENDURANCE_PARSER_TEST_PASS valid=accepted stale=rejected\s*$"
    ),
}
QA_BAD_LOG_TOKENS = (
    "SCRIPT ERROR",
    "ERROR:",
    "CRASH",
    "FATAL",
    "WARNING:",
    "FAIL:",
    "ALDORIA_TESTS_FAIL",
    "ALDORIA_ACCEPTANCE_FAIL",
)
VISUAL_BAD_LOG_TOKENS = (
    "SCRIPT ERROR",
    "ERROR:",
    "CRASH",
    "FATAL",
    "WARNING:",
    "CAPTURE FAIL",
    "timeout waiting for fence",
)
VISUAL_NEAR_IDENTICAL_PAIRS = (
    ("player_idle_pose.png", "player_walk_pose.png"),
    ("player_walk_pose.png", "player_run_pose.png"),
    ("player_idle_pose.png", "player_block_pose.png"),
    ("horse_closeup.png", "horse_walk_pose.png"),
    ("horse_walk_pose.png", "horse_gallop_pose.png"),
)
PRODUCTION_VISUAL_ITEMS = frozenset({
    "player_closeup", "player_idle_pose", "player_walk_pose", "player_run_pose",
    "player_block_pose", "player_move_forward", "player_strafe_right",
    "horse_closeup", "horse_walk_pose", "horse_gallop_pose", "mounted_rider",
    "grey_horse_closeup", "mounted_grey_rider",
    "npc_faces", "npc_faces_02", "npc_faces_03", "npc_faces_04",
    "village_street", "forest", "interior", "rain", "combat",
})


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _hash_paths(root: Path, paths: Sequence[Path]) -> str:
    digest = hashlib.sha256()
    for path in sorted(paths, key=lambda item: item.relative_to(root).as_posix()):
        relative = path.relative_to(root).as_posix().encode("utf-8")
        digest.update(len(relative).to_bytes(4, "big"))
        digest.update(relative)
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
    return digest.hexdigest()


def qa_runtime_source_sha256(root: Path) -> str:
    """Hash runtime inputs while allowing the post-QA manifest refresh.

    The deterministic license manifest is deliberately refreshed after Godot
    imports have settled.  It is checked and included by the later full runtime
    source hash, but excluding it here keeps that required refresh from making
    the immediately preceding QA record stale.
    """
    paths: list[Path] = []
    for directory in ("assets", "data", "scenes", "scripts"):
        base = root / directory
        if not base.exists():
            continue
        paths.extend(
            path
            for path in base.rglob("*")
            if path.is_file()
            and path.relative_to(root) != ASSET_MANIFEST_RELATIVE
        )
    paths.extend(
        path
        for path in (root / "project.godot", root / "export_presets.cfg")
        if path.is_file()
    )
    return _hash_paths(root, paths)


def qa_harness_sha256(root: Path) -> str:
    paths: list[Path] = []
    tests = root / "tests"
    if tests.exists():
        paths.extend(
            path
            for path in tests.rglob("*")
            if path.is_file()
            and path.suffix != ".import"
            and "evidence" not in path.relative_to(tests).parts
            and "__pycache__" not in path.relative_to(tests).parts
        )
    return _hash_paths(root, paths)


def _qa_log_failures(root: Path) -> tuple[list[str], dict[str, str]]:
    failures: list[str] = []
    hashes: dict[str, str] = {}
    for relative, pattern in QA_LOG_PATTERNS.items():
        path = root / relative
        if not path.is_file():
            failures.append(f"missing strict-QA log: {relative}")
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        folded = text.casefold()
        for token in QA_BAD_LOG_TOKENS:
            if token.casefold() in folded:
                failures.append(f"strict-QA log is not clean ({token}): {relative}")
                break
        if pattern is not None:
            count = len(re.findall(pattern, text, flags=re.MULTILINE))
            if count != 1:
                failures.append(
                    f"strict-QA log must contain exactly one required marker "
                    f"({count} found): {relative}"
                )
        hashes[relative] = sha256(path)
    return failures, hashes


def write_qa_run(root: Path, *, expected_source_sha256: str) -> Path:
    current_source = qa_runtime_source_sha256(root)
    if current_source != expected_source_sha256:
        raise RuntimeError(
            "runtime source changed after the strict-QA source freeze "
            f"({expected_source_sha256} != {current_source})"
        )
    failures, log_hashes = _qa_log_failures(root)
    if failures:
        raise RuntimeError("cannot record strict-QA pass: " + "; ".join(failures))
    release_harness = root / "tools/release_pipeline.py"
    if not release_harness.is_file():
        raise RuntimeError("missing release harness: tools/release_pipeline.py")
    evidence_harness = root / EVIDENCE_HARNESS_RELATIVE
    if not evidence_harness.is_file():
        raise RuntimeError("missing evidence harness: tools/release_evidence.py")
    payload: dict[str, Any] = {
        "schema_version": QA_SCHEMA_VERSION,
        "generated_by": "tests/run_strict_qa.sh",
        "generated_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "qa_runtime_source_sha256": current_source,
        "qa_harness_sha256": qa_harness_sha256(root),
        "release_harness_sha256": sha256(release_harness),
        "evidence_harness_sha256": sha256(evidence_harness),
        "stages": list(QA_STAGES),
        "logs": log_hashes,
    }
    destination = root / QA_RUN_RELATIVE
    destination.parent.mkdir(parents=True, exist_ok=True)
    temporary = destination.with_name(destination.name + ".tmp")
    temporary.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(temporary, destination)
    return destination


def qa_gate_failures(root: Path) -> list[str]:
    path = root / QA_RUN_RELATIVE
    if not path.is_file():
        return ["missing checksum-bound strict-QA record: tests/evidence/qa_run.json"]
    try:
        record = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        return [f"unreadable checksum-bound strict-QA record: {exc}"]
    failures: list[str] = []
    if record.get("schema_version") != QA_SCHEMA_VERSION:
        failures.append("strict-QA record schema is unsupported")
    if record.get("generated_by") != "tests/run_strict_qa.sh":
        failures.append("strict-QA record was not generated by tests/run_strict_qa.sh")
    if record.get("qa_runtime_source_sha256") != qa_runtime_source_sha256(root):
        failures.append("strict-QA record belongs to a different runtime source tree")
    if record.get("qa_harness_sha256") != qa_harness_sha256(root):
        failures.append("strict-QA harness changed after the recorded pass")
    release_harness = root / "tools/release_pipeline.py"
    if not release_harness.is_file() or record.get("release_harness_sha256") != sha256(release_harness):
        failures.append("release harness changed after the recorded strict-QA pass")
    evidence_harness = root / EVIDENCE_HARNESS_RELATIVE
    if not evidence_harness.is_file() or record.get("evidence_harness_sha256") != sha256(evidence_harness):
        failures.append("evidence harness changed after the recorded strict-QA pass")
    if record.get("stages") != list(QA_STAGES):
        failures.append("strict-QA stages are incomplete or reordered")
    log_failures, observed_hashes = _qa_log_failures(root)
    failures.extend(log_failures)
    recorded_hashes = record.get("logs", {})
    if not isinstance(recorded_hashes, dict) or set(recorded_hashes) != set(QA_LOG_PATTERNS):
        failures.append("strict-QA record has an incomplete or extra log set")
    else:
        for relative, observed in observed_hashes.items():
            if recorded_hashes.get(relative) != observed:
                failures.append(f"strict-QA log changed after the recorded pass: {relative}")
    return failures


def require_fresh_qa_state(root: Path) -> None:
    failures = qa_gate_failures(root)
    if failures:
        raise RuntimeError("strict-QA release gate failed: " + "; ".join(failures))


def structural_visual_failures(
    root: Path,
    *,
    required_captures: Sequence[str],
    scoped_items: Mapping[str, Sequence[str]],
) -> list[str]:
    """Validate capture files/logs before review can authorize an export."""
    evidence = root / "tests/evidence"
    failures: list[str] = []
    capture_hashes: dict[str, list[str]] = {}
    for name in required_captures:
        path = evidence / name
        if not path.is_file():
            failures.append(f"missing required visual capture: tests/evidence/{name}")
            continue
        try:
            with Image.open(path) as image:
                image.load()
                if image.width < 1280 or image.height < 720:
                    failures.append(
                        f"capture below 1280x720: tests/evidence/{name} ({image.size})"
                    )
                luminance = image.convert("L")
                statistics = ImageStat.Stat(luminance)
                if statistics.mean[0] < 12.0 or statistics.stddev[0] < 10.0:
                    failures.append(f"capture is blank/too dark/too flat: tests/evidence/{name}")
            capture_hashes.setdefault(sha256(path), []).append(name)
        except Exception as exc:
            failures.append(f"unreadable visual capture: tests/evidence/{name} ({exc})")
    for names in capture_hashes.values():
        if len(names) > 1:
            failures.append(f"visual captures are duplicate files: {', '.join(names)}")

    required_set = set(required_captures)
    for first_name, second_name in VISUAL_NEAR_IDENTICAL_PAIRS:
        if first_name not in required_set or second_name not in required_set:
            continue
        first_path, second_path = evidence / first_name, evidence / second_name
        if not first_path.is_file() or not second_path.is_file():
            continue
        try:
            with Image.open(first_path) as first_image, Image.open(second_path) as second_image:
                first = first_image.convert("RGB")
                second = second_image.convert("RGB")
                if first.size != second.size:
                    continue
                first_bytes, second_bytes = first.tobytes(), second.tobytes()
                mean_difference = sum(
                    abs(first_value - second_value)
                    for first_value, second_value in zip(first_bytes, second_bytes)
                ) / max(1, len(first_bytes))
                if mean_difference < 1.5:
                    failures.append(
                        "pose captures are visually near-identical "
                        f"({mean_difference:.2f}/255): {first_name}, {second_name}"
                    )
        except Exception as exc:
            failures.append(f"unable to compare pose captures {first_name}/{second_name}: {exc}")

    for scope, items in scoped_items.items():
        relative = f"tests/evidence/capture_{scope}_runtime.log"
        path = root / relative
        if not path.is_file():
            failures.append(f"missing visual capture runtime log: {relative}")
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        folded = text.casefold()
        for token in VISUAL_BAD_LOG_TOKENS:
            if token.casefold() in folded:
                failures.append(f"visual capture runtime log is not clean ({token}): {relative}")
                break
        for item in items:
            marker = f"ALDORIA_CAPTURE_COMPLETE scope={scope} item={item} count=1"
            if text.count(marker) != 1:
                failures.append(
                    f"visual capture runtime log must contain one completion marker for {scope}/{item}"
                )
            if item in PRODUCTION_VISUAL_ITEMS:
                reflection_marker = (
                    f"ALDORIA_PRODUCTION_REFLECTION_STACK item={item} "
                    "hdri=1 sky=1 sky_quality=1 radiance_256=1 ssr=1 sdfgi=1 ssil=1 ssao=1 "
                    "lightmap_target=1 probes=0 taa=1 render_scale=1.00 "
                    "warmup_frames=40 own_world_3d=1"
                )
                if text.count(reflection_marker) != 1:
                    failures.append(
                        f"visual capture lacks production HDRI/Quality reflection proof for {scope}/{item}"
                    )
        if scope == "player":
            for item in ("player_move_forward", "player_strafe_right"):
                if item not in items:
                    continue
                matches = re.findall(
                    rf"^ALDORIA_PLAYER_MOTION_EVIDENCE item={re.escape(item)} "
                    r"distance=([0-9.]+) facing_dot=([-0-9.]+) start_marker=1\s*$",
                    text,
                    flags=re.MULTILINE,
                )
                if len(matches) != 1:
                    failures.append(
                        f"player capture lacks one displacement/facing/start-marker proof for {item}"
                    )
                    continue
                distance, facing_dot = (float(value) for value in matches[0])
                if distance <= 0.65 or facing_dot <= 0.9:
                    failures.append(
                        f"player capture motion proof failed for {item} "
                        f"(distance={distance:.3f} facing_dot={facing_dot:.3f})"
                    )
        elif scope == "npc":
            expected_pages = [
                "page=1 ids=maud,osric,elian",
                "page=2 ids=agnes,rowan,tomas",
                "page=3 ids=helena,bren,aelis",
                "page=4 ids=corin,mira,alden",
            ]
            observed_pages = re.findall(
                r"ALDORIA_NPC_CONTACT_SHEET (page=\d+ ids=[a-z,]+)", text
            )
            if observed_pages != expected_pages:
                failures.append(
                    "NPC capture log does not cover all 12 residents exactly once in authored order"
                )
        elif scope == "horse":
            alder_subjects = text.count(
                "ALDORIA_HORSE_VISUAL_SUBJECT mount_id=alder_courser"
            )
            grey_subjects = text.count(
                "ALDORIA_HORSE_VISUAL_SUBJECT mount_id=grey_destrier"
            )
            if alder_subjects != 4 or grey_subjects != 2:
                failures.append(
                    "horse capture log did not render both production mounts "
                    f"(alder={alder_subjects}/4 grey={grey_subjects}/2)"
                )
            for mount_id, item, rider_animation in (
                ("alder_courser", "mounted_rider", "RideGallop"),
                ("grey_destrier", "mounted_grey_rider", "RideTrot"),
            ):
                if item not in items:
                    continue
                marker = (
                    f"ALDORIA_MOUNTED_CAPTURE mount_id={mount_id} "
                    f"visible=1 aligned=1 seated=1 animation={rider_animation} "
                    "gait_set=1 sit_fallback=0 production_transition=1 "
                    "phase_sync=1 speed_sync=1"
                )
                if text.count(marker) != 1:
                    failures.append(
                        f"mounted capture lacks exact gait-specific rider proof for {mount_id}"
                    )
        elif scope == "world" and "rain" in items:
            if text.count(
                "ALDORIA_RAIN_CAPTURE weather=rain particles=1 splashes=1 puddles=1"
            ) != 1:
                failures.append(
                    "rain capture lacks active production particles/splashes/puddles proof"
                )
    return failures


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("source-hash")
    record = subparsers.add_parser("record-qa")
    record.add_argument("--expected-source-sha256", required=True)
    subparsers.add_parser("verify-qa")
    return parser


def main() -> int:
    args = _parser().parse_args()
    root = args.root.resolve()
    try:
        if args.command == "source-hash":
            print(qa_runtime_source_sha256(root))
        elif args.command == "record-qa":
            path = write_qa_run(root, expected_source_sha256=args.expected_source_sha256)
            print(f"ALDORIA_QA_RECORD_PASS path={path} source_sha256={args.expected_source_sha256}")
        else:
            require_fresh_qa_state(root)
            print(f"ALDORIA_QA_RECORD_VERIFIED path={root / QA_RUN_RELATIVE}")
        return 0
    except (OSError, RuntimeError, ValueError, json.JSONDecodeError) as exc:
        print(f"ALDORIA_QA_RECORD_FAIL: {exc}", file=os.sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
