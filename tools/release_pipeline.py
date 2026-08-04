#!/usr/bin/env python3
"""Measured macOS release pipeline for Aldoria.

This script never invents acceptance values. It exports a staged Apple Silicon
app, records raw Forward+ renderer probes, supervises the exact exported binary
for the required uninterrupted run, and derives the JSON report from those raw
artifacts. The default endurance duration is deliberately fixed at 30 minutes.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from capture_visual_evidence import REQUIRED_CAPTURES, SCOPED_ITEMS, SCOPES
from release_common import assert_renderer_exclusive, process_executable
from release_evidence import require_fresh_qa_state, structural_visual_failures


ROOT = Path(__file__).resolve().parents[1]
EVIDENCE = ROOT / "tests" / "evidence"
BUILD_DIR = ROOT / "builds"
APP = BUILD_DIR / "Kingdoms of Aldoria.app"
STAGING_APP = BUILD_DIR / "Kingdoms of Aldoria.release-staging.app"
PREVIOUS_APP = BUILD_DIR / "Kingdoms of Aldoria.previous.app"
APP_EXECUTABLE = APP / "Contents" / "MacOS" / "Kingdoms of Aldoria"
APP_PACK = APP / "Contents" / "Resources" / "Kingdoms of Aldoria.pck"
EXPORT_RUN = EVIDENCE / "export_run.json"
PERFORMANCE_RUN = EVIDENCE / "performance_run.json"
VISUAL_CAPTURE_RUN = EVIDENCE / "visual_capture_run.json"
VISUAL_REVIEW = EVIDENCE / "visual_review.json"
RELEASE_HARNESS = Path(__file__).resolve()
CAPTURE_HARNESS = ROOT / "tools" / "capture_visual_evidence.py"
CAPTURE_SCENE_SCRIPT = ROOT / "tests" / "visual_capture.gd"
PERFORMANCE_PROBE = ROOT / "scripts" / "acceptance" / "performance_probe.gd"
ENDURANCE_DRIVER = ROOT / "scripts" / "acceptance" / "endurance_driver.gd"
PRESET = "macOS Apple Silicon"
REQUIRED_GODOT_VERSION_PREFIX = "4.6.2.stable"
REQUIRED_SECONDS = 1800
RENDERER_COOLDOWN_SECONDS = 10.0
ENDURANCE_STARTUP_GRACE_SECONDS = 120.0
ENDURANCE_HEARTBEAT_STALE_SECONDS = 35.0
PERFORMANCE_LOGS = {
    "Quality": EVIDENCE / "performance_quality.log",
    "Performance": EVIDENCE / "performance_fast.log",
}
# Average floors are the public 1080p targets. The lower p99 and minimum floors
# tolerate isolated startup/OS noise while still rejecting recurring hitches
# (p99) and severe single-frame stalls (minimum) in every measured scenario.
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
BAD_LOG_TOKENS = ("SCRIPT ERROR", "ERROR:", "CRASH", "FATAL", "WARNING:")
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


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def runtime_source_sha256() -> str:
    digest = hashlib.sha256()
    paths: list[Path] = []
    for directory in ("assets", "data", "scenes", "scripts"):
        base = ROOT / directory
        if base.exists():
            # Godot import sidecars contain shipping-affecting compression,
            # LOD, animation, tangent, and light-bake settings. Treat them as
            # runtime source rather than allowing those settings to drift
            # behind an otherwise unchanged release hash.
            paths.extend(path for path in base.rglob("*") if path.is_file())
    paths.extend(path for path in (ROOT / "project.godot", ROOT / "export_presets.cfg") if path.is_file())
    for path in sorted(paths, key=lambda item: item.relative_to(ROOT).as_posix()):
        relative = path.relative_to(ROOT).as_posix().encode("utf-8")
        digest.update(len(relative).to_bytes(4, "big"))
        digest.update(relative)
        with path.open("rb") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
    return digest.hexdigest()


def visual_gate_failures(*, require_approval: bool) -> list[str]:
    """Return reasons the frozen visual evidence cannot authorize an export.

    The release audit also checks this evidence at the end, but an end-only
    check is too late: it would allow export, performance, and a 30-minute run
    to proceed before an independent reviewer has accepted the exact capture
    set.  Keep this pre-export gate checksum-bound to the current source and
    capture harness so a stale approval can never be reused.
    """
    failures: list[str] = []
    if not VISUAL_CAPTURE_RUN.is_file():
        return ["missing frozen visual capture manifest"]
    try:
        capture = json.loads(VISUAL_CAPTURE_RUN.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        return [f"unreadable frozen visual capture manifest: {exc}"]
    if capture.get("generated_by") != "tools/capture_visual_evidence.py":
        failures.append("visual capture manifest was not generated by the frozen-source harness")
    if capture.get("runtime_source_sha256") != runtime_source_sha256():
        failures.append("visual captures belong to a different runtime source tree")
    if capture.get("capture_harness_sha256") != sha256(CAPTURE_HARNESS):
        failures.append("visual capture harness changed after capture")
    if capture.get("capture_scene_script_sha256") != sha256(CAPTURE_SCENE_SCRIPT):
        failures.append("visual capture scene changed after capture")
    if capture.get("scopes") != list(SCOPES):
        failures.append("visual capture scopes are incomplete or reordered")
    expected_captures = {f"tests/evidence/{name}" for name in REQUIRED_CAPTURES}
    capture_records = capture.get("captures", {})
    if not isinstance(capture_records, dict) or set(capture_records) != expected_captures:
        failures.append(
            f"visual capture manifest must contain exactly {len(REQUIRED_CAPTURES)} required images"
        )
    else:
        for name in REQUIRED_CAPTURES:
            path = EVIDENCE / name
            relative = f"tests/evidence/{name}"
            if not path.is_file() or capture_records.get(relative) != sha256(path):
                failures.append(f"visual capture is missing or checksum-mismatched: {relative}")
    expected_logs = {f"tests/evidence/capture_{scope}_runtime.log" for scope in SCOPES}
    log_records = capture.get("logs", {})
    if not isinstance(log_records, dict) or set(log_records) != expected_logs:
        failures.append("visual capture manifest has an incomplete or extra runtime-log set")
    else:
        for relative, expected_hash in log_records.items():
            path = ROOT / relative
            if not path.is_file() or expected_hash != sha256(path):
                failures.append(f"visual capture runtime log is missing or checksum-mismatched: {relative}")
    failures.extend(
        structural_visual_failures(
            ROOT,
            required_captures=REQUIRED_CAPTURES,
            scoped_items=SCOPED_ITEMS,
        )
    )
    if not require_approval:
        return failures
    if not VISUAL_REVIEW.is_file():
        failures.append("missing independent visual-review decision")
        return failures
    try:
        review = json.loads(VISUAL_REVIEW.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        failures.append(f"unreadable independent visual-review decision: {exc}")
        return failures
    if review.get("approved") is not True:
        failures.append("independent visual review has not approved this capture set")
    blockers = review.get("blockers")
    if not isinstance(blockers, list):
        failures.append("independent visual review blockers must be an array")
    elif review.get("approved") is True and blockers:
        failures.append("approved independent visual review must have no blockers")
    if not str(review.get("reviewer", "")).strip():
        failures.append("independent visual review has no reviewer identity")
    if review.get("capture_run_sha256") != sha256(VISUAL_CAPTURE_RUN):
        failures.append("independent visual review is not bound to the current capture manifest")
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
    return failures


def require_visual_release_gate(*, require_approval: bool = True) -> None:
    failures = visual_gate_failures(require_approval=require_approval)
    if failures:
        raise RuntimeError("visual release gate failed: " + "; ".join(failures))


def write_json_atomic(path: Path, payload: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_text(json.dumps(payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(temporary, path)


def write_bytes_atomic(path: Path, payload: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_bytes(payload)
    os.replace(temporary, path)


def godot_binary() -> Path:
    configured = os.environ.get("GODOT_BIN") or os.environ.get("GODOT")
    candidate = Path(configured).expanduser() if configured else ROOT.parent / ".tools" / "godot" / "Godot.app" / "Contents" / "MacOS" / "Godot"
    candidate = candidate.resolve()
    if not candidate.is_file() or not os.access(candidate, os.X_OK):
        raise RuntimeError(f"Godot executable not found or not executable: {candidate}")
    return candidate


def require_godot_version(version: str) -> str:
    """Accept only the frozen Godot 4.6.2 stable release line."""
    observed = version.strip().splitlines()[0] if version.strip() else ""
    if not (
        observed == REQUIRED_GODOT_VERSION_PREFIX
        or observed.startswith(REQUIRED_GODOT_VERSION_PREFIX + ".")
    ):
        raise RuntimeError(
            f"release requires Godot {REQUIRED_GODOT_VERSION_PREFIX}, observed {observed!r}"
        )
    return observed


def verified_godot_binary() -> tuple[Path, str]:
    """Resolve the editor once and fail before QA/export on a version drift."""
    binary = godot_binary()
    result = subprocess.run(
        [str(binary), "--version"],
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(
            f"unable to verify Godot release version (exit={result.returncode}): "
            f"{result.stdout.strip()}"
        )
    return binary, require_godot_version(result.stdout)


def run_checked(command: list[str], *, label: str, capture: bool = False) -> subprocess.CompletedProcess[str]:
    print(f"ALDORIA_RELEASE_STEP {label}", flush=True)
    result = subprocess.run(
        command,
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.STDOUT if capture else None,
        check=False,
    )
    if result.returncode != 0:
        if result.stdout:
            print(result.stdout, file=sys.stderr)
        raise RuntimeError(f"{label} exited {result.returncode}")
    return result


def run_renderer_checked(command: list[str], *, label: str) -> None:
    """Run a renderer and abort if any competing renderer/writer appears."""
    print(f"ALDORIA_RELEASE_STEP {label}", flush=True)
    process = subprocess.Popen(command, cwd=ROOT)
    try:
        while process.poll() is None:
            assert_renderer_exclusive(ignore_pids={process.pid})
            time.sleep(1.0)
        assert_renderer_exclusive()
    except Exception:
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=5)
        # A rejected/failed renderer can still leave Metal command buffers in
        # flight. Do not let an immediate retry inherit that driver state.
        time.sleep(RENDERER_COOLDOWN_SECONDS)
        assert_renderer_exclusive()
        raise
    time.sleep(RENDERER_COOLDOWN_SECONDS)
    assert_renderer_exclusive()
    if process.returncode != 0:
        raise RuntimeError(f"{label} exited {process.returncode}")


def runtime_source_mtime_ns() -> int:
    newest = 0
    roots = [ROOT / name for name in ("assets", "data", "scenes", "scripts")]
    for base in roots:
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


def verify_arm64_app(app: Path = APP) -> dict[str, str]:
    executable = app / "Contents" / "MacOS" / "Kingdoms of Aldoria"
    pack = app / "Contents" / "Resources" / "Kingdoms of Aldoria.pck"
    info_plist = app / "Contents" / "Info.plist"
    if not executable.is_file() or not pack.is_file() or not info_plist.is_file():
        raise RuntimeError(f"export is incomplete: {app}")
    architectures = run_checked(["/usr/bin/lipo", "-archs", str(executable)], label="inspect executable architecture", capture=True).stdout.strip().split()
    if architectures != ["arm64"]:
        raise RuntimeError(f"exported executable is not arm64-only: {architectures}")
    run_checked(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], label="verify app signature", capture=True)
    with info_plist.open("rb") as stream:
        metadata = plistlib.load(stream)
    expected_metadata = {
        "CFBundleDisplayName": "Kingdoms of Aldoria",
        "CFBundleExecutable": "Kingdoms of Aldoria",
        "CFBundleIdentifier": "com.aldoria.kingdoms",
        "CFBundleShortVersionString": "0.1.0",
        "CFBundleVersion": "0.1.0",
        "LSArchitecturePriority": ["arm64"],
        "LSMinimumSystemVersionByArchitecture": {"arm64": "11.00"},
    }
    for key, expected in expected_metadata.items():
        if metadata.get(key) != expected:
            raise RuntimeError(
                f"exported app metadata {key} is {metadata.get(key)!r}, expected {expected!r}"
            )
    if pack.stat().st_mtime_ns < runtime_source_mtime_ns():
        raise RuntimeError("exported PCK predates a runtime source/asset; rebuild after all writers stop")
    return {
        "app_binary_sha256": sha256(executable),
        "pack_sha256": sha256(pack),
        "architecture": "arm64",
    }


def verify_export_binding() -> dict[str, str]:
    """Prove the canonical app was exported from the unchanged runtime tree."""
    details = verify_arm64_app(APP)
    if not EXPORT_RUN.is_file():
        raise RuntimeError("missing export_run.json; re-export through the release pipeline")
    record = json.loads(EXPORT_RUN.read_text(encoding="utf-8"))
    if record.get("generated_by") != "tools/release_pipeline.py":
        raise RuntimeError("export_run.json was not generated by the release pipeline")
    if record.get("release_harness_sha256") != sha256(RELEASE_HARNESS):
        raise RuntimeError("release pipeline changed after export; rebuild through the current harness")
    godot_version = require_godot_version(str(record.get("godot_version", "")))
    if record.get("runtime_source_sha256") != runtime_source_sha256():
        raise RuntimeError("exported app belongs to a different runtime source tree")
    for key, value in details.items():
        if record.get(key) != value:
            raise RuntimeError(f"export_run.json does not match the canonical app ({key})")
    return {
        **details,
        "runtime_source_sha256": str(record["runtime_source_sha256"]),
        "godot_version": godot_version,
    }


def thin_and_sign_arm64_app(app: Path) -> None:
    """Turn Godot's official universal template into the arm64-only release."""
    executable = app / "Contents" / "MacOS" / "Kingdoms of Aldoria"
    if not executable.is_file():
        raise RuntimeError(f"cannot thin incomplete export: {app}")
    architectures = run_checked(
        ["/usr/bin/lipo", "-archs", str(executable)],
        label="inspect staged universal executable",
        capture=True,
    ).stdout.strip().split()
    if architectures == ["arm64"]:
        pass
    elif "arm64" in architectures:
        thinned = executable.with_name(executable.name + ".arm64")
        thinned.unlink(missing_ok=True)
        run_checked(
            ["/usr/bin/lipo", str(executable), "-thin", "arm64", "-output", str(thinned)],
            label="thin staged executable to Apple Silicon",
            capture=True,
        )
        os.replace(thinned, executable)
    else:
        raise RuntimeError(f"official macOS template has no arm64 slice: {architectures}")
    info_plist = app / "Contents" / "Info.plist"
    with info_plist.open("rb") as stream:
        metadata = plistlib.load(stream)
    metadata["LSArchitecturePriority"] = ["arm64"]
    metadata["LSMinimumSystemVersionByArchitecture"] = {"arm64": "11.00"}
    with info_plist.open("wb") as stream:
        plistlib.dump(metadata, stream, fmt=plistlib.FMT_XML, sort_keys=True)
    run_checked(
        ["/usr/bin/codesign", "--force", "--deep", "--sign", "-", str(app)],
        label="ad-hoc sign arm64 app bundle",
        capture=True,
    )


