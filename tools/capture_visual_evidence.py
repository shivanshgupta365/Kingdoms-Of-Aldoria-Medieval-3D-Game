#!/usr/bin/env python3
"""Capture all required visual evidence from one unchanged runtime source tree."""

from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

from release_common import assert_renderer_exclusive
from release_evidence import require_fresh_qa_state, structural_visual_failures


ROOT = Path(__file__).resolve().parents[1]
EVIDENCE = ROOT / "tests" / "evidence"
CAPTURE_HARNESS = Path(__file__).resolve()
CAPTURE_SCENE_SCRIPT = ROOT / "tests" / "visual_capture.gd"
SCOPED_ITEMS = {
    "player": (
        "player_closeup", "player_idle_pose", "player_walk_pose",
        "player_run_pose", "player_block_pose", "player_move_forward",
        "player_strafe_right",
    ),
    "horse": (
        "horse_closeup", "horse_walk_pose", "horse_gallop_pose", "mounted_rider",
        "grey_horse_closeup", "mounted_grey_rider",
    ),
    "npc": ("npc_faces", "npc_faces_02", "npc_faces_03", "npc_faces_04"),
    "world": ("village_street", "forest", "interior", "rain"),
    "combat": ("combat",),
}
SCOPES = tuple(SCOPED_ITEMS)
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
BAD_LOG_TOKENS = ("SCRIPT ERROR", "ERROR:", "CRASH", "FATAL", "WARNING:", "CAPTURE FAIL")
# Metal may still be draining command buffers after the short-lived Godot
# process exits. Starting the next Forward+ process immediately reproduced a
# fence timeout on the fifth otherwise-isolated item on the M2/8 GB target.
RENDERER_COOLDOWN_SECONDS = 10.0


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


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


def assert_capture_harness_frozen(
    expected_harness_sha256: str,
    expected_scene_sha256: str,
    *,
    context: str,
) -> None:
    """Reject a mixed capture set if either evidence driver changes in flight."""
    if sha256(CAPTURE_HARNESS) != expected_harness_sha256:
        raise RuntimeError(f"capture harness changed {context}")
    if sha256(CAPTURE_SCENE_SCRIPT) != expected_scene_sha256:
        raise RuntimeError(f"capture scene script changed {context}")


def godot_binary() -> Path:
    configured = os.environ.get("GODOT_BIN") or os.environ.get("GODOT")
    candidate = Path(configured).expanduser() if configured else ROOT.parent / ".tools" / "godot" / "Godot.app" / "Contents" / "MacOS" / "Godot"
    candidate = candidate.resolve()
    if not candidate.is_file() or not os.access(candidate, os.X_OK):
        raise RuntimeError(f"Godot executable not found or not executable: {candidate}")
    return candidate


def run_isolated_capture(command: list[str], *, timeout: float) -> subprocess.CompletedProcess[str]:
    """Run one renderer while continuously enforcing sole-renderer ownership."""
    process = subprocess.Popen(
        command,
        cwd=ROOT,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    deadline = time.monotonic() + timeout
    try:
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0.0:
                process.kill()
                stdout, _ = process.communicate()
                raise subprocess.TimeoutExpired(command, timeout, output=stdout)
            try:
                stdout, _ = process.communicate(timeout=min(1.0, remaining))
                assert_renderer_exclusive()
                return subprocess.CompletedProcess(command, process.returncode, stdout or "", None)
            except subprocess.TimeoutExpired:
                assert_renderer_exclusive(ignore_pids={process.pid})
    except Exception:
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=5)
        raise


def fence_attempt_action(*, fence_timeout: bool, attempt: int) -> str:
    """Return retry/accept, but never accept a repeated Metal fence timeout."""
    if not fence_timeout:
        return "accept"
    if attempt == 1:
        return "retry"
    raise RuntimeError("capture emitted a Metal fence timeout after its isolated retry")


