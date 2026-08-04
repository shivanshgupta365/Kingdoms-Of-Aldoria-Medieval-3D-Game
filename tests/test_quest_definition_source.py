#!/usr/bin/env python3
"""Static contract tests for Aldoria's authored quest progression resources."""

from __future__ import annotations

import ast
import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
DATA_PATH = ROOT / "data/quests/bell_at_dawn.tres"
DEFINITION_PATH = ROOT / "scripts/core/quest_definition.gd"
STAGE_PATH = ROOT / "scripts/core/quest_stage_definition.gd"
SERVICE_PATH = ROOT / "scripts/autoload/quest_service.gd"


def subresource_blocks(source: str) -> list[str]:
    return re.findall(
        r'(?ms)^\[sub_resource type="Resource" id="QuestStageDefinition_\d+"\]\n(.*?)(?=^\[sub_resource|^\[resource\])',
        source,
    )


def quoted_values(line: str) -> list[str]:
    return re.findall(r'"([^"]+)"', line)


class QuestDefinitionSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.data = DATA_PATH.read_text(encoding="utf-8")
        cls.definition = DEFINITION_PATH.read_text(encoding="utf-8")
        cls.stage = STAGE_PATH.read_text(encoding="utf-8")
        cls.service = SERVICE_PATH.read_text(encoding="utf-8")
        cls.blocks = subresource_blocks(cls.data)

    def test_all_thirteen_stages_are_authored_resources(self) -> None:
        self.assertEqual(len(self.blocks), 13)
        self.assertIn("stage_definitions: Array[Resource]", self.definition)
        self.assertEqual(
            self.data.count('SubResource("QuestStageDefinition_'),
            13,
        )
        objectives = [
            re.search(r'^objective = "(.*)"$', block, re.MULTILINE).group(1)
            for block in self.blocks
        ]
        stages_match = re.search(
            r'^stages = Array\[String\]\((\[.*\])\)$', self.data, re.MULTILINE
        )
        self.assertIsNotNone(stages_match)
        self.assertEqual(objectives, ast.literal_eval(stages_match.group(1)))

    def test_requirements_and_npc_transitions_live_in_stage_data(self) -> None:
        all_requirements: list[str] = []
        npc_transition_flags: list[str] = []
        for block in self.blocks:
            requirements_line = re.search(
                r'^required_flags = Array\[String\]\(\[(.*)\]\)$', block, re.MULTILINE
            )
            self.assertIsNotNone(requirements_line)
            requirements = quoted_values(requirements_line.group(1))
            all_requirements.extend(requirements)
            npc_line = re.search(r'^npc_flags = \{(.*)\}$', block, re.MULTILINE)
            if npc_line is None:
                continue
            npc_flags = quoted_values(npc_line.group(1))[1::2]
            npc_transition_flags.extend(npc_flags)
            self.assertTrue(set(npc_flags).issubset(requirements))
            prompts = re.search(r'^prompt_templates = \{(.*)\}$', block, re.MULTILINE)
            dialogue = re.search(r'^dialogue_by_flag = \{(.*)\}$', block, re.MULTILINE)
            self.assertIsNotNone(prompts)
            self.assertIsNotNone(dialogue)
            self.assertEqual(set(quoted_values(prompts.group(1))[0::2]), set(npc_flags))
            self.assertEqual(set(quoted_values(dialogue.group(1))[0::2]), set(npc_flags))
        self.assertEqual(len(all_requirements), 33)
        self.assertEqual(len(set(all_requirements)), 33)
        self.assertEqual(len(npc_transition_flags), 17)
        self.assertEqual(len(set(npc_transition_flags)), 17)

    def test_transition_metadata_and_outcomes_are_authored(self) -> None:
        self.assertIsNotNone(re.search(r'^recovery_stage = 10$', self.data, re.MULTILINE))
        self.assertIsNotNone(re.search(r'^outcome_stage = 12$', self.data, re.MULTILINE))
        self.assertIsNotNone(
            re.search(
                r'^allowed_outcomes = Array\[String\]\(\["Mercy", "Justice"\]\)$',
                self.data,
                re.MULTILINE,
            )
        )
        for field in (
            "recovery_stage",
            "outcome_stage",
            "allowed_outcomes",
            "outcome_npc_id",
            "outcome_prompt",
        ):
            self.assertIn(f"@export var {field}", self.definition)

    def test_live_service_delegates_instead_of_redeclaring_progression(self) -> None:
        self.assertNotIn("const RECOVERY_STAGE :=", self.service)
        self.assertNotIn("const OUTCOME_STAGE :=", self.service)
        self.assertNotIn("const STAGE_REQUIRED_FLAGS :=", self.service)
        self.assertNotIn("match stage:", self.service)
        self.assertIn("return definition.required_flags_for_stage(stage_index)", self.service)
        self.assertIn("definition.npc_flag_for_stage(authored_stage, npc_id)", self.service)
        self.assertIn("definition.npc_prompt_for_stage(authored_stage, flag, display_name)", self.service)
        self.assertIn("return definition.dialogue_for_flag(flag)", self.service)
        self.assertIn("definition.is_allowed_outcome(value)", self.service)
        self.assertIn("state.restore(migrated, definition.maximum_stage_index())", self.service)

    def test_legacy_migration_table_is_explicitly_isolated(self) -> None:
        self.assertEqual(self.service.count("SCHEMA_TWO_REQUIRED_FLAGS"), 3)
        self.assertIn("schema-two saves only", self.service)
        self.assertIn("func _legacy_schema_two_requirements_met", self.service)


if __name__ == "__main__":
    unittest.main()
