extends Node

const WorldScript = preload("res://scripts/world/world_builder.gd")
const HUDScript = preload("res://scripts/ui/hud.gd")
const EnduranceDriverScript = preload("res://scripts/acceptance/endurance_driver.gd")
const PerformanceProbeScript = preload("res://scripts/acceptance/performance_probe.gd")

var _menu: CanvasLayer
var _world: WorldBuilder
var _hud: AldoriaHUD
var _endurance_driver: EnduranceDriver
var _endurance_requested := false
var _endurance_test_mode := false
var _endurance_seconds := 1800.0

func _ready() -> void:
	var args := OS.get_cmdline_args()
	for user_arg in OS.get_cmdline_user_args():
		if user_arg not in args:
			args.append(user_arg)
	if "--aldoria-performance-probe" in args:
		var performance_probe := PerformanceProbeScript.new()
		performance_probe.name = "ExactExportPerformanceProbe"
		add_child(performance_probe)
		return
	_endurance_requested = "--aldoria-endurance" in args and "--autostart=adventure" in args
	for argument in args:
		if argument.begins_with("--aldoria-endurance-seconds="):
			_endurance_seconds = maxf(1800.0, float(argument.get_slice("=", 1)))
		elif argument.begins_with("--aldoria-endurance-test-seconds=") and DisplayServer.get_name() == "headless":
			_endurance_test_mode = true
			_endurance_seconds = maxf(8.0, float(argument.get_slice("=", 1)))
	if "--autostart=adventure" in args:
		_start_mode.call_deferred(ModeRules.GameMode.ADVENTURE, false)
	elif "--autostart=free_roam" in args:
		_start_mode.call_deferred(ModeRules.GameMode.FREE_ROAM, false)
	else:
		_show_main_menu()

func _show_main_menu() -> void:
	if _endurance_driver:
		_endurance_driver.queue_free()
		_endurance_driver = null
	if _world:
		_world.queue_free()
		_world = null
	if _hud:
		_hud.queue_free()
		_hud = null
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_menu = CanvasLayer.new()
	_menu.name = "MainMenu"
	add_child(_menu)
	var background := ColorRect.new()
	background.color = Color("0b0d0c")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_menu.add_child(background)
	var veil := ColorRect.new()
	veil.color = Color(0.05, 0.035, 0.022, 0.62)
	veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_menu.add_child(veil)
	var box := VBoxContainer.new()
	box.position = Vector2(118, 160)
	box.size = Vector2(640, 760)
	box.add_theme_constant_override("separation", 18)
	_menu.add_child(box)
	var eyebrow := _menu_label("A REALISTIC MEDIEVAL ADVENTURE", 15, Color("c8a263"))
	box.add_child(eyebrow)
	var title := _menu_label("KINGDOMS\nOF ALDORIA", 58, Color("f0e5cf"))
	title.add_theme_constant_override("line_spacing", -8)
	box.add_child(title)
	var copy := _menu_label("One living region. Twelve named lives. Two ways to inhabit the same world.", 18, Color("b8ab94"))
	copy.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	copy.custom_minimum_size = Vector2(560, 70)
	box.add_child(copy)
	var adventure := _menu_button("BEGIN ADVENTURE", "Follow the missing cart, confront Alderwood's bandits, and choose what justice means.")
	adventure.pressed.connect(func(): _start_mode(ModeRules.GameMode.ADVENTURE, false))
	box.add_child(adventure)
	# Every fresh menu, including a return from gameplay, restores a deterministic
	# keyboard/gamepad focus target instead of requiring the first mouse click.
	adventure.grab_focus.call_deferred()
	if SaveService.has_save(ModeRules.GameMode.ADVENTURE):
		var continue_adventure := _menu_button("CONTINUE ADVENTURE", "Resume the separate Adventure chronicle.")
		continue_adventure.pressed.connect(func(): _start_mode(ModeRules.GameMode.ADVENTURE, true))
		box.add_child(continue_adventure)
	var roam := _menu_button("ENTER FREE ROAM", "A peaceful world of riding, routines, trade, weather, and exploration.")
	roam.pressed.connect(func(): _start_mode(ModeRules.GameMode.FREE_ROAM, false))
	box.add_child(roam)
	if SaveService.has_save(ModeRules.GameMode.FREE_ROAM):
		var continue_roam := _menu_button("CONTINUE FREE ROAM", "Resume the separate peaceful chronicle.")
		continue_roam.pressed.connect(func(): _start_mode(ModeRules.GameMode.FREE_ROAM, true))
		box.add_child(continue_roam)
	var quit := _menu_button("QUIT", "Return to the desktop.")
	quit.pressed.connect(func(): get_tree().quit())
	box.add_child(quit)
	var footer := _menu_label("Godot 4.6.2 · Offline single-player · Open-license art pipeline", 12, Color("716b61"))
	footer.position = Vector2(118, -54)
	footer.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_menu.add_child(footer)

