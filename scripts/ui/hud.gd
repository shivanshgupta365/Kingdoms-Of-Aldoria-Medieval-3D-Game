class_name AldoriaHUD
extends CanvasLayer

signal save_requested
signal return_to_menu_requested

var _health_fill: ColorRect
var _stamina_fill: ColorRect
var _top_bar: ColorRect
var _objective_panel: PanelContainer
var _vitals_panel: PanelContainer
var _mount_panel: PanelContainer
var _mount_fill: ColorRect
var _objective: Label
var _mode: Label
var _clock: Label
var _compass_panel: PanelContainer
var _compass_heading: Label
var _compass_target: Label
var _prompt: Label
var _dialogue_panel: PanelContainer
var _dialogue_speaker: Label
var _dialogue_text: Label
var _choice_panel: PanelContainer
var _choice_speaker: Label
var _choice_text: Label
var _choice_buttons: Array[Button] = []
var _choice_values: Array[String] = []
var _notice: Label
var _controls: Label
var _pause_panel: PanelContainer
var _pause_buttons: Array[Button] = []
var _journal_panel: PanelContainer
var _journal_quest_title: Label
var _journal_quest_copy: Label
var _inventory_panel: PanelContainer
var _shop_panel: PanelContainer
var _shop_title: Label
var _shop_rows: VBoxContainer
var _shop_close_button: Button
var _shop_buttons: Array[Button] = []
var _shop_stock: Array[Dictionary] = []
var _notice_tween: Tween
var _quality_button: Button
var _audio_button: Button
var _sensitivity_button: Button
var _resolution_button: Button
var _fullscreen_button: Button
var _compass_button: Button
var _controls_button: Button
var _controls_panel: PanelContainer
var _binding_buttons: Dictionary = {}
var _binding_pending_action: StringName = &""
var _binding_pending_kind := ""
var _binding_pending_button: Button
var _quality_preset := "Quality"
var _modal_kind := ""
var _modal_restore_paused := false
var _focus_before_modal: WeakRef
var _focus_before_pause: WeakRef
var _compass_elapsed := 0.0
var _bound_player: PlayerController
var _last_player_health := 0.0
var _recent_damage_remaining := 0.0

const INK := Color("f0e5cf")
const MUTED := Color("b8ab94")
const GOLD := Color("c8a263")
const PANEL := Color(0.035, 0.029, 0.023, 0.9)
const METER_WIDTH := 246.0
const RECENT_DAMAGE_VITALS_SECONDS := 6.0
const HOSTILE_VITALS_DISTANCE := 24.0
const CONTROL_BINDINGS: Array[Dictionary] = [
	{"action":&"move_forward", "label":"Move Forward"},
	{"action":&"move_back", "label":"Move Back"},
	{"action":&"move_left", "label":"Move Left"},
	{"action":&"move_right", "label":"Move Right"},
	{"action":&"sprint", "label":"Sprint / Faster Gait"},
	{"action":&"crouch", "label":"Crouch / Slower Gait"},
	{"action":&"jump", "label":"Jump"},
	{"action":&"dodge", "label":"Dodge"},
	{"action":&"interact", "label":"Interact / Mount"},
	{"action":&"draw_weapon", "label":"Draw / Sheath"},
	{"action":&"light_attack", "label":"Light Attack"},
	{"action":&"heavy_attack", "label":"Heavy Attack"},
	{"action":&"block", "label":"Block"},
	{"action":&"whistle", "label":"Whistle Horse"},
	{"action":&"journal", "label":"Journal"},
	{"action":&"inventory", "label":"Inventory"},
]

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_hud()
	_build_choice()
	_build_pause()
	_build_controls_settings()
	_build_journal()
	_build_inventory()
	_build_shop()
	GameFlow.interaction_changed.connect(_on_prompt)
	GameFlow.dialogue_requested.connect(_on_dialogue)
	GameFlow.choice_requested.connect(_on_choice)
	GameFlow.shop_requested.connect(_on_shop)
	GameFlow.notice_requested.connect(_on_notice)
	GameFlow.pause_changed.connect(_on_pause)
	QuestService.quest_updated.connect(_on_quest_updated)
	QuestService.quest_completed.connect(_on_quest_completed)
	WorldClock.time_changed.connect(_on_time_changed)
	WorldClock.weather_changed.connect(_on_weather_changed)
	AudioService.settings_changed.connect(_on_settings_changed)
	GameFlow.player_registered.connect(_bind_player)
	if GameFlow.player:
		_bind_player(GameFlow.player)
	_update_mode()
	_on_quest_updated(QuestService.stage, QuestService.objective())
	_update_compass()

func _process(delta: float) -> void:
	if not get_tree().paused:
		_recent_damage_remaining = maxf(0.0, _recent_damage_remaining-delta)
	_update_vitals_visibility()
	_compass_elapsed += delta
	if _compass_elapsed >= 0.1:
		_compass_elapsed = 0.0
		_update_compass()

func _input(event: InputEvent) -> void:
	if _binding_pending_action.is_empty():
		return
	if event.is_action_pressed("ui_cancel"):
		_cancel_binding_capture()
		get_viewport().set_input_as_handled()
		return
	var candidate: InputEvent = null
	if _binding_pending_kind == "keyboard" and event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo:
			if key.physical_keycode == KEY_ESCAPE or key.keycode == KEY_ESCAPE:
				_cancel_binding_capture()
				get_viewport().set_input_as_handled()
				return
			candidate = key
	elif _binding_pending_kind == "gamepad" and event is InputEventJoypadButton:
		if (event as InputEventJoypadButton).pressed:
			candidate = event
	elif _binding_pending_kind == "gamepad" and event is InputEventJoypadMotion:
		if absf((event as InputEventJoypadMotion).axis_value) >= 0.65:
			candidate = event
	if candidate and AudioService.rebind_action(_binding_pending_action, _binding_pending_kind, candidate):
		var rebound_action := _binding_pending_action
		var rebound_kind := _binding_pending_kind
		_binding_pending_action = &""
		_binding_pending_kind = ""
		_binding_pending_button = null
		_refresh_binding_buttons()
		_on_notice("%s %s binding updated." % [_control_label(rebound_action), rebound_kind])
		get_viewport().set_input_as_handled()

