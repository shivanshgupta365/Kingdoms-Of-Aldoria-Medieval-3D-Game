# Quarantined horse candidate: BlendSwap 28627

Status: **awaiting an authenticated download from the official host; not accepted**

This directory is research evidence only. It is covered by `art-source/.gdignore`, contains no candidate binary, is not referenced by the production asset manifest, and must not be imported into Godot or copied into `assets/` until every gate below passes.

## Candidate

- Listing: [Horse Rigged All Gaits](https://blendswap.com/blend/28627)
- Rig, animation, grooming, materials, and tack setup: `fdoss001`
- Declared host license: `CC0`
- Declared authoring environment: Blender 2.9x / Eevee
- Declared download size: 584 MB
- Declared content: a rigged horse with walk, trot, canter, and gallop actions in the NLA editor; particle fur, mane, and tail; four procedural coat materials; saddle, bridle, reins, and stirrups
- Official download state: BlendSwap account sign-in is required. No mirror or license-bypassing download was attempted.

All topology, rig, animation, dependency, and file-size statements above are listing-derived and remain unverified until the official archive is downloaded and inspected in isolation.

## License chain and attribution

The listing comments and description identify the horse body as a derivative of [Tarnyloo's Horse](https://blendswap.com/blend/17172). Tarnyloo describes that source as an original, medium-poly, subdivision-ready model with a UV map and no textures. Its listing declares `CC-BY`.

The combined candidate must therefore be handled as **CC-BY at minimum**, despite the derivative listing's `CC0` label. The more permissive label cannot erase the base mesh's attribution requirement. The exact CC-BY version is not shown on the listing, so this record does not assume CC-BY 4.0.

Proposed minimum credit if the official archive and its embedded notices confirm this chain:

> Horse base mesh by Tarnyloo; rig, animations, grooming/material, and tack setup by fdoss001. Source: BlendSwap. Licensed under CC-BY. Modified for Aldoria.

Before acceptance, preserve the exact license files and author notes included in the downloaded archive. If those files conflict with the listing or add restrictions, reject the candidate.

## Known quality risk

A listing comment reports visibly incorrect top-view body/rear motion, and the uploader acknowledged the feedback. Therefore the supplied gait animation is reference material only. It cannot ship without visual inspection and likely manual correction or re-authoring.

The base listing mentions approximately 44.8k triangles in a comment, but vertex count, quad ratio, manifold state, UV integrity, weight quality, subdivision behavior, and anatomical correctness are not verified.

## Required acquisition and inspection gates

1. Download only through the official authenticated BlendSwap page into this directory. Keep the original archive byte-for-byte unchanged.
2. Record the official download URL, retrieval date, original filename, byte size, and SHA-256 of the archive and each extracted source file in `candidate.json`.
3. Save the listing, license, and attribution notices alongside the archive. Reject the asset if the embedded provenance is absent, inconsistent, or ambiguous.
4. Inspect the file in an isolated Blender session only after the current character lane is finished. Record all objects, mesh statistics, materials, textures, linked libraries, armatures, deform bones, constraints, drivers, scripts, actions, NLA strips, and root-motion behavior.
5. Scan for bundled scripts, external dependencies, missing textures, linked data, non-manifold geometry, duplicate vertices, broken normals, destructive modifiers, and unsafe drivers. Remove or rebuild unsafe or unnecessary data.
6. Review anatomy at close range from side, front, rear, and top views. Inspect shoulder, barrel, pelvis, hock, fetlock, hoof, neck, jaw, eye, and ear silhouettes under deformation.
7. Review every gait in motion. Correct or re-author body twist, pelvic action, limb timing, foot planting, hoof sliding, neck balance, and root motion. The acknowledged rear/body-motion issue is a hard rejection until corrected.
8. Prefer Aldoria-authored tack, reins, grooming cards, and materials. Do not inherit included accessories simply because they are present.
9. Retarget or rebuild against Aldoria's normalized horse skeleton contract, create two coherent body/coat variants, author real LODs, collisions, mount markers, rider contact markers, and material maps.
10. Export only after the reviewed source body carries the approved anatomy revision and checksum-bound provenance required by `tools/export_horse.py`.
11. Only after close-up visual approval, motion/contact tests, import validation, performance checks, and license review may a production manifest entry be proposed.

## Current decision

This is the strongest zero-budget candidate located because it combines a realistic-density base with a rig and four core gaits under a commercially usable attribution license chain. It is **not accepted**, is **not downloaded**, and does **not** satisfy the realism gate yet. If authenticated acquisition or license verification fails, the project must proceed with an original anatomical rebuild rather than using an ambiguous substitute.
