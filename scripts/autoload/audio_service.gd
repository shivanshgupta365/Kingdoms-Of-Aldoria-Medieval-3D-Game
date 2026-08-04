extends Node

signal settings_changed

const SETTINGS_PATH := "user://aldoria_settings.cfg"
const MASTER_LEVELS: Array[float] = [1.0, 0.7, 0.4, 0.0]
const SENSITIVITY_LEVELS: Array[float] = [0.7, 1.0, 1.35, 1.7]
const WINDOW_SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1600, 900), Vector2i(1920, 1080)]
const SAMPLE_RATE := 22050
const BINDING_KINDS: Array[String] = ["keyboard", "gamepad"]
const CONFIGURABLE_ACTIONS: Array[StringName] = [
	&"move_forward", &"move_back", &"move_left", &"move_right", &"sprint", &"crouch",
	&"jump", &"dodge", &"interact", &"draw_weapon", &"light_attack", &"heavy_attack",
	&"block", &"whistle", &"journal", &"inventory",
]

var master_level := 1.0
var camera_sensitivity := 1.0
var window_size := Vector2i(1280, 720)
var fullscreen := false
var compass_enabled := true
var settings_path := SETTINGS_PATH
var _players: Array[AudioStreamPlayer] = []
var _next_player := 0
var _step_streams: Dictionary = {}
var _step_variant := 0
var _default_bindings: Dictionary = {}

func _ready() -> void:
	_capture_default_bindings()
	_load_settings()
	for index in 8:
		var player := AudioStreamPlayer.new()
		player.name = "Procedural one-shot %02d" % index
		player.bus = &"Master"
		add_child(player)
		_players.append(player)
	for surface in ["grass", "mud", "stone", "wood"]:
		_step_streams[surface] = [_build_footstep(surface, 0), _build_footstep(surface, 1)]
	_apply_master_level()
	_apply_display_settings()

func play_footstep(surface: String, intensity := 1.0) -> void:
	if _players.is_empty() or master_level <= 0.0:
		return
	var key := surface if _step_streams.has(surface) else "grass"
	var variants: Array = _step_streams[key]
	var player := _players[_next_player % _players.size()]
	_next_player += 1
	_step_variant += 1
	player.stream = variants[_step_variant % variants.size()]
	player.volume_db = linear_to_db(clampf(0.34 * intensity, 0.01, 1.0))
	player.pitch_scale = 0.94 + float((_step_variant * 17) % 13) * 0.01
	player.play()

func cycle_master_level() -> float:
	var index := _closest_index(MASTER_LEVELS, master_level)
	master_level = MASTER_LEVELS[(index + 1) % MASTER_LEVELS.size()]
	_apply_master_level()
	_save_settings()
	settings_changed.emit()
	return master_level

func cycle_camera_sensitivity() -> float:
	var index := _closest_index(SENSITIVITY_LEVELS, camera_sensitivity)
	camera_sensitivity = SENSITIVITY_LEVELS[(index + 1) % SENSITIVITY_LEVELS.size()]
	_save_settings()
	settings_changed.emit()
	return camera_sensitivity

func cycle_resolution() -> Vector2i:
	var index := WINDOW_SIZES.find(window_size)
	window_size = WINDOW_SIZES[(index + 1) % WINDOW_SIZES.size()]
	_apply_display_settings()
	_save_settings()
	settings_changed.emit()
	return window_size

func toggle_fullscreen() -> bool:
	fullscreen = not fullscreen
	_apply_display_settings()
	_save_settings()
	settings_changed.emit()
	return fullscreen

func toggle_compass() -> bool:
	compass_enabled = not compass_enabled
	_save_settings()
	settings_changed.emit()
	return compass_enabled

func binding_event(action: StringName, kind: String) -> InputEvent:
	for event in InputMap.action_get_events(action):
		if _event_kind(event) == kind:
			return event
	return null

func binding_label(action: StringName, kind: String) -> String:
	var event := binding_event(action, kind)
	if event == null:
		return "Unbound"
	if event is InputEventKey:
		var key_event := event as InputEventKey
		var code := key_event.physical_keycode if key_event.physical_keycode != KEY_NONE else key_event.keycode
		return OS.get_keycode_string(code).replace(" (Physical)", "")
	if event is InputEventJoypadButton:
		return _joy_button_label((event as InputEventJoypadButton).button_index)
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		return "%s %s" % [_joy_axis_label(motion.axis), "+" if motion.axis_value > 0.0 else "−"]
	return event.as_text()