func _unhandled_input(event: InputEvent) -> void:
	# Modal surfaces own cancel/confirm while the SceneTree is paused. Handling
	# them here keeps Escape, keyboard Enter, and the standard gamepad A/B/Start
	# buttons from falling through into gameplay or leaving a hidden focus owner.
	if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
		if _controls_panel.visible:
			_close_controls_settings()
			get_viewport().set_input_as_handled()
			return
		if _shop_panel.visible:
			_close_shop()
			get_viewport().set_input_as_handled()
			return
		if _dialogue_panel.visible:
			_close_dialogue()
			get_viewport().set_input_as_handled()
			return
		if _choice_panel.visible:
			# The final quest decision is deliberately non-dismissible. Consume the
			# cancel input and return focus to a valid choice instead of soft-locking.
			_focus_first_choice.call_deferred()
			get_viewport().set_input_as_handled()
			return
		if _pause_panel.visible:
			GameFlow.toggle_pause()
			get_viewport().set_input_as_handled()
			return
		if _journal_panel.visible or _inventory_panel.visible:
			_close_reference_panels()
			get_viewport().set_input_as_handled()
			return
	if event.is_action_pressed("journal") and not get_tree().paused:
		_journal_panel.visible = not _journal_panel.visible
		_inventory_panel.visible = false
		get_viewport().set_input_as_handled()
	if event.is_action_pressed("inventory") and not get_tree().paused:
		_inventory_panel.visible = not _inventory_panel.visible
		_journal_panel.visible = false
		get_viewport().set_input_as_handled()
	if (event.is_action_pressed("interact") or event.is_action_pressed("ui_accept")) and _dialogue_panel.visible:
		_close_dialogue()
		get_viewport().set_input_as_handled()

func _exit_tree() -> void:
	# A mode change or test cleanup must never leave the SceneTree paused because
	# a modal HUD was freed before its normal close path ran.
	if not _modal_kind.is_empty() and get_tree():
		get_tree().paused = _modal_restore_paused

func refresh_inventory() -> void:
	var list := _inventory_panel.get_node("Margin/VBox/Items") as Label
	if GameFlow.player == null:
		return
	var lines: Array[String] = []
	if GameFlow.player is PlayerController:
		var player := GameFlow.player as PlayerController
		lines.append("MAIN HAND   %s" % _equipment_display_name(player.equipped_weapon_id))
		lines.append("OFF HAND    %s" % _equipment_display_name(player.equipped_shield_id))
		lines.append("")
	var item_ids: Array[String] = []
	for item in GameFlow.player.inventory:
		item_ids.append(str(item))
	item_ids.sort()
	for item_id in item_ids:
		var definition := GameFlow.item_definition(item_id)
		var display_name := definition.display_name if definition else item_id.replace("_", " ").capitalize()
		var owned := int(GameFlow.player.inventory[item_id])
		var limit := definition.stack_limit() if definition else owned
		var equipped := ""
		if GameFlow.player is PlayerController and (GameFlow.player as PlayerController).is_item_equipped(item_id):
			equipped = "   [EQUIPPED]"
		lines.append("%s   ×%d / %d%s" % [display_name, owned, limit, equipped])
	lines.append("")
	lines.append("Crowns   %d" % GameFlow.player.gold)
	list.text = "\n".join(lines)

func _equipment_display_name(item_id: String) -> String:
	if item_id.is_empty():
		return "None"
	var definition := GameFlow.item_definition(item_id)
	return definition.display_name if definition else item_id.replace("_", " ").capitalize()

func _build_hud() -> void:
	_top_bar = ColorRect.new()
	_top_bar.color = Color(0.018, 0.015, 0.012, 0.82)
	_top_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_top_bar.custom_minimum_size.y = 58
	add_child(_top_bar)
	var title := _label("KINGDOMS OF ALDORIA", 20, GOLD)
	title.position = Vector2(28, 12)
	_top_bar.add_child(title)
	_mode = _label("", 12, MUTED)
	_mode.position = Vector2(30, 35)
	_top_bar.add_child(_mode)
	_clock = _label("", 14, INK)
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_clock.position = Vector2(-300, 17)
	_clock.size = Vector2(270, 32)
	_clock.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_top_bar.add_child(_clock)

	_compass_panel = _panel(Vector2(-180, 72), Vector2(360, 46))
	_compass_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_compass_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_compass_panel)
	var compass_row := HBoxContainer.new()
	compass_row.add_theme_constant_override("separation", 10)
	_compass_panel.add_child(compass_row)
	_compass_heading = _label("N  000°", 13, INK)
	_compass_heading.custom_minimum_size.x = 82.0
	compass_row.add_child(_compass_heading)
	_compass_target = _label("", 12, GOLD)
	_compass_target.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_compass_target.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	compass_row.add_child(_compass_target)

	_objective_panel = _panel(Vector2(28, 78), Vector2(390, 104))
	add_child(_objective_panel)
	var objective_box := VBoxContainer.new()
	objective_box.add_theme_constant_override("separation", 8)
	_objective_panel.add_child(objective_box)
	var tracked := _label("TRACKED THREAD", 11, GOLD)
	tracked.add_theme_constant_override("outline_size", 2)
	objective_box.add_child(tracked)
	_objective = _label("", 17, INK)
	_objective.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	objective_box.add_child(_objective)

	_vitals_panel = _panel(Vector2(28, -112), Vector2(288, 82))
	_vitals_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	add_child(_vitals_panel)
	var vital_box := VBoxContainer.new()
	vital_box.add_theme_constant_override("separation", 5)
	_vitals_panel.add_child(vital_box)
	vital_box.add_child(_label("HEALTH", 10, MUTED))
	_health_fill = _meter(vital_box, Color("a8453e"))
	vital_box.add_child(_label("STAMINA", 10, MUTED))
	_stamina_fill = _meter(vital_box, Color("849b4e"))

	_mount_panel = _panel(Vector2(28, -82), Vector2(288, 54))
	_mount_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_mount_panel.visible = false
	add_child(_mount_panel)
	var mount_box := VBoxContainer.new()
	mount_box.add_theme_constant_override("separation", 5)
	_mount_panel.add_child(mount_box)
	mount_box.add_child(_label("MOUNT STAMINA", 10, MUTED))
	_mount_fill = _meter(mount_box, Color("c39a54"))

	_prompt = _label("", 16, INK)
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_prompt.position = Vector2(-260, -96)
	_prompt.size = Vector2(520, 44)
	_prompt.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_prompt.add_theme_color_override("font_shadow_color", Color.BLACK)
	_prompt.add_theme_constant_override("shadow_offset_x", 2)
	_prompt.add_theme_constant_override("shadow_offset_y", 2)
	add_child(_prompt)

	_dialogue_panel = _panel(Vector2(-430, -205), Vector2(860, 132))
	_dialogue_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_dialogue_panel.visible = false
	add_child(_dialogue_panel)
	var dialogue_box := VBoxContainer.new()
	dialogue_box.add_theme_constant_override("separation", 8)
	_dialogue_panel.add_child(dialogue_box)
	_dialogue_speaker = _label("", 14, GOLD)
	dialogue_box.add_child(_dialogue_speaker)
	_dialogue_text = _label("", 18, INK)
	_dialogue_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dialogue_box.add_child(_dialogue_text)
	dialogue_box.add_child(_label("E · CONTINUE", 10, MUTED))

	_notice = _label("", 14, INK)
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.position = Vector2(-320, 126)
	_notice.size = Vector2(640, 36)
	_notice.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_notice.modulate.a = 0.0
	add_child(_notice)

	_controls = _label("", 10, MUTED)
	_controls.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_controls.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_controls.offset_left = 28.0
	_controls.offset_right = -28.0
	_controls.offset_top = -28.0
	_controls.offset_bottom = -8.0
	_controls.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	add_child(_controls)

