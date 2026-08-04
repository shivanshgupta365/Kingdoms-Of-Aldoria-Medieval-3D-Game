#!/usr/bin/env python3
"""Derive honest Alderwood age/silhouette variants from local CC0 trees.

This does not claim new botanical source species.  It reshapes the existing
licensed fir and broadleaf trees into original mature/young/snapped forms while
preserving UVs and the embedded LOD hierarchy. Derived GLBs contain geometry
and named surface placeholders only; the runtime reuses the original trees'
cached bark/foliage PBR resources instead of embedding duplicate textures.
"""

from __future__ import annotations

import copy
import json
import math
import re
import struct
from pathlib import Path

import bpy


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "assets/environment/alderwood_variants"
VARIANTS = {
    "fir_mature_a": (ROOT / "assets/environment/fir_sapling_medium/fir_sapling_medium_runtime.glb", 1.42, 0.88, 0.045, 0.16),
    "fir_mature_b": (ROOT / "assets/environment/fir_sapling_medium/fir_sapling_medium_runtime.glb", 1.24, 1.08, -0.065, -0.08),
    "alder_young_a": (ROOT / "assets/environment/tree_small_02/tree_small_02_runtime.glb", 0.78, 0.82, 0.035, 0.24),
    "alder_mature_a": (ROOT / "assets/environment/tree_small_02/tree_small_02_runtime.glb", 1.38, 1.18, -0.045, 0.10),
    "alder_mature_b": (ROOT / "assets/environment/tree_small_02/tree_small_02_runtime.glb", 1.24, 1.34, 0.075, -0.14),
}
LOD_EXPORT_RATIOS = {1: 0.50, 2: 0.20}
# The alder source has substantially denser foliage than the fir source.  Keep
# its close-camera LOD0 untouched, but reduce only the distant meshes enough to
# leave a safe margin below the 16 MiB runtime cap after attribute compaction.
ALDER_LOD_EXPORT_RATIOS = {1: 0.40, 2: 0.14}
LOD_AUDIT_LIMITS = {1: 0.55, 2: 0.24}
LOD_PATTERN = re.compile(r"(?:^|[_\-. ])lod[_\-. ]*(\d+)(?:$|[_\-. ])", re.IGNORECASE)
PLACEHOLDER_EXPORT_MODE = "PLACEHOLDER"
FOREST_MAX_BYTES = 16 * 1024 * 1024
GLB_JSON_CHUNK = 0x4E4F534A
GLB_BINARY_CHUNK = 0x004E4942
GLTF_COMPONENT_FORMATS = {5120: "b", 5121: "B", 5122: "h", 5123: "H", 5125: "I", 5126: "f"}
GLTF_COMPONENT_BYTES = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
GLTF_TYPE_COMPONENTS = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}


def clear_scene() -> None:
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    for collection in (bpy.data.meshes, bpy.data.curves, bpy.data.materials, bpy.data.images):
        for datablock in list(collection):
            if datablock.users == 0:
                collection.remove(datablock)


def lod_level(obj: bpy.types.Object) -> int | None:
    """Resolve an imported mesh's LOD from its own name or ancestor hierarchy."""
    current: bpy.types.Object | None = obj
    while current is not None:
        match = LOD_PATTERN.search(current.name)
        if match:
            return int(match.group(1))
        current = current.parent
    return None


def triangle_count(obj: bpy.types.Object) -> int:
    obj.data.calc_loop_triangles()
    return len(obj.data.loop_triangles)


def apply_decimation(obj: bpy.types.Object, ratio: float) -> None:
    """Apply deterministic topology reduction while retaining mesh data layers."""
    ratio = max(0.01, min(1.0, ratio))
    if ratio >= 0.999:
        return
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    modifier = obj.modifiers.new(name="AldoriaLODDecimate", type="DECIMATE")
    modifier.decimate_type = "COLLAPSE"
    modifier.ratio = ratio
    modifier.use_collapse_triangulate = True
    bpy.ops.object.modifier_apply(modifier=modifier.name)


