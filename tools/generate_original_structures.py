#!/usr/bin/env python3
"""Generate original medieval structure shells with real mesh LODs.

Run with Blender, not CPython:
    blender -b --python tools/generate_original_structures.py

The generated geometry is original project work and is dedicated CC0-1.0.
"""

from __future__ import annotations

import math
from pathlib import Path

import bpy


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "assets/structures"
LANDMARK_OUTPUT = ROOT / "assets/landmarks"


def clear_scene() -> None:
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    for datablocks in (bpy.data.meshes, bpy.data.curves, bpy.data.materials):
        if datablocks is bpy.data.materials:
            continue
        for datablock in list(datablocks):
            if datablock.users == 0:
                datablocks.remove(datablock)


def material(name: str, color: tuple[float, float, float, float], roughness: float, metallic: float = 0.0) -> bpy.types.Material:
    existing = bpy.data.materials.get(name)
    if existing:
        return existing
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    mat.diffuse_color = color
    mat.surface_render_method = "DITHERED" if color[3] < 1.0 else "DITHERED"
    mat.use_transparency_overlap = False
    mat.use_backface_culling = False
    principled = mat.node_tree.nodes.get("Principled BSDF")
    principled.inputs["Base Color"].default_value = color
    principled.inputs["Roughness"].default_value = roughness
    principled.inputs["Metallic"].default_value = metallic
    principled.inputs["Alpha"].default_value = color[3]
    return mat


MATERIALS: dict[str, bpy.types.Material] = {}


def build_materials() -> None:
    MATERIALS.update(
        stone=material("Stone_PBR", (0.30, 0.28, 0.24, 1.0), 0.94),
        plaster=material("Plaster_PBR", (0.67, 0.61, 0.50, 1.0), 0.88),
        plaster_lime=material("Lime_Plaster_PBR", (0.70, 0.70, 0.61, 1.0), 0.9),
        timber=material("Timber_PBR", (0.18, 0.095, 0.045, 1.0), 0.82),
        thatch=material("Thatch_PBR", (0.36, 0.26, 0.13, 1.0), 0.96),
        metal=material("Iron_PBR", (0.055, 0.065, 0.068, 1.0), 0.34, 0.78),
        glass=material("Leadlight_Glass", (0.035, 0.12, 0.14, 0.72), 0.16, 0.12),
        cloth=material("Awning_Cloth", (0.28, 0.075, 0.045, 1.0), 0.93),
        cloth_blue=material("Dyed_Blue_Cloth", (0.055, 0.13, 0.20, 1.0), 0.91),
        wattle=material("Weathered_Wattle", (0.26, 0.19, 0.105, 1.0), 0.95),
        rug_red=material("Woven_Rug_Red", (0.26, 0.045, 0.035, 1.0), 0.98),
        rug_gold=material("Woven_Rug_Ochre", (0.48, 0.29, 0.08, 1.0), 0.98),
        dark=material("Door_Interior_Dark", (0.018, 0.014, 0.011, 1.0), 1.0),
    )


def smart_uv(obj: bpy.types.Object) -> None:
    if obj.type != "MESH":
        return
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(66.0), island_margin=0.02)
    bpy.ops.object.mode_set(mode="OBJECT")
    obj.select_set(False)


def box(parent: bpy.types.Object, name: str, location: tuple[float, float, float], dimensions: tuple[float, float, float], material_key: str, bevel: float = 0.055, segments: int = 2, rotation: tuple[float, float, float] = (0, 0, 0)) -> bpy.types.Object:
    bpy.ops.mesh.primitive_cube_add(location=location, rotation=rotation)
    obj = bpy.context.object
    obj.name = name
    obj.dimensions = dimensions
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel > 0:
        modifier = obj.modifiers.new("Authored edge bevel", "BEVEL")
        modifier.width = min(bevel, min(dimensions) * 0.18)
        modifier.segments = segments
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier=modifier.name)
    obj.data.materials.append(MATERIALS[material_key])
    obj.parent = parent
    smart_uv(obj)
    return obj


def cylinder(parent: bpy.types.Object, name: str, location: tuple[float, float, float], radius: float, depth: float, material_key: str, vertices: int = 32, rotation: tuple[float, float, float] = (0, 0, 0)) -> bpy.types.Object:
    bpy.ops.mesh.primitive_cylinder_add(vertices=vertices, radius=radius, depth=depth, location=location, rotation=rotation)
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(MATERIALS[material_key])
    obj.parent = parent
    bevel = obj.modifiers.new("Softened rim", "BEVEL")
    bevel.width = min(0.045, radius * 0.12)
    bevel.segments = 2
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=bevel.name)
    smart_uv(obj)
    return obj


def torus(parent: bpy.types.Object, name: str, location: tuple[float, float, float], major_radius: float, minor_radius: float, material_key: str, rotation: tuple[float, float, float] = (0, 0, 0)) -> bpy.types.Object:
    bpy.ops.mesh.primitive_torus_add(
        major_radius=major_radius,
        minor_radius=minor_radius,
        major_segments=48,
        minor_segments=12,
        location=location,
        rotation=rotation,
    )
    obj = bpy.context.object
    obj.name = name
    obj.data.materials.append(MATERIALS[material_key])
    obj.parent = parent
    smart_uv(obj)
    return obj