func rebind_action(action: StringName, kind: String, event: InputEvent, persist := true) -> bool:
	if kind not in BINDING_KINDS or not InputMap.has_action(action) or _event_kind(event) != kind:
		return false
	var normalized := _normalized_binding_event(event)
	if normalized == null:
		return false
	# A physical control should perform one configurable action. Remove an exact
	# conflict from another action so a remap never triggers two gameplay verbs.
	for other_action in CONFIGURABLE_ACTIONS:
		if not InputMap.has_action(other_action):
			continue
		if other_action == action:
			continue
		for existing in InputMap.action_get_events(other_action):
			if _event_kind(existing) == kind and _events_match(existing, normalized):
				InputMap.action_erase_event(other_action, existing)
	_replace_binding(action, kind, normalized)
	if persist:
		_save_settings()
	settings_changed.emit()
	return true

func restore_default_bindings(persist := true) -> void:
	for action in _default_bindings:
		for kind in BINDING_KINDS:
			var serialized: Dictionary = _default_bindings[action].get(kind, {})
			_replace_binding(StringName(action), kind, _event_from_dictionary(serialized))
	if persist:
		_save_settings()
	settings_changed.emit()

func master_label() -> String:
	return "Muted" if master_level <= 0.0 else "%d%%" % roundi(master_level * 100.0)

func sensitivity_label() -> String:
	return "%d%%" % roundi(camera_sensitivity * 100.0)

func resolution_label() -> String:
	return "%d × %d" % [window_size.x, window_size.y]

func _closest_index(values: Array[float], value: float) -> int:
	var best := 0
	var distance := INF
	for index in values.size():
		var candidate := absf(values[index] - value)
		if candidate < distance:
			distance = candidate
			best = index
	return best

func _apply_master_level() -> void:
	var bus := AudioServer.get_bus_index(&"Master")
	if bus < 0:
		return
	AudioServer.set_bus_mute(bus, master_level <= 0.0)
	AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(master_level, 0.001)))

func _load_settings(path: String = "") -> void:
	var effective_path := settings_path if path.is_empty() else path
	var config := ConfigFile.new()
	if config.load(effective_path) != OK:
		return
	master_level = clampf(float(config.get_value("audio", "master", 1.0)), 0.0, 1.0)
	camera_sensitivity = clampf(float(config.get_value("controls", "camera_sensitivity", 1.0)), 0.5, 2.0)
	window_size = Vector2i(
		int(config.get_value("display", "width", 1280)),
		int(config.get_value("display", "height", 720))
	)
	if window_size not in WINDOW_SIZES:
		window_size = Vector2i(1280, 720)
	fullscreen = bool(config.get_value("display", "fullscreen", false))
	compass_enabled = bool(config.get_value("hud", "compass_enabled", true))
	_load_bindings(config)

func _save_settings(path: String = "") -> void:
	var effective_path := settings_path if path.is_empty() else path
	var config := ConfigFile.new()
	config.set_value("audio", "master", master_level)
	config.set_value("controls", "camera_sensitivity", camera_sensitivity)
	config.set_value("display", "width", window_size.x)
	config.set_value("display", "height", window_size.y)
	config.set_value("display", "fullscreen", fullscreen)
	config.set_value("hud", "compass_enabled", compass_enabled)
	for action in InputMap.get_actions():
		for kind in BINDING_KINDS:
			var event := binding_event(action, kind)
			# Persist the slot itself, including an explicit empty dictionary. Without
			# this, rebinding a key away from another action only survives until the
			# next launch, when project.godot silently restores that displaced default.
			config.set_value("bindings", _binding_key(action, kind), _event_to_dictionary(event) if event else {})
	var temporary := effective_path + ".tmp"
	if config.save(temporary) == OK:
		var temporary_absolute := ProjectSettings.globalize_path(temporary)
		var settings_absolute := ProjectSettings.globalize_path(effective_path)
		var error := DirAccess.rename_absolute(temporary_absolute, settings_absolute)
		if error != OK and FileAccess.file_exists(effective_path):
			DirAccess.remove_absolute(settings_absolute)
			DirAccess.rename_absolute(temporary_absolute, settings_absolute)

