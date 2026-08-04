#!/usr/bin/env python3
"""Build embedded, independently simplified LODs for runtime scenery assets.

Run with Blender, for example:
    blender --background --python tools/optimize_environment_assets.py

The downloaded Poly Haven glTF files remain provenance-bound source archives.
Godot instantiates only the generated ``*_runtime.glb`` derivatives.
"""

from __future__ import annotations

from pathlib import Path

import bpy


ROOT = Path(__file__).resolve().parents[1]
ASSET_IDS = (
    "dead_tree_trunk",
    "tree_stump_01",
    "rock_moss_set_01",
    "fern_02",
)
LOD_RATIOS = (1.0, 0.34, 0.12)


def clear_scene() -> None:
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    for datablocks in (bpy.data.meshes, bpy.data.curves, bpy.data.armatures):
        for datablock in list(datablocks):
            if datablock.users == 0:
                datablocks.remove(datablock)


def imported_roots(before: set[bpy.types.Object]) -> list[bpy.types.Object]:
    imported = [obj for obj in bpy.context.scene.objects if obj not in before]
    imported_set = set(imported)
    return [obj for obj in imported if obj.parent not in imported_set]


def duplicate_hierarchy(
    source: bpy.types.Object,
    parent: bpy.types.Object,
    level: int,
    asset_id: str,
) -> bpy.types.Object:
    duplicate = source.copy()
    if source.data is not None:
        duplicate.data = source.data.copy()
    bpy.context.scene.collection.objects.link(duplicate)
    duplicate.parent = parent
    duplicate.matrix_parent_inverse = source.matrix_parent_inverse.copy()
    duplicate.name = f"{asset_id}_LOD{level}_{source.name}"
    for child in source.children:
        duplicate_hierarchy(child, duplicate, level, asset_id)
    return duplicate


def simplify_meshes(root: bpy.types.Object, ratio: float) -> tuple[int, int]:
    vertices = 0
    polygons = 0
    objects = [root, *list(root.children_recursive)]
    for obj in objects:
        if obj.type != "MESH":
            continue
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        if ratio < 0.999 and len(obj.data.polygons) > 24:
            modifier = obj.modifiers.new("Aldoria runtime LOD budget", "DECIMATE")
            modifier.decimate_type = "COLLAPSE"
            modifier.ratio = ratio
            modifier.use_collapse_triangulate = True
            bpy.ops.object.modifier_apply(modifier=modifier.name)
        for polygon in obj.data.polygons:
            polygon.use_smooth = True
        vertices += len(obj.data.vertices)
        polygons += len(obj.data.polygons)
        obj.select_set(False)
    return vertices, polygons


def optimize(asset_id: str) -> None:
    clear_scene()
    source = ROOT / "assets" / "environment" / asset_id / f"{asset_id}.gltf"
    destination = source.with_name(f"{asset_id}_runtime.glb")
    if not source.exists():
        raise FileNotFoundError(source)

    before = set(bpy.context.scene.objects)
    bpy.ops.import_scene.gltf(filepath=str(source))
    roots = imported_roots(before)
    if not roots:
        raise RuntimeError(f"No objects imported from {source}")

    lod_roots: list[bpy.types.Object] = []
    for level, ratio in enumerate(LOD_RATIOS):
        lod_root = bpy.data.objects.new(f"{asset_id}_LOD{level}", None)
        bpy.context.scene.collection.objects.link(lod_root)
        lod_roots.append(lod_root)
        for source_root in roots:
            duplicate_hierarchy(source_root, lod_root, level, asset_id)
        vertices, polygons = simplify_meshes(lod_root, ratio)
        print(f"{asset_id} LOD{level}: vertices={vertices} polygons={polygons}")

    for source_root in roots:
        bpy.data.objects.remove(source_root, do_unlink=True)

    bpy.ops.object.select_all(action="DESELECT")
    for root in lod_roots:
        root.select_set(True)
        for child in root.children_recursive:
            child.select_set(True)
    bpy.ops.export_scene.gltf(
        filepath=str(destination),
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_materials="EXPORT",
        export_texcoords=True,
        export_normals=True,
        export_tangents=True,
        export_animations=False,
        export_cameras=False,
        export_lights=False,
    )
    print(f"Wrote {destination}")


def main() -> None:
    for asset_id in ASSET_IDS:
        optimize(asset_id)


if __name__ == "__main__":
    main()
