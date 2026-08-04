# Aldoria acceptance evidence

This folder is part of the release gate, not decorative documentation. Evidence
must come from the current frozen runtime source and exact exported build; it
must not be copied or hand-edited to satisfy the audit. `export_run.json` binds
the app/PCK hashes to that source, while `performance_run.json` binds both raw
renderer logs to the same source and app.

`tests/run_strict_qa.sh` atomically writes `qa_run.json` only after its compile,
unit, HUD, focused Adventure, Free Roam, quest-route, short endurance, and
endurance-parser lanes all pass on one unchanged runtime source. The manifest
refresh may follow because the QA source checksum deliberately excludes only
the deterministic license manifest. Direct capture and export commands reject a
missing, stale, edited, or harness-mismatched QA record, so release stages cannot
skip ahead by reusing older acceptance logs.

Generate the deterministic viewport set with a real Godot renderer (never
`--headless`). The orchestrator runs every isolated scope sequentially, rejects
concurrent Godot/Blender work, and records checksums proving every image came
from one unchanged runtime source tree:

```sh
python3 tools/capture_visual_evidence.py
```

The harness stages actual runtime models, animations, lighting, weather, terrain,
interiors, and combat inside the current world and saves the viewport output.
Every image also proves the production Quality reflection stack: CC0 HDRI sky
IBL, SSR, SDFGI, SSIL, SSAO, and the honest (unbaked) LightmapGI target. Dynamic
ReflectionProbe nodes are deliberately absent on the Godot 4.6.2 macOS target:
three isolated reproductions produced the same seven-texture Metal shutdown leak.
This is a stability replacement, not permission to label the unbaked lightmap
target as active baked GI; interior, wet-surface, glass, and metal captures remain
hard visual rejection gates for sky leakage or screen-space reflection artifacts.
Before it writes `visual_capture_run.json`, it also rejects repeated Metal fence
timeouts, missing or duplicate completion markers, unreadable or undersized
PNGs, blank/flat frames, duplicate files, and near-identical required pose pairs.
The same structural gate runs again before export; these checks therefore cannot
be deferred until after performance measurement or the 30-minute endurance run.
`visual_review.json` remains `approved: false` until independent QA inspects every
capture and accepts it against the realistic reference. An approval must include
`capture_run_sha256`, the SHA-256 of the exact `visual_capture_run.json` reviewed;
the final audit rejects approval copied from an older capture set. The approved
file must also contain an `items` object with exactly the 22 required PNG
filenames below as keys. Every value must be an object containing
`"approved": true` and a non-empty written `review`; omitted images, extra keys,
or a blanket approval without per-image assessments fail both the pre-export
gate and final audit. The required shape is:

```json
{
  "approved": true,
  "reviewer": "independent-qa",
  "blockers": [],
  "capture_run_sha256": "<sha256 of visual_capture_run.json>",
  "items": {
    "player_closeup.png": {
      "approved": true,
      "review": "Close-up anatomy, materials, hair, clothing, and equipment pass the realistic-art gate."
    }
  }
}
```

The abbreviated example shows one entry only for readability; an actual
approval must include all 22 filenames in the following list.

Required 1280x720-or-larger, distinct captures:

- `player_closeup.png`
- `player_idle_pose.png`
- `player_walk_pose.png`
- `player_run_pose.png`
- `player_block_pose.png`
- `player_move_forward.png` (real W input; start marker establishes travel)
- `player_strafe_right.png` (real D input; start marker establishes travel)
- `horse_closeup.png`
- `horse_walk_pose.png`
- `horse_gallop_pose.png`
- `mounted_rider.png` (visible seated player aligned to the horse at runtime)
- `grey_horse_closeup.png` (neutral Grey Destrier coat retains authored fibre variation)
- `mounted_grey_rider.png` (Grey Destrier uses the same visible, anatomically seated rider path)
- `npc_faces.png` (Maud, Osric, Elian)
- `npc_faces_02.png` (Agnes, Rowan, Tomas)
- `npc_faces_03.png` (Helena, Bren, Aelis)
- `npc_faces_04.png` (Corin, Mira, Alden)
- `village_street.png`
- `forest.png`
- `interior.png`
- `rain.png`
- `combat.png`

Generate the two structural mode logs and the clean-save quest-route log with
the real Godot binary, and retain the full stdout/stderr. The mode runs must
exit zero and print their mode-specific `ALDORIA_ACCEPTANCE_PASS` markers:

```sh
Godot --headless --path . --log-file tests/evidence/adventure_runtime.log --scene res://tests/WorldSmoke.tscn --test-mode=adventure
Godot --headless --path . --log-file tests/evidence/free_roam_runtime.log --scene res://tests/WorldSmoke.tscn --test-mode=free_roam
```