def command_preflight(_args: argparse.Namespace) -> None:
    # A first Godot import after a Blender export can materialize embedded GLB
    # images beside their source models. Run every import/QA process first, then
    # checksum the settled runtime asset tree. Refreshing before QA made the
    # manifest stale and caused the later pre-export refresh to invalidate an
    # otherwise frozen visual capture set.
    run_checked(
        [sys.executable, str(ROOT / "tools" / "repack_foliage_alpha.py")],
        label="restore official CC0 foliage alpha",
    )
    binary, version = verified_godot_binary()
    print(f"ALDORIA_GODOT_VERSION_PASS version={version} binary={binary}", flush=True)
    # GODOT_BIN takes precedence in the Python harnesses, while the zsh QA
    # runner historically consumed GODOT only. Pin GODOT to the already
    # verified executable so preflight and export cannot silently use two
    # different engine installations when GODOT_BIN is configured.
    run_checked(
        ["/usr/bin/env", f"GODOT={binary}", str(ROOT / "tests" / "run_strict_qa.sh")],
        label="strict compile/unit/mode QA",
    )
    run_checked([sys.executable, str(ROOT / "tools" / "refresh_asset_manifest.py")], label="refresh deterministic asset manifest after Godot imports")


def command_capture(_args: argparse.Namespace) -> None:
    _binary, version = verified_godot_binary()
    print(f"ALDORIA_GODOT_VERSION_PASS version={version}", flush=True)
    run_checked(
        [sys.executable, str(ROOT / "tools" / "capture_visual_evidence.py")],
        label="capture frozen-source visual evidence",
    )


