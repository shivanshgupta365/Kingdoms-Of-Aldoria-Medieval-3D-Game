<div align="center">

# ⚔️ KINGDOMS OF ALDORIA

### A grounded medieval region built for exploration, consequence, and quiet life

[![Godot](https://img.shields.io/badge/Godot-4.6.2-478CBF?style=for-the-badge&logo=godot-engine&logoColor=white)](https://godotengine.org/)
[![Platform](https://img.shields.io/badge/macOS-Apple%20Silicon-111111?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/shivanshgupta365/kingdoms-of-aldoria/releases/latest)
[![Renderer](https://img.shields.io/badge/Renderer-Forward%2B-C59664?style=for-the-badge)](https://docs.godotengine.org/)
[![Status](https://img.shields.io/badge/Status-Development%20Snapshot-BD7B3C?style=for-the-badge)](docs/DEVELOPMENT_STATUS.md)

**Adventure when you want consequence. Free Roam when you want a world to inhabit.**

[Download the latest private macOS build](https://github.com/shivanshgupta365/kingdoms-of-aldoria/releases/latest) · [Architecture](docs/ARCHITECTURE.md) · [Creative direction](docs/DESIGN_AND_CREATIVE_DIRECTION.md) · [Restore guide](docs/RESTORE.md)

</div>

> [!IMPORTANT]
> This repository and its Releases are private. A download works for the owner and explicitly invited collaborators. The current package is a development snapshot, not the final realism-approved release.

## The world at a glance

| Kingsmead | Alderwood |
|---|---|
| ![Kingsmead village street](tests/evidence/village_street.png) | ![Alderwood forest](tests/evidence/forest.png) |

| Mounted travel | Enterable interiors |
|---|---|
| ![Mounted rider](tests/evidence/mounted_rider.png) | ![Inn interior](tests/evidence/interior.png) |

<div align="center">

![Sword and shield combat](tests/evidence/combat.png)

<sub>Five real in-engine development captures. Visual replacement and final approval remain active work.</sub>

</div>

## Two ways to live in Aldoria

| Adventure | Free Roam |
|---|---|
| Follow **A Bell for Dawn**, investigate a missing supply cart, question witnesses, trace environmental clues, confront a bandit camp, recover the supplies, and choose Mercy or Justice. | Explore without hostiles, damage, or quest pressure. Ride, trade, gather, enter buildings, watch NPC routines, and experience the weather and day cycle. |

The playable region centers on Kingsmead and its surrounding farms, forest, river crossing, stable, ruins, trails, and bandit territory. It contains 12 scheduled named NPCs, two individually rideable horses, five dedicated enterable interiors, combat, dialogue, loot, trading, gathering, inventory, saving, weather, and a restrained HUD.

## Why the project is structured this way

Aldoria is one dense offline world rather than several thin maps. Game modes are data-driven rules applied to the same simulation, so peaceful Free Roam and consequential Adventure do not drift into two different games. Characters, mounts, quests, schedules, and items are resources; persistent services own cross-scene state; actor controllers own moment-to-moment behavior; and an evidence-driven release pipeline prevents stale screenshots or old builds from being mistaken for the current source.

```mermaid
flowchart LR
    INPUT[Keyboard / mouse / gamepad] --> ACTORS[Player · Horse · NPC · Bandit controllers]
    DATA[Mode · Item · Quest · Schedule · Mount resources] --> SERVICES[GameFlow · Save · Quest · Clock · Audio]
    SERVICES --> WORLD[600 × 600 m Kingsmead simulation]
    ACTORS <--> WORLD
    WORLD --> UI[HUD · dialogue · journal · inventory · settings]
    ASSETS[Checksum-bound PBR assets] --> WORLD
    QA[Static tests · runtime QA · visual review · endurance] --> BUILD[macOS Apple Silicon package]
```

Read the complete system boundaries and runtime flows in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). The artistic intent, historical mood, constraints, and key tradeoffs are in [docs/DESIGN_AND_CREATIVE_DIRECTION.md](docs/DESIGN_AND_CREATIVE_DIRECTION.md).

## Controls

| Action | Input |
|---|---|
| Move / sprint / crouch | `WASD` / `Shift` / `Ctrl` |
| Jump / dodge | `Space` / `Alt` |
| Interact or mount | `E` |
| Light / heavy attack | Left mouse / `Q` |
| Block | Right mouse |
| Whistle for horse | `R` |
| Journal / inventory / pause | `J` / `I` / `Esc` |

Bindings can be changed in settings. Standard gamepad input is supported by the project, while final physical-controller acceptance is still pending.

## Run from source

Requirements: macOS on Apple Silicon, Git LFS, and Godot 4.6.2 Standard.

```bash
git lfs install
git clone https://github.com/shivanshgupta365/kingdoms-of-aldoria.git
cd kingdoms-of-aldoria
git lfs pull
open -a Godot project.godot
```

For exact recovery steps, generated-asset commands, save locations, and verification, see [docs/RESTORE.md](docs/RESTORE.md).

## Verification

```bash
python3 -m pytest -q
python3 tools/refresh_asset_manifest.py
python3 tools/asset_audit.py
```

The repository currently passes **227 Python regression tests**. Final release approval additionally requires the strict Godot runtime suite, an approved fresh visual set, a current-source app export, performance evidence, and the exact 1,800-second exported-app endurance run. See [docs/DEVELOPMENT_STATUS.md](docs/DEVELOPMENT_STATUS.md) for the honest gate status.

## Asset provenance

Every shipped asset is checksum-bound in [`assets/licenses/asset-manifest.json`](assets/licenses/asset-manifest.json). Environment content uses documented Poly Haven CC0 sources; humanoid derivatives use MakeHuman/MPFB CC0 graphical assets; the horse derivative records its retained free-license source; and original Aldoria derivatives record their production history. Ambiguous-rights assets are rejected.

This private repository is not covered by one blanket asset license. Consult each manifest record before redistributing any individual source or derivative.

## Repository map

```text
aldoria-godot/
├── assets/                 Runtime PBR models, textures, UI and licences
├── art-source/             Retained source inputs and generated art history
├── data/                   Modes, rules, items, mounts, quests and schedules
├── docs/                   Architecture, rationale, status and restoration
├── scenes/                 Godot entry scenes
├── scripts/
│   ├── actors/             Player, horse, NPC and bandit behavior
│   ├── autoload/           Persistent game services
│   ├── core/               Data resource types and shared math
│   ├── ui/                 HUD and menu presentation
│   └── world/              Region assembly and world interactables
├── tests/                  Static, runtime, acceptance and visual evidence
└── tools/                  Asset generation, audit and release automation
```

<div align="center">

### Built as a place first, a checklist second.

`Kingsmead remembers what mode you chose, what you carried, whom you helped, and where you left your horse.`

</div>
