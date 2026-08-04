#!/usr/bin/env python3
"""Static contract for Aldoria's focused navigation/restore acceptance lane."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
WORLD_SMOKE = ROOT / "tests/world_smoke.gd"
WORLD = ROOT / "scripts/world/world_builder.gd"
MAIN = ROOT / "scripts/main.gd"
QUEST_OBJECT = ROOT / "scripts/world/quest_interactable.gd"


def gd_function(source: str, name: str) -> str:
    match = re.search(rf"func {re.escape(name)}\(.*?(?=\nfunc |\Z)", source, re.DOTALL)
    if match is None:
        raise AssertionError(f"missing GDScript function {name}")
    return match.group(0)


class SystemsAcceptanceSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.smoke = WORLD_SMOKE.read_text(encoding="utf-8")
        cls.world = WORLD.read_text(encoding="utf-8")
        cls.main = MAIN.read_text(encoding="utf-8")
        cls.quest_object = QUEST_OBJECT.read_text(encoding="utf-8")

    def test_focused_scope_runs_only_owned_system_gates(self) -> None:
        mode = gd_function(self.smoke, "_audit_mode")
        scope = re.search(
            r'if OS\.get_cmdline_args\(\)\.has\("--test-scope=systems"\):(.*?)(?=\n\t_expect\()',
            mode,
            re.DOTALL,
        )
        self.assertIsNotNone(scope)
        body = scope.group(1)
        ordered = (
            "_audit_navigation_coverage",
            "_audit_building_footprint_navigation",
            "_audit_physical_interior_traversal",
            "_audit_indoor_sleep_arrival",
            "_audit_bridge_corridor_traversal",
            "_audit_quest_object_reconciliation",
        )
        for token in ordered:
            self.assertIn(token, body)
        self.assertEqual(sorted(body.index(token) for token in ordered), [body.index(token) for token in ordered])
        for unrelated in ("_audit_combat_defeat_and_loot", "_audit_both_horses", "_audit_runtime_materials"):
            self.assertNotIn(unrelated, body)
        self.assertIn("ALDORIA_SYSTEMS_SCOPE_PASS", self.smoke)

    def test_all_twelve_building_footprints_use_planner_and_real_player_input(self) -> None:
        body = gd_function(self.smoke, "_audit_building_footprint_navigation")
        for token in (
            "for house_name in WorldBuilder.STRUCTURE_ASSETS:",
            "world.plan_actor_route(start,destination,0.48)",
            "_route_polyline_avoids_oriented_rect",
            "half+Vector2.ONE*0.48",
            "await _drive_player_to(player,route[route_index],600,true)",
            "completed == WorldBuilder.STRUCTURE_ASSETS.size()",
            "player.global_transform = original_transform",
        ):
            self.assertIn(token, body)
        self.assertNotIn("player.global_position = destination", body)

    def test_all_five_interiors_open_with_production_input_and_walk_both_ways(self) -> None:
        body = gd_function(self.smoke, "_audit_physical_interior_traversal")
        for house in (
            "The Crown & Hearth Inn",
            "Elian's Forge",
            "West Farmhouse",
            "Kingsmead Stable",
            "Maud's Cottage",
        ):
            self.assertIn(f'"{house}"', body)
        for token in (
            "use_production_door_input := false",
            "_aim_production_interaction_target(player,door)",
            'await _tap_action(&"interact")',
            "await _wait_for_door_transition(door)",
            "closed %s door did not physically block PlayerController",
            "controller could not walk outside→door→inside",
            "controller could not walk inside→door→outside",
        ):
            self.assertIn(token, body)

    def test_five_indoor_residents_physically_reach_authored_beds(self) -> None:
        body = gd_function(self.smoke, "_audit_indoor_sleep_arrival")
        for npc_id in ("agnes", "elian", "aelis", "osric", "maud"):
            self.assertIn(f'"{npc_id}"', body)
        for token in (
            'npc.call("_apply_schedule_target", 22.0, true)',
            "for _frame in range(1200):",
            "failed to physically navigate through its door to the indoor bed anchor",
            'str(npc.get("_active_animation")) == "Sleep"',
            "sleep_animation_count == assignments.size()",
        ):
            self.assertIn(token, body)

    def test_focused_bridge_gate_proves_corridor_and_bidirectional_player_crossing(self) -> None:
        body = gd_function(self.smoke, "_audit_bridge_corridor_traversal")
        for token in (
            "include_recalled_horse := true",
            "North Bridge constrained navigation link",
            "Seam-free bridge deck collision",
            "outside_vertices == 0",
            "await _drive_player_across_bridge(player,east,900)",
            "await _drive_player_across_bridge(player,west,900)",
            "if not include_recalled_horse:",
        ):
            self.assertIn(token, body)

    def test_restore_reconciles_every_world_clue_from_quest_authority(self) -> None:
        body = gd_function(self.smoke, "_audit_quest_object_reconciliation")
        for token in (
            "for index in QUEST_OBJECT_SPECS.size():",
            "inverse_world_objects",
            'quest.restore({"schema_version":3',
            'world.restore({"quest_objects":inverse_world_objects})',
            "consumed_count == 8 and required_count == 8",
            'world.restore({"quest_objects":original_world_objects})',
        ):
            self.assertIn(token, body)
        restore_mode = gd_function(self.main, "_restore_mode")
        self.assertLess(restore_mode.index("QuestService.restore"), restore_mode.index("_world.restore"))
        self.assertLess(restore_mode.index("_world.restore"), restore_mode.index("reconcile_quest_objects"))
        self.assertIn("_authored_prompt = interaction_prompt", self.quest_object)
        self.assertIn("interaction_prompt = _authored_prompt if should_enable", self.quest_object)


if __name__ == "__main__":
    unittest.main()