def command_export(_args: argparse.Namespace) -> None:
    assert_renderer_exclusive()
    binary, godot_version = verified_godot_binary()
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    # Keep the last known-good app and its checksum record intact until the new
    # canonical bundle has passed every final verification and its new record
    # has been atomically committed.
    previous_export_record = EXPORT_RUN.read_bytes() if EXPORT_RUN.is_file() else None
    run_checked(
        [sys.executable, str(ROOT / "tools" / "repack_foliage_alpha.py")],
        label="restore official CC0 foliage alpha",
    )
    run_checked([sys.executable, str(ROOT / "tools" / "refresh_asset_manifest.py")], label="refresh deterministic asset manifest")
    require_fresh_qa_state(ROOT)
    require_visual_release_gate()
    snapshot = runtime_source_mtime_ns()
    source_hash = runtime_source_sha256()
    if STAGING_APP.exists():
        shutil.rmtree(STAGING_APP)
    run_renderer_checked(
        [str(binary), "--headless", "--path", str(ROOT), "--export-release", PRESET, str(STAGING_APP)],
        label="export staged macOS Apple Silicon app",
    )
    if runtime_source_mtime_ns() != snapshot or runtime_source_sha256() != source_hash:
        shutil.rmtree(STAGING_APP, ignore_errors=True)
        raise RuntimeError("runtime source/assets changed during export; wait for all art/code writers and retry")
    thin_and_sign_arm64_app(STAGING_APP)
    verify_arm64_app(STAGING_APP)
    previous_moved = False
    canonical_installed = False
    try:
        if PREVIOUS_APP.exists():
            shutil.rmtree(PREVIOUS_APP)
        if APP.exists():
            APP.rename(PREVIOUS_APP)
            previous_moved = True
        STAGING_APP.rename(APP)
        canonical_installed = True
        details = verify_arm64_app(APP)
        if runtime_source_sha256() != source_hash:
            raise RuntimeError("runtime source/assets changed while finalizing the canonical export")
        write_json_atomic(EXPORT_RUN, {
            "generated_by": "tools/release_pipeline.py",
            "generated_utc": utc_now(),
            "release_harness_sha256": sha256(RELEASE_HARNESS),
            "godot_version": godot_version,
            "runtime_source_sha256": source_hash,
            **details,
        })
        if PREVIOUS_APP.exists():
            shutil.rmtree(PREVIOUS_APP)
    except Exception:
        if canonical_installed and APP.exists():
            shutil.rmtree(APP, ignore_errors=True)
        if previous_moved and PREVIOUS_APP.exists() and not APP.exists():
            PREVIOUS_APP.rename(APP)
        if STAGING_APP.exists():
            shutil.rmtree(STAGING_APP, ignore_errors=True)
        if previous_export_record is None:
            EXPORT_RUN.unlink(missing_ok=True)
        else:
            write_bytes_atomic(EXPORT_RUN, previous_export_record)
        raise
    print(f"ALDORIA_EXPORT_PASS path={APP} architecture={details['architecture']} app_sha256={details['app_binary_sha256']} pack_sha256={details['pack_sha256']}")


def scan_clean_log(path: Path) -> None:
    if not path.is_file():
        raise RuntimeError(f"missing log: {path}")
    text = path.read_text(encoding="utf-8", errors="replace")
    folded = text.casefold()
    for token in BAD_LOG_TOKENS:
        if token.casefold() in folded:
            raise RuntimeError(f"{path.name} contains {token}")


def require_expected_render_scale(preset: str, observed: float) -> None:
    expected = EXPECTED_RENDER_SCALES.get(preset)
    if expected is None:
        raise RuntimeError(f"unsupported performance preset for render-scale proof: {preset}")
    if abs(observed - expected) > 0.011:
        raise RuntimeError(
            f"{preset} render scale is {observed:.2f}, expected {expected:.2f}"
        )


def require_expected_taa(preset: str, observed: int) -> None:
    expected = EXPECTED_TAA.get(preset)
    if expected is None:
        raise RuntimeError(f"unsupported performance preset for TAA proof: {preset}")
    if observed != expected:
        raise RuntimeError(f"{preset} TAA state is {observed}, expected {expected}")


