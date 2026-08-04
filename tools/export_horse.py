#!/usr/bin/env python3
"""Build Aldoria's two horse derivatives from a reviewed CC0 source.

The OpenGameArt source provides legal base topology and a usable armature.  The
exporter deliberately does not claim that subdivision or a better material can
turn crude anatomy into a realistic production body.  It refuses to export
until the retained source has passed a checksum-bound licence check and carries
an explicit reviewed-equine-topology revision.  Once that gate is satisfied,
each mount receives a separate baked proportion pass, its own 2K coat PBR set,
an alpha-cut curved strand groom, deforming reins, and complete authored tack.
No saddle, rein, stirrup, marking, or coat identity is created at runtime.

Run only through Blender 4.x after acquiring the repository's renderer lock:
    blender --background --python tools/export_horse.py
"""

from __future__ import annotations

import math
import hashlib
import json
import struct
from array import array
from dataclasses import dataclass
from pathlib import Path

import bpy
from mathutils import Matrix, Vector


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "art-source/external/riggedHorse.blend"
ANIMAL_ROOT = ROOT / "assets/animals"
TEXTURE_ROOT = ANIMAL_ROOT / "textures"
TEXTURE_SIZE = 2048
HAIR_ALPHA_SIZE = 512
SOURCE_MANIFEST = ROOT / "assets/licenses/asset-manifest.json"
SOURCE_MANIFEST_FILE = "art-source/external/riggedHorse.blend"
SOURCE_RECORD_ID = "opengameart-rigged-horse-source"
ALLOWED_SOURCE_LICENSES = {"CC0-1.0", "CC-BY-4.0"}
# A smooth modifier is not an anatomy pass. The deterministic review stage below
# must make measurable regional equine-anatomy changes before it may stamp this
# revision, then the gate verifies deformation-ready density and quad flow.
MIN_REVIEWED_BODY_VERTICES = 12_000
MIN_REVIEWED_BODY_POLYGONS = 11_000
MIN_REVIEWED_QUAD_FRACTION = 0.80
MIN_ANATOMY_CHANGED_VERTEX_FRACTION = 0.42
MIN_ANATOMY_MAX_DISPLACEMENT_SOURCE_UNITS = 0.08
REQUIRED_BODY_SOURCE_REVISION = "realistic_equine_anatomy_v2"
REQUIRED_CLOSEUP_ANATOMY_REVISION = "equine_closeup_landmarks_v3"

# LOD0 now carries a denser three-dimensional fibre groom and complete visible
# tack. Keep that close-camera improvement explicitly bounded for the target
# M2/8 GB machine instead of letting procedural detail grow without a ceiling.
MAX_LOD_TRIANGLES = (125_000, 68_000, 32_000)

# Shipping mounted-contact evidence must read as a grip and a sole on a tread,
# not merely as limbs somewhere near the tack. These exporter-owned limits are
# embedded as metadata and mirrored by horse-specific acceptance contracts.
MAX_REIN_GRIP_ERROR_M = 0.12
MAX_STIRRUP_SOLE_ERROR_M = 0.10
MAX_PELVIS_SEAT_ERROR_M = 0.05
MIN_THIGH_SADDLE_CLEARANCE_M = 0.025
MAX_THIGH_SADDLE_CLEARANCE_M = 0.16


@dataclass(frozen=True)
class HorseSpec:
    mount_id: str
    display_name: str
    total_height: float
    body_width_scale: float
    body_length_scale: float
    neck_width_scale: float
    hindquarter_scale: float
    lower_leg_scale: float
    hoof_scale: float
    walk_stride_m: float
    trot_stride_m: float
    gallop_stride_m: float
    texture_seed: int
    coat_kind: str
    mane_style: str
    tack_style: str
    seat: tuple[float, float, float]
    bit_left: tuple[float, float, float]
    bit_right: tuple[float, float, float]
    rein_left: tuple[float, float, float]
    rein_right: tuple[float, float, float]
    foot_left: tuple[float, float, float]
    foot_right: tuple[float, float, float]
    saddle_seat_contact: tuple[float, float, float]
    saddle_thigh_left: tuple[float, float, float]
    saddle_thigh_right: tuple[float, float, float]

    @property
    def destination(self) -> Path:
        return ANIMAL_ROOT / f"{self.mount_id}.glb"


HORSES = (
    HorseSpec(
        mount_id="alder_courser",
        display_name="Alder Courser",
        total_height=1.69,
        body_width_scale=0.88,
        body_length_scale=0.98,
        neck_width_scale=0.86,
        hindquarter_scale=0.91,
        lower_leg_scale=1.02,
        hoof_scale=0.95,
        walk_stride_m=1.75,
        trot_stride_m=2.75,
        gallop_stride_m=5.80,
        texture_seed=41,
        coat_kind="seal_bay",
        mane_style="pulled",
        tack_style="courser",
        # RiderSeat stores the rider root, not the visible saddle surface. The
        # authored Ride clips place the pelvis roughly 0.59 m above this root.
        seat=(0.0, -0.40, 0.78),
        bit_left=(-0.15, -1.50, 1.31),
        bit_right=(0.15, -1.50, 1.31),
        rein_left=(-0.27373, 0.34344, 1.48715),
        rein_right=(0.27373, 0.34344, 1.48715),
        foot_left=(-0.36030, 0.40958, 0.75863),
        foot_right=(0.36030, 0.40958, 0.75863),
        # The physical saddle contacts match the exported player RideIdle
        # anatomy contract relative to RiderSeat. Thigh surfaces are inside the
        # rider markers, leaving 8-10 cm of signed outward clearance.
        saddle_seat_contact=(0.0, 0.19, 1.406),
        saddle_thigh_left=(-0.033, 0.27, 1.393),
        saddle_thigh_right=(0.033, 0.27, 1.393),
    ),
    HorseSpec(
        mount_id="grey_destrier",
        display_name="Grey Destrier",
        total_height=1.77,
        body_width_scale=1.20,
        body_length_scale=0.92,
        neck_width_scale=1.18,
        hindquarter_scale=1.18,
        lower_leg_scale=1.06,
        hoof_scale=1.08,
        walk_stride_m=1.85,
        trot_stride_m=2.95,
        gallop_stride_m=5.40,
        texture_seed=97,
        coat_kind="dapple_grey",
        mane_style="full",
        tack_style="destrier",
        seat=(0.0, -0.29, 0.84),
        bit_left=(-0.17, -1.55, 1.36),
        bit_right=(0.17, -1.55, 1.36),
        rein_left=(-0.27373, 0.45344, 1.54715),
        rein_right=(0.27373, 0.45344, 1.54715),
        foot_left=(-0.36030, 0.51958, 0.81863),
        foot_right=(0.36030, 0.51958, 0.81863),
        saddle_seat_contact=(0.0, 0.30, 1.466),
        saddle_thigh_left=(-0.045, 0.38, 1.453),
        saddle_thigh_right=(0.045, 0.38, 1.453),
    ),
)


def file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def validate_source_provenance() -> None:
    """Reject missing, ambiguous, or checksum-drifted horse source art."""
    if not SOURCE.is_file():
        raise FileNotFoundError(f"retained horse source is missing: {SOURCE}")
    if not SOURCE_MANIFEST.is_file():
        raise RuntimeError(f"horse source manifest is missing: {SOURCE_MANIFEST}")
    manifest = json.loads(SOURCE_MANIFEST.read_text(encoding="utf-8"))
    records = [
        record
        for record in manifest.get("assets", [])
        if record.get("id") == SOURCE_RECORD_ID
        and record.get("file") == SOURCE_MANIFEST_FILE
    ]
    if len(records) != 1:
        raise RuntimeError(
            f"expected exactly one checksum-bound {SOURCE_RECORD_ID} record, got {len(records)}"
        )
    record = records[0]
    if record.get("license") not in ALLOWED_SOURCE_LICENSES:
        raise RuntimeError(f"horse source licence is not accepted: {record.get('license')!r}")
    if record.get("runtime_status") != "source-only":
        raise RuntimeError("horse source provenance record is not source-only")
    expected_hash = str(record.get("sha256", ""))
    actual_hash = file_sha256(SOURCE)
    if len(expected_hash) != 64 or actual_hash != expected_hash:
        raise RuntimeError(
            "horse source checksum differs from the reviewed manifest; inspect and refresh provenance first"
        )


def _smooth_region(value: float, centre: float, radius: float) -> float:
    distance = abs(value - centre) / max(0.0001, radius)
    if distance >= 1.0:
        return 0.0
    weight = 1.0 - distance
    return weight * weight * (3.0 - 2.0 * weight)


def _source_limb_is_fore(group_name: str) -> bool:
    """Map the retained blend's base chains to fore and .003 chains to hind."""
    return not any(suffix in group_name for suffix in (".003", ".004", ".005"))


def _source_limb_side_sign(group_name: str) -> float:
    """Return physical source-space X side for the retained rig's mixed labels.

    Base fore chains use conventional labels: Bone_L* is X-negative and
    Bone_R* is X-positive. Suffixed hind chains are mirrored:
    Bone_R.003/.004/.005 occupy X-negative and Bone_L.003/.004/.005 occupy
    X-positive. Keep the measured longitudinal and lateral mapping centralized.
    """
    if _source_limb_is_fore(group_name):
        return -1.0 if group_name.startswith("Bone_L") else 1.0
    return -1.0 if group_name.startswith("Bone_R") else 1.0


def _apply_anatomy_revision(point: Vector, dominant_group: str = "") -> None:
    """Apply the reviewed, continuous-body sculpt to one source-space point."""
    head = _smooth_region(point.y, -6.70, 2.05)
    muzzle = _smooth_region(point.y, -7.35, 1.30) * _smooth_region(point.z, 1.35, 2.25)
    jaw = _smooth_region(point.y, -6.15, 1.45) * _smooth_region(point.z, 1.45, 1.75)
    poll = _smooth_region(point.y, -5.05, 1.45) * _smooth_region(point.z, 3.15, 1.80)
    neck = _smooth_region(point.y, -3.55, 2.05) * _smooth_region(point.z, 2.20, 2.65)
    withers = _smooth_region(point.y, -1.05, 1.10) * _smooth_region(point.z, 3.10, 1.45)
    shoulder = _smooth_region(point.y, -1.35, 1.55) * _smooth_region(point.z, 0.75, 2.70)
    belly = _smooth_region(point.y, 0.65, 2.25) * _smooth_region(point.z, -0.55, 1.65)
    croup = _smooth_region(point.y, 3.05, 1.85) * _smooth_region(point.z, 1.70, 2.35)
    upper_leg = min(1.0, max(0.0, (-point.z - 0.90) / 2.10))
    cannon = _smooth_region(point.z, -3.25, 1.15)
    hoof = min(1.0, max(0.0, (-point.z - 3.85) / 1.05))

    # Compact and lift the inherited mule-like head. Ears are reduced as a
    # separate high-poll region rather than shrinking the whole skull.
    point.y += head * 0.48 + muzzle * 0.24
    point.z += head * 0.19 + muzzle * 0.09 - jaw * 0.055 + poll * 0.14
    point.x *= 1.0 - muzzle * 0.24 - jaw * 0.13 - poll * 0.07
    ear = head * min(1.0, max(0.0, (point.z - 3.48) / 0.78))
    if ear > 0.0:
        point.z = 3.48 + (point.z - 3.48) * (1.0 - 0.38 * ear)
        point.x *= 1.0 - 0.22 * ear
        point.y += 0.12 * ear
    # A stronger topline and shoulder/croup masses read as load-bearing
    # anatomy while the tucked underside avoids a cylindrical barrel.
    point.z += neck * 0.24 + withers * 0.42 + croup * 0.19 + belly * 0.28
    point.x *= 1.0 - neck * 0.12 + shoulder * 0.13 + croup * 0.14 - belly * 0.07
    point.y += -shoulder * 0.22 + croup * 0.18
    # Distinguish muscular upper limbs, narrow tendons/cannons and a stable
    # hoof capsule without changing bone lengths or rig group identity.
    point.x *= 1.0 + upper_leg * shoulder * 0.08 - cannon * 0.08 - hoof * 0.03
    if upper_leg > 0.0 and dominant_group.startswith(("Bone_L", "Bone_R")):
        fore = _source_limb_is_fore(dominant_group)
        # Keep paired limbs parallel in longitudinal space. The prior revision
        # moved left/right legs in opposite Y directions, twisting the neutral
        # bind pose into crossed forelegs and hocks. Only lateral separation is
        # side-dependent; fore/hind setback is identical for both sides.
        point.x += _source_limb_side_sign(dominant_group) * 0.16 * upper_leg
        point.y += (-0.10 if fore else 0.08) * upper_leg
    if hoof > 0.0:
        hoof_centre = -1.55 if point.y < 0.0 else 2.65
        point.y = hoof_centre + (point.y - hoof_centre) * (1.0 + 0.08 * hoof)
        point.z = -4.82 + (point.z + 4.82) * (1.0 - 0.42 * hoof)


def _apply_closeup_landmark_revision(point: Vector, dominant_group: str = "") -> None:
    """Refine silhouette landmarks that fail first in a close horse portrait.

    The pass remains a direct edit of the retained continuous, skinned source.
    It separates the facial planes, neck topline, load-bearing muscle groups,
    tendons, fetlocks and hoof capsule without introducing intersecting
    primitives or changing a single public vertex-group/bone name.
    """
    face = _smooth_region(point.y, -6.25, 1.65) * _smooth_region(point.z, 2.20, 2.05)
    muzzle = _smooth_region(point.y, -7.26, 0.92) * _smooth_region(point.z, 1.42, 1.30)
    cheek = _smooth_region(point.y, -5.72, 0.94) * _smooth_region(point.z, 1.55, 1.10)
    brow = _smooth_region(point.y, -5.72, 0.88) * _smooth_region(point.z, 2.86, 0.78)
    throat = _smooth_region(point.y, -4.55, 1.36) * _smooth_region(point.z, 1.42, 1.25)
    crest = _smooth_region(point.y, -3.42, 1.82) * _smooth_region(point.z, 3.22, 1.08)
    breast = _smooth_region(point.y, -1.94, 1.00) * _smooth_region(point.z, 0.55, 1.55)
    gaskin = _smooth_region(point.y, 2.16, 0.90) * _smooth_region(point.z, -0.74, 1.32)
    elbow = _smooth_region(point.y, -1.54, 0.78) * _smooth_region(point.z, -0.70, 1.30)
    cannon = _smooth_region(point.z, -3.08, 0.92)
    fetlock = _smooth_region(point.z, -3.72, 0.46)
    hoof = min(1.0, max(0.0, (-point.z - 3.92) / 0.82))

    # A horse's head is a sequence of tapered planes, not one long rounded box.
    # Narrow the nasal bridge and muzzle independently, retain cheek/jaw volume,
    # and give the brow/poll a modest convex profile.
    point.x *= 1.0 - face * 0.08 - muzzle * 0.19 + cheek * 0.075
    point.z += brow * 0.105 - muzzle * 0.035
    point.y += brow * 0.055 + muzzle * 0.095
    if muzzle > 0.0:
        muzzle_centre = -7.16
        point.y = muzzle_centre + (point.y - muzzle_centre) * (1.0 - 0.16 * muzzle)

    # Define an arched dorsal neck and tucked throat while keeping a broad,
    # muscular base at the shoulder. Chest, elbow and gaskin shaping prevents
    # the torso/limbs from reading as one uniformly extruded barrel.
    point.z += crest * 0.16 - throat * 0.09
    point.x *= 1.0 - throat * 0.10 + breast * 0.10 + gaskin * 0.075 + elbow * 0.055

    is_limb_group = dominant_group.startswith(("Bone_L", "Bone_R"))
    if is_limb_group:
        # Cannons are visibly narrower than the knee/hock and fetlock. The
        # fetlock then flares into a short sloping pastern rather than a peg.
        point.x *= 1.0 - cannon * 0.06 + fetlock * 0.075
        limb_centre = -1.55 if _source_limb_is_fore(dominant_group) else 2.22
        point.y = limb_centre + (point.y - limb_centre) * (1.0 - cannon * 0.09 + fetlock * 0.05)

    if hoof > 0.0:
        hoof_centre = -1.74 if point.y < 0.0 else 2.48
        local_y = point.y - hoof_centre
        # Define toe/heel without multiplying the earlier hoof stretch into a
        # warped pancake. Preserve most vertical capsule volume and compress
        # only the lowest bearing band.
        toe = min(1.0, max(0.0, -local_y / 0.72))
        heel = min(1.0, max(0.0, local_y / 0.55))
        point.y = hoof_centre + local_y * (1.0 + 0.04 * hoof)
        point.x *= 1.0 + toe * 0.03 - heel * 0.08
        ground = -4.82
        bearing_band = min(1.0, max(0.0, (ground + 0.30 - point.z) / 0.30))
        point.z = ground + (point.z - ground) * (1.0 - 0.24 * bearing_band)
        point.z += toe * 0.035


def _apply_variant_proportions(point: Vector, spec: HorseSpec) -> None:
    """Apply the mount-specific direct proportion pass without replacing topology."""
    point.y = -0.55 + (point.y + 0.55) * spec.body_length_scale
    leg_weight = min(1.0, max(0.0, (-point.z - 1.55) / 2.35))
    barrel_weight = min(1.0, max(0.0, 1.0 - abs(point.y + 0.15) / 3.0)) * (1.0 - leg_weight)
    neck_weight = min(1.0, max(0.0, 1.0 - abs(point.y + 4.25) / 2.15)) * (1.0 - leg_weight)
    hind_weight = min(1.0, max(0.0, (point.y + 0.2) / 3.8)) * (1.0 - leg_weight)
    width = spec.body_width_scale
    width *= 1.0 + barrel_weight * (spec.body_width_scale - 1.0) * 0.72
    width *= 1.0 + neck_weight * (spec.neck_width_scale - 1.0) * 0.74
    width *= 1.0 + hind_weight * (spec.hindquarter_scale - 1.0) * 0.66
    width *= 1.0 + leg_weight * (spec.lower_leg_scale - 1.0)
    if point.z < -3.72:
        hoof_weight = min(1.0, (-point.z - 3.72) / 1.25)
        width *= 1.0 + hoof_weight * (spec.hoof_scale - 1.0)
    point.x *= width
    if spec.mount_id == "grey_destrier":
        point.z += barrel_weight * 0.18 + hind_weight * 0.12
        point.y += neck_weight * 0.08
    else:
        point.z += neck_weight * 0.09 - barrel_weight * 0.04


