#!/usr/bin/env python3
"""Create a practical three-level runtime LOD from the Poly Haven source tree."""

from pathlib import Path
import bpy


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "assets/environment/tree_small_02/tree_small_02.gltf"
DESTINATION = ROOT / "assets/environment/tree_small_02/tree_small_02_runtime.glb"


def apply_decimate(obj: bpy.types.Object, ratio: float) -> None:
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    modifier = obj.modifiers.new("Runtime triangle budget", "DECIMATE")
    modifier.decimate_type = "COLLAPSE"
    modifier.ratio = ratio
    modifier.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier=modifier.name)
    obj.select_set(False)


def main() -> None:
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    bpy.ops.import_scene.gltf(filepath=str(SOURCE))
    source = next(obj for obj in bpy.context.scene.objects if obj.type == "MESH")
    source.name = "tree_small_02_LOD0"
    apply_decimate(source, 0.035)

    lod1 = source.copy()
    lod1.data = source.data.copy()
    bpy.context.scene.collection.objects.link(lod1)
    lod1.name = "tree_small_02_LOD1"
    apply_decimate(lod1, 0.30)

    lod2 = lod1.copy()
    lod2.data = lod1.data.copy()
    bpy.context.scene.collection.objects.link(lod2)
    lod2.name = "tree_small_02_LOD2"
    apply_decimate(lod2, 0.30)

    for level, obj in enumerate((source, lod1, lod2)):
        root = bpy.data.objects.new(f"LOD{level}", None)
        bpy.context.scene.collection.objects.link(root)
        obj.parent = root

    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(
        filepath=str(DESTINATION), export_format="GLB", use_selection=True,
        export_apply=True, export_materials="EXPORT", export_texcoords=True,
        export_normals=True, export_tangents=True, export_animations=False,
        export_cameras=False, export_lights=False,
    )
    for obj in (source, lod1, lod2):
        print(obj.name, "vertices=", len(obj.data.vertices), "polygons=", len(obj.data.polygons))


if __name__ == "__main__":
    main()