def main() -> int:
    try:
        assert_renderer_exclusive()
        require_fresh_qa_state(ROOT)
        manifest_refresh = subprocess.run(
            [sys.executable, str(ROOT / "tools/refresh_asset_manifest.py")],
            cwd=ROOT,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            check=False,
        )
        if manifest_refresh.stdout:
            print(manifest_refresh.stdout, end="")
        if manifest_refresh.returncode != 0:
            raise RuntimeError(
                f"deterministic asset manifest refresh exited {manifest_refresh.returncode}"
            )
        EVIDENCE.mkdir(parents=True, exist_ok=True)
        manifest_path = EVIDENCE / "visual_capture_run.json"
        manifest_path.unlink(missing_ok=True)
        for name in REQUIRED_CAPTURES:
            (EVIDENCE / name).unlink(missing_ok=True)
        for scope in SCOPES:
            (EVIDENCE / f"capture_{scope}_runtime.log").unlink(missing_ok=True)

        source_hash = runtime_source_sha256()
        harness_hash = sha256(CAPTURE_HARNESS)
        scene_script_hash = sha256(CAPTURE_SCENE_SCRIPT)
        godot = str(godot_binary())
        log_hashes: dict[str, str] = {}
        for scope in SCOPES:
            assert_capture_harness_frozen(
                harness_hash,
                scene_script_hash,
                context=f"before {scope} capture",
            )
            if runtime_source_sha256() != source_hash:
                raise RuntimeError(f"runtime source changed before {scope} capture")
            log_path = EVIDENCE / f"capture_{scope}_runtime.log"
            aggregate_parts: list[str] = []
            for item in SCOPED_ITEMS[scope]:
                assert_renderer_exclusive()
                assert_capture_harness_frozen(
                    harness_hash,
                    scene_script_hash,
                    context=f"before {scope}/{item} capture",
                )
                if runtime_source_sha256() != source_hash:
                    raise RuntimeError(f"runtime source changed before {scope}/{item} capture")
                item_log = EVIDENCE / f".capture_{scope}_{item}_runtime.log"
                failed_log = EVIDENCE / f".rejected_capture_{scope}_{item}_fence.log"
                item_log.unlink(missing_ok=True)
                failed_log.unlink(missing_ok=True)
                command = [
                    godot,
                    "--path", str(ROOT),
                    "--windowed",
                    "--resolution", "1280x720",
                    "--log-file", str(item_log),
                    "--scene", "res://tests/VisualCapture.tscn",
                    f"--capture-scope={scope}",
                    f"--capture-item={item}",
                ]
                print(
                    f"ALDORIA_CAPTURE_STEP scope={scope} item={item} source_sha256={source_hash}",
                    flush=True,
                )
                item_text = ""
                combined = ""
                for attempt in (1, 2):
                    try:
                        result = run_isolated_capture(command, timeout=120)
                    except subprocess.TimeoutExpired as exc:
                        raise RuntimeError(f"{scope}/{item} capture timed out") from exc
                    item_text = item_log.read_text(encoding="utf-8", errors="replace") if item_log.is_file() else ""
                    combined = item_text + "\n" + (result.stdout or "")
                    fence_timeout = "timeout waiting for fence" in combined
                    fence_action = fence_attempt_action(
                        fence_timeout=fence_timeout,
                        attempt=attempt,
                    )
                    if fence_action == "retry":
                        # Preserve the rejected driver log separately for
                        # diagnosis, but never mix it into accepted evidence.
                        if item_log.is_file():
                            item_log.replace(failed_log)
                        (EVIDENCE / f"{item}.png").unlink(missing_ok=True)
                        print(
                            f"ALDORIA_CAPTURE_RETRY scope={scope} item={item} "
                            f"reason=metal_fence cooldown={RENDERER_COOLDOWN_SECONDS:.0f}s",
                            flush=True,
                        )
                        time.sleep(RENDERER_COOLDOWN_SECONDS)
                        assert_renderer_exclusive()
                        continue
                    if result.stdout:
                        print(result.stdout, end="")
                    if result.returncode != 0:
                        raise RuntimeError(f"{scope}/{item} capture exited {result.returncode}")
                    combined_folded = combined.casefold()
                    for token in BAD_LOG_TOKENS:
                        if token.casefold() in combined_folded:
                            raise RuntimeError(f"{scope}/{item} capture emitted {token}")
                    break
                marker = f"ALDORIA_CAPTURE_COMPLETE scope={scope} item={item} count=1"
                marker_count = item_text.count(marker)
                if marker_count != 1:
                    raise RuntimeError(
                        f"{scope}/{item} capture must persist exactly one completion marker "
                        f"in its engine log ({marker_count} found)"
                    )
                if runtime_source_sha256() != source_hash:
                    raise RuntimeError(f"runtime source changed during {scope}/{item} capture")
                assert_capture_harness_frozen(
                    harness_hash,
                    scene_script_hash,
                    context=f"during {scope}/{item} capture",
                )
                aggregate_parts.append(f"=== ALDORIA_CAPTURE_ITEM {item} ===\n{item_text.rstrip()}\n")
                item_log.unlink(missing_ok=True)
                time.sleep(RENDERER_COOLDOWN_SECONDS)
            log_path.write_text("\n".join(aggregate_parts), encoding="utf-8")
            log_hashes[f"tests/evidence/{log_path.name}"] = sha256(log_path)

        missing = [name for name in REQUIRED_CAPTURES if not (EVIDENCE / name).is_file()]
        if missing:
            raise RuntimeError("capture run is incomplete: " + ", ".join(missing))
        if runtime_source_sha256() != source_hash:
            raise RuntimeError("runtime source changed before capture manifest was written")
        assert_capture_harness_frozen(
            harness_hash,
            scene_script_hash,
            context="before capture manifest was written",
        )
        structural_failures = structural_visual_failures(
            ROOT,
            required_captures=REQUIRED_CAPTURES,
            scoped_items=SCOPED_ITEMS,
        )
        if structural_failures:
            raise RuntimeError(
                "pre-review visual evidence is structurally invalid: "
                + "; ".join(structural_failures)
            )
        capture_hashes = {
            f"tests/evidence/{name}": sha256(EVIDENCE / name)
            for name in REQUIRED_CAPTURES
        }
        record = {
            "generated_by": "tools/capture_visual_evidence.py",
            "generated_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
            "runtime_source_sha256": source_hash,
            "capture_harness_sha256": harness_hash,
            "capture_scene_script_sha256": scene_script_hash,
            "scopes": list(SCOPES),
            "captures": capture_hashes,
            "logs": log_hashes,
        }
        manifest_path.write_text(json.dumps(record, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        print(
            f"ALDORIA_FROZEN_CAPTURE_PASS source_sha256={source_hash} "
            f"captures={len(capture_hashes)} scopes={len(SCOPES)} manifest={manifest_path}"
        )
        return 0
    except (OSError, RuntimeError, ValueError) as exc:
        print(f"ALDORIA_FROZEN_CAPTURE_FAIL: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
