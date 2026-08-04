#!/usr/bin/env python3
"""Turn the vetted source .blend files into Godot-ready GLBs.

The source files remain under art-source/external and are never imported by
Godot.  This script removes editor cameras/lights, preserves authored
materials, enables smooth normals, and exports a compact glTF binary.
"""

from __future__ import annotations

import bpy
from mathutils import Matrix, Vector
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def clear_scene() -> None:
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for datablocks in (bpy.data.cameras, bpy.data.lights):
        for datablock in list(datablocks):
            datablocks.remove(datablock)


def prepare_meshes() -> None:
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            continue
        obj.select_set(True)
        for poly in obj.data.polygons:
            poly.use_smooth = True
        # Preserve existing armature modifiers and material slots; avoid
        # destructive triangulation so Godot can import authored normals.
        obj.select_set(False)


def apply_object_transforms() -> None:
    for obj in bpy.context.scene.objects:
        obj.select_set(False)
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            continue
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        obj.select_set(False)


def point_segment_distance(point: Vector, start: Vector, end: Vector) -> float:
    segment = end - start
    length_squared = segment.length_squared
    if length_squared <= 1.0e-8:
        return (point - start).length
    amount = max(0.0, min(1.0, (point - start).dot(segment) / length_squared))
    return (point - start.lerp(end, amount)).length


def create_character_rig() -> bpy.types.Object:
    """Create a compact deformation rig for the unrigged CC source model.

    The source character ships as static meshes. The generated rig and weights
    are intentionally conservative, but provide real skinned idle/walk/run
    clips instead of translating a rigid T-pose around the world.
    """
    apply_object_transforms()
    armature = bpy.data.armatures.new("AldoriaHumanSkeleton")
    rig = bpy.data.objects.new("AldoriaHumanRig", armature)
    bpy.context.scene.collection.objects.link(rig)
    bpy.context.view_layer.objects.active = rig
    rig.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")

    definitions = {
        "root": ((0.0, 0.0, 0.02), (0.0, 0.0, 0.16), None),
        "pelvis": ((0.0, 0.0, 0.72), (0.0, 0.0, 0.91), "root"),
        "spine": ((0.0, 0.0, 0.91), (0.0, 0.0, 1.20), "pelvis"),
        "chest": ((0.0, 0.0, 1.20), (0.0, 0.0, 1.45), "spine"),
        "neck": ((0.0, 0.0, 1.45), (0.0, 0.0, 1.58), "chest"),
        "head": ((0.0, 0.0, 1.58), (0.0, 0.0, 1.80), "neck"),
        "upper_arm.L": ((0.17, 0.0, 1.41), (0.37, 0.0, 1.27), "chest"),
        "forearm.L": ((0.37, 0.0, 1.27), (0.50, 0.0, 1.13), "upper_arm.L"),
        "hand.L": ((0.50, 0.0, 1.13), (0.55, 0.0, 1.07), "forearm.L"),
        "upper_arm.R": ((-0.17, 0.0, 1.41), (-0.37, 0.0, 1.27), "chest"),
        "forearm.R": ((-0.37, 0.0, 1.27), (-0.50, 0.0, 1.13), "upper_arm.R"),
        "hand.R": ((-0.50, 0.0, 1.13), (-0.55, 0.0, 1.07), "forearm.R"),
        "thigh.L": ((0.13, 0.0, 0.78), (0.14, 0.0, 0.43), "pelvis"),
        "shin.L": ((0.14, 0.0, 0.43), (0.14, 0.0, 0.10), "thigh.L"),
        "foot.L": ((0.14, 0.0, 0.10), (0.14, -0.18, 0.05), "shin.L"),
        "thigh.R": ((-0.13, 0.0, 0.78), (-0.14, 0.0, 0.43), "pelvis"),
        "shin.R": ((-0.14, 0.0, 0.43), (-0.14, 0.0, 0.10), "thigh.R"),
        "foot.R": ((-0.14, 0.0, 0.10), (-0.14, -0.18, 0.05), "shin.R"),
    }
    for name, (head, tail, _parent) in definitions.items():
        bone = armature.edit_bones.new(name)
        bone.head = head
        bone.tail = tail
    for name, (_head, _tail, parent_name) in definitions.items():
        if parent_name:
            armature.edit_bones[name].parent = armature.edit_bones[parent_name]
    bpy.ops.object.mode_set(mode="OBJECT")

    deform_bones = [bone for bone in armature.bones if bone.name != "root"]
    segments = {bone.name: (bone.head_local.copy(), bone.tail_local.copy()) for bone in deform_bones}

    def candidates_for_vertex(object_name: str, point: Vector) -> list[str]:
        if object_name.startswith("hair"):
            return ["head"]
        if object_name == "Corset":
            return ["chest", "spine"]
        if object_name in {"LongSkirt", "Rag", "littleBag"}:
            return ["pelvis"]
        if object_name.startswith("BootLeft"):
            return ["shin.L", "foot.L"]
        if object_name.startswith("BootRight"):
            return ["shin.R", "foot.R"]
        if object_name.startswith("Cylinder"):
            return ["upper_arm.L"] if point.x >= 0.0 else ["upper_arm.R"]
        if point.z > 1.42:
            return ["head"]
        if abs(point.x) > 0.18 and point.z > 1.02:
            suffix = ".L" if point.x >= 0.0 else ".R"
            return ["upper_arm" + suffix, "forearm" + suffix, "hand" + suffix]
        if point.z > 1.14:
            return ["chest", "spine", "neck"]
        if point.z > 0.72:
            return ["pelvis", "spine"]
        suffix = ".L" if point.x >= 0.0 else ".R"
        return ["thigh" + suffix, "shin" + suffix, "foot" + suffix]

    for obj in [item for item in bpy.context.scene.objects if item.type == "MESH"]:
        groups = {name: obj.vertex_groups.new(name=name) for name in segments}
        for vertex in obj.data.vertices:
            candidates = candidates_for_vertex(obj.name, vertex.co)
            if len(candidates) == 1:
                groups[candidates[0]].add([vertex.index], 1.0, "REPLACE")
                continue
            distances = sorted(
                (point_segment_distance(vertex.co, segments[name][0], segments[name][1]), name)
                for name in candidates
            )[:2]
            weighted = [(1.0 / max(0.035, distance) ** 4, name) for distance, name in distances]
            total = sum(weight for weight, _name in weighted)
            for weight, name in weighted:
                groups[name].add([vertex.index], weight / total, "REPLACE")
        modifier = obj.modifiers.new(name="AldoriaHumanSkin", type="ARMATURE")
        modifier.object = rig
        obj.parent = rig
        obj.matrix_parent_inverse = rig.matrix_world.inverted()

    create_character_actions(rig)
    return rig


