#!/usr/bin/env python3
"""Non-rendering regression contract for the authored player Block action."""

from __future__ import annotations

import ast
import math
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
EXPORTER = ROOT / "tools/export_mpfb_characters.py"


def assignment(module: ast.AST, name: str) -> ast.AST:
    for node in ast.walk(module):
        if isinstance(node, (ast.Assign, ast.AnnAssign)):
            targets = node.targets if isinstance(node, ast.Assign) else [node.target]
            if any(isinstance(target, ast.Name) and target.id == name for target in targets):
                return node.value
    raise AssertionError(f"missing assignment {name}")


def explicit_pose(module: ast.AST, name: str) -> dict[str, tuple[float, float, float]]:
    node = assignment(module, name)
    if not isinstance(node, ast.Dict):
        raise AssertionError(f"{name} is not a pose dictionary")
    result: dict[str, tuple[float, float, float]] = {}
    for key, value in zip(node.keys, node.values):
        if key is None:
            continue
        result[str(ast.literal_eval(key))] = tuple(ast.literal_eval(value))
    return result


class PlayerBlockAnimationSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.source = EXPORTER.read_text(encoding="utf-8")
        cls.module = ast.parse(cls.source, filename=str(EXPORTER))

    def test_player_action_contract_remains_exactly_23_clips(self) -> None:
        contract = tuple(ast.literal_eval(assignment(self.module, "PLAYER_ACTION_CONTRACT")))
        self.assertEqual(len(contract), 23)
        self.assertEqual(len(set(contract)), 23)
        self.assertIn("Block", contract)
        self.assertIn('tuple(created_actions) != PLAYER_ACTION_CONTRACT', self.source)
        action_names = [
            ast.literal_eval(call.args[0])
            for call in ast.walk(self.module)
            if isinstance(call, ast.Call)
            and isinstance(call.func, ast.Name)
            and call.func.id == "action"
            and call.args
            and isinstance(call.args[0], ast.Constant)
        ]
        self.assertEqual(set(action_names), set(contract) | {"Sit"})
        self.assertEqual(len(action_names), 24)

    def test_block_has_material_shield_and_upper_body_motion(self) -> None:
        ready = explicit_pose(self.module, "block_ready")
        impact = explicit_pose(self.module, "block_impact")
        shield_bones = ("upperarm_l", "lowerarm_l", "hand_l")
        upper_body = ("spine_02", "spine_03", "head")
        shield_delta = max(
            abs(impact[bone][axis] - ready[bone][axis])
            for bone in shield_bones for axis in range(3)
        )
        torso_delta = max(
            abs(impact[bone][axis] - ready[bone][axis])
            for bone in upper_body for axis in range(3)
        )
        self.assertGreaterEqual(math.degrees(shield_delta), 20.0)
        self.assertGreaterEqual(math.degrees(torso_delta), 5.0)
        self.assertIn("block_impact_location", self.source)

    def test_block_uses_four_authored_frames_and_loop_safe_endpoints(self) -> None:
        expected = (
            '(1, block_ready, block_ready_location)',
            '(7, block_impact, block_impact_location)',
            '(15, block_settle, block_settle_location)',
            '(24, block_ready, block_ready_location)',
        )
        for token in expected:
            self.assertIn(token, self.source)


if __name__ == "__main__":
    unittest.main()
