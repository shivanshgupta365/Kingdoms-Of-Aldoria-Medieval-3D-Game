# Aldoria Architecture

## System goals

Aldoria is a single-player, offline third-person game with one authoritative world simulation. The architecture separates immutable design data, persistent cross-scene state, actor behavior, generated world composition, presentation, and acceptance tooling. This keeps Adventure and Free Roam on the same world implementation while allowing their rules to differ cleanly.

## Runtime layers

### 1. Data resources

Godot resources under `data/` describe content without embedding it in controller logic:

- `GameMode` and `ModeRules` select Adventure or Free Roam capabilities.
- `ItemDefinition` describes inventory, loot, trade, and gathering items.
- `NPCSchedule` defines work, eat, wander, and sleep blocks for 12 named NPCs.
- `QuestDefinition`, `QuestStageDefinition`, and `QuestState` model the A Bell for Dawn state machine.
- `MountDefinition` describes the Alder Courser and Grey Destrier.
- `Interactable` and world-specific interactable actors expose a consistent interaction contract.

This layer is intentionally declarative. Adding an item, adjusting a schedule, or changing a mode restriction should not require rewriting the player controller.

### 2. Persistent services

Five autoloads own state that must survive scene transitions and coordinated system changes:

| Service | Responsibility |
|---|---|
| `GameFlow` | Active mode, mode rules, run lifecycle, pause/scene coordination |
| `SaveService` | Versioned atomic saves, migration, recovery, separate mode slots |
| `QuestService` | Quest state, stage transitions, outcomes, restore reconciliation |
| `WorldClock` | Time progression, weather state, day/night signals |
| `AudioService` | Bus settings, input-binding labels, footsteps and spatial cues |

Saves are separated as `user://adventure_v1.save` and `user://free_roam_v1.save`. Writes use a temporary file and replacement path so an interrupted write does not silently destroy the last usable save.

### 3. World composition

`scripts/world/world_builder.gd` assembles the approximately 600 × 600 metre region: Kingsmead, farms, woodland, river crossing, stable, ruins, trails, camp, authored structures, interiors, vegetation, navigation, lighting, fog, weather, NPCs, horses, bandits, gatherables, and quest objects.

The world is deterministic enough for acceptance tests but still varied in placement and simulation. Seamless interior doors keep the player in the same world state. Navigation agents and door controllers coordinate traversal rather than teleporting characters between disconnected maps.

### 4. Actor controllers

- `PlayerController` owns third-person locomotion, camera-relative input, stamina, jump, crouch, dodge, interaction targeting, foot combat, footsteps, and mounting transitions.
- `HorseController` owns mount/dismount, rider attachment, gait selection, turning, stamina, follow/wait/whistle behavior, and mounted camera coordination.
- `NPCController` owns schedules, pathfinding, doors, contextual interactions, head-look, shops, weather reactions, and danger reactions.
- `BanditController` owns patrol, investigation, chase, attack, hit reaction, defeat, collision state, and loot behavior.

Movement and visuals have separate transforms. Godot's forward convention and imported character forward axes are normalized in the controller so the visible character faces actual travel during every cardinal input.

### 5. Presentation

`scripts/ui/hud.gd` presents contextual prompts, combat-only health/stamina, dialogue, journal, inventory, compass, settings, controls, pause, save, and quit. The HUD reads current mode and runtime state rather than maintaining a parallel game state.

### 6. Rendering and assets

The Quality path uses Godot Forward+ with TAA, SSAO, SSIL, SDFGI, screen-space reflections, HDRI sky lighting, contact shadows, volumetric fog, terrain material blending, weather, and a day/night cycle. Performance work is intended to preserve materials and silhouettes through LOD selection, instancing, culling, occlusion, and compressed imports.

Asset provenance is a build input. `assets/licenses/asset-manifest.json` stores source URL, author, license, checksum, modifications, and attribution. Generation and optimization tools produce deterministic derivatives and the audit refuses missing or drifting records.

## Mode flow

```mermaid
stateDiagram-v2
    [*] --> MainMenu
    MainMenu --> Adventure: choose Adventure
    MainMenu --> FreeRoam: choose Free Roam
    Adventure --> World: load adventure_v1.save
    FreeRoam --> World: load free_roam_v1.save
    World --> Paused
    Paused --> World
    World --> MainMenu: save and return
```

Both branches instantiate the same world. `ModeRules` disables hostiles, damage, quest pressure, and combat progression in Free Roam while retaining exploration, routines, horses, trade, gathering, interiors, inventory, weather, and saving.

## Interaction flow

```mermaid
sequenceDiagram
    participant Input
    participant Player
    participant Target as Interactable
    participant Rules as GameFlow/ModeRules
    participant State as Quest/Inventory/Save
    Input->>Player: E / controller interact
    Player->>Target: distance + facing + line-of-sight query
    Target->>Rules: is this action allowed in current mode?
    Rules-->>Target: allow / deny with context
    Target->>State: dialogue, trade, gather, mount, door or quest mutation
    State-->>Player: updated prompt, HUD and persistent state
```

## Quest architecture

The quest is a resource-defined directed sequence rather than bespoke flags scattered through NPC scripts. Stages cover steward introduction, missing cart investigation, witness conversations, environmental clues, bandit-camp approach, combat or stealth resolution, supply recovery, and outcome choice. Quest-specific world actors identify themselves by stable IDs so restore reconciliation can rebuild their visible and interactive state from the saved quest state.

## Build and evidence pipeline

The intended release pipeline is deliberately stricter than a normal export:

1. Repack and verify foliage alpha inputs.
2. Run source and contract tests.
3. Import assets with the Apple-compatible cache path.
4. Capture a checksum-bound visual set using the real Forward+ renderer.
5. Require explicit visual approval for that exact capture manifest.
6. Export, thin to arm64, ad-hoc sign, and verify the app.
7. Measure Quality and Performance scenarios.
8. Run the exported app for exactly 1,800 seconds.
9. Bind reports and app hashes to the frozen source.

The GitHub development snapshot is packaged outside the final approval pipeline because the visual and endurance gates are still open. That distinction is recorded in `docs/DEVELOPMENT_STATUS.md` and in the Release notes.

## Key extension points

- Add content through `.tres` resources before adding controller branches.
- Add a service only when state genuinely crosses actors/scenes.
- Keep interactions behind the common target contract.
- Preserve stable IDs for saved world entities.
- Add every new external or generated asset to the manifest.
- Add a regression test whenever a runtime bug is fixed.
- Do not treat old captures or an old `.app` as evidence for newer source.