def lathe_vessel(parent: bpy.types.Object, name: str, location: tuple[float, float, float], profile: tuple[tuple[float, float], ...], material_key: str, segments: int = 36) -> bpy.types.Object:
    """Build a smooth hand-thrown/forged silhouette from radius-height rings."""
    vertices: list[tuple[float, float, float]] = []
    faces: list[tuple[int, int, int, int]] = []
    for radius, z in profile:
        for segment in range(segments):
            angle = math.tau * segment / segments
            vertices.append((math.cos(angle) * radius, math.sin(angle) * radius, z))
    for ring in range(len(profile) - 1):
        for segment in range(segments):
            nxt = (segment + 1) % segments
            a = ring * segments + segment
            b = ring * segments + nxt
            c = (ring + 1) * segments + nxt
            d = (ring + 1) * segments + segment
            faces.append((a, b, c, d))
    mesh = bpy.data.meshes.new(f"{name}_Lathed_Mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = location
    obj.parent = parent
    obj.data.materials.append(MATERIALS[material_key])
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    smart_uv(obj)
    return obj


def lod_root(level: int) -> bpy.types.Object:
    root = bpy.data.objects.new(f"LOD{level}", None)
    root.empty_display_type = "PLAIN_AXES"
    bpy.context.scene.collection.objects.link(root)
    return root


def merge_lod_by_material(root: bpy.types.Object, level: int) -> None:
    """Collapse hundreds of detail objects into one draw mesh per material."""
    groups: dict[str, list[bpy.types.Object]] = {}
    for obj in list(bpy.context.scene.objects):
        if obj.type != "MESH" or obj.parent != root or not obj.data.materials:
            continue
        groups.setdefault(obj.data.materials[0].name, []).append(obj)
    for material_name, objects in groups.items():
        bpy.ops.object.select_all(action="DESELECT")
        for obj in objects:
            obj.select_set(True)
        active = objects[0]
        bpy.context.view_layer.objects.active = active
        if len(objects) > 1:
            bpy.ops.object.join()
        active.name = f"LOD{level}_{material_name}_Merged"
        active.parent = root


def roof(parent: bpy.types.Object, prefix: str, width: float, depth: float, wall_height: float, detail: int) -> None:
    # Kingsmead uses a steep, deep-eaved northern-European roof profile.  The
    # earlier 30-degree roof and broad plaster gable read as neoclassical.
    rise = width * 0.48
    eave = 0.95
    slope_length = math.sqrt((width * 0.5 + eave) ** 2 + rise**2)
    angle = math.atan2(rise, width * 0.5 + eave)
    z = wall_height + rise * 0.5
    box(parent, f"{prefix}_Thatch_Left", (-width * 0.25, 0, z), (slope_length, depth + 1.9, 0.38 if detail == 0 else 0.48), "thatch", 0.08 if detail == 0 else 0.025, 4 if detail == 0 else 1, (0, -angle, 0))
    box(parent, f"{prefix}_Thatch_Right", (width * 0.25, 0, z), (slope_length, depth + 1.9, 0.38 if detail == 0 else 0.48), "thatch", 0.08 if detail == 0 else 0.025, 4 if detail == 0 else 1, (0, angle, 0))
    if detail < 2:
        cylinder(parent, f"{prefix}_Thatch_Ridge", (0, 0, wall_height + rise - 0.03), 0.34, depth + 2.2, "thatch", 24 if detail == 0 else 12, (math.pi * 0.5, 0, 0))


def gables(parent: bpy.types.Object, prefix: str, width: float, depth: float, wall_height: float, material_key: str) -> None:
    rise = width * 0.48
    thickness = 0.34
    for side, y in (("Front", depth * 0.5), ("Back", -depth * 0.5)):
        y0, y1 = y - thickness * 0.5, y + thickness * 0.5
        vertices = [
            (-width * 0.5, y0, wall_height), (width * 0.5, y0, wall_height), (0, y0, wall_height + rise),
            (-width * 0.5, y1, wall_height), (width * 0.5, y1, wall_height), (0, y1, wall_height + rise),
        ]
        faces = [(0, 2, 1), (3, 4, 5), (0, 1, 4, 3), (1, 2, 5, 4), (2, 0, 3, 5)]
        mesh = bpy.data.meshes.new(f"{prefix}_{side}_Gable_Mesh")
        mesh.from_pydata(vertices, [], faces)
        mesh.update()
        obj = bpy.data.objects.new(f"{prefix}_{side}_Plaster_Gable", mesh)
        bpy.context.scene.collection.objects.link(obj)
        obj.parent = parent
        obj.data.materials.append(MATERIALS[material_key])
        bevel = obj.modifiers.new("Gable edge bevel", "BEVEL")
        bevel.width = 0.045
        bevel.segments = 2
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier=bevel.name)
        smart_uv(obj)


def half_timber_frame(parent: bpy.types.Object, prefix: str, width: float, depth: float, height: float, detail: int) -> None:
    """Add load-bearing-looking oak framing to all visible elevations."""
    if detail >= 2:
        return
    beam = 0.30 if detail == 0 else 0.38
    facade_y = depth * 0.5 + 0.245
    back_y = -depth * 0.5 - 0.245
    for elevation, y in (("Front", facade_y), ("Back", back_y)):
        for x in (-width * 0.47, -width * 0.24, 0.0, width * 0.24, width * 0.47):
            box(parent, f"{prefix}_{elevation}_Oak_Stud", (x, y, height * 0.5), (beam, beam, height), "timber", 0.045, 2)
        for z in (0.95, height * 0.52, height - 0.48):
            box(parent, f"{prefix}_{elevation}_Oak_Rail", (0, y, z), (width, beam, beam), "timber", 0.045, 2)
        if detail == 0:
            # Short braces form authentic panel bays without making a single
            # giant decorative X across the entire facade.
            bay_width = width * 0.235
            brace_len = math.sqrt(bay_width * bay_width + 1.65 * 1.65)
            brace_angle = math.atan2(1.65, bay_width)
            for bay in range(4):
                x = -width * 0.36 + bay * width * 0.24
                angle = brace_angle if bay % 2 == 0 else -brace_angle
                box(parent, f"{prefix}_{elevation}_Curved_Brace_{bay}", (x, y + (0.015 if elevation == "Front" else -0.015), height * 0.77), (brace_len, beam * 0.86, beam * 0.86), "timber", 0.05, 3, (0, angle, 0))
    # Side elevations matter in the street approach.  Previous captures exposed
    # blank stucco rectangles whenever a house rotated toward the road.
    for elevation, x in (("Left", -width * 0.5 - 0.245), ("Right", width * 0.5 + 0.245)):
        for y in (-depth * 0.43, 0.0, depth * 0.43):
            box(parent, f"{prefix}_{elevation}_Oak_Stud", (x, y, height * 0.5), (beam, beam, height), "timber", 0.045, 2)
        for z in (0.95, height * 0.52, height - 0.48):
            box(parent, f"{prefix}_{elevation}_Oak_Rail", (x, 0, z), (beam, depth, beam), "timber", 0.045, 2)


def shutters(parent: bpy.types.Object, prefix: str, x: float, y: float, z: float, scale: float = 1.0) -> None:
    """Board-and-batten shutters that break the repeated dark-window pattern."""
    for side in (-1.0, 1.0):
        sx = x + side * 1.18 * scale
        box(parent, f"{prefix}_Oak_Shutter", (sx, y, z), (0.62 * scale, 0.14, 1.72 * scale), "timber", 0.04, 3, (0, 0, math.radians(side * 2.0)))
        for dz in (-0.48, 0.48):
            box(parent, f"{prefix}_Iron_Shutter_Strap", (sx, y + 0.09, z + dz * scale), (0.55 * scale, 0.06, 0.065), "metal", 0.015, 2)


def window(parent: bpy.types.Object, prefix: str, x: float, y: float, z: float, facing: str, scale: float = 1.0) -> None:
    if facing in {"front", "back"}:
        thickness = (1.38 * scale, 0.09, 1.55 * scale)
        vertical = (0.10, 0.13, 1.75 * scale)
        horizontal = (1.55 * scale, 0.13, 0.10)
        mullion = (0.09, 0.14, 1.5 * scale)
        sill = (1.72 * scale, 0.28, 0.16)
        loc = (x, y, z)
        box(parent, f"{prefix}_Glass", loc, thickness, "glass", 0.02, 2)
        for dx in (-0.74 * scale, 0.74 * scale):
            box(parent, f"{prefix}_Frame_V", (x + dx, y, z), vertical, "timber", 0.025, 2)
        for dz in (-0.83 * scale, 0.83 * scale):
            box(parent, f"{prefix}_Frame_H", (x, y, z + dz), horizontal, "timber", 0.025, 2)
        box(parent, f"{prefix}_Mullion", (x, y - 0.015, z), mullion, "metal", 0.018, 1)
        box(parent, f"{prefix}_Stone_Sill", (x, y + (0.10 if facing == "front" else -0.10), z - 0.92 * scale), sill, "stone", 0.035, 2)
    else:
        thickness = (0.09, 1.38 * scale, 1.55 * scale)
        box(parent, f"{prefix}_Glass", (x, y, z), thickness, "glass", 0.02, 2)
        for dy in (-0.74 * scale, 0.74 * scale):
            box(parent, f"{prefix}_Frame_V", (x, y + dy, z), (0.13, 0.10, 1.75 * scale), "timber", 0.025, 2)
        for dz in (-0.83 * scale, 0.83 * scale):
            box(parent, f"{prefix}_Frame_H", (x, y, z + dz), (0.13, 1.55 * scale, 0.10), "timber", 0.025, 2)


