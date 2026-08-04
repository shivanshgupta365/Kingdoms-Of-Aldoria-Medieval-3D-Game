#!/usr/bin/env python3
"""Generate Aldoria's original curved PBR forest-floor foliage.

Run with Blender, not CPython:
    blender -b --python tools/generate_original_foliage.py

The geometry and analytical texture atlas are original project work dedicated
to CC0-1.0.  Vertex colour red stores wind weight from rooted base to tip.
"""

from __future__ import annotations

import math
from pathlib import Path

import bpy


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "assets/environment/aldoria_understory"
TEXTURE_SIZE = 1024
VARIANTS = {
    "bracken_fan_a": (11, 1.00, 0.72, 0.20),
    "bracken_fan_b": (9, 1.18, 0.86, 0.36),
    "wood_fern": (13, 0.82, 0.62, 0.52),
    "nettle_clump": (15, 0.68, 0.94, 0.68),
}


def clear_scene() -> None:
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    for collection in (bpy.data.meshes, bpy.data.curves, bpy.data.materials):
        for datablock in list(collection):
            if datablock.users == 0:
                collection.remove(datablock)


def _write_texture(path: Path, kind: str) -> None:
    image = bpy.data.images.new(path.stem, width=TEXTURE_SIZE, height=TEXTURE_SIZE, alpha=True)
    pixels: list[float] = []
    for y in range(TEXTURE_SIZE):
        v = y / float(TEXTURE_SIZE - 1)
        for x in range(TEXTURE_SIZE):
            u = x / float(TEXTURE_SIZE - 1)
            centre = abs(u - 0.5)
            taper = max(0.0, math.sin(v * math.pi) ** 0.62)
            serration = 0.045 * (0.5 + 0.5 * math.sin(v * 92.0 + u * 7.0))
            alpha = 1.0 if centre < 0.46 * taper - serration else 0.0
            vein = math.exp(-centre * 48.0)
            mottling = 0.5 + 0.5 * math.sin(u * 29.0 + math.sin(v * 17.0) * 2.1) * math.sin(v * 31.0)
            if kind == "diff":
                pixels.extend((0.16 + 0.08 * mottling + 0.10 * vein, 0.29 + 0.16 * mottling + 0.08 * vein, 0.095 + 0.07 * mottling, alpha))
            elif kind == "normal":
                edge = min(1.0, centre / max(0.02, 0.46 * taper))
                pixels.extend((0.5 + (u - 0.5) * 0.16, 0.5 + (0.5 - edge) * 0.10, 0.985, alpha))
            elif kind == "rough":
                rough = 0.72 + 0.20 * mottling - 0.12 * vein
                pixels.extend((rough, rough, rough, alpha))
            else:
                pixels.extend((alpha, alpha, alpha, alpha))
    image.pixels.foreach_set(pixels)
    image.filepath_raw = str(path)
    image.file_format = "PNG"
    image.save()


def build_leaf_atlas() -> dict[str, Path]:
    OUTPUT.mkdir(parents=True, exist_ok=True)
    paths = {
        "diff": OUTPUT / "understory_diff.png",
        "normal": OUTPUT / "understory_nor_gl.png",
        "rough": OUTPUT / "understory_rough.png",
        "alpha": OUTPUT / "understory_alpha.png",
    }
    for kind, path in paths.items():
        _write_texture(path, kind)
    return paths


def foliage_material(paths: dict[str, Path]) -> bpy.types.Material:
    material = bpy.data.materials.new("Aldoria_Understory_PBR_Wind")
    material.use_nodes = True
    material.use_backface_culling = False
    material.surface_render_method = "DITHERED"
    material.use_transparency_overlap = False
    nodes = material.node_tree.nodes
    links = material.node_tree.links
    principled = nodes.get("Principled BSDF")
    principled.inputs["Roughness"].default_value = 0.82
    images = {kind: bpy.data.images.load(str(path), check_existing=True) for kind, path in paths.items()}
    colour = nodes.new("ShaderNodeTexImage")
    colour.name = "Understory albedo"
    colour.image = images["diff"]
    colour.interpolation = "Linear"
    links.new(colour.outputs["Color"], principled.inputs["Base Color"])
    alpha = nodes.new("ShaderNodeTexImage")
    alpha.name = "Understory alpha"
    alpha.image = images["alpha"]
    alpha.interpolation = "Linear"
    links.new(alpha.outputs["Color"], principled.inputs["Alpha"])
    rough = nodes.new("ShaderNodeTexImage")
    rough.name = "Understory roughness"
    rough.image = images["rough"]
    rough.image.colorspace_settings.name = "Non-Color"
    links.new(rough.outputs["Color"], principled.inputs["Roughness"])
    normal_image = nodes.new("ShaderNodeTexImage")
    normal_image.name = "Understory normal"
    normal_image.image = images["normal"]
    normal_image.image.colorspace_settings.name = "Non-Color"
    normal = nodes.new("ShaderNodeNormalMap")
    normal.inputs["Strength"].default_value = 0.72
    links.new(normal_image.outputs["Color"], normal.inputs["Color"])
    links.new(normal.outputs["Normal"], principled.inputs["Normal"])
    return material