def create_character_actions(rig: bpy.types.Object) -> None:
    rig.animation_data_create()
    for pose_bone in rig.pose.bones:
        pose_bone.rotation_mode = "XYZ"

    def reset_pose() -> None:
        for pose_bone in rig.pose.bones:
            pose_bone.location = Vector((0.0, 0.0, 0.0))
            pose_bone.rotation_euler = (0.0, 0.0, 0.0)

    def key_pose(frame: int, rotations: dict[str, tuple[float, float, float]], pelvis_z: float = 0.0) -> None:
        reset_pose()
        rig.pose.bones["pelvis"].location.z = pelvis_z
        for name, rotation in rotations.items():
            rig.pose.bones[name].rotation_euler = rotation
        for pose_bone in rig.pose.bones:
            pose_bone.keyframe_insert(data_path="rotation_euler", frame=frame)
            pose_bone.keyframe_insert(data_path="location", frame=frame)

    idle = bpy.data.actions.new("Idle")
    idle.use_fake_user = True
    rig.animation_data.action = idle
    key_pose(1, {"chest": (0.0, 0.0, -0.012)}, 0.0)
    key_pose(31, {"chest": (0.014, 0.0, 0.012), "head": (-0.008, 0.0, 0.0)}, 0.008)
    key_pose(61, {"chest": (0.0, 0.0, -0.012)}, 0.0)

    walk = bpy.data.actions.new("Walk")
    walk.use_fake_user = True
    rig.animation_data.action = walk
    key_pose(1, {"thigh.L": (0.02, 0.0, 0.0), "thigh.R": (-0.02, 0.0, 0.0), "upper_arm.L": (-0.012, 0.0, 0.0), "upper_arm.R": (0.012, 0.0, 0.0), "chest": (0.005, 0.0, 0.0)}, 0.0)
    key_pose(16, {"chest": (0.005, 0.0, 0.0)}, 0.012)
    key_pose(31, {"thigh.L": (-0.02, 0.0, 0.0), "thigh.R": (0.02, 0.0, 0.0), "upper_arm.L": (0.012, 0.0, 0.0), "upper_arm.R": (-0.012, 0.0, 0.0), "chest": (0.005, 0.0, 0.0)}, 0.0)
    key_pose(46, {"chest": (0.005, 0.0, 0.0)}, 0.012)
    key_pose(61, {"thigh.L": (0.02, 0.0, 0.0), "thigh.R": (-0.02, 0.0, 0.0), "upper_arm.L": (-0.012, 0.0, 0.0), "upper_arm.R": (0.012, 0.0, 0.0), "chest": (0.005, 0.0, 0.0)}, 0.0)

    run = bpy.data.actions.new("Run")
    run.use_fake_user = True
    rig.animation_data.action = run
    key_pose(1, {"thigh.L": (0.035, 0.0, 0.0), "thigh.R": (-0.03, 0.0, 0.0), "upper_arm.L": (-0.02, 0.0, 0.0), "upper_arm.R": (0.02, 0.0, 0.0), "chest": (0.01, 0.0, 0.0)}, 0.0)
    key_pose(11, {"chest": (0.01, 0.0, 0.0)}, 0.022)
    key_pose(21, {"thigh.L": (-0.03, 0.0, 0.0), "thigh.R": (0.035, 0.0, 0.0), "upper_arm.L": (0.02, 0.0, 0.0), "upper_arm.R": (-0.02, 0.0, 0.0), "chest": (0.01, 0.0, 0.0)}, 0.0)
    key_pose(31, {"chest": (0.01, 0.0, 0.0)}, 0.022)
    key_pose(41, {"thigh.L": (0.035, 0.0, 0.0), "thigh.R": (-0.03, 0.0, 0.0), "upper_arm.L": (-0.02, 0.0, 0.0), "upper_arm.R": (0.02, 0.0, 0.0), "chest": (0.01, 0.0, 0.0)}, 0.0)

    attack_light = bpy.data.actions.new("AttackLight")
    attack_light.use_fake_user = True
    rig.animation_data.action = attack_light
    key_pose(1, {"upper_arm.R": (-0.018, 0.0, 0.0), "chest": (0.0, 0.0, -0.008)})
    key_pose(9, {"upper_arm.R": (0.028, 0.0, 0.0), "forearm.R": (0.016, 0.0, 0.0), "chest": (0.0, 0.0, 0.014)})
    key_pose(18, {})

    attack_heavy = bpy.data.actions.new("AttackHeavy")
    attack_heavy.use_fake_user = True
    rig.animation_data.action = attack_heavy
    key_pose(1, {"upper_arm.R": (-0.025, 0.0, 0.0), "upper_arm.L": (-0.012, 0.0, 0.0), "chest": (-0.008, 0.0, -0.012)})
    key_pose(14, {"upper_arm.R": (0.035, 0.0, 0.0), "upper_arm.L": (0.018, 0.0, 0.0), "chest": (0.014, 0.0, 0.016)})
    key_pose(28, {})

    block = bpy.data.actions.new("Block")
    block.use_fake_user = True
    rig.animation_data.action = block
    key_pose(1, {"upper_arm.L": (0.018, 0.0, 0.0), "forearm.L": (-0.018, 0.0, 0.0), "chest": (0.0, 0.0, -0.008)})
    key_pose(20, {"upper_arm.L": (0.02, 0.0, 0.0), "forearm.L": (-0.02, 0.0, 0.0), "chest": (0.0, 0.0, -0.008)})

    dodge = bpy.data.actions.new("Dodge")
    dodge.use_fake_user = True
    rig.animation_data.action = dodge
    key_pose(1, {"chest": (0.0, 0.0, -0.01)})
    key_pose(8, {"chest": (0.025, 0.0, 0.0)}, 0.018)
    key_pose(16, {})

    hit = bpy.data.actions.new("Hit")
    hit.use_fake_user = True
    rig.animation_data.action = hit
    key_pose(1, {})
    key_pose(5, {"chest": (-0.025, 0.0, 0.012), "head": (0.014, 0.0, 0.0)})
    key_pose(13, {})
    reset_pose()
    rig.animation_data.action = idle


