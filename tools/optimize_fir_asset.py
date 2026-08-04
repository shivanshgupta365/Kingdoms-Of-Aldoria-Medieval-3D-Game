#!/usr/bin/env python3
"""Build a compact three-LOD runtime fir from Poly Haven's CC0 sapling."""

from pathlib import Path
import json
import shutil
import tempfile
import urllib.request
import bpy


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "assets/environment/fir_sapling_medium/fir_sapling_medium.gltf"
DESTINATION = ROOT / "assets/environment/fir_sapling_medium/fir_sapling_medium_runtime.glb"
API_URL = "https://api.polyhaven.com/files/fir_sapling_medium"


def acquire_source() -> tuple[Path, Path | None]:
    if SOURCE.exists():
        return SOURCE, None
    temporary = Path(tempfile.mkdtemp(prefix="aldoria-fir-source-"))
    with urllib.request.urlopen(API_URL) as response:
        package = json.load(response)["gltf"]["1k"]["gltf"]
    source = temporary / "fir_sapling_medium.gltf"
    urllib.request.urlretrieve(package["url"], source)
    for relative, record in package["include"].items():
        destination = temporary / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        urllib.request.urlretrieve(record["url"], destination)
    return source, temporary


def decimate(obj: bpy.types.Object, ratio: float) -> None:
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
    source_path, temporary = acquire_source()
    bpy.ops.import_scene.gltf(filepath=str(source_path))
    candidates = [
        obj for obj in bpy.context.scene.objects
        if obj.type == "MESH" and obj.name.startswith("fir_sapling_medium_b")
    ]
    source = candidates[0]
    for obj in list(bpy.data.objects):
        if obj != source:
            bpy.data.objects.remove(obj, do_unlink=True)
    source.parent = None
    source.location = (0.0, 0.0, 0.0)
    source.name = "fir_sapling_medium_LOD0"
    decimate(source, 0.12)

    lod1 = source.copy()
    lod1.data = source.data.copy()
    bpy.context.scene.collection.objects.link(lod1)
    lod1.name = "fir_sapling_medium_LOD1"
    decimate(lod1, 0.45)

    lod2 = lod1.copy()
    lod2.data = lod1.data.copy()
    bpy.context.scene.collection.objects.link(lod2)
    lod2.name = "fir_sapling_medium_LOD2"
    decimate(lod2, 0.35)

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
    if temporary:
        shutil.rmtree(temporary)


if __name__ == "__main__":
    main()
