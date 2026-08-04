#!/usr/bin/env python3
"""Generate rigged CC0 humans with MPFB and export game-ready GLBs.

Run with Blender 5.2+ after installing MPFB 2.0.17 and the official
MakeHuman system-assets CC0 pack:

    blender -b --python tools/export_mpfb_characters.py
"""

from __future__ import annotations

import importlib
import hashlib
import json
import math
import struct
import sys
from array import array
from pathlib import Path

import bpy
from mathutils import Matrix, Vector


ROOT = Path(__file__).resolve().parents[1]


# One source-of-truth record is required for every shipped human.  In
# particular, named residents may never point back to a generic female/male
# mannequin: their body, face, skin, brow, hair, cloth silhouette and role layer
# are baked together into a dedicated GLB.
VILLAGER_VARIANTS = (
    "villager_maud", "villager_osric", "villager_elian", "villager_agnes",
    "villager_rowan", "villager_tomas", "villager_helena", "villager_bren",
    "villager_aelis", "villager_corin", "villager_mira", "villager_alden",
)

# The player export is a deliberately closed production contract. Source tests
# and the exporter itself reject accidental clip additions/removals while art
# revisions remain free to improve the motion inside an existing action.
PLAYER_ACTION_CONTRACT = (
    "Relaxed", "Idle", "Walk", "Run", "Crouch", "Jump",
    "CombatIdle", "CombatWalk", "DrawSword", "SheathSword",
    "AttackLight", "AttackHeavy", "Block", "Dodge", "Hit", "Death",
    "Work", "RideIdle", "RideWalk", "RideTrot", "RideGallop",
    "Sleep", "Talk",
)

RIDER_ANATOMY_MARKER_BONES = {
    "RiderGrip_L": "hand_l",
    "RiderGrip_R": "hand_r",
    "RiderSole_L": "foot_l",
    "RiderSole_R": "foot_r",
    "RiderPelvisSeat": "pelvis",
    "RiderInnerThigh_L": "thigh_l",
    "RiderInnerThigh_R": "thigh_r",
}

# MPFB's Game Engine rig names its cervical bone ``neck_01`` while historical
# Aldoria code often called the same semantic joint ``neck``. Resolve explicit
# aliases once and fail on missing or ambiguous matches; generated weights must
# always use the exact bone name present in the live armature.
RIG_BONE_ALIASES = {
    "neck": ("neck_01", "neck"),
    "upper_chest": ("spine_03",),
    "mid_chest": ("spine_02",),
    "left_clavicle": ("clavicle_l",),
    "right_clavicle": ("clavicle_r",),
}


def resolve_required_bone_aliases(
        available_names: set[str] | tuple[str, ...] | list[str],
        required_roles: tuple[str, ...],
) -> dict[str, str]:
    """Resolve semantic rig roles to exact MPFB names without silent fallback."""
    available = set(available_names)
    resolved: dict[str, str] = {}
    for role in required_roles:
        aliases = RIG_BONE_ALIASES.get(role)
        if aliases is None:
            raise RuntimeError(f"Unknown required rig bone role: {role}")
        matches = [candidate for candidate in aliases if candidate in available]
        if len(matches) != 1:
            raise RuntimeError(
                f"Required rig bone role {role} resolved to {matches}; "
                f"expected exactly one of {aliases}"
            )
        resolved[role] = matches[0]
    return resolved


# Six original silhouette recipes turn the fitted CC0 source garments into a
# role-readable village wardrobe.  These are source-topology deformations and
# armature-skinned trims, not copied marketplace designs or rigid primitives.
GARMENT_ARCHETYPES = {
    "fitted_work_tunic": {
        "hem_flare": 0.018, "shoulder": 0.018, "length": 0.000,
        "waist": -0.045, "front_drop": 0.004, "side_gore": 0.012,
        "cuff_radius": 0.031, "trim_rows": 1,
    },
    "long_gored_tunic": {
        "hem_flare": 0.092, "shoulder": 0.004, "length": 0.072,
        "waist": -0.020, "front_drop": 0.018, "side_gore": 0.050,
        "cuff_radius": 0.034, "trim_rows": 2,
    },
    "apron_layered_tunic": {
        "hem_flare": 0.058, "shoulder": -0.006, "length": 0.038,
        "waist": -0.034, "front_drop": 0.012, "side_gore": 0.028,
        "cuff_radius": 0.036, "trim_rows": 2,
    },
    "short_surcoat": {
        "hem_flare": 0.024, "shoulder": 0.072, "length": -0.050,
        "waist": -0.018, "front_drop": 0.003, "side_gore": 0.018,
        "cuff_radius": 0.030, "trim_rows": 1,
    },
    "travel_cloak_tunic": {
        "hem_flare": 0.082, "shoulder": 0.040, "length": 0.044,
        "waist": -0.012, "front_drop": 0.014, "side_gore": 0.042,
        "cuff_radius": 0.035, "trim_rows": 2,
    },
    "merchant_mantle_tunic": {
        "hem_flare": 0.062, "shoulder": 0.022, "length": 0.026,
        "waist": -0.052, "front_drop": 0.020, "side_gore": 0.032,
        "cuff_radius": 0.038, "trim_rows": 3,
    },
}

# Original smooth head finishes are measured from each generated body and
# skinned to its head bone. They replace the bundled cap-like hair meshes with
# distinct medieval silhouettes without copying a marketplace asset.
HEAD_FINISH_PROFILES = {
    "player": {
        "hair_style": "natural_close_crop", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.34,
        "tail_length": 0.00, "strand_ridges": 0,
    },
    "villager_maud": {
        "hair_style": "layered_bob", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.37,
        "tail_length": 0.00, "strand_ridges": 17,
    },
    "villager_osric": {
        "hair_style": "silver_crop", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.12,
        "tail_length": 0.00, "strand_ridges": 12,
    },
    "villager_elian": {
        "hair_style": "coiled_crop", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.18,
        "tail_length": 0.00, "strand_ridges": 19,
    },
    "villager_agnes": {
        "hair_style": "low_bob", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.31,
        "tail_length": 0.00, "strand_ridges": 14,
    },
    "villager_rowan": {
        "hair_style": "swept_back", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.46,
        "tail_length": 0.00, "strand_ridges": 16,
    },
    "villager_tomas": {
        "hair_style": "swept_crop", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.20,
        "tail_length": 0.00, "strand_ridges": 13,
    },
    "villager_helena": {
        "hair_style": "tight_curls", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.30,
        "tail_length": 0.00, "strand_ridges": 22,
    },
    "villager_bren": {
        "hair_style": "close_crop", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.10,
        "tail_length": 0.00, "strand_ridges": 11,
    },
    "villager_aelis": {
        "hair_style": "long_bob", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.34,
        "tail_length": 0.00, "strand_ridges": 18,
    },
    "villager_corin": {
        "hair_style": "receding_crop", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.02,
        "tail_length": 0.00, "strand_ridges": 10,
    },
    "villager_mira": {
        "hair_style": "side_part", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.28,
        "tail_length": 0.00, "strand_ridges": 16,
    },
    "villager_alden": {
        "hair_style": "weathered_crop", "beard_style": "none",
        "headwear_style": "none", "coverage": 1.16,
        "tail_length": 0.00, "strand_ridges": 14,
    },
}

# Narrow armature-skinned seams and laces make each fitted source tunic read as
# constructed clothing. No broad front/back sheet is generated here.
GARMENT_CONSTRUCTION_PROFILES = {
    "player": {"collar_rows": 2, "front_laces": 0, "shoulder_seams": 2},
    "villager_maud": {"collar_rows": 3, "front_laces": 4, "shoulder_seams": 1},
    "villager_osric": {"collar_rows": 1, "front_laces": 2, "shoulder_seams": 2},
    "villager_elian": {"collar_rows": 1, "front_laces": 5, "shoulder_seams": 2},
    "villager_agnes": {"collar_rows": 2, "front_laces": 3, "shoulder_seams": 1},
    "villager_rowan": {"collar_rows": 1, "front_laces": 4, "shoulder_seams": 1},
    "villager_tomas": {"collar_rows": 3, "front_laces": 3, "shoulder_seams": 2},
    "villager_helena": {"collar_rows": 2, "front_laces": 5, "shoulder_seams": 1},
    "villager_bren": {"collar_rows": 1, "front_laces": 2, "shoulder_seams": 2},
    "villager_aelis": {"collar_rows": 2, "front_laces": 4, "shoulder_seams": 1},
    "villager_corin": {"collar_rows": 1, "front_laces": 3, "shoulder_seams": 2},
    "villager_mira": {"collar_rows": 3, "front_laces": 5, "shoulder_seams": 1},
    "villager_alden": {"collar_rows": 2, "front_laces": 2, "shoulder_seams": 1},
}

CHARACTER_SPECS = {
    "player": {
        "female": True, "age": 0.42, "muscle": 0.42,
        "profile": (0.53, 0.48, 0.48), "ethnicity": (0.78, 0.10, 0.12),
        "skin": "middleage_caucasian_female.mhmat", "hair": "braid01.mhclo",
        "brow": "eyebrow004.mhclo", "dye": (0.30, 0.48, 0.20),
        "hair_color": (0.20, 0.105, 0.060), "tunic": (0.035, 0.020, 0.018),
        "garment_archetype": "fitted_work_tunic",
        "details": (("head-oval", 0.13), ("l-cheek-bones-incr", 0.08),
                    ("r-cheek-bones-incr", 0.08), ("chin-width-decr", 0.07),
                    ("nose-point-width-decr", 0.05), ("mouth-cupidsbow-incr", 0.06),
                    ("asym-eye-2-l", 0.025), ("asym-mouth-1-r", 0.020)),
    },
    "villager_maud": {
        "female": True, "age": 0.68, "muscle": 0.30,
        "profile": (0.42, 0.68, 0.24), "ethnicity": (0.84, 0.07, 0.09),
        "skin": "old_caucasian_female.mhmat", "hair": "braid01.mhclo",
        "brow": "eyebrow010.mhclo", "dye": (0.72, 0.28, 0.20),
        "hair_color": (0.38, 0.14, 0.07), "tunic": (0.110, -0.035, 0.080),
        "details": (("head-round", 0.28), ("l-cheek-volume-incr", 0.18),
                    ("r-cheek-volume-incr", 0.18), ("nose-width1-incr", 0.16),
                    ("mouth-laugh-lines-out", 0.12), ("asym-mouth-1-r", 0.035)),
        "role_layer": "steward_wool_mantle", "garment_archetype": "long_gored_tunic",
    },
    "villager_osric": {
        "female": False, "age": 0.78, "muscle": 0.48,
        "profile": (0.54, 0.61, 0.78), "ethnicity": (0.18, 0.08, 0.74),
        "skin": "old_asian_male.mhmat", "hair": "short04.mhclo",
        "brow": "eyebrow006.mhclo", "dye": (0.30, 0.53, 0.34),
        "hair_color": (0.34, 0.31, 0.27), "tunic": (0.025, 0.070, -0.025),
        "details": (("head-square", 0.26), ("nose-hump-incr", 0.20),
                    ("chin-prominent-incr", 0.18), ("l-eye-bag-incr", 0.12),
                    ("r-eye-bag-incr", 0.12), ("asym-jaw-2-l", 0.035)),
        "role_layer": "stable_work_harness", "garment_archetype": "fitted_work_tunic",
    },
    "villager_elian": {
        "female": False, "age": 0.38, "muscle": 0.58,
        "profile": (0.73, 0.34, 0.65), "ethnicity": (0.12, 0.82, 0.06),
        "skin": "middleage_african_male.mhmat", "hair": "short02.mhclo",
        "brow": "eyebrow002.mhclo", "dye": (0.56, 0.43, 0.27),
        "hair_color": (0.12, 0.075, 0.045), "tunic": (-0.015, 0.090, -0.040),
        "details": (("head-oval", 0.22), ("nose-scale-horiz-decr", 0.12),
                    ("l-cheek-bones-incr", 0.14), ("r-cheek-bones-incr", 0.14),
                    ("chin-height-incr", 0.12), ("asym-nose-3-r", 0.030)),
        "role_layer": "smith_leather_shoulder_apron", "garment_archetype": "short_surcoat",
    },
    "villager_agnes": {
        "female": True, "age": 0.54, "muscle": 0.34,
        "profile": (0.52, 0.62, 0.35), "ethnicity": (0.82, 0.08, 0.10),
        "skin": "middleage_caucasian_female.mhmat", "hair": "bob01.mhclo",
        "brow": "eyebrow009.mhclo", "dye": (0.63, 0.39, 0.24),
        "hair_color": (0.28, 0.17, 0.10), "tunic": (0.082, -0.015, 0.058),
        "details": (("head-oval", 0.18), ("nose-curve-concave", 0.08),
                    ("mouth-cupidsbow-incr", 0.08), ("chin-width-incr", 0.06),
                    ("asym-eye-2-l", 0.035)), "role_layer": "innkeeper_linen_apron",
        "garment_archetype": "apron_layered_tunic",
    },
    "villager_rowan": {
        "female": False, "age": 0.34, "muscle": 0.57,
        "profile": (0.65, 0.28, 0.80), "ethnicity": (0.78, 0.10, 0.12),
        "skin": "young_caucasian_male2.mhmat", "hair": "long01.mhclo",
        "brow": "eyebrow003.mhclo", "dye": (0.31, 0.47, 0.25),
        "hair_color": (0.20, 0.13, 0.08), "tunic": (-0.010, 0.075, -0.035),
        "details": (("head-rectangular", 0.18), ("chin-prominent-incr", 0.12),
                    ("nose-hump-incr", 0.12), ("l-cheek-bones-incr", 0.08),
                    ("r-cheek-bones-incr", 0.08), ("asym-cheek-1-l", 0.035)),
        "role_layer": "hunter_half_cloak", "garment_archetype": "travel_cloak_tunic",
    },
    "villager_tomas": {
        "female": False, "age": 0.55, "muscle": 0.38,
        "profile": (0.56, 0.59, 0.50), "ethnicity": (0.18, 0.10, 0.72),
        "skin": "middleage_asian_male.mhmat", "hair": "short01.mhclo",
        "brow": "eyebrow011.mhclo", "dye": (0.58, 0.46, 0.25),
        "hair_color": (0.23, 0.15, 0.09), "tunic": (0.048, 0.010, 0.030),
        "details": (("head-round", 0.18), ("l-cheek-volume-incr", 0.08),
                    ("r-cheek-volume-incr", 0.08), ("nose-width2-decr", 0.10),
                    ("asym-mouth-2-r", 0.035)), "role_layer": "merchant_wool_mantle",
        "garment_archetype": "merchant_mantle_tunic",
    },
    "villager_helena": {
        "female": True, "age": 0.76, "muscle": 0.27,
        "profile": (0.44, 0.48, 0.28), "ethnicity": (0.10, 0.84, 0.06),
        "skin": "old_african_female.mhmat", "hair": "afro01.mhclo",
        "brow": "eyebrow001.mhclo", "dye": (0.33, 0.49, 0.26),
        "hair_color": (0.15, 0.10, 0.07), "tunic": (0.095, -0.028, 0.068),
        "details": (("head-invertedtriangular", 0.16), ("l-eye-bag-incr", 0.14),
                    ("r-eye-bag-incr", 0.14), ("chin-width-decr", 0.10),
                    ("asym-brown-1-l", 0.030)), "role_layer": "herbalist_woven_wrap",
        "garment_archetype": "long_gored_tunic",
    },
    "villager_bren": {
        "female": False, "age": 0.36, "muscle": 0.68,
        "profile": (0.75, 0.66, 0.86), "ethnicity": (0.12, 0.82, 0.06),
        "skin": "young_african_male.mhmat", "hair": "short03.mhclo",
        "brow": "eyebrow008.mhclo", "dye": (0.30, 0.37, 0.52),
        "hair_color": (0.14, 0.095, 0.065), "tunic": (-0.020, 0.105, -0.045),
        "details": (("head-square", 0.20), ("chin-bones-incr", 0.14),
                    ("nose-width1-incr", 0.12), ("chin-width-incr", 0.10),
                    ("asym-jaw-1-r", 0.035)), "role_layer": "guard_short_surcoat",
        "garment_archetype": "short_surcoat",
    },
    "villager_aelis": {
        "female": True, "age": 0.29, "muscle": 0.45,
        "profile": (0.64, 0.42, 0.38), "ethnicity": (0.80, 0.09, 0.11),
        "skin": "young_caucasian_female2.mhmat", "hair": "ponytail01.mhclo",
        "brow": "eyebrow004.mhclo", "dye": (0.50, 0.39, 0.20),
        "hair_color": (0.42, 0.25, 0.11), "tunic": (0.065, 0.020, 0.038),
        "details": (("head-oval", 0.16), ("l-cheek-bones-incr", 0.12),
                    ("r-cheek-bones-incr", 0.12), ("chin-height-incr", 0.08),
                    ("asym-eye-5-l", 0.030)), "role_layer": "farmer_work_apron",
        "garment_archetype": "apron_layered_tunic",
    },
    "villager_corin": {
        "female": False, "age": 0.72, "muscle": 0.40,
        "profile": (0.47, 0.72, 0.58), "ethnicity": (0.82, 0.08, 0.10),
        "skin": "old_caucasian_male.mhmat", "hair": "short04.mhclo",
        "brow": "eyebrow005.mhclo", "dye": (0.45, 0.44, 0.40),
        "hair_color": (0.38, 0.35, 0.31), "tunic": (0.052, 0.045, 0.018),
        "details": (("head-rectangular", 0.18), ("chin-cleft-incr", 0.10),
                    ("nose-curve-convex", 0.12), ("l-eye-bag-incr", 0.12),
                    ("r-eye-bag-incr", 0.12), ("asym-nose-4-l", 0.035)),
        "role_layer": "miller_flour_apron", "garment_archetype": "fitted_work_tunic",
    },
    "villager_mira": {
        "female": True, "age": 0.25, "muscle": 0.36,
        "profile": (0.55, 0.34, 0.21), "ethnicity": (0.16, 0.08, 0.76),
        "skin": "young_asian_female.mhmat", "hair": "bob02.mhclo",
        "brow": "eyebrow012.mhclo", "dye": (0.48, 0.31, 0.54),
        "hair_color": (0.22, 0.12, 0.075), "tunic": (0.078, -0.010, 0.052),
        "details": (("head-round", 0.16), ("l-eye-epicanthus-in", 0.10),
                    ("r-eye-epicanthus-in", 0.10), ("nose-scale-horiz-decr", 0.09),
                    ("mouth-scale-horiz-decr", 0.07), ("asym-cheek-2-r", 0.030)),
        "role_layer": "weaver_shoulder_shawl", "garment_archetype": "merchant_mantle_tunic",
    },
    "villager_alden": {
        "female": False, "age": 0.80, "muscle": 0.44,
        "profile": (0.37, 0.54, 0.69), "ethnicity": (0.10, 0.84, 0.06),
        "skin": "old_african_male.mhmat", "hair": "short02.mhclo",
        "brow": "eyebrow007.mhclo", "dye": (0.27, 0.39, 0.43),
        "hair_color": (0.30, 0.29, 0.27), "tunic": (0.035, 0.050, 0.005),
        "details": (("head-diamond", 0.18), ("head-age-incr", 0.10),
                    ("nose-hump-incr", 0.14), ("l-eye-bag-incr", 0.15),
                    ("r-eye-bag-incr", 0.15), ("asym-temple-1-l", 0.035)),
        "role_layer": "ferryman_weather_mantle", "garment_archetype": "travel_cloak_tunic",
    },
    "bandit": {
        "female": False, "age": 0.36, "muscle": 0.62,
        "profile": (0.66, 0.55, 0.74), "ethnicity": (0.70, 0.18, 0.12),
        "skin": "middleage_caucasian_male.mhmat", "hair": "short03.mhclo",
        "brow": "eyebrow008.mhclo", "dye": (0.35, 0.20, 0.13),
        "hair_color": (0.18, 0.09, 0.05),
        "details": (("head-rectangular", 0.12), ("nose-hump-incr", 0.10)),
    },
}

IDENTITY_PROFILES = {
    variant: dict(zip(("height", "weight", "proportions"), spec["profile"]))
    for variant, spec in CHARACTER_SPECS.items()
}
IDENTITY_DETAILS = {variant: spec.get("details", ()) for variant, spec in CHARACTER_SPECS.items()}
HAIR_ASSETS = {variant: spec["hair"] for variant, spec in CHARACTER_SPECS.items()}
EYEBROW_ASSETS = {variant: spec["brow"] for variant, spec in CHARACTER_SPECS.items()}
REPLACED_SOURCE_HAIR_VARIANTS = {
    "player", "villager_maud", "villager_osric", "villager_elian",
    "villager_agnes", "villager_rowan", "villager_tomas", "villager_helena",
    "villager_bren", "villager_aelis", "villager_corin", "villager_mira",
    "villager_alden",
}
CHARACTER_LOD_RATIOS = (1.0, 0.52, 0.24)
# Read-only values captured from the last valid Maud GLB before the strict
# clearance pass. glTF Y is Blender Z (vertical) for these recorded extents.
CAPTURED_VILLAGER_HEAD_BOUNDS = {
    # crown, eye vertical min, eye vertical max
    "villager_aelis": (1.637837, 1.508749, 1.540251),
    "villager_agnes": (1.739432, 1.613835, 1.644099),
    "villager_alden": (1.563267, 1.443981, 1.474120),
    "villager_bren": (1.805898, 1.675082, 1.708964),
    "villager_corin": (1.590109, 1.469469, 1.500082),
    "villager_elian": (1.802426, 1.667921, 1.701654),
    "villager_helena": (1.743841, 1.618086, 1.647874),
    "villager_maud": (1.6799418926239014, 1.5584723949432373, 1.5879706144332886),
    "villager_mira": (1.430423, 1.318713, 1.346288),
    "villager_osric": (1.558068, 1.446379, 1.474249),
    "villager_rowan": (1.597847, 1.474153, 1.505888),
    "villager_tomas": (1.593100, 1.476489, 1.504878),
}
CAPTURED_MAUD_FAILED_GROUP_FRAME = {
    "eye": 1.573222, "visible_eye_top": 1.580222,
    "brow": 1.600722, "group_crown": 1.667413,
    "clearance": 0.066691, "crown_support": 24,
}
TUNIC_SILHOUETTES = {
    variant: spec["tunic"] for variant, spec in CHARACTER_SPECS.items() if "tunic" in spec
}

_EXPORTED_IDENTITY_DIMENSIONS: dict[str, Vector] = {}
_EXPORTED_IDENTITY_GEOMETRY: dict[str, str] = {}


def validate_identity_profiles() -> None:
    village_variants = VILLAGER_VARIANTS
    signatures = {
        tuple(IDENTITY_PROFILES[variant][key] for key in ("height", "weight", "proportions"))
        for variant in village_variants
    }
    if len(signatures) != len(village_variants):
        raise RuntimeError("Village identity macro profiles collapsed to duplicate values")
    for index, first in enumerate(village_variants):
        first_profile = IDENTITY_PROFILES[first]
        for second in village_variants[index + 1:]:
            second_profile = IDENTITY_PROFILES[second]
            separation = math.sqrt(sum(
                (first_profile[key] - second_profile[key]) ** 2
                for key in ("height", "weight", "proportions")
            ))
            if separation < 0.12:
                raise RuntimeError(
                    f"Village identity profiles are too similar: {first} vs {second} ({separation:.3f})"
                )
    if len({EYEBROW_ASSETS[variant] for variant in village_variants}) != len(village_variants):
        raise RuntimeError("Village identity brow sources must be unique")
    complete_signatures = {
        (IDENTITY_PROFILES[variant]["height"], IDENTITY_PROFILES[variant]["weight"],
         IDENTITY_PROFILES[variant]["proportions"], HAIR_ASSETS[variant],
         EYEBROW_ASSETS[variant], CHARACTER_SPECS[variant]["skin"],
         tuple(IDENTITY_DETAILS[variant]))
        for variant in village_variants
    }
    if len(complete_signatures) != len(village_variants):
        raise RuntimeError("Village identity source specifications contain a clone")
    village_archetypes = {
        CHARACTER_SPECS[variant].get("garment_archetype")
        for variant in village_variants
    }
    if None in village_archetypes or not village_archetypes.issubset(GARMENT_ARCHETYPES):
        raise RuntimeError("Every villager must select a known garment archetype")
    if len(village_archetypes) < 5:
        raise RuntimeError("Village wardrobe collapsed below five distinct silhouettes")


def mpfb_symbol(module_suffix: str, symbol: str):
    for module_name in list(sys.modules):
        if module_name.endswith(module_suffix):
            module = importlib.import_module(module_name)
            return getattr(module, symbol)
    raise RuntimeError(f"MPFB module is not loaded: {module_suffix}")


def reset_scene() -> None:
    bpy.ops.object.mode_set(mode="OBJECT") if bpy.context.object and bpy.context.object.mode != "OBJECT" else None
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    for datablocks in (bpy.data.meshes, bpy.data.armatures):
        for datablock in list(datablocks):
            if datablock.users == 0:
                datablocks.remove(datablock)
    # Actions use fake users so Blender preserves them through export. They must
    # still be cleared between variants or later GLBs accumulate every earlier
    # character's identically named clips.
    for clip in list(bpy.data.actions):
        bpy.data.actions.remove(clip, do_unlink=True)


def configure_body(basemesh: bpy.types.Object, variant: str, female: bool, age: float, muscle: float) -> None:
    target_service = mpfb_symbol("mpfb.services.targetservice", "TargetService")
    properties = mpfb_symbol("mpfb.entities.objectproperties", "HumanObjectProperties")
    properties.set_value("gender", 1.0 if female else 0.0, entity_reference=basemesh)
    properties.set_value("age", age, entity_reference=basemesh)
    properties.set_value("muscle", muscle, entity_reference=basemesh)
    identity = IDENTITY_PROFILES[variant]
    for property_name in ("height", "weight", "proportions"):
        properties.set_value(property_name, identity[property_name], entity_reference=basemesh)
    caucasian, african, asian = CHARACTER_SPECS[variant]["ethnicity"]
    properties.set_value("caucasian", caucasian, entity_reference=basemesh)
    properties.set_value("african", african, entity_reference=basemesh)
    properties.set_value("asian", asian, entity_reference=basemesh)
    target_service.reapply_macro_details(basemesh)

    # The stock MakeHuman female hands read substantially too large beside a
    # one-handed sword and shield at the close gameplay camera.  Use the CC0
    # MakeHuman hand targets before clothing/rig creation so the body, fitted
    # garments and game-engine skeleton all inherit one coherent proportion.
    # A restrained value preserves finger articulation and weapon contact.
    detail_stack = [
        {"target": target, "value": value}
        for target, value in IDENTITY_DETAILS.get(variant, ())
    ]
    if variant == "player":
        detail_stack.extend([
            {"target": "l-hand-scale-decr", "value": 0.24},
            {"target": "r-hand-scale-decr", "value": 0.24},
            {"target": "l-hand-fingers-diameter-decr", "value": 0.14},
            {"target": "r-hand-fingers-diameter-decr", "value": 0.14},
            # Low-amplitude age and plane definition keeps the heroine's face
            # human at the dialogue camera without changing her established
            # identity or animation rig.
            {"target": "l-eye-bag-incr", "value": 0.055},
            {"target": "r-eye-bag-incr", "value": 0.055},
            {"target": "mouth-laugh-lines-out", "value": 0.050},
            {"target": "chin-prominent-incr", "value": 0.035},
        ])
    for detail in detail_stack:
        if not target_service.target_full_path(detail["target"]):
            raise RuntimeError(f"Required bundled CC0 MakeHuman target is missing: {detail['target']}")
    if detail_stack:
        target_service.bulk_load_targets(basemesh, detail_stack)

    # Validate evaluated body geometry, not only profile constants. AABB
    # dimensions are not an identity signature: two genuinely different bodies
    # can share nearly the same overall height/width/depth (Rowan and Tomas do),
    # while their weight distribution, proportions and facial structure differ.
    # Hashing the quantized evaluated vertices still catches an actual collapsed
    # clone without rejecting realistic people who happen to occupy a similar
    # bounding box.
    evaluated = basemesh.evaluated_get(bpy.context.evaluated_depsgraph_get())
    dimensions = evaluated.dimensions.copy()
    evaluated_mesh = evaluated.to_mesh()
    try:
        geometry_digest = hashlib.sha256()
        for vertex in evaluated_mesh.vertices:
            geometry_digest.update(struct.pack(
                "<iii",
                *(round(float(coordinate) * 100000.0) for coordinate in vertex.co),
            ))
        geometry_sha256 = geometry_digest.hexdigest()
    finally:
        evaluated.to_mesh_clear()
    for other_variant, other_geometry_sha256 in _EXPORTED_IDENTITY_GEOMETRY.items():
        if variant.startswith("villager_") and other_variant.startswith("villager_"):
            if geometry_sha256 == other_geometry_sha256:
                raise RuntimeError(
                    f"Evaluated village body geometry collapsed to a clone: {variant} vs {other_variant}"
                )
    _EXPORTED_IDENTITY_DIMENSIONS[variant] = dimensions
    _EXPORTED_IDENTITY_GEOMETRY[variant] = geometry_sha256
    basemesh["identity_dimensions"] = tuple(round(float(value), 5) for value in dimensions)
    basemesh["identity_geometry_sha256"] = geometry_sha256


def add_asset(human_service, asset_service, basemesh, subdir: str, filename: str, asset_type: str) -> None:
    asset_path = asset_service.find_asset_absolute_path(filename, asset_subdir=subdir)
    if not asset_path:
        raise RuntimeError(f"Required MPFB CC0 asset is missing: {subdir}/{filename}")
    human_service.add_mhclo_asset(
        asset_path,
        basemesh,
        asset_type=asset_type,
        material_type="GAMEENGINE",
        set_up_rigging=True,
        import_weights=True,
    )


def _pbr_material(name: str, color: tuple[float, float, float, float], roughness: float,
                  metallic: float = 0.0) -> bpy.types.Material:
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    principled = material.node_tree.nodes.get("Principled BSDF")
    principled.inputs["Base Color"].default_value = color
    principled.inputs["Roughness"].default_value = roughness
    principled.inputs["Metallic"].default_value = metallic
    return material


def _tinted_wool_material(name: str, tint: tuple[float, float, float, float]) -> bpy.types.Material:
    source = next((image for image in bpy.data.images if "Mycenaean_Tunic_texture" in image.name), None)
    if source is None:
        material = _pbr_material(name, tint, 0.88)
        nodes = material.node_tree.nodes
        normal_size = 256
        normal_image = bpy.data.images.new(f"{name}_woven_normal", width=normal_size,
                                           height=normal_size, alpha=False)
        normal_pixels = array("f", [0.0]) * (normal_size * normal_size * 4)
        for y in range(normal_size):
            for x in range(normal_size):
                offset = (y * normal_size + x) * 4
                normal_pixels[offset] = 0.5 + 0.040 * math.sin(x * math.pi * 0.72)
                normal_pixels[offset + 1] = 0.5 + 0.034 * math.sin(y * math.pi * 0.68)
                normal_pixels[offset + 2] = 0.996
                normal_pixels[offset + 3] = 1.0
        normal_image.pixels.foreach_set(normal_pixels)
        normal_image.colorspace_settings.name = "Non-Color"
        normal_image.pack()
        normal_texture = nodes.new("ShaderNodeTexImage")
        normal_texture.image = normal_image
        normal_texture.image.colorspace_settings.name = "Non-Color"
        normal_map = nodes.new("ShaderNodeNormalMap")
        normal_map.inputs["Strength"].default_value = 0.42
        material.node_tree.links.new(normal_texture.outputs["Color"], normal_map.inputs["Color"])
        material.node_tree.links.new(normal_map.outputs["Normal"], nodes["Principled BSDF"].inputs["Normal"])
        return material
    source_image = source.copy()
    pixels = array("f", [0.0]) * len(source_image.pixels)
    source_image.pixels.foreach_get(pixels)
    width, height = source_image.size
    for offset in range(0, len(pixels), 4):
        pixel_index = offset // 4
        x = pixel_index % width
        y = pixel_index // width
        luminance = pixels[offset] * 0.2126 + pixels[offset + 1] * 0.7152 + pixels[offset + 2] * 0.0722
        shade = 0.32 if luminance < 0.12 else 0.52 + luminance * 0.92
        # The source cloth's broad values are retained while a restrained
        # warp/weft modulation keeps the garment from reading as one flat
        # green plastic sheet at the gameplay camera.
        weave = 0.92 + 0.045 * math.sin(x * 1.41) + 0.035 * math.sin(y * 1.77)
        wear = 0.95 + 0.05 * math.sin(x * 0.019 + y * 0.013)
        shade *= weave * wear
        pixels[offset] = min(1.0, tint[0] * shade)
        pixels[offset + 1] = min(1.0, tint[1] * shade)
        pixels[offset + 2] = min(1.0, tint[2] * shade)
    # ``Image.copy()`` retains the original file path.  glTF may therefore
    # reload and embed the untouched file instead of our edited pixels.  Move
    # the result into a generated datablock, as the hair and shield finish
    # passes already do, so the packed image is the sole export source.
    image = bpy.data.images.new(f"{name}_woven_diffuse", width=width,
                                height=height, alpha=True)
    image.colorspace_settings.name = source.colorspace_settings.name
    image.pixels.foreach_set(pixels)
    image.pack()
    bpy.data.images.remove(source_image)

    material = _pbr_material(name, (1.0, 1.0, 1.0, 1.0), 0.88)
    nodes = material.node_tree.nodes
    texture = nodes.new("ShaderNodeTexImage")
    texture.image = image
    material.node_tree.links.new(texture.outputs["Color"], nodes["Principled BSDF"].inputs["Base Color"])
    # A small woven normal map survives glTF export and gives direct light
    # enough micro-breakup to stop the tunic reading as a smooth rubber tube.
    normal_size = 512
    normal_image = bpy.data.images.new(f"{name}_woven_normal", width=normal_size,
                                       height=normal_size, alpha=False)
    normal_pixels = array("f", [0.0]) * (normal_size * normal_size * 4)
    for y in range(normal_size):
        for x in range(normal_size):
            offset = (y * normal_size + x) * 4
            nx = 0.5 + 0.055 * math.sin(x * math.pi * 0.92)
            ny = 0.5 + 0.045 * math.sin(y * math.pi * 0.83)
            normal_pixels[offset] = nx
            normal_pixels[offset + 1] = ny
            normal_pixels[offset + 2] = 0.992
            normal_pixels[offset + 3] = 1.0
    normal_image.pixels.foreach_set(normal_pixels)
    # Blender does not guarantee that a generated image's packed byte payload
    # observes a foreach_set write until the image is marked dirty. Without
    # this update every exported resident embedded a solid RGB(0,0,0) normal,
    # which Godot decoded into invalid tangent vectors and jagged black tears.
    normal_image.update()
    normal_image.colorspace_settings.name = "Non-Color"
    normal_image.pack()
    normal_texture = nodes.new("ShaderNodeTexImage")
    normal_texture.image = normal_image
    normal_texture.image.colorspace_settings.name = "Non-Color"
    normal_map = nodes.new("ShaderNodeNormalMap")
    normal_map.inputs["Strength"].default_value = 0.58
    material.node_tree.links.new(normal_texture.outputs["Color"], normal_map.inputs["Color"])
    material.node_tree.links.new(normal_map.outputs["Normal"], nodes["Principled BSDF"].inputs["Normal"])
    return material


