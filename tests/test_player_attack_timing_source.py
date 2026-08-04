#!/usr/bin/env python3
"""Static contract tests for animation-timed player melee contacts."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PLAYER_PATH = ROOT / "scripts/actors/player_controller.gd"


def function_source(source: str, name: str) -> str:
    match = re.search(
        rf"^(?:static )?func {re.escape(name)}\(.*?(?=^(?:static )?func |\Z)",
        source,
        re.MULTILINE | re.DOTALL,
    )
    if match is None:
        raise AssertionError(f"missing GDScript function {name}")
    return match.group(0)


class PlayerAttackTimingSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source = PLAYER_PATH.read_text(encoding="utf-8")

    def test_contact_times_match_authored_light_and_heavy_keyframes(self) -> None:
        self.assertIn("const LIGHT_ATTACK_CONTACT_SECONDS := 8.0 / 30.0", self.source)
        self.assertIn("const HEAVY_ATTACK_CONTACT_SECONDS := 14.0 / 30.0", self.source)
        attack = function_source(self.source, "_attack")
        self.assertIn("HEAVY_ATTACK_CONTACT_SECONDS if heavy else LIGHT_ATTACK_CONTACT_SECONDS", attack)

    def test_button_frame_only_queues_the_strike(self) -> None:
        attack = function_source(self.source, "_attack")
        self.assertNotIn("get_nodes_in_group", attack)
        self.assertNotIn("target.receive_hit", attack)
        self.assertIn("_pending_strike_active = true", attack)
        self.assertLess(attack.index("stamina -= cost"), attack.index("_pending_strike_active = true"))
        self.assertLess(attack.index("attack_cooldown ="), attack.index("_pending_strike_active = true"))

    def test_physics_clock_resolves_only_when_contact_time_elapses(self) -> None:
        physics = function_source(self.source, "_physics_process")
        self.assertIn("_tick_pending_strike(delta)", physics)
        tick = function_source(self.source, "_tick_pending_strike")
        self.assertIn("_pending_strike_time_remaining - maxf(0.0, delta)", tick)
        self.assertIn("if _pending_strike_time_remaining <= 0.0:", tick)
        self.assertIn("_resolve_pending_strike_contact()", tick)

    def test_contact_revalidates_mode_equipment_range_facing_and_los(self) -> None:
        resolve = function_source(self.source, "_resolve_pending_strike_contact")
        for required in (
            "GameFlow.rules.combat_enabled",
            "mounted_horse != null",
            "weapon_drawn",
            "has_equipped_weapon()",
            'get_nodes_in_group("damageable")',
            "offset.length() > maximum_range",
            "facing.dot(hit_direction) <= 0.15",
            "_has_melee_line_of_sight(target)",
        ):
            self.assertIn(required, resolve)
        self.assertLess(resolve.index("_pending_strike_active = false"), resolve.index("target.receive_hit"))

    def test_one_swing_cannot_hit_one_target_twice(self) -> None:
        resolve = function_source(self.source, "_resolve_pending_strike_contact")
        self.assertIn("target.get_instance_id()", resolve)
        self.assertIn("_pending_strike_hit_ids.has(instance_id)", resolve)
        self.assertLess(
            resolve.index("_pending_strike_hit_ids[instance_id] = true"),
            resolve.index("target.receive_hit"),
        )
        attack = function_source(self.source, "_attack")
        self.assertIn("_pending_strike_hit_ids.clear()", attack)

    def test_interrupting_state_changes_cancel_pending_contact(self) -> None:
        required_cancellations = {
            "_request_weapon_state": "if not drawn:",
            "mount": "_cancel_pending_strike()",
            "receive_hit": "_cancel_pending_strike()",
            "restore": "_cancel_pending_strike()",
            "_cancel_weapon_state": "_cancel_pending_strike()",
        }
        for function_name, marker in required_cancellations.items():
            body = function_source(self.source, function_name)
            self.assertIn(marker, body, function_name)
            self.assertIn("_cancel_pending_strike()", body, function_name)
        movement = function_source(self.source, "_apply_movement")
        dodge = movement.index('Input.is_action_just_pressed("dodge")')
        self.assertGreater(movement.index("_cancel_pending_strike()", dodge), dodge)


if __name__ == "__main__":
    unittest.main()