def decimate_lod_levels(
    meshes_by_level: dict[int, list[bpy.types.Object]],
    export_ratios: dict[int, float],
) -> None:
    """Reduce imported LOD meshes against the reshaped LOD0 triangle budget."""
    lod0_triangles = sum(triangle_count(obj) for obj in meshes_by_level.get(0, []))
    if lod0_triangles <= 0:
        raise RuntimeError("forest source has no usable LOD0 triangles")
    for level, export_ratio in export_ratios.items():
        objects = meshes_by_level.get(level, [])
        if not objects:
            raise RuntimeError(f"forest source has no LOD{level} mesh")
        current = sum(triangle_count(obj) for obj in objects)
        desired = max(1, int(lod0_triangles * export_ratio))
        first_ratio = min(1.0, desired / max(1, current))
        for obj in objects:
            apply_decimation(obj, first_ratio)

        # Decimate ratios are approximate. Tighten deterministically if Blender's
        # first result falls outside the release limit.
        limit = int(lod0_triangles * LOD_AUDIT_LIMITS[level])
        for _attempt in range(2):
            current = sum(triangle_count(obj) for obj in objects)
            if current <= limit:
                break
            correction = min(0.98, (limit * 0.98) / max(1, current))
            for obj in objects:
                apply_decimation(obj, correction)
        current = sum(triangle_count(obj) for obj in objects)
        if current > limit:
            raise RuntimeError(
                f"LOD{level} reduction missed target: {current}/{lod0_triangles} "
                f"({current / lod0_triangles:.3f} > {LOD_AUDIT_LIMITS[level]:.2f})"
            )


def shared_material_identity(material_name: str) -> str:
    token = material_name.lower()
    if any(marker in token for marker in ("leaf", "leaves", "twig", "needle")):
        return "foliage"
    if any(marker in token for marker in ("bark", "branch", "trunk", "wood")):
        return "bark"
    raise RuntimeError(f"cannot map source tree material to shared PBR identity: {material_name}")


def stamp_placeholder_material_contract(obj: bpy.types.Object, source_id: str) -> None:
    source_names: list[str] = []
    shared_slots: list[str] = []
    for index, material in enumerate(obj.data.materials):
        if material is None:
            raise RuntimeError(f"{obj.name} has an empty material slot {index}")
        source_names.append(material.name)
        shared_slots.append(shared_material_identity(material.name))
    if not source_names or set(shared_slots) != {"bark", "foliage"}:
        raise RuntimeError(f"{obj.name} does not expose both bark and foliage surfaces: {shared_slots}")
    # Blender exports custom object properties to glTF node extras. PLACEHOLDER
    # retains primitive groups but omits glTF materials, so these ordered values
    # are the deterministic runtime surface-binding contract.
    obj["aldoria_pbr_source"] = source_id
    obj["aldoria_source_material_slots"] = "|".join(source_names)
    obj["aldoria_material_slots"] = "|".join(shared_slots)


def read_export_glb(path: Path) -> tuple[dict, bytes]:
    data = path.read_bytes()
    if len(data) < 20 or data[:4] != b"glTF":
        raise RuntimeError(f"invalid forest GLB export: {path}")
    _magic, version, total_length = struct.unpack_from("<4sII", data, 0)
    if version != 2 or total_length != len(data):
        raise RuntimeError(f"invalid forest GLB 2.0 header: {path}")
    offset = 12
    document: dict | None = None
    binary = b""
    while offset + 8 <= total_length:
        chunk_length, chunk_type = struct.unpack_from("<II", data, offset)
        offset += 8
        chunk = data[offset : offset + chunk_length]
        offset += chunk_length
        if chunk_type == GLB_JSON_CHUNK:
            document = json.loads(chunk.rstrip(b" \t\r\n\x00"))
        elif chunk_type == GLB_BINARY_CHUNK:
            binary = chunk
    if document is None:
        raise RuntimeError(f"forest GLB JSON chunk missing: {path}")
    return document, binary