def parse_performance(path: Path, expected_preset: str) -> dict[str, Any]:
    scan_clean_log(path)
    text = path.read_text(encoding="utf-8", errors="replace")
    matches = list(PERFORMANCE_PATTERN.finditer(text))
    if len(matches) != 1:
        raise RuntimeError(f"{path.name} must contain exactly one measured performance marker (found {len(matches)})")
    values = matches[0].groupdict()
    if values["preset"] != expected_preset:
        raise RuntimeError(f"{path.name} measured {values['preset']}, expected {expected_preset}")
    if (int(values["width"]), int(values["height"])) != (1920, 1080):
        raise RuntimeError(f"{path.name} viewport was not 1920x1080")
    if (int(values["window_width"]), int(values["window_height"])) != (1920, 1080):
        raise RuntimeError(f"{path.name} window was not 1920x1080")
    if values["rendering_method"] != "forward_plus":
        raise RuntimeError(
            f"{path.name} used {values['rendering_method']}, expected forward_plus"
        )
    require_expected_render_scale(expected_preset, float(values["render_scale"]))
    require_expected_taa(expected_preset, int(values["taa"]))
    scenario_matches = list(PERFORMANCE_SCENARIO_PATTERN.finditer(text))
    expected_scenarios = {"village", "forest", "camp_rain", "inn_interior"}
    if len(expected_scenarios) != PERFORMANCE_SCENARIO_COUNT:
        raise RuntimeError("release performance scenario contract is internally inconsistent")
    if len(scenario_matches) != len(expected_scenarios):
        raise RuntimeError(
            f"{path.name} must contain {len(expected_scenarios)} scenario markers "
            f"(found {len(scenario_matches)})"
        )
    scenarios: dict[str, dict[str, Any]] = {}
    for scenario_match in scenario_matches:
        scenario = scenario_match.groupdict()
        if scenario["preset"] != expected_preset:
            raise RuntimeError(f"{path.name} scenario measured wrong preset")
        name = scenario["name"]
        if name in scenarios:
            raise RuntimeError(f"{path.name} contains duplicate scenario {name}")
        scenario_frames = int(scenario["frames"])
        if scenario_frames != PERFORMANCE_SCENARIO_SAMPLE_FRAMES:
            raise RuntimeError(
                f"{path.name} scenario {name} measured {scenario_frames} frames, "
                f"expected {PERFORMANCE_SCENARIO_SAMPLE_FRAMES}"
            )
        scenarios[name] = {
            "average_fps": float(scenario["average_fps"]),
            "minimum_fps": float(scenario["minimum_fps"]),
            "p99_slow_frame_fps": float(scenario["p99_slow_frame_fps"]),
            "frames": scenario_frames,
        }
    if set(scenarios) != expected_scenarios:
        raise RuntimeError(f"{path.name} scenario set is incomplete: {sorted(scenarios)}")
    if int(values["scenarios"]) != len(expected_scenarios):
        raise RuntimeError(f"{path.name} summary scenario count is incorrect")
    if int(values["frames"]) != PERFORMANCE_TOTAL_SAMPLE_FRAMES:
        raise RuntimeError(
            f"{path.name} summary measured {values['frames']} frames, "
            f"expected {PERFORMANCE_TOTAL_SAMPLE_FRAMES}"
        )
    worst_name = min(scenarios, key=lambda item: scenarios[item]["average_fps"])
    if values["worst_scenario"] != worst_name:
        raise RuntimeError(f"{path.name} worst-scenario name does not match raw scenario markers")
    if abs(float(values["worst_scenario_fps"]) - scenarios[worst_name]["average_fps"]) > 0.011:
        raise RuntimeError(f"{path.name} worst-scenario FPS does not match raw scenario marker")
    return {
        "average_fps": float(values["average_fps"]),
        "minimum_fps": float(values["minimum_fps"]),
        "p99_slow_frame_fps": float(values["p99_slow_frame_fps"]),
        "load_ms": float(values["load_ms"]),
        "rendering_method": values["rendering_method"],
        "render_scale": float(values["render_scale"]),
        "taa": int(values["taa"]),
        "frames": int(values["frames"]),
        "worst_scenario": values["worst_scenario"],
        "worst_scenario_fps": float(values["worst_scenario_fps"]),
        "scenarios": scenarios,
        "source_log": f"tests/evidence/{path.name}",
        "source_log_sha256": sha256(path),
    }


def performance_threshold_misses(results: dict[str, dict[str, Any]]) -> list[str]:
    """Return all average, recurring-stutter, and severe-stall violations."""
    misses: list[str] = []
    for preset, thresholds in PERFORMANCE_THRESHOLDS.items():
        metrics = results.get(preset)
        if metrics is None:
            misses.append(f"{preset} measurement is missing")
            continue
        average_floor = thresholds["worst_scenario_average_fps"]
        worst = float(metrics["worst_scenario_fps"])
        if worst < average_floor:
            misses.append(
                f"{preset} slowest scenario {metrics['worst_scenario']} average "
                f"{worst:.2f} < {average_floor:.2f} FPS"
            )
        metric_sets = [("combined", metrics), *sorted(metrics["scenarios"].items())]
        for scope, scoped in metric_sets:
            for metric_name in ("p99_slow_frame_fps", "minimum_fps"):
                floor = thresholds[metric_name]
                actual = float(scoped[metric_name])
                if actual < floor:
                    misses.append(
                        f"{preset} {scope} {metric_name} {actual:.2f} < {floor:.2f} FPS"
                    )
    return misses


def run_exported_performance(preset: str, path: Path) -> dict[str, Any]:
    """Measure and repeatedly identify the canonical exported app process."""
    label = f"measure exported-app {preset} preset at 1920x1080 Forward+"
    print(f"ALDORIA_RELEASE_STEP {label}", flush=True)
    command = [
        str(APP_EXECUTABLE),
        "--aldoria-performance-probe",
        f"--aldoria-performance-preset={preset}",
    ]
    process: subprocess.Popen[str] | None = None
    process_path: Path | None = None
    liveness_samples = 0
    cpu_seconds_observed = 0.0
    with path.open("w", encoding="utf-8", buffering=1) as log:
        process = subprocess.Popen(
            command,
            cwd=ROOT,
            stdout=log,
            stderr=subprocess.STDOUT,
            text=True,
        )
        try:
            time.sleep(0.5)
            if process.poll() is not None:
                raise RuntimeError(f"{label} exited before live executable verification")
            while process.poll() is None:
                assert_renderer_exclusive(ignore_pids={process.pid})
                state, cpu_seconds = verify_live_export_process(process.pid)
                del state
                process_path = APP_EXECUTABLE.resolve()
                cpu_seconds_observed = max(cpu_seconds_observed, cpu_seconds)
                liveness_samples += 1
                time.sleep(1.0)
            assert_renderer_exclusive()
        except Exception:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=5)
            time.sleep(RENDERER_COOLDOWN_SECONDS)
            assert_renderer_exclusive()
            raise
    time.sleep(RENDERER_COOLDOWN_SECONDS)
    assert_renderer_exclusive()
    if process.returncode != 0:
        tail = path.read_text(encoding="utf-8", errors="replace")[-4000:]
        if tail:
            print(tail, file=sys.stderr)
        raise RuntimeError(f"{label} exited {process.returncode}")
    if process_path is None or liveness_samples < 1:
        raise RuntimeError(f"{label} lacks exact exported-process liveness proof")
    return {
        "process_executable": str(process_path),
        "liveness_samples": liveness_samples,
        "cpu_seconds_observed": round(cpu_seconds_observed, 2),
    }


