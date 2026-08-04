extends Node

class MockPlayer:
	extends Node3D
	var inventory: Dictionary = {"travellers_bread": 1}
	var gold := 20

	func add_item(item_id: String, amount := 1) -> void:
		inventory[item_id] = int(inventory.get(item_id, 0)) + amount

var _failures: Array[String] = []
var _hud: AldoriaHUD
var _outside_focus: Button
var _original_settings_path := ""
var _original_compass := true
var _original_forward_key: Dictionary = {}
var _original_jump_pad: Dictionary = {}
const TEST_SETTINGS_PATH := "user://aldoria_hud_navigation_settings.cfg"

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	_original_settings_path = AudioService.settings_path
	_original_compass = AudioService.compass_enabled
	_original_forward_key = AudioService.call("_event_to_dictionary", AudioService.binding_event(&"move_forward", "keyboard"))
	_original_jump_pad = AudioService.call("_event_to_dictionary", AudioService.binding_event(&"jump", "gamepad"))
	AudioService.settings_path = TEST_SETTINGS_PATH
	AudioService.compass_enabled = true
	_remove_test_settings()
	GameFlow.start_mode(ModeRules.GameMode.ADVENTURE)
	var player := MockPlayer.new()
	player.name = "NavigationTestPlayer"
	add_child(player)
	GameFlow.player = player

	_outside_focus = Button.new()
	_outside_focus.text = "Outside Focus"
	add_child(_outside_focus)
	_hud = load("res://scripts/ui/hud.gd").new()
	add_child(_hud)
	await _frames(2)

	await _audit_pause_navigation()
	await _audit_controls_navigation_and_rebinding()
	await _audit_compass_setting()
	await _audit_reference_panel_cancel()
	await _audit_dialogue_confirm()
	await _audit_choice_navigation()
	await _audit_shop_navigation()

	get_tree().paused = false
	AudioService.call("_replace_binding", &"move_forward", "keyboard", AudioService.call("_event_from_dictionary", _original_forward_key))
	AudioService.call("_replace_binding", &"jump", "gamepad", AudioService.call("_event_from_dictionary", _original_jump_pad))
	AudioService.compass_enabled = _original_compass
	AudioService.settings_path = _original_settings_path
	_remove_test_settings()
	GameFlow.player = null
	_hud.queue_free()
	player.queue_free()
	_outside_focus.queue_free()
	await _frames(2)
	if _failures.is_empty():
		print("ALDORIA_HUD_NAVIGATION_PASS pause,controls_rebinding,compass,reference,dialogue,choice,shop keyboard_gamepad_focus=verified")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("FAIL: ", failure)
	printerr("ALDORIA_HUD_NAVIGATION_FAIL count=", _failures.size())
	get_tree().quit(1)

func _audit_pause_navigation() -> void:
	_outside_focus.grab_focus()
	GameFlow.toggle_pause()
	await _frames(2)
	_expect(get_tree().paused, "Pause did not lock the SceneTree")
	_expect(_focus_text() == "Resume", "Pause did not initially focus Resume")
	await _tap_action(&"ui_down")
	_expect(_focus_text() == "Save Journey", "Pause ui_down did not navigate to Save Journey")
	await _tap_action(&"pause")
	await _frames(1)
	_expect(not get_tree().paused, "Pause/Start did not resume from the pause surface")
	_expect(get_viewport().gui_get_focus_owner() == _outside_focus, "Pause close did not restore prior valid focus")

func _audit_controls_navigation_and_rebinding() -> void:
	GameFlow.toggle_pause()
	await _frames(2)
	_hud.call("_open_controls_settings")
	await _frames(2)
	var controls_panel := _hud.get("_controls_panel") as PanelContainer
	var pause_panel := _hud.get("_pause_panel") as PanelContainer
	_expect(get_tree().paused and controls_panel.visible and not pause_panel.visible, "Controls settings did not replace the pause surface while preserving pause")
	var binding_buttons: Dictionary = _hud.get("_binding_buttons")
	var forward_key := binding_buttons.get("move_forward:keyboard") as Button
	_expect(get_viewport().gui_get_focus_owner() == forward_key, "Controls settings did not focus its first keyboard binding")
	forward_key.pressed.emit()
	await _frames(1)
	_expect(str(_hud.get("_binding_pending_action")) == "move_forward" and forward_key.text == "Press input…", "Keyboard binding button did not enter capture mode")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_T
	key.pressed = true
	Input.parse_input_event(key)
	await _frames(2)
	_expect(AudioService.binding_label(&"move_forward", "keyboard") == "T" and str(_hud.get("_binding_pending_action")).is_empty(), "Controls UI did not apply and render a keyboard rebind")
	var jump_pad := binding_buttons.get("jump:gamepad") as Button
	jump_pad.pressed.emit()
	await _frames(1)
	var button := InputEventJoypadButton.new()
	button.button_index = JOY_BUTTON_MISC1
	button.pressed = true
	Input.parse_input_event(button)
	await _frames(2)
	var rebound_pad := AudioService.binding_event(&"jump", "gamepad") as InputEventJoypadButton
	_expect(rebound_pad != null and rebound_pad.button_index == JOY_BUTTON_MISC1 and str(_hud.get("_binding_pending_action")).is_empty(), "Controls UI did not apply a gamepad-button rebind")
	await _tap_action(&"ui_cancel")
	_expect(not controls_panel.visible and pause_panel.visible and get_tree().paused, "Controls cancel did not return to the paused journey menu")
	await _tap_action(&"pause")
	_expect(not get_tree().paused, "Pause/Start did not resume after returning from controls")

