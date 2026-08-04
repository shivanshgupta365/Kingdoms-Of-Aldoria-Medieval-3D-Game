#!/usr/bin/env python3
"""Source contract for readable, collision-valid coordinated bandit combat."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
BANDIT = ROOT / "scripts/actors/bandit_controller.gd"


class BanditCombatSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source = BANDIT.read_text(encoding="utf-8")

    def test_attack_uses_telegraphed_contact_not_instant_damage(self) -> None:
        begin = re.search(
            r"func _begin_queued_attack\(.*?(?=\nfunc )", self.source, re.DOTALL
        )
        resolve = re.search(
            r"func _resolve_queued_attack\(.*?(?=\nfunc )", self.source, re.DOTALL
        )
        self.assertIsNotNone(begin)
        self.assertIsNotNone(resolve)
        self.assertIn("ATTACK_WINDUP_SECONDS", begin.group(0))
        self.assertNotIn("receive_hit", begin.group(0))
        self.assertIn("target.receive_hit", resolve.group(0))
        self.assertIn("_has_melee_line_of_sight(target)", resolve.group(0))
        self.assertIn("offset.length() >= MELEE_RANGE", resolve.group(0))

    def test_group_reservation_prevents_overlapping_attackers(self) -> None:
        for token in (
            'add_to_group("hostile_attackers")',
            "GROUP_ATTACK_RESERVATION_SECONDS",
            "other._attack_reservation > 0.0",
            "_preferred_close_attacker(target) == self",
            "state = State.CHASE",
            "state == State.CHASE and not melee_clear",
        ):
            self.assertIn(token, self.source)

    def test_player_facing_selects_the_readable_commitment(self) -> None:
        selector = re.search(
            r"func _preferred_close_attacker\(.*?(?=\nfunc )",
            self.source,
            re.DOTALL,
        )
        self.assertIsNotNone(selector)
        for token in ("target_forward", "facing_dot", "bandit.bandit_id"):
            self.assertIn(token, selector.group(0))

    def test_stagger_cancels_a_queued_attack(self) -> None:
        receive = re.search(
            r"func receive_hit\(.*?(?=\nfunc )", self.source, re.DOTALL
        )
        self.assertIsNotNone(receive)
        self.assertIn("_cancel_queued_attack()", receive.group(0))

    def test_full_inventory_cannot_consume_corpse_loot(self) -> None:
        interact = re.search(
            r"func interact\(.*?(?=\nfunc )", self.source, re.DOTALL
        )
        self.assertIsNotNone(interact)
        body = interact.group(0)
        self.assertIn('if actor.add_item("bandit_token", 1) != 1:', body)
        self.assertLess(body.index('actor.add_item("bandit_token"'), body.index("_looted = true"))


if __name__ == "__main__":
    unittest.main()