def _accessor_values(document: dict, binary: bytes, accessor_index: int) -> list[tuple[float, ...]]:
    accessor = document["accessors"][accessor_index]
    component_type = int(accessor.get("componentType", 0))
    value_type = str(accessor.get("type", ""))
    component_format = GLTF_COMPONENT_FORMATS.get(component_type)
    component_bytes = GLTF_COMPONENT_BYTES.get(component_type, 0)
    component_count = GLTF_TYPE_COMPONENTS.get(value_type, 0)
    if component_format is None or component_bytes <= 0 or component_count <= 0 or "bufferView" not in accessor:
        raise RuntimeError(f"unsupported forest accessor {accessor_index}: {accessor}")
    view = document["bufferViews"][int(accessor["bufferView"])]
    start = int(view.get("byteOffset", 0)) + int(accessor.get("byteOffset", 0))
    stride = int(view.get("byteStride", component_bytes * component_count))
    normalized = bool(accessor.get("normalized", False))
    values: list[tuple[float, ...]] = []
    for index in range(int(accessor.get("count", 0))):
        raw = struct.unpack_from(
            "<" + component_format * component_count,
            binary,
            start + index * stride,
        )
        if normalized and component_type != 5126:
            divisor = {5120: 127.0, 5121: 255.0, 5122: 32767.0, 5123: 65535.0, 5125: 4294967295.0}[component_type]
            if component_type in (5120, 5122):
                values.append(tuple(max(-1.0, float(value) / divisor) for value in raw))
            else:
                values.append(tuple(float(value) / divisor for value in raw))
        else:
            values.append(tuple(float(value) for value in raw))
    return values


def _append_aligned(buffer: bytearray, payload: bytes) -> int:
    while len(buffer) % 4:
        buffer.append(0)
    offset = len(buffer)
    buffer.extend(payload)
    return offset


def compact_placeholder_document(
    document: dict,
    binary: bytes,
    expected_green: float,
) -> tuple[dict, bytes]:
    """Drop unused payloads and bake one byte COLOR_0 per primitive.

    Blender 5.2 either omits named colours or writes white data for later
    material primitives in PLACEHOLDER mode. The exported glTF POSITION data is
    authoritative and already Y-up, so derive the same height-based wind weight
    directly from each LOD mesh and avoid carrying Blender's broken colour
    payload at all.
    """
    result = copy.deepcopy(document)
    source_accessors = document.get("accessors", [])
    source_views = document.get("bufferViews", [])
    primitive_colors: list[tuple[dict, bytes, int]] = []

    for mesh_index, mesh in enumerate(result.get("meshes", [])):
        source_mesh = document.get("meshes", [])[mesh_index]
        mesh_positions: list[tuple[float, ...]] = []
        for source_primitive in source_mesh.get("primitives", []):
            position_index = source_primitive.get("attributes", {}).get("POSITION")
            if not isinstance(position_index, int):
                raise RuntimeError("forest placeholder primitive lacks POSITION")
            mesh_positions.extend(_accessor_values(document, binary, position_index))
        if not mesh_positions:
            raise RuntimeError("forest placeholder mesh has no position data")
        minimum_y = min(value[1] for value in mesh_positions)
        maximum_y = max(value[1] for value in mesh_positions)
        height_span = maximum_y - minimum_y
        if height_span <= 0.001:
            raise RuntimeError("forest placeholder mesh has no vertical span")
        for primitive in mesh.get("primitives", []):
            attributes = primitive.get("attributes", {})
            position_index = attributes.get("POSITION")
            if not isinstance(position_index, int):
                raise RuntimeError("forest placeholder primitive lacks POSITION")
            values = _accessor_values(document, binary, position_index)
            position_count = int(source_accessors[position_index].get("count", 0))
            if len(values) != position_count or not values:
                raise RuntimeError("forest position accessor count is invalid")
            payload = bytearray()
            reds: set[int] = set()
            greens: set[int] = set()
            for value in values:
                if len(value) != 3:
                    raise RuntimeError("forest POSITION must be VEC3")
                height = max(0.0, min(1.0, (value[1] - minimum_y) / height_span))
                encoded = (
                    max(0, min(255, int(round(height * height * 255.0)))),
                    max(0, min(255, int(round(expected_green * 255.0)))),
                    0,
                    255,
                )
                reds.add(encoded[0])
                greens.add(encoded[1])
                payload.extend(encoded)
            expected_green_byte = int(round(expected_green * 255.0))
            if len(reds) < 2:
                raise RuntimeError("forest WindWeight red height channel is constant")
            if any(abs(value - expected_green_byte) > 2 for value in greens):
                raise RuntimeError(
                    f"forest WindWeight green identity is {sorted(greens)}, expected {expected_green_byte}"
                )
            for semantic in tuple(attributes):
                if semantic.startswith("COLOR_") or (semantic.startswith("TEXCOORD_") and semantic != "TEXCOORD_0"):
                    del attributes[semantic]
            primitive.pop("material", None)
            primitive_colors.append((primitive, bytes(payload), len(values)))

    used_accessor_indices: list[int] = []
    for mesh in result.get("meshes", []):
        for primitive in mesh.get("primitives", []):
            for accessor_index in primitive.get("attributes", {}).values():
                if isinstance(accessor_index, int) and accessor_index not in used_accessor_indices:
                    used_accessor_indices.append(accessor_index)
            index_accessor = primitive.get("indices")
            if isinstance(index_accessor, int) and index_accessor not in used_accessor_indices:
                used_accessor_indices.append(index_accessor)

    used_view_indices: list[int] = []
    for accessor_index in used_accessor_indices:
        view_index = source_accessors[accessor_index].get("bufferView")
        if isinstance(view_index, int) and view_index not in used_view_indices:
            used_view_indices.append(view_index)

    compact_binary = bytearray()
    compact_views: list[dict] = []
    view_map: dict[int, int] = {}
    for old_view_index in used_view_indices:
        old_view = source_views[old_view_index]
        old_offset = int(old_view.get("byteOffset", 0))
        byte_length = int(old_view.get("byteLength", 0))
        new_offset = _append_aligned(compact_binary, binary[old_offset : old_offset + byte_length])
        new_view = copy.deepcopy(old_view)
        new_view["byteOffset"] = new_offset
        compact_views.append(new_view)
        view_map[old_view_index] = len(compact_views) - 1

    compact_accessors: list[dict] = []
    accessor_map: dict[int, int] = {}
    for old_accessor_index in used_accessor_indices:
        new_accessor = copy.deepcopy(source_accessors[old_accessor_index])
        old_view_index = new_accessor.get("bufferView")
        if isinstance(old_view_index, int):
            new_accessor["bufferView"] = view_map[old_view_index]
        compact_accessors.append(new_accessor)
        accessor_map[old_accessor_index] = len(compact_accessors) - 1

    for mesh in result.get("meshes", []):
        for primitive in mesh.get("primitives", []):
            primitive["attributes"] = {
                semantic: accessor_map[index]
                for semantic, index in primitive.get("attributes", {}).items()
            }
            if isinstance(primitive.get("indices"), int):
                primitive["indices"] = accessor_map[int(primitive["indices"])]

    for primitive, payload, count in primitive_colors:
        offset = _append_aligned(compact_binary, payload)
        compact_views.append({"buffer": 0, "byteOffset": offset, "byteLength": len(payload), "target": 34962})
        compact_accessors.append({
            "bufferView": len(compact_views) - 1,
            "componentType": 5121,
            "normalized": True,
            "count": count,
            "type": "VEC4",
        })
        primitive["attributes"]["COLOR_0"] = len(compact_accessors) - 1

    while len(compact_binary) % 4:
        compact_binary.append(0)
    result["accessors"] = compact_accessors
    result["bufferViews"] = compact_views
    result["buffers"] = [{"byteLength": len(compact_binary)}]
    for forbidden in ("materials", "textures", "images", "samplers"):
        result.pop(forbidden, None)
    return result, bytes(compact_binary)