func _audit_compass_setting() -> void:
	var target: QuestInteractable = load("res://scripts/world/quest_interactable.gd").new()
	target.quest_flag = "spoke_maud"
	target.position = Vector3(10.0, 0.0, -10.0)
	add_child(target)
	await _frames(1)
	_hud.call("_update_compass")
	var compass_panel := _hud.get("_compass_panel") as PanelContainer
	var compass_heading := _hud.get("_compass_heading") as Label
	var compass_target := _hud.get("_compass_target") as Label
	_expect(compass_panel.visible and compass_heading.text.begins_with("N"), "Enabled compass did not present the player heading in the restrained top-center HUD")
	_expect(compass_target.text.begins_with("▶") and compass_target.text.contains("OBJECTIVE"), "Compass did not show the tracked quest bearing when objective position data exists")
	_hud.call("_toggle_compass")
	await _frames(1)
	var config := ConfigFile.new()
	var persisted := config.load(TEST_SETTINGS_PATH) == OK and not bool(config.get_value("hud", "compass_enabled", true))
	_expect(not compass_panel.visible and persisted, "Compass toggle did not hide and persist through the shared settings file")
	_hud.call("_toggle_compass")
	await _frames(1)
	_expect(compass_panel.visible, "Compass toggle could not restore the optional orientation HUD")
	target.queue_free()
	await _frames(1)

func _audit_reference_panel_cancel() -> void:
	await _tap_action(&"journal")
	_expect(bool(_hud.get("_journal_panel").visible), "Journal action did not open the journal")
	await _tap_action(&"ui_cancel")
	_expect(not bool(_hud.get("_journal_panel").visible) and not get_tree().paused, "Cancel did not close journal before pausing gameplay")
	await _tap_action(&"inventory")
	_expect(bool(_hud.get("_inventory_panel").visible), "Inventory action did not open the inventory")
	await _tap_action(&"pause")
	_expect(not bool(_hud.get("_inventory_panel").visible) and not get_tree().paused, "Pause/Start did not close inventory before opening pause")

func _audit_dialogue_confirm() -> void:
	GameFlow.show_dialogue("QA", "Confirm with keyboard Enter or gamepad A.")
	await _frames(1)
	_expect(get_tree().paused and str(_hud.get("_modal_kind")) == "dialogue", "Dialogue was not modal")
	await _tap_action(&"ui_accept")
	_expect(not get_tree().paused and str(_hud.get("_modal_kind")).is_empty(), "ui_accept did not close dialogue and restore gameplay")

func _audit_choice_navigation() -> void:
	GameFlow.show_choice("QA", "Choose a branch.", ["Mercy", "Justice"])
	await _frames(2)
	var buttons: Array[Button] = _hud.get("_choice_buttons")
	_expect(get_viewport().gui_get_focus_owner() == buttons[0], "Choice did not initially focus its first enabled option")
	await _tap_action(&"ui_right")
	_expect(get_viewport().gui_get_focus_owner() == buttons[1], "Choice ui_right did not reach the second option")
	await _tap_action(&"ui_cancel")
	await _frames(1)
	_expect(get_tree().paused and get_viewport().gui_get_focus_owner() == buttons[0], "Choice cancel did not preserve the required decision and restore valid focus")
	_hud.call("_clear_focus_within", _hud.get("_choice_panel"))
	_hud.get("_choice_panel").visible = false
	_hud.call("_end_modal", "choice")
	await _frames(1)

func _audit_shop_navigation() -> void:
	_outside_focus.grab_focus()
	GameFlow.show_shop("QA Merchant", [{"id":"travellers_bread", "price":4, "stock":1}])
	await _frames(2)
	_expect(get_tree().paused and str(_hud.get("_modal_kind")) == "shop", "Shop was not modal")
	_expect(_focus_key() == "buy:0", "Shop did not initially focus the first enabled transaction")
	await _tap_action(&"ui_right")
	_expect(_focus_key() == "sell:0", "Shop ui_right did not navigate between Buy and Sell")
	await _tap_action(&"ui_left")
	_expect(_focus_key() == "buy:0", "Shop ui_left did not navigate back to Buy")
	await _tap_action(&"ui_accept")
	await _frames(2)
	_expect(_focus_key() == "sell:0", "Shop transaction rebuild left focus missing or on a disabled control")
	await _tap_action(&"ui_cancel")
	await _frames(1)
	_expect(not get_tree().paused and not bool(_hud.get("_shop_panel").visible), "Shop cancel did not close and unlock gameplay")
	_expect(get_viewport().gui_get_focus_owner() == _outside_focus, "Shop close did not restore prior valid focus")

func _tap_action(action: StringName) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	await get_tree().process_frame
	event = InputEventAction.new()
	event.action = action
	event.pressed = false
	Input.parse_input_event(event)
	await get_tree().process_frame

func _frames(count: int) -> void:
	for _index in count:
		await get_tree().process_frame

func _focus_text() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return owner.text if owner is Button else ""

func _focus_key() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return str(owner.get_meta("shop_focus_key", "")) if owner else ""

func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)

func _remove_test_settings() -> void:
	for path in [TEST_SETTINGS_PATH, TEST_SETTINGS_PATH + ".tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