func _build_pause() -> void:
	_pause_panel = _panel(Vector2(-190, -410), Vector2(380, 820))
	_pause_panel.set_anchors_preset(Control.PRESET_CENTER)
	_pause_panel.visible = false
	add_child(_pause_panel)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 11)
	_pause_panel.add_child(box)
	var heading := _label("JOURNEY PAUSED", 28, GOLD)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(heading)
	box.add_child(_label("Kingsmead waits beneath the turning sky.", 13, MUTED))
	var resume := _button("Resume")
	resume.pressed.connect(GameFlow.toggle_pause)
	box.add_child(resume)
	_pause_buttons.append(resume)
	var save := _button("Save Journey")
	save.pressed.connect(func(): save_requested.emit())
	box.add_child(save)
	_pause_buttons.append(save)
	_quality_button = _button("Preset: Quality")
	_quality_button.pressed.connect(_toggle_quality_preset)
	box.add_child(_quality_button)
	_pause_buttons.append(_quality_button)
	_audio_button = _button("Master Audio: %s" % AudioService.master_label())
	_audio_button.pressed.connect(_cycle_master_audio)
	box.add_child(_audio_button)
	_pause_buttons.append(_audio_button)
	_sensitivity_button = _button("Camera Sensitivity: %s" % AudioService.sensitivity_label())
	_sensitivity_button.pressed.connect(_cycle_camera_sensitivity)
	box.add_child(_sensitivity_button)
	_pause_buttons.append(_sensitivity_button)
	_resolution_button = _button("Resolution: %s" % AudioService.resolution_label())
	_resolution_button.pressed.connect(_cycle_resolution)
	box.add_child(_resolution_button)
	_pause_buttons.append(_resolution_button)
	_fullscreen_button = _button("Fullscreen: %s" % ("On" if AudioService.fullscreen else "Off"))
	_fullscreen_button.pressed.connect(_toggle_fullscreen)
	box.add_child(_fullscreen_button)
	_pause_buttons.append(_fullscreen_button)
	_compass_button = _button("Compass: %s" % ("On" if AudioService.compass_enabled else "Off"))
	_compass_button.pressed.connect(_toggle_compass)
	box.add_child(_compass_button)
	_pause_buttons.append(_compass_button)
	_controls_button = _button("Controls…")
	_controls_button.pressed.connect(_open_controls_settings)
	box.add_child(_controls_button)
	_pause_buttons.append(_controls_button)
	var menu := _button("Return to Main Menu")
	menu.pressed.connect(func(): return_to_menu_requested.emit())
	box.add_child(menu)
	_pause_buttons.append(menu)
	var quit := _button("Quit to Desktop")
	quit.pressed.connect(func(): get_tree().quit())
	box.add_child(quit)
	_pause_buttons.append(quit)

func _build_controls_settings() -> void:
	_controls_panel = _panel(Vector2(-470, -450), Vector2(940, 900))
	_controls_panel.set_anchors_preset(Control.PRESET_CENTER)
	_controls_panel.visible = false
	add_child(_controls_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_controls_panel.add_child(box)
	var heading := _label("CONTROL BINDINGS", 28, GOLD)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(heading)
	var help := _label("Choose a slot, then press a key, gamepad button, or move a stick. Escape / B cancels capture.", 13, MUTED)
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(help)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 10)
	var action_heading := _label("ACTION", 11, GOLD)
	action_heading.custom_minimum_size.x = 320.0
	columns.add_child(action_heading)
	var keyboard_heading := _label("KEYBOARD", 11, GOLD)
	keyboard_heading.custom_minimum_size.x = 230.0
	keyboard_heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	columns.add_child(keyboard_heading)
	var gamepad_heading := _label("GAMEPAD", 11, GOLD)
	gamepad_heading.custom_minimum_size.x = 230.0
	gamepad_heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	columns.add_child(gamepad_heading)
	box.add_child(columns)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 650)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var rows := VBoxContainer.new()
	rows.custom_minimum_size.x = 820.0
	rows.add_theme_constant_override("separation", 6)
	scroll.add_child(rows)
	for entry in CONTROL_BINDINGS:
		var action := StringName(entry["action"])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var action_label := _label(str(entry["label"]), 14, INK)
		action_label.custom_minimum_size.x = 320.0
		row.add_child(action_label)
		for kind in ["keyboard", "gamepad"]:
			var binding_button := _button("")
			binding_button.custom_minimum_size = Vector2(230, 38)
			binding_button.add_theme_font_size_override("font_size", 13)
			binding_button.set_meta("binding_action", action)
			binding_button.set_meta("binding_kind", kind)
			binding_button.pressed.connect(_begin_binding_capture.bind(action, kind, binding_button))
			row.add_child(binding_button)
			_binding_buttons[_binding_key(action, kind)] = binding_button
		rows.add_child(row)
	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_CENTER
	footer.add_theme_constant_override("separation", 14)
	box.add_child(footer)
	var defaults := _button("Restore Defaults")
	defaults.custom_minimum_size = Vector2(250, 44)
	defaults.pressed.connect(_restore_default_bindings)
	footer.add_child(defaults)
	var close := _button("Back to Pause Menu")
	close.custom_minimum_size = Vector2(250, 44)
	close.pressed.connect(_close_controls_settings)
	footer.add_child(close)
	_refresh_binding_buttons()