func _start_mode(mode: ModeRules.GameMode, continue_save: bool) -> void:
	if _menu:
		_menu.queue_free()
		_menu = null
	_prepare_mode_session(continue_save)
	GameFlow.start_mode(mode)
	_world = WorldScript.new()
	add_child(_world)
	_hud = HUDScript.new()
	add_child(_hud)
	_hud.save_requested.connect(_save_game)
	_hud.return_to_menu_requested.connect(_return_to_menu)
	if _endurance_requested and mode == ModeRules.GameMode.ADVENTURE:
		_endurance_driver = EnduranceDriverScript.new()
		_endurance_driver.name = "ExactExportEnduranceDriver"
		_endurance_driver.configure(_world, _endurance_seconds, _endurance_test_mode)
		add_child(_endurance_driver)
	if continue_save:
		call_deferred("_restore_mode", mode)
	elif mode == ModeRules.GameMode.ADVENTURE:
		GameFlow.show_notice("Find Steward Maud near the Kingsmead well.")
	else:
		GameFlow.show_notice("Free Roam is peaceful. The horses wait by the stable.")

func _prepare_mode_session(continue_save: bool) -> void:
	QuestService.reset()
	if not continue_save:
		# A new chronicle must not inherit the prior mode's day, hour, or rain.
		# Continue restores its own clock payload after the world is constructed.
		WorldClock.restore({"hour": 8.0, "day": 1, "weather": "clear"})

func _restore_mode(mode: ModeRules.GameMode) -> void:
	var data := SaveService.load_game(mode)
	if data.is_empty():
		GameFlow.show_notice("No valid chronicle was found. A new journey begins.")
		return
	_world.player.restore(data.get("player", {}))
	# Quest flags must exist before any one-shot clue state is reconciled. The
	# optional hook lets the world make quest progress authoritative without
	# coupling this scene controller to individual interactables.
	QuestService.restore(data.get("quest", {}))
	_world.restore(data.get("world", {}))
	if _world.has_method("reconcile_quest_objects"):
		_world.call("reconcile_quest_objects")
	WorldClock.restore(data.get("clock", {}))
	_hud.sync_restored_player_state()
	_hud.refresh_inventory()
	GameFlow.show_notice("Your journey has been restored.")

func _save_game() -> void:
	if _world == null or _world.player == null:
		return
	var payload := {
		"player": _world.player.serialize(),
		"world": _world.serialize(),
		"quest": QuestService.serialize(),
		"clock": WorldClock.serialize(),
	}
	if SaveService.save_game(payload):
		GameFlow.show_notice("Journey saved.")

func _return_to_menu() -> void:
	_save_game()
	_show_main_menu()

func _menu_label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label

func _menu_button(title: String, subtitle: String) -> Button:
	var button := Button.new()
	button.text = "%s\n%s" % [title, subtitle]
	button.custom_minimum_size = Vector2(620, 72)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.add_theme_font_size_override("font_size", 14)
	return button