func _capture_default_bindings() -> void:
	_default_bindings.clear()
	for action in InputMap.get_actions():
		var by_kind := {}
		for kind in BINDING_KINDS:
			var event := binding_event(action, kind)
			by_kind[kind] = _event_to_dictionary(event) if event else {}
		_default_bindings[str(action)] = by_kind

func _load_bindings(config: ConfigFile) -> void:
	if not config.has_section("bindings"):
		return
	var loaded_slots: Array[Dictionary] = []
	for action in InputMap.get_actions():
		for kind in BINDING_KINDS:
			var key := _binding_key(action, kind)
			if not config.has_section_key("bindings", key):
				continue
			var serialized = config.get_value("bindings", key, {})
			if serialized is Dictionary:
				# Clear every persisted slot before re-applying occupied ones. This makes
				# explicit unbound slots authoritative over the project defaults.
				_replace_binding(action, kind, null)
				loaded_slots.append({"action": action, "kind": kind, "serialized": serialized})
	for slot in loaded_slots:
		var action := StringName(slot["action"])
		var kind := str(slot["kind"])
		var replacement := _event_from_dictionary(slot["serialized"])
		if replacement:
			_remove_configurable_conflicts(action, kind, replacement)
			_replace_binding(action, kind, replacement)

func _replace_binding(action: StringName, kind: String, replacement: InputEvent) -> void:
	if not InputMap.has_action(action):
		return
	var preserved: Array[InputEvent] = []
	for event in InputMap.action_get_events(action):
		if _event_kind(event) != kind:
			preserved.append(event)
	InputMap.action_erase_events(action)
	for event in preserved:
		InputMap.action_add_event(action, event)
	if replacement:
		InputMap.action_add_event(action, replacement)

func _remove_configurable_conflicts(action: StringName, kind: String, replacement: InputEvent) -> void:
	for other_action in CONFIGURABLE_ACTIONS:
		if other_action == action or not InputMap.has_action(other_action):
			continue
		for existing in InputMap.action_get_events(other_action):
			if _event_kind(existing) == kind and _events_match(existing, replacement):
				InputMap.action_erase_event(other_action, existing)

func _normalized_binding_event(event: InputEvent) -> InputEvent:
	if event is InputEventKey:
		var source_key := event as InputEventKey
		if source_key.physical_keycode == KEY_NONE and source_key.keycode == KEY_NONE:
			return null
		var key := InputEventKey.new()
		key.physical_keycode = source_key.physical_keycode
		key.keycode = source_key.keycode if source_key.physical_keycode == KEY_NONE else KEY_NONE
		return key
	if event is InputEventJoypadButton:
		var button := InputEventJoypadButton.new()
		button.button_index = (event as InputEventJoypadButton).button_index
		return button
	if event is InputEventJoypadMotion:
		var source_motion := event as InputEventJoypadMotion
		if absf(source_motion.axis_value) < 0.5:
			return null
		var motion := InputEventJoypadMotion.new()
		motion.axis = source_motion.axis
		motion.axis_value = 1.0 if source_motion.axis_value > 0.0 else -1.0
		return motion
	return null

func _event_kind(event: InputEvent) -> String:
	if event is InputEventKey:
		return "keyboard"
	if event is InputEventJoypadButton or event is InputEventJoypadMotion:
		return "gamepad"
	return ""

func _events_match(first: InputEvent, second: InputEvent) -> bool:
	if first == null or second == null or first.get_class() != second.get_class():
		return false
	if first is InputEventKey:
		var first_key := first as InputEventKey
		var second_key := second as InputEventKey
		return first_key.physical_keycode == second_key.physical_keycode and first_key.keycode == second_key.keycode
	if first is InputEventJoypadButton:
		return (first as InputEventJoypadButton).button_index == (second as InputEventJoypadButton).button_index
	if first is InputEventJoypadMotion:
		var first_motion := first as InputEventJoypadMotion
		var second_motion := second as InputEventJoypadMotion
		return first_motion.axis == second_motion.axis and signf(first_motion.axis_value) == signf(second_motion.axis_value)
	return false

