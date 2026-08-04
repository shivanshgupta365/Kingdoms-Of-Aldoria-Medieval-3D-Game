# Restore and Recovery Guide

## Fastest path: download the macOS application

Open the private repository's [latest Release](https://github.com/shivanshgupta365/kingdoms-of-aldoria/releases/latest), download the Apple Silicon ZIP, expand it, and move `Kingdoms of Aldoria.app` to `/Applications`.

The development snapshot is ad-hoc signed rather than Apple-notarized. If Gatekeeper blocks the first launch, control-click the app, choose **Open**, and confirm once. Only owners and collaborators who can access the private repository can access its Releases.

## Restore the complete project

```bash
git lfs install
git clone https://github.com/shivanshgupta365/kingdoms-of-aldoria.git
cd kingdoms-of-aldoria
git lfs pull
```

Verify that LFS objects are present rather than pointer files:

```bash
git lfs ls-files
git lfs fsck
```

Install Godot 4.6.2 Standard, then open `project.godot`. Godot will rebuild `.godot/`; that directory is intentionally not versioned.

## Restore generated assets

The repository includes runtime derivatives, so regeneration is not required for normal use. If a derivative must be rebuilt, install Blender and use the scripts under `tools/` only after reviewing the asset manifest and source requirements.

Typical integrity sequence:

```bash
python3 tools/repack_foliage_alpha.py
python3 tools/refresh_asset_manifest.py
python3 -m pytest -q
python3 tools/asset_audit.py
```

Character and horse exports require Blender and their retained source inputs. Renderer processes must be serialized on the reference Mac to avoid Metal contention.

## Saves

Godot stores user data outside the repository. Adventure and Free Roam use separate versioned files:

```text
user://adventure_v1.save
user://free_roam_v1.save
```

Repository and Release restoration does not restore local save games unless they were backed up separately.

## Build a development app manually

After Godot has imported all assets:

```bash
Godot --headless --path . --export-release "macOS Apple Silicon" "builds/Kingdoms of Aldoria.app"
```

The final production pipeline has additional architecture thinning, signing, visual approval, performance, endurance, and evidence gates. Do not treat a manual export as the final approved release.

## Long-term recovery checklist

1. Confirm the private GitHub repository still exists.
2. Confirm Git LFS objects download successfully.
3. Confirm the Release contains the ZIP and SHA-256 file.
4. Keep repository access available to any collaborator expected to recover it.
5. Back up local saves independently if they matter.