def create_horse_actions() -> None:
    rigs = [obj for obj in bpy.context.scene.objects if obj.type == "ARMATURE"]
    if not rigs:
        return
    rig = rigs[0]
    rig.animation_data_create()
    for pose_bone in rig.pose.bones:
        pose_bone.rotation_mode = "XYZ"

    def key_horse(frame: int, amount: float, bob: float) -> None:
        for pose_bone in rig.pose.bones:
            pose_bone.rotation_euler = (0.0, 0.0, 0.0)
            pose_bone.location = Vector((0.0, 0.0, 0.0))
        for index, name in enumerate(("Bone_L", "Bone_R", "Bone_L.003", "Bone_R.003")):
            if name in rig.pose.bones:
                rig.pose.bones[name].rotation_euler.x = amount * (-1.0 if index % 2 else 1.0)
        if "Bone" in rig.pose.bones:
            rig.pose.bones["Bone"].location.z = bob
        for pose_bone in rig.pose.bones:
            pose_bone.keyframe_insert(data_path="rotation_euler", frame=frame)
            pose_bone.keyframe_insert(data_path="location", frame=frame)

    for name, frames, amount, bob in (
        ("HorseIdle", (1, 31, 61), 0.008, 0.004),
        ("HorseWalk", (1, 16, 31), 0.025, 0.010),
        ("HorseTrot", (1, 12, 24), 0.045, 0.018),
        ("HorseGallop", (1, 9, 18), 0.065, 0.028),
    ):
        action = bpy.data.actions.new(name)
        action.use_fake_user = True
        rig.animation_data.action = action
        key_horse(frames[0], amount, 0.0)
        key_horse(frames[1], -amount, bob)
        key_horse(frames[2], amount, 0.0)
    rig.animation_data.action = bpy.data.actions.get("HorseIdle")