def base_shell(parent: bpy.types.Object, prefix: str, width: float, depth: float, height: float, detail: int, plaster_key: str = "plaster", stable_open: bool = False) -> None:
    foundation_h = 0.92
    wall_t = 0.42 if detail == 0 else 0.5
    box(parent, f"{prefix}_Stone_Foundation", (0, 0, foundation_h * 0.5), (width + 0.55, depth + 0.55, foundation_h), "stone", 0.12 if detail == 0 else 0.035, 4 if detail == 0 else 1)
    box(parent, f"{prefix}_Plaster_Back", (0, -depth * 0.5, height * 0.5), (width, wall_t, height), plaster_key, 0.045, 2)
    box(parent, f"{prefix}_Plaster_Left", (-width * 0.5, 0, height * 0.5), (wall_t, depth, height), plaster_key, 0.045, 2)
    box(parent, f"{prefix}_Plaster_Right", (width * 0.5, 0, height * 0.5), (wall_t, depth, height), plaster_key, 0.045, 2)
    door_width = 2.05 if not stable_open else 3.2
    if stable_open and detail == 0:
        post_count = 4
        for index in range(post_count):
            x = -width * 0.5 + 0.55 + index * (width - 1.1) / (post_count - 1)
            box(parent, f"{prefix}_Stable_Front_Post_{index}", (x, depth * 0.5, height * 0.46), (0.38, 0.48, height * 0.92), "timber", 0.055, 3)
        box(parent, f"{prefix}_Stable_Front_Header", (0, depth * 0.5, height - 0.45), (width, 0.48, 0.9), plaster_key, 0.045, 2)
    else:
        side_width = (width - door_width) * 0.5
        box(parent, f"{prefix}_Plaster_Front_Left", (-(width + door_width) * 0.25, depth * 0.5, height * 0.5), (side_width, wall_t, height), plaster_key, 0.045, 2)
        box(parent, f"{prefix}_Plaster_Front_Right", ((width + door_width) * 0.25, depth * 0.5, height * 0.5), (side_width, wall_t, height), plaster_key, 0.045, 2)
        lintel_bottom = 3.15
        box(parent, f"{prefix}_Plaster_Door_Lintel", (0, depth * 0.5, (height + lintel_bottom) * 0.5), (door_width, wall_t, height - lintel_bottom), plaster_key, 0.04, 2)
        box(parent, f"{prefix}_Door_Interior", (0, depth * 0.5 - 0.04, 1.82), (door_width - 0.18, 0.08, 2.72), "dark", 0.018, 2)
        if detail < 2:
            for x in (-door_width * 0.55, door_width * 0.55):
                box(parent, f"{prefix}_Door_Oak_Jamb", (x, depth * 0.5 + 0.25, 1.72), (0.28, 0.34, 3.35), "timber", 0.055, 3)
            box(parent, f"{prefix}_Door_Oak_Lintel", (0, depth * 0.5 + 0.25, 3.3), (door_width + 0.62, 0.34, 0.3), "timber", 0.055, 3)
    gables(parent, prefix, width, depth, height, plaster_key)
    roof(parent, prefix, width, depth, height, detail)
    half_timber_frame(parent, prefix, width, depth, height, detail)
    if detail < 2:
        # Gable king posts and collars make the steep ends read as a framed
        # medieval roof, not a triangular stucco pediment.
        rise = width * 0.48
        for elevation, y in (("Front", depth * 0.5 + 0.255), ("Back", -depth * 0.5 - 0.255)):
            box(parent, f"{prefix}_{elevation}_Gable_King_Post", (0, y, height + rise * 0.5), (0.3, 0.3, rise), "timber", 0.045, 2)
            box(parent, f"{prefix}_{elevation}_Gable_Collar", (0, y, height + rise * 0.38), (width * 0.62, 0.3, 0.3), "timber", 0.045, 2)
    if detail == 0 and not stable_open:
        for x in (-width * 0.31, width * 0.31):
            window(parent, f"{prefix}_Front_Window_{x:+.1f}", x, depth * 0.5 + 0.25, 2.45, "front")
            shutters(parent, f"{prefix}_Front_Window_{x:+.1f}", x, depth * 0.5 + 0.36, 2.45)
            window(parent, f"{prefix}_Back_Window_{x:+.1f}", x, -depth * 0.5 - 0.25, 2.45, "back")
        window(parent, f"{prefix}_Side_Window", -width * 0.5 - 0.25, 0, 2.45, "side")
        # Uneven stone buttresses and a low wood rack provide close-camera
        # contact detail along otherwise sterile foundation runs.
        for index, x in enumerate((-width * 0.42, width * 0.39)):
            box(parent, f"{prefix}_Weathered_Stone_Buttress_{index}", (x, -depth * 0.5 - 0.42, 0.7), (0.82, 0.78, 1.4 + index * 0.18), "stone", 0.16, 4, (0, 0, math.radians(-2.0 + index * 3.0)))
        # Individually coursed front-foundation stones break the perfectly
        # extruded concrete-block silhouette at eye level.  They merge into the
        # stone draw surface on export, so the detail costs no extra draw calls.
        course_width = (width - 0.7) / 11.0
        for course in range(2):
            for stone_index in range(11):
                x = -width * 0.5 + 0.35 + course_width * (stone_index + 0.5)
                x += math.sin(stone_index * 2.31 + course) * 0.055
                z = 0.24 + course * 0.43 + math.sin(stone_index * 1.17) * 0.025
                box(
                    parent,
                    f"{prefix}_Hand_Laid_Foundation_Stone_{course}_{stone_index}",
                    (x, depth * 0.5 + 0.32, z),
                    (course_width * 0.92, 0.30, 0.39),
                    "stone",
                    0.09,
                    3,
                    (0, 0, math.radians(math.sin(stone_index * 1.7) * 1.4)),
                )


def chimney(parent: bpy.types.Object, prefix: str, width: float, depth: float, height: float, detail: int, broad: bool = False) -> None:
    size = 1.55 if broad else 1.05
    x = width * 0.28
    box(parent, f"{prefix}_Stone_Chimney", (x, -depth * 0.22, height + 2.15), (size, size, 5.4 if broad else 4.7), "stone", 0.075 if detail == 0 else 0.035, 3 if detail == 0 else 1)
    if detail < 2:
        box(parent, f"{prefix}_Chimney_Cap", (x, -depth * 0.22, height + (5.0 if broad else 4.55)), (size + 0.34, size + 0.34, 0.24), "stone", 0.045, 2)