def parse_gameplay_endurance_text(
    text: str,
    *,
    expected_target_seconds: int,
    require_final: bool,
) -> dict[str, Any]:
    """Parse deterministic driver markers without trusting prose or PID liveness."""
    parsed: dict[str, Any] = {"start": None, "heartbeats": [], "final": None}
    for match in GAMEPLAY_ENDURANCE_PATTERN.finditer(text):
        fields: dict[str, str] = {}
        for token in match.group("fields").split():
            if "=" not in token:
                raise RuntimeError(f"malformed gameplay endurance token: {token!r}")
            key, value = token.split("=", 1)
            if not key or not value or key in fields:
                raise RuntimeError(f"malformed/duplicate gameplay endurance field: {token!r}")
            fields[key] = value
        kind = match.group("kind").lower()
        if kind == "start":
            if parsed["start"] is not None:
                raise RuntimeError("gameplay endurance log contains multiple START markers")
            if parsed["heartbeats"] or parsed["final"] is not None:
                raise RuntimeError("gameplay endurance START marker is not first")
            parsed["start"] = fields
        elif kind == "heartbeat":
            if parsed["start"] is None:
                raise RuntimeError("gameplay endurance HEARTBEAT precedes START")
            if parsed["final"] is not None:
                raise RuntimeError("gameplay endurance HEARTBEAT follows FINAL")
            parsed["heartbeats"].append(fields)
        else:
            if parsed["final"] is not None:
                raise RuntimeError("gameplay endurance log contains multiple FINAL markers")
            if parsed["start"] is None:
                raise RuntimeError("gameplay endurance FINAL precedes START")
            parsed["final"] = fields
    start = parsed["start"]
    if start is None:
        if require_final:
            raise RuntimeError("gameplay endurance log has no START marker")
        return parsed
    if int(start.get("version", 0)) != 1:
        raise RuntimeError("unsupported gameplay endurance marker version")
    if int(start.get("target_seconds", 0)) != expected_target_seconds:
        raise RuntimeError("gameplay endurance driver target does not match supervised duration")
    if int(start.get("test_mode", -1)) != 0:
        raise RuntimeError("gameplay endurance evidence did not use the production non-test driver")
    if int(start.get("npc_count", -1)) < 12:
        raise RuntimeError("gameplay endurance world has fewer than 12 named NPCs")
    if int(start.get("horse_count", -1)) < 2:
        raise RuntimeError("gameplay endurance world has fewer than two rideable horses")
    previous_sequence = 0
    previous_elapsed = -1.0
    for heartbeat in parsed["heartbeats"]:
        sequence = int(heartbeat.get("seq", 0))
        elapsed = float(heartbeat.get("elapsed", -1.0))
        if sequence <= previous_sequence or elapsed <= previous_elapsed:
            raise RuntimeError("gameplay endurance heartbeats are stale, duplicate, or out of order")
        previous_sequence = sequence
        previous_elapsed = elapsed
    if require_final and parsed["final"] is None:
        raise RuntimeError("gameplay endurance log has no FINAL marker")
    if parsed["final"] is not None and parsed["heartbeats"]:
        final = parsed["final"]
        if int(final.get("seq", -1)) < previous_sequence or float(final.get("elapsed", -1.0)) < previous_elapsed:
            raise RuntimeError("gameplay endurance FINAL marker regressed behind its last heartbeat")
    return parsed


