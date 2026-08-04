#!/usr/bin/env python3
"""Focused source checks for strict save acceptance at the gameplay boundary."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def gd_function(source: str, name: str) -> str:
    match = re.search(
        rf"^(?:static )?func {re.escape(name)}\(.*?(?=^(?:static )?func |\Z)",
        source,
        re.MULTILINE | re.DOTALL,
    )
    if match is None:
        raise AssertionError(f"missing GDScript function {name}")
    return match.group(0)


class GameplayAcceptanceGapSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.save = (ROOT / "scripts/autoload/save_service.gd").read_text(encoding="utf-8")

    def test_player_save_rejects_negative_vitals_and_invalid_gold(self) -> None:
        validate = gd_function(self.save, "_validate_player_payload")
        self.assertIn("float(player[key]) < 0.0", validate)
        self.assertIn('not _is_whole_number(player["gold"])', validate)
        self.assertIn('int(player["gold"]) < 0', validate)

    def test_player_save_rejects_unknown_fractional_or_overstacked_inventory(self) -> None:
        validate = gd_function(self.save, "_validate_player_payload")
        for token in (
            "GameFlow.item_definition(str(raw_item_id))",
            "definition == null",
            "not _is_whole_number(amount)",
            "quantity <= 0",
            "quantity > definition.stack_limit()",
        ):
            self.assertIn(token, validate)


if __name__ == "__main__":
    unittest.main()
