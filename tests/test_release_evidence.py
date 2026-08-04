#!/usr/bin/env python3
"""Deterministic unit coverage for release evidence ordering and structure."""

from __future__ import annotations

import json
import plistlib
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from PIL import Image, ImageOps


ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / "tools"
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from capture_visual_evidence import (  # noqa: E402
    REQUIRED_CAPTURES,
    SCOPED_ITEMS,
    SCOPES,
    fence_attempt_action,
)
import capture_visual_evidence as capture_visual_evidence_module  # noqa: E402
import release_pipeline as release_pipeline_module  # noqa: E402
import asset_audit as asset_audit_module  # noqa: E402
from release_evidence import (  # noqa: E402
    QA_LOG_PATTERNS,
    qa_gate_failures,
    qa_runtime_source_sha256,
    structural_visual_failures,
    write_qa_run,
)
from release_pipeline import (  # noqa: E402
    command_preflight,
    parse_gameplay_endurance_text,
    parse_performance,
    require_godot_version,
    require_expected_render_scale,
    require_expected_taa,
    validate_gameplay_endurance_final,
    verify_arm64_app,
    visual_gate_failures,
)


QA_LOG_TEXT = {
    "tests/evidence/editor_compile.log": "Godot Engine compile completed\n",
    "tests/evidence/unit_runtime.log": "ALDORIA_TESTS_PASS\n",
    "tests/evidence/hud_navigation.log": (
        "ALDORIA_HUD_NAVIGATION_PASS "
        "pause,controls_rebinding,compass,reference,dialogue,choice,shop "
        "keyboard_gamepad_focus=verified\n"
    ),
    "tests/evidence/adventure_runtime.log": (
        "ALDORIA_ACCEPTANCE_PASS mode=adventure runtime_interactions=verified\n"
    ),
    "tests/evidence/free_roam_runtime.log": (
        "ALDORIA_ACCEPTANCE_PASS mode=free_roam runtime_interactions=verified\n"
    ),
    "tests/evidence/quest_route_runtime.log": (
        "ALDORIA_QUEST_ROUTE_PASS distance=2600 stages=13 interactions=33 teleports=0 outcome=Mercy\n"
    ),
    "tests/evidence/endurance_driver.log": (
        "ALDORIA_GAMEPLAY_ENDURANCE_FINAL status=pass reason=short_regression\n"
    ),
    "tests/evidence/endurance_parser.log": (
        "ALDORIA_ENDURANCE_PARSER_TEST_PASS valid=accepted stale=rejected\n"
    ),
}


class ReleaseEvidenceTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        for directory in (
            "assets/licenses",
            "data",
            "scenes",
            "scripts",
            "tests/evidence",
            "tools",
        ):
            (self.root / directory).mkdir(parents=True, exist_ok=True)
        (self.root / "assets/licenses/asset-manifest.json").write_text("{}\n")
        (self.root / "scripts/runtime.gd").write_text("extends Node\n")
        (self.root / "project.godot").write_text("[application]\n")
        (self.root / "export_presets.cfg").write_text("[preset.0]\n")
        (self.root / "tests/run_strict_qa.sh").write_text("#!/bin/zsh\n")
        (self.root / "tests/world_smoke.gd").write_text("extends Node\n")
        (self.root / "tools/release_pipeline.py").write_text("# release harness\n")
        (self.root / "tools/release_evidence.py").write_text("# evidence harness\n")
        self.assertEqual(set(QA_LOG_TEXT), set(QA_LOG_PATTERNS))
        for relative, text in QA_LOG_TEXT.items():
            path = self.root / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def test_qa_record_is_bound_to_runtime_harness_and_logs(self) -> None:
        source_hash = qa_runtime_source_sha256(self.root)
        write_qa_run(self.root, expected_source_sha256=source_hash)
        self.assertEqual([], qa_gate_failures(self.root))

        # The required post-QA deterministic manifest refresh is permitted.
        (self.root / "assets/licenses/asset-manifest.json").write_text('{"assets": []}\n')
        self.assertEqual([], qa_gate_failures(self.root))

        (self.root / "scripts/runtime.gd").write_text("extends Node\n# changed\n")
        self.assertTrue(
            any("different runtime source" in failure for failure in qa_gate_failures(self.root))
        )

    def test_qa_record_rejects_changed_log_and_test_harness(self) -> None:
        source_hash = qa_runtime_source_sha256(self.root)
        write_qa_run(self.root, expected_source_sha256=source_hash)
        (self.root / "tests/evidence/adventure_runtime.log").write_text(
            QA_LOG_TEXT["tests/evidence/adventure_runtime.log"] +
            "ALDORIA_ACCEPTANCE_PASS mode=adventure runtime_interactions=verified\n"
        )
        failures = qa_gate_failures(self.root)
        self.assertTrue(any("exactly one required marker" in failure for failure in failures))
        self.assertTrue(any("log changed" in failure for failure in failures))

        (self.root / "tests/evidence/adventure_runtime.log").write_text(
            QA_LOG_TEXT["tests/evidence/adventure_runtime.log"]
        )
        (self.root / "tests/world_smoke.gd").write_text("extends Node\n# changed\n")
        self.assertTrue(
            any("QA harness changed" in failure for failure in qa_gate_failures(self.root))
        )

    def test_runtime_import_settings_are_part_of_every_release_source_hash(self) -> None:
        sidecar = self.root / "assets" / "model.glb.import"
        with (
            patch.object(release_pipeline_module, "ROOT", self.root),
            patch.object(capture_visual_evidence_module, "ROOT", self.root),
            patch.object(asset_audit_module, "ROOT", self.root),
        ):
            before = (
                qa_runtime_source_sha256(self.root),
                release_pipeline_module.runtime_source_sha256(),
                capture_visual_evidence_module.runtime_source_sha256(),
                asset_audit_module.runtime_source_sha256(),
            )
            sidecar.write_text(
                "[params]\nmeshes/generate_lods=true\nanimation/import=true\n"
            )
            after = (
                qa_runtime_source_sha256(self.root),
                release_pipeline_module.runtime_source_sha256(),
                capture_visual_evidence_module.runtime_source_sha256(),
                asset_audit_module.runtime_source_sha256(),
            )
        self.assertTrue(all(first != second for first, second in zip(before, after)))
        # QA deliberately excludes the manifest because it is refreshed after
        # imports settle; all three full release hashes must still agree.
        self.assertEqual(1, len(set(after[1:])))

    def test_qa_record_requires_complete_hud_navigation_marker(self) -> None:
        (self.root / "tests/evidence/hud_navigation.log").write_text(
            "ALDORIA_HUD_NAVIGATION_PASS\n"
        )
        with self.assertRaisesRegex(RuntimeError, "exactly one required marker"):
            write_qa_run(
                self.root,
                expected_source_sha256=qa_runtime_source_sha256(self.root),
            )

    def test_repeated_fence_timeout_never_passes(self) -> None:
        self.assertEqual("accept", fence_attempt_action(fence_timeout=False, attempt=1))
        self.assertEqual("retry", fence_attempt_action(fence_timeout=True, attempt=1))
        with self.assertRaisesRegex(RuntimeError, "fence timeout"):
            fence_attempt_action(fence_timeout=True, attempt=2)

    def test_performance_evidence_rejects_downscaled_quality_or_wrong_performance_scale(self) -> None:
        require_expected_render_scale("Quality", 1.0)
        require_expected_render_scale("Performance", 0.72)
        require_expected_taa("Quality", 1)
        require_expected_taa("Performance", 0)
        with self.assertRaisesRegex(RuntimeError, "Quality render scale"):
            require_expected_render_scale("Quality", 0.9)
        with self.assertRaisesRegex(RuntimeError, "Performance render scale"):
            require_expected_render_scale("Performance", 0.8)
        with self.assertRaisesRegex(RuntimeError, "Quality TAA state"):
            require_expected_taa("Quality", 0)
        with self.assertRaisesRegex(RuntimeError, "Performance TAA state"):
            require_expected_taa("Performance", 1)

    def test_release_requires_exact_godot_4_6_2_stable_line(self) -> None:
        self.assertEqual(
            "4.6.2.stable.official.fbe6228777e7",
            require_godot_version("4.6.2.stable.official.fbe6228777e7\n"),
        )
        for unsupported in ("", "4.6.1.stable.official", "4.7.1.stable.official"):
            with self.assertRaisesRegex(RuntimeError, "requires Godot 4.6.2.stable"):
                require_godot_version(unsupported)

    def test_preflight_pins_strict_qa_to_the_verified_godot_binary(self) -> None:
        verified = Path("/verified/Godot")
        with (
            patch.object(
                release_pipeline_module,
                "verified_godot_binary",
                return_value=(verified, "4.6.2.stable.official"),
            ),
            patch.object(release_pipeline_module, "run_checked") as run_checked,
        ):
            command_preflight(None)
        repack_command = run_checked.call_args_list[0].args[0]
        self.assertTrue(repack_command[1].endswith("tools/repack_foliage_alpha.py"))
        strict_qa_command = run_checked.call_args_list[1].args[0]
        self.assertEqual("/usr/bin/env", strict_qa_command[0])
        self.assertEqual(f"GODOT={verified}", strict_qa_command[1])
        self.assertTrue(strict_qa_command[2].endswith("tests/run_strict_qa.sh"))

    def test_endurance_markers_reject_out_of_order_start_heartbeat_and_final(self) -> None:
        start = (
            "ALDORIA_GAMEPLAY_ENDURANCE_START version=1 target_seconds=1800 "
            "test_mode=0 npc_count=12 horse_count=2"
        )
        heartbeat = "ALDORIA_GAMEPLAY_ENDURANCE_HEARTBEAT seq=1 elapsed=10"
        final = (
            "ALDORIA_GAMEPLAY_ENDURANCE_FINAL seq=1 elapsed=1800 "
            "status=complete reason=target_elapsed"
        )
        parsed = parse_gameplay_endurance_text(
            "\n".join((start, heartbeat, final)),
            expected_target_seconds=1800,
            require_final=True,
        )
        self.assertEqual("complete", parsed["final"]["status"])
        with self.assertRaisesRegex(RuntimeError, "HEARTBEAT precedes START"):
            parse_gameplay_endurance_text(
                "\n".join((heartbeat, start, final)),
                expected_target_seconds=1800,
                require_final=True,
            )
        with self.assertRaisesRegex(RuntimeError, "HEARTBEAT follows FINAL"):
            parse_gameplay_endurance_text(
                "\n".join((start, final, heartbeat)),
                expected_target_seconds=1800,
                require_final=True,
            )
        audit_failures: list[str] = []
        asset_audit_module._parse_endurance_markers(
            "\n".join((start, final, heartbeat)), audit_failures
        )
        self.assertTrue(any("HEARTBEAT follows FINAL" in item for item in audit_failures))

    def test_endurance_rejects_test_world_and_non_target_completion(self) -> None:
        production_start = (
            "ALDORIA_GAMEPLAY_ENDURANCE_START version=1 target_seconds=1800 "
            "test_mode=0 npc_count=12 horse_count=2"
        )
        test_start = production_start.replace("test_mode=0", "test_mode=1")
        with self.assertRaisesRegex(RuntimeError, "production non-test"):
            parse_gameplay_endurance_text(
                test_start,
                expected_target_seconds=1800,
                require_final=False,
            )
        with self.assertRaisesRegex(RuntimeError, "fewer than 12"):
            parse_gameplay_endurance_text(
                production_start.replace("npc_count=12", "npc_count=11"),
                expected_target_seconds=1800,
                require_final=False,
            )
        with self.assertRaisesRegex(RuntimeError, "fewer than two"):
            parse_gameplay_endurance_text(
                production_start.replace("horse_count=2", "horse_count=1"),
                expected_target_seconds=1800,
                require_final=False,
            )
        with self.assertRaisesRegex(RuntimeError, "unexpected reason"):
            validate_gameplay_endurance_final(
                {"status": "complete", "reason": "manual_override", "elapsed": "1800"},
                1800,
            )

    def test_performance_parser_requires_full_scenario_sample_budget(self) -> None:
        path = self.root / "tests" / "evidence" / "performance_quality.log"
        scenario_lines = (
            "ALDORIA_PERFORMANCE_SCENARIO preset=Quality name=village "
            "average_fps=50.00 minimum_fps=30.00 p99_slow_frame_fps=42.00 frames=240\n"
            "ALDORIA_PERFORMANCE_SCENARIO preset=Quality name=forest "
            "average_fps=48.00 minimum_fps=28.00 p99_slow_frame_fps=40.00 frames=240\n"
            "ALDORIA_PERFORMANCE_SCENARIO preset=Quality name=camp_rain "
            "average_fps=49.00 minimum_fps=29.00 p99_slow_frame_fps=41.00 frames=240\n"
            "ALDORIA_PERFORMANCE_SCENARIO preset=Quality name=inn_interior "
            "average_fps=55.00 minimum_fps=32.00 p99_slow_frame_fps=45.00 frames=240\n"
        )
        summary = (
            "ALDORIA_PERFORMANCE_MEASURED preset=Quality resolution=1920x1080 "
            "window=1920x1080 rendering_method=forward_plus render_scale=1.00 taa=1 "
            "load_ms=125.00 average_fps=50.00 minimum_fps=28.00 "
            "p99_slow_frame_fps=40.00 frames=960 worst_scenario=forest "
            "worst_scenario_fps=48.00 scenarios=4\n"
        )
        path.write_text(scenario_lines + summary)
        self.assertEqual(960, parse_performance(path, "Quality")["frames"])

        path.write_text(scenario_lines.replace("frames=240", "frames=239", 1) + summary)
        with self.assertRaisesRegex(RuntimeError, "expected 240"):
            parse_performance(path, "Quality")

        path.write_text(scenario_lines + summary.replace("frames=960", "frames=959"))
        with self.assertRaisesRegex(RuntimeError, "expected 960"):
            parse_performance(path, "Quality")

    def test_arm64_verifier_rejects_wrong_bundle_identity(self) -> None:
        app = self.root / "builds" / "Kingdoms of Aldoria.app"
        executable = app / "Contents" / "MacOS" / "Kingdoms of Aldoria"
        pack = app / "Contents" / "Resources" / "Kingdoms of Aldoria.pck"
        info_plist = app / "Contents" / "Info.plist"
        executable.parent.mkdir(parents=True)
        pack.parent.mkdir(parents=True)
        executable.write_bytes(b"arm64 executable")
        pack.write_bytes(b"pack")
        metadata = {
            "CFBundleDisplayName": "Kingdoms of Aldoria",
            "CFBundleExecutable": "Kingdoms of Aldoria",
            "CFBundleIdentifier": "com.aldoria.kingdoms",
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": "0.1.0",
            "LSArchitecturePriority": ["arm64"],
            "LSMinimumSystemVersionByArchitecture": {"arm64": "11.00"},
        }
        with info_plist.open("wb") as stream:
            plistlib.dump(metadata, stream)
        with (
            patch.object(
                release_pipeline_module,
                "run_checked",
                return_value=SimpleNamespace(stdout="arm64\n"),
            ),
            patch.object(release_pipeline_module, "runtime_source_mtime_ns", return_value=0),
        ):
            self.assertEqual("arm64", verify_arm64_app(app)["architecture"])
            metadata["CFBundleIdentifier"] = "com.example.wrong"
            with info_plist.open("wb") as stream:
                plistlib.dump(metadata, stream)
            with self.assertRaisesRegex(RuntimeError, "CFBundleIdentifier"):
                verify_arm64_app(app)

    def test_endurance_driver_uses_mesh_aware_mounted_visibility_contract(self) -> None:
        source = (ROOT / "scripts" / "acceptance" / "endurance_driver.gd").read_text()
        sample = source.split("func _sample_gameplay_state() -> void:", 1)[1].split(
            "\nfunc _sample_facing", 1
        )[0]
        self.assertIn("_player.mounted_rider_visual_ready()", sample)
        self.assertNotIn("visual.visible", sample)

    def test_structural_visual_gate_rejects_duplicates_fences_and_small_images(self) -> None:
        evidence = self.root / "tests/evidence"
        gradient = Image.linear_gradient("L").resize((1280, 720)).convert("RGB")
        alternate = ImageOps.colorize(
            Image.linear_gradient("L").resize((1280, 720), Image.Resampling.NEAREST),
            black=(8, 28, 72),
            white=(245, 211, 120),
        )
        gradient.save(evidence / "one.png")
        alternate.save(evidence / "two.png")
        log = evidence / "capture_world_runtime.log"
        log.write_text(
            "ALDORIA_CAPTURE_COMPLETE scope=world item=one count=1\n"
            "ALDORIA_CAPTURE_COMPLETE scope=world item=two count=1\n"
        )
        arguments = {
            "required_captures": ("one.png", "two.png"),
            "scoped_items": {"world": ("one", "two")},
        }
        self.assertEqual([], structural_visual_failures(self.root, **arguments))

        shutil.copyfile(evidence / "one.png", evidence / "two.png")
        self.assertTrue(
            any("duplicate files" in failure for failure in structural_visual_failures(self.root, **arguments))
        )

        alternate.save(evidence / "two.png")
        log.write_text(log.read_text() + "timeout waiting for fence\n")
        self.assertTrue(
            any("fence" in failure for failure in structural_visual_failures(self.root, **arguments))
        )

        log.write_text(
            "ALDORIA_CAPTURE_COMPLETE scope=world item=one count=1\n"
            "ALDORIA_CAPTURE_COMPLETE scope=world item=two count=1\n"
        )
        gradient.resize((640, 360)).save(evidence / "one.png")
        self.assertTrue(
            any("below 1280x720" in failure for failure in structural_visual_failures(self.root, **arguments))
        )

    def test_structural_visual_gate_requires_runtime_motion_mount_and_rain_proofs(self) -> None:
        evidence = self.root / "tests/evidence"
        scopes = {
            "player": (
                "player_closeup", "player_idle_pose", "player_walk_pose",
                "player_run_pose", "player_block_pose", "player_move_forward",
                "player_strafe_right",
            ),
            "horse": (
                "horse_closeup", "horse_walk_pose", "horse_gallop_pose",
                "mounted_rider", "grey_horse_closeup", "mounted_grey_rider",
            ),
            "world": ("village_street", "forest", "interior", "rain"),
        }
        for scope, items in scopes.items():
            completions = "".join(
                f"ALDORIA_CAPTURE_COMPLETE scope={scope} item={item} count=1\n"
                for item in items
            )
            reflection_markers = "".join(
                f"ALDORIA_PRODUCTION_REFLECTION_STACK item={item} hdri=1 sky=1 sky_quality=1 radiance_256=1 ssr=1 sdfgi=1 ssil=1 ssao=1 lightmap_target=1 probes=0 taa=1 render_scale=1.00 warmup_frames=40 own_world_3d=1\n"
                for item in items
            )
            (evidence / f"capture_{scope}_runtime.log").write_text(completions + reflection_markers)
        player_log = evidence / "capture_player_runtime.log"
        player_log.write_text(
            player_log.read_text() +
            "ALDORIA_PLAYER_MOTION_EVIDENCE item=player_move_forward distance=1.200 facing_dot=0.995 start_marker=1\n" +
            "ALDORIA_PLAYER_MOTION_EVIDENCE item=player_strafe_right distance=1.100 facing_dot=0.991 start_marker=1\n"
        )
        horse_log = evidence / "capture_horse_runtime.log"
        horse_log.write_text(
            horse_log.read_text() +
            "ALDORIA_HORSE_VISUAL_SUBJECT mount_id=alder_courser\n" * 4 +
            "ALDORIA_HORSE_VISUAL_SUBJECT mount_id=grey_destrier\n" * 2 +
            "ALDORIA_MOUNTED_CAPTURE mount_id=alder_courser visible=1 aligned=1 seated=1 animation=RideGallop gait_set=1 sit_fallback=0 production_transition=1 phase_sync=1 speed_sync=1\n" +
            "ALDORIA_MOUNTED_CAPTURE mount_id=grey_destrier visible=1 aligned=1 seated=1 animation=RideTrot gait_set=1 sit_fallback=0 production_transition=1 phase_sync=1 speed_sync=1\n"
        )
        world_log = evidence / "capture_world_runtime.log"
        world_log.write_text(
            world_log.read_text() +
            "ALDORIA_RAIN_CAPTURE weather=rain particles=1 splashes=1 puddles=1\n"
        )
        arguments = {"required_captures": (), "scoped_items": scopes}
        self.assertEqual([], structural_visual_failures(self.root, **arguments))

        player_log.write_text(player_log.read_text().replace(" start_marker=1", " start_marker=0", 1))
        failures = structural_visual_failures(self.root, **arguments)
        self.assertTrue(any("displacement/facing/start-marker" in failure for failure in failures))

        player_log.write_text(player_log.read_text().replace(" start_marker=0", " start_marker=1", 1))
        world_log.write_text(world_log.read_text().replace("puddles=1", "puddles=0"))
        failures = structural_visual_failures(self.root, **arguments)
        self.assertTrue(any("rain capture" in failure for failure in failures))

        world_log.write_text(world_log.read_text().replace("puddles=0", "puddles=1"))
        horse_log.write_text(horse_log.read_text().replace("aligned=1", "aligned=0", 1))
        failures = structural_visual_failures(self.root, **arguments)
        self.assertTrue(any("gait-specific rider proof" in failure for failure in failures))

        horse_log.write_text(horse_log.read_text().replace("aligned=0", "aligned=1", 1).replace("sit_fallback=0", "sit_fallback=1", 1))
        failures = structural_visual_failures(self.root, **arguments)
        self.assertTrue(any("gait-specific rider proof" in failure for failure in failures))

        horse_log.write_text(horse_log.read_text().replace("sit_fallback=1", "sit_fallback=0", 1))
        horse_log.write_text(horse_log.read_text().replace("phase_sync=1", "phase_sync=0", 1))
        failures = structural_visual_failures(self.root, **arguments)
        self.assertTrue(any("gait-specific rider proof" in failure for failure in failures))

        horse_log.write_text(horse_log.read_text().replace("phase_sync=0", "phase_sync=1", 1))
        player_log.write_text(player_log.read_text().replace("ssr=1", "ssr=0", 1))
        failures = structural_visual_failures(self.root, **arguments)
        self.assertTrue(any("HDRI/Quality reflection proof" in failure for failure in failures))

    def _write_complete_visual_gate_fixture(self) -> tuple[Path, Path]:
        evidence = self.root / "tests/evidence"
        harness = self.root / "tools/capture_visual_evidence.py"
        scene_script = self.root / "tests/visual_capture.gd"
        harness.write_text("# deterministic capture harness\n")
        scene_script.write_text("extends Node\n")

        gradient = Image.linear_gradient("L").resize((1280, 720))
        for index, name in enumerate(REQUIRED_CAPTURES):
            # Keep every required frame non-flat and checksum-distinct so this
            # fixture reaches the review-schema checks instead of failing an
            # earlier image-integrity gate.
            ImageOps.colorize(
                gradient,
                black=(index * 29 % 150, index * 47 % 150, index * 61 % 150),
                white=(255 - index * 17 % 90, 255 - index * 31 % 90, 255 - index * 43 % 90),
            ).save(evidence / name)

        for scope, items in SCOPED_ITEMS.items():
            lines: list[str] = []
            for item in items:
                lines.extend((
                    f"ALDORIA_CAPTURE_COMPLETE scope={scope} item={item} count=1",
                    f"ALDORIA_PRODUCTION_REFLECTION_STACK item={item} "
                    "hdri=1 sky=1 sky_quality=1 radiance_256=1 ssr=1 sdfgi=1 "
                    "ssil=1 ssao=1 lightmap_target=1 probes=0 taa=1 "
                    "render_scale=1.00 warmup_frames=40 own_world_3d=1",
                ))
            if scope == "player":
                lines.extend((
                    "ALDORIA_PLAYER_MOTION_EVIDENCE item=player_move_forward distance=1.200 facing_dot=0.995 start_marker=1",
                    "ALDORIA_PLAYER_MOTION_EVIDENCE item=player_strafe_right distance=1.100 facing_dot=0.991 start_marker=1",
                ))
            elif scope == "horse":
                lines.extend(["ALDORIA_HORSE_VISUAL_SUBJECT mount_id=alder_courser"] * 4)
                lines.extend(["ALDORIA_HORSE_VISUAL_SUBJECT mount_id=grey_destrier"] * 2)
                lines.extend((
                    "ALDORIA_MOUNTED_CAPTURE mount_id=alder_courser visible=1 aligned=1 seated=1 animation=RideGallop gait_set=1 sit_fallback=0 production_transition=1 phase_sync=1 speed_sync=1",
                    "ALDORIA_MOUNTED_CAPTURE mount_id=grey_destrier visible=1 aligned=1 seated=1 animation=RideTrot gait_set=1 sit_fallback=0 production_transition=1 phase_sync=1 speed_sync=1",
                ))
            elif scope == "npc":
                lines.extend((
                    "ALDORIA_NPC_CONTACT_SHEET page=1 ids=maud,osric,elian",
                    "ALDORIA_NPC_CONTACT_SHEET page=2 ids=agnes,rowan,tomas",
                    "ALDORIA_NPC_CONTACT_SHEET page=3 ids=helena,bren,aelis",
                    "ALDORIA_NPC_CONTACT_SHEET page=4 ids=corin,mira,alden",
                ))
            elif scope == "world":
                lines.append("ALDORIA_RAIN_CAPTURE weather=rain particles=1 splashes=1 puddles=1")
            (evidence / f"capture_{scope}_runtime.log").write_text("\n".join(lines) + "\n")

        capture_run = evidence / "visual_capture_run.json"
        capture_run.write_text(json.dumps({
            "generated_by": "tools/capture_visual_evidence.py",
            "runtime_source_sha256": release_pipeline_module.runtime_source_sha256(),
            "capture_harness_sha256": release_pipeline_module.sha256(harness),
            "capture_scene_script_sha256": release_pipeline_module.sha256(scene_script),
            "scopes": list(SCOPES),
            "captures": {
                f"tests/evidence/{name}": release_pipeline_module.sha256(evidence / name)
                for name in REQUIRED_CAPTURES
            },
            "logs": {
                f"tests/evidence/capture_{scope}_runtime.log": release_pipeline_module.sha256(
                    evidence / f"capture_{scope}_runtime.log"
                )
                for scope in SCOPES
            },
        }, indent=2, sort_keys=True) + "\n")
        return capture_run, evidence / "visual_review.json"

    def test_visual_review_gate_requires_all_22_item_decisions(self) -> None:
        evidence = self.root / "tests/evidence"
        with patch.multiple(
            release_pipeline_module,
            ROOT=self.root,
            EVIDENCE=evidence,
            VISUAL_CAPTURE_RUN=evidence / "visual_capture_run.json",
            VISUAL_REVIEW=evidence / "visual_review.json",
            CAPTURE_HARNESS=self.root / "tools/capture_visual_evidence.py",
            CAPTURE_SCENE_SCRIPT=self.root / "tests/visual_capture.gd",
        ):
            capture_run, review_path = self._write_complete_visual_gate_fixture()
            items = {
                name: {"approved": True, "review": f"Reviewed production frame {name}."}
                for name in REQUIRED_CAPTURES
            }
            review_path.write_text(json.dumps({
                "approved": True,
                "reviewer": "independent-qa",
                "blockers": [],
                "capture_run_sha256": release_pipeline_module.sha256(capture_run),
                "items": items,
            }, indent=2, sort_keys=True) + "\n")
            self.assertEqual([], visual_gate_failures(require_approval=True))

            items.pop(REQUIRED_CAPTURES[-1])
            review_path.write_text(json.dumps({
                "approved": True,
                "reviewer": "independent-qa",
                "blockers": [],
                "capture_run_sha256": release_pipeline_module.sha256(capture_run),
                "items": items,
            }, indent=2, sort_keys=True) + "\n")
            self.assertTrue(any(
                "itemize exactly 22" in failure
                for failure in visual_gate_failures(require_approval=True)
            ))

    def test_visual_review_gate_rejects_stale_capture_manifest_binding(self) -> None:
        evidence = self.root / "tests/evidence"
        with patch.multiple(
            release_pipeline_module,
            ROOT=self.root,
            EVIDENCE=evidence,
            VISUAL_CAPTURE_RUN=evidence / "visual_capture_run.json",
            VISUAL_REVIEW=evidence / "visual_review.json",
            CAPTURE_HARNESS=self.root / "tools/capture_visual_evidence.py",
            CAPTURE_SCENE_SCRIPT=self.root / "tests/visual_capture.gd",
        ):
            _capture_run, review_path = self._write_complete_visual_gate_fixture()
            review_path.write_text(json.dumps({
                "approved": True,
                "reviewer": "independent-qa",
                "blockers": [],
                "capture_run_sha256": "0" * 64,
                "items": {
                    name: {"approved": True, "review": f"Reviewed production frame {name}."}
                    for name in REQUIRED_CAPTURES
                },
            }, indent=2, sort_keys=True) + "\n")
            self.assertTrue(any(
                "not bound to the current capture manifest" in failure
                for failure in visual_gate_failures(require_approval=True)
            ))


if __name__ == "__main__":
    unittest.main()