def gameplay_endurance_thresholds(seconds: int) -> dict[str, float | int]:
    return {
        "player_distance": max(600.0, seconds * 0.90),
        "horse_distance": 400.0,
        "input_events": max(100, seconds // 12),
        "meaningful_actions": max(40, seconds // 20),
        "rider_visible_checks": 120,
        "rider_aligned_checks": 120,
        "facing_samples": 100,
        "clock_advance": seconds * 0.012 * 0.75,
        "weather_changes": 1,
        "npc_moved": 6,
        "npc_distance": max(200.0, seconds * 0.15),
        "npc_routine_changes": 2,
    }


def validate_gameplay_endurance_final(final: dict[str, str], seconds: int) -> dict[str, Any]:
    if final.get("status") != "complete":
        raise RuntimeError(f"gameplay endurance driver did not complete cleanly (status={final.get('status')})")
    if final.get("reason") != "target_elapsed":
        raise RuntimeError(
            f"gameplay endurance completed for an unexpected reason ({final.get('reason')})"
        )
    if float(final.get("elapsed", 0.0)) < seconds:
        raise RuntimeError("gameplay endurance driver elapsed time is below the supervised target")
    integer_fields = (
        "input_events", "meaningful_actions", "mount_transitions", "mounts", "dismounts",
        "rider_visible_checks", "rider_aligned_checks", "rider_failures", "facing_samples",
        "facing_failures", "weather_changes", "npc_moved", "npc_routine_changes",
    )
    float_fields = ("elapsed", "player_distance", "horse_distance", "npc_distance", "clock_advance")
    metrics: dict[str, Any] = {field: int(final.get(field, -1)) for field in integer_fields}
    metrics.update({field: float(final.get(field, -1.0)) for field in float_fields})
    if metrics["mount_transitions"] < 2 or metrics["mounts"] < 1 or metrics["dismounts"] < 1:
        raise RuntimeError("gameplay endurance did not mount and dismount through production input")
    if metrics["rider_failures"] != 0:
        raise RuntimeError(f"gameplay endurance recorded {metrics['rider_failures']} rider visibility/alignment failures")
    if metrics["facing_failures"] != 0:
        raise RuntimeError(f"gameplay endurance recorded {metrics['facing_failures']} facing regressions")
    thresholds = gameplay_endurance_thresholds(seconds)
    for field, minimum in thresholds.items():
        if metrics[field] < minimum:
            raise RuntimeError(f"gameplay endurance progress too low: {field}={metrics[field]} < {minimum}")
    return {**metrics, "thresholds": thresholds}


def command_endurance_self_test(_args: argparse.Namespace) -> None:
    base = (
        "seq={seq} elapsed={elapsed} phase=foot_loop player_distance=2000 horse_distance=600 "
        "npc_distance=400 npc_moved=8 npc_routine_changes=4 input_events=220 meaningful_actions=120 "
        "mount_transitions=2 mounts=1 dismounts=1 rider_visible_checks=160 rider_aligned_checks=160 "
        "rider_failures=0 facing_samples=150 facing_failures=0 clock_advance=18 weather_changes=2"
    )
    sample = (
        "ALDORIA_GAMEPLAY_ENDURANCE_START version=1 target_seconds=1800 test_mode=0 start_hour=8 npc_count=12 horse_count=2\n"
        "ALDORIA_GAMEPLAY_ENDURANCE_HEARTBEAT status=running reason=heartbeat " + base.format(seq=1, elapsed=10) + "\n"
        "ALDORIA_GAMEPLAY_ENDURANCE_HEARTBEAT status=running reason=heartbeat " + base.format(seq=2, elapsed=20) + "\n"
        "ALDORIA_GAMEPLAY_ENDURANCE_FINAL status=complete reason=target_elapsed " + base.format(seq=2, elapsed=1800) + "\n"
    )
    parsed = parse_gameplay_endurance_text(sample, expected_target_seconds=1800, require_final=True)
    validate_gameplay_endurance_final(parsed["final"], 1800)
    stale = sample.replace("seq=2 elapsed=20", "seq=1 elapsed=10", 1)
    try:
        parse_gameplay_endurance_text(stale, expected_target_seconds=1800, require_final=True)
    except RuntimeError:
        print("ALDORIA_ENDURANCE_PARSER_TEST_PASS valid=accepted stale=rejected")
        return
    raise RuntimeError("endurance parser self-test accepted a stale heartbeat")


def command_performance(_args: argparse.Namespace) -> None:
    assert_renderer_exclusive()
    details = verify_export_binding()
    source_hash = runtime_source_sha256()
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    PERFORMANCE_RUN.unlink(missing_ok=True)
    results: dict[str, dict[str, Any]] = {}
    launch_proofs: dict[str, dict[str, Any]] = {}
    for preset, path in PERFORMANCE_LOGS.items():
        assert_renderer_exclusive()
        if runtime_source_sha256() != source_hash:
            raise RuntimeError("runtime source changed before performance measurement")
        path.unlink(missing_ok=True)
        launch_proofs[preset] = run_exported_performance(preset, path)
        if runtime_source_sha256() != source_hash:
            raise RuntimeError(f"runtime source changed during {preset} performance measurement")
        metrics = parse_performance(path, preset)
        results[preset] = metrics
        print(f"ALDORIA_PERFORMANCE_LOG_VALID preset={preset} average_fps={metrics['average_fps']:.2f} minimum_fps={metrics['minimum_fps']:.2f} log={path}")
    misses = performance_threshold_misses(results)
    if misses:
        raise RuntimeError("1080p performance target missed: " + "; ".join(misses))
    write_json_atomic(PERFORMANCE_RUN, {
        "generated_by": "tools/release_pipeline.py",
        "generated_utc": utc_now(),
        "release_harness_sha256": sha256(RELEASE_HARNESS),
        "performance_probe_sha256": sha256(PERFORMANCE_PROBE),
        "runtime_source_sha256": source_hash,
        "godot_version": details["godot_version"],
        "app_binary_sha256": details["app_binary_sha256"],
        "pack_sha256": details["pack_sha256"],
        "architecture": details["architecture"],
        "process_executable": str(APP_EXECUTABLE.resolve()),
        "launch_proofs": launch_proofs,
        "thresholds": PERFORMANCE_THRESHOLDS,
        "logs": {
            f"tests/evidence/{path.name}": sha256(path)
            for path in PERFORMANCE_LOGS.values()
        },
        "measurements": results,
    })
    print(
        "ALDORIA_PERFORMANCE_TARGET_PASS quality_average>=45 quality_p99>=30 quality_min>=18 "
        "performance_average>=60 performance_p99>=40 performance_min>=24 resolution=1920x1080 exact_export=1"
    )


def process_cpu_seconds(pid: int) -> float:
    result = subprocess.run(
        ["/bin/ps", "-p", str(pid), "-o", "time="],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        check=False,
    )
    value = result.stdout.strip()
    if result.returncode != 0 or not value:
        raise RuntimeError(f"cannot read CPU progress for exported process {pid}")
    days = 0
    if "-" in value:
        day_text, value = value.split("-", 1)
        days = int(day_text)
    pieces = value.split(":")
    if len(pieces) == 3:
        hours, minutes, seconds = int(pieces[0]), int(pieces[1]), float(pieces[2])
    elif len(pieces) == 2:
        hours, minutes, seconds = 0, int(pieces[0]), float(pieces[1])
    else:
        raise RuntimeError(f"unexpected process CPU-time format: {value!r}")
    return float(days * 86400 + hours * 3600 + minutes * 60) + seconds


def verify_live_export_process(pid: int) -> tuple[str, float]:
    executable = process_executable(pid)
    if executable is None or executable.resolve() != APP_EXECUTABLE.resolve():
        raise RuntimeError(f"supervised PID {pid} is not the exact canonical exported executable ({executable})")
    state = subprocess.run(
        ["/bin/ps", "-p", str(pid), "-o", "state="],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        check=False,
    ).stdout.strip()
    if not state or state[0].upper() in {"T", "Z", "U"}:
        raise RuntimeError(f"exported process is not runnable (pid={pid}, state={state!r})")
    return state, process_cpu_seconds(pid)


def command_endurance(args: argparse.Namespace) -> None:
    seconds = int(args.seconds)
    if seconds < REQUIRED_SECONDS:
        raise RuntimeError(f"acceptance endurance cannot be shorter than {REQUIRED_SECONDS} seconds")
    assert_renderer_exclusive()
    details = verify_export_binding()
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    log_path = EVIDENCE / "macos_export_runtime.log"
    endurance_path = EVIDENCE / "endurance_report.json"
    log_path.unlink(missing_ok=True)
    endurance_path.unlink(missing_ok=True)
    start_utc = utc_now()
    started = time.monotonic()
    print("The exact exported game is starting with its production-input endurance driver.", flush=True)
    process: subprocess.Popen[str] | None = None
    caffeinate: subprocess.Popen[Any] | None = None
    process_path: Path | None = None
    cpu_start = 0.0
    cpu_delta = 0.0
    cpu_progress_observations = 0
    liveness_samples = 0
    max_heartbeat_gap = 0.0
    gameplay: dict[str, Any] = {}
    gameplay_metrics: dict[str, Any] = {}
    end_utc = ""
    elapsed = 0
    with log_path.open("w", encoding="utf-8", buffering=1) as log:
        log.write(
            f"ALDORIA_ENDURANCE_START start_utc={start_utc} target_seconds={seconds} "
            f"architecture=arm64 app_sha256={details['app_binary_sha256']} pack_sha256={details['pack_sha256']}\n"
        )
        process = subprocess.Popen(
            [
                str(APP_EXECUTABLE),
                "--autostart=adventure",
                "--aldoria-endurance",
                f"--aldoria-endurance-seconds={seconds}",
            ],
            cwd=ROOT,
            stdout=log,
            stderr=subprocess.STDOUT,
            text=True,
        )
        try:
            time.sleep(1.0)
            process_path = process_executable(process.pid)
            if process.poll() is not None:
                raise RuntimeError(f"exported app exited during launch (code {process.returncode})")
            _, cpu_start = verify_live_export_process(process.pid)
            last_cpu = cpu_start
            liveness_samples = 1
            caffeinate = subprocess.Popen(
                ["/usr/bin/caffeinate", "-dimsu", "-w", str(process.pid)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            deadline = started + seconds + ENDURANCE_STARTUP_GRACE_SECONDS
            last_heartbeat_seen_at: float | None = None
            last_heartbeat_sequence = 0
            while True:
                early_exit = process.poll()
                now = time.monotonic()
                if early_exit is not None:
                    raise RuntimeError(f"exported app exited after {int(now - started)}s (code {early_exit})")
                if now > deadline:
                    raise RuntimeError("exported gameplay driver did not finish within startup grace")
                assert_renderer_exclusive(ignore_pids={process.pid})
                _, current_cpu = verify_live_export_process(process.pid)
                liveness_samples += 1
                if current_cpu > last_cpu:
                    cpu_progress_observations += 1
                last_cpu = current_cpu
                text = log_path.read_text(encoding="utf-8", errors="replace")
                gameplay = parse_gameplay_endurance_text(
                    text,
                    expected_target_seconds=seconds,
                    require_final=False,
                )
                heartbeats = gameplay["heartbeats"]
                if heartbeats:
                    newest_sequence = int(heartbeats[-1]["seq"])
                    if newest_sequence > last_heartbeat_sequence:
                        if last_heartbeat_seen_at is not None:
                            max_heartbeat_gap = max(max_heartbeat_gap, now - last_heartbeat_seen_at)
                        last_heartbeat_seen_at = now
                        last_heartbeat_sequence = newest_sequence
                if last_heartbeat_seen_at is None:
                    if now - started > ENDURANCE_STARTUP_GRACE_SECONDS:
                        raise RuntimeError("exported gameplay driver emitted no heartbeat during startup grace")
                elif now - last_heartbeat_seen_at > ENDURANCE_HEARTBEAT_STALE_SECONDS:
                    raise RuntimeError("exported gameplay heartbeat became stale; game may be hung")
                if gameplay["final"] is not None:
                    gameplay_metrics = validate_gameplay_endurance_final(gameplay["final"], seconds)
                    break
                time.sleep(5.0)
            _, cpu_end = verify_live_export_process(process.pid)
            cpu_delta = cpu_end - cpu_start
            if cpu_delta < 1.0 or cpu_progress_observations < 3:
                raise RuntimeError(
                    "exported process stayed present but showed insufficient execution progress "
                    f"(cpu_delta={cpu_delta:.2f}s, progressing_samples={cpu_progress_observations})"
                )
            elapsed = int(time.monotonic() - started)
            if elapsed < seconds:
                raise RuntimeError("exact exported process did not remain uninterrupted for the required duration")
            end_utc = utc_now()
        finally:
            if process.poll() is None:
                process.send_signal(signal.SIGTERM)
                try:
                    process.wait(timeout=12)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=5)
            if caffeinate is not None:
                try:
                    caffeinate.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    caffeinate.terminate()
                    caffeinate.wait(timeout=5)
        log.write(
            f"ALDORIA_ENDURANCE_PASS end_utc={end_utc} uninterrupted_seconds={elapsed} "
            f"stop=acceptance_harness app_sha256={details['app_binary_sha256']} pack_sha256={details['pack_sha256']}\n"
        )
    scan_clean_log(log_path)
    gameplay = parse_gameplay_endurance_text(
        log_path.read_text(encoding="utf-8", errors="replace"),
        expected_target_seconds=seconds,
        require_final=True,
    )
    gameplay_metrics = validate_gameplay_endurance_final(gameplay["final"], seconds)
    report = {
        "generated_by": "tools/release_pipeline.py",
        "status": "pass",
        "release_harness_sha256": sha256(RELEASE_HARNESS),
        "endurance_driver_sha256": sha256(ENDURANCE_DRIVER),
        "start_utc": start_utc,
        "end_utc": end_utc,
        "target_seconds": seconds,
        "uninterrupted_seconds": elapsed,
        "architecture": "arm64",
        **details,
        "process_executable": str(process_path),
        "liveness_samples": liveness_samples,
        "cpu_seconds_delta": round(cpu_delta, 2),
        "cpu_progress_observations": cpu_progress_observations,
        "heartbeat_count": len(gameplay["heartbeats"]),
        "max_heartbeat_observation_gap_seconds": round(max_heartbeat_gap, 2),
        "heartbeat_stale_limit_seconds": ENDURANCE_HEARTBEAT_STALE_SECONDS,
        "gameplay_progress": gameplay_metrics,
        "proof_scope": "exact exported app drove production input/controller paths with live gameplay progress markers",
        "runtime_log": "tests/evidence/macos_export_runtime.log",
        "runtime_log_sha256": sha256(log_path),
    }
    write_json_atomic(endurance_path, report)
    print(f"ALDORIA_ENDURANCE_PASS uninterrupted_seconds={elapsed} report={endurance_path}")


def hardware() -> tuple[str, str]:
    result = run_checked(["/usr/sbin/system_profiler", "SPHardwareDataType", "-json"], label="identify benchmark hardware", capture=True)
    data = json.loads(result.stdout)
    entries = data.get("SPHardwareDataType", [])
    if not entries:
        raise RuntimeError("system_profiler returned no hardware record")
    return str(entries[0].get("chip_type", "")), str(entries[0].get("physical_memory", ""))


def command_report(_args: argparse.Namespace) -> None:
    details = verify_export_binding()
    quality = parse_performance(PERFORMANCE_LOGS["Quality"], "Quality")
    performance = parse_performance(PERFORMANCE_LOGS["Performance"], "Performance")
    measured_results = {"Quality": quality, "Performance": performance}
    misses = performance_threshold_misses(measured_results)
    if misses:
        raise RuntimeError("cannot generate acceptance report: " + "; ".join(misses))
    if not PERFORMANCE_RUN.is_file():
        raise RuntimeError("missing performance_run.json; rerun measured performance")
    performance_run = json.loads(PERFORMANCE_RUN.read_text(encoding="utf-8"))
    if performance_run.get("generated_by") != "tools/release_pipeline.py":
        raise RuntimeError("performance_run.json was not generated by the release pipeline")
    if performance_run.get("release_harness_sha256") != sha256(RELEASE_HARNESS):
        raise RuntimeError("release pipeline changed after performance measurement")
    if performance_run.get("performance_probe_sha256") != sha256(PERFORMANCE_PROBE):
        raise RuntimeError("performance probe changed after measurement")
    if performance_run.get("thresholds") != PERFORMANCE_THRESHOLDS:
        raise RuntimeError("performance evidence used different acceptance thresholds")
    if performance_run.get("runtime_source_sha256") != details["runtime_source_sha256"]:
        raise RuntimeError("performance measurements belong to a different runtime source tree")
    for key in ("app_binary_sha256", "pack_sha256", "architecture", "godot_version"):
        if performance_run.get(key) != details[key]:
            raise RuntimeError(f"performance measurements belong to a different exported app ({key})")
    for path in PERFORMANCE_LOGS.values():
        relative = f"tests/evidence/{path.name}"
        if performance_run.get("logs", {}).get(relative) != sha256(path):
            raise RuntimeError(f"performance raw log changed after measurement ({path.name})")
    if Path(str(performance_run.get("process_executable", ""))).resolve() != APP_EXECUTABLE.resolve():
        raise RuntimeError("performance measurements did not supervise the canonical exported executable")
    launch_proofs = performance_run.get("launch_proofs", {})
    for preset in PERFORMANCE_THRESHOLDS:
        proof = launch_proofs.get(preset, {})
        if Path(str(proof.get("process_executable", ""))).resolve() != APP_EXECUTABLE.resolve():
            raise RuntimeError(f"{preset} performance launch did not use the canonical exported executable")
        if int(proof.get("liveness_samples", 0)) < 1:
            raise RuntimeError(f"{preset} performance launch lacks exact-process liveness evidence")
    endurance_path = EVIDENCE / "endurance_report.json"
    if not endurance_path.is_file():
        raise RuntimeError("missing measured endurance_report.json; run the endurance command")
    endurance = json.loads(endurance_path.read_text(encoding="utf-8"))
    endurance_target = int(endurance.get("target_seconds", 0))
    uninterrupted_seconds = int(endurance.get("uninterrupted_seconds", 0))
    if (endurance.get("generated_by") != "tools/release_pipeline.py" or
            endurance.get("status") != "pass" or
            endurance_target < REQUIRED_SECONDS or
            uninterrupted_seconds < endurance_target):
        raise RuntimeError("endurance report does not establish a 30-minute pass")
    if endurance.get("release_harness_sha256") != sha256(RELEASE_HARNESS):
        raise RuntimeError("release pipeline changed after endurance measurement")
    if endurance.get("endurance_driver_sha256") != sha256(ENDURANCE_DRIVER):
        raise RuntimeError("endurance driver changed after the supervised run")
    for key in (
        "runtime_source_sha256", "app_binary_sha256", "pack_sha256",
        "architecture", "godot_version",
    ):
        if endurance.get(key) != details[key]:
            raise RuntimeError(f"endurance evidence belongs to a different exported app ({key})")
    if (int(endurance.get("liveness_samples", 0)) < 3 or
            float(endurance.get("cpu_seconds_delta", 0.0)) < 1.0 or
            int(endurance.get("cpu_progress_observations", 0)) < 3):
        raise RuntimeError("endurance report lacks exact-process liveness/progress evidence")
    if Path(str(endurance.get("process_executable", ""))).resolve() != APP_EXECUTABLE.resolve():
        raise RuntimeError("endurance report did not supervise the canonical exported executable")
    if int(endurance.get("heartbeat_count", 0)) < endurance_target // 12:
        raise RuntimeError("endurance report has too few live gameplay heartbeats")
    if float(endurance.get("max_heartbeat_observation_gap_seconds", 999.0)) > ENDURANCE_HEARTBEAT_STALE_SECONDS:
        raise RuntimeError("endurance report contains a stale gameplay heartbeat interval")
    progress = endurance.get("gameplay_progress", {})
    thresholds = gameplay_endurance_thresholds(endurance_target)
    for field, minimum in thresholds.items():
        if float(progress.get(field, -1.0)) < float(minimum):
            raise RuntimeError(f"endurance report gameplay progress is below threshold ({field})")
    for field in ("rider_failures", "facing_failures"):
        if int(progress.get(field, -1)) != 0:
            raise RuntimeError(f"endurance report contains gameplay failures ({field})")
    if int(progress.get("mounts", 0)) < 1 or int(progress.get("dismounts", 0)) < 1:
        raise RuntimeError("endurance report lacks a successful production mount/dismount")
    runtime_log = EVIDENCE / "macos_export_runtime.log"
    if endurance.get("runtime_log_sha256") != sha256(runtime_log):
        raise RuntimeError("endurance runtime log changed after the supervised run")
    chip, memory = hardware()
    report = {
        "generated_by": "tools/release_pipeline.py",
        "generated_utc": utc_now(),
        "hardware": chip,
        "memory": memory,
        "resolution": "1920x1080",
        "godot_version": details["godot_version"],
        "runtime_source_sha256": details["runtime_source_sha256"],
        "export_run_sha256": sha256(EXPORT_RUN),
        "performance_run_sha256": sha256(PERFORMANCE_RUN),
        "performance_thresholds": PERFORMANCE_THRESHOLDS,
        "performance_launch_proofs": launch_proofs,
        "uninterrupted_seconds": int(endurance["uninterrupted_seconds"]),
        "quality": quality,
        "performance": performance,
        "endurance": {
            "source_report": "tests/evidence/endurance_report.json",
            "source_report_sha256": sha256(endurance_path),
            "runtime_log": endurance["runtime_log"],
            "runtime_log_sha256": endurance["runtime_log_sha256"],
            "runtime_source_sha256": details["runtime_source_sha256"],
            "app_binary_sha256": details["app_binary_sha256"],
            "pack_sha256": details["pack_sha256"],
            "architecture": details["architecture"],
            "godot_version": details["godot_version"],
            "liveness_samples": int(endurance["liveness_samples"]),
            "cpu_seconds_delta": float(endurance["cpu_seconds_delta"]),
            "cpu_progress_observations": int(endurance["cpu_progress_observations"]),
            "heartbeat_count": int(endurance["heartbeat_count"]),
            "max_heartbeat_observation_gap_seconds": float(endurance["max_heartbeat_observation_gap_seconds"]),
            "heartbeat_stale_limit_seconds": float(endurance["heartbeat_stale_limit_seconds"]),
            "gameplay_progress": endurance["gameplay_progress"],
        },
    }
    report_path = EVIDENCE / "performance_report.json"
    write_json_atomic(report_path, report)
    print(f"ALDORIA_REPORT_PASS quality={quality['average_fps']:.2f} performance={performance['average_fps']:.2f} endurance={report['uninterrupted_seconds']}s path={report_path}")


def command_verify(_args: argparse.Namespace) -> None:
    details = verify_export_binding()
    run_checked([sys.executable, str(ROOT / "tools" / "asset_audit.py")], label="strict asset and acceptance audit")
    print(f"ALDORIA_RELEASE_VERIFIED architecture={details['architecture']} path={APP}")


def command_all(args: argparse.Namespace) -> None:
    command_preflight(args)
    # A fresh capture must pause for independent human/agent review before any
    # release renderer is started. On the resumed invocation, reuse the exact
    # current-source capture set instead of regenerating it and invalidating its
    # checksum-bound approval.
    if visual_gate_failures(require_approval=False):
        command_capture(args)
    require_visual_release_gate()
    command_export(args)
    command_performance(args)
    command_endurance(args)
    command_report(args)
    command_verify(args)


def parser() -> argparse.ArgumentParser:
    result = argparse.ArgumentParser(description=__doc__)
    subparsers = result.add_subparsers(dest="command", required=True)
    commands = {
        "preflight": command_preflight,
        "capture": command_capture,
        "export": command_export,
        "performance": command_performance,
        "report": command_report,
        "verify": command_verify,
        "endurance-self-test": command_endurance_self_test,
    }
    for name, handler in commands.items():
        item = subparsers.add_parser(name)
        item.set_defaults(handler=handler)
    endurance = subparsers.add_parser("endurance")
    endurance.add_argument("--seconds", type=int, default=REQUIRED_SECONDS)
    endurance.set_defaults(handler=command_endurance)
    all_steps = subparsers.add_parser("all")
    all_steps.add_argument("--seconds", type=int, default=REQUIRED_SECONDS)
    all_steps.set_defaults(handler=command_all)
    return result


def main() -> int:
    args = parser().parse_args()
    try:
        args.handler(args)
    except (OSError, RuntimeError, ValueError, json.JSONDecodeError) as exc:
        print(f"ALDORIA_RELEASE_FAIL: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