Run the true 1920x1080 Forward+ performance probes without `--headless` through
the release tool. It launches the canonical exported app (not editor Godot),
repeatedly verifies the live executable path, disables vsync, overrides saved
window preferences, retains the raw logs, and refuses to build a report from
missing or malformed markers:

Quality must report native `render_scale=1.00` with `taa=1`; Performance must
report the authored MetalFX scale `0.72` with `taa=0`. The release parser and
final audit reject any other scale/state so downsampling or a stale viewport
cannot manufacture a passing 1080p result.

```sh
python3 tools/release_pipeline.py performance
```

Every village, forest, rainy camp, and inn-interior scenario must meet the
public average targets: Quality 45 FPS and Performance 60 FPS. To prevent a
high average from concealing stutter, the combined sample and every individual
scenario must also meet Quality p99/minimum floors of 30/18 FPS and Performance
p99/minimum floors of 40/24 FPS. The lower tail floors tolerate isolated OS
noise while rejecting recurring hitches and severe single-frame stalls.

The 30–45 minute Adventure claim also has two separate gates. Unit QA validates
the authored 2.5–4.0 km route and its documented focused/exploratory duration
model. The longer integration driver starts from cleared Adventure save data and
physically walks that route through the production terrain, bridge, navigation,
interactions, and sword combat. It never assigns the player's position:

```sh
Godot --headless --path . --log-file tests/evidence/quest_route_runtime.log --scene res://tests/QuestRouteAcceptance.tscn
```

Retain the `ALDORIA_QUEST_ROUTE_PASS` line. It reports measured movement distance,
simulated route time, all 33 progression interactions, and `teleports=0`. This
driver checks route integrity; the 30–45 minute estimate still includes ordinary
human reading, searching, combat/stealth, journal, and decision time documented
in `scripts/acceptance/quest_duration_model.gd`. `tests/run_strict_qa.sh` runs
this scene after both mode smokes, and the final asset audit requires exactly one
clean marker covering 13 chapters, 33 interactions, at least 2.5 km, and zero
teleports.

Do not copy numbers into `performance_report.json`. The report is generated from
checksum-bound raw measurements after the endurance run:

```sh
python3 tools/release_pipeline.py report
```

`macos_export_runtime.log` must be the full console log from launching and
playing the exported `.app`, not an editor run. Build and supervise the exact
arm64 export with:

```sh
python3 tools/release_pipeline.py export
python3 tools/release_pipeline.py endurance
```

The endurance command intentionally runs for at least 1,800 seconds and rejects
shorter values. Play the game throughout that visible session; quitting early is
a failure. The harness prevents system sleep, records start/end markers, proves
that the supervised PID is the exact canonical app executable, samples runnable
process state and advancing CPU time, and binds the log to runtime-source, app,
and PCK hashes. It terminates the app only after the target duration and writes
`endurance_report.json`. Automated liveness is not evidence of player input, so
the visible manual-play requirement remains mandatory.

`performance_report.json` is generated from measured values on the target
M2/8GB Mac and uses this expanded structure (values below are illustrative
thresholds, not evidence):

```json
{
  "hardware": "Apple M2",
  "memory": "8 GB",
  "resolution": "1920x1080",
  "uninterrupted_seconds": 1800,
  "quality": {"worst_scenario_fps": 45.0, "p99_slow_frame_fps": 30.0, "minimum_fps": 18.0, "source_log_sha256": "..."},
  "performance": {"worst_scenario_fps": 60.0, "p99_slow_frame_fps": 40.0, "minimum_fps": 24.0, "source_log_sha256": "..."},
  "endurance": {"architecture": "arm64", "app_binary_sha256": "...", "pack_sha256": "..."}
}
```

The complete final sequence is `python3 tools/release_pipeline.py all`. On the
first invocation for a new source freeze it runs strict QA, refreshes the
deterministic license manifest, captures every visual scope, and then stops at
the mandatory independent-review gate. After QA approves the exact
`visual_capture_run.json` checksum, rerun the same command: it reuses that frozen
capture set, exports an arm64-only app through a staging bundle, measures both
presets, supervises the 30-minute play session, derives the report, and applies
the final strict audit. Run it only after all code and art writers have stopped;
it aborts if sources change during capture or export. Direct `export` commands
enforce the same current-source visual-review gate.

Passing the automated image checks only establishes that captures exist, are
legible, and are distinct. A human visual review against the approved realistic
reference remains mandatory before release.