def curved_frond(
    root: bpy.types.Object,
    material: bpy.types.Material,
    name: str,
    angle: float,
    length: float,
    height: float,
    segments: int,
    width: float,
) -> bpy.types.Object:
    direction = (math.cos(angle), math.sin(angle))
    lateral = (-direction[1], direction[0])
    vertices: list[tuple[float, float, float]] = []
    faces: list[tuple[int, int, int, int]] = []
    uvs: list[tuple[float, float]] = []
    weights: list[float] = []
    for segment in range(segments + 1):
        t = segment / float(segments)
        bend = math.sin(t * math.pi) * height - t * t * height * 0.28
        centre_x = direction[0] * length * t + lateral[0] * math.sin(t * math.pi * 1.7) * length * 0.035
        centre_y = direction[1] * length * t + lateral[1] * math.sin(t * math.pi * 1.7) * length * 0.035
        half_width = (0.035 + math.sin(t * math.pi) ** 0.62 * width) * (1.0 - 0.52 * t)
        vertices.append((centre_x - lateral[0] * half_width, centre_y - lateral[1] * half_width, 0.035 + bend))
        vertices.append((centre_x + lateral[0] * half_width, centre_y + lateral[1] * half_width, 0.035 + bend))
        uvs.extend(((0.0, t), (1.0, t)))
        weights.extend((t, t))
        if segment:
            base = segment * 2
            faces.append((base - 2, base - 1, base + 1, base))
    mesh = bpy.data.meshes.new(f"{name}_Mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    uv_layer = mesh.uv_layers.new(name="UVMap")
    for polygon in mesh.polygons:
        for loop_index in polygon.loop_indices:
            uv_layer.data[loop_index].uv = uvs[mesh.loops[loop_index].vertex_index]
    colours = mesh.color_attributes.new(name="WindWeight", type="FLOAT_COLOR", domain="POINT")
    for index, value in enumerate(weights):
        colours.data[index].color = (value, 0.5 + 0.5 * math.sin(angle), 0.0, 1.0)
    mesh.materials.append(material)
    obj = bpy.data.objects.new(name, mesh)
    obj.parent = root
    bpy.context.collection.objects.link(obj)
    return obj


def merge_clump(root: bpy.types.Object, name: str, level: int) -> None:
    meshes = [child for child in root.children if child.type == "MESH"]
    if not meshes:
        return
    bpy.ops.object.select_all(action="DESELECT")
    for obj in meshes:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    bpy.ops.object.join()
    meshes[0].name = f"LOD{level}_{name}_Merged_Curved_Clump"
    meshes[0].parent = root
    meshes[0].select_set(False)


def build_clump(name: str, spec: tuple[int, float, float, float], material: bpy.types.Material, level: int) -> None:
    fronds, length, height, phase = spec
    if level == 1:
        fronds = max(5, int(fronds * 0.62))
    elif level == 2:
        fronds = max(3, int(fronds * 0.32))
    segments = 12 if level == 0 else (7 if level == 1 else 3)
    root = bpy.data.objects.new(f"LOD{level}", None)
    bpy.context.collection.objects.link(root)
    for index in range(fronds):
        angle = math.tau * index / fronds + phase + math.sin(index * 2.13 + phase) * 0.12
        scale = 0.78 + 0.32 * (0.5 + 0.5 * math.sin(index * 1.91 + phase * 3.0))
        curved_frond(root, material, f"LOD{level}_{name}_Frond_{index:02d}", angle, length * scale, height * scale, segments, 0.15 if name != "nettle_clump" else 0.20)
    merge_clump(root, name, level)


def export_variant(name: str, spec: tuple[int, float, float, float], paths: dict[str, Path]) -> None:
    clear_scene()
    material = foliage_material(paths)
    for level in range(3):
        build_clump(name, spec, material, level)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(
        filepath=str(OUTPUT / f"{name}.glb"), export_format="GLB",
        use_selection=True, export_apply=True, export_materials="EXPORT",
        export_texcoords=True, export_normals=True, export_tangents=True,
        export_animations=False, export_cameras=False,
        export_lights=False,
    )
    print(f"Generated {name}.glb")


def main() -> None:
    paths = build_leaf_atlas()
    for name, spec in VARIANTS.items():
        export_variant(name, spec, paths)


if __name__ == "__main__":
    main()
