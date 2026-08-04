# Development Status

## Snapshot status

This repository is a recoverable development snapshot. It contains the Godot project, runtime assets, retained art sources, deterministic generation/optimization tools, data resources, tests, licence manifest, architecture documentation, and a downloadable macOS application attached to the private GitHub Release.

## Verified in this snapshot

- Godot 4.6.2 Forward+ project structure.
- Adventure and Free Roam rule sets with separate saves.
- Player locomotion, stamina, interaction, and foot combat systems.
- Two mount definitions and rider-presence/contact contracts.
- 12 named NPC schedules.
- Quest, inventory, trading, gathering, weather, time, HUD, settings, and persistence source.
- Five dedicated interior asset paths and the broader Kingsmead region composition.
- Checksum-bound asset manifest and deterministic asset tooling.
- 227 Python regression tests passing before packaging.

## Not yet final-approved

- The complete fresh visual set has not passed the no-placeholder realism review.
- Fresh renderer capture on the snapshot machine hit a Metal fence timeout after asset regeneration; the README uses the last stable in-engine captures.
- NPC individuality, player/horse close presentation, interior density, forest alpha/placement, rain, village composition, and combat imagery still require final visual review.
- Strict current-source Godot runtime QA must be rerun after the visual source freeze.
- A physical gamepad acceptance run is not recorded.
- The current app is a development snapshot, not the performance-approved release.
- Four-scenario performance evidence and the exact 1,800-second exported-app endurance run remain outstanding.

## Release gate

The final label may only replace `development snapshot` after all visual captures are approved, runtime acceptance is current, the app is rebuilt from the same source hash, Quality reaches the target on the M2/8 GB reference machine, the Performance preset is measured, the 30-minute exported-app run completes, and the final asset/release audit reports zero failures.