def detail_inn(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    chimney(parent, f"LOD{detail}_Inn", width, depth, height, detail, True)
    if detail > 0:
        return
    for x in (-3.2, 3.2):
        box(parent, "LOD0_Inn_Carved_Porch_Post", (x, depth * 0.5 + 2.05, 2.0), (0.34, 0.34, 4.0), "timber", 0.065, 3)
        cylinder(parent, "LOD0_Inn_Post_Foot", (x, depth * 0.5 + 2.05, 0.28), 0.3, 0.55, "stone", 24)
    box(parent, "LOD0_Inn_Porch_Canopy", (0, depth * 0.5 + 1.25, 4.15), (7.3, 3.8, 0.32), "thatch", 0.07, 3, (math.radians(8), 0, 0))
    box(parent, "LOD0_Inn_Sign_Bracket", (4.55, depth * 0.5 + 0.65, 4.45), (2.7, 0.14, 0.14), "metal", 0.03, 2)
    box(parent, "LOD0_Inn_Hanging_Sign", (5.55, depth * 0.5 + 0.65, 3.6), (1.8, 0.18, 1.3), "timber", 0.1, 4)
    box(parent, "LOD0_Inn_Stone_Doorstep", (0, depth * 0.5 + 0.75, 0.28), (3.0, 1.8, 0.55), "stone", 0.08, 3)


def detail_forge(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    chimney(parent, f"LOD{detail}_Forge", width, depth, height, detail, True)
    if detail > 0:
        return
    lean_x = width * 0.5 + 2.8
    box(parent, "LOD0_Forge_LeanTo_Roof", (lean_x, 0, 3.8), (5.8, depth * 0.82, 0.3), "thatch", 0.065, 3, (0, math.radians(-9), 0))
    for y in (-depth * 0.34, depth * 0.34):
        box(parent, "LOD0_Forge_Yard_Post", (width * 0.5 + 5.1, y, 1.9), (0.3, 0.3, 3.8), "timber", 0.055, 3)
    box(parent, "LOD0_Forge_Stone_Hearth", (width * 0.5 + 1.8, -1.5, 0.95), (2.5, 2.4, 1.9), "stone", 0.09, 4)
    box(parent, "LOD0_Forge_Anvil_Base", (width * 0.5 + 3.5, 1.25, 0.8), (0.72, 0.72, 1.6), "metal", 0.08, 3)
    box(parent, "LOD0_Forge_Anvil_Face", (width * 0.5 + 3.5, 1.25, 1.7), (2.0, 0.82, 0.28), "metal", 0.08, 3)
    for index in range(5):
        cylinder(parent, f"LOD0_Forge_Tool_{index}", (width * 0.5 + 0.5, -2.8 + index * 0.38, 2.0 + (index % 2) * 0.25), 0.045, 2.2, "metal", 12, (0, math.pi * 0.5, 0))


def detail_cottage(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    chimney(parent, f"LOD{detail}_Cottage", width, depth, height, detail, False)
    if detail > 0:
        return
    # A small timber dormer gives this silhouette a different roof rhythm.
    box(parent, "LOD0_Cottage_Dormer_Face", (-width * 0.2, depth * 0.12, height + 1.65), (2.2, 0.35, 1.8), "plaster_lime", 0.055, 3)
    box(parent, "LOD0_Cottage_Dormer_Roof", (-width * 0.2, depth * 0.1, height + 2.6), (2.8, 2.5, 0.28), "thatch", 0.06, 3)
    window(parent, "LOD0_Cottage_Dormer_Window", -width * 0.2, depth * 0.34, height + 1.75, "front", 0.66)
    box(parent, "LOD0_Cottage_Woodpile_Rack", (width * 0.5 + 0.8, -depth * 0.2, 0.8), (1.4, 3.0, 1.6), "timber", 0.05, 3)
    for index in range(9):
        cylinder(parent, f"LOD0_Cottage_Log_{index}", (width * 0.5 + 1.0, -depth * 0.45 + (index % 3) * 0.5, 0.35 + (index // 3) * 0.43), 0.18, 1.25, "timber", 16, (0, math.pi * 0.5, 0))


def detail_stable(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    chimney(parent, f"LOD{detail}_Stable", width, depth, height, detail, False)
    if detail > 0:
        return
    for x in (-width * 0.36, -width * 0.12, width * 0.12, width * 0.36):
        box(parent, "LOD0_Stable_Hitching_Post", (x, depth * 0.5 + 2.0, 1.15), (0.28, 0.28, 2.3), "timber", 0.055, 3)
    box(parent, "LOD0_Stable_Hitching_Rail", (0, depth * 0.5 + 2.0, 1.62), (width * 0.85, 0.24, 0.24), "timber", 0.045, 3)
    for bay in (-width * 0.3, 0.0, width * 0.3):
        box(parent, "LOD0_Stable_Bay_Shadow", (bay, depth * 0.5 - 0.04, 1.75), (width * 0.25, 0.10, 3.0), "dark", 0.025, 2)
    box(parent, "LOD0_Stable_Hayloft_Door", (0, depth * 0.5 + 0.26, height - 1.25), (2.3, 0.16, 2.1), "timber", 0.055, 3)


def detail_farmhouse(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    chimney(parent, f"LOD{detail}_Farmhouse", width, depth, height, detail, True)
    if detail > 0:
        return
    # Broad covered stoop, rear dairy lean-to, and grain storage distinguish the
    # farmhouse from the smaller domestic cottage silhouette.
    for x in (-3.0, 3.0):
        box(parent, "LOD0_Farmhouse_Porch_Post", (x, depth * 0.5 + 1.75, 1.75), (0.32, 0.32, 3.5), "timber", 0.06, 3)
    box(parent, "LOD0_Farmhouse_Porch_Roof", (0, depth * 0.5 + 1.0, 3.65), (6.9, 3.1, 0.3), "thatch", 0.065, 3, (math.radians(7), 0, 0))
    box(parent, "LOD0_Farmhouse_Dairy_LeanTo", (-width * 0.5 - 2.0, -0.8, 2.6), (4.2, depth * 0.65, 0.3), "thatch", 0.06, 3, (0, math.radians(10), 0))
    for y in (-depth * 0.28, depth * 0.22):
        box(parent, "LOD0_Farmhouse_LeanTo_Post", (-width * 0.5 - 3.4, y, 1.25), (0.28, 0.28, 2.5), "timber", 0.05, 3)
    for index in range(4):
        cylinder(parent, f"LOD0_Farmhouse_Grain_Barrel_{index}", (width * 0.5 + 0.75, -2.0 + index * 1.25, 0.66), 0.48, 1.32, "timber", 28)


def detail_weaver(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    chimney(parent, f"LOD{detail}_Weaver", width, depth, height, detail, False)
    if detail > 0:
        return
    # A dyeing awning and tall north-light dormer give the weaver a trade-led
    # identity instead of another scaled cottage.
    box(parent, "LOD0_Weaver_Northlight_Face", (width * 0.18, depth * 0.08, height + 1.7), (3.0, 0.42, 2.15), "plaster_lime", 0.07, 3)
    box(parent, "LOD0_Weaver_Northlight_Roof", (width * 0.18, depth * 0.0, height + 2.86), (3.75, 3.1, 0.30), "thatch", 0.08, 3, (math.radians(7.0), 0, 0))
    window(parent, "LOD0_Weaver_Northlight_Window", width * 0.18, depth * 0.33, height + 1.75, "front", 0.78)
    box(parent, "LOD0_Weaver_Dye_Awning", (-width * 0.5 - 1.65, 0.2, 3.2), (3.5, depth * 0.72, 0.18), "cloth_blue", 0.08, 4, (0, math.radians(11), 0))
    for y in (-depth * 0.26, depth * 0.27):
        box(parent, "LOD0_Weaver_Awning_Post", (-width * 0.5 - 3.0, y, 1.55), (0.24, 0.24, 3.1), "timber", 0.05, 3)
    for y in (-1.55, 0.0, 1.55):
        cylinder(parent, "LOD0_Weaver_Dye_Vat", (-width * 0.5 - 1.1, y, 0.54), 0.57, 1.08, "timber", 32)
        torus(parent, "LOD0_Weaver_Dye_Vat_Iron_Hoop", (-width * 0.5 - 1.1, y, 0.66), 0.49, 0.035, "metal")


def detail_millhouse(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    chimney(parent, f"LOD{detail}_Millhouse", width, depth, height, detail, True)
    if detail > 0:
        return
    wheel_x = width * 0.5 + 0.7
    torus(parent, "LOD0_Millhouse_Oak_Waterwheel_Rim", (wheel_x, -0.75, 2.6), 2.55, 0.22, "timber", (0, math.pi * 0.5, 0))
    cylinder(parent, "LOD0_Millhouse_Iron_Axle", (wheel_x, -0.75, 2.6), 0.22, 1.45, "metal", 24, (0, math.pi * 0.5, 0))
    for spoke_index in range(12):
        angle = math.tau * spoke_index / 12.0
        box(
            parent,
            "LOD0_Millhouse_Waterwheel_Spoke",
            (wheel_x, -0.75 + math.sin(angle) * 1.22, 2.6 + math.cos(angle) * 1.22),
            (0.18, 2.55, 0.16),
            "timber",
            0.035,
            2,
            (angle, 0, 0),
        )
    box(parent, "LOD0_Millhouse_Grain_Hoist_Beam", (-1.4, depth * 0.5 + 1.05, height + 2.3), (0.28, 2.8, 0.28), "timber", 0.055, 3, (math.radians(7), 0, 0))
    cylinder(parent, "LOD0_Millhouse_Grain_Hoist_Pulley", (-1.4, depth * 0.5 + 2.0, height + 1.4), 0.34, 0.16, "timber", 32, (math.pi * 0.5, 0, 0))


def detail_guard(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    chimney(parent, f"LOD{detail}_Guard", width, depth, height, detail, False)
    if detail > 0:
        return
    # A projecting watch gallery and defensive stone base establish the civic
    # building without borrowing a castle kit or paid reference design.
    box(parent, "LOD0_Guard_Watch_Gallery_Floor", (0, depth * 0.5 + 0.75, height - 0.2), (width * 0.88, 1.7, 0.35), "timber", 0.07, 3)
    for x in (-width * 0.38, -width * 0.12, width * 0.12, width * 0.38):
        box(parent, "LOD0_Guard_Watch_Gallery_Post", (x, depth * 0.5 + 1.35, height + 0.9), (0.25, 0.25, 2.3), "timber", 0.05, 3)
    for z in (height + 0.25, height + 1.55):
        box(parent, "LOD0_Guard_Watch_Gallery_Rail", (0, depth * 0.5 + 1.35, z), (width * 0.88, 0.22, 0.22), "timber", 0.045, 3)
    box(parent, "LOD0_Guard_Gallery_Awning", (0, depth * 0.5 + 0.8, height + 2.15), (width * 0.94, 2.8, 0.28), "thatch", 0.07, 3, (math.radians(6), 0, 0))
    for x in (-width * 0.36, width * 0.36):
        box(parent, "LOD0_Guard_Stone_Buttress", (x, depth * 0.5 + 0.48, 1.5), (1.0, 0.95, 3.0), "stone", 0.18, 4)


def detail_granary(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    if detail > 0:
        return
    # Raised grain stores were kept dry and ventilated.  Stone staddles, a
    # central double door, and loft vents produce a recognisably different mass.
    for x in (-width * 0.36, 0.0, width * 0.36):
        for y in (-depth * 0.32, depth * 0.32):
            cylinder(parent, "LOD0_Granary_Stone_Staddle", (x, y, 0.64), 0.47, 1.28, "stone", 28)
            cylinder(parent, "LOD0_Granary_Staddle_Cap", (x, y, 1.25), 0.68, 0.18, "stone", 28)
    for x in (-1.22, 1.22):
        box(parent, "LOD0_Granary_Double_Oak_Door", (x, depth * 0.5 + 0.28, 2.45), (2.25, 0.18, 3.8), "timber", 0.08, 3)
        box(parent, "LOD0_Granary_Door_Brace", (x, depth * 0.5 + 0.39, 2.45), (2.28, 0.10, 0.20), "metal", 0.025, 2)
    for x in (-width * 0.28, 0.0, width * 0.28):
        box(parent, "LOD0_Granary_Loft_Vent_Shadow", (x, depth * 0.5 + 0.27, height + 1.0), (1.2, 0.08, 0.7), "dark", 0.02, 2)
        for slat in (-0.36, 0.0, 0.36):
            box(parent, "LOD0_Granary_Loft_Vent_Slat", (x + slat, depth * 0.5 + 0.36, height + 1.0), (0.09, 0.09, 0.74), "timber", 0.02, 2)


def detail_lodge(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    chimney(parent, f"LOD{detail}_Lodge", width, depth, height, detail, True)
    if detail > 0:
        return
    for x in (-width * 0.27, width * 0.27):
        box(parent, "LOD0_Lodge_Roof_Dormer_Face", (x, depth * 0.11, height + 1.55), (2.25, 0.36, 1.75), "plaster", 0.06, 3)
        box(parent, "LOD0_Lodge_Roof_Dormer_Hood", (x, depth * 0.03, height + 2.5), (2.8, 2.45, 0.26), "thatch", 0.06, 3, (math.radians(5), 0, 0))
        window(parent, "LOD0_Lodge_Dormer_Window", x, depth * 0.34, height + 1.6, "front", 0.62)
    box(parent, "LOD0_Lodge_Hunters_Porch", (0, depth * 0.5 + 1.05, 3.4), (5.7, 3.0, 0.28), "thatch", 0.07, 3, (math.radians(8), 0, 0))
    for x in (-2.35, 2.35):
        box(parent, "LOD0_Lodge_Hunters_Porch_Post", (x, depth * 0.5 + 1.65, 1.65), (0.28, 0.28, 3.3), "timber", 0.06, 3)


def detail_mauds_cottage(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    """Steward's cottage: archive bay, asymmetric dormer and civic threshold."""
    detail_cottage(parent, width, depth, height, detail)
    if detail == 0:
        bay_x = -width * 0.5 - 1.15
        box(parent, "LOD0_Maud_Archive_Bay", (bay_x, -0.6, 1.85), (2.55, depth * 0.50, 3.7), "plaster_lime", 0.09, 3)
        box(parent, "LOD0_Maud_Archive_Roof", (bay_x - 0.15, -0.6, 3.92), (3.15, depth * 0.58, 0.30), "thatch", 0.07, 3, (0, math.radians(8), 0))
        box(parent, "LOD0_Maud_Archive_Dormer", (-1.85, 0.42, height + 1.18), (2.2, 0.5, 1.55), "plaster_lime", 0.06, 3)
        window(parent, "LOD0_Maud_Archive_Dormer_Window", -1.85, 0.72, height + 1.2, "front", 0.58)
        for index in range(3):
            box(parent, "LOD0_Maud_Stone_Record_Step", (-2.4 + index * 0.82, depth * 0.5 + 0.62, 0.10 + index * 0.035), (0.76, 1.15, 0.20), "stone", 0.05, 3)


def detail_riverside_cottage(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    """Ferryman's cottage: stone flood plinth, net shed and river-facing porch."""
    detail_cottage(parent, width, depth, height, detail)
    if detail == 0:
        box(parent, "LOD0_Riverside_Flood_Plinth", (0, 0, 0.58), (width + 0.8, depth + 0.7, 1.16), "stone", 0.16, 4)
        shed_x = width * 0.5 + 1.35
        box(parent, "LOD0_Riverside_Net_Shed", (shed_x, -0.45, 1.45), (2.9, depth * 0.52, 2.9), "wattle", 0.08, 3)
        box(parent, "LOD0_Riverside_Net_Shed_Roof", (shed_x + 0.12, -0.45, 3.1), (3.45, depth * 0.60, 0.26), "thatch", 0.07, 3, (0, math.radians(-7), 0))
        for x in (-2.2, 0.0, 2.2):
            box(parent, "LOD0_Riverside_Porch_Post", (x, depth * 0.5 + 1.15, 1.35), (0.23, 0.23, 2.7), "timber", 0.045, 3)
        box(parent, "LOD0_Riverside_Deep_Porch", (0, depth * 0.5 + 0.85, 2.88), (5.5, 2.45, 0.26), "thatch", 0.06, 3, (math.radians(5), 0, 0))


def detail_chandlers_house(parent: bpy.types.Object, width: float, depth: float, height: float, detail: int) -> None:
    """Chandler's house: ventilated wax workshop and smoke-darkened hood."""
    detail_cottage(parent, width, depth, height, detail)
    if detail == 0:
        workshop_x = width * 0.5 + 1.25
        box(parent, "LOD0_Chandler_Wax_Workshop", (workshop_x, 0.35, 1.68), (2.65, depth * 0.62, 3.36), "wattle", 0.08, 3)
        box(parent, "LOD0_Chandler_Workshop_Hood", (workshop_x + 0.10, 0.35, 3.58), (3.15, depth * 0.72, 0.30), "thatch", 0.07, 3, (0, math.radians(-8), 0))
        for y in (-2.1, -0.7, 0.7, 2.1):
            box(parent, "LOD0_Chandler_Vent_Slat", (workshop_x + 1.36, y, 2.15), (0.10, 0.82, 0.16), "timber", 0.022, 2)
        chimney(parent, "LOD0_Chandler_Smoke_Hood", width, depth, height, 0, True)
        box(parent, "LOD0_Chandler_Cooling_Canopy", (-1.25, depth * 0.5 + 1.1, 2.7), (4.2, 2.6, 0.24), "cloth", 0.055, 3, (math.radians(6), 0, 0))


def export_current_scene(path: Path) -> None:
    """Export the selected original scene with consistent glTF settings."""
    bpy.ops.object.select_all(action="SELECT")
    path.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(path), export_format="GLB", use_selection=True,
        export_apply=True, export_materials="EXPORT", export_texcoords=True,
        export_normals=True, export_tangents=True, export_animations=False,
        export_cameras=False, export_lights=False,
    )
    print(f"Generated {path.name}")


def interior_wall_x(
    parent: bpy.types.Object,
    name: str,
    y: float,
    width: float,
    height: float,
    openings: tuple[tuple[float, float, float, float], ...],
    level: int,
) -> None:
    """Build an inward-readable X/Z wall while preserving real apertures."""
    thickness = 0.10 if level == 0 else 0.14
    x_edges = sorted({-width * 0.5, width * 0.5, *(edge for opening in openings for edge in opening[:2])})
    z_edges = sorted({0.16, height, *(edge for opening in openings for edge in opening[2:])})
    for x_index in range(len(x_edges) - 1):
        for z_index in range(len(z_edges) - 1):
            x0, x1 = x_edges[x_index], x_edges[x_index + 1]
            z0, z1 = z_edges[z_index], z_edges[z_index + 1]
            midpoint = ((x0 + x1) * 0.5, (z0 + z1) * 0.5)
            if any(xa < midpoint[0] < xb and za < midpoint[1] < zb for xa, xb, za, zb in openings):
                continue
            box(
                parent,
                f"LOD{level}_{name}_Inside_Face_{x_index}_{z_index}",
                ((x0 + x1) * 0.5, y, (z0 + z1) * 0.5),
                (x1 - x0, thickness, z1 - z0),
                "plaster_lime",
                0.018 if level == 0 else 0.0,
                1,
            )


def interior_wall_y(
    parent: bpy.types.Object,
    name: str,
    x: float,
    depth: float,
    height: float,
    openings: tuple[tuple[float, float, float, float], ...],
    level: int,
) -> None:
    """Build an inward-readable Y/Z wall while preserving real apertures."""
    thickness = 0.10 if level == 0 else 0.14
    y_edges = sorted({-depth * 0.5, depth * 0.5, *(edge for opening in openings for edge in opening[:2])})
    z_edges = sorted({0.16, height, *(edge for opening in openings for edge in opening[2:])})
    for y_index in range(len(y_edges) - 1):
        for z_index in range(len(z_edges) - 1):
            y0, y1 = y_edges[y_index], y_edges[y_index + 1]
            z0, z1 = z_edges[z_index], z_edges[z_index + 1]
            midpoint = ((y0 + y1) * 0.5, (z0 + z1) * 0.5)
            if any(ya < midpoint[0] < yb and za < midpoint[1] < zb for ya, yb, za, zb in openings):
                continue
            box(
                parent,
                f"LOD{level}_{name}_Inside_Face_{y_index}_{z_index}",
                (x, (y0 + y1) * 0.5, (z0 + z1) * 0.5),
                (thickness, y1 - y0, z1 - z0),
                "plaster_lime",
                0.018 if level == 0 else 0.0,
                1,
            )


def interior_shell(parent: bpy.types.Object, width: float, depth: float, level: int, kind: str) -> None:
    """A complete sheltered room envelope with real door/window apertures."""
    floor_key = "stone" if kind in {"forge", "stable"} else "timber"
    box(parent, f"LOD{level}_Interior_{kind}_Floor", (0, 0, 0.08), (width - 0.75, depth - 0.75, 0.16), floor_key, 0.025 if level == 0 else 0.0, 2)
    wall_height = 5.05
    door_width = 3.2 if kind == "stable" else 2.05
    window_width, window_bottom, window_top = 1.50, 1.55, 3.35
    front_openings = [( -door_width * 0.5, door_width * 0.5, 0.16, 3.15)]
    if kind != "stable":
        for window_x in (-width * 0.31, width * 0.31):
            front_openings.append((window_x - window_width * 0.5, window_x + window_width * 0.5, window_bottom, window_top))
    back_openings = tuple(
        (window_x - window_width * 0.5, window_x + window_width * 0.5, window_bottom, window_top)
        for window_x in (-width * 0.31, width * 0.31)
    )
    side_opening = ((-0.75, 0.75, window_bottom, window_top),)
    interior_wall_x(parent, f"Interior_{kind}_Front", depth * 0.5 - 0.24, width, wall_height, tuple(front_openings), level)
    interior_wall_x(parent, f"Interior_{kind}_Back", -depth * 0.5 + 0.24, width, wall_height, back_openings, level)
    interior_wall_y(parent, f"Interior_{kind}_Left", -width * 0.5 + 0.24, depth, wall_height, side_opening, level)
    interior_wall_y(parent, f"Interior_{kind}_Right", width * 0.5 - 0.24, depth, wall_height, side_opening, level)
    box(
        parent,
        f"LOD{level}_Interior_{kind}_Ceiling_Inside_Face",
        (0, 0, wall_height),
        (width - 0.48, depth - 0.48, 0.12),
        "plaster_lime",
        0.018 if level == 0 else 0.0,
        1,
    )
    if level <= 1:
        for x in (-width * 0.42, width * 0.42):
            box(parent, f"LOD{level}_Interior_{kind}_Wall_Post", (x, 0, 2.55), (0.25, 0.25, 5.1), "timber", 0.045, 2)
        for y in (-depth * 0.35, 0.0, depth * 0.35):
            box(parent, f"LOD{level}_Interior_{kind}_Tie_Beam", (0, y, 4.72), (width - 0.55, 0.24, 0.30), "timber", 0.045, 2)


def interior_table(parent: bpy.types.Object, level: int, name: str, location: tuple[float, float, float], size: tuple[float, float]) -> None:
    x, y, z = location
    box(parent, f"LOD{level}_{name}_Top", (x, y, z), (size[0], size[1], 0.16), "timber", 0.055 if level == 0 else 0.02, 3 if level == 0 else 1)
    if level == 0:
        for dx in (-size[0] * 0.36, size[0] * 0.36):
            for dy in (-size[1] * 0.32, size[1] * 0.32):
                box(parent, f"LOD0_{name}_Leg", (x + dx, y + dy, z * 0.48), (0.17, 0.17, z * 0.92), "timber", 0.035, 2)


def interior_hearth(parent: bpy.types.Object, level: int, location: tuple[float, float, float], forge: bool = False) -> None:
    x, y, z = location
    box(parent, f"LOD{level}_{'Forge' if forge else 'Hearth'}_Slab", (x, y, z), (2.7 if forge else 2.35, 1.35, 0.38), "stone", 0.10 if level == 0 else 0.04, 3)
    if level == 0:
        for dx in (-0.82, 0.82):
            box(parent, "LOD0_Hearth_Jamb", (x + dx, y + 0.42, 1.35), (0.48, 0.56, 2.35), "stone", 0.09, 3)
        box(parent, "LOD0_Hearth_Lintel", (x, y + 0.42, 2.46), (2.15, 0.58, 0.48), "stone", 0.09, 3)


def detail_inn_interior(parent: bpy.types.Object, width: float, depth: float, level: int) -> None:
    for x, y in ((-4.6, -1.6), (0.0, -1.8), (4.6, -1.45)):
        interior_table(parent, level, "Inn_Trestle", (x, y, 0.78), (2.8, 1.05))
    box(parent, f"LOD{level}_Inn_Service_Counter", (4.75, 2.65, 1.02), (5.2, 0.82, 1.95), "timber", 0.07 if level == 0 else 0.02, 3)
    interior_hearth(parent, level, (-5.3, -depth * 0.38, 0.24))
    if level == 0:
        for index in range(7):
            cylinder(parent, "LOD0_Inn_Ale_Cask", (-5.5 + (index % 4) * 1.12, 3.25 + (index // 4) * 1.0, 0.58), 0.43, 1.16, "timber", 24)


def detail_forge_interior(parent: bpy.types.Object, width: float, depth: float, level: int) -> None:
    interior_hearth(parent, level, (3.7, -depth * 0.36, 0.25), True)
    box(parent, f"LOD{level}_Forge_Anvil_Block", (-2.7, -0.8, 0.66), (1.7, 0.75, 1.22), "metal", 0.10 if level == 0 else 0.03, 3)
    box(parent, f"LOD{level}_Forge_Quench_Trough", (2.4, 2.35, 0.52), (2.5, 1.15, 0.82), "timber", 0.08 if level == 0 else 0.02, 3)
    if level == 0:
        for index in range(9):
            cylinder(parent, "LOD0_Forge_Hanging_Tool", (-4.5 + index * 0.55, -depth * 0.39, 2.45), 0.035, 1.35, "metal", 12, (math.pi * 0.5, 0, 0))


def detail_farmhouse_interior(parent: bpy.types.Object, width: float, depth: float, level: int) -> None:
    interior_table(parent, level, "Farmhouse_Table", (1.2, 0.2, 0.78), (3.4, 1.25))
    interior_hearth(parent, level, (4.7, -depth * 0.36, 0.24))
    box(parent, f"LOD{level}_Farmhouse_Pantry", (-4.7, -1.25, 1.3), (2.6, 3.8, 2.6), "timber", 0.07 if level == 0 else 0.02, 3)
    box(parent, f"LOD{level}_Farmhouse_Bed", (-3.1, 3.15, 0.55), (2.15, 3.1, 0.72), "cloth", 0.12 if level == 0 else 0.03, 3)
    if level == 0:
        for index in range(5):
            cylinder(parent, "LOD0_Farmhouse_Produce_Basket", (-5.05 + index * 0.72, 1.55, 0.43), 0.33, 0.62, "wattle", 24)


def detail_stable_interior(parent: bpy.types.Object, width: float, depth: float, level: int) -> None:
    for side in (-1.0, 1.0):
        x = side * width * 0.31
        for bay in range(3):
            y = -depth * 0.30 + bay * depth * 0.30
            box(parent, f"LOD{level}_Stable_Stall_Post", (x, y, 1.55), (0.30, 0.30, 3.1), "timber", 0.05 if level == 0 else 0.02, 2)
            box(parent, f"LOD{level}_Stable_Stall_Rail", (x - side * 2.2, y, 1.25), (4.4, 0.20, 0.22), "timber", 0.04 if level == 0 else 0.01, 2)
    box(parent, f"LOD{level}_Stable_Water_Trough", (5.4, 3.5, 0.55), (4.2, 1.25, 0.88), "stone", 0.14 if level == 0 else 0.04, 3)
    box(parent, f"LOD{level}_Stable_Tack_Wall", (-6.5, 3.65, 1.65), (3.1, 0.48, 2.8), "timber", 0.07 if level == 0 else 0.02, 3)


def detail_maud_interior(parent: bpy.types.Object, width: float, depth: float, level: int) -> None:
    interior_table(parent, level, "Maud_Writing_Desk", (-2.7, 2.3, 0.78), (2.9, 1.15))
    interior_hearth(parent, level, (3.45, -depth * 0.34, 0.24))
    box(parent, f"LOD{level}_Maud_Archive_Screen", (-3.25, -0.65, 1.65), (0.28, 3.65, 3.3), "plaster_lime", 0.06 if level == 0 else 0.02, 3)
    box(parent, f"LOD{level}_Maud_Document_Chest", (2.65, 2.75, 0.62), (2.2, 1.15, 1.15), "timber", 0.09 if level == 0 else 0.02, 3)
    box(parent, f"LOD{level}_Maud_Bed", (-0.1, -2.8, 0.55), (2.0, 3.0, 0.72), "cloth_blue", 0.12 if level == 0 else 0.03, 3)


INTERIOR_BUILDERS = {
    "inn": detail_inn_interior,
    "forge": detail_forge_interior,
    "farmhouse": detail_farmhouse_interior,
    "stable": detail_stable_interior,
    "maud": detail_maud_interior,
}


def build_interior_asset(name: str, width: float, depth: float, kind: str) -> None:
    clear_scene()
    build_materials()
    for level in range(3):
        root = lod_root(level)
        interior_shell(root, width, depth, level, kind)
        INTERIOR_BUILDERS[kind](root, width, depth, level)
        merge_lod_by_material(root, level)
    export_current_scene(OUTPUT / f"{name}.glb")


def build_village_dressing() -> None:
    """One world-space authored dressing scene; gameplay collision stays runtime-owned."""
    clear_scene()
    build_materials()
    for level in range(3):
        root = lod_root(level)
        density = 1 if level == 2 else (2 if level == 1 else 4)
        clusters = ((-24.0, -11.0, "Inn"), (24.0, -9.0, "Forge"), (41.0, 36.0, "Stable"), (28.0, 4.0, "Market"))
        for cx, cy, label in clusters:
            for index in range(density):
                box(root, f"LOD{level}_{label}_Weathered_Crate", (cx + index * 0.72, cy + math.sin(index) * 0.45, 0.42), (0.68, 0.72, 0.78), "timber", 0.06 if level == 0 else 0.01, 2)
            if level <= 1:
                cylinder(root, f"LOD{level}_{label}_Trade_Cask", (cx - 1.1, cy + 0.45, 0.57), 0.43, 1.14, "timber", 20 if level == 0 else 12)
        merge_lod_by_material(root, level)
    export_current_scene(OUTPUT / "kingsmead_village_dressing.glb")


def build_alderwatch_ruins() -> None:
    clear_scene()
    build_materials()
    for level in range(3):
        root = lod_root(level)
        courses = 7 if level == 0 else (4 if level == 1 else 2)
        walls = ((-6.0, 0.0, 0.0, 11.0), (6.0, -2.0, 0.0, 8.0), (0.0, -5.0, math.pi * 0.5, 11.0))
        for wx, wy, rotation, length in walls:
            for course in range(courses):
                blocks = max(2, int(length / (1.35 if level == 0 else 2.3)))
                for index in range(blocks):
                    broken = 1.0 - 0.20 * abs(index - blocks * 0.5) / max(1.0, blocks * 0.5)
                    x = (index - (blocks - 1) * 0.5) * length / blocks
                    location = (wx + math.cos(rotation) * x, wy + math.sin(rotation) * x, 0.42 + course * 0.68)
                    box(root, f"LOD{level}_Alderwatch_Handset_Stone", location, (length / blocks * 0.92, 0.82, 0.62 * broken), "stone", 0.12 if level == 0 else 0.03, 3, (0.0, 0.0, rotation + math.sin(index * 1.7 + course) * 0.035))
        if level <= 1:
            for index in range(18 if level == 0 else 8):
                angle = index * 2.17
                radius = 3.0 + (index % 5) * 1.45
                box(root, f"LOD{level}_Alderwatch_Collapsed_Rubble", (math.cos(angle) * radius, math.sin(angle) * radius - 2.0, 0.18), (0.85, 0.62, 0.42), "stone", 0.14 if level == 0 else 0.03, 3, (0.1, 0.2, angle))
        merge_lod_by_material(root, level)
    export_current_scene(LANDMARK_OUTPUT / "alderwatch_ruins.glb")


def build_alderwood_bandit_camp() -> None:
    clear_scene()
    build_materials()
    for level in range(3):
        root = lod_root(level)
        for tent_index, (cx, cy, yaw) in enumerate(((-5.0, -3.0, -0.16), (4.0, 2.0, 2.82))):
            # Four overlapping cloth panels give a sagged silhouette instead of a wedge primitive.
            panel_count = 5 if level == 0 else (3 if level == 1 else 1)
            for panel in range(panel_count):
                offset = (panel - (panel_count - 1) * 0.5) * (4.8 / panel_count)
                for side in (-1.0, 1.0):
                    local_x = side * 0.82
                    px = cx + math.cos(yaw) * local_x - math.sin(yaw) * offset
                    py = cy + math.sin(yaw) * local_x + math.cos(yaw) * offset
                    box(root, f"LOD{level}_Camp_Tent_{tent_index}_Cloth", (px, py, 1.32), (1.95, 4.8 / panel_count + 0.08, 0.12), "cloth", 0.045 if level == 0 else 0.01, 2, (0.0, side * math.radians(43), yaw))
            box(root, f"LOD{level}_Camp_Tent_{tent_index}_Ridge", (cx, cy, 2.58), (0.13, 5.3, 0.13), "timber", 0.025, 2, (0, 0, yaw))
        ring_count = 14 if level == 0 else (8 if level == 1 else 5)
        for index in range(ring_count):
            angle = math.tau * index / ring_count
            box(root, f"LOD{level}_Camp_Fire_Ring_Stone", (math.cos(angle) * 0.82, math.sin(angle) * 0.82, 0.16), (0.48, 0.34, 0.28), "stone", 0.10 if level == 0 else 0.02, 2, (0.1, 0.0, angle))
        if level <= 1:
            for index, (x, y) in enumerate(((-1.8, 2.1), (2.0, -2.2), (6.1, -1.1))):
                box(root, f"LOD{level}_Camp_Wool_Bedroll_{index}", (x, y, 0.24), (1.8, 0.75, 0.30), "cloth_blue", 0.10 if level == 0 else 0.03, 3, (0, 0, 0.2 * index))
        merge_lod_by_material(root, level)
    export_current_scene(LANDMARK_OUTPUT / "alderwood_bandit_camp.glb")


def build_structure(name: str, width: float, depth: float, height: float, kind: str) -> None:
    clear_scene()
    build_materials()
    for level in range(3):
        root = lod_root(level)
        prefix = f"LOD{level}_{name.title()}"
        base_shell(root, prefix, width, depth, height, level, "plaster_lime" if kind in {"cottage", "stable", "weaver"} else "plaster", stable_open=kind == "stable")
        {
            "inn": detail_inn,
            "forge": detail_forge,
            "cottage": detail_cottage,
            "stable": detail_stable,
            "farmhouse": detail_farmhouse,
            "weaver": detail_weaver,
            "millhouse": detail_millhouse,
            "guard": detail_guard,
            "granary": detail_granary,
            "lodge": detail_lodge,
            "maud_cottage": detail_mauds_cottage,
            "riverside_cottage": detail_riverside_cottage,
            "chandler_house": detail_chandlers_house,
        }[kind](root, width, depth, height, level)
        merge_lod_by_material(root, level)
    bpy.ops.object.select_all(action="SELECT")
    OUTPUT.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(OUTPUT / f"{name}.glb"),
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
    print(f"Generated {name}.glb")


def main() -> None:
    build_structure("kingsmead_inn", 16.0, 12.0, 7.0, "inn")
    build_structure("blacksmith_forge", 12.0, 10.0, 6.0, "forge")
    build_structure("village_cottage", 11.0, 9.0, 5.5, "cottage")
    build_structure("timber_stable", 18.0, 12.0, 6.0, "stable")
    build_structure("westmere_farmhouse", 14.0, 11.0, 6.5, "farmhouse")
    build_structure("weavers_house", 11.0, 9.0, 6.0, "weaver")
    build_structure("riverside_millhouse", 12.0, 10.0, 6.0, "millhouse")
    build_structure("kingsmead_guard_house", 13.0, 10.0, 7.0, "guard")
    build_structure("raised_granary", 14.0, 11.0, 7.0, "granary")
    build_structure("alderwood_north_lodge", 13.0, 10.0, 6.5, "lodge")
    build_structure("mauds_cottage", 11.0, 9.0, 5.5, "maud_cottage")
    build_structure("riverside_cottage", 10.0, 8.0, 5.5, "riverside_cottage")
    build_structure("chandlers_house", 10.0, 8.0, 5.5, "chandler_house")
    build_interior_asset("kingsmead_inn_interior", 16.0, 12.0, "inn")
    build_interior_asset("blacksmith_forge_interior", 12.0, 10.0, "forge")
    build_interior_asset("westmere_farmhouse_interior", 14.0, 11.0, "farmhouse")
    build_interior_asset("timber_stable_interior", 18.0, 12.0, "stable")
    build_interior_asset("mauds_cottage_interior", 11.0, 9.0, "maud")
    build_village_dressing()
    build_alderwatch_ruins()
    build_alderwood_bandit_camp()


if __name__ == "__main__":
    main()