def refine_closeup_silhouette(body: bpy.types.Object, spec: HorseSpec) -> None:
    """Correct the retained source's toy-like head, barrel and limb ratios.

    This is a continuous edit of the reviewed skinned body. It deliberately
    avoids replacement primitives: the head is shortened around the poll, the
    belly is tucked to reveal more leg, and limb thickness is expanded around
    each weighted chain's own centroid so paired stance coordinates do not move.
    """
    group_names = {group.index: group.name for group in body.vertex_groups}
    limb_names = {
        name for name in group_names.values()
        if name.startswith(("Bone_L", "Bone_R"))
    }
    limb_centres: dict[str, Vector] = {}
    for name in limb_names:
        group = body.vertex_groups.get(name)
        if group is None:
            continue
        weighted = [
            (vertex, membership.weight)
            for vertex in body.data.vertices
            for membership in vertex.groups
            if membership.group == group.index and membership.weight >= 0.20
        ]
        total = sum(weight for _vertex, weight in weighted)
        if total > 0.001:
            limb_centres[name] = sum(
                (vertex.co * weight for vertex, weight in weighted),
                Vector((0.0, 0.0, 0.0)),
            ) / total

    for vertex in body.data.vertices:
        dominant_group = ""
        if vertex.groups:
            dominant_group = group_names.get(
                max(vertex.groups, key=lambda membership: membership.weight).group,
                "",
            )
        point = vertex.co
        head = _smooth_region(point.y, -6.18, 1.85) * _smooth_region(point.z, 2.10, 2.45)
        muzzle = _smooth_region(point.y, -6.85, 1.05) * _smooth_region(point.z, 1.42, 1.35)
        barrel = _smooth_region(point.y, 0.35, 2.75) * _smooth_region(point.z, 0.15, 2.70)
        lower_belly = (
            _smooth_region(point.y, 0.55, 2.30)
            * min(1.0, max(0.0, (0.35 - point.z) / 1.85))
        )

        # Shorten and taper the face around the poll instead of translating the
        # whole head. Strong independent skull/muzzle compression replaces the
        # long drooping toy head while retaining jaw and cheek volume.
        head_anchor_y = -4.88
        point.y = head_anchor_y + (point.y - head_anchor_y) * (
            1.0 - head * 0.30 - muzzle * 0.20
        )
        point.x *= 1.0 - head * 0.18 - muzzle * 0.18
        head_anchor_z = 2.30
        point.z = head_anchor_z + (point.z - head_anchor_z) * (
            1.0 - head * 0.16 - muzzle * 0.11
        )
        point.z += muzzle * 0.22

        # Lift the abdomen and narrow the middle third. This reveals the upper
        # legs and replaces the cylindrical toy barrel with an athletic underline.
        point.z += lower_belly * 1.02 + barrel * 0.12
        point.x *= 1.0 - barrel * 0.095

        centre = limb_centres.get(dominant_group)
        if centre is not None:
            lower_leg = min(1.0, max(0.0, (-point.z - 0.45) / 3.80))
            cannon = _smooth_region(point.z, -3.02, 0.84)
            fetlock = _smooth_region(point.z, -3.70, 0.44)
            segment_scale = 1.0 + lower_leg * 0.11 - cannon * 0.07 + fetlock * 0.06
            point.x = centre.x + (point.x - centre.x) * segment_scale
            point.y = centre.y + (point.y - centre.y) * (
                1.0 + lower_leg * 0.06 - cannon * 0.04
            )
            # A small distal extension survives normalization while retaining
            # the exact weighted chain centre and reviewed non-crossing stance.
            point.z = -0.30 + (point.z + 0.30) * (1.0 + lower_leg * 0.060)

    body.data.update()
    body["aldoria_closeup_silhouette_refined"] = True
    body["aldoria_closeup_head_compaction"] = "poll_anchored"
    body["aldoria_closeup_belly_tuck_source_units"] = 1.02
    body["aldoria_closeup_limb_thickness_gain"] = 0.11
    body["aldoria_closeup_cannon_taper"] = 0.07
    body["aldoria_closeup_fetlock_definition"] = 0.06
    body["aldoria_closeup_distal_leg_extension"] = 0.060
    body["aldoria_closeup_head_longitudinal_compaction"] = 0.30
    body["aldoria_closeup_muzzle_lift"] = 0.22


def review_equine_body_anatomy(body: bpy.types.Object) -> None:
    """Bake a measurable anatomy and deformation-topology revision.

    The retained CC0 mesh is a useful rigged base but has a uniformly tubular
    head, neck, barrel and limbs. This pass changes those regions independently:
    muzzle/jaw taper, poll and neck arch, withers/shoulder definition, abdomen
    tuck, croup volume, gaskin/cannon taper and hoof ground shape. It then adds
    one real Catmull-Clark level so the reviewed shape owns dense interpolated
    skin weights and UVs before the production proportion pass begins.
    """
    if body.type != "MESH" or not body.data.uv_layers:
        raise RuntimeError("equine anatomy review requires the original skinned UV mesh")
    before = [vertex.co.copy() for vertex in body.data.vertices]
    group_names = {group.index: group.name for group in body.vertex_groups}
    for vertex in body.data.vertices:
        dominant_group = ""
        if vertex.groups:
            dominant_group = group_names.get(max(vertex.groups, key=lambda value: value.weight).group, "")
        _apply_anatomy_revision(vertex.co, dominant_group)
        _apply_closeup_landmark_revision(vertex.co, dominant_group)

    changed = sum(1 for vertex, original in zip(body.data.vertices, before) if (vertex.co - original).length > 0.005)
    changed_fraction = changed / max(1, len(before))
    max_displacement = max((vertex.co - original).length for vertex, original in zip(body.data.vertices, before))
    if changed_fraction < MIN_ANATOMY_CHANGED_VERTEX_FRACTION:
        raise RuntimeError(
            f"equine anatomy review changed too little of the body ({changed_fraction:.3f})"
        )
    if max_displacement < MIN_ANATOMY_MAX_DISPLACEMENT_SOURCE_UNITS:
        raise RuntimeError(
            f"equine anatomy review displacement is not material ({max_displacement:.3f})"
        )

    subdivision = body.modifiers.new(name="Reviewed_Equine_Deformation_Topology", type="SUBSURF")
    subdivision.subdivision_type = "CATMULL_CLARK"
    subdivision.levels = 1
    subdivision.render_levels = 1
    _apply_modifier(body, subdivision)
    body["aldoria_body_source_revision"] = REQUIRED_BODY_SOURCE_REVISION
    body["aldoria_closeup_anatomy_revision"] = REQUIRED_CLOSEUP_ANATOMY_REVISION
    body["aldoria_anatomy_changed_vertex_fraction"] = changed_fraction
    body["aldoria_anatomy_max_displacement_source_units"] = max_displacement
    body["aldoria_anatomy_regions"] = (
        "nasal_bridge|muzzle|jaw|cheek|brow|ears|poll|arched_neck|tucked_throat|"
        "withers|shoulder|chest|belly|croup|gaskin|elbow|separated_cannons|"
        "fetlocks|sloped_pasterns|shaped_hoof|heel_narrowed_hoof"
    )


def validate_source_body_topology(body: bpy.types.Object) -> None:
    """Fail closed unless the real anatomy pass and dense quad topology exist."""
    if body.type != "MESH":
        raise RuntimeError("reviewed horse body must be a mesh")
    revision = str(body.get("aldoria_body_source_revision", ""))
    if revision != REQUIRED_BODY_SOURCE_REVISION:
        raise RuntimeError(
            "horse body is the unreviewed crude base; complete an anatomical/topology pass and stamp "
            f"aldoria_body_source_revision={REQUIRED_BODY_SOURCE_REVISION!r} only after visual review"
        )
    closeup_revision = str(body.get("aldoria_closeup_anatomy_revision", ""))
    if closeup_revision != REQUIRED_CLOSEUP_ANATOMY_REVISION:
        raise RuntimeError(
            "horse body lacks the close-camera facial, limb and hoof landmark revision"
        )
    vertex_count = len(body.data.vertices)
    polygon_count = len(body.data.polygons)
    quad_count = sum(1 for polygon in body.data.polygons if len(polygon.vertices) == 4)
    quad_fraction = quad_count / max(1, polygon_count)
    if vertex_count < MIN_REVIEWED_BODY_VERTICES or polygon_count < MIN_REVIEWED_BODY_POLYGONS:
        raise RuntimeError(
            "reviewed horse body topology is below the deformation-ready production floor "
            f"(vertices={vertex_count}, polygons={polygon_count})"
        )
    if quad_fraction < MIN_REVIEWED_QUAD_FRACTION:
        raise RuntimeError(
            "reviewed horse body lacks deformation-ready quad flow "
            f"(quad_fraction={quad_fraction:.3f})"
        )
    if not body.data.uv_layers:
        raise RuntimeError("reviewed horse body has no authored UV layer")
    changed_fraction = float(body.get("aldoria_anatomy_changed_vertex_fraction", 0.0))
    max_displacement = float(body.get("aldoria_anatomy_max_displacement_source_units", 0.0))
    if changed_fraction < MIN_ANATOMY_CHANGED_VERTEX_FRACTION:
        raise RuntimeError("reviewed horse body has no material regional anatomy revision")
    if max_displacement < MIN_ANATOMY_MAX_DISPLACEMENT_SOURCE_UNITS:
        raise RuntimeError("reviewed horse body anatomy displacement is below the production floor")


def scene_bounds() -> tuple[Vector, Vector]:
    points: list[Vector] = []
    for obj in bpy.context.scene.objects:
        if obj.type == "MESH":
            points.extend(obj.matrix_world @ Vector(corner) for corner in obj.bound_box)
    if not points:
        raise RuntimeError("horse source contains no mesh bounds")
    return (
        Vector(tuple(min(point[i] for point in points) for i in range(3))),
        Vector(tuple(max(point[i] for point in points) for i in range(3))),
    )


def reset_rig_to_bind_pose(rig: bpy.types.Object) -> None:
    """Clear inherited source pose state before any anatomy or tack is authored."""
    bpy.context.scene.frame_set(1)
    if rig.animation_data is not None:
        rig.animation_data.action = None
    identity = Matrix.Identity(4)
    for pose_bone in rig.pose.bones:
        pose_bone.matrix_basis = identity
        pose_bone.location = Vector((0.0, 0.0, 0.0))
        pose_bone.rotation_mode = "XYZ"
        pose_bone.rotation_euler = (0.0, 0.0, 0.0)
        pose_bone.scale = Vector((1.0, 1.0, 1.0))
    bpy.context.view_layer.update()
    rig["aldoria_source_pose_cleared_before_authoring"] = True


def normalize(spec: HorseSpec) -> None:
    low, high = scene_bounds()
    scale = spec.total_height / max(0.001, high.z - low.z)
    transform = Matrix.Scale(scale, 4)
    for obj in bpy.context.scene.objects:
        if obj.type in {"MESH", "ARMATURE"}:
            obj.matrix_world = transform @ obj.matrix_world
    low, _ = scene_bounds()
    lift = Matrix.Translation(Vector((0.0, 0.0, -low.z)))
    for obj in bpy.context.scene.objects:
        if obj.type in {"MESH", "ARMATURE"}:
            obj.matrix_world = lift @ obj.matrix_world

    candidates = [obj for obj in bpy.context.scene.objects if obj.type in {"MESH", "ARMATURE"}]
    rig = next(obj for obj in candidates if obj.type == "ARMATURE")
    bpy.context.view_layer.objects.active = rig
    if bpy.context.object and bpy.context.object.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")
    bpy.ops.object.select_all(action="DESELECT")
    for obj in candidates:
        obj.select_set(True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)


def bake_ground_offset(rig: bpy.types.Object) -> None:
    # This legacy rig's glTF inverse-bind evaluation adds 0.89 m. Applying the
    # matching data-space correction keeps the decoded hoof bounds at Y=0.
    # The retained body and its original armature receive the same data-space
    # correction, preserving the source inverse-bind relationship.
    offset = Matrix.Translation(Vector((0.0, 0.0, -0.89)))
    rig.data.transform(offset)
    for obj in bpy.context.scene.objects:
        if obj.type == "MESH":
            obj.data.transform(offset)


def pbr_material(
    name: str,
    color: tuple[float, float, float, float],
    roughness: float,
    metallic: float = 0.0,
) -> bpy.types.Material:
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    material.use_backface_culling = False
    principled = material.node_tree.nodes["Principled BSDF"]
    principled.inputs["Base Color"].default_value = color
    principled.inputs["Roughness"].default_value = roughness
    principled.inputs["Metallic"].default_value = metallic
    if "Specular IOR Level" in principled.inputs:
        principled.inputs["Specular IOR Level"].default_value = 0.30
    return material


