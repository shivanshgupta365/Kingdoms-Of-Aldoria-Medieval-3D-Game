#!/usr/bin/env python3
"""Static regression coverage for the player combat-locomotion source contract."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
CONTROLLER_PATH = ROOT / "scripts/actors/player_controller.gd"
EXPORTER_PATH = ROOT / "tools/export_mpfb_characters.py"


def function_source(source: str, name: str) -> str:
    match = re.search(
        rf"^func {re.escape(name)}\(.*?(?=^func |^static func |\Z)",
        source,
        re.MULTILINE | re.DOTALL,
    )
    if match is None:
        raise AssertionError(f"missing GDScript function {name}")
    return match.group(0)


class PlayerCombatLocomotionSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.controller = CONTROLLER_PATH.read_text(encoding="utf-8")
        cls.exporter = EXPORTER_PATH.read_text(encoding="utf-8")

    def test_combat_locomotion_clips_are_runtime_loops(self) -> None:
        declaration = re.search(
            r"const LOOPING_PLAYER_ANIMATIONS: Array\[StringName\] = \[(.*?)\n\]",
            self.controller,
            re.DOTALL,
        )
        self.assertIsNotNone(declaration)
        looping_names = set(re.findall(r'&"([A-Za-z]+)"', declaration.group(1)))
        self.assertEqual(
            looping_names,
            {
                "Idle", "Walk", "Run", "Crouch", "CombatIdle", "CombatWalk",
                "RideIdle", "RideWalk", "RideTrot", "RideGallop",
            },
        )
        load_visual = function_source(self.controller, "_load_visual")
        self.assertIn("for animation_name in LOOPING_PLAYER_ANIMATIONS:", load_visual)
        self.assertIn("loop_mode = Animation.LOOP_LINEAR", load_visual)

    def test_drawn_weapon_selects_guarded_idle_and_walk(self) -> None:
        update = function_source(self.controller, "_update_visual_animation")
        self.assertIn("if _action_animation_time > 0.0:\n\t\treturn", update)
        self.assertRegex(
            update,
            r'elif weapon_drawn:\s*#.*?\n(?:\s*#.*?\n)*\s*target = '
            r'&"CombatWalk" if horizontal_speed > 0\.2 else &"CombatIdle"',
        )
        self.assertLess(update.index('target = &"Block"'), update.index("elif weapon_drawn:"))
        self.assertLess(update.index('target = &"Crouch"'), update.index("elif weapon_drawn:"))
        self.assertIn('[&"Walk", &"Run", &"Crouch", &"CombatWalk"]', update)

    def test_exported_combat_loops_have_matching_seam_poses(self) -> None:
        self.assertRegex(
            self.exporter,
            r'action\("CombatIdle", \[\(1, guard, guard_location\),.*?'
            r'\(43, guard, guard_location\)\]',
        )
        self.assertRegex(
            self.exporter,
            r'action\("CombatWalk", \[\(1, combat_step_a, guard_location\),.*?'
            r'\(45, combat_step_a, guard_location\)\]',
        )


if __name__ == "__main__":
    unittest.main()