def _procedural_wood_material(name: str) -> bpy.types.Material:
    """Build a restrained aged-oak PBR set for close-camera equipment.

    The texture is authored here rather than borrowed from a marketplace
    asset.  Planks follow the shield's vertical axis, with quiet pore/grain
    breakup, localized knots, dark seams and rubbed high spots.  Matching
    normal and roughness maps stop the face reading as flat painted plastic.
    """
    size = 1024
    image = bpy.data.images.new(f"{name}_oak_grain", width=size, height=size, alpha=False)
    pixels = array("f", [0.0]) * (size * size * 4)
    roughness_image = bpy.data.images.new(f"{name}_oak_roughness", width=size,
                                          height=size, alpha=False)
    roughness_pixels = array("f", [0.0]) * (size * size * 4)
    height = array("f", [0.0]) * (size * size)
    plank_width = size / 5.0
    knots = ((0.18, 0.28, 0.030), (0.43, 0.69, 0.024),
             (0.71, 0.43, 0.035), (0.86, 0.77, 0.022))
    for y in range(size):
        for x in range(size):
            offset = (y * size + x) * 4
            u, v = x / (size - 1), y / (size - 1)
            within_plank = (x % plank_width) / plank_width
            seam_distance = min(within_plank, 1.0 - within_plank)
            seam = seam_distance < 0.012
            # Long fibres run along the vertical plank axis.  Several
            # frequencies and a mild curl keep the grain irregular without
            # creating the painted zig-zags seen in the rejected capture.
            curl = math.sin(v * math.tau * 1.7 + u * 2.4) * 0.040
            fibre = (0.55 * math.sin((u + curl) * 118.0) +
                     0.25 * math.sin((u - curl * 0.6) * 287.0 + v * 8.0) +
                     0.12 * math.sin(u * 611.0 - v * 13.0))
            broad = 0.06 * math.sin(v * math.tau * 2.1 + u * 5.0)
            knot_value = 0.0
            knot_rings = 0.0
            for knot_u, knot_v, radius in knots:
                dx = (u - knot_u) / radius
                dy = (v - knot_v) / (radius * 2.8)
                distance = math.sqrt(dx * dx + dy * dy)
                if distance < 2.6:
                    influence = math.exp(-distance * distance * 0.65)
                    knot_value += influence
                    knot_rings += math.sin(distance * 16.0) * influence
            plank_shift = 0.025 * math.sin(math.floor(x / plank_width) * 5.73)
            value = 0.63 + broad + fibre * 0.095 + plank_shift
            value -= knot_value * 0.15
            value += knot_rings * 0.035
            if seam:
                value *= 0.48
            value = min(0.90, max(0.20, value))
            pixels[offset] = 0.235 * value
            pixels[offset + 1] = 0.128 * value
            pixels[offset + 2] = 0.061 * value
            pixels[offset + 3] = 1.0
            height[y * size + x] = value - (0.15 if seam else 0.0)
            roughness = min(0.90, max(0.58, 0.76 - fibre * 0.025 +
                                      knot_value * 0.065 + (0.08 if seam else 0.0)))
            roughness_pixels[offset] = roughness
            roughness_pixels[offset + 1] = roughness
            roughness_pixels[offset + 2] = roughness
            roughness_pixels[offset + 3] = 1.0
    image.pixels.foreach_set(pixels)
    image.pack()
    roughness_image.pixels.foreach_set(roughness_pixels)
    roughness_image.colorspace_settings.name = "Non-Color"
    roughness_image.pack()

    normal_image = bpy.data.images.new(f"{name}_oak_normal", width=size,
                                       height=size, alpha=False)
    normal_pixels = array("f", [0.0]) * (size * size * 4)
    for y in range(size):
        y0, y1 = max(0, y - 1), min(size - 1, y + 1)
        for x in range(size):
            x0, x1 = max(0, x - 1), min(size - 1, x + 1)
            dx = height[y * size + x1] - height[y * size + x0]
            dy = height[y1 * size + x] - height[y0 * size + x]
            nx, ny, nz = -dx * 2.6, -dy * 2.6, 1.0
            length = math.sqrt(nx * nx + ny * ny + nz * nz)
            offset = (y * size + x) * 4
            normal_pixels[offset] = nx / length * 0.5 + 0.5
            normal_pixels[offset + 1] = ny / length * 0.5 + 0.5
            normal_pixels[offset + 2] = nz / length * 0.5 + 0.5
            normal_pixels[offset + 3] = 1.0
    normal_image.pixels.foreach_set(normal_pixels)
    normal_image.colorspace_settings.name = "Non-Color"
    normal_image.pack()

    material = _pbr_material(name, (1.0, 1.0, 1.0, 1.0), 0.76)
    nodes = material.node_tree.nodes
    texture = nodes.new("ShaderNodeTexImage")
    texture.image = image
    roughness_texture = nodes.new("ShaderNodeTexImage")
    roughness_texture.image = roughness_image
    normal_texture = nodes.new("ShaderNodeTexImage")
    normal_texture.image = normal_image
    normal_map = nodes.new("ShaderNodeNormalMap")
    normal_map.inputs["Strength"].default_value = 0.52
    principled = nodes["Principled BSDF"]
    material.node_tree.links.new(texture.outputs["Color"], principled.inputs["Base Color"])
    material.node_tree.links.new(roughness_texture.outputs["Color"], principled.inputs["Roughness"])
    material.node_tree.links.new(normal_texture.outputs["Color"], normal_map.inputs["Color"])
    material.node_tree.links.new(normal_map.outputs["Normal"], principled.inputs["Normal"])
    return material


def _set_non_waxy_skin_response(material: bpy.types.Material,
                                principled: bpy.types.Node) -> None:
    """Keep exported skin matte and let photographed albedo carry facial form."""
    # Real skin is neither polished plastic nor chalk. Keep a broad diffuse
    # lobe while retaining enough specular response for pores and facial
    # planes to read under the production sun.
    principled.inputs["Roughness"].default_value = 0.78
    if "Specular IOR Level" in principled.inputs:
        # Blender's glTF exporter maps this socket to roughly twice the
        # KHR_materials_specular factor. This restrained value avoids the old
        # wax highlight without flattening the face into a clay mannequin.
        principled.inputs["Specular IOR Level"].default_value = 0.12
    if "Coat Weight" in principled.inputs:
        principled.inputs["Coat Weight"].default_value = 0.0
    # Blender 3.x called this socket Subsurface; Blender 4/5 calls it
    # Subsurface Weight. Explicitly zero either name so glTF cannot inherit a
    # waxy authoring default from MPFB.
    for socket_name in ("Subsurface Weight", "Subsurface"):
        if socket_name in principled.inputs:
            principled.inputs[socket_name].default_value = 0.0
    material["aldoria_skin_sss_default"] = 0.0
    material["aldoria_skin_finish"] = "matte_photographed_albedo"