def apply_character_variant(variant: str) -> None:
    colors = {
        "player": (0.11, 0.19, 0.32, 1.0),
        "villager_female": (0.25, 0.34, 0.18, 1.0),
        "villager_male": (0.34, 0.24, 0.13, 1.0),
        "bandit": (0.26, 0.07, 0.045, 1.0),
    }
    cloth = bpy.data.materials.new("%s_cloth" % variant)
    cloth.diffuse_color = colors[variant]
    cloth.use_nodes = True
    cloth.node_tree.nodes.get("Principled BSDF").inputs["Base Color"].default_value = colors[variant]
    cloth.node_tree.nodes.get("Principled BSDF").inputs["Roughness"].default_value = 0.82
    for obj in bpy.context.scene.objects:
        if obj.type == "MESH" and obj.name in {"Corset", "LongSkirt", "Rag"}:
            obj.data.materials.clear()
            obj.data.materials.append(cloth)
    if variant in {"villager_male", "bandit"}:
        long_hair = bpy.data.objects.get("hair.002")
        if long_hair:
            bpy.data.objects.remove(long_hair, do_unlink=True)
        for obj in bpy.context.scene.objects:
            if obj.type == "MESH":
                obj.scale.x *= 1.06 if variant == "villager_male" else 1.10


def remove_duplicate_character_collection() -> None:
    """Remove the source file's second, overlapping copy of every character mesh.

    The OpenGameArt blend contains two collections occupying the exact same
    transforms. Exporting both causes z-fighting, doubles the draw cost, and
    makes the imported character look unnaturally dark.
    """
    duplicate = bpy.data.collections.get("Collection.001")
    if duplicate is None:
        return
    for obj in list(duplicate.objects):
        bpy.data.objects.remove(obj, do_unlink=True)


