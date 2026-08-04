#!/usr/bin/env python3
"""Source-only acceptance map for the non-visual implementation-plan systems."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8")


def gd_function(source: str, name: str) -> str:
    match = re.search(
        rf"^(?:static )?func {re.escape(name)}\(.*?(?=^(?:static )?func |\Z)",
        source,
        re.MULTILINE | re.DOTALL,
    )
    if match is None:
        raise AssertionError(f"missing GDScript function {name}")
    return match.group(0)


class PlanSystemsContractSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.game_flow = read("scripts/autoload/game_flow.gd")
        cls.save = read("scripts/autoload/save_service.gd")
        cls.clock = read("scripts/autoload/world_clock.gd")
        cls.quest = read("scripts/autoload/quest_service.gd")
        cls.quest_data = read("data/quests/bell_at_dawn.tres")
        cls.world = read("scripts/world/world_builder.gd")
        cls.player = read("scripts/actors/player_controller.gd")
        cls.npc = read("scripts/actors/npc_controller.gd")
        cls.bandit = read("scripts/actors/bandit_controller.gd")
        cls.hud = read("scripts/ui/hud.gd")
        cls.gatherable = read("scripts/world/gatherable.gd")

    def test_two_authored_modes_keep_exact_adventure_and_peaceful_rules(self) -> None:
        adventure = read("data/modes/adventure_rules.tres")
        free_roam = read("data/modes/free_roam_rules.tres")
        for token in (
            "mode = 0",
            "quests_enabled = true",
            "combat_enabled = true",
            "player_damage_enabled = true",
            "hostile_ai_enabled = true",
            "mounts_enabled = true",
            "peaceful_world = false",
        ):
            self.assertIn(token, adventure)
        for token in (
            "mode = 1",
            "quests_enabled = false",
            "combat_enabled = false",
            "player_damage_enabled = false",
            "hostile_ai_enabled = false",
            "mounts_enabled = true",
            "peaceful_world = true",
        ):
            self.assertIn(token, free_roam)
        self.assertIn("if not GameFlow.rules.hostile_ai_enabled:", gd_function(self.world, "_spawn_bandits"))
        self.assertIn("if not GameFlow.rules.combat_enabled:", gd_function(self.player, "_handle_actions"))
        self.assertIn("if not GameFlow.rules.player_damage_enabled:", gd_function(self.player, "receive_hit"))
        self.assertIn("if not GameFlow.rules.quests_enabled or active or completed:", gd_function(self.quest, "start"))

    def test_twelve_named_schedule_resources_match_the_spawn_roster(self) -> None:
        expected = {
            "maud": ("Steward Maud", "Village Steward"),
            "osric": ("Osric", "Stablemaster"),
            "elian": ("Elian", "Blacksmith"),
            "agnes": ("Agnes", "Innkeeper"),
            "rowan": ("Rowan", "Hunter"),
            "tomas": ("Tomas", "Merchant"),
            "helena": ("Helena", "Herbalist"),
            "bren": ("Bren", "Town Guard"),
            "aelis": ("Aelis", "Farmer"),
            "corin": ("Corin", "Miller"),
            "mira": ("Mira", "Weaver"),
            "alden": ("Alden", "Ferryman"),
        }
        resources = sorted((ROOT / "data/npc_schedules").glob("*.tres"))
        self.assertEqual({path.stem for path in resources}, set(expected))
        spawn = gd_function(self.world, "_spawn_npcs")
        for path in resources:
            source = path.read_text(encoding="utf-8")
            display_name, role = expected[path.stem]
            self.assertIn(f'npc_id = "{path.stem}"', source)
            self.assertIn(f'display_name = "{display_name}"', source)
            self.assertIn(f'role = "{role}"', source)
            for anchor in ("work_position = Vector3", "meal_position = Vector3", "home_position = Vector3"):
                self.assertIn(anchor, source)
            self.assertIn(f'["{path.stem}","{display_name}","{role}"', spawn)
        schedule = read("scripts/core/npc_schedule.gd")
        for token in ("work_start := 7.0", "meal_start := 12.0", "home_start := 19.0"):
            self.assertIn(token, schedule)
        animation = gd_function(self.npc, "_update_visual_animation")
        for token in ('target = &"Work"', 'target = &"Sit"', 'target = &"Sleep"'):
            self.assertIn(token, animation)

    def test_region_structure_and_enterable_interior_counts_are_explicit(self) -> None:
        self.assertIn("const WORLD_SIZE := 600.0", self.world)
        structure_block = re.search(r"const STRUCTURE_ASSETS := \{(.*?)\n\}", self.world, re.DOTALL)
        interior_block = re.search(r"const INTERIOR_ASSETS := \{(.*?)\n\}", self.world, re.DOTALL)
        self.assertIsNotNone(structure_block)
        self.assertIsNotNone(interior_block)
        self.assertEqual(structure_block.group(1).count(':{"path":'), 12)
        expected_interiors = {
            "The Crown & Hearth Inn": "kingsmead_inn_interior.glb",
            "Elian's Forge": "blacksmith_forge_interior.glb",
            "West Farmhouse": "westmere_farmhouse_interior.glb",
            "Kingsmead Stable": "timber_stable_interior.glb",
            "Maud's Cottage": "mauds_cottage_interior.glb",
        }
        self.assertEqual(interior_block.group(1).count('"res://assets/structures/'), 5)
        for house, asset in expected_interiors.items():
            self.assertIn(f'"{house}"', interior_block.group(1))
            self.assertIn(asset, interior_block.group(1))
        build = gd_function(self.world, "_add_authored_interior")
        for token in ("_add_interior_dressing", "_add_authored_interior_collisions", "_add_authored_interior_fire"):
            self.assertIn(token, build)

    def test_adventure_chain_has_stealth_combat_recovery_and_two_outcomes(self) -> None:
        self.assertEqual(self.quest_data.count('[sub_resource type="Resource" id="QuestStageDefinition_'), 13)
        self.assertIn('required_flags = Array[String](["supplies_recovered"])', self.quest_data)
        self.assertIn("by stealth or after defeating the defenders", self.quest_data)
        self.assertIn('allowed_outcomes = Array[String](["Mercy", "Justice"])', self.quest_data)
        recovery = gd_function(self.quest, "can_recover_supplies")
        for token in (
            "living_bandits.is_empty()",
            "_actor_is_stealth_crouched(actor)",
            "BanditController.State.INVESTIGATE",
            "BanditController.State.CHASE",
            "BanditController.State.ATTACK",
        ):
            self.assertIn(token, recovery)
        choose = gd_function(self.quest, "choose_outcome")
        self.assertIn("definition.is_allowed_outcome(value)", choose)

    def test_combat_inventory_trade_and_gathering_have_fail_closed_transactions(self) -> None:
        for token in ("light_attack", "heavy_attack", "block", "dodge"):
            self.assertIn(f'"{token}"', self.game_flow)
        resolve = read("scripts/core/combat_math.gd")
        self.assertIn('"damage": raw_damage * 0.18', resolve)
        self.assertIn('"stamina": maxf(0.0, stamina - raw_damage * 0.55)', resolve)
        buy = gd_function(self.hud, "_buy_shop_item")
        self.assertIn("var price := maxi(1, int(entry.get", buy)
        self.assertIn("var stock := maxi(0, int(entry.get", buy)
        self.assertLess(buy.index("GameFlow.player.add_item"), buy.index("GameFlow.player.gold -= price"))
        gather = gd_function(self.gatherable, "interact")
        self.assertLess(gather.index("can_add_item"), gather.index("_set_available(false)"))

    def test_mode_separated_atomic_saves_reject_poisoned_clock_and_trade_data(self) -> None:
        path = gd_function(self.save, "path_for_mode")
        self.assertIn('"user://free_roam_v1.save"', path)
        self.assertIn('"user://adventure_v1.save"', path)
        save_game = gd_function(self.save, "save_game")
        for token in ('.tmp', '.bak', "DirAccess.rename_absolute"):
            self.assertIn(token, save_game)
        load = gd_function(self.save, "load_game")
        self.assertIn("_load_path(backup_path, mode, false)", load)
        load_path = gd_function(self.save, "_load_path")
        self.assertIn("_migrate_v0", load_path)
        self.assertIn("_reject_invalid_save", load_path)
        clock = gd_function(self.save, "_validate_clock_payload")
        for token in ("hour < 0.0 or hour >= 24.0", 'int(clock["day"]) < 1', "weather_timer <= 0.0 or weather_timer > 180.0"):
            self.assertIn(token, clock)
        world_entry = gd_function(self.save, "_validate_world_entry")
        for token in ('int(stock["price"]) < 1', 'int(stock["stock"]) < 0'):
            self.assertIn(token, world_entry)
        number = gd_function(self.save, "_is_number")
        self.assertIn("not is_nan(numeric) and not is_inf(numeric)", number)

    def test_keyboard_mouse_and_standard_gamepad_setup_is_idempotent(self) -> None:
        ensure = gd_function(self.game_flow, "_ensure_input_map")
        for action in (
            "move_forward", "move_back", "move_left", "move_right", "camera_left", "camera_right",
            "camera_up", "camera_down", "interact", "jump", "dodge", "sprint", "crouch",
            "draw_weapon", "light_attack", "heavy_attack", "block", "whistle", "journal",
            "inventory", "pause",
        ):
            self.assertIn(f'"{action}"', ensure)
        for helper in ("_add_key", "_add_mouse", "_add_joy_button", "_add_joy_axis"):
            self.assertIn("InputMap.action_has_event(action, event)", gd_function(self.game_flow, helper))

    def test_day_weather_cycle_is_bounded_and_persisted(self) -> None:
        self.assertIn('const WEATHER_STATES: Array[String] = ["clear", "overcast", "rain"]', self.clock)
        self.assertIn("const WEATHER_INTERVAL_SECONDS := 180.0", self.clock)
        restore = gd_function(self.clock, "restore")
        self.assertIn("hour = fposmod", restore)
        self.assertIn("day = maxi(1", restore)
        self.assertIn("clampf", restore)
        serialize = gd_function(self.clock, "serialize")
        for key in ('"hour"', '"day"', '"weather"', '"weather_timer"'):
            self.assertIn(key, serialize)

    def test_both_distinct_mount_definitions_ship_and_are_spawned(self) -> None:
        spawn = gd_function(self.world, "_spawn_horses")
        expected = {
            "alder_courser": "Alder Courser",
            "grey_destrier": "Grey Destrier",
        }
        for mount_id, display_name in expected.items():
            source = read(f"data/mounts/{mount_id}.tres")
            self.assertIn(f'id = "{mount_id}"', source)
            self.assertIn(f'display_name = "{display_name}"', source)
            self.assertIn(f'assets/animals/{mount_id}.glb', source)
            for gait in ("walk_speed", "trot_speed", "gallop_speed", "max_stamina"):
                self.assertIsNotNone(re.search(rf"^{gait} = [0-9]", source, re.MULTILINE))
            self.assertIn(f'{{"id":"{mount_id}", "name":"{display_name}"', spawn)
        self.assertNotEqual(read("data/mounts/alder_courser.tres"), read("data/mounts/grey_destrier.tres"))


if __name__ == "__main__":
    unittest.main()