def _warm_skin_material(material: bpy.types.Material, variant: str) -> None:
    if not material.use_nodes:
        return
    texture = next((node for node in material.node_tree.nodes
                    if node.type == "TEX_IMAGE" and node.image and
                    "diffuse" in node.image.name.lower()), None)
    if texture is None:
        return
    source_texture = texture.image
    source_image = source_texture.copy()
    if max(source_image.size) > 2048:
        source_image.scale(2048, 2048)
    pixels = array("f", [0.0]) * len(source_image.pixels)
    source_image.pixels.foreach_get(pixels)
    source_width, source_height = source_image.size
    original_luminance = array("f", [0.0]) * (source_width * source_height)
    for pixel_index in range(source_width * source_height):
        offset = pixel_index * 4
        original_luminance[pixel_index] = (
            pixels[offset] * 0.2126 + pixels[offset + 1] * 0.7152 +
            pixels[offset + 2] * 0.0722
        )
    for offset in range(0, len(pixels), 4):
        pixel_index = offset // 4
        x = pixel_index % source_width
        y = pixel_index // source_width
        red, green, blue = pixels[offset], pixels[offset + 1], pixels[offset + 2]
        luminance = original_luminance[pixel_index]
        sample_x0, sample_x1 = max(0, x - 2), min(source_width - 1, x + 2)
        sample_y0, sample_y1 = max(0, y - 2), min(source_height - 1, y + 2)
        neighbourhood = (
            original_luminance[y * source_width + sample_x0] +
            original_luminance[y * source_width + sample_x1] +
            original_luminance[sample_y0 * source_width + x] +
            original_luminance[sample_y1 * source_width + x]
        ) * 0.25
        detail = luminance - neighbourhood
        # Preserve the CC0 photographed face instead of compressing it into a
        # dark, uniform mask.  A conservative high-pass lift retains eyelids,
        # lips, freckles and expression lines under Godot's broad daylight.
        value_contrast = 1.04 if variant == "player" else 1.03
        # The previous player exposure plus runtime SSS pushed the forehead,
        # nose and cheek into the same pale value.  Keep the photographed atlas
        # in a natural mid range so those planes remain visible in open-sky
        # daylight instead of reading as wax.
        african_weight = CHARACTER_SPECS[variant]["ethnicity"][1]
        exposure = 0.72 if variant == "player" else 0.90 + african_weight * 0.12
        new_luminance = ((luminance - 0.42) * value_contrast + 0.42 +
                         detail * (0.25 if variant == "player" else 0.24))
        new_luminance = min(1.0, max(0.0, new_luminance * exposure))
        if variant == "player" and new_luminance > 0.70:
            # Compress only the top third of the atlas. This retains freckles,
            # lips and eyelids while preventing the forehead/nose/knuckles
            # from clipping to featureless white under the Forward+ sun.
            new_luminance = min(0.74, 0.68 + (new_luminance - 0.68) * 0.24)
        if variant != "player" and new_luminance > 0.80:
            new_luminance = min(0.86, 0.78 + (new_luminance - 0.78) * 0.34)
        color_contrast = 1.12 if variant == "player" else 1.03
        warmth = (1.00, 0.975, 0.94) if variant == "player" else (1.00, 0.985, 0.965)
        scale = new_luminance / max(0.01, luminance)
        pixels[offset] = min(1.0, max(0.0, (luminance + (red - luminance) * color_contrast) * scale * warmth[0]))
        pixels[offset + 1] = min(1.0, max(0.0, (luminance + (green - luminance) * color_contrast) * scale * warmth[1]))
        pixels[offset + 2] = min(1.0, max(0.0, (luminance + (blue - luminance) * color_contrast) * scale * warmth[2]))
    # A copied Blender image keeps its source filepath.  glTF is allowed to
    # reopen that path and would then ship the unprocessed atlas.  A generated
    # packed datablock guarantees the weathered pixels above are exported.
    image = bpy.data.images.new(f"{variant}_weathered_skin_diffuse",
                                width=source_width, height=source_height,
                                alpha=True)
    image.colorspace_settings.name = source_texture.colorspace_settings.name
    image.pixels.foreach_set(pixels)
    image.pack()
    bpy.data.images.remove(source_image)

    normal_size = 1024
    normal_image = bpy.data.images.new(f"{variant}_skin_micro_normal",
                                       width=normal_size, height=normal_size, alpha=False)
    normal_pixels = array("f", [0.0]) * (normal_size * normal_size * 4)
    step_x = max(1, source_width // normal_size)
    step_y = max(1, source_height // normal_size)

    roughness_image = bpy.data.images.new(f"{variant}_skin_roughness",
                                          width=normal_size, height=normal_size,
                                          alpha=False)
    roughness_pixels = array("f", [0.0]) * (normal_size * normal_size * 4)

    def sampled_luminance(px: int, py: int) -> float:
        px = max(0, min(source_width - 1, px))
        py = max(0, min(source_height - 1, py))
        index = (py * source_width + px) * 4
        return (pixels[index] * 0.2126 + pixels[index + 1] * 0.7152 +
                pixels[index + 2] * 0.0722)

    for y in range(normal_size):
        sy = y * step_y
        for x in range(normal_size):
            sx = x * step_x
            dx = sampled_luminance(sx + step_x, sy) - sampled_luminance(sx - step_x, sy)
            dy = sampled_luminance(sx, sy + step_y) - sampled_luminance(sx, sy - step_y)
            nx, ny, nz = -dx * 2.2, -dy * 2.2, 1.0
            length = math.sqrt(nx * nx + ny * ny + nz * nz)
            offset = (y * normal_size + x) * 4
            normal_pixels[offset] = nx / length * 0.5 + 0.5
            normal_pixels[offset + 1] = ny / length * 0.5 + 0.5
            normal_pixels[offset + 2] = nz / length * 0.5 + 0.5
            normal_pixels[offset + 3] = 1.0
            sample_index = (sy * source_width + sx) * 4
            red, green, blue = (pixels[sample_index], pixels[sample_index + 1],
                                pixels[sample_index + 2])
            luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
            redness = max(0.0, red - (green + blue) * 0.5)
            micro_contrast = min(0.20, abs(dx) + abs(dy))
            # Broad skin stays matte while lips and high-colour facial detail
            # receive a restrained softer lobe.  This is still derived solely
            # from the CC0 skin atlas and introduces no painted identity data.
            roughness = 0.78 + (0.45 - luminance) * 0.08 + micro_contrast * 0.16 - redness * 0.06
            roughness = min(0.88, max(0.68, roughness))
            roughness_pixels[offset] = roughness
            roughness_pixels[offset + 1] = roughness
            roughness_pixels[offset + 2] = roughness
            roughness_pixels[offset + 3] = 1.0
    normal_image.pixels.foreach_set(normal_pixels)
    normal_image.update()
    normal_image.colorspace_settings.name = "Non-Color"
    normal_image.pack()
    roughness_image.pixels.foreach_set(roughness_pixels)
    roughness_image.update()
    roughness_image.colorspace_settings.name = "Non-Color"
    roughness_image.pack()

    # Rebuild the runtime skin graph around the processed photographed albedo.
    # MPFB's authoring material contains multiple image nodes; glTF previously
    # selected the first one and silently bypassed this finish pass.
    nodes = material.node_tree.nodes
    nodes.clear()
    output = nodes.new("ShaderNodeOutputMaterial")
    principled = nodes.new("ShaderNodeBsdfPrincipled")
    color_texture = nodes.new("ShaderNodeTexImage")
    color_texture.image = image
    normal_texture = nodes.new("ShaderNodeTexImage")
    normal_texture.image = normal_image
    normal_texture.image.colorspace_settings.name = "Non-Color"
    roughness_texture = nodes.new("ShaderNodeTexImage")
    roughness_texture.image = roughness_image
    roughness_texture.image.colorspace_settings.name = "Non-Color"
    normal_map = nodes.new("ShaderNodeNormalMap")
    normal_map.inputs["Strength"].default_value = 0.24 if variant == "player" else 0.18
    _set_non_waxy_skin_response(material, principled)
    material.node_tree.links.new(color_texture.outputs["Color"], principled.inputs["Base Color"])
    if variant == "player":
        # The current serialized player proved both generated auxiliary maps
        # invalid in its shipped GLB: normal RGB is exactly (0,0,0), while the
        # ORM image is exactly (255,0,255), making roughness G=0 everywhere.
        # Keep the processed photographed albedo, but export bounded scalar
        # skin response until a verified non-corrupt map path exists.
        principled.inputs["Roughness"].default_value = 0.86
        if "Specular IOR Level" in principled.inputs:
            principled.inputs["Specular IOR Level"].default_value = 0.08
        material["aldoria_player_skin_aux_maps"] = "proven_corrupt_maps_disconnected"
    else:
        material.node_tree.links.new(
            roughness_texture.outputs["Color"], principled.inputs["Roughness"]
        )
        material.node_tree.links.new(normal_texture.outputs["Color"], normal_map.inputs["Color"])
        material.node_tree.links.new(normal_map.outputs["Normal"], principled.inputs["Normal"])
    material.node_tree.links.new(principled.outputs["BSDF"], output.inputs["Surface"])


def _finish_hair_material(material: bpy.types.Material, variant: str) -> None:
    """Preserve strand contrast so MPFB hair no longer reads as a helmet."""
    if not material or not material.use_nodes:
        return
    texture = next((node for node in material.node_tree.nodes
                    if node.type == "TEX_IMAGE" and node.image and
                    "diffuse" in node.image.name.lower()), None)
    if texture is not None:
        source_image = texture.image.copy()
        if max(source_image.size) > 1536:
            source_image.scale(1536, 1536)
        width, height = source_image.size
        pixels = array("f", [0.0]) * len(source_image.pixels)
        source_image.pixels.foreach_get(pixels)
        for offset in range(0, len(pixels), 4):
            red, green, blue = pixels[offset], pixels[offset + 1], pixels[offset + 2]
            luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
            # Remap the photographed strand luminance into a legible chestnut
            # range. The old near-black result hid every painted strand and
            # turned the scalp mesh into a helmet silhouette.
            lift = min(1.0, math.sqrt(max(0.0, luminance)) * 1.35)
            tone = CHARACTER_SPECS[variant]["hair_color"]
            source_channels = (red, green, blue)
            # Bake each resident's restrained, source-authored hair colour once.
            # Runtime material tinting is intentionally forbidden because it
            # turns a repeated mesh into twelve differently coloured clones.
            for channel in range(3):
                value = tone[channel] * (0.55 + lift * 1.15)
                pixels[offset + channel] = min(
                    1.0, value + source_channels[channel] * 0.08 + lift * 0.018)
        # A copied Blender image retains the source filepath, causing glTF to
        # silently export the untouched CC0 file. Put the authored pixels in a
        # new generated datablock so the strand lift actually reaches Godot.
        image = bpy.data.images.new(f"{variant}_hair_strands_diffuse",
                                    width=width, height=height, alpha=True)
        image.pixels.foreach_set(pixels)
        image.pack()
        # Keep a single explicit color/alpha path so glTF cannot select an
        # unrelated MPFB preview image.
        nodes = material.node_tree.nodes
        nodes.clear()
        output = nodes.new("ShaderNodeOutputMaterial")
        principled = nodes.new("ShaderNodeBsdfPrincipled")
        strand_texture = nodes.new("ShaderNodeTexImage")
        strand_texture.image = image
        normal_size = 512
        normal_image = bpy.data.images.new(f"{variant}_hair_strand_normal",
                                           width=normal_size, height=normal_size,
                                           alpha=False)
        normal_pixels = array("f", [0.0]) * (normal_size * normal_size * 4)
        source_width, source_height = image.size
        step_x = max(1, source_width // normal_size)
        step_y = max(1, source_height // normal_size)

        def hair_luminance(px: int, py: int) -> float:
            px = max(0, min(source_width - 1, px))
            py = max(0, min(source_height - 1, py))
            index = (py * source_width + px) * 4
            return (pixels[index] * 0.2126 + pixels[index + 1] * 0.7152 +
                    pixels[index + 2] * 0.0722)

        for y in range(normal_size):
            sy = y * step_y
            for x in range(normal_size):
                sx = x * step_x
                dx = hair_luminance(sx + step_x, sy) - hair_luminance(sx - step_x, sy)
                dy = hair_luminance(sx, sy + step_y) - hair_luminance(sx, sy - step_y)
                nx, ny, nz = -dx * 3.2, -dy * 3.2, 1.0
                length = math.sqrt(nx * nx + ny * ny + nz * nz)
                offset = (y * normal_size + x) * 4
                normal_pixels[offset] = nx / length * 0.5 + 0.5
                normal_pixels[offset + 1] = ny / length * 0.5 + 0.5
                normal_pixels[offset + 2] = nz / length * 0.5 + 0.5
                normal_pixels[offset + 3] = 1.0
        normal_image.pixels.foreach_set(normal_pixels)
        normal_image.colorspace_settings.name = "Non-Color"
        normal_image.pack()
        normal_texture = nodes.new("ShaderNodeTexImage")
        normal_texture.image = normal_image
        normal_texture.image.colorspace_settings.name = "Non-Color"
        normal_map = nodes.new("ShaderNodeNormalMap")
        normal_map.inputs["Strength"].default_value = 0.38
        principled.inputs["Roughness"].default_value = 0.88
        if "Specular IOR Level" in principled.inputs:
            principled.inputs["Specular IOR Level"].default_value = 0.035
        material.node_tree.links.new(strand_texture.outputs["Color"], principled.inputs["Base Color"])
        # The source ponytail mesh uses its own RGBA edge coverage. Forcing
        # those transparent texels opaque created the black block patches and
        # apparent bald holes seen in the real Godot close-up.
        material.node_tree.links.new(strand_texture.outputs["Alpha"], principled.inputs["Alpha"])
        material.node_tree.links.new(normal_texture.outputs["Color"], normal_map.inputs["Color"])
        material.node_tree.links.new(normal_map.outputs["Normal"], principled.inputs["Normal"])
        material.node_tree.links.new(principled.outputs["BSDF"], output.inputs["Surface"])
        if hasattr(material, "surface_render_method"):
            material.surface_render_method = "DITHERED"
        if variant == "player":
            material["aldoria_hair_coverage"] = "original_rgba_source_hair"


def _weathered_shield_albedo(source: bpy.types.Image) -> bpy.types.Image:
    """Derive clean, subdued oak from the licensed shield's base-colour map.

    The Poly Haven mesh, UVs, normal and ARM maps remain untouched.  Only the
    blood-red/white painted base colour is replaced because it reads as wet
    gore at gameplay distance.  Source luminance is retained as low-frequency
    wear while original grain, plank seams and knots are authored here.
    """
    # Use a genuinely generated datablock. ``source.copy()`` retains the
    # original JPG filepath, which made Blender's glTF exporter silently write
    # the old painted file even after its in-memory pixels were replaced.
    width, height = source.size
    pixels = array("f", [0.0]) * len(source.pixels)
    source.pixels.foreach_get(pixels)
    image = bpy.data.images.new("player_kite_shield_weathered_oak_diffuse",
                                width=width, height=height, alpha=False)
    plank_count = 7
    for offset in range(0, len(pixels), 4):
        pixel_index = offset // 4
        x = pixel_index % width
        y = pixel_index // width
        u = x / max(1, width - 1)
        v = y / max(1, height - 1)
        source_luminance = (pixels[offset] * 0.2126 +
                            pixels[offset + 1] * 0.7152 +
                            pixels[offset + 2] * 0.0722)
        plank_u = (u * plank_count) % 1.0
        seam_distance = min(plank_u, 1.0 - plank_u)
        seam = max(0.0, 1.0 - seam_distance / 0.035)
        plank_index = int(u * plank_count)
        # Long fibres and quieter cross-grain prevent a flat brown recolour.
        grain = (0.055 * math.sin(v * 155.0 + math.sin(u * 9.0) * 2.2) +
                 0.026 * math.sin(v * 387.0 + u * 23.0) +
                 0.018 * math.sin(v * 811.0 - u * 31.0))
        board_variation = 0.035 * math.sin(plank_index * 4.71)
        wear = (source_luminance - 0.5) * 0.055
        value = min(0.92, max(0.32, 0.69 + grain + board_variation + wear))
        value *= 1.0 - seam * 0.42
        # Restrained aged oak: warm enough to distinguish from iron trim, but
        # dark/matte enough to sit naturally beside the player's brown leather.
        pixels[offset] = 0.285 * value
        pixels[offset + 1] = 0.155 * value
        pixels[offset + 2] = 0.066 * value
        pixels[offset + 3] = 1.0
    image.pixels.foreach_set(pixels)
    image.pack()
    return image


def _skin_original_mesh(obj: bpy.types.Object, rig: bpy.types.Object,
                        weights: list[dict[str, float]], purpose: str) -> None:
    """Bind original exporter geometry to the CC0 armature with normalized weights."""
    if len(weights) != len(obj.data.vertices):
        raise RuntimeError(f"Weight count mismatch for {obj.name}: {len(weights)}")
    groups: dict[str, bpy.types.VertexGroup] = {}
    for vertex_index, influences in enumerate(weights):
        available = {
            bone_name: weight for bone_name, weight in influences.items()
            if weight > 0.0001 and bone_name in rig.data.bones
        }
        if not available:
            fallback = "spine_03" if "spine_03" in rig.data.bones else rig.data.bones[0].name
            available = {fallback: 1.0}
        # glTF's portable skinning contract is four joint influences. Select
        # the strongest four before normalization instead of relying on the
        # exporter to discard an arbitrary tail and emit a warning.
        available = dict(sorted(available.items(), key=lambda item: item[1], reverse=True)[:4])
        total = sum(available.values())
        for bone_name, weight in available.items():
            group = groups.get(bone_name)
            if group is None:
                group = obj.vertex_groups.new(name=bone_name)
                groups[bone_name] = group
            group.add([vertex_index], weight / total, "REPLACE")
    armature = obj.modifiers.new(name="Armature-skinned original garment", type="ARMATURE")
    armature.object = rig
    armature.use_vertex_groups = True
    # Blender's glTF exporter requires the armature to be the object parent of
    # every skinned mesh. Preserve the world transform while establishing that
    # relationship so the new garment does not jump in the rest pose.
    world = obj.matrix_world.copy()
    obj.parent = rig
    obj.parent_type = "OBJECT"
    obj.matrix_parent_inverse = rig.matrix_world.inverted()
    obj.matrix_world = world
    obj["aldoria_provenance"] = "original_generated_geometry"
    obj["aldoria_deformation"] = "normalized_armature_skin"
    obj["aldoria_finish_purpose"] = purpose


def _hammered_helmet_material(name: str) -> bpy.types.Material:
    """Create deterministic PBR iron with fine forged surface variation."""
    size = 256
    normal_image = bpy.data.images.new(f"{name}_hammered_normal", width=size,
                                       height=size, alpha=False)
    roughness_image = bpy.data.images.new(f"{name}_forged_roughness", width=size,
                                          height=size, alpha=False)
    normal_pixels = array("f", [0.0]) * (size * size * 4)
    roughness_pixels = array("f", [0.0]) * (size * size * 4)
    for y in range(size):
        v = y / size
        for x in range(size):
            u = x / size
            # Several incommensurate low-amplitude waves resemble shallow
            # hammer marks without introducing a tiled modern pattern.
            dx = (0.030 * math.cos(u * math.tau * 17.0 + v * 7.0) +
                  0.018 * math.cos(u * math.tau * 41.0 - v * 13.0) +
                  0.010 * math.cos((u + v) * math.tau * 73.0))
            dy = (0.028 * math.sin(v * math.tau * 19.0 + u * 5.0) +
                  0.016 * math.sin(v * math.tau * 37.0 - u * 11.0) +
                  0.011 * math.sin((u - v) * math.tau * 67.0))
            nx, ny, nz = -dx, -dy, 1.0
            length = math.sqrt(nx * nx + ny * ny + nz * nz)
            offset = (y * size + x) * 4
            normal_pixels[offset] = nx / length * 0.5 + 0.5
            normal_pixels[offset + 1] = ny / length * 0.5 + 0.5
            normal_pixels[offset + 2] = nz / length * 0.5 + 0.5
            normal_pixels[offset + 3] = 1.0
            roughness = 0.39 + 0.055 * math.sin(u * 91.0 + v * 47.0)
            roughness = min(0.50, max(0.32, roughness))
            roughness_pixels[offset] = roughness
            roughness_pixels[offset + 1] = roughness
            roughness_pixels[offset + 2] = roughness
            roughness_pixels[offset + 3] = 1.0
    normal_image.pixels.foreach_set(normal_pixels)
    normal_image.colorspace_settings.name = "Non-Color"
    normal_image.pack()
    roughness_image.pixels.foreach_set(roughness_pixels)
    roughness_image.colorspace_settings.name = "Non-Color"
    roughness_image.pack()

    material = _pbr_material(name, (0.105, 0.120, 0.136, 1.0), 0.40, 0.82)
    nodes = material.node_tree.nodes
    principled = nodes["Principled BSDF"]
    normal_texture = nodes.new("ShaderNodeTexImage")
    normal_texture.image = normal_image
    normal_texture.image.colorspace_settings.name = "Non-Color"
    roughness_texture = nodes.new("ShaderNodeTexImage")
    roughness_texture.image = roughness_image
    roughness_texture.image.colorspace_settings.name = "Non-Color"
    normal_map = nodes.new("ShaderNodeNormalMap")
    normal_map.inputs["Strength"].default_value = 0.46
    material.node_tree.links.new(normal_texture.outputs["Color"], normal_map.inputs["Color"])
    material.node_tree.links.new(normal_map.outputs["Normal"], principled.inputs["Normal"])
    material.node_tree.links.new(roughness_texture.outputs["Color"], principled.inputs["Roughness"])
    if "Specular IOR Level" in principled.inputs:
        principled.inputs["Specular IOR Level"].default_value = 0.34
    material["aldoria_metal_finish"] = "hammered_blackened_nasal_helmet"
    return material


def _add_player_fitted_coif(rig: bpy.types.Object,
                            hair: bpy.types.Object,
                            coif_material: bpy.types.Material) -> None:
    """Replace the source hair with a close, head-skinned linen arming coif."""
    if "head" not in rig.data.bones or not hair.data.vertices:
        raise RuntimeError("Player fitted headgear requires a skinned head and hair bounds")
    hair_points = [hair.matrix_world @ vertex.co for vertex in hair.data.vertices]
    top_z = max(point.z for point in hair_points)
    crown_points = [point for point in hair_points if point.z >= top_z - 0.22]
    if len(crown_points) < 96:
        raise RuntimeError("Player hair crown is too sparse to fit headgear")
    x_min, x_max = min(point.x for point in crown_points), max(point.x for point in crown_points)
    y_min, y_max = min(point.y for point in crown_points), max(point.y for point in crown_points)
    centre_x = (x_min + x_max) * 0.5
    centre_y = (y_min + y_max) * 0.5
    # The previous metal fallback used the full hair volume and started 20.5cm
    # below the crown.  That produced a bucket silhouette whose lower edge sat
    # across the eyes.  A textile coif is deliberately tighter and ends above
    # the brows, while its rear drape begins behind the temples.
    radius_x = min(0.108, max(0.094, (x_max - x_min) * 0.45))
    radius_y = min(0.118, max(0.101, (y_max - y_min) * 0.45))
    brow_z = top_z - 0.108
    dome_height = min(0.130, max(0.115, top_z - brow_z + 0.010))

    def add_dome(name: str, rx: float, ry: float, bottom_z: float,
                 height: float, segments: int, rings: int,
                 material: bpy.types.Material, purpose: str) -> bpy.types.Object:
        vertices: list[tuple[float, float, float]] = [(centre_x, centre_y, bottom_z + height)]
        uv_values: list[tuple[float, float]] = [(0.5, 1.0)]
        weights: list[dict[str, float]] = [{"head": 1.0}]
        faces: list[tuple[int, ...]] = []
        for ring in range(1, rings + 1):
            t = ring / rings
            phi = t * math.pi * 0.5
            radial = math.sin(phi)
            z = bottom_z + height * math.cos(phi)
            first = len(vertices)
            for segment in range(segments):
                angle = segment / segments * math.tau
                vertices.append((centre_x + rx * radial * math.cos(angle),
                                 centre_y + ry * radial * math.sin(angle), z))
                uv_values.append((segment / segments, 1.0 - t))
                weights.append({"head": 1.0})
            if ring == 1:
                for segment in range(segments):
                    faces.append((0, first + segment, first + (segment + 1) % segments))
            else:
                previous = first - segments
                for segment in range(segments):
                    nxt = (segment + 1) % segments
                    faces.append((previous + segment, first + segment,
                                  first + nxt, previous + nxt))
        mesh = bpy.data.meshes.new(f"{name}_mesh")
        mesh.from_pydata(vertices, [], faces)
        mesh.update()
        uv_layer = mesh.uv_layers.new(name="Fitted headgear UV")
        for loop in mesh.loops:
            uv_layer.data[loop.index].uv = uv_values[loop.vertex_index]
        obj = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(obj)
        mesh.materials.append(material)
        for polygon in mesh.polygons:
            polygon.use_smooth = True
        _skin_original_mesh(obj, rig, weights, purpose)
        return obj

    coif_rx, coif_ry = radius_x, radius_y
    coif = add_dome("player_fitted_linen_coif", coif_rx, coif_ry,
                    brow_z, dome_height, 64, 16,
                    coif_material, "head-skinned padded linen arming coif")
    coif["historical_pattern"] = "close_linen_arming_coif_open_above_brows"

    # A full circular skirt created rigid cheek plates in the close camera.
    # The final zero-budget fallback is therefore an anatomically fitted soft
    # skull-cap coif only: it conceals the alpha-card hair but never crosses the
    # eyes, ears, jaw or neck silhouette.
    bpy.data.objects.remove(hair, do_unlink=True)
    return

    # A continuous wrap protects the ears and nape but leaves a broad open
    # face. Its lower contour follows the jaw rather than forming a tube.
    wrap_segments, drop_rings = 64, 10
    face_half_angle = 1.35
    start_angle = -math.pi * 0.5 + face_half_angle
    end_angle = math.pi * 1.5 - face_half_angle
    wrap_vertices: list[tuple[float, float, float]] = []
    wrap_uvs: list[tuple[float, float]] = []
    wrap_weights: list[dict[str, float]] = []
    wrap_faces: list[tuple[int, int, int, int]] = []
    for ring in range(drop_rings):
        t = ring / (drop_rings - 1)
        radial_scale = 1.0 - 0.11 * t
        for segment in range(wrap_segments):
            u = segment / (wrap_segments - 1)
            angle = start_angle + (end_angle - start_angle) * u
            side_drop = 0.010 * abs(math.cos(angle))
            wrap_vertices.append((
                centre_x + coif_rx * radial_scale * math.cos(angle),
                centre_y + coif_ry * radial_scale * math.sin(angle),
                brow_z - 0.004 - 0.105 * t - side_drop * t,
            ))
            wrap_uvs.append((u, t))
            wrap_weights.append({"head": 1.0})
    for ring in range(drop_rings - 1):
        for segment in range(wrap_segments - 1):
            a = ring * wrap_segments + segment
            b = a + 1
            c = a + wrap_segments + 1
            d = a + wrap_segments
            wrap_faces.append((a, b, c, d))
    wrap_mesh = bpy.data.meshes.new("player_fitted_linen_coif_skirt_mesh")
    wrap_mesh.from_pydata(wrap_vertices, [], wrap_faces)
    wrap_mesh.update()
    wrap_uv_layer = wrap_mesh.uv_layers.new(name="Coif skirt UV")
    for loop in wrap_mesh.loops:
        wrap_uv_layer.data[loop.index].uv = wrap_uvs[loop.vertex_index]
    wrap = bpy.data.objects.new("player_fitted_linen_coif_skirt", wrap_mesh)
    bpy.context.collection.objects.link(wrap)
    wrap_mesh.materials.append(coif_material)
    for polygon in wrap_mesh.polygons:
        polygon.use_smooth = True
    _skin_original_mesh(wrap, rig, wrap_weights,
                        "head-skinned soft rear linen coif drape")

    # The bundled braid was useful only as a deterministic fitting envelope.
    # Keeping it under the coif caused alpha-card scalp islands and dark hard
    # seams at close range, so it must not enter the exported runtime mesh.
    bpy.data.objects.remove(hair, do_unlink=True)
    return

    helmet = add_dome("player_nasal_helmet_dome", radius_x, radius_y,
                      brow_z + 0.008, dome_height, 64, 16,
                      helmet_material, "head-skinned forged nasal helmet dome")
    helmet["historical_silhouette"] = "late_eleventh_century_nasal_helm"
    helmet["fit_bounds_m"] = (round(radius_x, 4), round(radius_y, 4),
                                round(dome_height, 4))

    # Rolled brow and crown bands are dense curved tubes integrated into the
    # same head skin, not floating bone-parented props.
    brow_points = [Vector((centre_x + radius_x * math.cos(i / 64 * math.tau),
                           centre_y + radius_y * math.sin(i / 64 * math.tau),
                           brow_z + 0.013)) for i in range(64)]
    brow_band = _add_weighted_tube(
        "player_nasal_helmet_rolled_brow", brow_points, [0.0055] * 64,
        [{"head": 1.0}] * 64, rig, helmet_material,
        "head-skinned forged rolled helmet brow", ring_segments=10, cyclic=True)
    brow_band["integrated_headgear"] = True

    band_samples, band_width_samples = 41, 5
    band_vertices: list[tuple[float, float, float]] = []
    band_uvs: list[tuple[float, float]] = []
    band_weights: list[dict[str, float]] = []
    for layer in range(2):
        for sample in range(band_samples):
            t = sample / (band_samples - 1)
            angle = t * math.pi
            outward = Vector((0.0, -math.cos(angle), math.sin(angle)))
            centre = Vector((centre_x,
                             centre_y - radius_y * math.cos(angle),
                             brow_z + 0.010 + dome_height * math.sin(angle)))
            centre += outward * (0.0025 + layer * 0.0035)
            for width_sample in range(band_width_samples):
                u = width_sample / (band_width_samples - 1)
                band_vertices.append(tuple(centre + Vector(((u - 0.5) * 0.018, 0.0, 0.0))))
                band_uvs.append((u, t))
                band_weights.append({"head": 1.0})
    band_faces: list[tuple[int, ...]] = []
    band_layer_size = band_samples * band_width_samples
    for layer in range(2):
        base = layer * band_layer_size
        for sample in range(band_samples - 1):
            for width_sample in range(band_width_samples - 1):
                a = base + sample * band_width_samples + width_sample
                quad = (a, a + 1, a + band_width_samples + 1,
                        a + band_width_samples)
                band_faces.append(quad if layer == 1 else tuple(reversed(quad)))
    for sample in range(band_samples - 1):
        for width_sample in (0, band_width_samples - 1):
            a = sample * band_width_samples + width_sample
            b = a + band_width_samples
            band_faces.append((a, a + band_layer_size,
                               b + band_layer_size, b))
    for width_sample in range(band_width_samples - 1):
        for sample in (0, band_samples - 1):
            a = sample * band_width_samples + width_sample
            b = a + 1
            band_faces.append((a, b, b + band_layer_size, a + band_layer_size))
    band_mesh = bpy.data.meshes.new("player_nasal_helmet_crown_band_mesh")
    band_mesh.from_pydata(band_vertices, [], band_faces)
    band_mesh.update()
    band_uv_layer = band_mesh.uv_layers.new(name="Helmet crown band UV")
    for loop in band_mesh.loops:
        band_uv_layer.data[loop.index].uv = band_uvs[loop.vertex_index]
    crown_band = bpy.data.objects.new("player_nasal_helmet_crown_band", band_mesh)
    bpy.context.collection.objects.link(crown_band)
    band_mesh.materials.append(helmet_material)
    for polygon in band_mesh.polygons:
        polygon.use_smooth = True
    _skin_original_mesh(crown_band, rig, band_weights,
                        "head-skinned forged crown reinforcement")
    crown_band["integrated_headgear"] = True

    # Tapered solid nasal plate, gently bowed away from the face. The front
    # remains open on both sides for clear expression and dialogue framing.
    rows, columns = 15, 9
    guard_vertices: list[tuple[float, float, float]] = []
    guard_uvs: list[tuple[float, float]] = []
    guard_weights: list[dict[str, float]] = []
    for layer in range(2):
        for row in range(rows):
            t = row / (rows - 1)
            width = 0.029 * (1.0 - t) + 0.012 * t
            z = brow_z + 0.020 - 0.158 * t
            bow = 0.0045 * math.sin(t * math.pi)
            y = centre_y - radius_y - 0.006 - bow - layer * 0.0045
            for column in range(columns):
                u = column / (columns - 1)
                guard_vertices.append((centre_x + (u - 0.5) * width * 2.0, y, z))
                guard_uvs.append((u, t))
                guard_weights.append({"head": 1.0})
    guard_faces: list[tuple[int, ...]] = []
    layer_size = rows * columns
    for layer in range(2):
        base = layer * layer_size
        for row in range(rows - 1):
            for column in range(columns - 1):
                a = base + row * columns + column
                quad = (a, a + 1, a + columns + 1, a + columns)
                guard_faces.append(quad if layer == 0 else tuple(reversed(quad)))
    for row in range(rows - 1):
        for column in (0, columns - 1):
            a = row * columns + column
            b = a + columns
            guard_faces.append((a, b, b + layer_size, a + layer_size))
    for column in range(columns - 1):
        for row in (0, rows - 1):
            a = row * columns + column
            b = a + 1
            guard_faces.append((a, a + layer_size, b + layer_size, b))
    guard_mesh = bpy.data.meshes.new("player_nasal_guard_mesh")
    guard_mesh.from_pydata(guard_vertices, [], guard_faces)
    guard_mesh.update()
    guard_uv_layer = guard_mesh.uv_layers.new(name="Nasal guard UV")
    for loop in guard_mesh.loops:
        guard_uv_layer.data[loop.index].uv = guard_uvs[loop.vertex_index]
    guard = bpy.data.objects.new("player_nasal_guard", guard_mesh)
    bpy.context.collection.objects.link(guard)
    guard_mesh.materials.append(helmet_material)
    for polygon in guard_mesh.polygons:
        polygon.use_smooth = True
    _skin_original_mesh(guard, rig, guard_weights,
                        "head-skinned tapered forged nasal guard")

    # Small forged rivets are joined into one skinned mesh to preserve the
    # authored silhouette without repeated loose objects.
    rivet_centres = (
        Vector((centre_x - radius_x * 0.56, centre_y - radius_y * 0.83, brow_z + 0.015)),
        Vector((centre_x + radius_x * 0.56, centre_y - radius_y * 0.83, brow_z + 0.015)),
        Vector((centre_x - 0.020, centre_y - radius_y - 0.011, brow_z + 0.009)),
        Vector((centre_x + 0.020, centre_y - radius_y - 0.011, brow_z + 0.009)),
    )
    rivet_vertices: list[tuple[float, float, float]] = []
    rivet_faces: list[tuple[int, ...]] = []
    rivet_weights: list[dict[str, float]] = []
    latitudes, longitudes, rivet_radius = 7, 14, 0.0062
    for centre in rivet_centres:
        top = len(rivet_vertices)
        rivet_vertices.append(tuple(centre + Vector((0.0, 0.0, rivet_radius))))
        rivet_weights.append({"head": 1.0})
        first_ring = len(rivet_vertices)
        for latitude in range(1, latitudes):
            phi = latitude / latitudes * math.pi
            for longitude in range(longitudes):
                theta = longitude / longitudes * math.tau
                rivet_vertices.append(tuple(centre + Vector((
                    math.sin(phi) * math.cos(theta) * rivet_radius,
                    math.sin(phi) * math.sin(theta) * rivet_radius,
                    math.cos(phi) * rivet_radius,
                ))))
                rivet_weights.append({"head": 1.0})
        bottom = len(rivet_vertices)
        rivet_vertices.append(tuple(centre + Vector((0.0, 0.0, -rivet_radius))))
        rivet_weights.append({"head": 1.0})
        for longitude in range(longitudes):
            nxt = (longitude + 1) % longitudes
            rivet_faces.append((top, first_ring + longitude, first_ring + nxt))
        for latitude in range(latitudes - 2):
            for longitude in range(longitudes):
                nxt = (longitude + 1) % longitudes
                a = first_ring + latitude * longitudes + longitude
                b = first_ring + latitude * longitudes + nxt
                c = first_ring + (latitude + 1) * longitudes + nxt
                d = first_ring + (latitude + 1) * longitudes + longitude
                rivet_faces.append((a, b, c, d))
        last_ring = first_ring + (latitudes - 2) * longitudes
        for longitude in range(longitudes):
            nxt = (longitude + 1) % longitudes
            rivet_faces.append((last_ring + longitude, bottom, last_ring + nxt))
    rivet_mesh = bpy.data.meshes.new("player_nasal_helmet_rivets_mesh")
    rivet_mesh.from_pydata(rivet_vertices, [], rivet_faces)
    rivet_mesh.update()
    rivets = bpy.data.objects.new("player_nasal_helmet_rivets", rivet_mesh)
    bpy.context.collection.objects.link(rivets)
    rivet_mesh.materials.append(helmet_material)
    for polygon in rivet_mesh.polygons:
        polygon.use_smooth = True
    _skin_original_mesh(rivets, rig, rivet_weights,
                        "head-skinned integrated forged helmet rivets")


def _add_player_tied_braid(rig: bpy.types.Object, hair_material: bpy.types.Material,
                           tie_material: bpy.types.Material) -> None:
    """Author a compact three-strand braid with shoulder-aware skin weights."""
    vertices: list[tuple[float, float, float]] = []
    faces: list[tuple[int, int, int, int]] = []
    uv_values: list[tuple[float, float]] = []
    vertex_weights: list[dict[str, float]] = []
    samples = 50
    ring_segments = 12
    strand_count = 3
    for strand in range(strand_count):
        phase = strand / strand_count * math.tau
        strand_first = len(vertices)
        for sample in range(samples):
            t = sample / (samples - 1)
            # Begin behind the character's right ear, arc outside the shoulder
            # cap, then return toward the upper chest.  The old near-straight
            # path cut through the shoulder in Idle/Block.  This lateral bow
            # keeps a clear cloth-sized gap while remaining visible from the
            # front and side evidence cameras.
            shoulder_arc = math.sin(t * math.pi) ** 1.25
            forward_ease = min(1.0, t * 1.75)
            forward_ease = forward_ease * forward_ease * (3.0 - 2.0 * forward_ease)
            centre_x = -0.088 - 0.078 * shoulder_arc - 0.026 * t
            centre_y = -0.030 - 0.118 * forward_ease
            centre_z = 1.492 - 0.332 * t + 0.012 * math.sin(t * math.pi)
            helix_radius = 0.0115 * (1.0 - t * 0.44)
            helix_angle = t * math.tau * 5.2 + phase
            strand_x = centre_x + math.cos(helix_angle) * helix_radius
            strand_y = centre_y + math.sin(helix_angle) * helix_radius * 0.72
            tube_radius = 0.0076 * (1.0 - t * 0.46)
            influences = {
                "head": 0.72 * (1.0 - t) ** 2.0,
                "spine_03": 0.26 + 0.42 * (1.0 - t),
                "clavicle_r": 0.12 + 0.30 * math.sin(t * math.pi),
                "spine_02": 0.06 + 0.52 * t ** 1.7,
            }
            for ring in range(ring_segments):
                ring_angle = ring / ring_segments * math.tau
                vertices.append((
                    strand_x + math.cos(ring_angle) * tube_radius,
                    strand_y + math.sin(ring_angle) * tube_radius,
                    centre_z,
                ))
                uv_values.append((ring / ring_segments, t * 4.0))
                vertex_weights.append(influences)
        for sample in range(samples - 1):
            ring_a = strand_first + sample * ring_segments
            ring_b = ring_a + ring_segments
            for ring in range(ring_segments):
                nxt = (ring + 1) % ring_segments
                faces.append((ring_a + ring, ring_a + nxt,
                              ring_b + nxt, ring_b + ring))

    mesh = bpy.data.meshes.new("player_tied_braid_mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    uv_layer = mesh.uv_layers.new(name="Hair strand UV")
    for loop in mesh.loops:
        uv_layer.data[loop.index].uv = uv_values[loop.vertex_index]
    braid = bpy.data.objects.new("player_tied_braid_hair", mesh)
    bpy.context.collection.objects.link(braid)
    for polygon in mesh.polygons:
        polygon.use_smooth = True
    mesh.materials.append(hair_material)
    _skin_original_mesh(braid, rig, vertex_weights, "compact weighted three-strand braid")
    braid["braid_length_m"] = 0.332
    braid["braid_clearance_m"] = 0.078

    # A narrow, irregular leather tie makes the end read as deliberately bound
    # hair rather than three loose tubes. It is authored directly and shares
    # the braid's torso/shoulder weights instead of following one rigid bone.
    tie_vertices: list[tuple[float, float, float]] = []
    tie_faces: list[tuple[int, int, int, int]] = []
    tie_weights: list[dict[str, float]] = []
    tie_major_segments, tie_minor_segments = 32, 8
    tie_centre = Vector((-0.114, -0.148, 1.164))
    for major in range(tie_major_segments):
        angle = major / tie_major_segments * math.tau
        irregularity = 1.0 + 0.035 * math.sin(angle * 7.0)
        for minor in range(tie_minor_segments):
            cross = minor / tie_minor_segments * math.tau
            radius = 0.0030
            tie_vertices.append((
                tie_centre.x + (0.0128 * irregularity + radius * math.cos(cross)) * math.cos(angle),
                tie_centre.y + (0.0100 * irregularity + radius * math.cos(cross)) * math.sin(angle),
                tie_centre.z + radius * math.sin(cross),
            ))
            tie_weights.append({"spine_03": 0.42, "clavicle_r": 0.22, "spine_02": 0.36})
    for major in range(tie_major_segments):
        next_major = (major + 1) % tie_major_segments
        for minor in range(tie_minor_segments):
            next_minor = (minor + 1) % tie_minor_segments
            a = major * tie_minor_segments + minor
            b = next_major * tie_minor_segments + minor
            c = next_major * tie_minor_segments + next_minor
            d = major * tie_minor_segments + next_minor
            tie_faces.append((a, b, c, d))
    tie_mesh = bpy.data.meshes.new("player_tied_braid_leather_binding_mesh")
    tie_mesh.from_pydata(tie_vertices, [], tie_faces)
    tie_mesh.update()
    tie = bpy.data.objects.new("player_tied_braid_leather_binding", tie_mesh)
    bpy.context.collection.objects.link(tie)
    tie.data.materials.append(tie_material)
    for polygon in tie.data.polygons:
        polygon.use_smooth = True
    _skin_original_mesh(tie, rig, tie_weights, "weighted braid binding")


def _finish_viking_material(material: bpy.types.Material, variant: str,
                            garment: str) -> None:
    """Retain the CC0 Viking artwork while recovering shadow detail."""
    if not material or not material.use_nodes:
        return
    image_nodes = [node for node in material.node_tree.nodes
                   if node.type == "TEX_IMAGE" and node.image]
    texture = next((node for node in image_nodes
                    if garment in node.image.name.lower()), None)
    if texture is None and image_nodes:
        texture = image_nodes[0]
    if texture is None:
        return
    source_texture = texture.image
    source_image = source_texture.copy()
    if max(source_image.size) > 2048:
        source_image.scale(2048, 2048)
    pixels = array("f", [0.0]) * len(source_image.pixels)
    source_image.pixels.foreach_get(pixels)
    source_width, source_height = source_image.size
    detail_lift = 0.052 if garment == "tunic" else 0.028
    # Keep the fitted CC0 outfit silhouette while giving village characters
    # distinct, plausible vegetable-dye palettes.  Saturated cloth pixels take
    # the dye; low-saturation mail/rivets retain their neutral metal colour.
    dye = CHARACTER_SPECS[variant].get("dye")
    for offset in range(0, len(pixels), 4):
        red, green, blue = pixels[offset], pixels[offset + 1], pixels[offset + 2]
        source_alpha = pixels[offset + 3]
        luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
        lifted = min(1.0, max(0.0, luminance * 1.10 +
                              math.sqrt(max(0.0, luminance)) * detail_lift + 0.008))
        if variant.startswith("villager_") and garment == "tunic":
            lifted = max(0.18, lifted)
        scale = lifted / max(0.008, luminance)
        lifted_rgb = (min(1.0, red * scale), min(1.0, green * scale),
                      min(1.0, blue * scale))
        saturation = max(lifted_rgb) - min(lifted_rgb)
        # Residents must not look like recoloured copies of the player's mail
        # shirt.  Retain source weave/luminance, but let each role's vegetable
        # dye dominate the tunic artwork and suppress the repeated bright crest.
        if dye and garment == "tunic" and variant.startswith("villager_"):
            dye_strength = 0.76
        else:
            dye_strength = (min(0.42, 0.10 + saturation * 0.72)
                            if dye and garment == "tunic" else 0.0)
        for channel in range(3):
            dyed = lifted * dye[channel] if dye else lifted_rgb[channel]
            pixels[offset + channel] = min(1.0, max(
                0.0, lifted_rgb[channel] * (1.0 - dye_strength) +
                dyed * dye_strength))
        # The source atlas contains transparent black padding. Forcing that
        # sampler opaque exposed the identical waist/chest blotch on every NPC.
        # Fill those UV texels with the resident's dark cloth dye before making
        # the material opaque, preserving topology without black corruption.
        if source_alpha < 0.96:
            base = dye if dye else (0.24, 0.20, 0.16)
            shade = 0.34 + 0.16 * lifted
            for channel in range(3):
                pixels[offset + channel] = base[channel] * shade
        pixels[offset + 3] = 1.0
    # Do not assign the edited file-backed copy to the material: glTF can
    # resolve its retained path and embed the original pixels.  Pack a fresh
    # generated image so the preserved/dyed result is deterministic.
    image = bpy.data.images.new(
        f"{variant}_viking_{garment}_preserved_diffuse",
        width=source_width, height=source_height, alpha=True)
    image.colorspace_settings.name = source_texture.colorspace_settings.name
    image.pixels.foreach_set(pixels)
    image.pack()
    bpy.data.images.remove(source_image)

    nodes = material.node_tree.nodes
    nodes.clear()
    output = nodes.new("ShaderNodeOutputMaterial")
    principled = nodes.new("ShaderNodeBsdfPrincipled")
    color_texture = nodes.new("ShaderNodeTexImage")
    color_texture.image = image
    # Derive a restrained cloth/leather micro-normal from the retained CC0
    # artwork.  This keeps mail links, seams and woven panels legible under a
    # moving gameplay light without inventing or borrowing another texture.
    normal_size = 512
    normal_image = bpy.data.images.new(f"{variant}_viking_{garment}_micro_normal",
                                       width=normal_size, height=normal_size,
                                       alpha=False)
    normal_pixels = array("f", [0.0]) * (normal_size * normal_size * 4)
    source_step_x = max(1, source_width // normal_size)
    source_step_y = max(1, source_height // normal_size)

    def cloth_luminance(px: int, py: int) -> float:
        px = max(0, min(source_width - 1, px))
        py = max(0, min(source_height - 1, py))
        index = (py * source_width + px) * 4
        return (pixels[index] * 0.2126 + pixels[index + 1] * 0.7152 +
                pixels[index + 2] * 0.0722)

    relief = 2.1 if garment == "tunic" else (1.35 if garment == "pants" else 1.65)
    for y in range(normal_size):
        source_y = y * source_step_y
        for x in range(normal_size):
            source_x = x * source_step_x
            dx = (cloth_luminance(source_x + source_step_x, source_y) -
                  cloth_luminance(source_x - source_step_x, source_y))
            dy = (cloth_luminance(source_x, source_y + source_step_y) -
                  cloth_luminance(source_x, source_y - source_step_y))
            # A low-amplitude cross weave breaks up broad sleeves and skirts;
            # the source luminance remains the dominant relief signal.
            if garment != "boots":
                dx += math.sin(x * math.pi * 0.47) * 0.008
                dy += math.sin(y * math.pi * 0.51) * 0.008
            nx, ny, nz = -dx * relief, -dy * relief, 1.0
            length = math.sqrt(nx * nx + ny * ny + nz * nz)
            offset = (y * normal_size + x) * 4
            normal_pixels[offset] = nx / length * 0.5 + 0.5
            normal_pixels[offset + 1] = ny / length * 0.5 + 0.5
            normal_pixels[offset + 2] = nz / length * 0.5 + 0.5
            normal_pixels[offset + 3] = 1.0
    normal_image.pixels.foreach_set(normal_pixels)
    normal_image.update()
    normal_image.colorspace_settings.name = "Non-Color"
    normal_image.pack()
    normal_texture = nodes.new("ShaderNodeTexImage")
    normal_texture.image = normal_image
    normal_texture.image.colorspace_settings.name = "Non-Color"
    normal_map = nodes.new("ShaderNodeNormalMap")
    normal_map.inputs["Strength"].default_value = (
        0.44 if garment == "tunic" else (0.31 if garment == "pants" else 0.38)
    )
    principled.inputs["Roughness"].default_value = (
        0.70 if garment == "tunic" else (0.84 if garment == "pants" else 0.76)
    )
    if "Specular IOR Level" in principled.inputs:
        principled.inputs["Specular IOR Level"].default_value = 0.22
    material.node_tree.links.new(color_texture.outputs["Color"], principled.inputs["Base Color"])
    material.node_tree.links.new(normal_texture.outputs["Color"], normal_map.inputs["Color"])
    material.node_tree.links.new(normal_map.outputs["Normal"], principled.inputs["Normal"])
    material.node_tree.links.new(principled.outputs["BSDF"], output.inputs["Surface"])
    _force_opaque_material(material)


def _finish_eye_material(material: bpy.types.Material, variant: str) -> None:
    """Repack the CC0 brown iris and enforce a natural opaque eye response."""
    if not material or not material.use_nodes:
        return
    image_nodes = [node for node in material.node_tree.nodes
                   if node.type == "TEX_IMAGE" and node.image]
    texture = next((node for node in image_nodes
                    if any(token in node.image.name.lower()
                           for token in ("brown_eye", "brown eye", "iris", "eye"))), None)
    if texture is None and image_nodes:
        texture = image_nodes[0]
    if texture is None:
        return
    source_texture = texture.image
    source_image = source_texture.copy()
    if max(source_image.size) > 1024:
        source_image.scale(1024, 1024)
    width, height = source_image.size
    pixels = array("f", [0.0]) * len(source_image.pixels)
    source_image.pixels.foreach_get(pixels)
    for offset in range(0, len(pixels), 4):
        red, green, blue = pixels[offset], pixels[offset + 1], pixels[offset + 2]
        luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
        chroma = max(red, green, blue) - min(red, green, blue)
        if luminance > 0.60 and chroma < 0.20:
            # Source eye values are stored in linear space. The former 0.40-
            # 0.52 range displayed nearly white under the production sun and
            # made every eye look self-lit. Keep a restrained off-white that
            # preserves the lid and iris contrast without any emission.
            value = min(0.30, 0.22 + (luminance - 0.60) * 0.12)
            pixels[offset] = value * 1.00
            pixels[offset + 1] = value * 0.965
            pixels[offset + 2] = value * 0.925
        else:
            # Preserve hue but deepen the iris and pupil separation. This is a
            # deterministic derivative of the bundled CC0 brown-eye artwork,
            # not a newly copied identity texture.
            contrast = min(1.0, max(0.0, (luminance - 0.035) * 1.16))
            scale = contrast / max(0.01, luminance)
            pixels[offset] = min(0.34, red * scale * 0.58)
            pixels[offset + 1] = min(0.24, green * scale * 0.52)
            pixels[offset + 2] = min(0.16, blue * scale * 0.46)
        pixels[offset + 3] = 1.0
    image = bpy.data.images.new(f"{variant}_brown_iris_sclera_diffuse",
                                width=width, height=height, alpha=False)
    image.colorspace_settings.name = source_texture.colorspace_settings.name
    image.pixels.foreach_set(pixels)
    image.pack()
    bpy.data.images.remove(source_image)

    nodes = material.node_tree.nodes
    nodes.clear()
    output = nodes.new("ShaderNodeOutputMaterial")
    principled = nodes.new("ShaderNodeBsdfPrincipled")
    color_texture = nodes.new("ShaderNodeTexImage")
    color_texture.image = image
    principled.inputs["Roughness"].default_value = 0.48
    if "Specular IOR Level" in principled.inputs:
        principled.inputs["Specular IOR Level"].default_value = 0.05
    if "Coat Weight" in principled.inputs:
        principled.inputs["Coat Weight"].default_value = 0.0
    if "Coat Roughness" in principled.inputs:
        principled.inputs["Coat Roughness"].default_value = 0.10
    if "Emission Color" in principled.inputs:
        principled.inputs["Emission Color"].default_value = (0.0, 0.0, 0.0, 1.0)
    if "Emission Strength" in principled.inputs:
        principled.inputs["Emission Strength"].default_value = 0.0
    material.node_tree.links.new(color_texture.outputs["Color"], principled.inputs["Base Color"])
    material.node_tree.links.new(principled.outputs["BSDF"], output.inputs["Surface"])
    material.name = f"{variant}_Natural_Brown_Eyes"
    material["aldoria_eye_contract"] = "opaque_textured_iris_glossy_non_emissive"
    material["aldoria_iris_source"] = "bundled_cc0_brown_eye_repacked"
    _force_opaque_material(material)


def _add_visible_irises(variant: str,
                        rig: bpy.types.Object,
                        eye_object: bpy.types.Object,
                        iris_material: bpy.types.Material,
                        pupil_material: bpy.types.Material) -> None:
    """Place dark, head-skinned iris/pupil geometry on measured eye fronts."""
    if "head" not in rig.data.bones or not eye_object.data.vertices:
        raise RuntimeError(f"{variant} irises require head bone and CC0 eye geometry")
    world_points = [eye_object.matrix_world @ vertex.co for vertex in eye_object.data.vertices]
    eye_groups = {
        "l": [point for point in world_points if point.x < 0.0],
        "r": [point for point in world_points if point.x >= 0.0],
    }
    vertices: list[tuple[float, float, float]] = []
    faces: list[tuple[int, ...]] = []
    weights: list[dict[str, float]] = []
    iris_face_indices: list[int] = []
    pupil_face_indices: list[int] = []
    segments = 32
    for side, points in eye_groups.items():
        if len(points) < 24:
            raise RuntimeError(f"{variant} {side} eye surface has insufficient geometry")
        x_min, x_max = min(point.x for point in points), max(point.x for point in points)
        z_min, z_max = min(point.z for point in points), max(point.z for point in points)
        centre_x = (x_min + x_max) * 0.5
        centre_z = (z_min + z_max) * 0.5
        # MakeHuman faces -Y in Blender; min Y is the visible corneal pole.
        visible_cornea_y = min(point.y for point in points)
        centre_y = visible_cornea_y - 0.0022
        outer_radius = min(0.0070, (x_max - x_min) * 0.33, (z_max - z_min) * 0.37)
        inner_radius = outer_radius * 0.40
        if outer_radius < 0.0042:
            raise RuntimeError(f"{variant} {side} iris radius collapsed: {outer_radius:.4f}m")
        first = len(vertices)
        for ring_radius in (outer_radius, inner_radius):
            for segment in range(segments):
                angle = segment / segments * math.tau
                vertices.append((
                    centre_x + math.cos(angle) * ring_radius,
                    centre_y,
                    centre_z + math.sin(angle) * ring_radius,
                ))
                weights.append({"head": 1.0})
        pupil_centre = len(vertices)
        vertices.append((centre_x, centre_y - 0.00015, centre_z))
        weights.append({"head": 1.0})
        for segment in range(segments):
            nxt = (segment + 1) % segments
            outer_a, outer_b = first + segment, first + nxt
            inner_a, inner_b = first + segments + segment, first + segments + nxt
            iris_face_indices.append(len(faces))
            faces.append((outer_a, outer_b, inner_b, inner_a))
        for segment in range(segments):
            nxt = (segment + 1) % segments
            pupil_face_indices.append(len(faces))
            faces.append((pupil_centre, first + segments + segment,
                          first + segments + nxt))
    mesh = bpy.data.meshes.new(f"{variant}_visible_irises_mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    mesh.materials.append(iris_material)
    mesh.materials.append(pupil_material)
    for polygon_index in iris_face_indices:
        mesh.polygons[polygon_index].material_index = 0
        mesh.polygons[polygon_index].use_smooth = True
    for polygon_index in pupil_face_indices:
        mesh.polygons[polygon_index].material_index = 1
        mesh.polygons[polygon_index].use_smooth = True
    irises = bpy.data.objects.new(f"{variant}_visible_irises", mesh)
    bpy.context.collection.objects.link(irises)
    _skin_original_mesh(irises, rig, weights,
                        "measured corneal-front dark iris and pupil geometry")
    irises["eye_readability_contract"] = "two_dark_irises_two_black_pupils"
    irises["iris_segments"] = segments


def _force_opaque_material(material: bpy.types.Material) -> None:
    """Disconnect unused source alpha without altering opaque RGB artwork."""
    if not material or not material.use_nodes:
        return
    principled = next((node for node in material.node_tree.nodes
                       if node.type == "BSDF_PRINCIPLED"), None)
    if principled is None or "Alpha" not in principled.inputs:
        return
    alpha = principled.inputs["Alpha"]
    for link in list(alpha.links):
        material.node_tree.links.remove(link)
    alpha.default_value = 1.0
    material["aldoria_alpha_contract"] = "opaque_rgb_texture"


def _validate_material_sampler_contract() -> None:
    """Prove every multi-image material uses one identical glTF sampler state.

    Blender 5.2 logs a sampler warning whenever glTF packs two sockets into one
    texture, even when both sockets use the same RGBA node or all channel images
    have identical sampler state. This validation makes that exact warning
    auditable; any genuinely mixed sampler state remains a hard export failure.
    """
    multi_image_materials: list[str] = []
    rgba_materials: list[str] = []

    def upstream_image_ids(socket: bpy.types.NodeSocket) -> set[int]:
        pending = [link.from_node for link in socket.links]
        visited: set[int] = set()
        images: set[int] = set()
        while pending:
            node = pending.pop()
            node_id = id(node)
            if node_id in visited:
                continue
            visited.add(node_id)
            if node.type == "TEX_IMAGE" and node.image:
                images.add(id(node.image))
                continue
            for input_socket in node.inputs:
                pending.extend(link.from_node for link in input_socket.links)
        return images

    for material in bpy.data.materials:
        if not material.use_nodes:
            continue
        image_nodes = [node for node in material.node_tree.nodes
                       if node.type == "TEX_IMAGE" and node.image]
        if len(image_nodes) > 1:
            states = {(node.interpolation, node.extension, node.projection)
                      for node in image_nodes}
            if len(states) != 1:
                raise RuntimeError(
                    f"Mixed image sampler state in {material.name}: {sorted(states)}"
                )
            material["aldoria_sampler_contract"] = "identical_linear_repeat_flat"
            multi_image_materials.append(material.name)
        principled = next((node for node in material.node_tree.nodes
                           if node.type == "BSDF_PRINCIPLED"), None)
        if principled is None or "Alpha" not in principled.inputs:
            continue
        alpha_links = list(principled.inputs["Alpha"].links)
        if alpha_links:
            alpha_images = upstream_image_ids(principled.inputs["Alpha"])
            base_images = upstream_image_ids(principled.inputs["Base Color"])
            if not alpha_images or not alpha_images.intersection(base_images):
                raise RuntimeError(
                    f"Transparent material does not share its RGBA image: {material.name}"
                )
            material["aldoria_sampler_contract"] = "single_rgba_node_color_alpha"
            rgba_materials.append(material.name)
    print("MPFB_SAMPLER_CONTRACT", len(multi_image_materials),
          sorted(multi_image_materials), len(rgba_materials), sorted(rgba_materials))


def _shape_viking_tunic(obj: bpy.types.Object, variant: str) -> None:
    """Apply a role archetype plus identity variation to the fitted CC0 tunic.

    This is a conservative source-topology deformation: UVs, skin weights and
    all authored seams/mail artwork remain untouched. Six profiles change the
    waist, shoulder, gore and hem instead of merely recolouring one outfit.
    """
    identity_profile = TUNIC_SILHOUETTES.get(variant)
    archetype_name = CHARACTER_SPECS[variant].get("garment_archetype")
    archetype = GARMENT_ARCHETYPES.get(archetype_name)
    if identity_profile is None or archetype is None or not obj.data.vertices:
        return
    identity_flare, identity_shoulder, identity_length = identity_profile
    hem_flare = archetype["hem_flare"] + identity_flare * 0.34
    shoulder_breadth = archetype["shoulder"] + identity_shoulder * 0.30
    hem_length = archetype["length"] + identity_length * 0.32
    waist_shape = archetype["waist"]
    front_drop = archetype["front_drop"]
    side_gore = archetype["side_gore"]
    z_min = min(vertex.co.z for vertex in obj.data.vertices)
    z_max = max(vertex.co.z for vertex in obj.data.vertices)
    x_max = max(abs(vertex.co.x) for vertex in obj.data.vertices)
    y_min = min(vertex.co.y for vertex in obj.data.vertices)
    y_max = max(vertex.co.y for vertex in obj.data.vertices)
    height = max(0.001, z_max - z_min)
    depth = max(0.001, y_max - y_min)
    centre_y = (y_min + y_max) * 0.5
    for vertex in obj.data.vertices:
        normalized_height = min(1.0, max(0.0, (vertex.co.z - z_min) / height))
        hem_weight = min(1.0, max(0.0, (0.58 - normalized_height) / 0.58))
        shoulder_weight = min(1.0, max(0.0, (normalized_height - 0.56) / 0.44))
        waist_weight = max(0.0, 1.0 - abs(normalized_height - 0.61) / 0.16)
        side_weight = min(1.0, abs(vertex.co.x) / max(0.001, x_max))
        front_weight = min(1.0, max(0.0, (centre_y - vertex.co.y) / (depth * 0.5)))
        width_scale = (1.0 + hem_flare * hem_weight ** 1.35 +
                       shoulder_breadth * shoulder_weight ** 1.25 +
                       waist_shape * waist_weight +
                       side_gore * side_weight ** 2.2 * hem_weight)
        if variant == "player":
            # The source tunic's unisex barrel cut overwhelmed the player's
            # shoulders and waist at close range. Retain the rigged source but
            # introduce an ergonomic waist and real hanging folds before the
            # padded/mail layers are added over it.
            width_scale -= 0.072 * waist_weight * (0.42 + 0.58 * side_weight)
        depth_scale = 1.0 + hem_flare * 0.24 * hem_weight + shoulder_breadth * 0.18 * shoulder_weight
        vertex.co.x *= width_scale
        vertex.co.y = centre_y + (vertex.co.y - centre_y) * depth_scale
        if variant == "player" and front_weight > 0.18:
            fold_envelope = max(0.0, 1.0 - abs(normalized_height - 0.48) / 0.48)
            vertex.co.y -= (
                0.0045 * math.sin(vertex.co.x / max(0.001, x_max) * math.pi * 7.0) *
                fold_envelope * front_weight
            )
        vertex.co.z -= (hem_length + front_drop * front_weight) * hem_weight ** 2.0
    obj.data.update()
    obj["identity_silhouette"] = (
        f"archetype={archetype_name};hem={hem_flare:.3f};shoulder={shoulder_breadth:.3f};"
        f"length={hem_length:.3f};waist={waist_shape:.3f};gore={side_gore:.3f}"
    )
    obj["garment_archetype"] = archetype_name
    obj["source_license"] = "CC0 source garment; original Aldoria silhouette deformation"
    if variant == "player":
        obj["player_tailoring_contract"] = "waist_taper_and_geometric_hanging_folds"


def _shape_viking_boots(obj: bpy.types.Object, variant: str) -> None:
    """Refine the CC0 boot into a grounded, stitched medieval silhouette."""
    archetype_name = CHARACTER_SPECS[variant].get("garment_archetype", "fitted_work_tunic")
    profile = GARMENT_ARCHETYPES[archetype_name]
    if not obj.data.vertices:
        return
    z_min = min(vertex.co.z for vertex in obj.data.vertices)
    z_max = max(vertex.co.z for vertex in obj.data.vertices)
    y_min = min(vertex.co.y for vertex in obj.data.vertices)
    y_max = max(vertex.co.y for vertex in obj.data.vertices)
    height = max(0.001, z_max - z_min)
    depth = max(0.001, y_max - y_min)
    sole_spread = 0.018 + profile["trim_rows"] * 0.003
    ankle_taper = 0.018 + max(0.0, -profile["waist"]) * 0.24
    toe_length = 0.010 + profile["side_gore"] * 0.16
    for vertex in obj.data.vertices:
        height_t = min(1.0, max(0.0, (vertex.co.z - z_min) / height))
        sole_weight = max(0.0, 1.0 - height_t / 0.14)
        ankle_weight = max(0.0, 1.0 - abs(height_t - 0.48) / 0.27)
        toe_weight = min(1.0, max(0.0, (y_max - vertex.co.y) / depth)) ** 2.0
        side_centre = 0.10 if vertex.co.x >= 0.0 else -0.10
        vertex.co.x = side_centre + (vertex.co.x - side_centre) * (
            1.0 + sole_spread * sole_weight - ankle_taper * ankle_weight)
        vertex.co.y -= toe_length * toe_weight * sole_weight
        vertex.co.z -= 0.0035 * sole_weight
    obj.data.update()
    obj["footwear_finish"] = (
        f"stitched_welt;archetype={archetype_name};sole={sole_spread:.3f};toe={toe_length:.3f}"
    )


def _shape_viking_hose(obj: bpy.types.Object, variant: str) -> None:
    """Break the lower hose's tube silhouette with fitted calf/knee tailoring."""
    if not obj.data.vertices:
        return
    z_min = min(vertex.co.z for vertex in obj.data.vertices)
    z_max = max(vertex.co.z for vertex in obj.data.vertices)
    height = max(0.001, z_max - z_min)
    side_centres: dict[int, tuple[float, float]] = {}
    for side in (-1, 1):
        side_vertices = [vertex.co for vertex in obj.data.vertices
                         if (-1 if vertex.co.x < 0.0 else 1) == side and
                         (vertex.co.z - z_min) / height <= 0.62]
        if side_vertices:
            side_centres[side] = (
                sum(point.x for point in side_vertices) / len(side_vertices),
                sum(point.y for point in side_vertices) / len(side_vertices),
            )
    for vertex in obj.data.vertices:
        height_t = min(1.0, max(0.0, (vertex.co.z - z_min) / height))
        if height_t > 0.68:
            continue
        side = -1 if vertex.co.x < 0.0 else 1
        centre_x, centre_y = side_centres.get(side, (side * 0.10, 0.0))
        ankle = math.exp(-((height_t - 0.12) / 0.13) ** 2)
        calf = math.exp(-((height_t - 0.34) / 0.18) ** 2)
        knee = math.exp(-((height_t - 0.56) / 0.095) ** 2)
        width_scale = 1.0 - 0.10 * ankle + 0.045 * calf - 0.025 * knee
        depth_scale = 1.0 - 0.065 * ankle + 0.025 * calf
        vertex.co.x = centre_x + (vertex.co.x - centre_x) * width_scale
        vertex.co.y = centre_y + (vertex.co.y - centre_y) * depth_scale
        # MakeHuman faces -Y. Subtle alternating compression folds around the
        # kneecap read in direct light without detaching from the skinned mesh.
        front_weight = max(
            0.0, min(1.0, (centre_y - vertex.co.y) / 0.055)
        )
        vertex.co.y -= (
            0.0042 * math.sin((height_t - 0.49) * math.pi * 28.0) *
            knee * front_weight
        )
    obj.data.update()
    obj["hose_tailoring"] = (
        "fitted_ankle;shaped_calf;articulated_knee_compression_folds"
    )


def _add_weighted_tube(name: str, points: list[Vector], radii: list[float],
                       sample_weights: list[dict[str, float]], rig: bpy.types.Object,
                       material: bpy.types.Material, purpose: str,
                       ring_segments: int = 8, cyclic: bool = False) -> bpy.types.Object:
    """Build a smooth, controlled-topology tube and bind every ring to the rig."""
    if len(points) < 2 or len(points) != len(radii) or len(points) != len(sample_weights):
        raise RuntimeError(f"Invalid weighted tube definition: {name}")
    vertices: list[tuple[float, float, float]] = []
    faces: list[tuple[int, int, int, int]] = []
    weights: list[dict[str, float]] = []
    for index, point in enumerate(points):
        previous = points[(index - 1) % len(points)] if cyclic else points[max(0, index - 1)]
        following = points[(index + 1) % len(points)] if cyclic else points[min(len(points) - 1, index + 1)]
        tangent = (following - previous).normalized()
        reference = Vector((0.0, 0.0, 1.0))
        if abs(tangent.dot(reference)) > 0.92:
            reference = Vector((0.0, 1.0, 0.0))
        normal_a = tangent.cross(reference).normalized()
        normal_b = tangent.cross(normal_a).normalized()
        for ring in range(ring_segments):
            angle = ring / ring_segments * math.tau
            offset = (normal_a * math.cos(angle) + normal_b * math.sin(angle)) * radii[index]
            vertices.append(tuple(point + offset))
            weights.append(sample_weights[index])
    segment_count = len(points) if cyclic else len(points) - 1
    for index in range(segment_count):
        next_index = (index + 1) % len(points)
        for ring in range(ring_segments):
            next_ring = (ring + 1) % ring_segments
            a = index * ring_segments + ring
            b = index * ring_segments + next_ring
            c = next_index * ring_segments + next_ring
            d = next_index * ring_segments + ring
            faces.append((a, b, c, d))
    mesh = bpy.data.meshes.new(f"{name}_mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    for polygon in mesh.polygons:
        polygon.use_smooth = True
    mesh.materials.append(material)
    _skin_original_mesh(obj, rig, weights, purpose)
    return obj


def _add_weighted_tube_bundle(
        name: str,
        strands: list[tuple[list[Vector], list[float], list[dict[str, float]]]],
        rig: bpy.types.Object, material: bpy.types.Material, purpose: str,
        ring_segments: int = 8) -> bpy.types.Object:
    """Combine many smooth strand/seam tubes into one skinned LOD source mesh."""
    vertices: list[tuple[float, float, float]] = []
    faces: list[tuple[int, int, int, int]] = []
    weights: list[dict[str, float]] = []
    for points, radii, sample_weights in strands:
        if len(points) < 2 or len(points) != len(radii) or len(points) != len(sample_weights):
            raise RuntimeError(f"Invalid weighted tube bundle strand: {name}")
        first_vertex = len(vertices)
        for index, point in enumerate(points):
            previous = points[max(0, index - 1)]
            following = points[min(len(points) - 1, index + 1)]
            tangent = (following - previous).normalized()
            reference = Vector((0.0, 0.0, 1.0))
            if abs(tangent.dot(reference)) > 0.92:
                reference = Vector((0.0, 1.0, 0.0))
            normal_a = tangent.cross(reference).normalized()
            normal_b = tangent.cross(normal_a).normalized()
            for ring in range(ring_segments):
                angle = ring / ring_segments * math.tau
                ring_offset = (
                    normal_a * math.cos(angle) + normal_b * math.sin(angle)
                ) * radii[index]
                vertices.append(tuple(point + ring_offset))
                weights.append(sample_weights[index])
        for index in range(len(points) - 1):
            ring_start = first_vertex + index * ring_segments
            next_start = ring_start + ring_segments
            for ring in range(ring_segments):
                nxt = (ring + 1) % ring_segments
                faces.append((
                    ring_start + ring, ring_start + nxt,
                    next_start + nxt, next_start + ring,
                ))
    if not vertices or not faces:
        raise RuntimeError(f"Empty weighted tube bundle: {name}")
    mesh = bpy.data.meshes.new(f"{name}_mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    for polygon in mesh.polygons:
        polygon.use_smooth = True
    mesh.materials.append(material)
    _skin_original_mesh(obj, rig, weights, purpose)
    return obj


def visible_eye_landmarks_from_extents(
        eye_width: float, eye_vertical_min: float, eye_vertical_max: float
) -> tuple[float, float, float]:
    """Match the visible iris/cornea landmark used by `_add_visible_irises`."""
    height = eye_vertical_max - eye_vertical_min
    iris_radius = min(0.0070, eye_width * 0.33, height * 0.37)
    if iris_radius < 0.0042:
        raise RuntimeError(
            f"Visible eye landmark radius collapsed: {iris_radius:.4f}m"
        )
    centre = (eye_vertical_min + eye_vertical_max) * 0.5
    return centre, centre + iris_radius, iris_radius


def _measured_head_frame(body: bpy.types.Object, rig: bpy.types.Object,
                         eye_object: bpy.types.Object) -> dict[str, object]:
    """Measure skull and facial landmarks in final rig/world coordinates."""
    if "head" not in rig.data.bones:
        raise RuntimeError("Authored head finish requires the head bone")
    head_group = body.vertex_groups.get("head")
    body_world_points = [
        body.matrix_world @ vertex.co for vertex in body.data.vertices
    ]
    measured: list[Vector] = []
    if head_group is not None:
        for vertex in body.data.vertices:
            assignment = next(
                (item for item in vertex.groups if item.group == head_group.index),
                None,
            )
            if assignment is not None and assignment.weight >= 0.24:
                measured.append(body.matrix_world @ vertex.co)
    eye_points = [eye_object.matrix_world @ vertex.co
                  for vertex in eye_object.data.vertices]
    if len(measured) < 80 or len(eye_points) < 32:
        raise RuntimeError(
            "Authored head finish lacks dense final-rig head/eye landmarks"
        )
    eye_groups = (
        [point for point in eye_points if point.x < 0.0],
        [point for point in eye_points if point.x >= 0.0],
    )
    visible_eye_landmarks = []
    eye_centres_x = []
    for points in eye_groups:
        if len(points) < 24:
            raise RuntimeError("Authored head finish eye side is incomplete")
        x_min, x_max = min(point.x for point in points), max(point.x for point in points)
        z_min, z_max = min(point.z for point in points), max(point.z for point in points)
        visible_eye_landmarks.append(
            visible_eye_landmarks_from_extents(x_max - x_min, z_min, z_max)
        )
        eye_centres_x.append((x_min + x_max) * 0.5)
    eye_x = sum(eye_centres_x) / len(eye_centres_x)
    eye_z = sum(item[0] for item in visible_eye_landmarks) / len(visible_eye_landmarks)
    # Do not use the top of the spherical eye mesh: its hidden upper hemisphere
    # inflated Maud's brow by ~7.75 mm. Use the same visible iris/cornea cap as
    # the authored iris geometry.
    eye_top_z = max(item[1] for item in visible_eye_landmarks)
    # Crown/scalp vertices on several MPFB morphs blend into neck/face groups
    # and fall below the former head-weight threshold. Use that trusted group
    # only to prove that the rig has dense head assignments, then spatially
    # select the final body mesh above the eyes. Do not reuse the weighted
    # group's Y envelope here: Maud's real crown is 12.529 mm behind it and
    # was consequently discarded. The tight X/Z head box cannot admit the
    # T-pose arms or torso at this height, while retaining the complete scalp.
    upper_head = [
        point for point in body_world_points
        if (eye_z - 0.040 <= point.z <= eye_z + 0.180 and
            abs(point.x - eye_x) <= 0.145)
    ]
    if len(upper_head) < 48:
        raise RuntimeError("Authored head finish cannot isolate the upper skull")
    # A few extreme MPFB age/weight combinations flatten the upper scalp by
    # only 3-5 mm even though the face remains correctly proportioned. Refine
    # that cap in the authored mesh instead of weakening the anatomy gate.
    initial_top_z = max(point.z for point in upper_head)
    initial_clearance = initial_top_z - (eye_top_z + 0.0205)
    if initial_clearance < 0.070:
        lift = 0.0705 - initial_clearance
        inverse_world = body.matrix_world.inverted()
        for vertex in body.data.vertices:
            point = body.matrix_world @ vertex.co
            if (abs(point.x - eye_x) <= 0.145 and
                    initial_top_z - 0.035 <= point.z <= initial_top_z):
                t = (point.z - (initial_top_z - 0.035)) / 0.035
                smooth = t * t * (3.0 - 2.0 * t)
                vertex.co = inverse_world @ (
                    point + Vector((0.0, 0.0, lift * smooth))
                )
        body.data.update()
        body_world_points = [
            body.matrix_world @ vertex.co for vertex in body.data.vertices
        ]
        upper_head = [
            point for point in body_world_points
            if (eye_z - 0.040 <= point.z <= eye_z + 0.180 and
                abs(point.x - eye_x) <= 0.145)
        ]
        print(
            "MPFB_CROWN_REFINEMENT", body.name,
            f"initial_clearance={initial_clearance:.6f}",
            f"lift={lift:.6f}",
        )
    x_min, x_max = min(point.x for point in upper_head), max(point.x for point in upper_head)
    y_min, y_max = min(point.y for point in upper_head), max(point.y for point in upper_head)
    # Head-group filtering already excludes body outliers. Maud's broad/old
    # morph places a legitimate crown cap in the top 0.5% of those vertices;
    # percentile clipping discarded 14.1 mm and falsely collapsed her skull.
    # Keep the measured crown maximum, but require a multi-vertex cap within
    # 4 mm so a single corrupt spike still fails closed.
    head_top_z = max(point.z for point in upper_head)
    crown_support = [
        point for point in upper_head if point.z >= head_top_z - 0.004
    ]
    if len(crown_support) < 4:
        raise RuntimeError(
            f"Authored head crown is unsupported: {len(crown_support)} vertices"
        )
    radius_x = min(0.088, max(0.073, (x_max - x_min) * 0.50))
    radius_y = min(0.100, max(0.082, (y_max - y_min) * 0.50))
    radius_z = min(0.112, max(0.086, head_top_z - eye_z - 0.008))
    centre = Vector((
        eye_x, (y_min + y_max) * 0.5, head_top_z - radius_z,
    ))
    # Facial vertices can also have blended jaw/neck weights on small MPFB
    # morphs. Isolate the final face spatially, using the weighted group only
    # as the earlier density/rig sanity check.
    face_candidates = [
        point for point in body_world_points
        if (abs(point.x - eye_x) <= radius_x * 1.08 and
            eye_z - 0.160 <= point.z <= eye_top_z + 0.030)
    ]
    if len(face_candidates) < 48:
        raise RuntimeError("Authored head finish cannot isolate face candidates")
    face_front_y = min(point.y for point in face_candidates)
    face_points = [
        point for point in face_candidates
        if (point.y <= face_front_y + 0.072 and
            point.z <= eye_top_z + 0.030)
    ]
    if len(face_points) < 36:
        raise RuntimeError("Authored head finish cannot isolate the face surface")
    raw_chin_z = min(point.z for point in face_points)
    chin_z = min(eye_z - 0.090, max(eye_z - 0.138, raw_chin_z))
    mouth_z = chin_z + 0.044
    # 20.5 mm above the visible corneal cap remains above the eyebrow on the
    # captured morphs while preserving >=70 mm of real brow-to-crown skull.
    # The former 26 mm double-counted hidden eye-globe height on short crowns.
    brow_clear_z = eye_top_z + 0.0205
    frame = {
        "centre": centre,
        "radius_x": radius_x, "radius_y": radius_y, "radius_z": radius_z,
        "head_top_z": head_top_z, "brow_clear_z": brow_clear_z,
        "eye_z": eye_z, "mouth_z": mouth_z, "chin_z": chin_z,
        # Keep the actual final-morph scalp samples.  An ideal ellipsoid alone
        # can sit several millimetres inside the MakeHuman temple and nape;
        # that made only the tips of the former close-crop tetrahedra visible.
        "scalp_points": upper_head,
        "face_points": face_points,
        # MakeHuman faces -Y in Blender.
        "front_y": face_front_y,
    }
    print(
        "MPFB_HEAD_LANDMARKS", body.name,
        f"eye={eye_z:.6f}", f"visible_eye_top={eye_top_z:.6f}",
        f"brow={brow_clear_z:.6f}", f"crown={head_top_z:.6f}",
        f"clearance={head_top_z - brow_clear_z:.6f}",
        f"crown_support={len(crown_support)}",
        f"radii={radius_x:.6f}/{radius_y:.6f}/{radius_z:.6f}",
    )
    validate_head_finish_landmarks(frame)
    return frame


def validate_head_finish_landmarks(frame: dict[str, object]) -> None:
    """Fail closed before generating any face-adjacent hair or cloth geometry."""
    required = (
        "radius_x", "radius_y", "radius_z", "head_top_z",
        "brow_clear_z", "eye_z", "mouth_z", "chin_z",
    )
    if any(name not in frame for name in required):
        raise RuntimeError("Authored head landmark frame is incomplete")
    if not (0.070 <= float(frame["radius_x"]) <= 0.090 and
            0.080 <= float(frame["radius_y"]) <= 0.102 and
            0.084 <= float(frame["radius_z"]) <= 0.114):
        raise RuntimeError("Authored head radii escaped realistic adult bounds")
    if float(frame["brow_clear_z"]) <= float(frame["eye_z"]) + 0.020:
        raise RuntimeError("Authored hairline does not clear the eyes")
    if float(frame["head_top_z"]) - float(frame["brow_clear_z"]) < 0.070:
        raise RuntimeError("Authored brow-to-crown span collapsed")
    if not (float(frame["chin_z"]) < float(frame["mouth_z"]) <
            float(frame["eye_z"])):
        raise RuntimeError("Authored facial landmark order is invalid")


def _nearest_face_surface_y(frame: dict[str, object], x: float, z: float) -> float:
    face_points = frame["face_points"]
    nearest = sorted(
        face_points,
        key=lambda point: (point.x - x) ** 2 + (point.z - z) ** 2,
    )[:12]
    if len(nearest) < 4:
        raise RuntimeError("Authored facial hair lost face-surface samples")
    # MakeHuman faces -Y. Use the forward quartile instead of the nose-tip
    # minimum so cheek/jaw hair follows local anatomy without floating.
    forward = sorted(point.y for point in nearest)[:4]
    return sum(forward) / len(forward)


def _authored_hair_material(variant: str) -> bpy.types.Material:
    tone = CHARACTER_SPECS[variant]["hair_color"]
    authored_roughness = 0.72 if variant == "player" else 0.76
    material = _pbr_material(
        f"{variant}_authored_hair_material",
        (tone[0], tone[1], tone[2], 1.0), authored_roughness, 0.0,
    )
    principled = material.node_tree.nodes.get("Principled BSDF")
    if principled is not None and "Specular IOR Level" in principled.inputs:
        principled.inputs["Specular IOR Level"].default_value = 0.18
    # Blender renamed the socket between supported versions. Whichever name is
    # present exports the same restrained directional fibre response.
    for anisotropy_socket in ("Anisotropic IOR Level", "Anisotropic"):
        if principled is not None and anisotropy_socket in principled.inputs:
            principled.inputs[anisotropy_socket].default_value = (
                0.34 if variant == "player" else 0.26
            )
    if principled is not None and "Anisotropic Rotation" in principled.inputs:
        principled.inputs["Anisotropic Rotation"].default_value = 0.12
    # A uniform base colour makes even detailed fitted hair read as rubber.
    # Bake irregular root-to-tip fibre groups into the deterministic UV space
    # shared by shells and the player's measured close-crop surface. The incommensurate
    # frequencies avoid barcode stripes while preserving flow at 1080p.
    colour_size = 512
    colour_image = bpy.data.images.new(
        f"{variant}_authored_hair_fibre_albedo",
        width=colour_size, height=colour_size, alpha=False,
    )
    colour_pixels = array("f", [0.0]) * (colour_size * colour_size * 4)
    seed = sum(ord(character) for character in variant)
    for y in range(colour_size):
        v = y / (colour_size - 1)
        root_shadow = 0.88 + 0.12 * v
        for x in range(colour_size):
            u = x / (colour_size - 1)
            phase = u * math.tau
            fine = math.sin(phase * 113.0 + math.sin(v * 19.0 + seed) * 1.7)
            medium = math.sin(phase * 47.0 - v * 31.0 + seed * 0.17)
            broad = math.sin(phase * 13.0 + v * 8.0 + seed * 0.07)
            fibre = 0.94 + fine * 0.055 + medium * 0.040 + broad * 0.025
            value = max(0.72, min(1.12, fibre * root_shadow))
            offset = (y * colour_size + x) * 4
            colour_pixels[offset] = min(1.0, tone[0] * value + 0.008 * max(0.0, fine))
            colour_pixels[offset + 1] = min(1.0, tone[1] * value + 0.004 * max(0.0, medium))
            colour_pixels[offset + 2] = min(1.0, tone[2] * value)
            colour_pixels[offset + 3] = 1.0
    colour_image.pixels.foreach_set(colour_pixels)
    colour_image.pack()
    colour_texture = material.node_tree.nodes.new("ShaderNodeTexImage")
    colour_texture.image = colour_image
    material.node_tree.links.new(
        colour_texture.outputs["Color"], principled.inputs["Base Color"]
    )
    # Directional micro-normal breakup keeps fitted hair surfaces from reading
    # as featureless plastic. It is original, packed,
    # and uses deterministic scalp UVs.
    normal_size = 256
    normal_image = bpy.data.images.new(
        f"{variant}_authored_hair_micro_normal",
        width=normal_size, height=normal_size, alpha=False,
    )
    normal_pixels = array("f", [0.0]) * (normal_size * normal_size * 4)
    for y in range(normal_size):
        for x in range(normal_size):
            offset = (y * normal_size + x) * 4
            fibre = math.sin((x * 0.43 + y * 1.71) * math.pi)
            cross = math.sin((x * 1.83 - y * 0.21) * math.pi) * 0.35
            normal_pixels[offset] = 0.5 + 0.055 * fibre
            normal_pixels[offset + 1] = 0.5 + 0.030 * cross
            normal_pixels[offset + 2] = 0.996
            normal_pixels[offset + 3] = 1.0
    normal_image.pixels.foreach_set(normal_pixels)
    normal_image.colorspace_settings.name = "Non-Color"
    normal_image.pack()
    normal_texture = material.node_tree.nodes.new("ShaderNodeTexImage")
    normal_texture.image = normal_image
    normal_texture.image.colorspace_settings.name = "Non-Color"
    normal_map = material.node_tree.nodes.new("ShaderNodeNormalMap")
    normal_map.inputs["Strength"].default_value = 0.38
    material.node_tree.links.new(normal_texture.outputs["Color"], normal_map.inputs["Color"])
    material.node_tree.links.new(normal_map.outputs["Normal"], principled.inputs["Normal"])
    roughness_image = bpy.data.images.new(
        f"{variant}_authored_hair_directional_roughness",
        width=normal_size, height=normal_size, alpha=False,
    )
    roughness_pixels = array("f", [0.0]) * (normal_size * normal_size * 4)
    for y in range(normal_size):
        for x in range(normal_size):
            offset = (y * normal_size + x) * 4
            directional = math.sin(x * 0.47 + y * 0.11 + seed * 0.03)
            crossgrain = math.sin(x * 0.09 - y * 0.73) * 0.45
            value = max(0.62, min(0.84, authored_roughness +
                                  directional * 0.042 + crossgrain * 0.022))
            roughness_pixels[offset] = value
            roughness_pixels[offset + 1] = value
            roughness_pixels[offset + 2] = value
            roughness_pixels[offset + 3] = 1.0
    roughness_image.pixels.foreach_set(roughness_pixels)
    roughness_image.colorspace_settings.name = "Non-Color"
    roughness_image.pack()
    roughness_texture = material.node_tree.nodes.new("ShaderNodeTexImage")
    roughness_texture.image = roughness_image
    roughness_texture.image.colorspace_settings.name = "Non-Color"
    material.node_tree.links.new(
        roughness_texture.outputs["Color"], principled.inputs["Roughness"]
    )
    material["source_license"] = "Original Aldoria procedural geometry and PBR"
    material["hair_response"] = "natural_brown_directional_microtexture_and_roughness"
    if variant == "player":
        material["player_hair_colour_response"] = (
            "natural_chestnut_brown_no_black_crush"
        )
    return material


def _add_head_shell(name: str, rig: bpy.types.Object,
                    frame: dict[str, object], material: bpy.types.Material,
                    coverage: float, scale: tuple[float, float, float],
                    purpose: str, scallop_seed: int,
                    hair_style: str = "cloth") -> bpy.types.Object:
    """Create a fitted scalp/coif shell with a natural crown and hairline."""
    centre = frame["centre"]
    radius_x = float(frame["radius_x"]) * scale[0]
    radius_y = float(frame["radius_y"]) * scale[1]
    radius_z = float(frame["radius_z"]) * scale[2]
    brow_clear_z = float(frame["brow_clear_z"])
    is_hair = hair_style != "cloth"
    segments, rows = ((64, 20) if is_hair else (48, 14))
    vertices: list[tuple[float, float, float]] = []
    uv_values: list[tuple[float, float]] = []
    faces: list[tuple[int, ...]] = []
    weights: list[dict[str, float]] = []
    top_index = 0
    vertices.append((centre.x, centre.y, centre.z + radius_z * 1.008))
    uv_values.append((0.5, 0.0))
    weights.append({"head": 1.0})
    for row in range(rows):
        t = (row + 1) / rows
        # Ease the rings away from the crown. The former linear 13-row shell
        # put its first ring far from the pole, visibly flattening every scalp.
        theta = 0.028 + (coverage - 0.028) * t ** 1.52
        radial = math.sin(theta)
        for segment in range(segments):
            angle = segment / segments * math.tau
            front = max(0.0, -math.sin(angle))
            lateral = math.cos(angle)
            edge = t ** 7
            if is_hair:
                # Fine, embedded clump breakup follows the skull surface; it
                # cannot dangle or form the rigid crown bars rejected earlier.
                clump = (
                    math.sin(angle * (17 + scallop_seed % 5) + t * 9.0) * 0.010 +
                    math.sin(angle * 31.0 - t * 13.0 + scallop_seed) * 0.004
                ) * math.sin(theta)
                radial_scale = 1.0 + clump
                # Real hairlines recede at both temples and dip subtly at the
                # centre. A deterministic side part adds identity without the
                # repeated saw-tooth scallop visible in the old close-up.
                temple = math.exp(-((abs(lateral) - 0.70) / 0.20) ** 2) * front
                centre_dip = math.exp(-(lateral / 0.25) ** 2) * front
                part_side = -1.0 if scallop_seed % 2 else 1.0
                part = math.exp(-((lateral - part_side * 0.28) / 0.17) ** 2) * front
                hairline = edge * (
                    temple * radius_z * 0.070 -
                    centre_dip * radius_z * 0.024 +
                    part * radius_z * 0.025
                )
                # Tied and swept styles sit closer at the temples and carry a
                # gentle directional crown sweep instead of a symmetric cap.
                swept = any(token in hair_style for token in (
                    "tied", "swept", "side_part", "receding",
                ))
                pull = 1.0 - (0.025 * front * t ** 2 if swept else 0.0)
                sweep_x = (
                    part_side * radius_x * 0.020 *
                    math.sin(theta) * (1.0 - t) ** 1.4
                    if swept else 0.0
                )
                irregular_edge = (
                    math.sin(angle * 11.0 + scallop_seed * 0.37) * 0.00055 +
                    math.sin(angle * 23.0 - scallop_seed * 0.19) * 0.00024
                ) * edge
            else:
                radial_scale = 1.0
                pull = 1.0
                sweep_x = 0.0
                hairline = 0.0
                irregular_edge = (
                    math.sin(angle * (7 + scallop_seed % 4) + scallop_seed) *
                    0.0012 * t ** 4
                )
            z = (
                centre.z + math.cos(theta) * radius_z +
                front * radius_z * 0.050 * t ** 4 +
                hairline + irregular_edge
            )
            # The open front edge must remain above the eyebrows in every
            # profile. Sides/back may descend naturally around the skull.
            if front >= 0.22:
                z = max(z, brow_clear_z + 0.008 * front)
            vertices.append((
                centre.x + math.cos(angle) * radius_x * radial * radial_scale + sweep_x,
                centre.y + math.sin(angle) * radius_y * radial * radial_scale * pull,
                z,
            ))
            uv_values.append((segment / segments, t))
            weights.append({"head": 1.0})
    for segment in range(segments):
        nxt = (segment + 1) % segments
        faces.append((top_index, 1 + segment, 1 + nxt))
    for row in range(rows - 1):
        start = 1 + row * segments
        nxt_start = start + segments
        for segment in range(segments):
            nxt = (segment + 1) % segments
            faces.append((
                start + segment, start + nxt,
                nxt_start + nxt, nxt_start + segment,
            ))
    mesh = bpy.data.meshes.new(f"{name}_mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    uv_layer = mesh.uv_layers.new(name="Scalp fibre UV")
    for loop in mesh.loops:
        uv_layer.data[loop.index].uv = uv_values[loop.vertex_index]
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    for polygon in mesh.polygons:
        polygon.use_smooth = True
    mesh.materials.append(material)
    solidify = obj.modifiers.new(name="Dense fitted fibre thickness", type="SOLIDIFY")
    solidify.thickness = 0.0028
    solidify.offset = 0.35
    _skin_original_mesh(obj, rig, weights, purpose)
    front_vertices = [
        point for point in vertices
        if point[1] <= centre.y - radius_y * 0.20
    ]
    if (not front_vertices or
            min(point[2] for point in front_vertices) < brow_clear_z - 0.0001):
        raise RuntimeError(f"{name} violated authored brow/face clearance")
    obj["face_clearance_contract"] = "front_edge_above_visible_eye_top_plus_20_5mm"
    obj["hair_shell_contract"] = (
        "rounded_crown_asymmetric_hairline_embedded_clumps"
        if is_hair else "fitted_cloth_shell"
    )
    return obj


def _add_ellipsoid_clusters(name: str, rig: bpy.types.Object,
                            clusters: list[tuple[Vector, tuple[float, float, float]]],
                            material: bpy.types.Material,
                            purpose: str) -> bpy.types.Object:
    """Build buns/coils as one smooth skinned mesh rather than primitive nodes."""
    vertices: list[tuple[float, float, float]] = []
    weights: list[dict[str, float]] = []
    segments, rings = 20, 10
    for cluster_index, (centre, radii) in enumerate(clusters):
        # One vertex per pole is essential. The rejected implementation made
        # a full 20-vertex ring at theta 0 and pi, producing coincident pole
        # vertices and zero-area quads after LOD decimation.
        vertices.append((centre.x, centre.y, centre.z + radii[2]))
        weights.append({"head": 1.0})
        for ring in range(1, rings):
            theta = ring / rings * math.pi
            for segment in range(segments):
                angle = segment / segments * math.tau
                groove = 1.0 + 0.028 * math.sin(angle * 5.0 + cluster_index)
                vertices.append((
                    centre.x + math.sin(theta) * math.cos(angle) * radii[0] * groove,
                    centre.y + math.sin(theta) * math.sin(angle) * radii[1] * groove,
                    centre.z + math.cos(theta) * radii[2],
                ))
                weights.append({"head": 1.0})
        vertices.append((centre.x, centre.y, centre.z - radii[2]))
        weights.append({"head": 1.0})
    faces = ellipsoid_cluster_face_indices(segments, rings, len(clusters))
    mesh = bpy.data.meshes.new(f"{name}_mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    for polygon in mesh.polygons:
        polygon.use_smooth = True
    mesh.materials.append(material)
    _skin_original_mesh(obj, rig, weights, purpose)
    return obj


def ellipsoid_cluster_face_indices(
        segments: int, rings: int, cluster_count: int
) -> list[tuple[int, ...]]:
    """Return a deterministic closed ellipsoid topology with unique pole faces."""
    if segments < 8 or rings < 4 or cluster_count < 1:
        raise RuntimeError(
            f"Invalid ellipsoid cluster topology: {segments}/{rings}/{cluster_count}"
        )
    faces: list[tuple[int, ...]] = []
    vertices_per_cluster = 2 + (rings - 1) * segments
    for cluster_index in range(cluster_count):
        base = cluster_index * vertices_per_cluster
        top = base
        first_ring = base + 1
        bottom = base + vertices_per_cluster - 1
        for segment in range(segments):
            nxt = (segment + 1) % segments
            faces.append((top, first_ring + segment, first_ring + nxt))
        for ring in range(rings - 2):
            start = first_ring + ring * segments
            next_start = start + segments
            for segment in range(segments):
                nxt = (segment + 1) % segments
                faces.append((
                    start + segment, next_start + segment,
                    next_start + nxt, start + nxt,
                ))
        last_ring = first_ring + (rings - 2) * segments
        for segment in range(segments):
            nxt = (segment + 1) % segments
            faces.append((last_ring + segment, bottom, last_ring + nxt))
    return faces


def scalp_surface_face_indices(rows: int, segments: int) -> list[tuple[int, ...]]:
    """Return one connected open scalp patch with a single crown pole."""
    if rows < 12 or segments < 48:
        raise RuntimeError(f"Scalp surface topology is too coarse: {rows}/{segments}")
    faces: list[tuple[int, ...]] = []
    first_ring = 1
    for segment in range(segments):
        nxt = (segment + 1) % segments
        faces.append((0, first_ring + segment, first_ring + nxt))
    for row in range(rows - 1):
        inner = first_ring + row * segments
        outer = inner + segments
        for segment in range(segments):
            nxt = (segment + 1) % segments
            # Outer-to-inner winding keeps normals facing away from the scalp.
            faces.append((
                outer + segment, outer + nxt,
                inner + nxt, inner + segment,
            ))
    return faces


def _fit_to_measured_scalp(target: Vector,
                            scalp_points: list[Vector]) -> Vector:
    """Smoothly conform an authored sample to the final MPFB morph surface."""
    nearest = sorted(
        scalp_points, key=lambda point: (point - target).length_squared
    )[:6]
    if len(nearest) < 6:
        raise RuntimeError("Measured scalp fit lost dense neighbourhood samples")
    weighted = Vector((0.0, 0.0, 0.0))
    weight_total = 0.0
    for point in nearest:
        distance = max(0.0008, (point - target).length)
        weight = 1.0 / distance
        weighted += point * weight
        weight_total += weight
    measured_surface = weighted / weight_total
    # Retain enough of the analytic sampling lattice to avoid repeated nearest
    # vertices and zero-area rows, while deriving the visible contour primarily
    # from the actual final-morph scalp.
    return target.lerp(measured_surface, 0.72)


def _add_player_natural_close_crop(rig: bpy.types.Object,
                                   frame: dict[str, object],
                                   material: bpy.types.Material,
                                   seed: int) -> bpy.types.Object:
    """Build one continuous measured-scalp short-hair surface, never a dome."""
    centre = frame["centre"]
    radius_x = float(frame["radius_x"])
    radius_y = float(frame["radius_y"])
    radius_z = float(frame["radius_z"])
    scalp_points = frame["scalp_points"]
    if len(scalp_points) < 48:
        raise RuntimeError("Player natural close crop lacks measured scalp samples")
    rows, segments = 26, 96
    vertices: list[tuple[float, float, float]] = []
    uv_values: list[tuple[float, float]] = []
    weights: list[dict[str, float]] = []
    boundary_theta_samples: list[float] = []
    offset_samples: list[float] = []

    crown_target = Vector((
        centre.x, centre.y, centre.z + radius_z,
    ))
    crown_surface = _fit_to_measured_scalp(crown_target, scalp_points)
    crown_normal = (crown_surface - centre).normalized()
    crown_offset = 0.00135
    crown = crown_surface + crown_normal * crown_offset
    vertices.append((crown.x, crown.y, crown.z))
    uv_values.append((0.5, 0.0))
    weights.append({"head": 1.0})
    offset_samples.append(crown_offset)

    for row in range(rows):
        t = (row + 1) / rows
        for segment in range(segments):
            angle = segment / segments * math.tau
            front = max(0.0, -math.sin(angle))
            back = max(0.0, math.sin(angle))
            lateral = math.cos(angle)
            temple = math.exp(-((abs(lateral) - 0.70) / 0.19) ** 2) * front
            centre_dip = math.exp(-(lateral / 0.24) ** 2) * front
            irregular = (
                math.sin(angle * 11.0 + seed * 0.31) * 0.020 +
                math.sin(angle * 23.0 - seed * 0.17) * 0.010 +
                math.sin(angle * 37.0 + seed * 0.09) * 0.004
            )
            # One open boundary follows the forehead, receded temples, upper
            # ears and nape. No lower cap, thickness extrusion or primitive
            # hemisphere exists, so the silhouette remains the wearer's skull.
            max_theta = (
                1.48 + back * 0.17 - front * 0.205 - temple * 0.066 -
                abs(lateral) * 0.022 + centre_dip * 0.038 + irregular
            )
            if row == rows - 1:
                boundary_theta_samples.append(max_theta)
            theta = 0.030 + (max_theta - 0.030) * t ** 1.20
            sin_theta, cos_theta = math.sin(theta), math.cos(theta)
            target = Vector((
                centre.x + math.cos(angle) * radius_x * sin_theta,
                centre.y + math.sin(angle) * radius_y * sin_theta,
                centre.z + cos_theta * radius_z,
            ))
            fitted_surface = _fit_to_measured_scalp(target, scalp_points)
            normal = Vector((
                math.cos(angle) * sin_theta / radius_x,
                math.sin(angle) * sin_theta / radius_y,
                cos_theta / radius_z,
            )).normalized()
            micro_variation = 0.5 + 0.5 * math.sin(
                row * 7.31 + segment * 13.73 + seed * 0.19
            )
            surface_offset = 0.00115 + micro_variation * 0.00050
            offset_samples.append(surface_offset)
            point = fitted_surface + normal * surface_offset
            vertices.append((point.x, point.y, point.z))
            uv_values.append((segment / segments, t))
            weights.append({"head": 1.0})

    faces = scalp_surface_face_indices(rows, segments)
    expected_vertices = 1 + rows * segments
    expected_faces = segments * rows
    if len(vertices) != expected_vertices or len(faces) != expected_faces:
        raise RuntimeError(
            "Player continuous close crop lost its connected grid topology"
        )
    if max(boundary_theta_samples) - min(boundary_theta_samples) < 0.10:
        raise RuntimeError("Player continuous close crop hairline became ruler-straight")
    if not (0.0010 <= min(offset_samples) and max(offset_samples) <= 0.0020):
        raise RuntimeError("Player continuous close crop escaped 1-2 mm scalp offset")
    if any(len(face) not in (3, 4) for face in faces):
        raise RuntimeError("Player continuous close crop created invalid broad polygons")

    mesh = bpy.data.meshes.new("player_authored_hair_close_crop_surface_mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    uv_layer = mesh.uv_layers.new(name="Measured close crop fibre flow UV")
    for loop in mesh.loops:
        uv_layer.data[loop.index].uv = uv_values[loop.vertex_index]
    crop = bpy.data.objects.new(
        "player_authored_hair_close_crop_surface", mesh
    )
    bpy.context.collection.objects.link(crop)
    mesh.materials.append(material)
    for polygon in mesh.polygons:
        polygon.use_smooth = True
    _skin_original_mesh(
        crop, rig, weights,
        "single open head-skinned measured-scalp short-hair surface",
    )
    crop["hair_style"] = "natural_close_crop"
    crop["source_license"] = "Original Aldoria measured procedural geometry"
    crop["surface_offset_min_m"] = min(offset_samples)
    crop["surface_offset_max_m"] = max(offset_samples)
    crop["coverage_contract"] = "feathered_forehead_temples_sides_and_nape"
    crop["lod_contract"] = "shared_connected_skinned_mesh_1.0_0.52_0.24"
    crop["silhouette_contract"] = (
        "continuous_measured_scalp_open_surface_no_primitive_no_helmet"
    )
    return crop


def _add_authored_head_finish(variant: str, rig: bpy.types.Object,
                              body: bpy.types.Object,
                              eye_object: bpy.types.Object,
                              hair_material: bpy.types.Material,
                              cloth_material: bpy.types.Material) -> None:
    """Author fitted hair, optional facial hair, and period headwear per identity."""
    profile = HEAD_FINISH_PROFILES[variant]
    frame = _measured_head_frame(body, rig, eye_object)
    centre = frame["centre"]
    radius_x = float(frame["radius_x"])
    radius_y = float(frame["radius_y"])
    radius_z = float(frame["radius_z"])
    seed = sum(ord(character) for character in variant)
    hair_style = str(profile["hair_style"])
    coverage = float(profile["coverage"])
    headwear_style = str(profile["headwear_style"])
    closed_headwear = headwear_style in (
        "linen_coif", "wool_cap", "arming_cap", "weather_cap",
    )
    if variant == "player":
        crop = _add_player_natural_close_crop(rig, frame, hair_material, seed)
        crop["hair_style"] = hair_style
    else:
        shell = _add_head_shell(
            f"{variant}_authored_hair_shell_{hair_style}", rig, frame, hair_material,
            min(coverage, 1.48),
            ((0.925, 0.925, 0.925) if closed_headwear else (1.005, 1.005, 1.0)),
            "head-skinned measured smooth hair shell", seed, hair_style,
        )
        shell["hair_style"] = hair_style
        shell["source_license"] = "Original Aldoria procedural geometry"

    # Separate crown tubes produced bright dangling bars in the bind pose.
    # Directional fibre breakup belongs in the material; silhouette geometry
    # is restricted to the fitted shell, braid/tail and bounded bun clusters.

    tail_length = float(profile["tail_length"])
    if tail_length > 0.01:
        back = Vector((centre.x, centre.y + radius_y * 1.04,
                       centre.z + radius_z * 0.16))
        braid_strands = []
        for phase in (0.0, math.pi):
            points = []
            radii = []
            weights = []
            for sample in range(18):
                t = sample / 17.0
                points.append(Vector((
                    back.x + math.sin(t * math.tau * 3.0 + phase) * 0.010 * (1.0 - t * 0.45),
                    back.y + 0.008 * math.sin(t * math.pi),
                    back.z - tail_length * t,
                )))
                radii.append(0.0060 * (1.0 - t * 0.62) + 0.0018)
                weights.append({"head": 1.0})
            braid_strands.append((points, radii, weights))
        braid = _add_weighted_tube_bundle(
            f"{variant}_authored_hair_braid", braid_strands, rig, hair_material,
            "head-skinned interlaced braid or tied tail", ring_segments=9,
        )
        braid["hair_style"] = hair_style

    if any(token in hair_style for token in ("bun", "coiled_crown")):
        clusters: list[tuple[Vector, tuple[float, float, float]]] = []
        if hair_style == "coiled_crown":
            for index in range(14):
                angle = index / 14 * math.tau
                clusters.append((
                    Vector((
                        centre.x + math.cos(angle) * radius_x * 0.58,
                        centre.y + math.sin(angle) * radius_y * 0.58,
                        centre.z + radius_z * (0.72 + 0.08 * math.sin(angle * 2.0)),
                    )),
                    (0.025, 0.024, 0.028),
                ))
        else:
            side = -1.0 if hair_style == "side_bun" else 0.0
            clusters.append((
                Vector((
                    centre.x + side * radius_x * 0.68,
                    centre.y + radius_y * 1.03,
                    centre.z + radius_z * 0.12,
                )),
                (0.052, 0.042, 0.055),
            ))
        _add_ellipsoid_clusters(
            f"{variant}_authored_hair_cluster_{hair_style}", rig, clusters,
            hair_material, "head-skinned braided bun or coiled crown",
        )

    beard_style = str(profile["beard_style"])
    if beard_style != "none":
        beard_lengths = {
            "stubble": 0.008, "moustache": 0.012, "goatee": 0.048,
            "short_beard": 0.034, "trim_beard": 0.026, "full_beard": 0.060,
        }
        beard_length = beard_lengths[beard_style]
        beard_strands = []
        mouth_z = float(frame["mouth_z"])
        chin_z = float(frame["chin_z"])
        if beard_style == "moustache":
            for side in (-1.0, 1.0):
                points = []
                radii = []
                weights = []
                for sample in range(10):
                    t = sample / 9.0
                    x = centre.x + side * radius_x * (0.08 + 0.52 * t)
                    z = mouth_z + 0.016 - 0.007 * t
                    y = _nearest_face_surface_y(frame, x, z) - 0.0035
                    points.append(Vector((x, y, z)))
                    radii.append(0.0038 * (1.0 - t * 0.52))
                    weights.append({"head": 1.0})
                beard_strands.append((points, radii, weights))
        else:
            strand_count = 9 if beard_style in ("goatee", "stubble") else 17
            for index in range(strand_count):
                u = -0.72 + 1.44 * index / max(1, strand_count - 1)
                if beard_style == "goatee":
                    u *= 0.32
                anchor_z = mouth_z - 0.010 - abs(u) * 0.017
                points = []
                radii = []
                weights = []
                for sample in range(5):
                    t = sample / 4.0
                    x = centre.x + u * radius_x * (0.72 - t * 0.10)
                    z = anchor_z - beard_length * t * (0.72 + 0.28 * (1.0 - abs(u)))
                    z = max(chin_z - 0.022, z)
                    y = _nearest_face_surface_y(frame, x, anchor_z) - (
                        0.0025 + 0.004 * math.sin(t * math.pi)
                    )
                    points.append(Vector((x, y, z)))
                    radii.append(
                        (0.0035 if beard_style == "stubble" else 0.0048) *
                        (1.0 - t * 0.56)
                    )
                    weights.append({"head": 1.0})
                beard_strands.append((points, radii, weights))
        beard_points = [point for strand, _radii, _weights in beard_strands
                        for point in strand]
        if (max(point.z for point in beard_points) > mouth_z + 0.021 or
                min(point.z for point in beard_points) < chin_z - 0.023):
            raise RuntimeError(f"{variant} facial hair violated mouth/chin clearance")
        beard = _add_weighted_tube_bundle(
            f"{variant}_authored_facial_hair_{beard_style}", beard_strands,
            rig, hair_material, "head-skinned facial hair clumps", ring_segments=7,
        )
        beard["beard_style"] = beard_style

    if headwear_style != "none":
        if headwear_style in ("linen_coif", "wool_cap", "arming_cap", "weather_cap"):
            headwear = _add_head_shell(
                f"{variant}_authored_headwear_{headwear_style}", rig, frame,
                cloth_material, min(1.30, coverage + 0.05),
                (1.020, 1.020, 1.015),
                "head-skinned fitted medieval cloth headwear", seed + 17, "cloth",
            )
            headwear["headwear_style"] = headwear_style
        brim_points = []
        brim_weights = []
        brim_z = max(
            float(frame["brow_clear_z"]) + 0.010,
            centre.z + radius_z * 0.25,
        )
        for segment in range(56):
            angle = segment / 56 * math.tau
            brim_points.append(Vector((
                centre.x + math.cos(angle) * radius_x * 1.08,
                centre.y + math.sin(angle) * radius_y * 1.08,
                brim_z + math.sin(angle * 3.0 + seed) * 0.002,
            )))
            brim_weights.append({"head": 1.0})
        brim = _add_weighted_tube(
            f"{variant}_authored_headwear_{headwear_style}_binding",
            brim_points, [0.0024] * len(brim_points), brim_weights,
            rig, cloth_material, "head-skinned woven headwear binding",
            ring_segments=8, cyclic=True,
        )
        brim["headwear_style"] = headwear_style


def _add_garment_construction_details(variant: str, rig: bpy.types.Object,
                                      tunic: bpy.types.Object,
                                      material: bpy.types.Material) -> None:
    """Add narrow fitted collar, shoulder seams and front lacing per resident."""
    profile = GARMENT_CONSTRUCTION_PROFILES[variant]
    resolved = resolve_required_bone_aliases(
        {bone.name for bone in rig.data.bones},
        ("neck", "upper_chest", "mid_chest",
         "left_clavicle", "right_clavicle"),
    )
    neck_name = resolved["neck"]
    spine_name = resolved["upper_chest"]
    mid_spine_name = resolved["mid_chest"]
    left_name = resolved["left_clavicle"]
    right_name = resolved["right_clavicle"]
    world_points = [tunic.matrix_world @ vertex.co for vertex in tunic.data.vertices]

    def front_y(x: float, z: float) -> float:
        nearest = sorted(
            world_points, key=lambda point: (point.x - x) ** 2 + (point.z - z) ** 2
        )[:18]
        return min(point.y for point in nearest) - 0.0025

    neck = rig.matrix_world @ rig.data.bones[neck_name].head_local
    spine = rig.matrix_world @ rig.data.bones[spine_name].head_local
    left = rig.matrix_world @ rig.data.bones[left_name].head_local
    right = rig.matrix_world @ rig.data.bones[right_name].head_local
    collar_rows = int(profile["collar_rows"])
    for row in range(collar_rows):
        collar_points = []
        collar_weights = []
        for segment in range(56):
            angle = segment / 56 * math.tau
            collar_points.append(Vector((
                neck.x + math.cos(angle) * (0.070 + row * 0.004),
                neck.y + math.sin(angle) * (0.055 + row * 0.003),
                neck.z - 0.018 - row * 0.006,
            )))
            collar_weights.append({neck_name: 0.58, spine_name: 0.42})
        collar = _add_weighted_tube(
            f"{variant}_garment_identity_collar_{row + 1}", collar_points,
            [0.0025] * len(collar_points), collar_weights, rig, material,
            "armature-skinned rolled collar construction",
            ring_segments=7, cyclic=True,
        )
        collar["construction_profile"] = json.dumps(profile, sort_keys=True)

    detail_strands = []
    lace_count = int(profile["front_laces"])
    for index in range(lace_count):
        z = spine.z + 0.050 - index * 0.026
        half_width = 0.020 + index * 0.0015
        left_point = Vector((spine.x - half_width, front_y(spine.x - half_width, z), z + 0.010))
        right_point = Vector((spine.x + half_width, front_y(spine.x + half_width, z), z - 0.010))
        opposite_left = Vector((spine.x - half_width, front_y(spine.x - half_width, z), z - 0.010))
        opposite_right = Vector((spine.x + half_width, front_y(spine.x + half_width, z), z + 0.010))
        weights = [{spine_name: 0.72, mid_spine_name: 0.28}] * 2
        detail_strands.append(([left_point, right_point], [0.0022, 0.0022], weights))
        detail_strands.append(([opposite_left, opposite_right], [0.0022, 0.0022], weights))
    shoulder_seams = int(profile["shoulder_seams"])
    for side_index, shoulder in enumerate((left, right)[:shoulder_seams]):
        points = []
        weights = []
        bone_name = left_name if side_index == 0 else right_name
        for sample in range(9):
            t = sample / 8.0
            point = neck.lerp(shoulder, t)
            point.y = front_y(point.x, point.z)
            points.append(point)
            weights.append({spine_name: 1.0 - t * 0.72, bone_name: t * 0.72})
        detail_strands.append((points, [0.0024] * len(points), weights))
    if detail_strands:
        detail = _add_weighted_tube_bundle(
            f"{variant}_garment_identity_lacing_and_seams", detail_strands,
            rig, material, "armature-skinned garment lacing and shoulder seams",
            ring_segments=7,
        )
        detail["construction_profile"] = json.dumps(profile, sort_keys=True)


def _add_tunic_finish_details(variant: str, rig: bpy.types.Object,
                              tunic: bpy.types.Object,
                              material: bpy.types.Material) -> None:
    """Add fitted hem seams and wrist cuffs using original skinned geometry."""
    archetype_name = CHARACTER_SPECS[variant]["garment_archetype"]
    profile = GARMENT_ARCHETYPES[archetype_name]
    world_points = [tunic.matrix_world @ vertex.co for vertex in tunic.data.vertices]
    z_min = min(point.z for point in world_points)
    z_max = max(point.z for point in world_points)
    low = [point for point in world_points if point.z <= z_min + (z_max - z_min) * 0.13]
    if low:
        centre_x = sum(point.x for point in low) / len(low)
        centre_y = sum(point.y for point in low) / len(low)
        radius_x = max(abs(point.x - centre_x) for point in low) * 0.965
        radius_y = max(abs(point.y - centre_y) for point in low) * 0.965
        for row in range(int(profile["trim_rows"])):
            points: list[Vector] = []
            weights: list[dict[str, float]] = []
            for segment in range(64):
                angle = segment / 64 * math.tau
                points.append(Vector((
                    centre_x + radius_x * math.cos(angle),
                    centre_y + radius_y * math.sin(angle),
                    z_min + 0.010 + row * 0.007,
                )))
                left_weight = max(0.0, math.cos(angle))
                right_weight = max(0.0, -math.cos(angle))
                weights.append({
                    "pelvis": 0.46,
                    "spine_01": 0.18,
                    "thigh_l": 0.25 * left_weight + 0.055,
                    "thigh_r": 0.25 * right_weight + 0.055,
                })
            seam = _add_weighted_tube(
                f"{variant}_{archetype_name}_handsewn_hem_{row + 1}", points,
                [0.0022] * len(points), weights, rig, material,
                "armature-skinned hand-sewn tunic hem", ring_segments=6, cyclic=True)
            seam["garment_archetype"] = archetype_name

    cuff_radius = float(profile["cuff_radius"])
    for side in ("l", "r"):
        forearm_name, hand_name = f"forearm_{side}", f"hand_{side}"
        if forearm_name not in rig.data.bones or hand_name not in rig.data.bones:
            continue
        forearm = rig.data.bones[forearm_name]
        wrist = rig.matrix_world @ rig.data.bones[hand_name].head_local
        forearm_head = rig.matrix_world @ forearm.head_local
        axis = (wrist - forearm_head).normalized()
        reference = Vector((0.0, 0.0, 1.0))
        if abs(axis.dot(reference)) > 0.92:
            reference = Vector((0.0, 1.0, 0.0))
        basis_a = axis.cross(reference).normalized()
        basis_b = axis.cross(basis_a).normalized()
        cuff_points = [
            wrist + basis_a * math.cos(segment / 40 * math.tau) * cuff_radius +
            basis_b * math.sin(segment / 40 * math.tau) * cuff_radius
            for segment in range(40)
        ]
        cuff_weights = [{forearm_name: 0.72, hand_name: 0.28}] * len(cuff_points)
        cuff = _add_weighted_tube(
            f"{variant}_{archetype_name}_stitched_cuff_{side}", cuff_points,
            [0.0024] * len(cuff_points), cuff_weights, rig, material,
            "armature-skinned tunic cuff seam", ring_segments=6, cyclic=True)
        cuff["garment_archetype"] = archetype_name


def _add_player_layered_torso_finish(rig: bpy.types.Object,
                                     tunic: bpy.types.Object,
                                     gambeson_material: bpy.types.Material,
                                     mail_material: bpy.types.Material,
                                     leather_material: bpy.types.Material) -> None:
    """Build a shaped gambeson panel and a true interlinked mail field."""
    required_bones = ("pelvis", "spine_01", "spine_02", "spine_03",
                      "clavicle_l", "clavicle_r")
    missing = [bone for bone in required_bones if bone not in rig.data.bones]
    if missing:
        raise RuntimeError(f"Player layered torso is missing rig bones: {missing}")
    left = rig.matrix_world @ rig.data.bones["clavicle_l"].head_local
    right = rig.matrix_world @ rig.data.bones["clavicle_r"].head_local
    pelvis = rig.matrix_world @ rig.data.bones["pelvis"].head_local
    shoulder_centre = left.lerp(right, 0.5)
    top_z = shoulder_centre.z - 0.045
    bottom_z = pelvis.z + 0.170
    if top_z - bottom_z < 0.22:
        raise RuntimeError("Player layered torso height collapsed below 0.22m")
    shoulder_span = abs(left.x - right.x)
    half_top = max(0.138, shoulder_span * 0.45)
    half_bottom = half_top * 0.76

    # Fit the new layers immediately outside the evaluated CC0 tunic rather
    # than guessing a fixed chest depth. MakeHuman faces -Y in this pipeline.
    tunic_points = [tunic.matrix_world @ vertex.co for vertex in tunic.data.vertices]
    torso_points = [point for point in tunic_points
                    if bottom_z <= point.z <= top_z and abs(point.x - shoulder_centre.x) <= half_top * 1.08]
    if len(torso_points) < 24:
        raise RuntimeError("Player tunic has insufficient torso surface samples")
    def fitted_front_y(x: float, z: float) -> float:
        # Use the nearest source garment samples in the x/z plane and choose
        # their forward surface. This makes every authored vertex wrap the
        # chest instead of sharing one global Y plane like the rejected board.
        nearest = sorted(
            torso_points,
            key=lambda point: ((point.x - x) ** 2 + (point.z - z) ** 2),
        )[:16]
        return sum(sorted(point.y for point in nearest)[:4]) / 4.0

    def garment_half_width(t: float) -> float:
        # Narrow neckline, shaped upper chest, tapered waist.
        if t < 0.18:
            return half_top * (0.56 + (t / 0.18) * 0.44)
        lower_t = (t - 0.18) / 0.82
        return half_top * (1.0 - lower_t) + half_bottom * lower_t

    def garment_z(t: float, u: float) -> float:
        z = top_z * (1.0 - t) + bottom_z * t
        z -= 0.036 * abs(u) ** 1.45 * (1.0 - t) ** 4.0
        z += 0.009 * (1.0 - u * u) * t ** 4.0
        return z

    def torso_weights(t: float, u: float) -> dict[str, float]:
        side_blend = min(1.0, abs(u))
        if t < 0.30:
            clavicle = "clavicle_l" if u < 0.0 else "clavicle_r"
            return {"spine_03": 0.58, clavicle: 0.27,
                    "spine_02": 0.15 + side_blend * 0.04}
        if t < 0.68:
            return {"spine_03": 0.18 * (1.0 - t), "spine_02": 0.62,
                    "spine_01": 0.20 + t * 0.12}
        return {"spine_02": 0.22 * (1.0 - t), "spine_01": 0.54,
                "pelvis": 0.24 + 0.20 * t}

    columns, rows = 25, 25
    vertices: list[tuple[float, float, float]] = []
    faces: list[tuple[int, int, int, int]] = []
    uvs: list[tuple[float, float]] = []
    weights: list[dict[str, float]] = []
    for row in range(rows):
        t = row / (rows - 1)
        half_width = garment_half_width(t)
        for column in range(columns):
            u = column / (columns - 1) * 2.0 - 1.0
            x = shoulder_centre.x + u * half_width
            z = garment_z(t, u)
            # Barrel curvature, alternating stitched channels and gravity folds
            # are physically present in the mesh, not painted into one flat map.
            channel = math.sin((u + 1.0) * math.pi * 7.0) * 0.0018
            hanging_fold = math.sin((u + 1.0) * math.pi * 3.0 + t * 1.8) * 0.0015 * t
            y = fitted_front_y(x, z) - 0.0045 - channel - hanging_fold
            vertices.append((x, y, z))
            uvs.append(((u + 1.0) * 1.75, t * 3.2))
            weights.append(torso_weights(t, u))
    for row in range(rows - 1):
        for column in range(columns - 1):
            a = row * columns + column
            faces.append((a, a + 1, a + columns + 1, a + columns))
    mesh = bpy.data.meshes.new("player_layered_gambeson_front_mesh")
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    uv_layer = mesh.uv_layers.new(name="Padded gambeson UV")
    for loop in mesh.loops:
        uv_layer.data[loop.index].uv = uvs[loop.vertex_index]
    gambeson = bpy.data.objects.new("player_layered_gambeson_front", mesh)
    bpy.context.collection.objects.link(gambeson)
    for polygon in mesh.polygons:
        polygon.use_smooth = True
    mesh.materials.append(gambeson_material)
    solidify = gambeson.modifiers.new(name="Layered padded cloth thickness", type="SOLIDIFY")
    solidify.thickness = 0.006
    solidify.offset = 0.0
    bevel = gambeson.modifiers.new(name="Soft hand-sewn gambeson edge", type="BEVEL")
    bevel.width = 0.0016
    bevel.segments = 2
    triangulate = gambeson.modifiers.new(
        name="Stable tangent-space triangulation", type="TRIANGULATE")
    triangulate.quad_method = "BEAUTY"
    triangulate.ngon_method = "BEAUTY"
    _skin_original_mesh(gambeson, rig, weights,
                        "geometrically folded and quilted padded gambeson front")
    gambeson["layered_cloth_contract"] = "25x25_source_surface_fitted_tapered_gambeson"

    # Sew visible vertical quilt lines into the padded layer. Their tiny round
    # section is thread-sized; the garment itself remains the broad curved
    # cloth panel above, avoiding the old tubular-sleeve construction.
    for seam_index, u in enumerate((-0.72, -0.36, 0.0, 0.36, 0.72)):
        seam_points: list[Vector] = []
        seam_weights: list[dict[str, float]] = []
        for sample in range(15):
            t = sample / 14.0
            half_width = garment_half_width(t)
            x = shoulder_centre.x + u * half_width
            z = garment_z(t, u)
            y = (fitted_front_y(x, z) - 0.0080 -
                 math.sin((u + 1.0) * math.pi * 7.0) * 0.0018)
            seam_points.append(Vector((x, y, z)))
            seam_weights.append(torso_weights(t, u))
        seam = _add_weighted_tube(
            f"player_gambeson_quilt_seam_{seam_index + 1}", seam_points,
            [0.00115] * len(seam_points), seam_weights, rig, leather_material,
            "armature-skinned hand stitched gambeson channel", ring_segments=5)
        seam["seam_construction"] = "raised_hand_stitch_channel"

    # Author actual ring topology over the upper torso. The alternating tilt
    # and half-row offset create an interlinked field rather than a faux grey
    # normal map pasted onto cloth.
    mail_vertices: list[tuple[float, float, float]] = []
    mail_faces: list[tuple[int, int, int, int]] = []
    mail_weights: list[dict[str, float]] = []
    mail_columns, mail_rows = 22, 18
    major_segments, minor_segments = 10, 5
    ring_radius = 0.0057
    wire_radius = 0.00086
    for row in range(mail_rows):
        row_t = row / (mail_rows - 1)
        garment_t = 0.055 + row_t * 0.89
        row_half_width = garment_half_width(garment_t) - ring_radius * 1.4
        for column in range(mail_columns):
            u = (column + 0.5 * (row % 2)) / (mail_columns - 0.5) * 2.0 - 1.0
            if abs(u) > 1.0:
                continue
            centre_x = shoulder_centre.x + u * row_half_width
            centre_z = garment_z(garment_t, u)
            centre_y = fitted_front_y(centre_x, centre_z) - 0.0105 - (0.0008 if row % 2 else 0.0)
            tilt = 0.13 if (row + column) % 2 else -0.13
            ring_first = len(mail_vertices)
            influences = torso_weights(garment_t, u)
            for major in range(major_segments):
                theta = major / major_segments * math.tau
                for minor in range(minor_segments):
                    phi = minor / minor_segments * math.tau
                    radial = ring_radius + wire_radius * math.cos(phi)
                    local_x = radial * math.cos(theta)
                    local_y = wire_radius * math.sin(phi)
                    local_z = radial * math.sin(theta)
                    rotated_x = local_x * math.cos(tilt) - local_y * math.sin(tilt)
                    rotated_y = local_x * math.sin(tilt) + local_y * math.cos(tilt)
                    mail_vertices.append((centre_x + rotated_x, centre_y + rotated_y,
                                          centre_z + local_z))
                    mail_weights.append(influences)
            for major in range(major_segments):
                next_major = (major + 1) % major_segments
                for minor in range(minor_segments):
                    next_minor = (minor + 1) % minor_segments
                    a = ring_first + major * minor_segments + minor
                    b = ring_first + next_major * minor_segments + minor
                    c = ring_first + next_major * minor_segments + next_minor
                    d = ring_first + major * minor_segments + next_minor
                    mail_faces.append((a, b, c, d))
    mail_mesh = bpy.data.meshes.new("player_chainmail_link_field_mesh")
    mail_mesh.from_pydata(mail_vertices, [], mail_faces)
    mail_mesh.update()
    chainmail = bpy.data.objects.new("player_chainmail_link_field", mail_mesh)
    bpy.context.collection.objects.link(chainmail)
    for polygon in mail_mesh.polygons:
        polygon.use_smooth = True
    mail_mesh.materials.append(mail_material)
    _skin_original_mesh(chainmail, rig, mail_weights,
                        "actual alternating interlinked iron mail topology")
    chainmail["mail_construction"] = "individual_source_surface_fitted_rings_22x18"
    chainmail["mail_ring_count"] = len(mail_vertices) // (major_segments * minor_segments)


def _add_player_forearm_bracers(rig: bpy.types.Object,
                                leather_material: bpy.types.Material) -> None:
    """Add tapered open-seam leather bracers instead of tubular cloth shells."""
    for side in ("l", "r"):
        forearm_name = next((name for name in (f"lowerarm_{side}", f"forearm_{side}")
                             if name in rig.data.bones), None)
        hand_name = f"hand_{side}"
        if forearm_name is None or hand_name not in rig.data.bones:
            raise RuntimeError(f"Player bracer cannot bind {side} forearm/hand")
        forearm = rig.data.bones[forearm_name]
        elbow = rig.matrix_world @ forearm.head_local
        wrist = rig.matrix_world @ rig.data.bones[hand_name].head_local
        axis = wrist - elbow
        length = axis.length
        if length < 0.16:
            raise RuntimeError(f"Player {side} forearm length collapsed: {length:.3f}m")
        axis.normalize()
        reference = Vector((0.0, 0.0, 1.0))
        if abs(axis.dot(reference)) > 0.90:
            reference = Vector((0.0, 1.0, 0.0))
        basis_a = axis.cross(reference).normalized()
        basis_b = axis.cross(basis_a).normalized()
        axial_segments, angular_segments = 13, 24
        angle_start, angle_end = 0.12, math.tau - 0.12
        vertices: list[tuple[float, float, float]] = []
        faces: list[tuple[int, int, int, int]] = []
        uvs: list[tuple[float, float]] = []
        weights: list[dict[str, float]] = []
        for axial in range(axial_segments):
            t = axial / (axial_segments - 1)
            centre = elbow.lerp(wrist, 0.43 + 0.46 * t)
            # Raised end bands are integrated into the tapered shell. The open
            # inner seam and asymmetric radii keep it reading as shaped hide.
            band = (0.0018 * math.exp(-((t - 0.08) / 0.075) ** 2) +
                    0.0016 * math.exp(-((t - 0.91) / 0.075) ** 2))
            base_radius = length * (0.145 * (1.0 - t) + 0.118 * t) + band
            for angular in range(angular_segments):
                v = angular / (angular_segments - 1)
                angle = angle_start * (1.0 - v) + angle_end * v
                handworked = 1.0 + 0.014 * math.sin(angle * 3.0 + t * 5.0)
                point = (centre + basis_a * math.cos(angle) * base_radius * handworked +
                         basis_b * math.sin(angle) * base_radius * 0.88)
                vertices.append(tuple(point))
                uvs.append((v * 1.5, t * 2.4))
                weights.append({forearm_name: 0.88 - 0.30 * t,
                                hand_name: 0.12 + 0.30 * t})
        for axial in range(axial_segments - 1):
            for angular in range(angular_segments - 1):
                a = axial * angular_segments + angular
                faces.append((a, a + 1, a + angular_segments + 1,
                              a + angular_segments))
        mesh = bpy.data.meshes.new(f"player_forearm_bracer_{side}_mesh")
        mesh.from_pydata(vertices, [], faces)
        mesh.update()
        uv_layer = mesh.uv_layers.new(name="Vegetable tanned bracer UV")
        for loop in mesh.loops:
            uv_layer.data[loop.index].uv = uvs[loop.vertex_index]
        bracer = bpy.data.objects.new(f"player_forearm_bracer_{side}", mesh)
        bpy.context.collection.objects.link(bracer)
        for polygon in mesh.polygons:
            polygon.use_smooth = True
        mesh.materials.append(leather_material)
        solidify = bracer.modifiers.new(name="Layered hide thickness", type="SOLIDIFY")
        solidify.thickness = 0.0030
        solidify.offset = 0.0
        bevel = bracer.modifiers.new(name="Burnished hand-cut edges", type="BEVEL")
        bevel.width = 0.0014
        bevel.segments = 2
        _skin_original_mesh(bracer, rig, weights,
                            "tapered open-seam armature-skinned leather bracer")
        bracer["bracer_construction"] = "open_inner_seam_tapered_hide_raised_bands"


def _add_boot_finish_details(variant: str, rig: bpy.types.Object,
                             boots: bpy.types.Object,
                             material: bpy.types.Material) -> None:
    """Add fitted sole welts and crossed leather laces to the skinned CC0 boots."""
    world_points = [boots.matrix_world @ vertex.co for vertex in boots.data.vertices]
    foot_bones = [name for name in ("foot_l", "foot_r") if name in rig.data.bones]
    for foot_name in foot_bones:
        other_names = [name for name in foot_bones if name != foot_name]
        foot_x = (rig.matrix_world @ rig.data.bones[foot_name].head_local).x
        other_x = ((rig.matrix_world @ rig.data.bones[other_names[0]].head_local).x
                   if other_names else -foot_x)
        side_points = [point for point in world_points
                       if abs(point.x - foot_x) <= abs(point.x - other_x)]
        if not side_points:
            continue
        z_min = min(point.z for point in side_points)
        z_max = max(point.z for point in side_points)
        sole_points = [point for point in side_points
                       if point.z <= z_min + (z_max - z_min) * 0.18]
        centre_x = sum(point.x for point in sole_points) / len(sole_points)
        centre_y = sum(point.y for point in sole_points) / len(sole_points)
        radius_x = max(abs(point.x - centre_x) for point in sole_points) + 0.0025
        radius_y = max(abs(point.y - centre_y) for point in sole_points) + 0.0035
        ball_name = foot_name.replace("foot_", "ball_")
        welt_weights = [{foot_name: 0.86, ball_name: 0.14}] * 56
        welt_points = [Vector((
            centre_x + radius_x * math.cos(segment / 56 * math.tau),
            centre_y + radius_y * math.sin(segment / 56 * math.tau),
            z_min + 0.006,
        )) for segment in range(56)]
        welt = _add_weighted_tube(
            f"{variant}_{foot_name}_stitched_sole_welt", welt_points,
            [0.0030] * len(welt_points), welt_weights, rig, material,
            "armature-skinned stitched boot sole", ring_segments=7, cyclic=True)
        welt["footwear_detail"] = "stitched_sole_welt"

        foot = rig.data.bones[foot_name]
        heel = rig.matrix_world @ foot.head_local
        toe = rig.matrix_world @ foot.tail_local
        travel = toe - heel
        horizontal = Vector((travel.x, travel.y, 0.0))
        if horizontal.length < 0.001:
            horizontal = Vector((0.0, -1.0, 0.0))
        horizontal.normalize()
        lateral = Vector((-horizontal.y, horizontal.x, 0.0))
        lace_width = min(0.034, max(0.022, radius_x * 0.62))
        # A high ankle binding and curved vamp seam give the boot distinct
        # quarters and a toe cap instead of one rounded slipper volume.
        cuff_z = z_min + (z_max - z_min) * 0.82
        cuff_slice = [point for point in side_points
                      if abs(point.z - cuff_z) <= (z_max - z_min) * 0.055]
        if cuff_slice:
            cuff_x = sum(point.x for point in cuff_slice) / len(cuff_slice)
            cuff_y = sum(point.y for point in cuff_slice) / len(cuff_slice)
            cuff_rx = max(abs(point.x - cuff_x) for point in cuff_slice) + 0.0015
            cuff_ry = max(abs(point.y - cuff_y) for point in cuff_slice) + 0.0015
            cuff_points = [Vector((
                cuff_x + cuff_rx * math.cos(segment / 48 * math.tau),
                cuff_y + cuff_ry * math.sin(segment / 48 * math.tau),
                cuff_z + 0.0012 * math.sin(segment / 48 * math.tau * 2.0),
            )) for segment in range(48)]
            cuff = _add_weighted_tube(
                f"{variant}_{foot_name}_rolled_ankle_binding", cuff_points,
                [0.0032] * len(cuff_points),
                [{foot_name: 0.92, ball_name: 0.08}] * len(cuff_points),
                rig, material, "armature-skinned rolled boot ankle binding",
                ring_segments=7, cyclic=True,
            )
            cuff["footwear_detail"] = "rolled_ankle_binding"

        vamp_centre = heel.lerp(toe, 0.68) + Vector((0.0, 0.0, 0.024))
        vamp_points = []
        for sample in range(17):
            t = sample / 16.0
            lateral_offset = (t * 2.0 - 1.0) * lace_width * 1.28
            vamp_points.append(
                vamp_centre + lateral * lateral_offset +
                horizontal * (0.010 * (1.0 - (t * 2.0 - 1.0) ** 2)) +
                Vector((0.0, 0.0, 0.008 * math.sin(t * math.pi)))
            )
        vamp = _add_weighted_tube(
            f"{variant}_{foot_name}_handsewn_vamp_toe_cap", vamp_points,
            [0.0023] * len(vamp_points),
            [{foot_name: 0.64, ball_name: 0.36}] * len(vamp_points),
            rig, material, "armature-skinned hand-sewn boot vamp and toe cap",
            ring_segments=7,
        )
        vamp["footwear_detail"] = "curved_vamp_toe_cap_seam"

        for row in range(4):
            along_a = 0.26 + row * 0.11
            along_b = along_a + 0.105
            rise = 0.026 + row * 0.006
            centre_a = heel.lerp(toe, along_a) + Vector((0.0, 0.0, rise))
            centre_b = heel.lerp(toe, along_b) + Vector((0.0, 0.0, rise + 0.003))
            for crossing, (start, end) in enumerate((
                    (centre_a - lateral * lace_width, centre_b + lateral * lace_width),
                    (centre_a + lateral * lace_width, centre_b - lateral * lace_width))):
                samples = 7
                lace_points = [start.lerp(end, sample / (samples - 1))
                               for sample in range(samples)]
                lace_weights = [{foot_name: 0.84, ball_name: 0.16}] * samples
                lace = _add_weighted_tube(
                    f"{variant}_{foot_name}_cross_lace_{row + 1}_{crossing + 1}",
                    lace_points, [0.00165] * samples, lace_weights, rig, material,
                    "armature-skinned crossed boot lacing", ring_segments=6)
                lace["footwear_detail"] = "crossed_leather_lacing"


def _player_forearm_layer_occlusion_indices(
        body: bpy.types.Object, rig: bpy.types.Object
) -> set[int]:
    """Select skin geometrically beneath the player's long sleeve/bracer layers."""
    hidden: set[int] = set()
    for side in ("l", "r"):
        lowerarm_name = next(
            (name for name in (f"lowerarm_{side}", f"forearm_{side}")
             if name in rig.data.bones),
            None,
        )
        hand_name = f"hand_{side}"
        if lowerarm_name is None or hand_name not in rig.data.bones:
            raise RuntimeError(
                f"Player layered forearm lacks exact armature bones on side {side}"
            )
        elbow = rig.matrix_world @ rig.data.bones[lowerarm_name].head_local
        wrist = rig.matrix_world @ rig.data.bones[hand_name].head_local
        axis = wrist - elbow
        axis_length_squared = axis.length_squared
        if axis_length_squared < 0.012:
            raise RuntimeError(f"Player forearm segment collapsed on side {side}")
        for vertex in body.data.vertices:
            point = body.matrix_world @ vertex.co
            fraction = (point - elbow).dot(axis) / axis_length_squared
            if fraction < 0.015 or fraction > 0.925:
                continue
            nearest = elbow + axis * fraction
            if (point - nearest).length <= 0.095:
                hidden.add(vertex.index)
    if len(hidden) < 120:
        raise RuntimeError(
            f"Player garment-relative forearm occlusion is implausibly sparse: {len(hidden)}"
        )
    return hidden


def author_medieval_finish(variant: str, rig: bpy.types.Object) -> None:
    """Replace the source asset's modern read with wool, leather and a belt."""
    dye = CHARACTER_SPECS[variant]["dye"]
    # The procedural accessory cloth is deliberately darker than the tunic's
    # preserved image texture, but shares its authored vegetable-dye family.
    wool_color = (dye[0] * 0.43, dye[1] * 0.43, dye[2] * 0.43, 1.0)
    wool = _tinted_wool_material(f"{variant}_Dyed_Wool", wool_color)
    leather = _pbr_material(f"{variant}_Aged_Leather", (0.075, 0.031, 0.012, 1.0), 0.74)
    leather_edge = _pbr_material(f"{variant}_Worn_Leather_Edge", (0.17, 0.072, 0.025, 1.0), 0.69)
    under_wool = _pbr_material(f"{variant}_Undyed_Wool", (0.075, 0.065, 0.052, 1.0), 0.91)
    iron = _pbr_material(f"{variant}_Hammered_Iron", (0.075, 0.085, 0.095, 1.0), 0.46, 0.72)
    dark_iron = _pbr_material(f"{variant}_Blackened_Iron", (0.055, 0.064, 0.074, 1.0), 0.57, 0.68)
    forged_steel = _pbr_material(f"{variant}_Forged_Blade_Steel", (0.115, 0.130, 0.148, 1.0), 0.40, 0.74)
    honed_steel = _pbr_material(f"{variant}_Honed_Blade_Edge", (0.31, 0.34, 0.38, 1.0), 0.31, 0.88)
    fuller_steel = _pbr_material(f"{variant}_Dark_Blade_Fuller", (0.040, 0.052, 0.068, 1.0), 0.50, 0.72)
    rawhide = _pbr_material(f"{variant}_Aged_Rawhide_Rim", (0.042, 0.017, 0.006, 1.0), 0.86)
    iris_brown = _pbr_material(f"{variant}_Dark_Brown_Iris",
                               (0.018, 0.0045, 0.0012, 1.0), 0.64, 0.0)
    pupil_black = _pbr_material(f"{variant}_Black_Pupil",
                                (0.00045, 0.00025, 0.00018, 1.0), 0.72, 0.0)
    for eye_detail_material in (iris_brown, pupil_black):
        eye_principled = eye_detail_material.node_tree.nodes.get("Principled BSDF")
        if eye_principled and "Specular IOR Level" in eye_principled.inputs:
            eye_principled.inputs["Specular IOR Level"].default_value = 0.025
    viking_tunic_obj: bpy.types.Object | None = None
    viking_boots_obj: bpy.types.Object | None = None
    viking_pants_obj: bpy.types.Object | None = None

    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            continue
        lowered = obj.name.lower()
        if "mycenaean_tunic" in lowered:
            obj.data.materials.clear()
            obj.data.materials.append(wool)
            # Keep the CC0 garment's intact source topology and skin weights.
            # The former rest-mesh waist/hem warp produced self-intersections
            # that opened into triangular holes once the Idle pose deformed.
            # Material normal/roughness supplies close-camera cloth detail
            # without destructively rewriting a source-rigged silhouette.
        elif "casualsuit" in lowered:
            obj.data.materials.clear()
            obj.data.materials.append(under_wool)
            # The CC0 casual-suit base is a useful fitted trouser layer, but its
            # modern shirt occupies the same space as the authored wool tunic.
            # Keeping both produced severe z-fighting (black flickering patches
            # across the rider's chest and shoulders).  Retain only the lower
            # garment; the long tunic hides this deliberately conservative cut.
            trouser_indices = [
                vertex.index for vertex in obj.data.vertices
                if vertex.co.z <= 0.88 and abs(vertex.co.x) <= 0.36
            ]
            if trouser_indices:
                trousers = obj.vertex_groups.new(name="Keep fitted medieval trousers")
                trousers.add(trouser_indices, 1.0, "REPLACE")
                mask = obj.modifiers.new(name="Remove modern shirt under tunic", type="MASK")
                mask.vertex_group = trousers.name
        elif "shoes" in lowered:
            obj.data.materials.clear()
            obj.data.materials.append(leather)
        elif "viking" in lowered:
            # The RehmanPolanski CC0 set already carries authored mail, cloth,
            # belt, trouser and boot colour work.  Keep those image textures
            # intact and only tune the physically based response for Godot.
            # Replacing the material here would throw away the very seams,
            # layered sleeves and wear that make this set preferable to the
            # former plain Mycenaean shirt.
            garment = "boots" if "boots" in lowered else ("pants" if "pants" in lowered else "tunic")
            if garment == "tunic":
                _shape_viking_tunic(obj, variant)
                viking_tunic_obj = obj
            elif garment == "boots":
                _shape_viking_boots(obj, variant)
                viking_boots_obj = obj
            elif garment == "pants":
                _shape_viking_hose(obj, variant)
                viking_pants_obj = obj
            for material in obj.data.materials:
                _finish_viking_material(material, variant, garment)
        for polygon in obj.data.polygons:
            polygon.use_smooth = True
        for material in obj.data.materials:
            if not material or not material.use_nodes:
                continue
            principled = material.node_tree.nodes.get("Principled BSDF")
            if principled and (obj == next((candidate for candidate in bpy.context.scene.objects
                                             if candidate.type == "MESH" and candidate.name == f"{variant}_body"), None)
                               or any(token in lowered for token in
                                      ("hair", "braid", "bob", "long", "short"))):
                principled.inputs["Roughness"].default_value = 0.68 if "body" in lowered else 0.76
                if "Specular IOR Level" in principled.inputs:
                    principled.inputs["Specular IOR Level"].default_value = 0.28
                if obj.name == f"{variant}_body":
                    # Preserve MPFB's calibrated skin albedo.  The earlier broad
                    # RGB multiplication crushed mid-tones and produced a waxy,
                    # orange face in Godot.  High roughness and a restrained
                    # specular lobe read much more like skin in Forward+.
                    _set_non_waxy_skin_response(material, principled)

    if viking_tunic_obj is not None:
        _add_tunic_finish_details(variant, rig, viking_tunic_obj, wool)
        if variant in GARMENT_CONSTRUCTION_PROFILES:
            garment_trim = _pbr_material(
                f"{variant}_Handsewn_Garment_Construction",
                (max(0.025, dye[0] * 0.28),
                 max(0.020, dye[1] * 0.28),
                 max(0.016, dye[2] * 0.28), 1.0),
                0.92, 0.0,
            )
            garment_trim["source_license"] = "Original Aldoria procedural geometry and PBR"
            _add_garment_construction_details(
                variant, rig, viking_tunic_obj, garment_trim
            )
    if viking_boots_obj is not None:
        _add_boot_finish_details(variant, rig, viking_boots_obj, leather_edge)
    if variant == "player" and viking_pants_obj is None:
        raise RuntimeError("Player fitted hose source is missing")

    body = next((obj for obj in bpy.context.scene.objects
                 if obj.type == "MESH" and obj.name == f"{variant}_body"), None)
    if body:
        for material in body.data.materials:
            _warm_skin_material(material, variant)
    eye_object: bpy.types.Object | None = None
    for obj in bpy.context.scene.objects:
        if obj.type == "MESH" and any(token in obj.name.lower() for token in
                                       ("hair", "ponytail", "braid", "bob",
                                        "long", "short", "afro")):
            for material in obj.data.materials:
                _finish_hair_material(material, variant)
        lowered = obj.name.lower()
        if (obj.type == "MESH" and ("eye" in lowered or "high-poly" in lowered) and
                "brow" not in lowered and "lash" not in lowered):
            for material in obj.data.materials:
                _finish_eye_material(material, variant)
            eye_object = obj
        elif obj.type == "MESH" and "teeth" in lowered:
            for material in obj.data.materials:
                _force_opaque_material(material)

    if eye_object is None:
        raise RuntimeError(f"{variant} CC0 eye object is missing before iris authoring")
    _add_visible_irises(variant, rig, eye_object, iris_brown, pupil_black)

    if variant in REPLACED_SOURCE_HAIR_VARIANTS:
        hair_stem = Path(HAIR_ASSETS[variant]).stem.lower()
        source_hair = next((obj for obj in bpy.context.scene.objects
                            if obj.type == "MESH" and
                            hair_stem in obj.name.lower()), None)
        if source_hair is None:
            raise RuntimeError(f"{variant} replaceable source hair is missing")
        bpy.data.objects.remove(source_hair, do_unlink=True)

        if body is None:
            raise RuntimeError(f"{variant} body is missing before authored head finish")
        hair_material = _authored_hair_material(variant)
        if str(HEAD_FINISH_PROFILES[variant]["headwear_style"]) == "linen_coif":
            headwear_color = (0.23, 0.20, 0.15, 1.0)
        else:
            headwear_color = (
                max(0.045, dye[0] * 0.34),
                max(0.038, dye[1] * 0.34),
                max(0.030, dye[2] * 0.34), 1.0,
            )
        headwear_material = _tinted_wool_material(
            f"{variant}_Authored_Medieval_Headwear", headwear_color
        )
        headwear_material["source_license"] = "Original Aldoria procedural geometry and PBR"
        _add_authored_head_finish(
            variant, rig, body, eye_object, hair_material, headwear_material
        )

    # The remaining white shoulder/sternum shards were not accessories: they
    # were the skin mesh penetrating the fitted tunic plus the old shirt cut.
    # Hide vertices whose dominant deformation bone is covered by cloth. This
    # leaves the head, neck and hands intact and creates clean seams
    # during every animation instead of relying on world-space coordinate cuts.
    if body:
        hidden_indices: list[int] = []
        deformation_bones = {bone.name.lower() for bone in rig.data.bones}
        covered_bones = ("pelvis", "spine", "clavicle_", "upperarm_",
                         "forearm_", "lowerarm_",
                         "thigh_", "calf_", "foot_", "ball_")
        for vertex in body.data.vertices:
            if not vertex.groups:
                continue
            deformation_assignments = [assignment for assignment in vertex.groups
                                       if body.vertex_groups[assignment.group].name.lower() in deformation_bones]
            if not deformation_assignments:
                continue
            dominant = max(deformation_assignments, key=lambda assignment: assignment.weight)
            group_name = body.vertex_groups[dominant.group].name.lower()
            if any(token in group_name for token in covered_bones):
                hidden_indices.append(vertex.index)
        if variant == "player":
            hidden_indices.extend(
                _player_forearm_layer_occlusion_indices(body, rig)
            )
        hidden_indices = sorted(set(hidden_indices))
        if hidden_indices:
            occlusion = body.vertex_groups.new(name="GarmentOcclusion")
            occlusion.add(hidden_indices, 1.0, "REPLACE")
            mask = body.modifiers.new(name="Hide skin beneath fitted garments", type="MASK")
            mask.vertex_group = occlusion.name
            mask.invert_vertex_group = True

    def bone_parent_keep_world(obj: bpy.types.Object, bone_name: str) -> None:
        world = obj.matrix_world.copy()
        obj.parent = rig
        obj.parent_type = "BONE"
        obj.parent_bone = bone_name
        obj.matrix_world = world

    def add_cloth_mantle(name: str, side_min: float, side_max: float,
                         drop: float, material: bpy.types.Material) -> None:
        """Create a subdivided shoulder-draped cloth panel, not a primitive."""
        left_name = "clavicle_l" if "clavicle_l" in rig.data.bones else "spine_03"
        right_name = "clavicle_r" if "clavicle_r" in rig.data.bones else "spine_03"
        left = rig.matrix_world @ rig.data.bones[left_name].head_local
        right = rig.matrix_world @ rig.data.bones[right_name].head_local
        centre = left.lerp(right, 0.5)
        columns, rows = 32, 12
        vertices: list[tuple[float, float, float]] = []
        faces: list[tuple[int, int, int, int]] = []
        uvs: list[tuple[float, float]] = []
        skin_weights: list[dict[str, float]] = []
        for row in range(rows):
            t = row / (rows - 1)
            for column in range(columns):
                blend = column / (columns - 1)
                u = side_min + (side_max - side_min) * blend
                # The panel starts over the shoulder ridge and drapes behind
                # the tunic with subtle asymmetric settling and a scalloped hem.
                x = centre.x + u * 0.315 * (1.0 - 0.10 * t)
                y = centre.y - 0.155 - 0.024 * abs(u) - 0.012 * t
                z = (centre.z + 0.045 - drop * t - 0.032 * u * u +
                     0.004 * math.sin((u + 1.0) * 7.0 + t * 3.0))
                vertices.append((x, y, z))
                uvs.append((blend * 2.0, t * 2.5))
                shoulder_falloff = (1.0 - t) ** 1.7
                lower_follow = t ** 1.8
                skin_weights.append({
                    left_name: (1.0 - blend) * shoulder_falloff * 0.62,
                    right_name: blend * shoulder_falloff * 0.62,
                    "spine_03": 0.36 + (1.0 - t) * 0.18,
                    "spine_02": 0.18 + t * 0.36,
                    "pelvis": 0.04 + lower_follow * 0.26,
                    "thigh_l": (1.0 - blend) * lower_follow * 0.10,
                    "thigh_r": blend * lower_follow * 0.10,
                })
        for row in range(rows - 1):
            for column in range(columns - 1):
                a = row * columns + column
                b = a + 1
                c = a + columns + 1
                d = a + columns
                faces.append((a, b, c, d))
        mesh = bpy.data.meshes.new(f"{variant}_{name}_mesh")
        mesh.from_pydata(vertices, [], faces)
        mesh.update()
        uv_layer = mesh.uv_layers.new(name="Woven cloth UV")
        for loop in mesh.loops:
            uv_layer.data[loop.index].uv = uvs[loop.vertex_index]
        accessory = bpy.data.objects.new(f"{variant}_{name}", mesh)
        bpy.context.collection.objects.link(accessory)
        for polygon in mesh.polygons:
            polygon.use_smooth = True
        mesh.materials.append(material)
        solidify = accessory.modifiers.new(name="Hand-sewn cloth thickness", type="SOLIDIFY")
        solidify.thickness = 0.004
        solidify.offset = 0.0
        bevel = accessory.modifiers.new(name="Soft worn cloth edge", type="BEVEL")
        bevel.width = 0.0018
        bevel.segments = 2
        accessory["identity_accessory"] = True
        accessory["garment_archetype"] = CHARACTER_SPECS[variant]["garment_archetype"]
        _skin_original_mesh(accessory, rig, skin_weights,
                            "armature-skinned role mantle or apron")

    def add_leather_work_harness() -> None:
        """Create Osric's fitted cross-body stable harness as a curved ribbon."""
        spine = rig.matrix_world @ rig.data.bones["spine_03"].head_local
        segments = 30
        half_width = 0.024
        vertices: list[tuple[float, float, float]] = []
        faces: list[tuple[int, int, int, int]] = []
        uvs: list[tuple[float, float]] = []
        skin_weights: list[dict[str, float]] = []
        centres: list[Vector] = []
        for index in range(segments):
            t = index / (segments - 1)
            centres.append(spine + Vector((
                -0.205 + 0.37 * t,
                -0.128 - 0.018 * math.sin(t * math.pi),
                0.095 - 0.43 * t,
            )))
        for index, centre in enumerate(centres):
            t = index / (segments - 1)
            previous = centres[max(0, index - 1)]
            following = centres[min(segments - 1, index + 1)]
            tangent = (following - previous).normalized()
            side = Vector((tangent.z, 0.0, -tangent.x)).normalized() * half_width
            vertices.extend((tuple(centre - side), tuple(centre + side)))
            uvs.extend(((0.0, index / 5.0), (1.0, index / 5.0)))
            influences = {
                "clavicle_l": 0.34 * (1.0 - t),
                "clavicle_r": 0.08 * (1.0 - t),
                "spine_03": 0.42 * (1.0 - t) + 0.16,
                "spine_02": 0.18 + 0.42 * t,
                "spine_01": 0.08 + 0.30 * t ** 1.7,
                "pelvis": 0.16 * t ** 2.0,
            }
            skin_weights.extend((influences, influences))
        for index in range(segments - 1):
            a = index * 2
            faces.append((a, a + 1, a + 3, a + 2))
        mesh = bpy.data.meshes.new(f"{variant}_stable_work_harness_mesh")
        mesh.from_pydata(vertices, [], faces)
        mesh.update()
        uv_layer = mesh.uv_layers.new(name="Leather strap UV")
        for loop in mesh.loops:
            uv_layer.data[loop.index].uv = uvs[loop.vertex_index]
        harness = bpy.data.objects.new(f"{variant}_stable_work_harness", mesh)
        bpy.context.collection.objects.link(harness)
        for polygon in mesh.polygons:
            polygon.use_smooth = True
        mesh.materials.append(leather_edge)
        solidify = harness.modifiers.new(name="Layered leather thickness", type="SOLIDIFY")
        solidify.thickness = 0.006
        solidify.offset = 0.0
        bevel = harness.modifiers.new(name="Rounded hand-worked edge", type="BEVEL")
        bevel.width = 0.0022
        bevel.segments = 2
        harness["identity_accessory"] = True
        harness["garment_archetype"] = CHARACTER_SPECS[variant]["garment_archetype"]
        _skin_original_mesh(harness, rig, skin_weights,
                            "armature-skinned cross-body work harness")

    # Role-authored silhouette cues use subdivided cloth/leather geometry and
    # blend across shoulders, spine, pelvis and thighs. They replace the
    # rejected rigid sphere/quad/torus accessories with deforming garments.
    role_layer = CHARACTER_SPECS[variant].get("role_layer", "")
    if role_layer == "stable_work_harness":
        add_leather_work_harness()
    elif role_layer:
        # The generic front/back mantle sheet failed the engine close-up: it
        # rendered as a rigid rectangular plate across the chest. Residents now
        # rely on UV-preserving tunic archetype deformation, hand-sewn
        # hem/cuffs and distinct dyed cloth until a truly fitted garment asset
        # can replace the rejected sheet without compromising the face/body.
        pass

    if variant == "player":
        # A small irregular wool roll bridges the skinned neck and Viking
        # neckline.  It follows the neck bone, covers the jagged skin/garment
        # intersection seen in close-up, and avoids a rigid primitive gorget.
        collar_bone = "neck" if "neck" in rig.data.bones else "spine_03"
        collar_center = rig.matrix_world @ rig.data.bones[collar_bone].head_local
        collar_vertices: list[tuple[float, float, float]] = []
        collar_faces: list[tuple[int, int, int, int]] = []
        collar_segments = 36
        collar_sides = 6
        for segment in range(collar_segments):
            angle = segment / collar_segments * math.tau
            irregularity = 1.0 + 0.028 * math.sin(angle * 5.0) + 0.016 * math.sin(angle * 11.0)
            for side in range(collar_sides):
                cross = side / collar_sides * math.tau
                tube = 0.0095
                collar_vertices.append((
                    (0.067 * irregularity + tube * math.cos(cross)) * math.cos(angle),
                    (0.058 * irregularity + tube * math.cos(cross)) * math.sin(angle),
                    tube * math.sin(cross),
                ))
        for segment in range(collar_segments):
            nxt_segment = (segment + 1) % collar_segments
            for side in range(collar_sides):
                nxt_side = (side + 1) % collar_sides
                a = segment * collar_sides + side
                b = nxt_segment * collar_sides + side
                c = nxt_segment * collar_sides + nxt_side
                d = segment * collar_sides + nxt_side
                collar_faces.append((a, b, c, d))
        collar_mesh = bpy.data.meshes.new(f"{variant}_soft_wool_collar_mesh")
        collar_mesh.from_pydata(collar_vertices, [], collar_faces)
        collar_mesh.update()
        collar = bpy.data.objects.new(f"{variant}_soft_wool_collar", collar_mesh)
        bpy.context.collection.objects.link(collar)
        collar.matrix_world = Matrix.Translation(collar_center + Vector((0.0, 0.0, -0.012)))
        for polygon in collar.data.polygons:
            polygon.use_smooth = True
        collar.data.materials.append(under_wool)
        bone_parent_keep_world(collar, collar_bone)

    def add_polyhaven_combat_gear() -> None:
        """Attach official 1K CC0 PBR equipment to the player rig.

        Poly Haven's glTFs arrive in Blender Z-up with useful source pivots:
        the estoc origin is at its guard and the shield is centered about its
        body.  Apply a shared fit matrix to every imported mesh before direct
        bone parenting so materials, UVs and relative part transforms survive
        export without an unselected intermediary Empty.
        """
        source_root = ROOT / "art-source/external/polyhaven"

        def import_gear(asset: str, target_matrix: Matrix,
                        bone_name: str) -> list[bpy.types.Object]:
            source = source_root / asset / f"{asset}_1k.gltf"
            if not source.is_file():
                raise RuntimeError(f"Required Poly Haven CC0 equipment source is missing: {source}")
            existing_objects = set(bpy.context.scene.objects)
            existing_materials = set(bpy.data.materials)
            existing_images = set(bpy.data.images)
            bpy.ops.import_scene.gltf(filepath=str(source))
            imported = [obj for obj in bpy.context.scene.objects if obj not in existing_objects]
            meshes = [obj for obj in imported if obj.type == "MESH"]
            if not meshes:
                raise RuntimeError(f"Poly Haven equipment import produced no mesh: {source}")
            # Snapshot imported datablocks before renaming them. Blender's
            # name-indexed collections can reorder while a datablock is
            # renamed; iterating the live collection repeatedly prefixed the
            # same material and skipped image names in the previous export.
            imported_materials = [
                item for item in bpy.data.materials if item not in existing_materials
            ]
            imported_images = [
                item for item in bpy.data.images if item not in existing_images
            ]
            for material in imported_materials:
                material.name = f"polyhaven_{asset}_{material.name}"
                _force_opaque_material(material)
            for image in imported_images:
                image.name = f"polyhaven_{asset}_{image.name}"
            if asset == "kite_shield":
                body_material = next((material for material in imported_materials
                                      if "kite_shield_body" in material.name.lower() and
                                      "clamp" not in material.name.lower() and
                                      "trim" not in material.name.lower()), None)
                if body_material and body_material.use_nodes:
                    diffuse_node = next((node for node in body_material.node_tree.nodes
                                         if node.type == "TEX_IMAGE" and node.image and
                                         "body_diff" in node.image.name.lower()), None)
                    if diffuse_node:
                        diffuse_node.image = _weathered_shield_albedo(diffuse_node.image)
            for index, mesh_obj in enumerate(meshes):
                source_world = mesh_obj.matrix_world.copy()
                mesh_obj.name = f"{variant}_polyhaven_{asset}_{index:02d}_{mesh_obj.name}"
                mesh_obj.data.name = f"{variant}_polyhaven_{asset}_{index:02d}_mesh"
                mesh_obj.matrix_world = target_matrix @ source_world
                bone_parent_keep_world(mesh_obj, bone_name)
            for imported_obj in imported:
                if imported_obj.type != "MESH":
                    bpy.data.objects.remove(imported_obj, do_unlink=True)
            return meshes

        right_bone = rig.data.bones["hand_r"]
        right_hand = rig.matrix_world @ right_bone.head_local.lerp(right_bone.tail_local, 0.55)
        # The source model's blade points upward after glTF's axis conversion.
        # Turn it about the guard so the relaxed hand carries the blade down at
        # the outside of the leg.  A 0.48 fit yields a plausible ~72 cm weapon
        # for this character rather than the near body-height rejected version.
        sword_fit = (Matrix.Translation(right_hand) @
                     Matrix.Rotation(math.radians(180.0), 4, "X") @
                     Matrix.Rotation(math.radians(-22.0), 4, "Y") @
                     Matrix.Rotation(math.radians(-3.0), 4, "Z") @
                     Matrix.Translation(Vector((0.0, 0.0, 0.075))) @
                     Matrix.Scale(0.48, 4))
        import_gear("antique_estoc", sword_fit, "hand_r")

        forearm_bone_name = (
            "forearm_l" if "forearm_l" in rig.data.bones else
            ("lowerarm_l" if "lowerarm_l" in rig.data.bones else "hand_l")
        )
        forearm_bone = rig.data.bones[forearm_bone_name]
        forearm = rig.matrix_world @ forearm_bone.head_local.lerp(forearm_bone.tail_local, 0.54)
        # Keep the shield centered on the forearm rather than hanging from the
        # wrist.  Its face remains just forward of the arm and its reduced fit
        # spans shoulder-to-hip without swallowing the full torso.
        shield_fit = (Matrix.Translation(forearm + Vector((0.0, -0.092, 0.018))) @
                      Matrix.Rotation(math.radians(-2.0), 4, "Z") @
                      Matrix.Rotation(math.radians(3.0), 4, "X") @
                      Matrix.Rotation(math.radians(13.0), 4, "Y") @
                      Matrix.Scale(0.36, 4))
        imported_shield = import_gear("kite_shield", shield_fit, forearm_bone_name)
        for shield_mesh in imported_shield:
            shield_mesh["shield_attachment"] = (
                "forearm_centred_with_visible_leather_retention_straps"
            )

        forearm_axis = (
            rig.matrix_world @ forearm_bone.tail_local -
            rig.matrix_world @ forearm_bone.head_local
        ).normalized()
        reference = Vector((0.0, 0.0, 1.0))
        if abs(forearm_axis.dot(reference)) > 0.92:
            reference = Vector((0.0, 1.0, 0.0))
        strap_a = forearm_axis.cross(reference).normalized()
        strap_b = forearm_axis.cross(strap_a).normalized()
        for strap_index, along in enumerate((0.35, 0.68), start=1):
            strap_centre = (
                rig.matrix_world @
                forearm_bone.head_local.lerp(forearm_bone.tail_local, along)
            )
            strap_points = [
                strap_centre +
                strap_a * math.cos(segment / 48 * math.tau) * 0.034 +
                strap_b * math.sin(segment / 48 * math.tau) * 0.029
                for segment in range(48)
            ]
            strap = _add_weighted_tube(
                f"{variant}_kite_shield_forearm_retention_strap_{strap_index}",
                strap_points, [0.0050] * len(strap_points),
                [{forearm_bone_name: 1.0}] * len(strap_points),
                rig, leather, "visible fitted leather shield retention strap",
                ring_segments=8, cyclic=True,
            )
            strap["shield_attachment"] = "two_point_forearm_retention"

    def add_combat_gear() -> None:
        wood = _procedural_wood_material(f"{variant}_Shield_Oak")
        right_bone = rig.data.bones["hand_r"]
        left_bone = rig.data.bones["hand_l"]
        right_hand = rig.matrix_world @ right_bone.head_local.lerp(right_bone.tail_local, 0.55)
        left_hand = rig.matrix_world @ left_bone.head_local.lerp(left_bone.tail_local, 0.55)
        sword_rotation = (Matrix.Rotation(math.radians(-12.0), 4, "Y") @
                          Matrix.Rotation(math.radians(4.0), 4, "X"))

        def sword_matrix(offset: tuple[float, float, float]) -> Matrix:
            return (Matrix.Translation(right_hand) @ sword_rotation @
                    Matrix.Translation(Vector(offset)))

        def forged_crossguard() -> bpy.types.Object:
            outline = [(-0.088, -0.020), (-0.080, -0.004), (-0.030, 0.010),
                       (0.0, 0.016), (0.030, 0.010), (0.080, -0.004),
                       (0.088, -0.020), (0.078, -0.030), (0.026, -0.004),
                       (0.0, -0.012), (-0.026, -0.004), (-0.078, -0.030)]
            thickness = 0.006
            vertices = [(x, -thickness, z) for x, z in outline]
            vertices += [(x, thickness, z) for x, z in outline]
            count = len(outline)
            faces = [tuple(range(count)), tuple(range(count, count * 2))[::-1]]
            for index in range(count):
                nxt = (index + 1) % count
                faces.append((index, nxt, count + nxt, count + index))
            mesh = bpy.data.meshes.new(f"{variant}_forged_crossguard_mesh")
            mesh.from_pydata(vertices, [], faces)
            mesh.update()
            guard_piece = bpy.data.objects.new(f"{variant}_forged_crossguard", mesh)
            bpy.context.collection.objects.link(guard_piece)
            guard_piece.matrix_world = sword_matrix((0.0, 0.0, 0.074))
            bevel = guard_piece.modifiers.new(name="Rounded forged quillons", type="BEVEL")
            bevel.width = 0.0035
            bevel.segments = 3
            guard_piece.data.materials.append(dark_iron)
            bone_parent_keep_world(guard_piece, "hand_r")
            return guard_piece

        # The hilt is centered in the articulated hand.  The blade begins above
        # the guard instead of passing through the palm, and its fuller keeps a
        # long blade readable without the former oversized toy-spike width.
        blade_sections = [(0.00, 0.023, 0.0038), (0.16, 0.023, 0.0036),
                          (0.48, 0.021, 0.0032), (0.61, 0.015, 0.0028),
                          (0.69, 0.001, 0.001)]
        blade_vertices: list[tuple[float, float, float]] = []
        for z, width, thickness in blade_sections:
            blade_vertices.extend([(-width, 0.0, z), (0.0, -thickness, z),
                                   (width, 0.0, z), (0.0, thickness, z)])
        blade_faces: list[tuple[int, ...]] = []
        for section in range(len(blade_sections) - 1):
            a = section * 4
            b = (section + 1) * 4
            for side in range(4):
                nxt = (side + 1) % 4
                blade_faces.append((a + side, b + side, b + nxt, a + nxt))
        blade_faces.append((0, 1, 2, 3))
        blade_mesh = bpy.data.meshes.new(f"{variant}_forged_sword_blade_mesh")
        blade_mesh.from_pydata(blade_vertices, [], blade_faces)
        blade_mesh.update()
        blade = bpy.data.objects.new(f"{variant}_forged_sword_blade", blade_mesh)
        bpy.context.collection.objects.link(blade)
        blade.matrix_world = sword_matrix((0.0, 0.0, 0.080))
        blade.name = f"{variant}_tapered_sword_blade"
        bevel = blade.modifiers.new(name="Honed blade edges", type="BEVEL")
        bevel.width = 0.0025
        bevel.segments = 1
        blade.data.materials.append(forged_steel)
        bone_parent_keep_world(blade, "hand_r")

        def blade_surface_detail(name: str, material: bpy.types.Material,
                                 edge_band: bool) -> bpy.types.Object:
            detail_vertices: list[tuple[float, float, float]] = []
            detail_faces: list[tuple[int, int, int, int]] = []
            def diamond_face_y(width: float, thickness: float, x: float,
                               surface: float) -> float:
                diamond_height = thickness * max(0.0, 1.0 - abs(x) / max(width, 0.0001))
                return surface * (diamond_height + 0.00018)
            if edge_band:
                # Separate narrow strips on both bevels and both faces catch a
                # controlled steel highlight without turning the whole sword
                # into the white emissive-looking slab from the prior capture.
                for surface in (-1.0, 1.0):
                    for side in (-1.0, 1.0):
                        for section in range(len(blade_sections) - 1):
                            start_z, start_width, start_thickness = blade_sections[section]
                            end_z, end_width, end_thickness = blade_sections[section + 1]
                            start_band = min(0.0033, start_width * 0.46)
                            end_band = min(0.0033, end_width * 0.46)
                            start_outer = side * start_width
                            start_inner = side * max(0.0, start_width - start_band)
                            end_outer = side * end_width
                            end_inner = side * max(0.0, end_width - end_band)
                            base = len(detail_vertices)
                            detail_vertices.extend([
                                (start_outer, diamond_face_y(start_width, start_thickness, start_outer, surface), start_z),
                                (start_inner, diamond_face_y(start_width, start_thickness, start_inner, surface), start_z),
                                (end_inner, diamond_face_y(end_width, end_thickness, end_inner, surface), end_z),
                                (end_outer, diamond_face_y(end_width, end_thickness, end_outer, surface), end_z),
                            ])
                            detail_faces.append((base, base + 1, base + 2, base + 3))
            else:
                # A recessed-looking central ribbon supplies the fuller.  It
                # ends before the tip, as on a forged one-handed arming sword.
                fuller_sections = blade_sections[:-1]
                for surface in (-1.0, 1.0):
                    for section in range(len(fuller_sections) - 1):
                        start_z, start_width, start_thickness = fuller_sections[section]
                        end_z, end_width, end_thickness = fuller_sections[section + 1]
                        start_half = min(0.0065, start_width * 0.36)
                        end_half = min(0.0065, end_width * 0.36)
                        start_edge_y = surface * (start_thickness * (1.0 - start_half / start_width) + 0.00018)
                        start_centre_y = surface * (start_thickness + 0.00018)
                        end_edge_y = surface * (end_thickness * (1.0 - end_half / end_width) + 0.00018)
                        end_centre_y = surface * (end_thickness + 0.00018)
                        segment_start_z = start_z + (0.008 if section == 0 else 0.0)
                        base = len(detail_vertices)
                        detail_vertices.extend([
                            (-start_half, start_edge_y, segment_start_z),
                            (0.0, start_centre_y, segment_start_z),
                            (start_half, start_edge_y, segment_start_z),
                            (-end_half, end_edge_y, end_z),
                            (0.0, end_centre_y, end_z),
                            (end_half, end_edge_y, end_z),
                        ])
                        detail_faces.append((base, base + 1, base + 4, base + 3))
                        detail_faces.append((base + 1, base + 2, base + 5, base + 4))
            mesh = bpy.data.meshes.new(f"{variant}_{name}_mesh")
            mesh.from_pydata(detail_vertices, [], detail_faces)
            mesh.update()
            detail = bpy.data.objects.new(f"{variant}_{name}", mesh)
            bpy.context.collection.objects.link(detail)
            detail.matrix_world = sword_matrix((0.0, 0.0, 0.080))
            detail.data.materials.append(material)
            bone_parent_keep_world(detail, "hand_r")
            return detail

        blade_surface_detail("sword_honed_edge_strips", honed_steel, True)
        blade_surface_detail("sword_dark_fuller", fuller_steel, False)
        forged_crossguard()
        bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=0.015, depth=0.135,
                                            end_fill_type="TRIFAN", calc_uvs=True,
                                            location=right_hand + Vector((0.0, 0.0, -0.004)))
        grip = bpy.context.object
        grip.name = f"{variant}_sword_leather_grip"
        grip.matrix_world = sword_matrix((0.0, 0.0, -0.004))
        grip.data.materials.append(leather)
        bone_parent_keep_world(grip, "hand_r")
        wrap_vertices: list[tuple[float, float, float]] = []
        wrap_faces: list[tuple[int, int, int, int]] = []
        for band in range(7):
            centre_z = -0.058 + band * 0.019
            for segment in range(16):
                angle = segment / 16.0 * math.tau
                nxt_angle = (segment + 1) / 16.0 * math.tau
                base = len(wrap_vertices)
                wrap_vertices.extend([
                    (math.cos(angle) * 0.0158, math.sin(angle) * 0.0158, centre_z - 0.0013),
                    (math.cos(nxt_angle) * 0.0158, math.sin(nxt_angle) * 0.0158, centre_z - 0.0013),
                    (math.cos(nxt_angle) * 0.0158, math.sin(nxt_angle) * 0.0158, centre_z + 0.0013),
                    (math.cos(angle) * 0.0158, math.sin(angle) * 0.0158, centre_z + 0.0013),
                ])
                wrap_faces.append((base, base + 1, base + 2, base + 3))
        wrap_mesh = bpy.data.meshes.new(f"{variant}_sword_grip_wrap_mesh")
        wrap_mesh.from_pydata(wrap_vertices, [], wrap_faces)
        wrap_mesh.update()
        grip_wrap = bpy.data.objects.new(f"{variant}_sword_grip_wrap", wrap_mesh)
        bpy.context.collection.objects.link(grip_wrap)
        grip_wrap.matrix_world = sword_matrix((0.0, 0.0, -0.004))
        grip_wrap.data.materials.append(leather_edge)
        bone_parent_keep_world(grip_wrap, "hand_r")
        bpy.ops.mesh.primitive_uv_sphere_add(segments=24, ring_count=12, radius=0.019,
                                            location=right_hand + Vector((0.0, 0.0, -0.091)))
        pommel = bpy.context.object
        pommel.name = f"{variant}_sword_pommel"
        pommel.matrix_world = sword_matrix((0.0, 0.0, -0.091))
        pommel.data.materials.append(dark_iron)
        bone_parent_keep_world(pommel, "hand_r")

        shield_outline = [(-0.21, 0.32), (-0.27, 0.29), (-0.31, 0.19),
                          (-0.31, 0.08), (-0.27, -0.08), (-0.20, -0.23),
                          (-0.10, -0.34), (0.0, -0.42), (0.10, -0.34),
                          (0.20, -0.23), (0.27, -0.08), (0.31, 0.08),
                          (0.31, 0.19), (0.27, 0.29), (0.21, 0.32)]

        def heater_shield(name: str, scale: float, depth: float, y_offset: float,
                          material: bpy.types.Material, rim_only: bool = False) -> bpy.types.Object:
            outline = shield_outline
            # Vertices are local to the shield object.  Baking the hand's world
            # coordinates into both the mesh and object transform displaced the
            # former shield below ground in the exported hierarchy.
            # A shallow compound bow catches highlights like a laminated wood
            # shield; the former perfectly flat slab looked like UI geometry.
            front = [(x * scale, -depth - (x * scale) ** 2 * 0.20, z * scale) for x, z in outline]
            back = [(x * scale, depth - (x * scale) ** 2 * 0.20, z * scale) for x, z in outline]
            count = len(outline)
            if rim_only:
                inset = 0.90
                inner_front = [(x * inset, y - 0.002, z * inset) for x, y, z in front]
                inner_back = [(x * inset, y + 0.002, z * inset) for x, y, z in back]
                vertices = front + inner_front + back + inner_back
                faces = []
                for index in range(count):
                    nxt = (index + 1) % count
                    faces.append((index, nxt, count + nxt, count + index))
                    faces.append((count * 2 + nxt, count * 2 + index,
                                  count * 3 + index, count * 3 + nxt))
                    faces.append((index, count * 2 + index, count * 2 + nxt, nxt))
                    faces.append((count + nxt, count * 3 + nxt,
                                  count * 3 + index, count + index))
            else:
                # The shield is bowed, so its front and back are not planar.
                # Explicit triangle fans provide stable UV tangents for the
                # authored normal map; a single non-planar n-gon did not.
                front_centre = len(front) + len(back)
                back_centre = front_centre + 1
                vertices = front + back + [(0.0, -depth, 0.0),
                                           (0.0, depth, 0.0)]
                faces = []
                for index in range(count):
                    nxt = (index + 1) % count
                    faces.append((front_centre, index, nxt))
                    faces.append((back_centre, count + nxt, count + index))
                    faces.append((index, nxt, count + nxt, count + index))
            mesh = bpy.data.meshes.new(f"{variant}_{name}_mesh")
            mesh.from_pydata(vertices, [], faces)
            mesh.update()
            uv_layer = mesh.uv_layers.new(name="Shield plank UV")
            for polygon in mesh.polygons:
                for loop_index in polygon.loop_indices:
                    vertex = mesh.vertices[mesh.loops[loop_index].vertex_index].co
                    uv_layer.data[loop_index].uv = (vertex.x / (0.70 * scale) + 0.5,
                                                    vertex.z / (0.86 * scale) + 0.5)
            shield_piece = bpy.data.objects.new(f"{variant}_{name}", mesh)
            bpy.context.collection.objects.link(shield_piece)
            shield_piece.matrix_world = Matrix.Translation(left_hand + Vector((0.0, y_offset, 0.03)))
            bpy.context.view_layer.update()
            bevel = shield_piece.modifiers.new(name="Hand forged rolled edge", type="BEVEL")
            bevel.width = 0.005 if rim_only else 0.004
            bevel.segments = 3
            shield_piece.data.materials.append(material)
            bone_parent_keep_world(shield_piece, "hand_l")
            return shield_piece

        # A 0.61 m heater shield has plausible body coverage without becoming
        # the former oversized round disk.  Its dark rawhide binding avoids the
        # glaring silver outline that made the rejected shield look like UI.
        shield_scale = 0.78
        heater_shield("heater_shield_rawhide_edge", 0.82, 0.018, -0.105, rawhide, True)
        heater_shield("heater_shield_oak_face", shield_scale, 0.022, -0.132, wood)

        # Low hammered rivets are one joined mesh, not repeated loose props.
        # They are inset from the binding and follow the shield's shallow bow.
        rivet_vertices: list[tuple[float, float, float]] = []
        rivet_faces: list[tuple[int, ...]] = []
        for outline_index in (0, 2, 4, 6, 7, 8, 10, 12, 14):
            outline_x, outline_z = shield_outline[outline_index]
            centre_x = outline_x * shield_scale * 0.88
            centre_z = outline_z * shield_scale * 0.88
            surface_y = -0.022 - centre_x * centre_x * 0.20
            first = len(rivet_vertices)
            rivet_vertices.append((centre_x, surface_y - 0.0045, centre_z))
            segments = 12
            rings = 3
            for ring in range(1, rings + 1):
                phi = ring / rings * math.pi * 0.5
                radius = 0.006 * math.sin(phi)
                y = surface_y - 0.0045 * math.cos(phi)
                for segment in range(segments):
                    angle = segment / segments * math.tau
                    rivet_vertices.append((centre_x + math.cos(angle) * radius,
                                           y,
                                           centre_z + math.sin(angle) * radius))
            for segment in range(segments):
                rivet_faces.append((first, first + 1 + segment,
                                    first + 1 + (segment + 1) % segments))
            for ring in range(1, rings):
                ring_a = first + 1 + (ring - 1) * segments
                ring_b = first + 1 + ring * segments
                for segment in range(segments):
                    nxt = (segment + 1) % segments
                    rivet_faces.append((ring_a + segment, ring_b + segment,
                                        ring_b + nxt, ring_a + nxt))
        rivet_mesh = bpy.data.meshes.new(f"{variant}_shield_rivets_mesh")
        rivet_mesh.from_pydata(rivet_vertices, [], rivet_faces)
        rivet_mesh.update()
        rivets = bpy.data.objects.new(f"{variant}_shield_blackened_rivets", rivet_mesh)
        bpy.context.collection.objects.link(rivets)
        rivets.matrix_world = Matrix.Translation(left_hand + Vector((0.0, -0.132, 0.03)))
        for polygon in rivets.data.polygons:
            polygon.use_smooth = True
        rivets.data.materials.append(dark_iron)
        bone_parent_keep_world(rivets, "hand_l")

        boss_segments = 32
        boss_rings = 5
        boss_radius = 0.055
        boss_depth = 0.020
        boss_vertices = [(0.0, -boss_depth, 0.0)]
        for ring in range(1, boss_rings + 1):
            t = ring / boss_rings
            radius = boss_radius * math.sin(t * math.pi * 0.5)
            y = -boss_depth * math.cos(t * math.pi * 0.5)
            for segment in range(boss_segments):
                angle = segment / boss_segments * math.tau
                boss_vertices.append((math.cos(angle) * radius, y, math.sin(angle) * radius))
        boss_faces = []
        for segment in range(boss_segments):
            boss_faces.append((0, 1 + segment, 1 + (segment + 1) % boss_segments))
        for ring in range(1, boss_rings):
            first = 1 + (ring - 1) * boss_segments
            second = 1 + ring * boss_segments
            for segment in range(boss_segments):
                nxt = (segment + 1) % boss_segments
                boss_faces.append((first + segment, second + segment,
                                   second + nxt, first + nxt))
        boss_mesh = bpy.data.meshes.new(f"{variant}_forged_shield_boss_mesh")
        boss_mesh.from_pydata(boss_vertices, [], boss_faces)
        boss_mesh.update()
        boss = bpy.data.objects.new(f"{variant}_forged_shield_boss", boss_mesh)
        bpy.context.collection.objects.link(boss)
        boss.matrix_world = Matrix.Translation(left_hand + Vector((0.0, -0.176, 0.03)))
        boss.name = f"{variant}_shield_iron_boss"
        for polygon in boss.data.polygons:
            polygon.use_smooth = True
        boss.data.materials.append(dark_iron)
        bone_parent_keep_world(boss, "hand_l")

    if variant == "player":
        add_polyhaven_combat_gear()
    elif variant == "bandit":
        add_combat_gear()

    # Sleeves, hose and footwear now come from fitted CC0 MakeHuman garments.
    # Do not rebuild them from cones/spheres: those rigid bone children were the
    # tubular legs, slipper openings and disconnected elbow shells visible in
    # the previous engine capture.

    # Waist shaping is integral to the skinned tunic. No pelvis-parented slab,
    # buckle, or coarse polygon-colored belt is exported.


def build_character(variant: str) -> tuple[bpy.types.Object, bpy.types.Object]:
    human_service = mpfb_symbol("mpfb.services.humanservice", "HumanService")
    asset_service = mpfb_symbol("mpfb.services.assetservice", "AssetService")
    spec = CHARACTER_SPECS[variant]
    female = bool(spec["female"])
    age = float(spec["age"])
    muscle = float(spec["muscle"])

    basemesh = human_service.create_human()
    basemesh.name = f"{variant}_body"
    configure_body(basemesh, variant, female, age, muscle)

    skin_name = spec["skin"]
    skin_path = asset_service.find_asset_absolute_path(skin_name, asset_subdir="skins")
    if not skin_path:
        raise RuntimeError(f"Required MPFB CC0 skin is missing: {skin_name}")
    human_service.set_character_skin(skin_path, basemesh, skin_type="GAMEENGINE")

    rig = human_service.add_builtin_rig(basemesh, "game_engine")
    rig.name = f"{variant}_rig"

    # A true lower-body garment prevents the hidden modern shirt from
    # z-fighting through the fitted outer wool. Bandits retain their existing
    # rough casual base while every peaceful resident gets the Viking layer.
    under_layer = (
        "male_casualsuit05.mhclo" if variant == "bandit"
        else "rehmanpolanski_viking_pants.mhclo"
    )
    # The player uses the bundled continuous-crown braid. Village bases use
    # several other CC0 silhouettes; do not collapse these to one shared mesh.
    hair = HAIR_ASSETS[variant]
    if variant != "bandit":
        primary_outfit = (
            ("clothes", "rehmanpolanski_viking_tunic.mhclo", "Clothes"),
            ("clothes", "rehmanpolanski_viking_boots.mhclo", "Clothes"),
        )
    else:
        primary_outfit = (
            ("clothes", "wdg_mycenaean_tunic.mhclo", "Clothes"),
            ("clothes", "shoes03.mhclo", "Clothes"),
        )
    character_assets = (
        ("eyes", "high-poly.mhclo", "Eyes"),
        ("eyebrows", EYEBROW_ASSETS[variant], "Eyebrows"),
        ("eyelashes", "eyelashes01.mhclo", "Eyelashes"),
        ("teeth", "teeth_base.mhclo", "Teeth"),
        ("hair", hair, "Hair"),
        ("clothes", under_layer, "Clothes"),
    ) + primary_outfit
    for subdir, filename, asset_type in character_assets:
        add_asset(human_service, asset_service, basemesh, subdir, filename, asset_type)
    author_medieval_finish(variant, rig)
    return basemesh, rig


def create_actions(rig: bpy.types.Object, variant: str) -> None:
    rig.animation_data_create()
    for bone in rig.pose.bones:
        bone.rotation_mode = "XYZ"
    peaceful_hands = 0.14 if variant.startswith("villager_") else 1.0
    created_actions: list[str] = []

    def reset_pose() -> None:
        for bone in rig.pose.bones:
            bone.location = Vector((0.0, 0.0, 0.0))
            bone.rotation_euler = (0.0, 0.0, 0.0)

    def key(frame: int, rotations: dict[str, tuple[float, float, float]] | None = None,
            locations: dict[str, tuple[float, float, float]] | None = None,
            grip_strength: float = 1.0) -> None:
        reset_pose()
        # Close the articulated fingers around the palm-centered equipment
        # anchors in every clip; the open MakeHuman rest hand visibly passed
        # through the hilt and shield grip in engine captures.
        for side in ("l", "r"):
            for digit in ("index", "middle", "ring", "pinky"):
                for joint, curl in (("01", 0.72), ("02", 1.06), ("03", 0.84)):
                    bone_name = f"{digit}_{joint}_{side}"
                    if bone_name in rig.pose.bones:
                        rig.pose.bones[bone_name].rotation_euler.x = curl * grip_strength
            for joint, curl in (("01", 0.46), ("02", 0.70), ("03", 0.52)):
                bone_name = f"thumb_{joint}_{side}"
                if bone_name in rig.pose.bones:
                    rig.pose.bones[bone_name].rotation_euler.x = curl * grip_strength
                    rig.pose.bones[bone_name].rotation_euler.z = (-0.20 if side == "l" else 0.20) * grip_strength
        for name, rotation in (rotations or {}).items():
            if name in rig.pose.bones:
                rig.pose.bones[name].rotation_euler = rotation
        for name, location in (locations or {}).items():
            if name in rig.pose.bones:
                rig.pose.bones[name].location = location
        for bone in rig.pose.bones:
            bone.keyframe_insert(data_path="rotation_euler", frame=frame)
            bone.keyframe_insert(data_path="location", frame=frame)

    def action(name: str, poses: list[tuple[int, dict, dict | None]],
               grip_strength: float = 1.0) -> None:
        clip = bpy.data.actions.new(name)
        clip.use_fake_user = True
        rig.animation_data.action = clip
        for frame, rotations, locations in poses:
            key(frame, rotations, locations, grip_strength)
        created_actions.append(name)

    relaxed_base = {
        "upperarm_l": (0.045, 0.0, -0.46), "upperarm_r": (0.045, 0.0, 0.46),
        "lowerarm_l": (0.10, 0.0, -0.025), "lowerarm_r": (0.10, 0.0, 0.025),
    }
    relaxed_middle = {
        "upperarm_l": (0.055, 0.0, -0.45), "upperarm_r": (0.055, 0.0, 0.45),
        "lowerarm_l": (0.115, 0.0, -0.025), "lowerarm_r": (0.115, 0.0, 0.025),
        "spine_03": (0.012, 0.0, 0.008), "head": (-0.008, 0.0, 0.0),
    }
    if variant in VILLAGER_VARIANTS:
        identity_index = VILLAGER_VARIANTS.index(variant)
        profile = CHARACTER_SPECS[variant]["profile"]
        asymmetry = -1.0 if identity_index % 2 else 1.0
        arm_drop = 0.50 + profile[2] * 0.22
        elbow_bend = 0.10 + profile[1] * 0.16
        signature = {
            "upperarm_l": (0.035 + profile[0] * 0.07, 0.0,
                           -arm_drop - asymmetry * 0.025),
            "upperarm_r": (0.035 + profile[1] * 0.06, 0.0,
                           arm_drop - asymmetry * 0.025),
            "lowerarm_l": (elbow_bend + asymmetry * 0.025, 0.0, -0.055),
            "lowerarm_r": (elbow_bend - asymmetry * 0.025, 0.0, 0.055),
            "spine_02": ((profile[1] - 0.50) * 0.10, 0.0, 0.0),
            "spine_03": (0.012 + profile[0] * 0.025, 0.0,
                         asymmetry * (0.012 + identity_index * 0.0015)),
            "head": ((profile[1] - 0.50) * -0.045, 0.0,
                     -asymmetry * 0.006),
        }
        relaxed_base.update(signature)
        relaxed_middle.update(signature)

    action("Relaxed", [
        (1, relaxed_base, None),
        (31, relaxed_middle, {"pelvis": (0.0, 0.0, 0.006)}),
        (61, relaxed_base, None),
    ], grip_strength=peaceful_hands if variant.startswith("villager_") else 0.24)

    idle_base = dict(relaxed_base) if variant.startswith("villager_") else {
        "upperarm_l": (0.045, 0.0, -0.52), "upperarm_r": (0.035, 0.0, 0.50),
        "lowerarm_l": (0.12, 0.0, -0.035), "lowerarm_r": (0.09, 0.0, 0.025),
        "spine_03": (0.0, 0.0, -0.012),
    }
    idle_middle = dict(relaxed_middle) if variant.startswith("villager_") else {
        "upperarm_l": (0.055, 0.0, -0.51), "upperarm_r": (0.045, 0.0, 0.49),
        "lowerarm_l": (0.135, 0.0, -0.030), "lowerarm_r": (0.105, 0.0, 0.030),
        "spine_03": (0.018, 0.0, 0.012), "head": (-0.01, 0.0, 0.0),
    }
    action("Idle", [
        (1, idle_base, None),
        (31, idle_middle, {"pelvis": (0.0, 0.0, 0.008)}),
        (61, idle_base, None),
    ], grip_strength=peaceful_hands)
    action("Walk", [
        (1, {"thigh_l": (0.42, 0.0, 0.0), "thigh_r": (-0.34, 0.0, 0.0), "calf_r": (0.32, 0.0, 0.0), "upperarm_l": (-0.28, 0.0, -0.48), "upperarm_r": (0.28, 0.0, 0.48), "spine_02": (0.035, 0.0, 0.0)}, None),
        (8, {"thigh_l": (0.04, 0.0, 0.0), "thigh_r": (-0.04, 0.0, 0.0), "calf_r": (0.54, 0.0, 0.0), "upperarm_l": (0.02, 0.0, -0.50), "upperarm_r": (0.02, 0.0, 0.50), "spine_02": (0.025, 0.0, 0.0)}, {"pelvis": (0.0, 0.0, 0.035)}),
        (16, {"thigh_l": (-0.34, 0.0, 0.0), "thigh_r": (0.42, 0.0, 0.0), "calf_l": (0.32, 0.0, 0.0), "upperarm_l": (0.28, 0.0, -0.48), "upperarm_r": (-0.28, 0.0, 0.48), "spine_02": (0.035, 0.0, 0.0)}, None),
        (24, {"thigh_l": (-0.04, 0.0, 0.0), "thigh_r": (0.04, 0.0, 0.0), "calf_l": (0.54, 0.0, 0.0), "upperarm_l": (0.02, 0.0, -0.50), "upperarm_r": (0.02, 0.0, 0.50), "spine_02": (0.025, 0.0, 0.0)}, {"pelvis": (0.0, 0.0, 0.035)}),
        (31, {"thigh_l": (0.42, 0.0, 0.0), "thigh_r": (-0.34, 0.0, 0.0), "calf_r": (0.32, 0.0, 0.0), "upperarm_l": (-0.28, 0.0, -0.48), "upperarm_r": (0.28, 0.0, 0.48), "spine_02": (0.035, 0.0, 0.0)}, None),
    ], grip_strength=peaceful_hands)
    action("Run", [
        (1, {"thigh_l": (0.68, 0.0, 0.0), "thigh_r": (-0.50, 0.0, 0.0), "calf_r": (0.68, 0.0, 0.0), "upperarm_l": (-0.52, 0.0, 0.0), "upperarm_r": (0.52, 0.0, 0.0), "spine_02": (0.12, 0.0, 0.0)}, None),
        (6, {"thigh_l": (0.12, 0.0, 0.0), "thigh_r": (0.05, 0.0, 0.0), "calf_l": (0.42, 0.0, 0.0), "calf_r": (0.48, 0.0, 0.0), "spine_02": (0.14, 0.0, 0.0)}, {"pelvis": (0.0, 0.0, 0.075)}),
        (11, {"thigh_l": (-0.50, 0.0, 0.0), "thigh_r": (0.68, 0.0, 0.0), "calf_l": (0.68, 0.0, 0.0), "upperarm_l": (0.52, 0.0, 0.0), "upperarm_r": (-0.52, 0.0, 0.0), "spine_02": (0.12, 0.0, 0.0)}, None),
        (16, {"thigh_l": (0.05, 0.0, 0.0), "thigh_r": (0.12, 0.0, 0.0), "calf_l": (0.48, 0.0, 0.0), "calf_r": (0.42, 0.0, 0.0), "spine_02": (0.14, 0.0, 0.0)}, {"pelvis": (0.0, 0.0, 0.075)}),
        (21, {"thigh_l": (0.68, 0.0, 0.0), "thigh_r": (-0.50, 0.0, 0.0), "calf_r": (0.68, 0.0, 0.0), "upperarm_l": (-0.52, 0.0, 0.0), "upperarm_r": (0.52, 0.0, 0.0), "spine_02": (0.12, 0.0, 0.0)}, None),
    ])
    action("Crouch", [(1, {}, None), (14, {"thigh_l": (0.72, 0.0, 0.0), "thigh_r": (0.72, 0.0, 0.0), "calf_l": (-1.05, 0.0, 0.0), "calf_r": (-1.05, 0.0, 0.0), "spine_02": (0.22, 0.0, 0.0)}, {"pelvis": (0.0, 0.0, -0.36)}), (28, {"thigh_l": (0.72, 0.0, 0.0), "thigh_r": (0.72, 0.0, 0.0), "calf_l": (-1.05, 0.0, 0.0), "calf_r": (-1.05, 0.0, 0.0), "spine_02": (0.22, 0.0, 0.0)}, {"pelvis": (0.0, 0.0, -0.36)})])
    action("Jump", [(1, {"thigh_l": (0.18, 0.0, 0.0), "thigh_r": (0.18, 0.0, 0.0)}, None), (12, {"thigh_l": (-0.24, 0.0, 0.0), "thigh_r": (-0.24, 0.0, 0.0), "upperarm_l": (-0.34, 0.0, 0.0), "upperarm_r": (-0.34, 0.0, 0.0)}, {"Root": (0.0, 0.0, 0.20)}), (24, {}, None)])
    guard = {
        # Shield hand forward at upper-chest height, elbow behind it to absorb
        # impact; sword hand stays high and close enough for a counter-cut.
        "upperarm_l": (0.45, 0.0, -0.30), "lowerarm_l": (0.50, 0.0, -0.14),
        "hand_l": (0.0, -0.15, -0.14),
        "upperarm_r": (0.55, 0.0, 0.36), "lowerarm_r": (0.68, 0.0, 0.12),
        "hand_r": (0.0, -0.30, 0.15),
        "spine_02": (0.075, 0.0, -0.055), "spine_03": (0.08, 0.0, -0.08),
        # Stagger and soften the legs so the pose has an actual defensive base
        # instead of the rejected upright mannequin stance.
        "thigh_l": (0.10, 0.0, -0.075), "thigh_r": (-0.075, 0.0, 0.055),
        "calf_l": (-0.13, 0.0, 0.0), "calf_r": (-0.10, 0.0, 0.0),
    }
    guard_location = {"pelvis": (0.0, -0.025, -0.045)}
    guard_breathe = {**guard, "spine_03": (0.095, 0.0, -0.07), "head": (-0.018, 0.0, 0.025)}
    action("CombatIdle", [(1, guard, guard_location), (22, guard_breathe, {"pelvis": (0.0, -0.025, -0.035)}), (43, guard, guard_location)], grip_strength=1.12)
    combat_step_a = {**guard, "thigh_l": (0.31, 0.0, -0.075), "thigh_r": (-0.27, 0.0, 0.055), "calf_r": (0.28, 0.0, 0.0), "spine_02": (0.085, 0.0, -0.045)}
    combat_step_b = {**guard, "thigh_l": (-0.27, 0.0, -0.075), "thigh_r": (0.31, 0.0, 0.055), "calf_l": (0.28, 0.0, 0.0), "spine_02": (0.085, 0.0, -0.045)}
    action("CombatWalk", [(1, combat_step_a, guard_location), (12, guard, {"pelvis": (0.0, -0.01, -0.018)}), (23, combat_step_b, guard_location), (34, guard, {"pelvis": (0.0, -0.01, -0.018)}), (45, combat_step_a, guard_location)], grip_strength=1.12)
    draw_mid = {**guard, "upperarm_r": (-0.58, 0.0, 0.68), "lowerarm_r": (-0.82, 0.0, 0.34), "hand_r": (0.0, -0.62, 0.28), "spine_03": (-0.08, 0.0, 0.14)}
    action("DrawSword", [(1, idle_base, None), (12, draw_mid, None), (24, guard, guard_location)], grip_strength=1.14)
    action("SheathSword", [(1, guard, guard_location), (12, draw_mid, None), (24, idle_base, None)], grip_strength=0.42)
    light_windup = {**guard, "upperarm_r": (-0.78, 0.0, -0.36), "lowerarm_r": (-0.60, 0.0, -0.28)}
    light_contact = {**guard, "upperarm_r": (1.02, 0.0, 0.72), "lowerarm_r": (0.76, 0.0, 0.32), "hand_r": (0.0, 0.36, -0.16), "spine_03": (0.0, 0.0, 0.26)}
    action("AttackLight", [(1, light_windup, guard_location), (9, light_contact, None), (18, guard, guard_location)], grip_strength=1.18)
    heavy_windup = {**guard, "upperarm_l": (0.38, 0.0, -0.20), "lowerarm_l": (0.48, 0.0, -0.12), "upperarm_r": (-1.20, 0.0, -0.48), "lowerarm_r": (-0.92, 0.0, -0.30), "spine_03": (-0.18, 0.0, 0.0)}
    heavy_contact = {**guard, "upperarm_l": (0.42, 0.0, -0.22), "lowerarm_l": (0.52, 0.0, -0.14), "upperarm_r": (1.35, 0.0, 0.82), "lowerarm_r": (1.02, 0.0, 0.36), "hand_r": (0.0, 0.72, -0.18), "spine_03": (0.24, 0.0, 0.18)}
    action("AttackHeavy", [(1, heavy_windup, guard_location), (15, heavy_contact, None), (30, guard, guard_location)], grip_strength=1.20)
    # Blocking is a shield-led defensive action, not CombatIdle under a second
    # name. The ready pose already covers the head/upper chest, the impact frame
    # drives the shield shoulder and elbow materially forward while the torso and
    # staggered legs absorb force, and the settle returns to a loop-safe guard.
    block_ready = {
        **guard,
        "upperarm_l": (0.72, -0.16, -0.16),
        "lowerarm_l": (0.82, -0.10, -0.34),
        "hand_l": (-0.10, -0.28, -0.34),
        "upperarm_r": (0.48, 0.0, 0.25),
        "lowerarm_r": (0.78, -0.05, 0.06),
        "hand_r": (0.0, -0.38, 0.10),
        "spine_02": (0.13, 0.0, -0.12),
        "spine_03": (0.15, 0.0, -0.16),
        "head": (-0.025, 0.0, 0.06),
        "thigh_l": (0.16, 0.0, -0.11),
        "thigh_r": (-0.12, 0.0, 0.08),
        "calf_l": (-0.20, 0.0, 0.0),
        "calf_r": (-0.16, 0.0, 0.0),
    }
    block_impact = {
        **block_ready,
        "upperarm_l": (0.98, -0.30, -0.02),
        "lowerarm_l": (1.22, -0.18, -0.46),
        "hand_l": (-0.18, -0.48, -0.44),
        "upperarm_r": (0.32, 0.0, 0.14),
        "lowerarm_r": (0.92, -0.08, 0.02),
        "spine_02": (0.24, -0.04, -0.20),
        "spine_03": (0.26, -0.08, -0.24),
        "head": (-0.09, 0.03, 0.12),
        "thigh_l": (0.25, 0.0, -0.14),
        "thigh_r": (-0.20, 0.0, 0.10),
        "calf_l": (-0.28, 0.0, 0.0),
        "calf_r": (-0.23, 0.0, 0.0),
    }
    block_settle = {
        **block_ready,
        "upperarm_l": (0.82, -0.21, -0.10),
        "lowerarm_l": (0.94, -0.13, -0.39),
        "hand_l": (-0.13, -0.36, -0.38),
        "spine_02": (0.17, -0.015, -0.15),
        "spine_03": (0.19, -0.025, -0.19),
        "head": (-0.05, 0.01, 0.08),
    }
    block_ready_location = {"pelvis": (0.0, -0.075, -0.080)}
    block_impact_location = {"pelvis": (0.0, -0.140, -0.140)}
    block_settle_location = {"pelvis": (0.0, -0.095, -0.100)}
    action("Block", [
        (1, block_ready, block_ready_location),
        (7, block_impact, block_impact_location),
        (15, block_settle, block_settle_location),
        (24, block_ready, block_ready_location),
    ], grip_strength=1.18)
    action("Dodge", [(1, {}, None), (8, {"spine_02": (0.38, 0.0, 0.12), "thigh_l": (0.35, 0.0, 0.0), "thigh_r": (-0.35, 0.0, 0.0)}, {"pelvis": (0.0, 0.0, -0.10)}), (18, {}, None)])
    action("Hit", [(1, {}, None), (5, {"spine_03": (-0.34, 0.0, 0.22), "head": (0.24, 0.0, 0.0)}, None), (14, {}, None)])
    action("Death", [(1, {}, None), (24, {"Root": (0.0, 1.46, 0.0)}, {"pelvis": (0.0, 0.0, -0.55)}), (48, {"Root": (0.0, 1.54, 0.0)}, {"pelvis": (0.0, 0.0, -0.72)})])
    work_index = VILLAGER_VARIANTS.index(variant) if variant in VILLAGER_VARIANTS else 0
    work_profile = CHARACTER_SPECS[variant]["profile"]
    work_side = -1.0 if work_index % 2 else 1.0
    work_reach = 0.30 + work_profile[2] * 0.24
    work_lean = 0.10 + work_profile[1] * 0.13
    work_open = {
        "upperarm_l": (0.14 + work_profile[0] * 0.12, 0.0,
                       -0.40 - work_side * 0.025),
        "upperarm_r": (-0.12 - work_profile[2] * 0.10, 0.0,
                       0.40 - work_side * 0.025),
        "lowerarm_l": (work_reach, 0.0, -0.08),
        "lowerarm_r": (work_reach + 0.09, 0.0, 0.10),
        "spine_03": (work_lean * 0.35, 0.0, work_side * 0.025),
        "head": (-work_lean * 0.12, 0.0, -work_side * 0.012),
    }
    work_contact = {
        "upperarm_l": (-work_reach, 0.0, -0.36 - work_side * 0.018),
        "upperarm_r": (-work_reach - 0.07, 0.0, 0.35 - work_side * 0.018),
        "lowerarm_l": (0.49 + work_profile[0] * 0.12, 0.0, -0.10),
        "lowerarm_r": (0.53 + work_profile[1] * 0.12, 0.0, 0.12),
        "spine_03": (work_lean, 0.0, work_side * 0.045),
        "head": (-work_lean * 0.20, 0.0, -work_side * 0.020),
    }
    action("Work", [
        (1, work_open, None),
        (18, work_contact, {"pelvis": (work_side * 0.006, 0.0, -0.012)}),
        (36, work_open, None),
    ], grip_strength=0.30 if variant.startswith("villager_") else 1.0)
    riding_seat = {
        # Abduct the thighs around the saddle, then let the shins drape down
        # outside the barrel.  These angles are measured against the exported
        # skeleton: knees are ~0.55 m apart, feet ~0.69 m apart and ~0.54 m
        # below the pelvis, avoiding the previous legs-inside-horse pose.
        "thigh_l": (0.55, 0.80, -0.52), "thigh_r": (0.55, -0.80, 0.52),
        "calf_l": (-0.90, 0.0, 0.10), "calf_r": (-0.90, 0.0, -0.10),
        # Bring both hands inward and forward to the rein line instead of
        # leaving the rider's arms splayed through the horse's shoulders.
        "upperarm_l": (-0.52, 0.0, -0.40), "upperarm_r": (-0.52, 0.0, 0.40),
        "lowerarm_l": (-0.70, 0.0, -0.30), "lowerarm_r": (-0.70, 0.0, 0.30),
        "spine_02": (0.06, 0.0, 0.0),
    }
    if variant == "player":
        # Mounted locomotion is authored as four independent loops rather than
        # freezing the general-purpose Sit clip.  Every clip begins in its
        # finished saddle pose, which prevents a standing-frame flash on mount,
        # and retains the same measured thigh abduction/calf drape at its loop
        # boundary.  Motion becomes progressively more energetic across the
        # gaits: quiet breathing, walk sway, posting trot, then a forward
        # two-point gallop with a clear gather/flight/landing cycle.
        ride_idle_a = dict(riding_seat)
        ride_idle_b = {
            **riding_seat,
            "spine_02": (0.075, 0.0, 0.0),
            "spine_03": (-0.018, 0.0, 0.012),
            "head": (0.010, 0.0, -0.008),
            "upperarm_l": (-0.50, 0.0, -0.39),
            "upperarm_r": (-0.50, 0.0, 0.39),
        }
        action("RideIdle", [
            (1, ride_idle_a, {"pelvis": (0.0, 0.0, -0.63)}),
            (31, ride_idle_b, {"pelvis": (0.004, 0.0, -0.617)}),
            (61, ride_idle_a, {"pelvis": (0.0, 0.0, -0.63)}),
        ], grip_strength=0.78)

        ride_walk_left = {
            **riding_seat,
            "thigh_l": (0.61, 0.77, -0.55),
            "thigh_r": (0.49, -0.82, 0.49),
            "calf_l": (-0.84, 0.0, 0.13),
            "calf_r": (-0.94, 0.0, -0.08),
            "spine_02": (0.085, 0.0, -0.035),
            "spine_03": (-0.025, 0.0, 0.030),
            "head": (0.018, 0.0, -0.018),
        }
        ride_walk_right = {
            **riding_seat,
            "thigh_l": (0.49, 0.82, -0.49),
            "thigh_r": (0.61, -0.77, 0.55),
            "calf_l": (-0.94, 0.0, 0.08),
            "calf_r": (-0.84, 0.0, -0.13),
            "spine_02": (0.085, 0.0, 0.035),
            "spine_03": (-0.025, 0.0, -0.030),
            "head": (0.018, 0.0, 0.018),
        }
        action("RideWalk", [
            (1, ride_walk_left, {"pelvis": (-0.012, 0.0, -0.625)}),
            (9, riding_seat, {"pelvis": (0.0, 0.0, -0.600)}),
            (17, ride_walk_right, {"pelvis": (0.012, 0.0, -0.625)}),
            (25, riding_seat, {"pelvis": (0.0, 0.0, -0.600)}),
            (33, ride_walk_left, {"pelvis": (-0.012, 0.0, -0.625)}),
        ], grip_strength=0.82)

        ride_trot_seat = {
            **riding_seat,
            "thigh_l": (0.63, 0.80, -0.53),
            "thigh_r": (0.63, -0.80, 0.53),
            "calf_l": (-0.96, 0.0, 0.10),
            "calf_r": (-0.96, 0.0, -0.10),
            "spine_02": (0.115, 0.0, 0.0),
            "spine_03": (-0.045, 0.0, 0.0),
        }
        ride_trot_post = {
            **riding_seat,
            "thigh_l": (0.42, 0.78, -0.48),
            "thigh_r": (0.42, -0.78, 0.48),
            "calf_l": (-0.78, 0.0, 0.08),
            "calf_r": (-0.78, 0.0, -0.08),
            "spine_02": (0.165, 0.0, 0.0),
            "spine_03": (-0.075, 0.0, 0.0),
            "head": (0.035, 0.0, 0.0),
            "lowerarm_l": (-0.62, 0.0, -0.27),
            "lowerarm_r": (-0.62, 0.0, 0.27),
        }
        action("RideTrot", [
            (1, ride_trot_seat, {"pelvis": (0.0, -0.008, -0.625)}),
            (6, ride_trot_post, {"pelvis": (0.0, 0.018, -0.525)}),
            (11, ride_trot_seat, {"pelvis": (0.0, -0.008, -0.625)}),
            (16, ride_trot_post, {"pelvis": (0.0, 0.018, -0.525)}),
            (21, ride_trot_seat, {"pelvis": (0.0, -0.008, -0.625)}),
        ], grip_strength=0.86)

        ride_gallop_gather = {
            **riding_seat,
            "thigh_l": (0.72, 0.79, -0.55),
            "thigh_r": (0.68, -0.79, 0.55),
            "calf_l": (-1.02, 0.0, 0.12),
            "calf_r": (-0.98, 0.0, -0.12),
            "spine_02": (0.20, 0.0, 0.0),
            "spine_03": (-0.10, 0.0, 0.0),
            "head": (0.055, 0.0, 0.0),
        }
        ride_gallop_flight = {
            **riding_seat,
            "thigh_l": (0.39, 0.76, -0.47),
            "thigh_r": (0.43, -0.76, 0.47),
            "calf_l": (-0.76, 0.0, 0.08),
            "calf_r": (-0.80, 0.0, -0.08),
            "spine_02": (0.285, 0.0, 0.0),
            "spine_03": (-0.16, 0.0, 0.0),
            "head": (0.08, 0.0, 0.0),
            "upperarm_l": (-0.58, 0.0, -0.36),
            "upperarm_r": (-0.58, 0.0, 0.36),
            "lowerarm_l": (-0.58, 0.0, -0.25),
            "lowerarm_r": (-0.58, 0.0, 0.25),
        }
        ride_gallop_land = {
            **ride_gallop_gather,
            "thigh_l": (0.60, 0.82, -0.51),
            "thigh_r": (0.76, -0.76, 0.58),
            "spine_02": (0.245, 0.0, -0.025),
            "spine_03": (-0.125, 0.0, 0.025),
        }
        action("RideGallop", [
            (1, ride_gallop_gather, {"pelvis": (0.0, -0.020, -0.610)}),
            (7, ride_gallop_flight, {"pelvis": (0.0, 0.035, -0.495)}),
            (13, riding_seat, {"pelvis": (0.0, 0.015, -0.555)}),
            (19, ride_gallop_land, {"pelvis": (-0.008, -0.035, -0.645)}),
            (25, ride_gallop_gather, {"pelvis": (0.0, -0.020, -0.610)}),
        ], grip_strength=0.90)
    else:
        action("Sit", [(1, {"upperarm_l": (0.04, 0.0, -0.48), "upperarm_r": (0.04, 0.0, 0.48)}, None),
                       (20, riding_seat, {"pelvis": (0.0, 0.0, -0.63)}),
                       (40, riding_seat, {"pelvis": (0.0, 0.0, -0.63)})],
               grip_strength=0.18 if variant.startswith("villager_") else 1.0)
    action("Sleep", [(1, {"Root": (1.54, 0.0, 0.0)}, {"pelvis": (0.0, 0.0, -0.72)}), (61, {"Root": (1.54, 0.0, 0.0), "spine_03": (0.018, 0.0, 0.0)}, {"pelvis": (0.0, 0.0, -0.72)})])
    action("Talk", [
        (1, {"upperarm_l": (0.10, 0.0, -0.42), "upperarm_r": (0.04, 0.0, 0.50),
             "lowerarm_l": (-0.25, 0.0, -0.08), "lowerarm_r": (0.12, 0.0, 0.02)}, None),
        (20, {"upperarm_l": (0.03, 0.0, -0.50), "upperarm_r": (0.14, 0.0, 0.40),
              "lowerarm_l": (0.10, 0.0, -0.02), "lowerarm_r": (-0.30, 0.0, 0.10),
              "head": (0.0, 0.0, 0.10)}, None),
        (40, {"upperarm_l": (0.10, 0.0, -0.42), "upperarm_r": (0.04, 0.0, 0.50),
              "lowerarm_l": (-0.25, 0.0, -0.08), "lowerarm_r": (0.12, 0.0, 0.02)}, None),
    ], grip_strength=0.18 if variant.startswith("villager_") else 1.0)
    if variant == "player" and tuple(created_actions) != PLAYER_ACTION_CONTRACT:
        raise RuntimeError(
            "Player animation contract changed: "
            f"expected {PLAYER_ACTION_CONTRACT}, generated {tuple(created_actions)}"
        )
    reset_pose()
    rig.animation_data.action = bpy.data.actions.get("Idle")


def apply_non_armature_modifiers(mesh: bpy.types.Object) -> None:
    bpy.ops.object.select_all(action="DESELECT")
    mesh.select_set(True)
    bpy.context.view_layer.objects.active = mesh
    # MPFB keeps modeling targets as shape keys. Character proportions have
    # already been baked into the current basis, so remove those keys before
    # applying masks and building reduced topology.
    if mesh.data.shape_keys:
        mesh.shape_key_clear()
    for modifier in list(mesh.modifiers):
        if modifier.type == "ARMATURE":
            continue
        try:
            bpy.ops.object.modifier_apply(modifier=modifier.name)
        except RuntimeError:
            mesh.modifiers.remove(modifier)


def limit_deform_weights_to_four(mesh: bpy.types.Object,
                                 rig: bpy.types.Object) -> int:
    """Normalize the strongest four bone weights for portable glTF skinning."""
    deform_groups = {
        group.index: group for group in mesh.vertex_groups
        if group.name in rig.data.bones
    }
    corrected = 0
    for vertex in mesh.data.vertices:
        assignments = sorted(
            ((assignment.group, assignment.weight) for assignment in vertex.groups
             if assignment.group in deform_groups and assignment.weight > 0.0001),
            key=lambda item: item[1], reverse=True,
        )
        if len(assignments) <= 4:
            continue
        corrected += 1
        kept = assignments[:4]
        total = sum(weight for _group_index, weight in kept)
        for group_index, _weight in assignments:
            deform_groups[group_index].remove([vertex.index])
        for group_index, weight in kept:
            deform_groups[group_index].add([vertex.index], weight / total, "REPLACE")
    return corrected


def validate_mesh_topology(mesh: bpy.types.Object) -> bool:
    """Repair Blender-safe custom data, then reject non-finite/zero-area mesh data."""
    before = (len(mesh.data.vertices), len(mesh.data.edges), len(mesh.data.polygons))
    for vertex in mesh.data.vertices:
        if not all(math.isfinite(value) for value in vertex.co):
            raise RuntimeError(f"Non-finite vertex in {mesh.name}: {vertex.index}")
    repaired = mesh.data.validate(verbose=False, clean_customdata=True)
    mesh.data.update(calc_edges=True)
    # validate() is also what Blender's glTF exporter calls. A second mutation
    # here means the mesh is unstable and must never reach that exporter.
    if mesh.data.validate(verbose=False, clean_customdata=True):
        raise RuntimeError(f"Mesh remains invalid after repair: {mesh.name}")
    mesh.data.update(calc_edges=True)
    zero_area = [polygon.index for polygon in mesh.data.polygons if polygon.area <= 1.0e-12]
    if zero_area:
        raise RuntimeError(
            f"Zero-area polygons remain in {mesh.name}: {zero_area[:12]}"
        )
    if repaired:
        after = (len(mesh.data.vertices), len(mesh.data.edges), len(mesh.data.polygons))
        print("MPFB_MESH_REPAIR", mesh.name, before, after)
    return repaired


def build_lods_preserving_bind(rig: bpy.types.Object, variant: str) -> list[bpy.types.Object]:
    """Keep MPFB LOD0 intact and derive reduced meshes without rebuilding skin.

    Applying MPFB's masks, clearing its shape keys, joining its independently
    bound clothing, or rebuilding an Armature modifier invalidates garment bind
    matrices. That produced the detached heads and floating clothes seen in the
    Godot capture. LOD0 is therefore the authoritative, untouched render mesh.

    The duplicate retains its original Armature modifier, vertex groups,
    parent inverse and bone parenting. Blender evaluates Decimate during glTF
    export, which preserves interpolated joint weights and avoids the detached
    garments caused by removing/recreating the Armature modifier.
    """
    rig.data.pose_position = "POSE"
    meshes = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
    result: list[bpy.types.Object] = []
    for part_index, lod0 in enumerate(meshes):
        if lod0.get("aldoria_provenance") == "original_generated_geometry":
            # Solidify/bevel can interpolate a fifth weight on new role-panel
            # vertices. Bake only those authored finish modifiers first, then
            # cap the resulting mesh before it becomes authoritative LOD0.
            apply_non_armature_modifiers(lod0)
        validate_mesh_topology(lod0)
        corrected_vertices = limit_deform_weights_to_four(lod0, rig)
        if corrected_vertices:
            print("MPFB_WEIGHT_LIMIT", variant, lod0.name, corrected_vertices)
        part_name = lod0.name.replace(".", "_")
        lod0.name = f"LOD0_{variant}_{part_index:02d}_{part_name}"
        lod0["lod_level"] = 0
        result.append(lod0)
        for level, ratio in enumerate(CHARACTER_LOD_RATIOS[1:], start=1):
            duplicate = lod0.copy()
            duplicate.data = lod0.data.copy()
            duplicate.name = f"LOD{level}_{variant}_{part_index:02d}_{part_name}"
            lod0.users_collection[0].objects.link(duplicate)
            duplicate["lod_level"] = level
            if len(duplicate.data.polygons) >= 120:
                decimate = duplicate.modifiers.new(name=f"LOD{level}_Topology_Reduction", type="DECIMATE")
                decimate.ratio = ratio
                decimate.use_collapse_triangulate = True
                # Evaluated decimation can interpolate a fifth bone weight even
                # when LOD0 was already capped. Apply only this reduction on the
                # duplicate, then enforce the four-weight contract again.
                if duplicate.data.shape_keys:
                    duplicate.shape_key_clear()
                bpy.ops.object.select_all(action="DESELECT")
                duplicate.select_set(True)
                bpy.context.view_layer.objects.active = duplicate
                bpy.ops.object.modifier_move_to_index(modifier=decimate.name, index=0)
                bpy.ops.object.modifier_apply(modifier=decimate.name)
                validate_mesh_topology(duplicate)
                lod_corrected = limit_deform_weights_to_four(duplicate, rig)
                if lod_corrected:
                    print("MPFB_WEIGHT_LIMIT", variant, duplicate.name, lod_corrected)
            result.append(duplicate)
    return result


def create_rider_anatomy_markers(rig: bpy.types.Object) -> list[bpy.types.Object]:
    """Create bone-bound Node3D-compatible empties at animated rider anatomy."""
    missing = [bone_name for bone_name in RIDER_ANATOMY_MARKER_BONES.values()
               if bone_name not in rig.data.bones]
    if missing:
        raise RuntimeError(f"Player rig is missing rider marker bones: {missing}")

    def world_bone_point(bone_name: str, blend: float) -> Vector:
        bone = rig.data.bones[bone_name]
        return rig.matrix_world @ bone.head_local.lerp(bone.tail_local, blend)

    positions = {
        "RiderGrip_L": world_bone_point("hand_l", 0.56),
        "RiderGrip_R": world_bone_point("hand_r", 0.56),
        "RiderSole_L": world_bone_point("foot_l", 0.58) + Vector((0.0, 0.0, -0.042)),
        "RiderSole_R": world_bone_point("foot_r", 0.58) + Vector((0.0, 0.0, -0.042)),
        "RiderPelvisSeat": world_bone_point("pelvis", 0.12) + Vector((0.0, 0.0, -0.052)),
        "RiderInnerThigh_L": world_bone_point("thigh_l", 0.22),
        "RiderInnerThigh_R": world_bone_point("thigh_r", 0.22),
    }
    # Move the upper-thigh contacts toward the body midline so they represent
    # the anatomical inner surface, not the femur centre or outer garment.
    positions["RiderInnerThigh_L"].x *= 0.70
    positions["RiderInnerThigh_R"].x *= 0.70

    markers: list[bpy.types.Object] = []
    for marker_name, bone_name in RIDER_ANATOMY_MARKER_BONES.items():
        marker = bpy.data.objects.new(marker_name, None)
        bpy.context.collection.objects.link(marker)
        marker.empty_display_type = "PLAIN_AXES"
        marker.empty_display_size = 0.035
        authored_world = Matrix.Translation(positions[marker_name])
        marker.matrix_world = authored_world
        marker.parent = rig
        marker.parent_type = "BONE"
        marker.parent_bone = bone_name
        marker.matrix_world = authored_world
        marker["aldoria_rider_anatomy_marker"] = True
        marker["aldoria_anatomy_bone"] = bone_name
        marker["aldoria_runtime_contract"] = "mounted_contact_v1"
        markers.append(marker)
    validate_rider_anatomy_markers(rig, markers)
    return markers


def validate_rider_anatomy_markers(rig: bpy.types.Object,
                                    markers: list[bpy.types.Object]) -> None:
    """Fail closed when a marker is detached, duplicated or not anatomical."""
    by_name = {marker.name: marker for marker in markers}
    if set(by_name) != set(RIDER_ANATOMY_MARKER_BONES) or len(by_name) != len(markers):
        raise RuntimeError(f"Rider anatomy marker set mismatch: {sorted(by_name)}")
    for marker_name, bone_name in RIDER_ANATOMY_MARKER_BONES.items():
        marker = by_name[marker_name]
        if marker.type != "EMPTY" or marker.parent != rig or marker.parent_type != "BONE":
            raise RuntimeError(f"Rider marker is not a bone-bound empty: {marker_name}")
        if marker.parent_bone != bone_name:
            raise RuntimeError(
                f"Rider marker {marker_name} binds {marker.parent_bone}, expected {bone_name}"
            )
        bone = rig.data.bones[bone_name]
        head = rig.matrix_world @ bone.head_local
        tail = rig.matrix_world @ bone.tail_local
        segment = tail - head
        projection = max(0.0, min(1.0, (marker.matrix_world.translation - head).dot(segment) /
                                  max(1.0e-9, segment.length_squared)))
        distance = (marker.matrix_world.translation - head.lerp(tail, projection)).length
        if distance > 0.085:
            raise RuntimeError(
                f"Rider marker is too far from animated anatomy: {marker_name} {distance:.4f}m"
            )
    left_thigh = by_name["RiderInnerThigh_L"].matrix_world.translation
    right_thigh = by_name["RiderInnerThigh_R"].matrix_world.translation
    if left_thigh.x * right_thigh.x >= 0.0:
        raise RuntimeError("Rider inner-thigh markers are not on opposite anatomy sides")
    print("MPFB_RIDER_MARKER_SOURCE_PASS", sorted(by_name))


def _read_glb_json(path: Path) -> dict:
    payload = path.read_bytes()
    if len(payload) < 20:
        raise RuntimeError(f"GLB is truncated: {path}")
    magic, version, declared_length = struct.unpack_from("<4sII", payload, 0)
    if magic != b"glTF" or version != 2 or declared_length != len(payload):
        raise RuntimeError(f"Invalid GLB header: {path}")
    offset = 12
    while offset + 8 <= len(payload):
        chunk_length, chunk_type = struct.unpack_from("<II", payload, offset)
        offset += 8
        chunk = payload[offset:offset + chunk_length]
        offset += chunk_length
        if chunk_type == 0x4E4F534A:
            return json.loads(chunk.decode("utf-8").rstrip("\x00 \t\r\n"))
    raise RuntimeError(f"GLB contains no JSON chunk: {path}")


def validate_exported_character_glb(path: Path, variant: str,
                                    rest_only: bool) -> None:
    """Verify skins, actions, exported PBR skin response and anatomy nodes."""
    document = _read_glb_json(path)
    nodes = document.get("nodes", [])
    skins = document.get("skins", [])
    materials = document.get("materials", [])
    animations = document.get("animations", [])
    if not skins or not nodes or not materials:
        raise RuntimeError(f"Character GLB lacks skin/node/material data: {variant}")
    if not rest_only and not animations:
        raise RuntimeError(f"Character GLB lacks animation actions: {variant}")
    # Blender's glTF exporter does not consistently copy custom properties from
    # generated skin materials into material extras. Validate the actual
    # runtime-facing PBR contract instead: photographed base colour, authored
    # micro-normal/roughness textures, non-metal skin and restrained specular.
    skin_materials = [
        material for material in materials
        if material.get("name") == f"{variant}_body.body"
    ]
    if len(skin_materials) != 1:
        raise RuntimeError(f"Character GLB skin material is missing or duplicated: {variant}")
    skin_material = skin_materials[0]
    skin_pbr = skin_material.get("pbrMetallicRoughness", {})
    skin_specular = skin_material.get("extensions", {}).get(
        "KHR_materials_specular", {}
    ).get("specularFactor", 1.0)
    normal_scale = skin_material.get("normalTexture", {}).get("scale", 1.0)
    if variant == "player":
        if ("baseColorTexture" not in skin_pbr or
                "metallicRoughnessTexture" in skin_pbr or
                "normalTexture" in skin_material or
                skin_pbr.get("metallicFactor", 1.0) > 0.05 or
                skin_specular > 0.20 or
                skin_pbr.get("roughnessFactor", 0.0) < 0.82):
            raise RuntimeError(
                "Player GLB retained corrupt auxiliary skin maps or waxy response"
            )
        exported_node_names = {node.get("name", "") for node in nodes}
        if not any(
            name.startswith("LOD0_player_") and
            "player_authored_hair_close_crop_surface" in name
            for name in exported_node_names
        ):
            raise RuntimeError("Player GLB lost continuous measured close-crop surface")
        if any(
            "player_authored_hair_shell" in name or
            "player_authored_hair_close_crop_clumps" in name
            for name in exported_node_names
        ):
            raise RuntimeError("Player GLB retained rejected dome or disconnected hair")
    elif ("baseColorTexture" not in skin_pbr or
          "metallicRoughnessTexture" not in skin_pbr or
          skin_pbr.get("metallicFactor", 1.0) > 0.05 or
          "normalTexture" not in skin_material or
          normal_scale > 0.30 or
          skin_specular > 0.28 or
          # glTF 2.0 defines an omitted roughnessFactor as 1.0. Blender
          # intentionally omits the scalar when a fully authored roughness
          # texture is connected, so use the specification default here.
          skin_pbr.get("roughnessFactor", 1.0) < 0.62):
        raise RuntimeError(f"Character GLB lost matte PBR skin response: {variant}")
    if variant in VILLAGER_VARIANTS:
        exported_node_names = {node.get("name", "") for node in nodes}
        role_layer = CHARACTER_SPECS[variant]["role_layer"]
        required_npc_meshes = [
            f"{variant}_visible_irises",
            f"{variant}_body_rehmanpolanski_viking_tunic",
            f"{variant}_authored_hair_shell_",
            f"{variant}_garment_identity_collar_1",
        ]
        head_profile = HEAD_FINISH_PROFILES[variant]
        if head_profile["beard_style"] != "none":
            required_npc_meshes.append(f"{variant}_authored_facial_hair_")
        if head_profile["headwear_style"] != "none":
            required_npc_meshes.append(f"{variant}_authored_headwear_")
        if role_layer == "stable_work_harness":
            required_npc_meshes.append(f"{variant}_{role_layer}")
        # Reject the exact generated role object, not words that legitimately
        # occur in fitted garment archetype names such as
        # ``short_surcoat_handsewn_hem`` or ``apron_layered_tunic``.
        rejected_role_stem = f"{variant}_{role_layer}".lower()
        if (role_layer != "stable_work_harness" and
                any(rejected_role_stem in name.lower()
                    for name in exported_node_names)):
            raise RuntimeError(f"{variant} GLB retained rejected rigid role plate")
        for authored_name in required_npc_meshes:
            if not any(name.startswith(f"LOD0_{variant}_") and authored_name in name
                       for name in exported_node_names):
                raise RuntimeError(
                    f"{variant} GLB lost authored NPC realism mesh: {authored_name}"
                )
        eye_materials = [material for material in materials
                         if material.get("name") == f"{variant}_Natural_Brown_Eyes"]
        if len(eye_materials) != 1:
            raise RuntimeError(f"{variant} natural non-emissive eye material is missing")
        eye_material = eye_materials[0]
        eye_pbr = eye_material.get("pbrMetallicRoughness", {})
        eye_extensions = eye_material.get("extensions", {})
        if ("baseColorTexture" not in eye_pbr or
                eye_pbr.get("roughnessFactor", 0.0) < 0.42 or
                eye_extensions.get("KHR_materials_specular", {}).get(
                    "specularFactor", 1.0) > 0.12 or
                "emissiveTexture" in eye_material or
                any(float(channel) > 0.001
                    for channel in eye_material.get("emissiveFactor", [0.0, 0.0, 0.0]))):
            raise RuntimeError(f"{variant} GLB lost natural non-emissive eye response")
        if variant in REPLACED_SOURCE_HAIR_VARIANTS:
            hair_stem = Path(HAIR_ASSETS[variant]).stem.lower()
            if any(hair_stem in name.lower() for name in exported_node_names):
                raise RuntimeError(f"{variant} GLB retained rejected source hair mesh")
    if variant == "player" and not rest_only and len(animations) != len(PLAYER_ACTION_CONTRACT):
        raise RuntimeError(
            f"Player GLB animation count changed: {len(animations)} != {len(PLAYER_ACTION_CONTRACT)}"
        )
    if variant == "player":
        exported_node_names = {node.get("name", "") for node in nodes}
        required_realism_meshes = (
            "player_visible_irises",
            "player_body_rehmanpolanski_viking_tunic",
            "player_body_rehmanpolanski_viking_pants",
            "player_authored_hair_close_crop_surface",
            "player_garment_identity_collar_1",
            "player_foot_l_rolled_ankle_binding",
            "player_foot_r_rolled_ankle_binding",
            "player_foot_l_handsewn_vamp_toe_cap",
            "player_foot_r_handsewn_vamp_toe_cap",
            "player_polyhaven_kite_shield_",
            "player_kite_shield_forearm_retention_strap_1",
            "player_kite_shield_forearm_retention_strap_2",
        )
        for authored_name in required_realism_meshes:
            if not any(name.startswith("LOD0_player_") and authored_name in name
                       for name in exported_node_names):
                raise RuntimeError(
                    f"Player GLB lost authored realism mesh: {authored_name}"
                )
        forbidden_headgear = ("braid01", "helmet", "nasal", "hood")
        if any(any(token in name.lower() for token in forbidden_headgear)
               for name in exported_node_names):
            raise RuntimeError("Player GLB retained rejected source hair or metal headgear")

        eye_materials = [material for material in materials
                         if material.get("name") == "player_Natural_Brown_Eyes"]
        if len(eye_materials) != 1:
            raise RuntimeError("Player GLB natural textured eye material is missing or duplicated")
        eye_material = eye_materials[0]
        eye_pbr = eye_material.get("pbrMetallicRoughness", {})
        eye_extensions = eye_material.get("extensions", {})
        eye_specular = eye_extensions.get("KHR_materials_specular", {}).get(
            "specularFactor", 1.0)
        eye_clearcoat = eye_extensions.get("KHR_materials_clearcoat", {}).get(
            "clearcoatFactor", 0.0)
        eye_emission = eye_material.get("emissiveFactor", [0.0, 0.0, 0.0])
        eye_roughness = eye_pbr.get("roughnessFactor", 0.0)
        if ("baseColorTexture" not in eye_pbr or
                eye_roughness < 0.42 or eye_roughness > 0.62 or
                eye_pbr.get("metallicFactor", 1.0) > 0.02 or
                eye_specular > 0.12 or eye_clearcoat > 0.001 or
                "emissiveTexture" in eye_material or
                any(float(channel) > 0.001 for channel in eye_emission)):
            raise RuntimeError("Player GLB lost natural non-emissive iris response")

        materials_by_name = {material.get("name", ""): material for material in materials}
        iris_material = materials_by_name.get("player_Dark_Brown_Iris")
        pupil_material = materials_by_name.get("player_Black_Pupil")
        tunic_material = materials_by_name.get("player_body.rehmanpolanski_viking_tunic")
        if not iris_material or not pupil_material or not tunic_material:
            raise RuntimeError(
                "Player GLB lost fitted tunic/eye materials")
        if any(any(token in material.get("name", "").lower()
                   for token in forbidden_headgear) for material in materials):
            raise RuntimeError("Player GLB retained rejected hair or headwear material")
        iris_pbr = iris_material.get("pbrMetallicRoughness", {})
        pupil_pbr = pupil_material.get("pbrMetallicRoughness", {})
        tunic_pbr = tunic_material.get("pbrMetallicRoughness", {})
        iris_color = iris_pbr.get("baseColorFactor", [1.0, 1.0, 1.0, 1.0])
        pupil_color = pupil_pbr.get("baseColorFactor", [1.0, 1.0, 1.0, 1.0])
        if ("baseColorTexture" not in tunic_pbr or
                "normalTexture" not in tunic_material or
                tunic_pbr.get("metallicFactor", 1.0) > 0.05 or
                tunic_pbr.get("roughnessFactor", 0.0) < 0.65):
            raise RuntimeError("Player GLB fitted source tunic lost its textured cloth response")
        if (max(iris_color[:3]) > 0.05 or max(pupil_color[:3]) > 0.005 or
                iris_pbr.get("roughnessFactor", 0.0) < 0.55 or
                pupil_pbr.get("roughnessFactor", 0.0) < 0.65):
            raise RuntimeError("Player GLB geometric iris/pupil contrast is not readable")

        indices_by_name: dict[str, list[int]] = {}
        parents: dict[int, int] = {}
        for index, node in enumerate(nodes):
            indices_by_name.setdefault(node.get("name", ""), []).append(index)
            for child in node.get("children", []):
                parents[child] = index
        joint_indices = {joint for skin in skins for joint in skin.get("joints", [])}
        for marker_name, bone_name in RIDER_ANATOMY_MARKER_BONES.items():
            marker_indices = indices_by_name.get(marker_name, [])
            bone_indices = indices_by_name.get(bone_name, [])
            if len(marker_indices) != 1 or len(bone_indices) != 1:
                raise RuntimeError(
                    f"Exported rider marker/bone is missing or duplicated: {marker_name}/{bone_name}"
                )
            marker_index, bone_index = marker_indices[0], bone_indices[0]
            if parents.get(marker_index) != bone_index or bone_index not in joint_indices:
                raise RuntimeError(
                    f"Exported rider marker is not under its skinned bone: {marker_name}/{bone_name}"
                )
            extras = nodes[marker_index].get("extras", {})
            if (extras.get("aldoria_rider_anatomy_marker") is not True or
                    extras.get("aldoria_anatomy_bone") != bone_name):
                raise RuntimeError(f"Exported rider marker metadata is missing: {marker_name}")
    print("MPFB_GLB_CONTRACT_PASS", variant, len(nodes), len(skins),
          len(animations), len(materials), path)


def export_variant(variant: str) -> None:
    reset_scene()
    _basemesh, rig = build_character(variant)
    if "head-landmark-probe-only" in sys.argv:
        print("MPFB_HEAD_LANDMARK_PROBE_PASS", variant)
        return
    anatomy_markers = create_rider_anatomy_markers(rig) if variant == "player" else []
    lods = build_lods_preserving_bind(rig, variant)
    rest_only = "rest-only" in sys.argv
    if not rest_only:
        create_actions(rig, variant)
    _validate_material_sampler_contract()
    bpy.ops.object.select_all(action="DESELECT")
    rig.select_set(True)
    for marker in anatomy_markers:
        marker.select_set(True)
    for lod in lods:
        lod.select_set(True)
    bpy.context.view_layer.objects.active = rig
    destination = Path("/tmp/player_rest.glb") if rest_only else ROOT / "assets/characters" / f"{variant}.glb"
    bpy.ops.export_scene.gltf(
        filepath=str(destination),
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_materials="EXPORT",
        export_image_format="AUTO",
        export_texcoords=True,
        export_normals=True,
        export_tangents=True,
        export_animations=not rest_only,
        export_animation_mode="ACTIONS",
        export_skins=True,
        export_all_influences=False,
        export_extras=True,
    )
    validate_exported_character_glb(destination, variant, rest_only)
    print("MPFB_EXPORT", variant, [(lod.name, len(lod.data.polygons)) for lod in lods], destination)


def export_all_characters() -> None:
    validate_identity_profiles()
    _EXPORTED_IDENTITY_DIMENSIONS.clear()
    _EXPORTED_IDENTITY_GEOMETRY.clear()
    variants = ("player", *VILLAGER_VARIANTS, "bandit")
    if "--" in sys.argv:
        requested = tuple(value for value in sys.argv[sys.argv.index("--") + 1:] if value in variants)
        if requested:
            variants = requested
    for variant in variants:
        export_variant(variant)
    print("MPFB_BATCH_COMPLETE", len(variants), " ".join(variants))


if __name__ == "__main__":
    export_all_characters()