func _build_choice() -> void:
	_choice_panel = _panel(Vector2(-470, -270), Vector2(940, 260))
	_choice_panel.set_anchors_preset(Control.PRESET_CENTER)
	_choice_panel.visible = false
	add_child(_choice_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	_choice_panel.add_child(box)
	_choice_speaker = _label("", 14, GOLD)
	box.add_child(_choice_speaker)
	_choice_text = _label("", 18, INK)
	_choice_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_choice_text)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	box.add_child(row)
	for index in 2:
		var button := _button("")
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var choice_index := index
		button.pressed.connect(func(): _resolve_choice(choice_index))
		row.add_child(button)
		_choice_buttons.append(button)

func _build_journal() -> void:
	_journal_panel = _panel(Vector2(-360, -270), Vector2(720, 540))
	_journal_panel.set_anchors_preset(Control.PRESET_CENTER)
	_journal_panel.visible = false
	add_child(_journal_panel)
	var box := VBoxContainer.new()
	box.name = "VBox"
	box.add_theme_constant_override("separation", 14)
	_journal_panel.add_child(box)
	box.add_child(_label("THE ALDORIA JOURNAL", 28, GOLD))
	_journal_quest_title = _label("A Bell for Dawn", 24, INK)
	box.add_child(_journal_quest_title)
	_journal_quest_copy = _label("A Kingsmead supply cart vanished on the northern road. Ask questions, read the land, recover what was taken, and decide whether justice means mercy or punishment.", 16, MUTED)
	_journal_quest_copy.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_journal_quest_copy)
	var stages := _label("", 14, INK)
	stages.name = "Stages"
	stages.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var stage_scroll := ScrollContainer.new()
	stage_scroll.name = "StagesScroll"
	stage_scroll.custom_minimum_size = Vector2(0, 300)
	stage_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	stage_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	stage_scroll.add_child(stages)
	box.add_child(stage_scroll)

func _build_inventory() -> void:
	_inventory_panel = _panel(Vector2(-300, -250), Vector2(600, 500))
	_inventory_panel.set_anchors_preset(Control.PRESET_CENTER)
	_inventory_panel.visible = false
	add_child(_inventory_panel)
	var margin := MarginContainer.new()
	margin.name = "Margin"
	_inventory_panel.add_child(margin)
	var box := VBoxContainer.new()
	box.name = "VBox"
	box.add_theme_constant_override("separation", 16)
	margin.add_child(box)
	box.add_child(_label("TRAVELLER'S KIT", 28, GOLD))
	var items := _label("", 17, INK)
	items.name = "Items"
	box.add_child(items)

