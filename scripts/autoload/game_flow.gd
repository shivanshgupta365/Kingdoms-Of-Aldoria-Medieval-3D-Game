extends Node

const ADVENTURE_MODE_DEFINITION: GameMode = preload("res://data/modes/adventure.tres")
const FREE_ROAM_MODE_DEFINITION: GameMode = preload("res://data/modes/free_roam.tres")
const ITEM_DEFINITIONS: Array[ItemDefinition] = [
	preload("res://data/items/travellers_bread.tres"),
	preload("res://data/items/hemp_rope.tres"),
	preload("res://data/items/dried_venison.tres"),
	preload("res://data/items/iron_sword.tres"),
	preload("res://data/items/round_shield.tres"),
	preload("res://data/items/feverroot.tres"),
	preload("res://data/items/bandit_token.tres"),
	preload("res://data/items/stolen_supplies.tres"),
	preload("res://data/items/kingsmead_favour.tres"),
	preload("res://data/items/royal_writ.tres"),
]

signal mode_started(mode: ModeRules.GameMode)
signal mode_ended
signal pause_changed(paused: bool)
signal player_registered(player: Node)
signal interaction_changed(prompt: String)
signal dialogue_requested(speaker: String, text: String)
signal choice_requested(speaker: String, text: String, choices: Array[String])
signal shop_requested(merchant: String, stock: Array[Dictionary])
signal notice_requested(text: String)

var active_mode: ModeRules.GameMode = ModeRules.GameMode.ADVENTURE
var mode_definition: GameMode = ADVENTURE_MODE_DEFINITION.duplicate(true) as GameMode
var rules: ModeRules = mode_definition.rules
var player: Node = null
var current_prompt := ""
var item_catalog: Dictionary = {}

func _ready() -> void:
	_ensure_input_map()
	_build_item_catalog()

func item_definition(item_id: String) -> ItemDefinition:
	return item_catalog.get(item_id) as ItemDefinition

func _build_item_catalog() -> void:
	item_catalog.clear()
	for source in ITEM_DEFINITIONS:
		var definition := source.duplicate(true) as ItemDefinition
		item_catalog[definition.id] = definition

func start_mode(mode: ModeRules.GameMode) -> void:
	active_mode = mode
	var source := FREE_ROAM_MODE_DEFINITION if mode == ModeRules.GameMode.FREE_ROAM else ADVENTURE_MODE_DEFINITION
	mode_definition = source.duplicate(true) as GameMode
	rules = mode_definition.rules
	get_tree().paused = false
	mode_started.emit(mode)

func register_player(value: Node) -> void:
	player = value
	player_registered.emit(player)

func set_prompt(value: String) -> void:
	if value == current_prompt:
		return
	current_prompt = value
	interaction_changed.emit(value)

func show_dialogue(speaker: String, text: String) -> void:
	dialogue_requested.emit(speaker, text)

func show_choice(speaker: String, text: String, choices: Array[String]) -> void:
	choice_requested.emit(speaker, text, choices)

func show_shop(merchant: String, stock: Array[Dictionary]) -> void:
	shop_requested.emit(merchant, stock)

func show_notice(text: String) -> void:
	notice_requested.emit(text)

func toggle_pause() -> void:
	get_tree().paused = not get_tree().paused
	pause_changed.emit(get_tree().paused)

func _ensure_input_map() -> void:
	_add_key("move_forward", KEY_W)
	_add_key("move_back", KEY_S)
	_add_key("move_left", KEY_A)
	_add_key("move_right", KEY_D)
	_add_key("sprint", KEY_SHIFT)
	_add_key("crouch", KEY_CTRL)
	_add_key("jump", KEY_SPACE)
	_add_key("dodge", KEY_ALT)
	_add_key("draw_weapon", KEY_X)
	_add_key("interact", KEY_E)
	_add_key("heavy_attack", KEY_Q)
	_add_key("whistle", KEY_R)
	_add_key("journal", KEY_J)
	_add_key("inventory", KEY_I)
	_add_key("pause", KEY_ESCAPE)
	_add_mouse("light_attack", MOUSE_BUTTON_LEFT)
	_add_mouse("block", MOUSE_BUTTON_RIGHT)
	_add_joy_axis("move_left", JOY_AXIS_LEFT_X, -1.0)
	_add_joy_axis("move_right", JOY_AXIS_LEFT_X, 1.0)
	_add_joy_axis("move_forward", JOY_AXIS_LEFT_Y, -1.0)
	_add_joy_axis("move_back", JOY_AXIS_LEFT_Y, 1.0)
	_add_joy_axis("camera_left", JOY_AXIS_RIGHT_X, -1.0)
	_add_joy_axis("camera_right", JOY_AXIS_RIGHT_X, 1.0)
	_add_joy_axis("camera_up", JOY_AXIS_RIGHT_Y, -1.0)
	_add_joy_axis("camera_down", JOY_AXIS_RIGHT_Y, 1.0)
	_add_joy_button("interact", JOY_BUTTON_A)
	_add_joy_button("jump", JOY_BUTTON_X)
	_add_joy_button("dodge", JOY_BUTTON_B)
	_add_joy_button("heavy_attack", JOY_BUTTON_Y)
	_add_joy_button("sprint", JOY_BUTTON_LEFT_STICK)
	_add_joy_button("crouch", JOY_BUTTON_RIGHT_STICK)
	_add_joy_button("draw_weapon", JOY_BUTTON_DPAD_RIGHT)
	_add_joy_button("whistle", JOY_BUTTON_DPAD_UP)
	_add_joy_button("journal", JOY_BUTTON_BACK)
	_add_joy_button("inventory", JOY_BUTTON_DPAD_DOWN)
	_add_joy_button("light_attack", JOY_BUTTON_RIGHT_SHOULDER)
	_add_joy_button("block", JOY_BUTTON_LEFT_SHOULDER)
	_add_joy_button("pause", JOY_BUTTON_START)

func _add_key(action: StringName, keycode: Key) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	if not InputMap.action_has_event(action, event):
		InputMap.action_add_event(action, event)

func _add_mouse(action: StringName, button: MouseButton) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	var event := InputEventMouseButton.new()
	event.button_index = button
	if not InputMap.action_has_event(action, event):
		InputMap.action_add_event(action, event)

func _add_joy_button(action: StringName, button: JoyButton) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	var event := InputEventJoypadButton.new()
	event.button_index = button
	if not InputMap.action_has_event(action, event):
		InputMap.action_add_event(action, event)

func _add_joy_axis(action: StringName, axis: JoyAxis, value: float) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.18)
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	if not InputMap.action_has_event(action, event):
		InputMap.action_add_event(action, event)