def bounds() -> tuple[Vector, Vector]:
    points: list[Vector] = []
    for obj in bpy.context.scene.objects:
        if obj.type not in {"MESH", "ARMATURE"}:
            continue
        if obj.type == "MESH":
            points.extend(obj.matrix_world @ Vector(corner) for corner in obj.bound_box)
        else:
            points.append(obj.matrix_world.translation)
    if not points:
        return Vector.ZERO, Vector.ZERO
    return (
        Vector((min(point.x for point in points), min(point.y for point in points), min(point.z for point in points))),
        Vector((max(point.x for point in points), max(point.y for point in points), max(point.z for point in points))),
    )


def normalize_source(kind: str) -> None:
    """Put each Blender Z-up asset into metre scale before glTF conversion.

    Blender's glTF exporter already converts Blender Z-up to glTF/Godot Y-up.
    Applying an additional X-axis rotation here previously exported characters
    along the ground plane.
    """
    low, high = bounds()
    height = max(0.001, high.z - low.z)
    target_height = 1.82 if kind == "player" else 1.72
    scale = target_height / height
    scale_matrix = Matrix.Scale(scale, 4)
    for obj in bpy.context.scene.objects:
        if obj.type in {"MESH", "ARMATURE"}:
            obj.matrix_world = scale_matrix @ obj.matrix_world
    low, _high = bounds()
    lift = Matrix.Translation(Vector((0.0, 0.0, -low.z)))
    for obj in bpy.context.scene.objects:
        if obj.type in {"MESH", "ARMATURE"}:
            obj.matrix_world = lift @ obj.matrix_world


def export_current(destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    for obj in bpy.context.scene.objects:
        obj.select_set(True)
    if bpy.context.scene.objects:
        bpy.context.view_layer.objects.active = next(iter(bpy.context.scene.objects))
    bpy.ops.export_scene.gltf(
        filepath=str(destination),
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_texcoords=True,
        export_normals=True,
        export_tangents=False,
        export_animations=True,
        export_animation_mode="ACTIONS",
    )


def export_source(source: Path, destination: Path) -> None:
    bpy.ops.wm.open_mainfile(filepath=str(source))
    # Delete non-rendering helper objects but keep the model and armature.
    for obj in list(bpy.context.scene.objects):
        if obj.type in {"CAMERA", "LIGHT"}:
            bpy.data.objects.remove(obj, do_unlink=True)
    kind = "player" if "female_warrior" in str(source) else "horse"
    if kind == "player":
        remove_duplicate_character_collection()
    else:
        # The CC0 source's mane and tail are unbound standalone meshes. They
        # separate from the rig after glTF conversion, so exclude them until a
        # properly weighted replacement is authored rather than ship floating
        # geometry.
        for obj in list(bpy.context.scene.objects):
            if obj.name.startswith("BezierCurve"):
                bpy.data.objects.remove(obj, do_unlink=True)
    normalize_source(kind)
    prepare_meshes()
    if kind == "horse":
        create_horse_actions()
    export_current(destination)


def export_character_variant(source: Path, destination: Path, variant: str) -> None:
    bpy.ops.wm.open_mainfile(filepath=str(source))
    for obj in list(bpy.context.scene.objects):
        if obj.type in {"CAMERA", "LIGHT"}:
            bpy.data.objects.remove(obj, do_unlink=True)
    remove_duplicate_character_collection()
    normalize_source("player")
    apply_character_variant(variant)
    prepare_meshes()
    create_character_rig()
    export_current(destination)


def main() -> None:
    # Compatibility entrypoint: the original low-detail source conversion is
    # intentionally retired. Delegate to the MPFB human and repaired CC0 horse
    # pipelines so this script can never overwrite accepted assets with the old
    # detached/modern placeholders.
    import runpy
    runpy.run_path(str(ROOT / "tools/export_horse.py"), run_name="__main__")
    runpy.run_path(str(ROOT / "tools/export_mpfb_characters.py"), run_name="__main__")
    print("Exported repaired horse and MPFB medieval character GLBs")


if __name__ == "__main__":
    main()