func _build_shop() -> void:
	_shop_panel = _panel(Vector2(-340, -285), Vector2(680, 570))
	_shop_panel.set_anchors_preset(Control.PRESET_CENTER)
	_shop_panel.visible = false
	add_child(_shop_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	_shop_panel.add_child(box)
	_shop_title = _label("MARKET", 27, GOLD)
	box.add_child(_shop_title)
	box.add_child(_label("Buy village goods or sell non-quest items at half value. Selling your last equipped item safely unequips it.", 13, MUTED))
	_shop_rows = VBoxContainer.new()
	_shop_rows.add_theme_constant_override("separation", 9)
	box.add_child(_shop_rows)
	_shop_close_button = _button("Close Market")
	_shop_close_button.set_meta("shop_focus_key", "close")
	_shop_close_button.pressed.connect(_close_shop)
	box.add_child(_shop_close_button)

func _bind_player(value: Node) -> void:
	if value is not PlayerController:
		return
	_bound_player = value as PlayerController
	_last_player_health = _bound_player.health
	_recent_damage_remaining = 0.0
	if not _bound_player.health_changed.is_connected(_on_health):
		_bound_player.health_changed.connect(_on_health)
	if not _bound_player.stamina_changed.is_connected(_on_stamina):
		_bound_player.stamina_changed.connect(_on_stamina)
	if not _bound_player.mounted_changed.is_connected(_on_mounted):
		_bound_player.mounted_changed.connect(_on_mounted)
	if not _bound_player.inventory_changed.is_connected(_on_inventory_changed):
		_bound_player.inventory_changed.connect(_on_inventory_changed)
	if not _bound_player.equipment_changed.is_connected(_on_equipment_changed):
		_bound_player.equipment_changed.connect(_on_equipment_changed)
	_on_health(_bound_player.health, _bound_player.MAX_HEALTH)
	_on_stamina(_bound_player.stamina, _bound_player.MAX_STAMINA)
	_update_vitals_visibility()
	refresh_inventory()
	_refresh_controls()

func _on_inventory_changed() -> void:
	refresh_inventory()
	_refresh_controls()

func _on_equipment_changed(_main_hand: String, _off_hand: String) -> void:
	refresh_inventory()
	_refresh_controls()
	_update_vitals_visibility()

func _on_health(value: float, maximum: float) -> void:
	if _last_player_health > 0.0 and value < _last_player_health-0.01:
		_recent_damage_remaining = RECENT_DAMAGE_VITALS_SECONDS
	_last_player_health = value
	_health_fill.size.x = METER_WIDTH * clampf(value / maximum, 0.0, 1.0)
	_update_vitals_visibility()

func sync_restored_player_state() -> void:
	# Loading lower health is state restoration, not a hit that happened now.
	if not is_instance_valid(_bound_player):
		return
	_last_player_health = _bound_player.health
	_recent_damage_remaining = 0.0
	_health_fill.size.x = METER_WIDTH * clampf(_bound_player.health / _bound_player.MAX_HEALTH,0.0,1.0)
	_stamina_fill.size.x = METER_WIDTH * clampf(_bound_player.stamina / _bound_player.MAX_STAMINA,0.0,1.0)
	_update_vitals_visibility()

func _on_stamina(value: float, maximum: float) -> void:
	_stamina_fill.size.x = METER_WIDTH * clampf(value / maximum, 0.0, 1.0)

func _on_prompt(value: String) -> void:
	_prompt.text = value

func _on_dialogue(speaker: String, text: String) -> void:
	_dialogue_speaker.text = speaker.to_upper()
	_dialogue_text.text = text
	_dialogue_panel.visible = true
	_begin_modal("dialogue", false)

func _on_choice(speaker: String, text: String, choices: Array[String]) -> void:
	_choice_speaker.text = speaker.to_upper()
	_choice_text.text = text
	_choice_values = choices
	for index in _choice_buttons.size():
		_choice_buttons[index].text = choices[index] if index < choices.size() else ""
		_choice_buttons[index].visible = index < choices.size()
	_choice_panel.visible = true
	_dialogue_panel.visible = false
	_begin_modal("choice", true)
	_focus_first_choice.call_deferred()

func _on_shop(merchant: String, stock: Array[Dictionary]) -> void:
	_shop_title.text = "%s · MARKET" % merchant.to_upper()
	# Keep the merchant's authoritative array by reference. Duplicating it here
	# made every close/reopen silently recreate full stock and prevented the world
	# save from observing completed transactions.
	_shop_stock = stock
	_ensure_sellable_inventory_rows()
	_dialogue_panel.visible = false
	_inventory_panel.visible = false
	_journal_panel.visible = false
	_render_shop()
	_shop_panel.visible = true
	_begin_modal("shop", true)
	_focus_shop.call_deferred("")

func _close_shop() -> void:
	_clear_focus_within(_shop_panel)
	_shop_panel.visible = false
	_end_modal("shop")

func _close_dialogue() -> void:
	_dialogue_panel.visible = false
	_end_modal("dialogue")

func _begin_modal(kind: String, show_cursor: bool) -> void:
	if _modal_kind.is_empty():
		_modal_restore_paused = get_tree().paused
		_focus_before_modal = _capture_focus()
	_modal_kind = kind
	get_tree().paused = true
	if show_cursor:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _end_modal(kind: String) -> void:
	if _modal_kind != kind:
		return
	_modal_kind = ""
	get_tree().paused = _modal_restore_paused
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if get_tree().paused else Input.MOUSE_MODE_CAPTURED
	_restore_focus.call_deferred(_focus_before_modal)
	_focus_before_modal = null

func _render_shop(preferred_focus_key := "") -> void:
	_clear_focus_within(_shop_rows)
	for child in _shop_rows.get_children():
		_shop_rows.remove_child(child)
		child.queue_free()
	_shop_buttons.clear()
	for index in _shop_stock.size():
		var entry := _shop_stock[index]
		var definition := GameFlow.item_definition(str(entry.get("id", "")))
		if definition == null:
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var owned := int(GameFlow.player.inventory.get(definition.id, 0)) if GameFlow.player else 0
		var stack_limit := definition.stack_limit()
		var equipped := GameFlow.player is PlayerController and (GameFlow.player as PlayerController).is_item_equipped(definition.id)
		var equipment_suffix := "  ·  equipped" if equipped else ""
		var price := maxi(1, int(entry.get("price", definition.value)))
		var stock := maxi(0, int(entry.get("stock", 0)))
		var label := _label("%s  ·  %d crowns  ·  stock %d  ·  owned %d/%d%s" % [definition.display_name, price, stock, owned, stack_limit, equipment_suffix], 14, INK)
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var buy := _button("Buy")
		buy.custom_minimum_size = Vector2(84, 38)
		buy.disabled = stock <= 0 or owned >= stack_limit
		if owned >= stack_limit:
			buy.text = "Full"
		buy.set_meta("shop_focus_key", "buy:%d" % index)
		buy.pressed.connect(_buy_shop_item.bind(index))
		row.add_child(buy)
		_shop_buttons.append(buy)
		var sell := _button("Sell & unequip" if equipped and owned == 1 else "Sell")
		sell.custom_minimum_size = Vector2(132 if equipped and owned == 1 else 84, 38)
		sell.disabled = definition.category == "quest" or owned <= 0
		sell.set_meta("shop_focus_key", "sell:%d" % index)
		sell.pressed.connect(_sell_shop_item.bind(index))
		row.add_child(sell)
		_shop_buttons.append(sell)
		_shop_rows.add_child(row)
	if not preferred_focus_key.is_empty():
		_focus_shop.call_deferred(preferred_focus_key)

func _ensure_sellable_inventory_rows() -> void:
	if GameFlow.player == null:
		return
	var listed: Dictionary = {}
	for entry in _shop_stock:
		listed[str(entry.get("id", ""))] = true
	for inventory_id in GameFlow.player.inventory:
		var item_id := str(inventory_id)
		var definition := GameFlow.item_definition(item_id)
		if definition == null or definition.category == "quest" or listed.has(item_id):
			continue
		# A merchant may buy any ordinary possession. Once sold, that item becomes
		# real vendor stock and remains available after closing or saving the market.
		_shop_stock.append({"id": item_id, "price": maxi(1, definition.value), "stock": 0})
		listed[item_id] = true

func _buy_shop_item(index: int) -> void:
	if GameFlow.player == null or index < 0 or index >= _shop_stock.size():
		return
	var focus_key := _focused_shop_key()
	var entry := _shop_stock[index]
	var item_id := str(entry.get("id", ""))
	var definition := GameFlow.item_definition(item_id)
	if definition == null:
		_on_notice("That item cannot be traded.")
		return
	# Saved stock is validated before restore, but keep the transaction itself
	# fail-closed so direct test/debug state can never turn a negative price into
	# a player gold credit.
	var price := maxi(1, int(entry.get("price", 0)))
	var stock := maxi(0, int(entry.get("stock", 0)))
	if stock <= 0:
		_on_notice("That item is sold out.")
		return
	if GameFlow.player.gold < price:
		_on_notice("You do not have enough crowns.")
		return
	if int(GameFlow.player.inventory.get(item_id, 0)) >= definition.stack_limit():
		_on_notice("%s is already at its stack limit (%d)." % [definition.display_name, definition.stack_limit()])
		return
	var accepted = GameFlow.player.add_item(item_id, 1)
	if accepted is int and int(accepted) != 1:
		return
	GameFlow.player.gold -= price
	entry["stock"] = stock - 1
	_shop_stock[index] = entry
	refresh_inventory()
	_render_shop(focus_key)

func _sell_shop_item(index: int) -> void:
	if GameFlow.player == null or index < 0 or index >= _shop_stock.size():
		return
	var focus_key := _focused_shop_key()
	var entry := _shop_stock[index]
	var item_id := str(entry.get("id", ""))
	var definition := GameFlow.item_definition(item_id)
	if definition == null or definition.category == "quest":
		_on_notice("That item cannot be sold.")
		return
	var owned := int(GameFlow.player.inventory.get(item_id, 0))
	if owned <= 0:
		_on_notice("You do not own that item.")
		return
	var was_equipped := GameFlow.player is PlayerController and (GameFlow.player as PlayerController).is_item_equipped(item_id)
	if GameFlow.player is PlayerController:
		if not (GameFlow.player as PlayerController).remove_item(item_id, 1, true):
			_on_notice("Unequip %s before selling it." % definition.display_name)
			return
	else:
		GameFlow.player.inventory[item_id] = owned - 1
		if owned == 1:
			GameFlow.player.inventory.erase(item_id)
	GameFlow.player.gold += maxi(1, int(entry.get("price", 0)) / 2)
	entry["stock"] = int(entry.get("stock", 0)) + 1
	_shop_stock[index] = entry
	refresh_inventory()
	_render_shop(focus_key)
	if was_equipped:
		_on_notice("Unequipped and sold %s." % definition.display_name)

func _resolve_choice(index: int) -> void:
	if index >= _choice_values.size():
		return
	var value := _choice_values[index]
	_clear_focus_within(_choice_panel)
	_choice_panel.visible = false
	QuestService.choose_outcome(value)
	_end_modal("choice")

func _on_notice(value: String) -> void:
	_notice.text = value
	_notice.modulate.a = 1.0
	if _notice_tween and _notice_tween.is_running():
		_notice_tween.kill()
	_notice_tween = create_tween()
	_notice_tween.tween_interval(2.6)
	_notice_tween.tween_property(_notice, "modulate:a", 0.0, 0.8)

func _on_pause(value: bool) -> void:
	if value:
		_focus_before_pause = _capture_focus()
	else:
		_controls_panel.visible = false
		_cancel_binding_capture()
	_pause_panel.visible = value
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if value else Input.MOUSE_MODE_CAPTURED
	if value:
		_focus_first_pause_button.call_deferred()
	else:
		_clear_focus_within(_pause_panel)
		_restore_focus.call_deferred(_focus_before_pause)
		_focus_before_pause = null

func _open_controls_settings() -> void:
	_cancel_binding_capture()
	_pause_panel.visible = false
	_controls_panel.visible = true
	_refresh_binding_buttons()
	_focus_first_binding.call_deferred()

func _close_controls_settings() -> void:
	_cancel_binding_capture()
	_controls_panel.visible = false
	_pause_panel.visible = true
	if is_instance_valid(_controls_button):
		_controls_button.grab_focus.call_deferred()

func _focus_first_binding() -> void:
	var first_key := _binding_key(StringName(CONTROL_BINDINGS[0]["action"]), "keyboard")
	var button := _binding_buttons.get(first_key) as Button
	if is_instance_valid(button):
		button.grab_focus()

func _begin_binding_capture(action: StringName, kind: String, button: Button) -> void:
	_cancel_binding_capture()
	_binding_pending_action = action
	_binding_pending_kind = kind
	_binding_pending_button = button
	button.text = "Press input…"
	button.release_focus()

func _cancel_binding_capture() -> void:
	_binding_pending_action = &""
	_binding_pending_kind = ""
	_binding_pending_button = null
	_refresh_binding_buttons()

func _refresh_binding_buttons() -> void:
	for entry in CONTROL_BINDINGS:
		var action := StringName(entry["action"])
		for kind in ["keyboard", "gamepad"]:
			var button := _binding_buttons.get(_binding_key(action, kind)) as Button
			if is_instance_valid(button):
				button.text = AudioService.binding_label(action, kind)
	_refresh_controls()

func _restore_default_bindings() -> void:
	AudioService.restore_default_bindings()
	_refresh_binding_buttons()
	_on_notice("Default controls restored.")

func _binding_key(action: StringName, kind: String) -> String:
	return "%s:%s" % [str(action), kind]

func _control_label(action: StringName) -> String:
	for entry in CONTROL_BINDINGS:
		if StringName(entry["action"]) == action:
			return str(entry["label"])
	return str(action).replace("_", " ").capitalize()

func _close_reference_panels() -> void:
	_journal_panel.visible = false
	_inventory_panel.visible = false

func _focus_first_pause_button() -> void:
	for button in _pause_buttons:
		if is_instance_valid(button) and button.visible and not button.disabled:
			button.grab_focus()
			return

func _focus_first_choice() -> void:
	for button in _choice_buttons:
		if is_instance_valid(button) and button.visible and not button.disabled:
			button.grab_focus()
			return

func _focus_shop(preferred_key: String) -> void:
	if not _shop_panel.visible:
		return
	if not preferred_key.is_empty():
		for button in _shop_buttons:
			if is_instance_valid(button) and not button.disabled and str(button.get_meta("shop_focus_key", "")) == preferred_key:
				button.grab_focus()
				return
	for button in _shop_buttons:
		if is_instance_valid(button) and button.visible and not button.disabled:
			button.grab_focus()
			return
	if is_instance_valid(_shop_close_button):
		_shop_close_button.grab_focus()

func _focused_shop_key() -> String:
	var focus_owner := get_viewport().gui_get_focus_owner()
	if focus_owner and _shop_panel.is_ancestor_of(focus_owner):
		return str(focus_owner.get_meta("shop_focus_key", ""))
	return ""

func _capture_focus() -> WeakRef:
	var focus_owner := get_viewport().gui_get_focus_owner()
	return weakref(focus_owner) if focus_owner else null

func _clear_focus_within(surface: Control) -> void:
	var focus_owner := get_viewport().gui_get_focus_owner()
	if focus_owner and (focus_owner == surface or surface.is_ancestor_of(focus_owner)):
		focus_owner.release_focus()

func _restore_focus(reference: WeakRef) -> void:
	if reference == null:
		return
	var candidate = reference.get_ref()
	if candidate is Control and is_instance_valid(candidate) and candidate.is_visible_in_tree() and candidate.focus_mode != Control.FOCUS_NONE:
		candidate.grab_focus()

func _on_quest_updated(_stage: int, objective: String) -> void:
	if is_instance_valid(_objective):
		_objective.text = objective if GameFlow.rules.quests_enabled else "Free Roam · Live peacefully in Kingsmead"
	var stages_label := _journal_panel.get_node("VBox/StagesScroll/Stages") as Label
	if not GameFlow.rules.quests_enabled:
		_journal_quest_title.text = "A Peaceful Chronicle"
		_journal_quest_copy.text = "Free Roam carries no quest pressure, hostile encounters, or required outcome. Kingsmead and its countryside remain yours to explore."
		stages_label.text = "No tracked quest. Explore, trade, gather, ride, visit every interior, and follow village life through the changing day at your own pace."
		return
	_journal_quest_title.text = "A Bell for Dawn"
	_journal_quest_copy.text = "A Kingsmead supply cart vanished on the northern road. Ask questions, read the land, recover what was taken, and decide whether justice means mercy or punishment."
	var lines: Array[String] = []
	for index in range(QuestService.definition.stages.size()):
		var mark := "✓" if index < QuestService.stage or QuestService.completed else ("◆" if index == QuestService.stage and QuestService.active else "·")
		lines.append("%s  %s" % [mark, QuestService.definition.stages[index]])
	stages_label.text = "\n\n".join(lines)

func _on_quest_completed(outcome: String) -> void:
	if GameFlow.player is PlayerController:
		if outcome == "Mercy":
			GameFlow.player.gold += 12
			GameFlow.player.add_item("kingsmead_favour", 1)
		else:
			GameFlow.player.gold += 35
			GameFlow.player.add_item("royal_writ", 1)
		refresh_inventory()
	_on_notice("A Bell for Dawn completed · %s" % outcome)
	_on_quest_updated(QuestService.stage, QuestService.objective())

func _on_time_changed(hour: float) -> void:
	var total_minutes := int(hour * 60.0)
	_clock.text = "DAY %d   %02d:%02d   %s" % [WorldClock.day, total_minutes / 60, total_minutes % 60, WorldClock.weather.to_upper()]

func _on_weather_changed(_value: String) -> void:
	_on_time_changed(WorldClock.hour)

func _on_mounted(value: bool, mount_name: String) -> void:
	_mount_panel.visible = value
	_mount_panel.position = Vector2(28, -174 if GameFlow.active_mode == ModeRules.GameMode.ADVENTURE else -82)
	if value and GameFlow.player and GameFlow.player.mounted_horse:
		var horse: HorseController = GameFlow.player.mounted_horse
		if not horse.stamina_changed.is_connected(_on_mount_stamina):
			horse.stamina_changed.connect(_on_mount_stamina)
		if not horse.gait_changed.is_connected(_on_mount_gait_changed):
			horse.gait_changed.connect(_on_mount_gait_changed)
		_on_mount_stamina(horse.stamina, horse.definition.max_stamina)
	_refresh_controls()
	_on_notice("Mounted %s" % mount_name if value else "Travelling on foot")

func _on_mount_stamina(value: float, maximum: float) -> void:
	_mount_fill.size.x = METER_WIDTH * clampf(value / maximum, 0.0, 1.0)

func _on_mount_gait_changed(_gait_name: String) -> void:
	_refresh_controls()

func _update_mode() -> void:
	var adventure := GameFlow.active_mode == ModeRules.GameMode.ADVENTURE
	_mode.text = "ADVENTURE" if adventure else "FREE ROAM"
	_objective_panel.visible = adventure
	_update_vitals_visibility()
	_on_quest_updated(QuestService.stage, QuestService.objective())
	_refresh_controls()
	_update_compass()

static func vitals_should_be_visible(adventure: bool, combat_posture: bool, recent_damage: bool, active_hostile: bool) -> bool:
	return adventure and (combat_posture or recent_damage or active_hostile)

func _update_vitals_visibility() -> void:
	if _vitals_panel == null:
		return
	var adventure := GameFlow.active_mode == ModeRules.GameMode.ADVENTURE
	var player := _bound_player
	if not is_instance_valid(player) and GameFlow.player is PlayerController:
		player = GameFlow.player as PlayerController
	var combat_posture := is_instance_valid(player) and player.combat_posture_active()
	var active_hostile := is_instance_valid(player) and _has_nearby_active_hostile(player)
	_vitals_panel.visible = vitals_should_be_visible(adventure,combat_posture,_recent_damage_remaining > 0.0,active_hostile)

func _has_nearby_active_hostile(player: PlayerController) -> bool:
	for candidate in get_tree().get_nodes_in_group("damageable"):
		if candidate is not BanditController or not is_instance_valid(candidate):
			continue
		var bandit := candidate as BanditController
		if bandit.state not in [BanditController.State.INVESTIGATE,BanditController.State.CHASE,BanditController.State.ATTACK]:
			continue
		if player.global_position.distance_to(bandit.global_position) <= HOSTILE_VITALS_DISTANCE:
			return true
	return false

func _update_compass() -> void:
	if _compass_panel == null:
		return
	var player := GameFlow.player as Node3D
	_compass_panel.visible = AudioService.compass_enabled and is_instance_valid(player) and not get_tree().paused
	if not _compass_panel.visible:
		return
	var yaw := float(player.get("yaw")) if player is PlayerController else player.rotation.y
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var heading := compass_heading_degrees(forward)
	_compass_heading.text = "%s  %03d°" % [compass_cardinal(heading), roundi(heading) % 360]
	# When steel is drawn, keep only a small orientation readout. This preserves
	# the combat sightline while the full objective bearing returns on sheathing.
	if player is PlayerController and (player as PlayerController).weapon_drawn:
		_compass_target.text = ""
		return
	var target := _find_objective_target(player)
	if target == null:
		_compass_target.text = ""
		return
	var offset := target.global_position - player.global_position
	offset.y = 0.0
	if offset.length_squared() < 0.01:
		_compass_target.text = "◆  HERE"
		return
	var target_heading := compass_heading_degrees(offset.normalized())
	var relative := compass_relative_degrees(heading, target_heading)
	var marker := "◆" if absf(relative) <= 8.0 else ("▶" if relative > 0.0 else "◀")
	_compass_target.text = "%s  OBJECTIVE  %dm" % [marker, roundi(offset.length())]

func _find_objective_target(player: Node3D) -> Node3D:
	if GameFlow.active_mode != ModeRules.GameMode.ADVENTURE or QuestService.completed:
		return null
	var required := QuestService.required_flags_for_stage(QuestService.stage)
	var nearest: Node3D = null
	var nearest_distance := INF
	for candidate in get_tree().get_nodes_in_group("interactable"):
		if candidate is not Node3D:
			continue
		var relevant := false
		if candidate is QuestInteractable:
			var quest_object := candidate as QuestInteractable
			relevant = quest_object.enabled and quest_object.quest_flag in required and not bool(QuestService.flags.get(quest_object.quest_flag, false))
		elif candidate is NPCController:
			var npc := candidate as NPCController
			var npc_flag := QuestService.npc_flag_for_stage(npc.npc_id)
			relevant = not npc_flag.is_empty() or (QuestService.active and QuestService.stage == QuestService.OUTCOME_STAGE and npc.npc_id == "maud")
		if not relevant:
			continue
		var distance := player.global_position.distance_squared_to((candidate as Node3D).global_position)
		if distance < nearest_distance:
			nearest_distance = distance
			nearest = candidate as Node3D
	return nearest

static func compass_heading_degrees(forward: Vector3) -> float:
	var horizontal := Vector2(forward.x, forward.z)
	if horizontal.length_squared() <= 0.000001:
		return 0.0
	horizontal = horizontal.normalized()
	return wrapf(rad_to_deg(atan2(horizontal.x, -horizontal.y)), 0.0, 360.0)

static func compass_relative_degrees(heading: float, target_heading: float) -> float:
	return wrapf(target_heading - heading, -180.0, 180.0)

static func compass_cardinal(heading: float) -> String:
	var cardinals := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	return cardinals[int(floor((wrapf(heading, 0.0, 360.0) + 22.5) / 45.0)) % cardinals.size()]

func _refresh_controls() -> void:
	if _controls == null:
		return
	var forward := AudioService.binding_label(&"move_forward", "keyboard")
	var left := AudioService.binding_label(&"move_left", "keyboard")
	var back := AudioService.binding_label(&"move_back", "keyboard")
	var right := AudioService.binding_label(&"move_right", "keyboard")
	var movement := "%s/%s/%s/%s" % [forward, left, back, right]
	var sprint := AudioService.binding_label(&"sprint", "keyboard")
	var crouch := AudioService.binding_label(&"crouch", "keyboard")
	var interact := AudioService.binding_label(&"interact", "keyboard")
	var whistle := AudioService.binding_label(&"whistle", "keyboard")
	if GameFlow.player is PlayerController and GameFlow.player.mounted_horse:
		var horse: HorseController = GameFlow.player.mounted_horse
		_controls.text = "%s Ride   %s Faster   %s Slower   %s Dismount   Gait: %s" % [movement, sprint, crouch, interact, HorseController.gait_name(horse.selected_gait)]
		return
	var adventure := GameFlow.active_mode == ModeRules.GameMode.ADVENTURE
	if not adventure:
		_controls.text = "%s Move   %s Sprint   %s Crouch   %s Interact / Mount   %s Horse   %s Journal   %s Inventory" % [movement, sprint, crouch, interact, whistle, AudioService.binding_label(&"journal", "keyboard"), AudioService.binding_label(&"inventory", "keyboard")]
		return
	var player: PlayerController = null
	if GameFlow.player is PlayerController:
		player = GameFlow.player as PlayerController
	var common := "%s Move   %s Sprint   %s Crouch   %s Interact   %s Horse" % [movement, sprint, crouch, interact, whistle]
	if player == null or not player.has_equipped_weapon():
		_controls.text = "%s   Combat unavailable · no owned sword equipped" % common
		return
	var draw := AudioService.binding_label(&"draw_weapon", "keyboard")
	var heavy := AudioService.binding_label(&"heavy_attack", "keyboard")
	if player.has_equipped_shield():
		_controls.text = "%s   %s Draw   LMB Attack   RMB Block   %s Heavy" % [common, draw, heavy]
	else:
		_controls.text = "%s   %s Draw   LMB Attack   %s Heavy   Block unavailable · no shield equipped" % [common, draw, heavy]

func _toggle_quality_preset() -> void:
	_quality_preset = "Performance" if _quality_preset == "Quality" else "Quality"
	var viewport := get_viewport()
	if _quality_preset == "Quality":
		viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		viewport.scaling_3d_scale = 1.0
		viewport.msaa_3d = Viewport.MSAA_DISABLED
		viewport.use_taa = true
	else:
		viewport.scaling_3d_mode = Viewport.SCALING_3D_MODE_METALFX_SPATIAL
		viewport.scaling_3d_scale = 0.72
		viewport.msaa_3d = Viewport.MSAA_DISABLED
		viewport.use_taa = false
	var world := get_tree().get_first_node_in_group("aldoria_world")
	if world and world.has_method("apply_graphics_preset"):
		world.apply_graphics_preset(_quality_preset)
	_quality_button.text = "Preset: %s" % _quality_preset
	_on_notice("%s preset applied." % _quality_preset)

func _cycle_master_audio() -> void:
	AudioService.cycle_master_level()
	_audio_button.text = "Master Audio: %s" % AudioService.master_label()
	_on_notice("Master audio %s." % AudioService.master_label())

func _cycle_camera_sensitivity() -> void:
	AudioService.cycle_camera_sensitivity()
	_sensitivity_button.text = "Camera Sensitivity: %s" % AudioService.sensitivity_label()
	_on_notice("Camera sensitivity %s." % AudioService.sensitivity_label())

func _cycle_resolution() -> void:
	AudioService.cycle_resolution()
	_resolution_button.text = "Resolution: %s" % AudioService.resolution_label()
	_on_notice("Window resolution %s." % AudioService.resolution_label())

func _toggle_fullscreen() -> void:
	AudioService.toggle_fullscreen()
	_fullscreen_button.text = "Fullscreen: %s" % ("On" if AudioService.fullscreen else "Off")
	_on_notice("Fullscreen %s." % ("enabled" if AudioService.fullscreen else "disabled"))

func _toggle_compass() -> void:
	AudioService.toggle_compass()
	_on_notice("Compass %s." % ("enabled" if AudioService.compass_enabled else "hidden"))

func _on_settings_changed() -> void:
	if is_instance_valid(_compass_button):
		_compass_button.text = "Compass: %s" % ("On" if AudioService.compass_enabled else "Off")
	_refresh_binding_buttons()
	_update_compass()

func _panel(position: Vector2, size: Vector2) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.position = position
	panel.size = size
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL
	style.border_color = Color(0.55, 0.42, 0.26, 0.92)
	style.set_border_width_all(1)
	style.corner_radius_top_left = 5
	style.corner_radius_top_right = 5
	style.corner_radius_bottom_left = 5
	style.corner_radius_bottom_right = 5
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 15
	style.content_margin_bottom = 15
	panel.add_theme_stylebox_override("panel", style)
	return panel

func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label

func _button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(300, 48)
	button.add_theme_font_size_override("font_size", 16)
	return button

func _meter(parent: Control, color: Color) -> ColorRect:
	var background := ColorRect.new()
	background.color = Color(0.12, 0.105, 0.08, 1)
	background.custom_minimum_size = Vector2(METER_WIDTH, 8)
	parent.add_child(background)
	var fill := ColorRect.new()
	fill.color = color
	fill.size = Vector2(METER_WIDTH, 8)
	background.add_child(fill)
	return fill
