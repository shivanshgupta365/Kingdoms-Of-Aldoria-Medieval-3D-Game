#!/usr/bin/env python3
"""Static regression coverage for inventory, equipment, and trade invariants."""

from __future__ import annotations

import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
PLAYER_PATH = ROOT / "scripts/actors/player_controller.gd"
HUD_PATH = ROOT / "scripts/ui/hud.gd"
GATHERABLE_PATH = ROOT / "scripts/world/gatherable.gd"
ITEM_DEFINITION_PATH = ROOT / "scripts/core/item_definition.gd"
SAVE_SERVICE_PATH = ROOT / "scripts/autoload/save_service.gd"
ITEMS_PATH = ROOT / "data/items"


def function_source(source: str, name: str) -> str:
    match = re.search(
        rf"^(?:static )?func {re.escape(name)}\(.*?(?=^(?:static )?func |\Z)",
        source,
        re.MULTILINE | re.DOTALL,
    )
    if match is None:
        raise AssertionError(f"missing GDScript function {name}")
    return match.group(0)


def resource_value(source: str, key: str) -> str:
    match = re.search(rf"^{re.escape(key)}\s*=\s*(.+)$", source, re.MULTILINE)
    if match is None:
        raise AssertionError(f"missing resource key {key}")
    return match.group(1).strip().strip('"')


class InventoryEquipmentSourceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.player = PLAYER_PATH.read_text(encoding="utf-8")
        cls.hud = HUD_PATH.read_text(encoding="utf-8")
        cls.gatherable = GATHERABLE_PATH.read_text(encoding="utf-8")
        cls.item_definition = ITEM_DEFINITION_PATH.read_text(encoding="utf-8")
        cls.save_service = SAVE_SERVICE_PATH.read_text(encoding="utf-8")

    def test_every_item_has_a_positive_authored_stack_limit(self) -> None:
        resources = sorted(ITEMS_PATH.glob("*.tres"))
        self.assertGreater(len(resources), 0)
        for path in resources:
            source = path.read_text(encoding="utf-8")
            item_id = resource_value(source, "id")
            maximum = int(resource_value(source, "max_stack"))
            self.assertEqual(item_id, path.stem)
            self.assertGreaterEqual(maximum, 1, path.name)
        self.assertIn("func stack_limit() -> int:", self.item_definition)
        self.assertIn("return maxi(1, max_stack)", self.item_definition)

    def test_equipment_slots_are_explicit_and_non_stackable(self) -> None:
        expected = {"iron_sword": "main_hand", "round_shield": "off_hand"}
        for item_id, slot in expected.items():
            source = (ITEMS_PATH / f"{item_id}.tres").read_text(encoding="utf-8")
            self.assertEqual(resource_value(source, "equip_slot"), slot)
            self.assertEqual(int(resource_value(source, "max_stack")), 1)
        self.assertIn('@export_enum("none", "main_hand", "off_hand")', self.item_definition)

    def test_add_and_restore_enforce_item_definition_stack_limits(self) -> None:
        add_item = function_source(self.player, "add_item")
        self.assertIn("mini(amount, item_stack_space(item_id))", add_item)
        self.assertIn("if accepted <= 0:", add_item)
        self.assertIn("inventory_changed.emit()", add_item)
        normalize = function_source(self.player, "_normalize_inventory_and_equipment")
        self.assertIn("clampi(int(inventory[raw_item_id]), 0, definition.stack_limit())", normalize)
        restore = function_source(self.player, "restore")
        self.assertIn("_normalize_inventory_and_equipment()", restore)

    def test_save_schema_validates_equipment_identifiers(self) -> None:
        validate = function_source(self.save_service, "_validate_player_payload")
        self.assertIn('"equipped_weapon_id"', validate)
        self.assertIn('"equipped_shield_id"', validate)

    def test_combat_requires_owned_equipped_gear(self) -> None:
        attack = function_source(self.player, "_attack")
        self.assertLess(attack.index("not has_equipped_weapon()"), attack.index("if not weapon_drawn:"))
        request = function_source(self.player, "_request_weapon_state")
        self.assertIn("not has_equipped_weapon()", request)
        finish = function_source(self.player, "_finish_weapon_transition")
        self.assertIn("has_equipped_weapon()", finish)
        receive = function_source(self.player, "receive_hit")
        self.assertIn("has_equipped_shield()", receive)
        self.assertIn("can_block_direction", receive)

    def test_equipped_last_item_is_safely_unequipped_before_sale(self) -> None:
        remove = function_source(self.player, "remove_item")
        self.assertIn("is_item_equipped(item_id)", remove)
        self.assertIn("unequip_item(item_id, false)", remove)
        sell = function_source(self.hud, "_sell_shop_item")
        self.assertIn("remove_item(item_id, 1, true)", sell)
        self.assertLess(sell.index("remove_item(item_id, 1, true)"), sell.index("GameFlow.player.gold +="))
        self.assertIn("Unequipped and sold", sell)

    def test_shop_purchase_is_capacity_checked_and_atomic(self) -> None:
        buy = function_source(self.hud, "_buy_shop_item")
        self.assertIn("definition.stack_limit()", buy)
        self.assertLess(buy.index("GameFlow.player.add_item"), buy.index("GameFlow.player.gold -= price"))
        self.assertLess(buy.index("GameFlow.player.gold -= price"), buy.index('entry["stock"] = stock - 1'))
        render = function_source(self.hud, "_render_shop")
        self.assertIn("owned >= stack_limit", render)
        self.assertIn('buy.text = "Full"', render)

    def test_full_gatherable_remains_available(self) -> None:
        interact = function_source(self.gatherable, "interact")
        self.assertIn('actor.has_method("can_add_item")', interact)
        self.assertLess(interact.index("can_add_item"), interact.index("_set_available(false)"))
        prompt = function_source(self.gatherable, "get_interaction_prompt")
        self.assertIn("pouch full", prompt)

    def test_hud_exposes_stack_and_equipment_state(self) -> None:
        inventory = function_source(self.hud, "refresh_inventory")
        self.assertIn("MAIN HAND", inventory)
        self.assertIn("OFF HAND", inventory)
        self.assertIn("[EQUIPPED]", inventory)
        controls = function_source(self.hud, "_refresh_controls")
        self.assertIn("no owned sword equipped", controls)
        self.assertIn("no shield equipped", controls)


if __name__ == "__main__":
    unittest.main()