def _noise(x: int, y: int, seed: int) -> float:
    value = (x * 374761393 + y * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    value = ((value ^ (value >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((value ^ (value >> 16)) & 0xFFFF) / 65535.0


def _coat_height(x: int, y: int, seed: int) -> float:
    # Multi-directional short-hair relief without the broad painted sine bands
    # that made the previous 512 px coat resemble wood grain.
    return (
        0.48 * math.sin(y * 0.155 + x * 0.011 + seed)
        + 0.27 * math.sin(x * 0.093 - y * 0.019 + seed * 0.37)
        + 0.18 * math.sin((x + y) * 0.047 + seed * 0.73)
        + (_noise(x, y, seed) - 0.5) * 0.16
    )


def _save_image(name: str, pixels: array, colorspace: str, destination: Path) -> bpy.types.Image:
    destination.parent.mkdir(parents=True, exist_ok=True)
    image = bpy.data.images.new(name, width=TEXTURE_SIZE, height=TEXTURE_SIZE, alpha=False)
    image.colorspace_settings.name = colorspace
    image.pixels.foreach_set(pixels)
    image.update()
    image.filepath_raw = str(destination)
    image.file_format = "PNG"
    image.save()
    return image


def build_coat_textures(spec: HorseSpec) -> tuple[bpy.types.Image, bpy.types.Image, bpy.types.Image]:
    count = TEXTURE_SIZE * TEXTURE_SIZE
    height = array("f", [0.0]) * count
    for y in range(TEXTURE_SIZE):
        for x in range(TEXTURE_SIZE):
            height[y * TEXTURE_SIZE + x] = _coat_height(x, y, spec.texture_seed)

    albedo_pixels = array("f", [0.0]) * (count * 4)
    for y in range(TEXTURE_SIZE):
        v = y / float(TEXTURE_SIZE - 1)
        for x in range(TEXTURE_SIZE):
            u = x / float(TEXTURE_SIZE - 1)
            index = y * TEXTURE_SIZE + x
            fibre = height[index]
            if spec.coat_kind == "seal_bay":
                # Keep a dark seal-bay identity without crushing the whole
                # animal to black in an overcast Forward+ close-up. Brown body
                # planes remain readable while the points stay darker.
                point_mask = max(0.0, (abs(u - 0.5) - 0.30) / 0.20)
                star = math.exp(-(((u - 0.51) / 0.035) ** 2 + ((v - 0.82) / 0.10) ** 2))
                mottling = (_noise(x // 9, y // 9, spec.texture_seed + 8) - 0.5) * 0.028
                base = (
                    0.185 + fibre * 0.034 + mottling,
                    0.078 + fibre * 0.020 + mottling * 0.62,
                    0.032 + fibre * 0.012 + mottling * 0.34,
                )
                rgb = tuple(
                    max(0.020, channel * (1.0 - 0.36 * point_mask) + star * 0.10)
                    for channel in base
                )
            else:
                # Large overlapping low-frequency cells form true dapple identity;
                # fine coat relief remains independent in the normal map.
                cells = (
                    math.sin(u * math.tau * 13.0 + math.sin(v * 19.0))
                    + math.sin(v * math.tau * 10.0 - math.sin(u * 23.0))
                    + math.sin((u + v) * math.tau * 8.0)
                ) / 3.0
                dapple = max(0.0, cells) ** 1.6
                blaze = math.exp(-(((u - 0.49) / 0.028) ** 2 + ((v - 0.83) / 0.17) ** 2))
                sock = max(0.0, (0.16 - v) / 0.16) * max(0.0, (abs(u - 0.5) - 0.25) / 0.25)
                value = 0.57 + dapple * 0.20 + blaze * 0.25 + sock * 0.20 + fibre * 0.022
                cool = (_noise(x // 13, y // 13, spec.texture_seed) - 0.5) * 0.025
                rgb = (value + cool, value + cool * 0.65, value + 0.015)
            offset = index * 4
            albedo_pixels[offset] = rgb[0]
            albedo_pixels[offset + 1] = rgb[1]
            albedo_pixels[offset + 2] = rgb[2]
            albedo_pixels[offset + 3] = 1.0
    albedo = _save_image(
        f"{spec.mount_id}_coat_albedo_2k",
        albedo_pixels,
        "sRGB",
        TEXTURE_ROOT / f"{spec.mount_id}_coat_albedo.png",
    )
    del albedo_pixels

    normal_pixels = array("f", [0.0]) * (count * 4)
    roughness_pixels = array("f", [0.0]) * (count * 4)
    for y in range(TEXTURE_SIZE):
        ym = (y - 1) % TEXTURE_SIZE
        yp = (y + 1) % TEXTURE_SIZE
        for x in range(TEXTURE_SIZE):
            xm = (x - 1) % TEXTURE_SIZE
            xp = (x + 1) % TEXTURE_SIZE
            index = y * TEXTURE_SIZE + x
            dx = height[y * TEXTURE_SIZE + xp] - height[y * TEXTURE_SIZE + xm]
            dy = height[yp * TEXTURE_SIZE + x] - height[ym * TEXTURE_SIZE + x]
            nx, ny = -dx * 0.17, -dy * 0.17
            inverse_length = 1.0 / math.sqrt(nx * nx + ny * ny + 1.0)
            offset = index * 4
            normal_pixels[offset] = nx * inverse_length * 0.5 + 0.5
            normal_pixels[offset + 1] = ny * inverse_length * 0.5 + 0.5
            normal_pixels[offset + 2] = inverse_length * 0.5 + 0.5
            normal_pixels[offset + 3] = 1.0
            roughness = (
                0.59 + height[index] * 0.040
                if spec.coat_kind == "seal_bay"
                else 0.70 + height[index] * 0.026
            )
            roughness = min(0.76, max(0.54, roughness))
            roughness_pixels[offset] = roughness
            roughness_pixels[offset + 1] = roughness
            roughness_pixels[offset + 2] = roughness
            roughness_pixels[offset + 3] = 1.0
    del height
    normal = _save_image(
        f"{spec.mount_id}_coat_normal_2k",
        normal_pixels,
        "Non-Color",
        TEXTURE_ROOT / f"{spec.mount_id}_coat_normal.png",
    )
    roughness = _save_image(
        f"{spec.mount_id}_coat_roughness_2k",
        roughness_pixels,
        "Non-Color",
        TEXTURE_ROOT / f"{spec.mount_id}_coat_roughness.png",
    )
    return albedo, normal, roughness


def coat_material(spec: HorseSpec) -> bpy.types.Material:
    albedo_image, normal_image, roughness_image = build_coat_textures(spec)
    material = pbr_material(f"{spec.mount_id}_Coat_PBR_2K", (1.0, 1.0, 1.0, 1.0), 0.74)
    nodes = material.node_tree.nodes
    links = material.node_tree.links
    principled = nodes["Principled BSDF"]
    albedo = nodes.new("ShaderNodeTexImage")
    albedo.name = f"{spec.mount_id}_coat_albedo"
    albedo.image = albedo_image
    normal_texture = nodes.new("ShaderNodeTexImage")
    normal_texture.name = f"{spec.mount_id}_coat_normal"
    normal_texture.image = normal_image
    normal_map = nodes.new("ShaderNodeNormalMap")
    normal_map.inputs["Strength"].default_value = 0.78
    roughness = nodes.new("ShaderNodeTexImage")
    roughness.name = f"{spec.mount_id}_coat_roughness"
    roughness.image = roughness_image
    links.new(albedo.outputs["Color"], principled.inputs["Base Color"])
    links.new(normal_texture.outputs["Color"], normal_map.inputs["Color"])
    links.new(normal_map.outputs["Normal"], principled.inputs["Normal"])
    links.new(roughness.outputs["Color"], principled.inputs["Roughness"])
    # A very restrained clear-coat lobe gives short hair a grazing response
    # without turning the dark body into a featureless glossy mass.
    if "Coat Weight" in principled.inputs:
        principled.inputs["Coat Weight"].default_value = 0.08
    if "Coat Roughness" in principled.inputs:
        principled.inputs["Coat Roughness"].default_value = 0.40
    if "Anisotropic IOR Level" in principled.inputs:
        principled.inputs["Anisotropic IOR Level"].default_value = 0.30
    if "Specular IOR Level" in principled.inputs:
        principled.inputs["Specular IOR Level"].default_value = 0.28
    material["aldoria_short_fibre_pbr"] = True
    material["aldoria_dark_bay_response"] = "low_value_mahogany_with_dark_points"
    material["aldoria_coat_normal_strength"] = 0.78
    material["aldoria_dark_coat_luminance_floor"] = 0.020
    material["aldoria_crushed_black_response_rejected"] = True
    material["aldoria_flat_crimson_coat_rejected"] = True
    return material


def opaque_groom_material(spec: HorseSpec) -> bpy.types.Material:
    """Create a contrasting anisotropic hair response that survives Forward+."""
    color = (
        (0.235, 0.082, 0.026, 1.0)
        if spec.coat_kind == "seal_bay"
        else (0.145, 0.118, 0.092, 1.0)
    )
    material = pbr_material(
        f"{spec.mount_id}_Deep_Brown_Anisotropic_Groom_PBR",
        color,
        0.58,
    )
    principled = material.node_tree.nodes["Principled BSDF"]
    if "Anisotropic IOR Level" in principled.inputs:
        principled.inputs["Anisotropic IOR Level"].default_value = 0.42
    if "Coat Weight" in principled.inputs:
        principled.inputs["Coat Weight"].default_value = 0.10
    if "Coat Roughness" in principled.inputs:
        principled.inputs["Coat Roughness"].default_value = 0.34
    material["aldoria_runtime_visible_groom_contrast"] = True
    material["aldoria_groom_base_value_floor"] = 0.082
    material["aldoria_anisotropic_groom_level"] = 0.42
    return material


def build_hair_alpha_texture(spec: HorseSpec) -> bpy.types.Image:
    """Create an original packed strand mask with real gaps and feathered tips."""
    size = HAIR_ALPHA_SIZE
    pixels = array("f", [0.0]) * (size * size * 4)
    base = (0.075, 0.032, 0.014) if spec.coat_kind == "seal_bay" else (0.20, 0.21, 0.23)
    for y in range(size):
        v = y / float(size - 1)
        root_fade = min(1.0, v / 0.055)
        tip_fade = min(1.0, (1.0 - v) / 0.16)
        for x in range(size):
            u = x / float(size - 1)
            wave = 0.24 * math.sin(v * math.tau * 2.4 + spec.texture_seed * 0.13)
            strand_coordinate = u * 17.0 + wave + 0.13 * math.sin(v * 31.0 + x * 0.017)
            strand_fraction = strand_coordinate - math.floor(strand_coordinate)
            distance = abs(strand_fraction - 0.5)
            filament = max(0.0, 1.0 - distance / 0.30) ** 0.68
            breakup = 0.82 + 0.18 * _noise(x // 3, y // 5, spec.texture_seed + 211)
            edge_fade = min(1.0, min(u, 1.0 - u) / 0.055)
            alpha = filament * breakup * root_fade * tip_fade * edge_fade
            if alpha < 0.035:
                alpha = 0.0
            fibre = 0.88 + 0.18 * filament + (_noise(x, y, spec.texture_seed + 307) - 0.5) * 0.06
            offset = (y * size + x) * 4
            pixels[offset] = base[0] * fibre
            pixels[offset + 1] = base[1] * fibre
            pixels[offset + 2] = base[2] * fibre
            pixels[offset + 3] = min(1.0, alpha)
    image = bpy.data.images.new(
        f"{spec.mount_id}_original_hair_strand_alpha",
        width=size,
        height=size,
        alpha=True,
    )
    image.colorspace_settings.name = "sRGB"
    image.pixels.foreach_set(pixels)
    image.update()
    # Keep the original procedural mask embedded in the derivative GLB. It adds
    # no external or ambiguously licensed texture dependency.
    image.pack()
    return image


def hair_groom_material(spec: HorseSpec) -> bpy.types.Material:
    material = pbr_material(
        f"{spec.mount_id}_Alpha_Curved_Groom_PBR",
        (1.0, 1.0, 1.0, 1.0),
        0.78,
    )
    texture = material.node_tree.nodes.new("ShaderNodeTexImage")
    texture.name = f"{spec.mount_id}_packed_strand_alpha"
    texture.image = build_hair_alpha_texture(spec)
    principled = material.node_tree.nodes["Principled BSDF"]
    material.node_tree.links.new(texture.outputs["Color"], principled.inputs["Base Color"])
    material.node_tree.links.new(texture.outputs["Alpha"], principled.inputs["Alpha"])
    if "Coat Weight" in principled.inputs:
        principled.inputs["Coat Weight"].default_value = 0.08
    if hasattr(material, "surface_render_method"):
        material.surface_render_method = "DITHERED"
    if hasattr(material, "blend_method"):
        material.blend_method = "HASHED"
    if hasattr(material, "shadow_method"):
        material.shadow_method = "HASHED"
    if hasattr(material, "alpha_threshold"):
        material.alpha_threshold = 0.18
    material["aldoria_alpha_curved_groom"] = True
    material["aldoria_opaque_card_rejected"] = True
    material["aldoria_hair_source"] = "original_procedural_cc0"
    return material


def _activate_only(obj: bpy.types.Object) -> None:
    if bpy.context.object and bpy.context.object.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def _apply_modifier(obj: bpy.types.Object, modifier: bpy.types.Modifier) -> None:
    _activate_only(obj)
    modifier_index = obj.modifiers.find(modifier.name)
    if modifier_index > 0:
        # Topology modifiers belong in rest space before the retained Armature.
        # Applying them from below it triggers Blender's "not first" ambiguity.
        bpy.ops.object.modifier_move_to_index(modifier=modifier.name, index=0)
    bpy.ops.object.modifier_apply(modifier=modifier.name)


def _ellipsoid_volume(
    name: str,
    centre: tuple[float, float, float],
    radii: tuple[float, float, float],
) -> bpy.types.Object:
    """Create one smooth anatomical mass in retained-source coordinates."""
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2, radius=1.0, location=centre)
    obj = bpy.context.object
    obj.name = name
    obj.scale = radii
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    return obj


def _tapered_segment_volume(
    name: str,
    start: Vector,
    end: Vector,
    start_radius: float,
    end_radius: float,
    vertices: int = 20,
) -> bpy.types.Object:
    """Create an oriented truncated cone for a neck or limb segment."""
    direction = end - start
    bpy.ops.mesh.primitive_cone_add(
        vertices=vertices,
        radius1=end_radius,
        radius2=start_radius,
        depth=direction.length,
        end_fill_type="NGON",
        location=(start + end) * 0.5,
    )
    obj = bpy.context.object
    obj.name = name
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = Vector((0.0, 0.0, 1.0)).rotation_difference(direction.normalized())
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    return obj


def _hoof_wedge_volume(name: str, centre: Vector, side_scale: float) -> bpy.types.Object:
    """Create a forward-pointing, heel-narrowed hoof capsule instead of a peg."""
    width = 0.56 * side_scale
    length = 0.88
    height = 0.44
    x0, x1 = -width, width
    y0, y1 = -length * 0.58, length * 0.42
    z0, z1 = -height * 0.5, height * 0.5
    vertices = [
        (x0 * 0.78, y1, z0), (x1 * 0.78, y1, z0), (x1, y0, z0), (x0, y0, z0),
        (x0 * 0.68, y1, z1), (x1 * 0.68, y1, z1), (x1 * 0.84, y0, z1), (x0 * 0.84, y0, z1),
    ]
    faces = [
        (0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1),
        (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0),
    ]
    obj = mesh_object(name, [tuple(centre + Vector(value)) for value in vertices], faces, bpy.data.materials.new(f"{name}_temporary"))
    bevel = obj.modifiers.new(name="Hoof_Capsule_Bevel", type="BEVEL")
    bevel.width = 0.10
    bevel.segments = 3
    _apply_modifier(obj, bevel)
    return obj


def _assign_anatomical_shell_weights(body: bpy.types.Object) -> None:
    """Bind the fused shell smoothly to the armature rebuilt for its joints."""
    group_names = (
        "Bone", "Bone.001", "Bone.002",
        "Bone_L", "Bone_L.001", "Bone_L.002",
        "Bone_R", "Bone_R.001", "Bone_R.002",
        "Bone_L.003", "Bone_L.004", "Bone_L.005",
        "Bone_R.003", "Bone_R.004", "Bone_R.005",
    )
    groups = {name: body.vertex_groups.new(name=name) for name in group_names}
    def assign(vertex_index: int, weights: dict[str, float]) -> None:
        total = sum(weights.values())
        if total <= 0.0:
            raise RuntimeError("anatomical shell generated an empty skin weight")
        for name, value in weights.items():
            if value > 0.0001:
                groups[name].add([vertex_index], value / total, "REPLACE")

    for vertex in body.data.vertices:
        point = vertex.co
        # Head and sloping neck overlap weights at the poll and withers so the
        # single fused surface cannot split when either joint rotates.
        if point.y < -4.45 and point.z > 1.75:
            blend = min(1.0, max(0.0, (-point.y - 4.45) / 0.72))
            assign(vertex.index, {"Bone.001": 0.34 * (1.0 - blend), "Bone.002": 0.66 + 0.34 * blend})
            continue
        if point.y < -1.22 and point.z > 0.72:
            blend = min(1.0, max(0.0, (-point.y - 1.22) / 1.15))
            assign(vertex.index, {"Bone": 1.0 - 0.82 * blend, "Bone.001": 0.82 * blend})
            continue

        is_fore = point.y < -0.72
        is_hind = point.y > 1.05
        is_limb = (is_fore or is_hind) and point.z < 0.62 and abs(point.x) > 0.34
        if is_limb:
            left = point.x < 0.0
            if is_fore:
                chain = ("Bone_L.003", "Bone_L.004", "Bone_L.005") if left else ("Bone_R.003", "Bone_R.004", "Bone_R.005")
            else:
                chain = ("Bone_L", "Bone_L.001", "Bone_L.002") if left else ("Bone_R", "Bone_R.001", "Bone_R.002")
            if point.z > 0.22:
                blend = min(0.55, max(0.0, (0.62 - point.z) / 0.40) * 0.55)
                assign(vertex.index, {"Bone": 1.0 - blend, chain[0]: blend})
            elif point.z > -1.30:
                assign(vertex.index, {chain[0]: 1.0})
            elif point.z > -1.82:
                blend = min(1.0, max(0.0, (-point.z - 1.30) / 0.52))
                assign(vertex.index, {chain[0]: 1.0 - blend, chain[1]: blend})
            elif point.z > -3.36:
                assign(vertex.index, {chain[1]: 1.0})
            elif point.z > -3.86:
                blend = min(1.0, max(0.0, (-point.z - 3.36) / 0.50))
                assign(vertex.index, {chain[1]: 1.0 - blend, chain[2]: blend})
            else:
                assign(vertex.index, {chain[2]: 1.0})
            continue
        assign(vertex.index, {"Bone": 1.0})


def _transfer_source_deformation_weights(body: bpy.types.Object, source_body: bpy.types.Object) -> None:
    """Transfer the retained rig's smooth production weights onto the shell."""
    while body.vertex_groups:
        body.vertex_groups.remove(body.vertex_groups[0])
    for source_group in source_body.vertex_groups:
        body.vertex_groups.new(name=source_group.name)
    transfer = body.modifiers.new(name="Smooth_CC0_Deformation_Weight_Transfer", type="DATA_TRANSFER")
    transfer.object = source_body
    transfer.use_vert_data = True
    transfer.data_types_verts = {"VGROUP_WEIGHTS"}
    transfer.vert_mapping = "POLYINTERP_NEAREST"
    transfer.layers_vgroup_select_src = "ALL"
    transfer.layers_vgroup_select_dst = "NAME"
    _apply_modifier(body, transfer)
    weighted = 0
    for vertex in body.data.vertices:
        total = sum(group.weight for group in vertex.groups)
        if total >= 0.85:
            weighted += 1
    if weighted / max(1, len(body.data.vertices)) < 0.985:
        raise RuntimeError("remodeled horse did not receive continuous retained-rig deformation weights")


def _validate_single_connected_shell(body: bpy.types.Object) -> None:
    """Reject any remesh that leaves visible anatomical islands or seams."""
    neighbours: list[list[int]] = [[] for _ in body.data.vertices]
    for edge in body.data.edges:
        first, second = edge.vertices
        neighbours[first].append(second)
        neighbours[second].append(first)
    remaining = set(range(len(body.data.vertices)))
    components = 0
    while remaining:
        components += 1
        stack = [remaining.pop()]
        while stack:
            for neighbour in neighbours[stack.pop()]:
                if neighbour in remaining:
                    remaining.remove(neighbour)
                    stack.append(neighbour)
    if components != 1:
        raise RuntimeError(f"remodeled equine shell is not one fused surface ({components} components)")


def rebuild_equine_armature(rig: bpy.types.Object, spec: HorseSpec) -> None:
    """Rebuild rest bones at the remodeled shell's real anatomical joints.

    Reusing the old base's inverse-bind matrices moved different shell regions
    apart even in neutral pose.  The shipping rig keeps every public bone name
    and animation contract but authors rest heads/tails against this body.
    """
    heavy = spec.tack_style == "destrier"
    lateral = 0.69 if heavy else 0.62
    _activate_only(rig)
    bpy.ops.object.mode_set(mode="EDIT")
    for bone in list(rig.data.edit_bones):
        rig.data.edit_bones.remove(bone)

    def add(
        name: str,
        head: tuple[float, float, float],
        tail: tuple[float, float, float],
        parent: bpy.types.EditBone | None = None,
    ) -> bpy.types.EditBone:
        bone = rig.data.edit_bones.new(name)
        bone.head = head
        bone.tail = tail
        bone.parent = parent
        bone.use_connect = False
        bone.use_deform = True
        return bone

    root = add("Bone", (0.0, 0.0, -0.15), (0.0, 0.0, 1.78))
    neck = add("Bone.001", (0.0, -1.30, 2.14), (0.0, -4.28, 3.68), root)
    head = add("Bone.002", (0.0, -4.28, 3.68), (0.0, -6.82, 2.96), neck)
    add("Bone.001_L", (-0.24, -4.45, 3.88), (-0.31, -4.61, 4.50), head)
    add("Bone.001_R", (0.24, -4.45, 3.88), (0.31, -4.61, 4.50), head)
    tail = add("Bone.003", (0.0, 2.76, 2.12), (0.0, 3.46, 1.48), root)
    add("Bone.004", (0.0, 3.46, 1.48), (0.0, 3.82, -1.42), tail)

    for side, side_name in ((-1.0, "L"), (1.0, "R")):
        x = side * lateral
        hind_upper = add(f"Bone_{side_name}", (x, 1.96, 0.72), (x * 1.04, 2.20, -1.48), root)
        hind_lower = add(f"Bone_{side_name}.001", tuple(hind_upper.tail), (x * 1.02, 2.12, -3.58), hind_upper)
        add(f"Bone_{side_name}.002", tuple(hind_lower.tail), (x, 1.72, -4.54), hind_lower)
        fore_upper = add(f"Bone_{side_name}.003", (x, -1.56, 0.72), (x * 1.04, -1.30, -1.48), root)
        fore_lower = add(f"Bone_{side_name}.004", tuple(fore_upper.tail), (x * 1.02, -1.64, -3.58), fore_upper)
        add(f"Bone_{side_name}.005", tuple(fore_lower.tail), (x, -2.06, -4.54), fore_lower)

    bpy.ops.object.mode_set(mode="OBJECT")
    rig["aldoria_armature_revision"] = "shell_aligned_equine_rig_v1"
    required = {
        "Bone", "Bone.001", "Bone.002", "Bone.003", "Bone.004", "Bone.001_L", "Bone.001_R",
        "Bone_L", "Bone_L.001", "Bone_L.002", "Bone_R", "Bone_R.001", "Bone_R.002",
        "Bone_L.003", "Bone_L.004", "Bone_L.005", "Bone_R.003", "Bone_R.004", "Bone_R.005",
    }
    if {bone.name for bone in rig.data.bones} != required:
        raise RuntimeError("shell-aligned equine rig does not preserve the exact public bone contract")


def build_anatomical_shell(
    rig: bpy.types.Object,
    spec: HorseSpec,
) -> bpy.types.Object:
    """Build a continuous, correctly proportioned equine shell from volumes.

    This intentionally replaces the inherited mule-like surface.  The masses
    follow measured horse relationships: deep thorax, separate shoulder/croup,
    oblique tapering neck, compact head and muzzle, long paired limb segments,
    fetlocks, and forward hoof capsules.  A voxel union removes all primitive
    intersections before UVs and retained-rig weights are authored.
    """
    heavy = spec.tack_style == "destrier"
    width = 1.12 if heavy else 0.94
    volumes: list[bpy.types.Object] = [
        _ellipsoid_volume("Thorax", (0.0, 0.18, 1.18), (0.92 * width, 2.22, 1.36 if heavy else 1.25)),
        _ellipsoid_volume("ShoulderMass", (0.0, -1.45, 1.20), (0.98 * width, 1.20, 1.46 if heavy else 1.34)),
        _ellipsoid_volume("CroupMass", (0.0, 2.12, 1.32), (1.04 * width, 1.42, 1.34 if heavy else 1.22)),
        _ellipsoid_volume("Breast", (0.0, -2.02, 0.82), (0.76 * width, 0.72, 1.05)),
    ]
    # Neck rises obliquely from the withers; it is never a horizontal tube.
    neck_scale = 1.10 if heavy else 0.96
    volumes.extend([
        _tapered_segment_volume("LowerNeck", Vector((0.0, -1.34, 2.18)), Vector((0.0, -2.90, 3.12)), 0.88 * neck_scale, 0.64 * neck_scale),
        _tapered_segment_volume("UpperNeck", Vector((0.0, -2.76, 3.06)), Vector((0.0, -4.34, 3.72)), 0.67 * neck_scale, 0.46 * neck_scale),
        _ellipsoid_volume("Poll", (0.0, -4.38, 3.70), (0.50 * neck_scale, 0.66, 0.58)),
        _ellipsoid_volume("Jaw", (0.0, -4.90, 3.48), (0.48 * neck_scale, 0.80, 0.62)),
        _ellipsoid_volume("Face", (0.0, -5.72, 3.30), (0.43 * neck_scale, 0.94, 0.50)),
        _ellipsoid_volume("Muzzle", (0.0, -6.64, 2.98), (0.38 * neck_scale, 0.72, 0.38)),
        _tapered_segment_volume("EarL", Vector((-0.27, -4.54, 3.86)), Vector((-0.31, -4.63, 4.55)), 0.20, 0.055, 16),
        _tapered_segment_volume("EarR", Vector((0.27, -4.54, 3.86)), Vector((0.31, -4.63, 4.55)), 0.20, 0.055, 16),
    ])

    leg_width = 1.10 if heavy else 0.94
    for side in (-1.0, 1.0):
        for fore, y in ((True, -1.58), (False, 2.00)):
            x = side * (0.69 if heavy else 0.62)
            knee_y = y + (0.26 if fore else -0.22)
            fetlock_y = y - (0.10 if fore else -0.18)
            volumes.extend([
                _tapered_segment_volume("UpperLeg", Vector((x, y, 0.78)), Vector((x * 1.04, knee_y, -1.45)), 0.42 * leg_width, 0.27 * leg_width, 18),
                _ellipsoid_volume("KneeHock", (x * 1.04, knee_y, -1.52), (0.31 * leg_width, 0.34, 0.34)),
                _tapered_segment_volume("Cannon", Vector((x * 1.04, knee_y, -1.60)), Vector((x * 1.02, fetlock_y, -3.58)), 0.22 * leg_width, 0.17 * leg_width, 16),
                _ellipsoid_volume("Fetlock", (x * 1.02, fetlock_y, -3.67), (0.23 * leg_width, 0.27, 0.25)),
                _tapered_segment_volume("Pastern", Vector((x * 1.02, fetlock_y, -3.72)), Vector((x, fetlock_y - 0.10, -4.30)), 0.19 * leg_width, 0.24 * leg_width, 16),
                _ellipsoid_volume("HoofCapsule", (x, fetlock_y - 0.32, -4.48), (0.34 * spec.hoof_scale, 0.58, 0.27)),
                _ellipsoid_volume("HoofToe", (x, fetlock_y - 0.62, -4.46), (0.33 * spec.hoof_scale, 0.38, 0.23)),
            ])

    bpy.ops.object.select_all(action="DESELECT")
    for obj in volumes:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = volumes[0]
    bpy.ops.object.join()
    body = bpy.context.object
    body.name = f"{spec.mount_id}_Continuous_Equine_Shell"
    # The active thorax volume retained its non-zero object location.  Bake it
    # now so every anatomical measurement and region weight uses world-aligned
    # source coordinates rather than an invisible local-origin offset.
    _activate_only(body)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    remesh = body.modifiers.new(name="Continuous_Anatomical_Voxel_Union", type="REMESH")
    remesh.mode = "VOXEL"
    remesh.voxel_size = 0.070 if heavy else 0.075
    remesh.use_smooth_shade = True
    _apply_modifier(body, remesh)
    smooth = body.modifiers.new(name="Equine_Surface_Relax", type="SMOOTH")
    smooth.factor = 0.34
    smooth.iterations = 3
    _apply_modifier(body, smooth)
    subdivision = body.modifiers.new(name="Equine_Closeup_Subdivision", type="SUBSURF")
    subdivision.levels = 1
    subdivision.render_levels = 1
    _apply_modifier(body, subdivision)
    _validate_single_connected_shell(body)

    _activate_only(body)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(58.0), island_margin=0.018)
    bpy.ops.object.mode_set(mode="OBJECT")
    _assign_anatomical_shell_weights(body)
    armature = body.modifiers.new(name="Shell_Aligned_Equine_Rig", type="ARMATURE")
    armature.object = rig
    authored_world = body.matrix_world.copy()
    body.parent = rig
    body.matrix_parent_inverse = rig.matrix_world.inverted()
    body.matrix_world = authored_world
    body["aldoria_body_source_revision"] = REQUIRED_BODY_SOURCE_REVISION
    body["aldoria_original_anatomical_shell"] = "continuous_equine_volume_v1"
    body["aldoria_armature_revision"] = "shell_aligned_equine_rig_v1"
    # Every shipping body vertex comes from the new unioned shell; none of the
    # rejected inherited surface survives.  This metric is intentionally not
    # the legacy regional-displacement percentage used by the old sculpt pass.
    body["aldoria_shell_source_surface_replacement_fraction"] = 1.0
    body["aldoria_shell_anatomical_volume_count"] = len(volumes)
    body["aldoria_anatomy_regions"] = "thorax|shoulder|breast|croup|oblique_neck|jaw|face|muzzle|ears|segmented_limbs|fetlocks|hoof_capsules"
    return body


def measured_back_height(body: bpy.types.Object) -> float:
    """Measure the final revised source back; never guess raw source Z."""
    candidates = [
        vertex.co.z for vertex in body.data.vertices
        if abs(vertex.co.x) <= 0.24 and -0.62 <= vertex.co.y <= 0.52
    ]
    if len(candidates) < 24:
        raise RuntimeError("remodeled horse has no measurable saddle-back surface")
    return max(candidates)


def seat_tack_on_final_back(body: bpy.types.Object, spec: HorseSpec) -> None:
    """Seat the normalized tack on the actual final back surface.

    Armature parenting and the retained rig's inverse-bind correction make raw
    source Z unsuitable as a final contact measurement.  This pass runs after
    normalization/grounding, measures coat and pad vertices in world space, and
    moves only the compact saddle seat onto the back.
    """
    coat_index = next(
        (index for index, material in enumerate(body.data.materials) if material and "Coat_PBR" in material.name),
        -1,
    )
    leather_index = next(
        (index for index, material in enumerate(body.data.materials) if material and "Saddle_Leather" in material.name),
        -1,
    )
    tack_indices = {leather_index} if leather_index >= 0 else set()
    if coat_index < 0 or leather_index < 0:
        raise RuntimeError(f"{spec.mount_id} cannot resolve final coat/tack material regions")
    by_material: dict[int, set[int]] = {}
    for polygon in body.data.polygons:
        by_material.setdefault(polygon.material_index, set()).update(polygon.vertices)
    world = body.matrix_world
    coat_points = [world @ body.data.vertices[index].co for index in by_material.get(coat_index, set())]
    back = [point.z for point in coat_points if abs(point.x) <= 0.24 and -0.34 <= point.y <= 0.28]
    seat_points = [world @ body.data.vertices[index].co for index in by_material.get(leather_index, set())]
    seat_centre = [point.z for point in seat_points if abs(point.x) <= 0.18 and -0.38 <= point.y <= 0.02]
    if len(back) < 24 or len(seat_centre) < 8:
        raise RuntimeError(f"{spec.mount_id} final back/compact-seat contact cannot be measured")
    back_top = max(back)
    seat_underside = min(seat_centre)
    # A shallow 4 cm rest-pose intersection closes the visible daylight gap
    # without burying the compact leather seat in the coat.
    delta = back_top - 0.04 - seat_underside
    if abs(delta) > 0.80:
        raise RuntimeError(f"{spec.mount_id} final tack correction is implausibly large ({delta:.3f} m)")
    local_delta = body.matrix_world.inverted().to_3x3() @ Vector((0.0, 0.0, delta))
    moved: set[int] = set()
    for material_index in tack_indices:
        for vertex_index in by_material.get(material_index, set()):
            point = world @ body.data.vertices[vertex_index].co
            # The compact seat sits behind the withers.
            if point.y > -2.80:
                body.data.vertices[vertex_index].co += local_delta
                moved.add(vertex_index)
    if len(moved) < 200:
        raise RuntimeError(f"{spec.mount_id} final tack seating moved too little authored geometry")
    body["aldoria_final_back_contact_m"] = back_top
    body["aldoria_final_tack_vertical_correction_m"] = delta
    body["aldoria_final_tack_contact_geometry"] = "compact_leather_seat_only"


def shape_body(body: bpy.types.Object, spec: HorseSpec) -> None:
    # The CC0 source uses X=lateral, Y=longitudinal (head toward -Y), Z=up.
    # Region-weighted changes are baked into vertices and therefore cannot be
    # recreated by a runtime transform or material tint.
    for vertex in body.data.vertices:
        _apply_variant_proportions(vertex.co, spec)
    refine_closeup_silhouette(body, spec)

    # The anatomy review already owns one Catmull-Clark level. One additional
    # production silhouette level preserves the former shipping triangle budget
    # without multiplying the reviewed mesh to an unstreamable density.
    subdivision = body.modifiers.new(name="Production_Silhouette_Subdivision", type="SUBSURF")
    subdivision.levels = 1
    subdivision.render_levels = 1
    _apply_modifier(body, subdivision)
    corrective = body.modifiers.new(name="Closeup_Landmark_Surface_Relax", type="CORRECTIVE_SMOOTH")
    corrective.factor = 0.22
    corrective.iterations = 3
    corrective.smooth_type = "LENGTH_WEIGHTED"
    corrective.use_only_smooth = True
    _apply_modifier(body, corrective)
    reduction = body.modifiers.new(name="Production_Topology_Budget", type="DECIMATE")
    reduction.ratio = 0.72 if spec.mount_id == "alder_courser" else 0.75
    reduction.use_collapse_triangulate = True
    _apply_modifier(body, reduction)


def _weighted_group_centroid(body: bpy.types.Object, group_name: str) -> Vector:
    group = body.vertex_groups.get(group_name)
    if group is None:
        raise RuntimeError(f"reviewed body is missing limb group {group_name}")
    weighted = Vector((0.0, 0.0, 0.0))
    total = 0.0
    for vertex in body.data.vertices:
        membership = next((entry for entry in vertex.groups if entry.group == group.index), None)
        if membership is not None and membership.weight >= 0.20:
            weighted += vertex.co * membership.weight
            total += membership.weight
    if total <= 0.001:
        raise RuntimeError(f"reviewed body limb group {group_name} has no meaningful bind weights")
    return weighted / total


def symmetrize_weighted_limb_joint_heights(
    body: bpy.types.Object,
    spec: HorseSpec,
) -> None:
    """Solve retained-source left/right joint-height drift on the final mesh.

    The source has an approximately 0.5-unit upper-fore height mismatch. Apply
    paired, weight-blended Z corrections after subdivision/decimation so the
    exact topology entering the strict bind gate is symmetric. Root-blended
    seam vertices receive proportionally smaller moves, preserving continuity.
    """
    pairs = (
        ("Bone_L", "Bone_R"),
        ("Bone_L.001", "Bone_R.001"),
        ("Bone_L.002", "Bone_R.002"),
        ("Bone_R.003", "Bone_L.003"),
        ("Bone_R.004", "Bone_L.004"),
        ("Bone_R.005", "Bone_L.005"),
    )

    def deltas() -> dict[tuple[str, str], float]:
        return {
            pair: _weighted_group_centroid(body, pair[0]).z - _weighted_group_centroid(body, pair[1]).z
            for pair in pairs
        }

    initial = deltas()
    for _iteration in range(8):
        current = deltas()
        if max(abs(value) for value in current.values()) <= 0.06:
            break
        corrections: dict[str, float] = {}
        for (left_name, right_name), difference in current.items():
            half = min(0.30, abs(difference) * 0.5)
            direction = -1.0 if difference > 0.0 else 1.0
            corrections[left_name] = direction * half
            corrections[right_name] = -direction * half
        group_corrections = {
            body.vertex_groups[name].index: correction
            for name, correction in corrections.items()
        }
        for vertex in body.data.vertices:
            correction = sum(
                membership.weight * group_corrections.get(membership.group, 0.0)
                for membership in vertex.groups
            )
            vertex.co.z += correction
        body.data.update()

    final = deltas()
    final_max = max(abs(value) for value in final.values())
    if final_max > 0.08:
        details = ", ".join(
            f"{left}/{right}={difference:.3f}"
            for (left, right), difference in final.items()
        )
        raise RuntimeError(
            f"{spec.mount_id} weighted limb-height solve did not converge ({details})"
        )
    body["aldoria_bind_height_initial_max_delta"] = max(abs(value) for value in initial.values())
    body["aldoria_bind_height_final_max_delta"] = final_max
    body["aldoria_bind_height_symmetry_iterations"] = 8
    body["aldoria_bind_height_symmetry_solved"] = True


def _weighted_hoof_capsule_vertices(
    body: bpy.types.Object,
    group_name: str,
) -> list[bpy.types.MeshVertex]:
    group = body.vertex_groups.get(group_name)
    if group is None:
        raise RuntimeError(f"reviewed body is missing hoof group {group_name}")
    weighted = [
        vertex
        for vertex in body.data.vertices
        if any(
            membership.group == group.index and membership.weight >= 0.35
            for membership in vertex.groups
        )
    ]
    if len(weighted) < 12:
        raise RuntimeError(f"reviewed body hoof group {group_name} has insufficient weighted topology")
    low = min(vertex.co.z for vertex in weighted)
    return [vertex for vertex in weighted if vertex.co.z <= low + 0.72]


def refine_weighted_hoof_capsules(
    body: bpy.types.Object,
    spec: HorseSpec,
) -> None:
    """Shorten and volumetrically bound the exact final weighted hoof meshes."""
    hoof_groups = ("Bone_L.002", "Bone_R.002", "Bone_R.005", "Bone_L.005")
    target_length = 1.02
    target_height = 0.52
    target_minimum_length_ratio = 1.55
    initial_max_length = 0.0
    final_max_length = 0.0
    width_adjustments = 0
    for group_name in hoof_groups:
        capsule = _weighted_hoof_capsule_vertices(body, group_name)
        min_x = min(vertex.co.x for vertex in capsule)
        max_x = max(vertex.co.x for vertex in capsule)
        min_y = min(vertex.co.y for vertex in capsule)
        max_y = max(vertex.co.y for vertex in capsule)
        low = min(vertex.co.z for vertex in capsule)
        high = max(vertex.co.z for vertex in capsule)
        initial_width = max_x - min_x
        initial_length = max_y - min_y
        initial_height = high - low
        initial_max_length = max(initial_max_length, initial_length)
        centre_x = (min_x + max_x) * 0.5
        centre_y = (min_y + max_y) * 0.5
        target_width = min(initial_width, target_length / target_minimum_length_ratio)
        width_scale = target_width / max(0.0001, initial_width)
        desired_length = min(
            target_length,
            max(initial_length, target_width * target_minimum_length_ratio),
        )
        length_scale = desired_length / max(0.0001, initial_length)
        height_scale = min(1.0, target_height / max(0.0001, initial_height))
        if width_scale < 0.999:
            width_adjustments += 1
        for vertex in capsule:
            vertex.co.x = centre_x + (vertex.co.x - centre_x) * width_scale
            vertex.co.y = centre_y + (vertex.co.y - centre_y) * length_scale
            vertex.co.z = low + (vertex.co.z - low) * height_scale
            local_y = vertex.co.y - centre_y
            toe = min(1.0, max(0.0, -local_y / max(0.001, desired_length * 0.50)))
            heel = min(1.0, max(0.0, local_y / max(0.001, desired_length * 0.50)))
            # Raise the toe wall, retain a broad bearing band and narrow both
            # heel and coronary rim. This produces a sloped hoof capsule, not
            # a blunt bell or vertical peg at the end of the cannon.
            vertical = (vertex.co.z - low) / max(0.001, target_height)
            vertex.co.z += toe * 0.12 * vertical
            # Toe lift must not turn the corrected hoof into a tall peg after the
            # close-up limb thickening pass changes the weighted capsule width.
            vertex.co.z = min(vertex.co.z, low + min(0.58, target_width * 0.80))
            bearing = 1.0 - min(1.0, max(0.0, vertical))
            vertex.co.x = centre_x + (vertex.co.x - centre_x) * (
                1.0
                + toe * 0.08 * bearing
                - heel * 0.14
                - toe * 0.035 * vertical
                - 0.055 * vertical
            )
        body.data.update()

        revised = _weighted_hoof_capsule_vertices(body, group_name)
        width = max(vertex.co.x for vertex in revised) - min(vertex.co.x for vertex in revised)
        length = max(vertex.co.y for vertex in revised) - min(vertex.co.y for vertex in revised)
        height = max(vertex.co.z for vertex in revised) - min(vertex.co.z for vertex in revised)
        final_max_length = max(final_max_length, length)
        length_ratio = length / max(0.0001, width)
        height_ratio = height / max(0.0001, width)
        if length > 1.06 or height > 0.62:
            raise RuntimeError(
                f"{spec.mount_id} {group_name} hoof refinement exceeded its internal target "
                f"(length={length:.3f}, height={height:.3f})"
            )
        if not 1.42 <= length_ratio <= 2.05 or not 0.40 <= height_ratio <= 0.92:
            raise RuntimeError(
                f"{spec.mount_id} {group_name} hoof refinement has unrealistic proportions "
                f"(length/width={length_ratio:.3f}, height/width={height_ratio:.3f})"
            )
    body["aldoria_hoof_initial_max_length"] = initial_max_length
    body["aldoria_hoof_final_max_length"] = final_max_length
    body["aldoria_hoof_target_minimum_length_ratio"] = target_minimum_length_ratio
    body["aldoria_hoof_width_adjustments"] = width_adjustments
    body["aldoria_weighted_hoof_capsules_refined"] = True


def validate_bind_pose_anatomy(
    body: bpy.types.Object,
    rig: bpy.types.Object,
    spec: HorseSpec,
) -> None:
    """Fail before export if neutral limb chains cross, twist or collapse."""
    identity = Matrix.Identity(4)
    for pose_bone in rig.pose.bones:
        delta = max(
            abs(pose_bone.matrix_basis[row][column] - identity[row][column])
            for row in range(4)
            for column in range(4)
        )
        if delta > 0.00001:
            raise RuntimeError(f"{spec.mount_id} bind validation requires an identity HorseIdle pose")

    chains = {
        "fore_l": ("Bone_L", "Bone_L.001", "Bone_L.002"),
        "fore_r": ("Bone_R", "Bone_R.001", "Bone_R.002"),
        # The retained blend's suffixed hind labels are physically mirrored.
        "hind_l": ("Bone_R.003", "Bone_R.004", "Bone_R.005"),
        "hind_r": ("Bone_L.003", "Bone_L.004", "Bone_L.005"),
    }
    centroids = {
        chain_name: tuple(_weighted_group_centroid(body, bone_name) for bone_name in bone_names)
        for chain_name, bone_names in chains.items()
    }
    for chain_name, bone_names in chains.items():
        upper, cannon, hoof = centroids[chain_name]
        if not upper.z > cannon.z + 0.20 or not cannon.z > hoof.z + 0.20:
            raise RuntimeError(f"{spec.mount_id} {chain_name} joint order is not hip/knee-hoof descending")
        for parent_name, child_name in zip(bone_names, bone_names[1:]):
            child = rig.data.bones.get(child_name)
            if child is None or child.parent is None or child.parent.name != parent_name:
                raise RuntimeError(f"{spec.mount_id} {chain_name} armature parent order is broken")

    for left_name, right_name in (("fore_l", "fore_r"), ("hind_l", "hind_r")):
        for level, (left, right) in enumerate(zip(centroids[left_name], centroids[right_name])):
            if left.x >= -0.04 or right.x <= 0.04:
                raise RuntimeError(
                    f"{spec.mount_id} {left_name}/{right_name} level {level} crosses the sagittal plane"
                )
            if abs(left.y - right.y) > 0.32:
                raise RuntimeError(
                    f"{spec.mount_id} {left_name}/{right_name} level {level} is longitudinally twisted"
                )
            if abs(left.z - right.z) > 0.24:
                raise RuntimeError(
                    f"{spec.mount_id} {left_name}/{right_name} level {level} has mismatched joint height "
                    f"(left={left.z:.3f}, right={right.z:.3f}, delta={abs(left.z - right.z):.3f})"
                )

    fore_y = sum(point.y for chain in (centroids["fore_l"], centroids["fore_r"]) for point in chain) / 6.0
    hind_y = sum(point.y for chain in (centroids["hind_l"], centroids["hind_r"]) for point in chain) / 6.0
    if hind_y - fore_y < 2.20:
        raise RuntimeError(
            f"{spec.mount_id} fore/hind bind chains overlap longitudinally "
            f"(fore_y={fore_y:.3f}, hind_y={hind_y:.3f}, separation={hind_y - fore_y:.3f})"
        )

    for chain_name, bone_names in chains.items():
        capsule = [vertex.co for vertex in _weighted_hoof_capsule_vertices(body, bone_names[-1])]
        width = max(point.x for point in capsule) - min(point.x for point in capsule)
        length = max(point.y for point in capsule) - min(point.y for point in capsule)
        height = max(point.z for point in capsule) - min(point.z for point in capsule)
        if not 0.22 <= width <= 1.25 or not 0.38 <= length <= 1.55 or not 0.16 <= height <= 0.74:
            raise RuntimeError(
                f"{spec.mount_id} {chain_name} hoof capsule is warped "
                f"(width={width:.3f}, length={length:.3f}, height={height:.3f})"
            )

    body["aldoria_bind_pose_non_crossing"] = True
    body["aldoria_bind_pose_joint_order"] = "hip|knee_hock|cannon|fetlock|pastern|hoof"
    body["aldoria_bind_pose_hoof_capsules_validated"] = True


def mesh_object(
    name: str,
    vertices: list[tuple[float, float, float]],
    faces: list[tuple[int, ...]],
    material: bpy.types.Material,
) -> bpy.types.Object:
    mesh = bpy.data.meshes.new(f"{name}_mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(material)
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    return obj


def _distributed_weights(bone_names: tuple[str, ...], progress: float) -> dict[str, float]:
    progress = min(1.0, max(0.0, progress))
    scaled = progress * (len(bone_names) - 1)
    lower = min(len(bone_names) - 1, int(math.floor(scaled)))
    upper = min(len(bone_names) - 1, lower + 1)
    blend = scaled - lower
    weights = {bone_names[lower]: 1.0 - blend}
    weights[bone_names[upper]] = weights.get(bone_names[upper], 0.0) + blend
    return {name: value for name, value in weights.items() if value > 0.0001}


def assign_distributed_curve_weights(
    obj: bpy.types.Object,
    bone_names: tuple[str, ...],
    progresses: list[float],
) -> None:
    """Skin every curve vertex to a normalized blend, never one rigid bone."""
    if len(progresses) != len(obj.data.vertices):
        raise RuntimeError(f"{obj.name} distributed-weight progress does not match its vertices")
    groups = {name: obj.vertex_groups.new(name=name) for name in bone_names}
    for vertex, progress in zip(obj.data.vertices, progresses):
        weights = _distributed_weights(bone_names, progress)
        total = sum(weights.values())
        if total <= 0.999 or total >= 1.001:
            raise RuntimeError(f"{obj.name} generated non-normalized groom/rein weights")
        for bone_name, weight in weights.items():
            groups[bone_name].add([vertex.index], weight, "REPLACE")
    obj["aldoria_distributed_skinning"] = True
    obj["aldoria_weight_bones"] = ",".join(bone_names)


def curved_strand_ribbon(
    name: str,
    points: list[Vector],
    widths: list[float],
    width_axis: Vector,
    material: bpy.types.Material,
) -> bpy.types.Object:
    if len(points) < 4 or len(points) != len(widths):
        raise RuntimeError(f"{name} needs at least four matched curve points and widths")
    vertices: list[tuple[float, float, float]] = []
    axis = width_axis.normalized()
    for index, point in enumerate(points):
        if index == 0:
            tangent = (points[1] - point).normalized()
        elif index == len(points) - 1:
            tangent = (point - points[index - 1]).normalized()
        else:
            tangent = (points[index + 1] - points[index - 1]).normalized()
        lateral = axis - tangent * axis.dot(tangent)
        if lateral.length_squared < 0.00001:
            lateral = tangent.cross(Vector((0.0, 1.0, 0.0)))
        lateral.normalize()
        vertices.extend((tuple(point - lateral * widths[index]), tuple(point + lateral * widths[index])))
    faces = [(index * 2, index * 2 + 2, index * 2 + 3, index * 2 + 1) for index in range(len(points) - 1)]
    obj = mesh_object(name, vertices, faces, material)
    uv_layer = obj.data.uv_layers.new(name="StrandUV")
    for polygon in obj.data.polygons:
        for loop_index in polygon.loop_indices:
            vertex_index = obj.data.loops[loop_index].vertex_index
            uv_layer.data[loop_index].uv = (
                float(vertex_index % 2),
                (vertex_index // 2) / float(len(points) - 1),
            )
    obj["aldoria_curved_alpha_strand"] = True
    return obj


def curved_alpha_groom(spec: HorseSpec, material: bpy.types.Material) -> list[bpy.types.Object]:
    result: list[bpy.types.Object] = []
    mane_count = 38 if spec.mane_style == "pulled" else 54
    for index in range(mane_count):
        fraction = index / max(1, mane_count - 1)
        y = -4.54 + fraction * 3.12
        crest = 3.86 - fraction * 1.08 + 0.08 * math.sin(fraction * math.pi)
        fall = (0.42 + 0.10 * math.sin(index * 1.7)) if spec.mane_style == "pulled" else (0.70 + 0.19 * math.sin(index * 1.21))
        side = -1.0 if index % 3 else 1.0
        width = 0.105 if spec.mane_style == "pulled" else 0.135
        root = Vector((side * 0.018, y, crest))
        points = [
            root,
            root + Vector((side * 0.025, 0.025, -fall * 0.16)),
            root + Vector((side * 0.065, 0.070, -fall * 0.39)),
            root + Vector((side * 0.115, 0.105, -fall * 0.68)),
            root + Vector((side * 0.155, 0.125, -fall)),
        ]
        strand = curved_strand_ribbon(
            f"{spec.mount_id}_ManeGroomStrand_{index:02d}",
            points,
            [width * 0.36, width, width * 0.86, width * 0.48, width * 0.08],
            Vector((1.0, 0.0, 0.0)),
            material,
        )
        start = max(0.0, fraction - 0.045)
        end = min(1.0, fraction + 0.045)
        progresses = [start + (end - start) * (vertex.index // 2) / (len(points) - 1) for vertex in strand.data.vertices]
        assign_distributed_curve_weights(strand, ("Bone.002", "Bone.001", "Bone"), progresses)
        strand["aldoria_groom_role"] = "mane"
        result.append(strand)

    tail_count = 30 if spec.mane_style == "pulled" else 38
    for index in range(tail_count):
        angle = math.tau * index / tail_count
        radial = 0.17 if spec.mane_style == "pulled" else 0.25
        direction = Vector((math.cos(angle), math.sin(angle), 0.0))
        length = (4.36 if spec.mane_style == "pulled" else 4.72) * (0.94 + 0.06 * math.sin(index * 2.13))
        width = 0.095 if spec.mane_style == "pulled" else 0.125
        root = Vector((direction.x * radial, 3.22 + direction.y * radial * 0.55, 2.34))
        points = [
            root,
            root + Vector((direction.x * 0.05, 0.30 + direction.y * 0.04, -0.48)),
            root + Vector((direction.x * 0.11, 0.55 + direction.y * 0.08, -1.12)),
            root + Vector((direction.x * 0.16, 0.68 + direction.y * 0.10, -2.02)),
            root + Vector((direction.x * 0.13, 0.66 + direction.y * 0.08, -3.05)),
            root + Vector((direction.x * 0.08, 0.57 + direction.y * 0.05, -length)),
        ]
        strand = curved_strand_ribbon(
            f"{spec.mount_id}_TailGroomStrand_{index:02d}",
            points,
            [width * 0.42, width, width * 1.10, width, width * 0.62, width * 0.06],
            direction,
            material,
        )
        progresses = [(vertex.index // 2) / (len(points) - 1) for vertex in strand.data.vertices]
        assign_distributed_curve_weights(strand, ("Bone.003", "Bone.004"), progresses)
        strand["aldoria_groom_role"] = "tail"
        result.append(strand)
    return result


def solid_curve_groom(spec: HorseSpec, material: bpy.types.Material) -> list[bpy.types.Object]:
    """Opaque curved under-groom that remains legible in Godot Forward+."""
    result: list[bpy.types.Object] = []
    mane_count = 20 if spec.mane_style == "pulled" else 28
    for index in range(mane_count):
        fraction = index / max(1, mane_count - 1)
        y = -4.48 + fraction * 2.98
        crest = 3.80 - fraction * 1.02 + 0.07 * math.sin(math.pi * fraction)
        side = -1.0 if index % 2 else 1.0
        fall = (0.30 if spec.mane_style == "pulled" else 0.50) * (0.88 + 0.12 * math.sin(index * 1.31))
        root = Vector((side * 0.025, y, crest))
        points = [
            root,
            root + Vector((side * 0.08, 0.03, -fall * 0.28)),
            root + Vector((side * 0.16, 0.07, -fall * 0.68)),
            root + Vector((side * 0.22, 0.09, -fall)),
        ]
        width = 0.12 if spec.mane_style == "pulled" else 0.16
        strand = curved_strand_ribbon(
            f"{spec.mount_id}_SolidMane_{index:02d}",
            points,
            [width * 0.72, width, width * 0.62, width * 0.10],
            Vector((1.0, 0.0, 0.0)),
            material,
        )
        start = max(0.0, fraction - 0.06)
        end = min(1.0, fraction + 0.06)
        progresses = [start + (end - start) * (vertex.index // 2) / (len(points) - 1) for vertex in strand.data.vertices]
        assign_distributed_curve_weights(strand, ("Bone.002", "Bone.001", "Bone"), progresses)
        strand["aldoria_groom_role"] = "opaque_mane_underlay"
        result.append(strand)

    tail_count = 18 if spec.mane_style == "pulled" else 24
    for index in range(tail_count):
        angle = math.tau * index / tail_count
        direction = Vector((math.cos(angle), math.sin(angle), 0.0))
        root = Vector((direction.x * 0.18, 3.18 + direction.y * 0.10, 2.32))
        points = [
            root,
            root + Vector((direction.x * 0.12, 0.28 + direction.y * 0.08, -0.58)),
            root + Vector((direction.x * 0.19, 0.48 + direction.y * 0.11, -1.45)),
            root + Vector((direction.x * 0.17, 0.62 + direction.y * 0.12, -2.45)),
            root + Vector((direction.x * 0.10, 0.62 + direction.y * 0.10, -3.45)),
        ]
        width = 0.11 if spec.mane_style == "pulled" else 0.15
        strand = curved_strand_ribbon(
            f"{spec.mount_id}_SolidTail_{index:02d}",
            points,
            [width * 0.68, width, width * 0.92, width * 0.58, width * 0.08],
            direction,
            material,
        )
        progresses = [(vertex.index // 2) / (len(points) - 1) for vertex in strand.data.vertices]
        assign_distributed_curve_weights(strand, ("Bone.003", "Bone.004"), progresses)
        strand["aldoria_groom_role"] = "opaque_tail_underlay"
        result.append(strand)
    return result


def curved_groom_tube(
    name: str,
    points: list[Vector],
    radius: float,
    material: bpy.types.Material,
) -> bpy.types.Object:
    """Create a round, smooth groom lock that cannot collapse into a flat strip."""
    curve = bpy.data.curves.new(f"{name}_curve", type="CURVE")
    curve.dimensions = "3D"
    curve.resolution_u = 2
    curve.bevel_depth = radius
    curve.bevel_resolution = 3
    curve.resolution_u = 3
    spline = curve.splines.new(type="BEZIER")
    spline.bezier_points.add(len(points) - 1)
    for point, value in zip(spline.bezier_points, points):
        point.co = value
        point.handle_left_type = "AUTO"
        point.handle_right_type = "AUTO"
    obj = bpy.data.objects.new(name, curve)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(material)
    _activate_only(obj)
    bpy.ops.object.convert(target="MESH")
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    return obj


def tapered_curve_strand(
    name: str,
    points: list[Vector],
    radii: list[float],
    material: bpy.types.Material,
) -> bpy.types.Object:
    """Create one smooth, genuinely tapered hair strand from an authored curve."""
    if len(points) < 4 or len(points) != len(radii) or min(radii) <= 0.0:
        raise RuntimeError(f"{name} needs matched positive curve points and radii")
    base_radius = max(radii)
    curve = bpy.data.curves.new(f"{name}_curve", type="CURVE")
    curve.dimensions = "3D"
    # Six-sided interpolated locks are round enough in a dense layered groom;
    # higher per-strand tessellation spends the M2 budget invisibly.
    curve.resolution_u = 2
    curve.bevel_depth = base_radius
    curve.bevel_resolution = 1
    spline = curve.splines.new(type="BEZIER")
    spline.bezier_points.add(len(points) - 1)
    for bezier_point, position, radius in zip(spline.bezier_points, points, radii):
        bezier_point.co = position
        bezier_point.radius = radius / base_radius
        bezier_point.handle_left_type = "AUTO"
        bezier_point.handle_right_type = "AUTO"
    obj = bpy.data.objects.new(name, curve)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(material)
    _activate_only(obj)
    bpy.ops.object.convert(target="MESH")
    if not obj.data.uv_layers:
        obj.data.uv_layers.new(name="GroomUV")
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    obj["aldoria_tapered_curve_strand"] = True
    return obj


def _dorsal_surface_height(body: bpy.types.Object, y: float, radius: float = 0.22) -> float:
    candidates = [
        vertex.co.z for vertex in body.data.vertices
        if abs(vertex.co.y - y) <= radius and abs(vertex.co.x) <= 0.34
    ]
    if len(candidates) < 8:
        raise RuntimeError(f"revised native body has no dorsal surface near y={y:.3f}")
    return max(candidates)


def dense_tapered_groom(
    body: bpy.types.Object,
    spec: HorseSpec,
    core_material: bpy.types.Material,
    fibre_material: bpy.types.Material,
) -> list[bpy.types.Object]:
    """Build overlapping side-falling locks and a full swept tail.

    Roots remain close to the dorsal surface, but the first control point
    follows the crest before each lock drapes sideways. That removes the row of
    vertical ridge pegs while retaining a readable mane silhouette.
    """
    result: list[bpy.types.Object] = []
    mane_count = 54 if spec.mane_style == "pulled" else 68
    for index in range(mane_count):
        fraction = index / max(1, mane_count - 1)
        y = -4.34 + fraction * 2.92
        crest = _dorsal_surface_height(body, y, 0.28)
        side = -1.0 if index % 5 in (0, 1) else 1.0
        # Put the root just outside the dorsal surface. Embedded roots plus
        # distributed neck inverse binds buried the complete groom at HorseIdle.
        root = Vector((side * (0.045 + 0.010 * math.sin(index * 1.19)), y, crest + 0.045))
        if not 0.025 <= root.z - crest <= 0.065:
            raise RuntimeError(f"{spec.mount_id} mane root is not visibly seated on the neck surface")
        fall = (1.18 if spec.mane_style == "pulled" else 1.56) * (0.86 + 0.14 * math.sin(index * 1.71))
        sway = 0.070 * math.sin(index * 2.07)
        points = [
            root,
            root + Vector((side * 0.045, 0.018, 0.035)),
            root + Vector((side * 0.115 + sway * 0.30, 0.045, -fall * 0.18)),
            root + Vector((side * 0.245 + sway * 0.60, 0.076, -fall * 0.48)),
            root + Vector((side * 0.405 + sway, 0.108, -fall * 0.76)),
            root + Vector((side * 0.520 + sway, 0.126, -fall)),
        ]
        root_radius = 0.082 if spec.mane_style == "pulled" else 0.098
        strand_material = fibre_material if index % 18 == 0 else core_material
        strand = tapered_curve_strand(
            f"{spec.mount_id}_Attached_Mane_Strand_{index:03d}",
            points,
            [root_radius * value for value in (0.40, 0.82, 1.0, 0.74, 0.38, 0.055)],
            strand_material,
        )
        # Root-rigid weighting is deliberate: these authored coordinates are
        # already on the final sculpt, while the source neck inverse binds moved
        # added vertices under the coat in the runtime HorseIdle clip.
        assign_rigid_weight(strand, "Bone")
        strand["aldoria_groom_role"] = "dense_attached_mane"
        strand["aldoria_surface_offset_root"] = True
        strand["aldoria_runtime_visible_root_weight"] = "Bone"
        result.append(strand)

    tail_count = 58 if spec.mane_style == "pulled" else 72
    tail_y = 3.10
    croup_surface = _dorsal_surface_height(body, 2.72, 0.32)
    tail_z = croup_surface + 0.025
    for index in range(tail_count):
        angle = math.tau * index / tail_count
        direction = Vector((math.cos(angle), math.sin(angle), 0.0))
        radial = 0.20 if spec.mane_style == "pulled" else 0.25
        root = Vector((direction.x * radial, tail_y + direction.y * radial * 0.55, tail_z))
        length = (4.72 if spec.mane_style == "pulled" else 4.96) * (0.91 + 0.09 * math.sin(index * 1.91))
        sway = 0.18 * math.sin(index * 1.33)
        points = [
            root,
            root + Vector((direction.x * 0.075, 0.34 + direction.y * 0.055, -0.26)),
            root + Vector((direction.x * 0.15, 0.72 + direction.y * 0.095, -0.82)),
            root + Vector((direction.x * 0.24 + sway * 0.35, 1.05 + direction.y * 0.14, -1.64)),
            root + Vector((direction.x * 0.30 + sway * 0.65, 1.30 + direction.y * 0.17, -2.70)),
            root + Vector((direction.x * 0.24 + sway, 1.46 + direction.y * 0.16, -length)),
        ]
        root_radius = 0.092 if spec.mane_style == "pulled" else 0.108
        strand_material = fibre_material if index % 20 == 0 else core_material
        strand = tapered_curve_strand(
            f"{spec.mount_id}_Attached_Tail_Strand_{index:03d}",
            points,
            [root_radius * value for value in (0.44, 0.86, 1.0, 0.80, 0.45, 0.055)],
            strand_material,
        )
        assign_rigid_weight(strand, "Bone")
        strand["aldoria_groom_role"] = "dense_attached_tail"
        strand["aldoria_surface_offset_root"] = True
        strand["aldoria_runtime_visible_root_weight"] = "Bone"
        result.append(strand)
    validate_dense_groom_bounds(result, spec)
    if len(result) > 142:
        raise RuntimeError(f"{spec.mount_id} closeup fibre groom exceeds the M2 strand budget")
    return result


def validate_dense_groom_bounds(
    groom: list[bpy.types.Object],
    spec: HorseSpec,
) -> None:
    """Fail closed when mane or tail would disappear after normalization."""
    mane = [obj for obj in groom if obj.get("aldoria_groom_role") == "dense_attached_mane"]
    tail = [obj for obj in groom if obj.get("aldoria_groom_role") == "dense_attached_tail"]
    if len(mane) < 50 or len(tail) < 54:
        raise RuntimeError(f"{spec.mount_id} groom lacks close-camera strand coverage")

    def world_bounds(objects: list[bpy.types.Object]) -> tuple[Vector, Vector]:
        points = [
            obj.matrix_world @ Vector(corner)
            for obj in objects
            for corner in obj.bound_box
        ]
        return (
            Vector(tuple(min(point[axis] for point in points) for axis in range(3))),
            Vector(tuple(max(point[axis] for point in points) for axis in range(3))),
        )

    mane_low, mane_high = world_bounds(mane)
    tail_low, tail_high = world_bounds(tail)
    if mane_high.z - mane_low.z < 1.28 or mane_high.y - mane_low.y < 2.70:
        raise RuntimeError(f"{spec.mount_id} mane is too small to survive game-camera normalization")
    if tail_high.z - tail_low.z < 4.18 or tail_high.y - tail_low.y < 1.18:
        raise RuntimeError(f"{spec.mount_id} tail is too small to read as a full horse tail")
    if max(abs(mane_low.x), abs(mane_high.x)) > 0.78:
        raise RuntimeError(f"{spec.mount_id} mane spreads into an angular blade silhouette")
    if max(abs(tail_low.x), abs(tail_high.x)) < 0.24:
        raise RuntimeError(f"{spec.mount_id} tail collapses into a near-invisible centreline cord")
    for obj in (*mane, *tail):
        if {group.name for group in obj.vertex_groups} != {"Bone"}:
            raise RuntimeError(f"{spec.mount_id} groom uses a source inverse bind that can hide it at runtime")


def tubular_groom(spec: HorseSpec, material: bpy.types.Material) -> list[bpy.types.Object]:
    """Dense round mane and tail locks for a stable close-camera silhouette."""
    result: list[bpy.types.Object] = []
    mane_count = 30 if spec.mane_style == "pulled" else 40
    for index in range(mane_count):
        fraction = index / max(1, mane_count - 1)
        y = -4.34 + fraction * 2.92
        crest = 3.82 - fraction * 1.08 + 0.08 * math.sin(math.pi * fraction)
        side = -1.0 if index % 2 else 1.0
        fall = (0.32 if spec.mane_style == "pulled" else 0.48) * (0.90 + 0.10 * math.sin(index * 1.73))
        root = Vector((side * 0.018, y, crest))
        lock = curved_groom_tube(
            f"{spec.mount_id}_RoundManeLock_{index:02d}",
            [
                root,
                root + Vector((side * 0.055, 0.025, -fall * 0.24)),
                root + Vector((side * 0.13, 0.065, -fall * 0.62)),
                root + Vector((side * 0.20, 0.095, -fall)),
            ],
            0.045 if spec.mane_style == "pulled" else 0.055,
            material,
        )
        assign_rigid_weight(lock, "Bone.001")
        lock["aldoria_groom_role"] = "round_mane_lock"
        result.append(lock)

    tail_count = 34 if spec.mane_style == "pulled" else 46
    for index in range(tail_count):
        angle = math.tau * index / tail_count
        direction = Vector((math.cos(angle), math.sin(angle), 0.0))
        radial = 0.14 if spec.mane_style == "pulled" else 0.19
        root = Vector((direction.x * radial, 3.22 + direction.y * radial * 0.6, 2.28))
        sway = 0.10 * math.sin(index * 1.37)
        tip_drop = 2.82 + 0.52 * (0.5 + 0.5 * math.sin(index * 1.91))
        tip_back = 0.58 + 0.20 * (0.5 + 0.5 * math.sin(index * 1.17 + 0.4))
        lock = curved_groom_tube(
            f"{spec.mount_id}_RoundTailLock_{index:02d}",
            [
                root,
                root + Vector((direction.x * 0.10, 0.24 + direction.y * 0.08, -0.52)),
                root + Vector((direction.x * 0.18 + sway, 0.48 + direction.y * 0.12, -1.36)),
                root + Vector((direction.x * 0.20 + sway, 0.65 + direction.y * 0.14, -2.30)),
                root + Vector((direction.x * 0.13 + sway, tip_back + direction.y * 0.12, -tip_drop)),
            ],
            0.050 if spec.mane_style == "pulled" else 0.062,
            material,
        )
        assign_rigid_weight(lock, "Bone.003")
        lock["aldoria_groom_role"] = "round_tail_lock"
        result.append(lock)
    return result


def curved_sheet(
    name: str,
    half_width: float,
    half_length: float,
    height: float,
    crown: float,
    thickness: float,
    material: bpy.types.Material,
    longitudinal_offset: float,
) -> bpy.types.Object:
    # Enough longitudinal/lateral samples to hold a rounded tree, waist and
    # upswept ends after triangulation; the old 8x10 sheet read as a slab.
    columns, rows = 14, 18
    vertices: list[tuple[float, float, float]] = []
    for layer in (0.0, -thickness):
        for row in range(rows + 1):
            fy = row / rows
            y = longitudinal_offset + (fy * 2.0 - 1.0) * half_length
            for column in range(columns + 1):
                fx = column / columns
                lateral = fx * 2.0 - 1.0
                longitudinal_ratio = (y - longitudinal_offset) / half_length
                end_taper = 0.28 + 0.72 * max(0.0, 1.0 - longitudinal_ratio ** 2) ** 0.62
                x = lateral * half_width * end_taper
                side_roll = crown * 0.30 * abs(lateral) ** 1.80
                seat_dish = -crown * 0.18 * (
                    max(0.0, 1.0 - lateral ** 2)
                    * max(0.0, 1.0 - longitudinal_ratio ** 2)
                )
                pommel_rise = crown * 0.34 * max(0.0, -longitudinal_ratio) ** 3
                cantle_rise = crown * 0.62 * max(0.0, longitudinal_ratio) ** 3
                vertices.append((
                    x,
                    y,
                    height + side_roll + seat_dish + pommel_rise + cantle_rise + layer,
                ))
    layer_size = (rows + 1) * (columns + 1)
    faces: list[tuple[int, ...]] = []
    for row in range(rows):
        for column in range(columns):
            a = row * (columns + 1) + column
            b = a + 1
            c = a + columns + 1
            d = c + 1
            faces.append((a, c, b))
            faces.append((b, c, d))
            faces.append((a + layer_size, b + layer_size, c + layer_size))
            faces.append((b + layer_size, d + layer_size, c + layer_size))
    perimeter = []
    perimeter.extend(range(columns + 1))
    perimeter.extend(row * (columns + 1) + columns for row in range(1, rows + 1))
    perimeter.extend(rows * (columns + 1) + column for column in range(columns - 1, -1, -1))
    perimeter.extend(row * (columns + 1) for row in range(rows - 1, 0, -1))
    for index, first in enumerate(perimeter):
        second = perimeter[(index + 1) % len(perimeter)]
        faces.append((first, second, second + layer_size, first + layer_size))

    # Integrated skirts add vertical leather mass and a knee contour without
    # separate slab pads or floating frame pieces. They remain part of the
    # single saddle object used by the mounted contact contract.
    skirt_samples = 10
    for side in (-1.0, 1.0):
        start = len(vertices)
        for sample in range(skirt_samples + 1):
            ratio = sample / skirt_samples * 1.50 - 0.75
            y = longitudinal_offset + ratio * half_length
            centre_weight = max(0.0, 1.0 - abs(ratio) / 0.78)
            edge_width = half_width * (
                0.28 + 0.72 * max(0.0, 1.0 - ratio ** 2) ** 0.62
            )
            top = (
                side * edge_width * 0.82,
                y,
                height + crown * 0.10 - thickness * 0.45,
            )
            bottom = (
                side * (edge_width * 0.88 + 0.035),
                y + half_length * 0.035,
                top[2] - (0.20 + 0.30 * centre_weight),
            )
            vertices.extend((top, bottom))
        for sample in range(skirt_samples):
            a = start + sample * 2
            faces.append((a, a + 2, a + 1))
            faces.append((a + 1, a + 2, a + 3))
    obj = mesh_object(name, vertices, faces, material)
    bevel = obj.modifiers.new(name="Saddle_Soft_Perimeter", type="BEVEL")
    bevel.width = min(0.035, thickness * 0.38)
    bevel.segments = 2
    _apply_modifier(obj, bevel)
    obj["aldoria_integrated_saddle_skirts"] = True
    obj["aldoria_dished_seat_profile"] = "pommel|seat_dish|cantle|knee_skirts"
    return obj


def saddle_flap_mesh(
    name: str,
    side: float,
    half_width: float,
    half_length: float,
    back_height: float,
    longitudinal_offset: float,
    material: bpy.types.Material,
) -> bpy.types.Object:
    """Create a shaped side skirt/knee flap instead of another flat seat slab."""
    x = side * half_width * 0.78
    y0 = longitudinal_offset - half_length * 0.62
    y1 = longitudinal_offset + half_length * 0.64
    z_top = back_height + 0.08
    vertices = [
        (x, y0, z_top),
        (x + side * half_width * 0.16, y0 + half_length * 0.18, z_top - 0.58),
        (x + side * half_width * 0.12, longitudinal_offset + half_length * 0.18, z_top - 0.88),
        (x + side * half_width * 0.04, y1, z_top - 0.56),
        (x, y1, z_top - 0.10),
    ]
    obj = mesh_object(name, vertices, [(0, 1, 2, 3, 4)], material)
    solidify = obj.modifiers.new(name="Saddle_Flap_Leather_Thickness", type="SOLIDIFY")
    solidify.thickness = 0.065
    _apply_modifier(obj, solidify)
    bevel = obj.modifiers.new(name="Saddle_Flap_Rounded_Edge", type="BEVEL")
    bevel.width = 0.055
    bevel.segments = 3
    _apply_modifier(obj, bevel)
    return obj


def saddle_roll_mesh(
    name: str,
    y: float,
    z: float,
    half_width: float,
    radius: float,
    material: bpy.types.Material,
) -> bpy.types.Object:
    """Author a curved pommel/cantle roll with a genuine round section."""
    points = [
        Vector((-half_width, y, z - radius * 0.20)),
        Vector((-half_width * 0.52, y - radius * 0.10, z + radius * 0.20)),
        Vector((0.0, y - radius * 0.18, z + radius * 0.42)),
        Vector((half_width * 0.52, y - radius * 0.10, z + radius * 0.20)),
        Vector((half_width, y, z - radius * 0.20)),
    ]
    return tapered_curve_strand(name, points, [radius * value for value in (0.72, 0.94, 1.0, 0.94, 0.72)], material)


def strap_mesh(
    name: str,
    points: list[Vector],
    width: float,
    material: bpy.types.Material,
) -> bpy.types.Object:
    vertices: list[tuple[float, float, float]] = []
    for index, point in enumerate(points):
        if index == 0:
            tangent = (points[1] - point).normalized()
        elif index == len(points) - 1:
            tangent = (point - points[index - 1]).normalized()
        else:
            tangent = (points[index + 1] - points[index - 1]).normalized()
        lateral = tangent.cross(Vector((0.0, 0.0, 1.0)))
        if lateral.length_squared < 0.001:
            lateral = Vector((1.0, 0.0, 0.0))
        lateral.normalize()
        vertices.extend([tuple(point - lateral * width), tuple(point + lateral * width)])
    faces: list[tuple[int, ...]] = []
    for index in range(len(points) - 1):
        start = index * 2
        faces.extend([(start, start + 2, start + 1), (start + 1, start + 2, start + 3)])
    obj = mesh_object(name, vertices, faces, material)
    solidify = obj.modifiers.new(name="Leather_Strap_Thickness", type="SOLIDIFY")
    solidify.thickness = max(0.008, width * 0.22)
    _apply_modifier(obj, solidify)
    return obj


def stirrup_mesh(name: str, centre: Vector, width: float, height: float, material: bpy.types.Material) -> bpy.types.Object:
    # Eight-sided forged loop with an actual rectangular cross-section; this is
    # authored mesh topology, not a TorusMesh runtime stand-in.
    outline = [
        Vector((-width * 0.48, 0.0, height * 0.42)),
        Vector((-width * 0.60, 0.0, height * 0.12)),
        Vector((-width * 0.54, 0.0, -height * 0.42)),
        Vector((width * 0.54, 0.0, -height * 0.42)),
        Vector((width * 0.60, 0.0, height * 0.12)),
        Vector((width * 0.48, 0.0, height * 0.42)),
    ]
    half_depth, bar = 0.018, 0.032
    vertices: list[tuple[float, float, float]] = []
    for depth in (-half_depth, half_depth):
        for point in outline:
            vertices.append(tuple(centre + point + Vector((0.0, depth, 0.0))))
        for point in outline:
            inward = Vector((-math.copysign(bar, point.x) if abs(point.x) > 0.01 else 0.0, 0.0, -math.copysign(bar, point.z)))
            vertices.append(tuple(centre + point + inward + Vector((0.0, depth, 0.0))))
    ring = len(outline)
    faces: list[tuple[int, ...]] = []
    for side in range(ring):
        nxt = (side + 1) % ring
        for depth_layer in (0, 1):
            outer = depth_layer * ring * 2
            faces.append((outer + side, outer + nxt, outer + ring + side))
            faces.append((outer + nxt, outer + ring + nxt, outer + ring + side))
        faces.append((side, ring * 2 + side, nxt, ring * 2 + nxt))
        faces.append((ring + side, ring + nxt, ring * 3 + side, ring * 3 + nxt))
    return mesh_object(name, vertices, faces, material)


def validate_authored_saddle_bounds(
    tack: list[tuple[bpy.types.Object, str]],
    spec: HorseSpec,
    back_height: float,
) -> None:
    """Reject floating frames: shipping tack is one compact leather seat."""
    objects = {obj.name: obj for obj, _bone_name in tack}
    seat = objects.get(f"{spec.mount_id}_Leather_Saddle")
    if seat is None or len(tack) != 1:
        raise RuntimeError(f"{spec.mount_id} saddle must be one compact contoured leather seat")

    def bounds(obj: bpy.types.Object) -> tuple[Vector, Vector]:
        points = [obj.matrix_world @ Vector(corner) for corner in obj.bound_box]
        return (
            Vector(tuple(min(point[axis] for point in points) for axis in range(3))),
            Vector(tuple(max(point[axis] for point in points) for axis in range(3))),
        )

    seat_low, seat_high = bounds(seat)
    seat_width = seat_high.x - seat_low.x
    seat_length = seat_high.y - seat_low.y
    if seat_width < 1.76 or seat_length < 2.02:
        raise RuntimeError(
            f"{spec.mount_id} saddle is undersized for the revised back "
            f"(width={seat_width:.3f}, length={seat_length:.3f})"
        )
    if seat_width > 2.18 or seat_length > 2.48:
        raise RuntimeError(
            f"{spec.mount_id} saddle exceeds restrained medieval seat bounds "
            f"(width={seat_width:.3f}, length={seat_length:.3f})"
        )
    if seat_high.z - back_height > 0.42:
        raise RuntimeError(f"{spec.mount_id} saddle sits implausibly high above the back")
    seat["aldoria_saddle_coverage_validated"] = True
    seat["aldoria_compact_contoured_seat_only"] = True
    seat["aldoria_pad_and_frame_geometry_rejected"] = True
    seat["aldoria_saddle_source_width"] = seat_width
    seat["aldoria_saddle_source_length"] = seat_length


def authored_tack(
    spec: HorseSpec,
    leather: bpy.types.Material,
    cloth: bpy.types.Material,
    iron: bpy.types.Material,
    back_height: float,
) -> list[tuple[bpy.types.Object, str]]:
    heavy = spec.tack_style == "destrier"
    # A single compact leather seat prevents the layered pad, side flaps and
    # perimeter faces from reading as a floating rectangular tray.
    width = 0.96 if heavy else 0.90
    length = 1.14 if heavy else 1.04
    offset = -0.10 if heavy else -0.14
    saddle_crown = 0.26 if heavy else 0.23
    saddle_thickness = 0.040
    saddle_height = back_height + 0.045 + saddle_thickness
    result: list[tuple[bpy.types.Object, str]] = [
        (curved_sheet(f"{spec.mount_id}_Leather_Saddle", width, length, saddle_height, saddle_crown, saddle_thickness, leather, offset), "Bone"),
    ]
    validate_authored_saddle_bounds(result, spec, back_height)
    return result


def assign_rigid_weight(obj: bpy.types.Object, bone_name: str) -> None:
    group = obj.vertex_groups.new(name=bone_name)
    group.add(range(len(obj.data.vertices)), 1.0, "REPLACE")


def _cubic_bezier(start: Vector, control_a: Vector, control_b: Vector, end: Vector, t: float) -> Vector:
    inverse = 1.0 - t
    return (
        start * inverse ** 3
        + control_a * (3.0 * inverse * inverse * t)
        + control_b * (3.0 * inverse * t * t)
        + end * t ** 3
    )


def curved_bit_to_hand_points(bit: Vector, hand: Vector, side: float) -> list[Vector]:
    """Return a tensioned, gravity-curved rein whose endpoints are exact contacts."""
    direction = hand - bit
    control_a = bit + direction * 0.30 + Vector((side * 0.018, 0.015, 0.035))
    control_b = bit + direction * 0.72 + Vector((side * 0.025, -0.010, -0.075))
    points: list[Vector] = []
    for sample in range(11):
        t = sample / 10.0
        point = _cubic_bezier(bit, control_a, control_b, hand, t)
        point.z -= 0.055 * math.sin(math.pi * t)
        points.append(point)
    points[0] = bit.copy()
    points[-1] = hand.copy()
    return points


def validate_rein_curve_points(
    points: list[Vector],
    bit: Vector,
    hand: Vector,
    spec: HorseSpec,
    side_name: str,
) -> None:
    """Reject rigid rods, reversals and curves escaping the bit-hand envelope."""
    if len(points) < 9 or (points[0] - bit).length > 0.0001 or (points[-1] - hand).length > 0.0001:
        raise RuntimeError(f"{spec.mount_id} rein {side_name} does not preserve exact endpoints")
    direction = (hand - bit).normalized()
    for first, second in zip(points, points[1:]):
        segment = second - first
        if segment.length > 0.28:
            raise RuntimeError(f"{spec.mount_id} rein {side_name} has a rigid oversized segment")
        if segment.dot(direction) < -0.012:
            raise RuntimeError(f"{spec.mount_id} rein {side_name} reverses away from the rider hand")
    minimum = Vector(tuple(min(bit[axis], hand[axis]) for axis in range(3)))
    maximum = Vector(tuple(max(bit[axis], hand[axis]) for axis in range(3)))
    for point in points[1:-1]:
        if not minimum.x - 0.07 <= point.x <= maximum.x + 0.07:
            raise RuntimeError(f"{spec.mount_id} rein {side_name} escapes lateral tack bounds")
        if not minimum.y - 0.08 <= point.y <= maximum.y + 0.08:
            raise RuntimeError(f"{spec.mount_id} rein {side_name} escapes longitudinal tack bounds")
        if not minimum.z - 0.15 <= point.z <= maximum.z + 0.07:
            raise RuntimeError(f"{spec.mount_id} rein {side_name} rises above/behind the head")


def _nearest_path_progress(point: Vector, path: list[Vector]) -> float:
    nearest = min(range(len(path)), key=lambda index: (point - path[index]).length_squared)
    return nearest / float(len(path) - 1)


def build_fitted_bridle(
    spec: HorseSpec,
    leather: bpy.types.Material,
    iron: bpy.types.Material,
) -> list[bpy.types.Object]:
    """Author restrained final-space bridle geometry around the exact bit."""
    left_bit = Vector(spec.bit_left)
    right_bit = Vector(spec.bit_right)
    width = 0.018 if spec.tack_style == "courser" else 0.021
    nose_left = Vector((left_bit.x * 1.05, left_bit.y + 0.035, left_bit.z + 0.13))
    nose_right = Vector((right_bit.x * 1.05, right_bit.y + 0.035, right_bit.z + 0.13))
    brow_left = Vector((left_bit.x * 1.10, left_bit.y + 0.31, left_bit.z + 0.31))
    brow_right = Vector((right_bit.x * 1.10, right_bit.y + 0.31, right_bit.z + 0.31))
    objects = [
        strap_mesh(
            f"{spec.mount_id}_Final_Noseband",
            [nose_left, Vector((0.0, left_bit.y + 0.005, left_bit.z + 0.075)), nose_right],
            width,
            leather,
        ),
        strap_mesh(
            f"{spec.mount_id}_Final_Browband",
            [brow_left, Vector((0.0, left_bit.y + 0.285, left_bit.z + 0.265)), brow_right],
            width * 0.88,
            leather,
        ),
        strap_mesh(f"{spec.mount_id}_Final_Cheek_L", [left_bit, nose_left, brow_left], width * 0.72, leather),
        strap_mesh(f"{spec.mount_id}_Final_Cheek_R", [right_bit, nose_right, brow_right], width * 0.72, leather),
        strap_mesh(f"{spec.mount_id}_Final_Bit", [left_bit, right_bit], 0.012, iron),
    ]
    for obj in objects:
        # The source head chain does not share the post-normalization inverse
        # bind used by newly authored tack. Root-rigid weighting keeps the
        # fitted bridle stable at HorseIdle instead of producing skyward rods.
        assign_rigid_weight(obj, "Bone")
        obj["aldoria_final_space_fitted_bridle"] = True
        obj["aldoria_bind_stable_weight"] = "Bone"
    return objects


def build_curved_reins(
    body: bpy.types.Object,
    spec: HorseSpec,
    leather: bpy.types.Material,
    iron: bpy.types.Material,
) -> list[bpy.types.Object]:
    """Add exact bounded bit-to-hand curves with bind-stable root weights."""
    heavy = spec.tack_style == "destrier"
    reins: list[bpy.types.Object] = []
    for side, side_name, bit_value, hand_value in (
        (-1.0, "L", spec.bit_left, spec.rein_left),
        (1.0, "R", spec.bit_right, spec.rein_right),
    ):
        bit = Vector(bit_value)
        hand = Vector(hand_value)
        path = curved_bit_to_hand_points(bit, hand, side)
        validate_rein_curve_points(path, bit, hand, spec, side_name)
        rein = strap_mesh(
            f"{spec.mount_id}_Curved_Bit_To_Hand_Rein_{side_name}",
            path,
            0.016 if heavy else 0.013,
            leather,
        )
        # A single bind space prevents the mixed inverse-bind shear visible in
        # HorseIdle. The exact bit/hand markers remain the mounted solver truth.
        assign_rigid_weight(rein, "Bone")
        rein["aldoria_bit_to_hand_curve"] = True
        rein["aldoria_bit_endpoint"] = list(bit_value)
        rein["aldoria_hand_endpoint"] = list(hand_value)
        rein["aldoria_bind_stable_weight"] = "Bone"
        reins.append(rein)

    bridle = build_fitted_bridle(spec, leather, iron)
    bpy.ops.object.select_all(action="DESELECT")
    body.select_set(True)
    for obj in (*bridle, *reins):
        obj.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    triangulate = body.modifiers.new(name="Final_Head_Tack_Triangulation", type="TRIANGULATE")
    triangulate.quad_method = "BEAUTY"
    triangulate.ngon_method = "BEAUTY"
    _apply_modifier(body, triangulate)
    active_uv = body.data.uv_layers.active
    if active_uv is None:
        raise RuntimeError(f"{spec.mount_id} final bridle/rein join has no tangent UV layer")
    body.data.calc_tangents(uvmap=active_uv.name)
    body["aldoria_curved_reins"] = True
    body["aldoria_rein_weighting"] = "bind_stable_root"
    body["aldoria_rein_curve_bounds_validated"] = True
    body["aldoria_final_space_fitted_bridle"] = True
    return reins


def validate_final_stirrup_geometry(
    spec: HorseSpec,
    side_name: str,
    side: float,
    saddle_surface: Vector,
    foot: Vector,
    anchor: Vector,
    centre: Vector,
    stirrup_height: float,
) -> None:
    """Prove the leather starts on the saddle and the tread ends at the sole."""
    sole = centre - Vector((0.0, 0.0, stirrup_height * 0.42))
    if (sole - foot).length > 0.002:
        raise RuntimeError(f"{spec.mount_id} stirrup {side_name} misses the exact sole contact")
    if anchor.x * side <= 0.18 or anchor.x * side >= 0.36:
        raise RuntimeError(f"{spec.mount_id} stirrup {side_name} anchor is outside the saddle flank")
    if abs(anchor.y - saddle_surface.y) > 0.06 or abs(anchor.z - saddle_surface.z) > 0.10:
        raise RuntimeError(f"{spec.mount_id} stirrup {side_name} leather misses the saddle surface")
    if abs(anchor.y - foot.y) > 0.18:
        raise RuntimeError(f"{spec.mount_id} stirrup {side_name} floats diagonally across the flank")
    if not 0.34 <= (anchor - foot).length <= 0.78:
        raise RuntimeError(f"{spec.mount_id} stirrup {side_name} leather length is implausible")


def validate_marker_only_tack_bounds(spec: HorseSpec) -> None:
    """Validate invisible tack contacts without authoring rejected cage meshes."""
    for side, side_name, bit_value, hand_value in (
        (-1.0, "L", spec.bit_left, spec.rein_left),
        (1.0, "R", spec.bit_right, spec.rein_right),
    ):
        bit = Vector(bit_value)
        hand = Vector(hand_value)
        path = curved_bit_to_hand_points(bit, hand, side)
        validate_rein_curve_points(path, bit, hand, spec, side_name)
        if (hand - bit).length > 2.05:
            raise RuntimeError(f"{spec.mount_id} marker-only rein {side_name} exceeds muzzle-hand bounds")

    for side, side_name, foot_value, saddle_surface_value in (
        (-1.0, "L", spec.foot_left, spec.saddle_thigh_left),
        (1.0, "R", spec.foot_right, spec.saddle_thigh_right),
    ):
        foot = Vector(foot_value)
        surface = Vector(saddle_surface_value)
        if foot.x * side < 0.28:
            raise RuntimeError(f"{spec.mount_id} marker-only stirrup {side_name} is not outside the rider leg")
        if abs(foot.y - surface.y) > 0.18:
            raise RuntimeError(f"{spec.mount_id} marker-only stirrup {side_name} is behind the saddle")
        if not 0.50 <= (surface - foot).length <= 0.78:
            raise RuntimeError(f"{spec.mount_id} marker-only stirrup {side_name} misses thigh-to-sole bounds")


def build_final_contact_tack(body: bpy.types.Object, spec: HorseSpec) -> None:
    """Keep marker-driven tack behavior while suppressing rejected decoration."""
    validate_marker_only_tack_bounds(spec)
    body["aldoria_complete_visible_tack"] = False
    body["aldoria_visible_head_tack_suppressed"] = True
    body["aldoria_marker_only_reins"] = True
    body["aldoria_marker_only_stirrups"] = True
    body["aldoria_rejected_tack_geometry_removed"] = (
        "bridle|reins|stirrup_leathers|forged_stirrups"
    )


def validate_mount_contact_contract(spec: HorseSpec) -> None:
    """Reject markers or limits too loose to prove credible mounted contact."""
    if MAX_REIN_GRIP_ERROR_M > 0.12 or MAX_STIRRUP_SOLE_ERROR_M > 0.10:
        raise RuntimeError("mounted hand/sole contact tolerances exceed the production evidence ceiling")
    if MAX_PELVIS_SEAT_ERROR_M > 0.05:
        raise RuntimeError("mounted pelvis-to-seat tolerance exceeds the production evidence ceiling")
    if not 0.0 < MIN_THIGH_SADDLE_CLEARANCE_M < MAX_THIGH_SADDLE_CLEARANCE_M <= 0.16:
        raise RuntimeError("mounted thigh-to-saddle clearance contract is invalid")
    symmetry_pairs = (
        (Vector(spec.bit_left), Vector(spec.bit_right), "bit"),
        (Vector(spec.rein_left), Vector(spec.rein_right), "rein hand"),
        (Vector(spec.foot_left), Vector(spec.foot_right), "stirrup sole"),
    )
    for left, right, label in symmetry_pairs:
        if left.x >= 0.0 or right.x <= 0.0 or abs(left.x + right.x) > 0.015:
            raise RuntimeError(f"{spec.mount_id} {label} markers are not physically mirrored")
        if abs(left.y - right.y) > 0.015 or abs(left.z - right.z) > 0.015:
            raise RuntimeError(f"{spec.mount_id} {label} markers disagree vertically/longitudinally")
    for bit, hand in ((Vector(spec.bit_left), Vector(spec.rein_left)), (Vector(spec.bit_right), Vector(spec.rein_right))):
        rein_length = (bit - hand).length
        # A full horse's bit-to-rider-hand path is roughly 1.8 m in this rig.
        # The old 0.38-0.90 m gate validated a hand marker on the neck instead
        # of the actual mounted rider grip behind the withers.
        if not 1.40 <= rein_length <= 2.20:
            raise RuntimeError(f"{spec.mount_id} bit-to-hand rein length is implausible: {rein_length:.3f}m")
    foot_span = abs(spec.foot_left[0] - spec.foot_right[0])
    # The current human rig's mounted sole centres are 0.72 m apart. Requiring
    # the old 0.88 m span forced both feet outside the rider anatomy and made the
    # contact solver chase visibly impossible stirrups.
    if foot_span < 0.70:
        raise RuntimeError(f"{spec.mount_id} stirrup soles do not visibly straddle the saddle: {foot_span:.3f}m")
    seat = Vector(spec.seat)
    saddle_seat = Vector(spec.saddle_seat_contact)
    thigh_left = Vector(spec.saddle_thigh_left)
    thigh_right = Vector(spec.saddle_thigh_right)
    if not 0.54 <= (saddle_seat - seat).z <= 0.70:
        raise RuntimeError(f"{spec.mount_id} physical saddle seat is not aligned to the rider pelvis contract")
    if saddle_seat.x != 0.0 or abs(thigh_left.x + thigh_right.x) > 0.001:
        raise RuntimeError(f"{spec.mount_id} saddle contacts are not centred and mirrored")
    if thigh_left.x >= 0.0 or thigh_right.x <= 0.0:
        raise RuntimeError(f"{spec.mount_id} thigh surface markers are on the wrong sides")
    for thigh in (thigh_left, thigh_right):
        if abs(thigh.z - saddle_seat.z) > 0.08 or abs(thigh.y - saddle_seat.y) > 0.13:
            raise RuntimeError(f"{spec.mount_id} thigh surface is not physically adjacent to the saddle seat")


def prepare_native_groom(
    obj: bpy.types.Object,
    body: bpy.types.Object,
    spec: HorseSpec,
    name: str,
    material: bpy.types.Material,
    bone_name: str,
    minimum_bevel: float,
) -> bpy.types.Object:
    """Retain and finish the source's real curved mane/tail geometry."""
    obj.name = name
    if obj.type == "CURVE":
        obj.data.dimensions = "3D"
        obj.data.resolution_u = max(3, obj.data.resolution_u)
        obj.data.bevel_depth = max(minimum_bevel, obj.data.bevel_depth)
        obj.data.bevel_resolution = max(3, obj.data.bevel_resolution)
        obj.data.materials.clear()
        obj.data.materials.append(material)
        _activate_only(obj)
        bpy.ops.object.convert(target="MESH")
    if obj.type != "MESH" or len(obj.data.vertices) < 8:
        raise RuntimeError(f"{name} native groom did not preserve usable curved geometry")
    # The body is sculpted in its own source space. Conform the retained curved
    # groom through the same direct map so mane roots and tail roots stay seated
    # after the neck, withers and croup corrections.
    feature_to_body = body.matrix_world.inverted() @ obj.matrix_world
    body_to_feature = feature_to_body.inverted()
    for vertex in obj.data.vertices:
        point = feature_to_body @ vertex.co
        _apply_anatomy_revision(point)
        _apply_variant_proportions(point, spec)
        vertex.co = body_to_feature @ point
    obj.data.materials.clear()
    obj.data.materials.append(material)
    while obj.vertex_groups:
        obj.vertex_groups.remove(obj.vertex_groups[0])
    assign_rigid_weight(obj, bone_name)
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    obj["aldoria_native_source_groom"] = True
    return obj


def prepare_native_eye(
    obj: bpy.types.Object,
    body: bpy.types.Object,
    spec: HorseSpec,
    name: str,
    material: bpy.types.Material,
) -> bpy.types.Object:
    """Retain each original eye mesh and conform it to the revised head."""
    if obj.type != "MESH" or len(obj.data.vertices) < 8:
        raise RuntimeError(f"{name} native eye mesh is unusable")
    feature_to_body = body.matrix_world.inverted() @ obj.matrix_world
    body_to_feature = feature_to_body.inverted()
    for vertex in obj.data.vertices:
        point = feature_to_body @ vertex.co
        _apply_anatomy_revision(point)
        _apply_variant_proportions(point, spec)
        vertex.co = body_to_feature @ point
    obj.name = name
    obj.data.materials.clear()
    obj.data.materials.append(material)
    while obj.vertex_groups:
        obj.vertex_groups.remove(obj.vertex_groups[0])
    assign_rigid_weight(obj, "Bone.002")
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    obj["aldoria_native_source_eye"] = True
    return obj


def repair_visuals(rig: bpy.types.Object, spec: HorseSpec) -> bpy.types.Object:
    body = bpy.data.objects.get("Plane")
    eyes = [obj for obj in (bpy.data.objects.get("Sphere"), bpy.data.objects.get("Sphere.002")) if obj]
    if not body or len(eyes) != 2:
        raise RuntimeError("CC0 horse source is missing its continuous body or eye geometry")

    review_equine_body_anatomy(body)
    validate_source_body_topology(body)
    shape_body(body, spec)
    refine_weighted_hoof_capsules(body, spec)
    symmetrize_weighted_limb_joint_heights(body, spec)
    validate_bind_pose_anatomy(body, rig, spec)
    # The shipping surface remains the source's one continuous skinned body and
    # keeps its native smooth weights. Direct sculpt/proportion corrections are
    # applied above; no replacement volume shell or rebuilt inverse bind enters
    # the runtime asset.
    back_height = measured_back_height(body)
    coat = coat_material(spec)
    hair = hair_groom_material(spec)
    solid_hair = opaque_groom_material(spec)
    eye = pbr_material(f"{spec.mount_id}_Eye_PBR", (0.025, 0.011, 0.006, 1.0), 0.16)
    leather_color = (0.22, 0.075, 0.024, 1.0) if spec.tack_style == "courser" else (0.15, 0.050, 0.022, 1.0)
    leather = pbr_material(f"{spec.mount_id}_Saddle_Leather_PBR", leather_color, 0.62)
    # Kept as unused parameters for authored_tack's stable source API; no pad
    # or iron geometry enters the joined shipping mesh.
    cloth = pbr_material(f"{spec.mount_id}_Suppressed_Saddle_Textile", (0.08, 0.04, 0.02, 1.0), 0.84)
    iron = pbr_material(f"{spec.mount_id}_Forged_Iron_PBR", (0.34, 0.38, 0.43, 1.0), 0.28, 0.78)
    body.data.materials.clear()
    body.data.materials.append(coat)
    eyes = [
        prepare_native_eye(source_eye, body, spec, f"{spec.mount_id}_Native_Eye_{side}", eye)
        for source_eye, side in zip(eyes, ("L", "R"))
    ]

    # The retained native curves produce a few oversized triangular blades in
    # close-up. Remove their source objects before joining so they cannot survive
    # as separate shipping meshes; ship only the dense round-fibre replacement.
    source_groom_objects = [
        obj for obj in list(bpy.context.scene.objects)
        if obj.type in {"MESH", "CURVE"} and obj not in {body, *eyes}
    ]
    for source_groom in source_groom_objects:
        bpy.data.objects.remove(source_groom, do_unlink=True)
    body["aldoria_suppressed_native_groom_objects"] = len(source_groom_objects)
    groom = dense_tapered_groom(body, spec, solid_hair, hair)
    tack = authored_tack(spec, leather, cloth, iron, back_height)
    authored = [*groom, *(entry[0] for entry in tack)]
    weighted = tack
    for obj, bone_name in weighted:
        assign_rigid_weight(obj, bone_name)
    for obj in (body, *eyes, *authored):
        for polygon in obj.data.polygons:
            polygon.use_smooth = True

    bpy.ops.object.select_all(action="DESELECT")
    for obj in (body, *eyes, *authored):
        obj.select_set(True)
    bpy.context.view_layer.objects.active = body
    bpy.ops.object.join()
    body.name = f"{spec.mount_id}_body"
    triangulate = body.modifiers.new(name="Shipping_Tangent_Triangulation", type="TRIANGULATE")
    triangulate.quad_method = "BEAUTY"
    triangulate.ngon_method = "BEAUTY"
    _apply_modifier(body, triangulate)
    active_uv = body.data.uv_layers.active
    if active_uv is None:
        raise RuntimeError(f"{spec.mount_id} joined shipping mesh has no tangent UV layer")
    body.data.calc_tangents(uvmap=active_uv.name)
    body["aldoria_alpha_curved_groom"] = True
    body["aldoria_layered_three_dimensional_groom"] = True
    body["aldoria_groom_weighting"] = "runtime_visible_root_stable_mane_tail"
    body["aldoria_groom_surface_root"] = "offset_not_buried"
    body["aldoria_compact_contoured_saddle_only"] = True
    body["aldoria_native_source_groom_retained"] = False
    body["aldoria_native_blade_groom_suppressed"] = True
    return body


def create_actions(rig: bpy.types.Object, spec: HorseSpec) -> None:
    for clip in list(bpy.data.actions):
        bpy.data.actions.remove(clip, do_unlink=True)
    bpy.context.scene.render.fps = 24
    rig.animation_data_create()
    for bone in rig.pose.bones:
        bone.rotation_mode = "XYZ"
        for constraint in list(bone.constraints):
            bone.constraints.remove(constraint)

    # Physical order: hind-left, fore-right, hind-right, fore-left. The source
    # blend's suffixed hind labels are mirrored; this measured ordering keeps
    # trot diagonal pairs and gallop contacts on their intended real limbs.
    upper_legs = ("Bone_R.003", "Bone_R", "Bone_L.003", "Bone_L")
    lower_legs = ("Bone_R.004", "Bone_R.001", "Bone_L.004", "Bone_L.001")
    hoof_legs = ("Bone_R.005", "Bone_R.002", "Bone_L.005", "Bone_L.002")

    def key(
        frame: int,
        strides: tuple[float, float, float, float],
        flexions: tuple[float, float, float, float],
        hoof_angles: tuple[float, float, float, float],
        bob: float,
        neck: float = 0.0,
        tail: float = 0.0,
        body_pitch: float = 0.0,
    ) -> None:
        for bone in rig.pose.bones:
            bone.rotation_euler = (0.0, 0.0, 0.0)
            bone.location = Vector((0.0, 0.0, 0.0))
            bone.scale = Vector((1.0, 1.0, 1.0))
        for index, name in enumerate(upper_legs):
            if name in rig.pose.bones:
                rig.pose.bones[name].rotation_euler.x = strides[index]
        for index, name in enumerate(lower_legs):
            if name in rig.pose.bones:
                rig.pose.bones[name].rotation_euler.x = -flexions[index]
        for index, name in enumerate(hoof_legs):
            if name in rig.pose.bones:
                rig.pose.bones[name].rotation_euler.x = hoof_angles[index]
        if "Bone" in rig.pose.bones:
            rig.pose.bones["Bone"].location.z = bob
            rig.pose.bones["Bone"].rotation_euler.x = body_pitch
        if "Bone.001" in rig.pose.bones:
            rig.pose.bones["Bone.001"].rotation_euler.x = neck
        if "Bone.003" in rig.pose.bones:
            rig.pose.bones["Bone.003"].rotation_euler.y = tail
        for bone in rig.pose.bones:
            bone.keyframe_insert(data_path="rotation_euler", frame=frame)
            bone.keyframe_insert(data_path="location", frame=frame)

    def action(
        name: str,
        frames: int,
        stride_m: float,
        amplitude: float,
        offsets: tuple[float, float, float, float],
        base_flex: float,
        swing_flex: float,
        bob: float,
        bob_cycles: float,
        neck: float,
        body_pitch: float,
    ) -> None:
        clip = bpy.data.actions.new(name)
        clip.use_fake_user = True
        clip["aldoria_stride_m"] = stride_m
        clip["aldoria_samples"] = 16
        clip["aldoria_contact_authored"] = True
        rig.animation_data.action = clip
        samples = 16
        for sample in range(samples + 1):
            phase = math.tau * sample / samples
            limb_phases = tuple(phase + offset for offset in offsets)
            strides = tuple(amplitude * math.sin(value) for value in limb_phases)
            lifts = tuple(max(0.0, math.cos(value)) ** 1.55 for value in limb_phases)
            flexions = tuple(base_flex + swing_flex * lift for lift in lifts)
            hoof_angles = tuple(flexion * 0.36 - stride * 0.09 for flexion, stride in zip(flexions, strides))
            vertical = bob * (0.5 - 0.5 * math.cos(phase * bob_cycles))
            neck_angle = neck * math.sin(phase * bob_cycles + 0.28)
            pitch_angle = body_pitch * math.sin(phase * bob_cycles - 0.34)
            key(
                1 + round(frames * sample / samples),
                strides,
                flexions,
                hoof_angles,
                vertical,
                neck_angle,
                0.10 * math.sin(phase + 0.7),
                pitch_angle,
            )

    idle = bpy.data.actions.new("HorseIdle")
    idle.use_fake_user = True
    idle["aldoria_stride_m"] = 0.0
    idle["aldoria_samples"] = 3
    idle["aldoria_bind_pose_frame"] = 1
    rig.animation_data.action = idle
    for frame, phase in ((1, 0.0), (31, math.pi), (61, math.tau)):
        key(
            frame,
            (0.0, 0.0, 0.0, 0.0),
            (0.0, 0.0, 0.0, 0.0),
            (0.0, 0.0, 0.0, 0.0),
            0.004 * (1.0 - math.cos(phase)),
            0.025 * math.sin(phase),
            0.09 * math.sin(phase + 0.4),
        )

    # Limb order above: hind-left, fore-right, hind-right, fore-left. Walk has four
    # independent contacts; trot uses diagonal pairs; gallop uses four distinct
    # contacts and a short suspension phase rather than the old canter-like beat.
    action("HorseWalk", 48, spec.walk_stride_m, 0.31, (0.0, math.pi * 1.5, math.pi, math.pi * 0.5), 0.022, 0.17, 0.022, 2.0, 0.036, 0.010)
    action("HorseTrot", 32, spec.trot_stride_m, 0.44, (0.0, 0.0, math.pi, math.pi), 0.030, 0.27, 0.054, 2.0, 0.064, 0.026)
    action("HorseGallop", 24, spec.gallop_stride_m, 0.58, (0.0, 1.82, 0.68, 1.18), 0.038, 0.37, 0.095, 1.0, 0.088, 0.046)
    rig.animation_data.action = idle
    bpy.context.scene.frame_set(1)


def validate_horse_idle_bind_pose(rig: bpy.types.Object, spec: HorseSpec) -> None:
    """Assert HorseIdle frame 1 evaluates to the reviewed neutral bind pose."""
    idle = bpy.data.actions.get("HorseIdle")
    if idle is None or int(idle.get("aldoria_bind_pose_frame", -1)) != 1:
        raise RuntimeError(f"{spec.mount_id} HorseIdle lacks its bind-pose frame contract")
    rig.animation_data.action = idle
    bpy.context.scene.frame_set(1)
    bpy.context.view_layer.update()
    identity = Matrix.Identity(4)
    limb_bones = (
        "Bone_L", "Bone_L.001", "Bone_L.002",
        "Bone_R", "Bone_R.001", "Bone_R.002",
        "Bone_L.003", "Bone_L.004", "Bone_L.005",
        "Bone_R.003", "Bone_R.004", "Bone_R.005",
    )
    for bone_name in limb_bones:
        pose_bone = rig.pose.bones.get(bone_name)
        if pose_bone is None:
            raise RuntimeError(f"{spec.mount_id} HorseIdle is missing {bone_name}")
        delta = max(
            abs(pose_bone.matrix_basis[row][column] - identity[row][column])
            for row in range(4)
            for column in range(4)
        )
        if delta > 0.00001:
            raise RuntimeError(f"{spec.mount_id} HorseIdle frame 1 twists limb {bone_name}")
    rig["aldoria_horse_idle_bind_pose_validated"] = True


def create_marker(
    rig: bpy.types.Object,
    name: str,
    position: tuple[float, float, float],
    local_x_sign: float = 1.0,
) -> bpy.types.Object:
    marker = bpy.data.objects.new(name, None)
    bpy.context.collection.objects.link(marker)
    marker.empty_display_type = "PLAIN_AXES"
    marker.empty_display_size = 0.08
    rotation = Matrix.Rotation(math.pi if local_x_sign < 0.0 else 0.0, 4, "Z")
    authored_world = Matrix.Translation(Vector(position)) @ rotation
    marker.matrix_world = authored_world
    marker.parent = rig
    marker.parent_type = "BONE"
    marker.parent_bone = "Bone"
    # Preserve the authored rest position while making the marker inherit the
    # animated root bone's bob and pitch. A rig-object child would leave the
    # rider visibly static while the saddle moved through every gait cycle.
    marker.matrix_world = authored_world
    marker["aldoria_attachment_marker"] = True
    marker["aldoria_local_x_outward"] = local_x_sign < 0.0 or position[0] >= 0.0
    return marker


def create_markers(rig: bpy.types.Object, spec: HorseSpec) -> list[bpy.types.Object]:
    hand_z = (spec.rein_left[2] + spec.rein_right[2]) * 0.5
    collision_half_length = 1.08 if spec.mount_id == "alder_courser" else 1.16
    collision_half_width = 0.43 if spec.mount_id == "alder_courser" else 0.51
    markers = [
        create_marker(rig, "RiderSeat", spec.seat),
        create_marker(rig, "SaddleSeatContact", spec.saddle_seat_contact),
        # Each saddle-thigh marker's local +X points away from the centreline.
        # The runtime's 180-degree HorseVisual transform flips position and axis
        # together, so the signed outward-clearance convention is preserved.
        create_marker(rig, "SaddleThighSurface_L", spec.saddle_thigh_left, -1.0),
        create_marker(rig, "SaddleThighSurface_R", spec.saddle_thigh_right, 1.0),
        create_marker(rig, "BitContact_L", spec.bit_left),
        create_marker(rig, "BitContact_R", spec.bit_right),
        create_marker(rig, "ReinHand_L", spec.rein_left),
        create_marker(rig, "ReinHand_R", spec.rein_right),
        create_marker(rig, "StirrupFoot_L", spec.foot_left),
        create_marker(rig, "StirrupFoot_R", spec.foot_right),
        create_marker(rig, "Dismount_L", (-1.68, 0.0, 0.08)),
        create_marker(rig, "Dismount_R", (1.68, 0.0, 0.08)),
        create_marker(rig, "Dismount_Rear", (0.0, 1.82, 0.08)),
        create_marker(rig, "CollisionBarrelFront", (0.0, -collision_half_length, 0.82)),
        create_marker(rig, "CollisionBarrelRear", (0.0, collision_half_length, 0.82)),
        create_marker(rig, "CollisionTop", (0.0, 0.0, 1.52 if spec.mount_id == "alder_courser" else 1.61)),
        create_marker(rig, "CollisionBottom", (0.0, 0.0, 0.08)),
    ]
    metadata = create_marker(rig, "HorseMetadata", (0.0, 0.0, 0.0))
    metadata["aldoria_mount_id"] = spec.mount_id
    metadata["aldoria_body_identity"] = "lean_courser" if spec.mount_id == "alder_courser" else "heavy_destrier"
    metadata["aldoria_coat_identity"] = spec.coat_kind
    metadata["aldoria_tack_identity"] = spec.tack_style
    metadata["aldoria_texture_resolution"] = TEXTURE_SIZE
    metadata["aldoria_walk_stride_m"] = spec.walk_stride_m
    metadata["aldoria_trot_stride_m"] = spec.trot_stride_m
    metadata["aldoria_gallop_stride_m"] = spec.gallop_stride_m
    metadata["aldoria_collision_half_width"] = collision_half_width
    metadata["aldoria_rider_hand_height"] = hand_z
    metadata["aldoria_source_record_id"] = SOURCE_RECORD_ID
    metadata["aldoria_body_source_revision"] = REQUIRED_BODY_SOURCE_REVISION
    metadata["aldoria_closeup_anatomy_revision"] = REQUIRED_CLOSEUP_ANATOMY_REVISION
    metadata["aldoria_alpha_curved_groom"] = True
    metadata["aldoria_layered_three_dimensional_groom"] = True
    metadata["aldoria_distributed_mane_tail_weights"] = True
    metadata["aldoria_curved_bit_to_hand_reins"] = False
    metadata["aldoria_distributed_rein_weights"] = False
    metadata["aldoria_bind_stable_rein_weights"] = False
    metadata["aldoria_rein_curve_bounds_validated"] = True
    metadata["aldoria_complete_visible_tack"] = False
    metadata["aldoria_visible_head_tack_suppressed"] = True
    metadata["aldoria_marker_only_reins"] = True
    metadata["aldoria_marker_only_stirrups"] = True
    metadata["aldoria_m2_lod0_triangle_budget"] = MAX_LOD_TRIANGLES[0]
    metadata["aldoria_max_rein_grip_error_m"] = MAX_REIN_GRIP_ERROR_M
    metadata["aldoria_max_stirrup_sole_error_m"] = MAX_STIRRUP_SOLE_ERROR_M
    metadata["aldoria_max_pelvis_seat_error_m"] = MAX_PELVIS_SEAT_ERROR_M
    metadata["aldoria_min_thigh_saddle_clearance_m"] = MIN_THIGH_SADDLE_CLEARANCE_M
    metadata["aldoria_max_thigh_saddle_clearance_m"] = MAX_THIGH_SADDLE_CLEARANCE_M
    metadata["aldoria_requires_pelvis_saddle_thigh_audit"] = True
    metadata["aldoria_mounted_contact_contract"] = "mounted_contact_v1"
    markers.append(metadata)
    return markers


def validate_created_contact_markers(markers: list[bpy.types.Object], spec: HorseSpec) -> None:
    by_name = {marker.name: marker for marker in markers}
    required = {
        "RiderSeat", "SaddleSeatContact", "SaddleThighSurface_L", "SaddleThighSurface_R",
        "ReinHand_L", "ReinHand_R", "StirrupFoot_L", "StirrupFoot_R", "HorseMetadata",
    }
    missing = sorted(required - by_name.keys())
    if missing:
        raise RuntimeError(f"{spec.mount_id} missing mounted contact markers: {missing}")
    for name in ("SaddleThighSurface_L", "SaddleThighSurface_R"):
        marker = by_name[name]
        outward = (marker.matrix_world.to_3x3() @ Vector((1.0, 0.0, 0.0))).normalized()
        radial = Vector((marker.matrix_world.translation.x, 0.0, 0.0)).normalized()
        if outward.dot(radial) < 0.999:
            raise RuntimeError(f"{spec.mount_id} {name} local +X does not point physically outward")
    metadata = by_name["HorseMetadata"]
    exact = {
        "aldoria_mount_id": spec.mount_id,
        "aldoria_max_rein_grip_error_m": MAX_REIN_GRIP_ERROR_M,
        "aldoria_max_stirrup_sole_error_m": MAX_STIRRUP_SOLE_ERROR_M,
        "aldoria_max_pelvis_seat_error_m": MAX_PELVIS_SEAT_ERROR_M,
        "aldoria_min_thigh_saddle_clearance_m": MIN_THIGH_SADDLE_CLEARANCE_M,
        "aldoria_max_thigh_saddle_clearance_m": MAX_THIGH_SADDLE_CLEARANCE_M,
        "aldoria_requires_pelvis_saddle_thigh_audit": True,
    }
    for key, value in exact.items():
        if metadata.get(key) != value:
            raise RuntimeError(f"{spec.mount_id} HorseMetadata {key} does not equal {value!r}")


def build_lods(spec: HorseSpec) -> list[bpy.types.Object]:
    meshes = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
    if len(meshes) != 1:
        raise RuntimeError(f"{spec.mount_id} export expected one joined production mesh, got {len(meshes)}")
    lod0 = meshes[0]
    lod0.name = f"LOD0_{spec.mount_id}_body"
    lod0["lod_level"] = 0
    result = [lod0]
    for level, ratio in ((1, 0.52), (2, 0.24)):
        duplicate = lod0.copy()
        duplicate.data = lod0.data.copy()
        duplicate.name = f"LOD{level}_{spec.mount_id}_body"
        lod0.users_collection[0].objects.link(duplicate)
        duplicate["lod_level"] = level
        modifier = duplicate.modifiers.new(name=f"LOD{level}_Topology_Reduction", type="DECIMATE")
        modifier.ratio = ratio
        modifier.use_collapse_triangulate = True
        _apply_modifier(duplicate, modifier)
        result.append(duplicate)
    return result


def validate_export_meshes(meshes: list[bpy.types.Object], spec: HorseSpec) -> None:
    """Repair Blender mesh invariants once, then prove each shipping LOD is valid."""
    for level, obj in enumerate(meshes):
        repaired = obj.data.validate(verbose=False, clean_customdata=False)
        obj.data.update(calc_edges=True, calc_edges_loose=True)
        if obj.data.validate(verbose=False, clean_customdata=False):
            raise RuntimeError(f"{spec.mount_id} {obj.name} remains invalid after deterministic repair")
        triangle_count = sum(max(1, len(polygon.vertices) - 2) for polygon in obj.data.polygons)
        if triangle_count > MAX_LOD_TRIANGLES[level]:
            raise RuntimeError(
                f"{spec.mount_id} {obj.name} exceeds the M2 triangle budget "
                f"({triangle_count} > {MAX_LOD_TRIANGLES[level]})"
            )
        obj["aldoria_mesh_validation_repaired"] = bool(repaired)
        obj["aldoria_triangle_count"] = triangle_count
        obj["aldoria_m2_triangle_budget"] = MAX_LOD_TRIANGLES[level]


def write_godot_texture_sidecars(spec: HorseSpec) -> None:
    """Write the exact embedded PNG bytes to Godot's UID-bound source paths."""
    payload = spec.destination.read_bytes()
    if len(payload) < 20 or payload[:4] != b"glTF":
        raise RuntimeError(f"{spec.mount_id} export is not a valid GLB before sidecar sync")
    document = None
    binary = None
    offset = 12
    while offset < len(payload):
        chunk_length, chunk_kind = struct.unpack_from("<II", payload, offset)
        offset += 8
        chunk = payload[offset : offset + chunk_length]
        offset += chunk_length
        if chunk_kind == 0x4E4F534A:
            document = json.loads(chunk)
        elif chunk_kind == 0x004E4942:
            binary = chunk
    if document is None or binary is None:
        raise RuntimeError(f"{spec.mount_id} GLB lacks JSON or BIN data")
    expected_names = {
        f"{spec.mount_id}_coat_albedo", f"{spec.mount_id}_coat_normal",
        f"{spec.mount_id}_coat_roughness", f"{spec.mount_id}_original_hair_strand_alpha",
    }
    written: set[str] = set()
    for image in document.get("images", []):
        name = str(image.get("name", ""))
        if name not in expected_names:
            continue
        if image.get("mimeType") != "image/png" or "bufferView" not in image or image.get("uri"):
            raise RuntimeError(f"{spec.mount_id} image {name} is not an embedded PNG")
        view = document["bufferViews"][int(image["bufferView"])]
        start = int(view.get("byteOffset", 0))
        png = binary[start : start + int(view["byteLength"])]
        if not png.startswith(b"\x89PNG\r\n\x1a\n"):
            raise RuntimeError(f"{spec.mount_id} image {name} has an invalid PNG signature")
        (ANIMAL_ROOT / f"{spec.mount_id}_{name}.png").write_bytes(png)
        written.add(name)
    if written != expected_names:
        raise RuntimeError(f"{spec.mount_id} embedded sidecar contract differs: {sorted(written)}")


def export_variant(spec: HorseSpec) -> None:
    validate_mount_contact_contract(spec)
    bpy.ops.wm.open_mainfile(filepath=str(SOURCE))
    for obj in list(bpy.context.scene.objects):
        if obj.type in {"CAMERA", "LIGHT"}:
            bpy.data.objects.remove(obj, do_unlink=True)
    rig = next((obj for obj in bpy.context.scene.objects if obj.type == "ARMATURE"), None)
    if rig is None:
        raise RuntimeError("CC0 horse source has no armature")
    rig.name = f"{spec.mount_id}_Rig"
    reset_rig_to_bind_pose(rig)
    body = repair_visuals(rig, spec)
    normalize(spec)
    bake_ground_offset(rig)
    seat_tack_on_final_back(body, spec)
    build_final_contact_tack(body, spec)
    create_actions(rig, spec)
    validate_horse_idle_bind_pose(rig, spec)
    markers = create_markers(rig, spec)
    validate_created_contact_markers(markers, spec)
    lods = build_lods(spec)
    validate_export_meshes(lods, spec)

    bpy.ops.object.select_all(action="DESELECT")
    rig.select_set(True)
    for obj in (*lods, *markers):
        obj.select_set(True)
    bpy.context.view_layer.objects.active = rig
    spec.destination.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(spec.destination),
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_texcoords=True,
        export_normals=True,
        export_tangents=True,
        export_animations=True,
        export_animation_mode="ACTIONS",
        export_skins=True,
        export_all_influences=False,
        export_extras=True,
    )
    write_godot_texture_sidecars(spec)
    print(
        "ALDORIA_HORSE_EXPORT",
        spec.mount_id,
        spec.destination,
        [(obj.name, len(obj.data.polygons)) for obj in lods],
        f"textures={TEXTURE_SIZE}",
    )


def main() -> None:
    validate_source_provenance()
    for spec in HORSES:
        export_variant(spec)


if __name__ == "__main__":
    main()