func _event_to_dictionary(event: InputEvent) -> Dictionary:
	if event is InputEventKey:
		var key := event as InputEventKey
		return {"type":"key", "physical_keycode":int(key.physical_keycode), "keycode":int(key.keycode)}
	if event is InputEventJoypadButton:
		return {"type":"joy_button", "button_index":int((event as InputEventJoypadButton).button_index)}
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		return {"type":"joy_axis", "axis":int(motion.axis), "axis_value":1.0 if motion.axis_value > 0.0 else -1.0}
	return {}

func _event_from_dictionary(data: Dictionary) -> InputEvent:
	match str(data.get("type", "")):
		"key":
			var key := InputEventKey.new()
			key.physical_keycode = int(data.get("physical_keycode", KEY_NONE))
			key.keycode = int(data.get("keycode", KEY_NONE))
			return key if key.physical_keycode != KEY_NONE or key.keycode != KEY_NONE else null
		"joy_button":
			var button := InputEventJoypadButton.new()
			button.button_index = int(data.get("button_index", JOY_BUTTON_INVALID))
			return button if button.button_index != JOY_BUTTON_INVALID else null
		"joy_axis":
			var motion := InputEventJoypadMotion.new()
			motion.axis = int(data.get("axis", JOY_AXIS_INVALID))
			motion.axis_value = 1.0 if float(data.get("axis_value", 1.0)) > 0.0 else -1.0
			return motion if motion.axis != JOY_AXIS_INVALID else null
	return null

func _binding_key(action: StringName, kind: String) -> String:
	return "%s_%s" % [str(action), kind]

func _joy_button_label(button: JoyButton) -> String:
	return str({
		JOY_BUTTON_A:"A", JOY_BUTTON_B:"B", JOY_BUTTON_X:"X", JOY_BUTTON_Y:"Y",
		JOY_BUTTON_BACK:"View", JOY_BUTTON_START:"Menu", JOY_BUTTON_LEFT_STICK:"L3",
		JOY_BUTTON_RIGHT_STICK:"R3", JOY_BUTTON_LEFT_SHOULDER:"LB", JOY_BUTTON_RIGHT_SHOULDER:"RB",
		JOY_BUTTON_DPAD_UP:"D-Pad Up", JOY_BUTTON_DPAD_DOWN:"D-Pad Down",
		JOY_BUTTON_DPAD_LEFT:"D-Pad Left", JOY_BUTTON_DPAD_RIGHT:"D-Pad Right",
	}.get(button, "Button %d" % int(button)))

func _joy_axis_label(axis: JoyAxis) -> String:
	return str({
		JOY_AXIS_LEFT_X:"Left Stick X", JOY_AXIS_LEFT_Y:"Left Stick Y",
		JOY_AXIS_RIGHT_X:"Right Stick X", JOY_AXIS_RIGHT_Y:"Right Stick Y",
		JOY_AXIS_TRIGGER_LEFT:"Left Trigger", JOY_AXIS_TRIGGER_RIGHT:"Right Trigger",
	}.get(axis, "Axis %d" % int(axis)))

func _apply_display_settings() -> void:
	if DisplayServer.get_name().to_lower().contains("headless"):
		return
	var window := get_window()
	window.mode = Window.MODE_EXCLUSIVE_FULLSCREEN if fullscreen else Window.MODE_WINDOWED
	if not fullscreen:
		window.size = window_size

func _build_footstep(surface: String, variant: int) -> AudioStreamWAV:
	var duration := 0.105 if surface == "mud" else 0.078
	var samples := int(SAMPLE_RATE * duration)
	var bytes := PackedByteArray()
	bytes.resize(samples * 2)
	var random := RandomNumberGenerator.new()
	random.seed = hash("%s-%d-aldoria" % [surface, variant])
	var tone: float = {"grass": 92.0, "mud": 68.0, "stone": 176.0, "wood": 132.0}.get(surface, 92.0)
	for index in samples:
		var t := float(index) / SAMPLE_RATE
		var envelope := pow(1.0 - float(index) / samples, 2.4)
		var noise := random.randf_range(-1.0, 1.0)
		var resonant := sin(TAU * tone * t) * (0.34 if surface in ["stone", "wood"] else 0.16)
		var grit := noise * (0.45 if surface in ["grass", "mud"] else 0.22)
		var sample := clampi(roundi((resonant + grit) * envelope * 22000.0), -32768, 32767)
		bytes.encode_s16(index * 2, sample)
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = bytes
	return stream