def write_export_glb(path: Path, document: dict, binary: bytes) -> None:
    json_chunk = json.dumps(document, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    json_chunk += b" " * ((-len(json_chunk)) % 4)
    binary_chunk = binary + b"\x00" * ((-len(binary)) % 4)
    total_length = 12 + 8 + len(json_chunk) + 8 + len(binary_chunk)
    payload = bytearray(struct.pack("<4sII", b"glTF", 2, total_length))
    payload.extend(struct.pack("<II", len(json_chunk), GLB_JSON_CHUNK))
    payload.extend(json_chunk)
    payload.extend(struct.pack("<II", len(binary_chunk), GLB_BINARY_CHUNK))
    payload.extend(binary_chunk)
    path.write_bytes(payload)


def compact_placeholder_export(path: Path, expected_green: float) -> None:
    document, binary = read_export_glb(path)
    compact_document, compact_binary = compact_placeholder_document(document, binary, expected_green)
    write_export_glb(path, compact_document, compact_binary)


def validate_placeholder_export(path: Path, expected_green: float) -> None:
    document, binary = read_export_glb(path)
    if path.stat().st_size > FOREST_MAX_BYTES:
        raise RuntimeError(f"{path.name} exceeds {FOREST_MAX_BYTES} bytes")
    for forbidden in ("materials", "textures", "images", "samplers"):
        if document.get(forbidden):
            raise RuntimeError(f"{path.name} unexpectedly embeds glTF {forbidden}")
    mesh_nodes = [node for node in document.get("nodes", []) if isinstance(node.get("mesh"), int)]
    if not mesh_nodes:
        raise RuntimeError(f"{path.name} exports no mesh nodes")
    for node in mesh_nodes:
        extras = node.get("extras", {})
        if not extras.get("aldoria_pbr_source") or not extras.get("aldoria_material_slots"):
            raise RuntimeError(f"{path.name} mesh node lacks shared-PBR placeholder identity")
        mesh = document["meshes"][int(node["mesh"])]
        for primitive in mesh.get("primitives", []):
            attributes = primitive.get("attributes", {})
            color_semantics = sorted(key for key in attributes if key.startswith("COLOR_"))
            texcoord_semantics = sorted(key for key in attributes if key.startswith("TEXCOORD_"))
            if color_semantics != ["COLOR_0"] or texcoord_semantics != ["TEXCOORD_0"]:
                raise RuntimeError(
                    f"{path.name} has color/UV semantics {color_semantics}/{texcoord_semantics}"
                )
            accessor_index = attributes["COLOR_0"]
            accessor = document["accessors"][accessor_index]
            if int(accessor.get("componentType", 0)) != 5121 or not accessor.get("normalized", False):
                raise RuntimeError(f"{path.name} COLOR_0 is not normalized UNSIGNED_BYTE")
            values = _accessor_values(document, binary, accessor_index)
            reds = {round(value[0] * 255.0) for value in values}
            greens = {round(value[1] * 255.0) for value in values}
            if len(reds) < 2:
                raise RuntimeError(f"{path.name} contains constant WindWeight red data")
            expected_green_byte = round(expected_green * 255.0)
            if any(abs(value - expected_green_byte) > 2 for value in greens):
                raise RuntimeError(f"{path.name} contains invalid WindWeight green data {greens}")


def normalize_runtime_attributes(obj: bpy.types.Object) -> None:
    mesh = obj.data
    if not mesh.uv_layers:
        raise RuntimeError(f"{obj.name} has no UV0 layer")
    for uv_layer in list(mesh.uv_layers)[1:]:
        mesh.uv_layers.remove(uv_layer)
    mesh.uv_layers.active_index = 0


def validate_mesh_data(
    meshes_by_level: dict[int, list[bpy.types.Object]],
    source_contracts: dict[bpy.types.Object, tuple[int, set[str], set[str]]],
) -> None:
    if set(meshes_by_level) != {0, 1, 2}:
        raise RuntimeError(f"forest source must expose exact LOD0/LOD1/LOD2, got {sorted(meshes_by_level)}")
    lod0_triangles = sum(triangle_count(obj) for obj in meshes_by_level[0])
    for level, objects in sorted(meshes_by_level.items()):
        for obj in objects:
            material_count, uv_names, vertex_group_names = source_contracts[obj]
            if material_count == 0 or len(obj.data.materials) < material_count:
                raise RuntimeError(f"{obj.name} lost its material slots")
            if not uv_names or not uv_names.issubset({layer.name for layer in obj.data.uv_layers}):
                raise RuntimeError(f"{obj.name} lost its UV layers")
            if not vertex_group_names.issubset({group.name for group in obj.vertex_groups}):
                raise RuntimeError(f"{obj.name} lost its vertex groups/weights")
            if obj.data.color_attributes.get("WindWeight") is None:
                raise RuntimeError(f"{obj.name} lost WindWeight")
        triangles = sum(triangle_count(obj) for obj in objects)
        if triangles <= 0:
            raise RuntimeError(f"LOD{level} has no triangles")
        if level in LOD_AUDIT_LIMITS and triangles / lod0_triangles > LOD_AUDIT_LIMITS[level]:
            raise RuntimeError(f"LOD{level} triangle ratio is {triangles / lod0_triangles:.3f}")


def reshape_mesh(obj: bpy.types.Object, height_scale: float, crown_scale: float, lean: float, asymmetry: float) -> None:
    mesh = obj.data
    if not mesh.vertices:
        return
    minimum = min(vertex.co.z for vertex in mesh.vertices)
    maximum = max(vertex.co.z for vertex in mesh.vertices)
    span = max(0.001, maximum - minimum)
    for vertex in mesh.vertices:
        t = max(0.0, min(1.0, (vertex.co.z - minimum) / span))
        radial = 0.84 + (crown_scale - 0.84) * math.sin(t * math.pi) ** 0.72
        radial *= 1.0 + asymmetry * math.sin(t * math.pi * 1.5 + vertex.co.y * 0.27)
        vertex.co.x = vertex.co.x * radial + lean * span * t * t
        vertex.co.y *= radial * (1.0 - asymmetry * 0.24)
        vertex.co.z = minimum + (vertex.co.z - minimum) * height_scale
    # The source trees contain legacy all-white colour layers. Keeping them
    # alongside WindWeight exports a redundant COLOR semantic for every vertex
    # (several MiB on the alder meshes) and leaves some primitives with no
    # usable wind payload. Forest derivatives carry exactly one compact colour
    # layer, authored for every mesh/primitive.
    for attribute in list(mesh.color_attributes):
        mesh.color_attributes.remove(attribute)
    wind = mesh.color_attributes.new(name="WindWeight", type="BYTE_COLOR", domain="POINT")
    mesh.color_attributes.active_color = wind
    mesh.color_attributes.render_color_index = mesh.color_attributes.find(wind.name)
    for index, vertex in enumerate(mesh.vertices):
        t = max(0.0, min(1.0, (vertex.co.z - minimum) / max(0.001, span * height_scale)))
        wind.data[index].color = (t * t, 0.5 + asymmetry, 0.0, 1.0)
    mesh.update()


def export_variant(name: str, spec: tuple[Path, float, float, float, float]) -> None:
    source, height_scale, crown_scale, lean, asymmetry = spec
    if not source.exists():
        raise FileNotFoundError(source)
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=str(source))
    meshes_by_level: dict[int, list[bpy.types.Object]] = {}
    source_contracts: dict[bpy.types.Object, tuple[int, set[str], set[str]]] = {}
    for obj in tuple(bpy.context.scene.objects):
        if obj.type == "MESH":
            level = lod_level(obj)
            if level not in (0, 1, 2):
                raise RuntimeError(f"cannot resolve LOD level for imported mesh {obj.name}")
            normalize_runtime_attributes(obj)
            source_contracts[obj] = (
                len(obj.data.materials),
                {layer.name for layer in obj.data.uv_layers},
                {group.name for group in obj.vertex_groups},
            )
            reshape_mesh(obj, height_scale, crown_scale, lean, asymmetry)
            stamp_placeholder_material_contract(obj, source.parent.name)
            obj.name = f"LOD{level}_{name}_{obj.name}"
            meshes_by_level.setdefault(level, []).append(obj)
    export_ratios = ALDER_LOD_EXPORT_RATIOS if source.parent.name == "tree_small_02" else LOD_EXPORT_RATIOS
    decimate_lod_levels(meshes_by_level, export_ratios)
    validate_mesh_data(meshes_by_level, source_contracts)
    OUTPUT.mkdir(parents=True, exist_ok=True)
    output_path = OUTPUT / f"{name}.glb"
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(
        filepath=str(output_path), export_format="GLB",
        use_selection=True, export_apply=True, export_materials=PLACEHOLDER_EXPORT_MODE,
        export_texcoords=True, export_normals=True, export_tangents=True,
        # Blender 5.2's PLACEHOLDER colour export is unreliable across material
        # primitives. The deterministic compaction pass derives compact wind
        # data from exported Y-up POSITION values instead.
        export_vertex_color="NONE", export_vertex_color_name="WindWeight",
        export_all_vertex_colors=False,
        export_extras=True,
        export_animations=False, export_cameras=False,
        export_lights=False,
    )
    compact_placeholder_export(output_path, 0.5 + asymmetry)
    validate_placeholder_export(output_path, 0.5 + asymmetry)
    triangles = {level: sum(triangle_count(obj) for obj in objects) for level, objects in meshes_by_level.items()}
    print(f"Generated geometry-only {name}.glb from {source.name}: triangles={triangles}")


def main() -> None:
    for name, spec in VARIANTS.items():
        export_variant(name, spec)


if __name__ == "__main__":
    main()
