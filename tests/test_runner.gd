extends Node

var failures: Array[String] = []
var flow: Node
var quest: Node
var save: Node

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	flow = get_tree().root.get_node("GameFlow")
	quest = get_tree().root.get_node("QuestService")
	save = get_tree().root.get_node("SaveService")
	_test_mode_rules()
	_test_hud_vitals_policy()
	_test_data_resources_and_audio_service()
	_test_gamepad_bindings()
	_test_control_settings_and_compass()
	_test_quest_transitions()
	_test_quest_duration_contract()
	_test_quest_save_schema_and_migration()
	_test_quest_journal_structure()
	_test_actual_inventory_and_combat_rules()
	await _test_door_transition_interaction()
	await _test_bandit_los_and_mounted_stealth()
	await _test_bandit_corpse_collision_and_loot()
	_test_navigation_budget_and_coverage()
	_test_player_skin_material_identity()
	_test_npc_identity_signatures()
	_test_npc_runtime_garment_finish()
	_test_schedule_and_mount()
	_test_visual_capture_pose_sampling()
	_test_clock_signal_budget()
	_test_new_session_clock_reset()
	_test_save_round_trip_migration_and_corruption()
	await _test_main_menu_gamepad_focus()
	if failures.is_empty():
		print("ALDORIA_TESTS_PASS")
		get_tree().quit(0)
	else:
		for failure in failures:
			printerr("FAIL: ", failure)
		get_tree().quit(1)

func _expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)

func _test_door_transition_interaction() -> void:
	var door := DoorController.new()
	door.name = "Concurrent NPC route door regression"
	var hinge := Node3D.new()
	hinge.name = "Hinge"
	door.add_child(hinge)
	add_child(door)
	await get_tree().process_frame

	# Deterministic form of the Forge race: the NPC opens first in the same tick,
	# then PlayerController dispatches the E interaction it acquired while closed.
	door.set_open_state(true, true)
	_expect(door.is_open and door.is_transitioning(), "NPC route door begins its authored opening transition")
	door.interact(self)
	_expect(door.is_open and door.is_transitioning(), "Same-tick player E cannot reverse an NPC door opening")

	var deadline_ms := Time.get_ticks_msec() + 2000
	while door.is_transitioning() and Time.get_ticks_msec() < deadline_ms:
		await get_tree().process_frame
	_expect(not door.is_transitioning() and door.is_open, "NPC-opened door settles fully open after the guarded interaction")
	_expect(is_equal_approx(hinge.rotation.y, deg_to_rad(door.open_angle)), "Guarded door opening reaches its authored hinge angle")

	# Transition protection must not remove normal door control. Once settled, a
	# fresh E press closes the door through the same production method.
	door.interact(self)
	_expect(not door.is_open and door.is_transitioning(), "A fresh player E closes the door normally once opening has settled")
	deadline_ms = Time.get_ticks_msec() + 2000
	while door.is_transitioning() and Time.get_ticks_msec() < deadline_ms:
		await get_tree().process_frame
	_expect(not door.is_transitioning() and not door.is_open and is_zero_approx(hinge.rotation.y), "Player-close transition settles at the closed hinge angle")
	door.queue_free()
	await get_tree().process_frame

func _npc_asset_body_size(asset: String) -> Vector3:
	var path := "res://assets/characters/%s.glb" % asset
	var scene := load(path) as PackedScene
	if scene == null:
		return Vector3.ZERO
	var instance := scene.instantiate()
	var size := Vector3.ZERO
	for candidate in instance.find_children("LOD0_*", "MeshInstance3D", true, false):
		var mesh_instance := candidate as MeshInstance3D
		if str(mesh_instance.name).to_lower().ends_with("_body") and mesh_instance.mesh:
			size = mesh_instance.mesh.get_aabb().size
			break
	instance.free()
	return size

func _test_player_skin_material_identity() -> void:
	_expect(PlayerController.is_player_skin_surface_identity("LOD0_player_00_player_body", "player_body.body"), "Player skin routing recognizes the current MPFB body surface")
	_expect(PlayerController.is_player_skin_surface_identity("LOD0_player_00_Body", ""), "Player skin routing recognizes the deterministic source-body fallback name")
	_expect(not PlayerController.is_player_skin_surface_identity("LOD0_player_05_player_body_braid01", "player_body.braid01"), "Player hair cannot receive the skin SSS override")
	_expect(not PlayerController.is_player_skin_surface_identity("LOD0_player_07_player_body_rehmanpolanski_viking_tunic", "player_body.rehmanpolanski_viking_tunic"), "Player clothing cannot receive the skin SSS override")
	_expect(not PlayerController.is_player_skin_surface_identity("LOD0_player_13_player_polyhaven_kite_shield_00_kite_shield_body", "polyhaven_kite_shield_kite_shield_body"), "Shield body naming cannot be mistaken for player skin")

func _test_npc_identity_signatures() -> void:
	_expect(NPCController.is_npc_skin_surface_identity("LOD0_villager_agnes_00_villager_agnes_body", "villager_agnes_body.body"), "NPC skin routing recognizes the terminal photographed body mesh")
	_expect(not NPCController.is_npc_skin_surface_identity("LOD0_villager_agnes_02_villager_agnes_body_eyebrow009", "villager_agnes_body.eyebrow009"), "NPC brows cannot receive the skin SSS override")
	_expect(not NPCController.is_npc_skin_surface_identity("LOD0_villager_bren_06_villager_bren_body_rehmanpolanski_viking_pants", "villager_bren_body.rehmanpolanski_viking_pants"), "NPC pants cannot receive the skin SSS override")
	_expect(not NPCController.is_npc_skin_surface_identity("LOD0_villager_osric_08_villager_osric_body_rehmanpolanski_viking_boots", "villager_osric_body.rehmanpolanski_viking_boots"), "NPC boots cannot receive the skin SSS override")
	var signatures := NPCController.identity_signatures()
	var expected_ids := ["maud", "osric", "elian", "agnes", "rowan", "tomas", "helena", "bren", "aelis", "corin", "mira", "alden"]
	_expect(NPCController.identity_signatures_are_valid(), "All 12 NPCs map one-to-one to dedicated named-resident GLBs")
	_expect(signatures.size() == expected_ids.size(), "NPC identity table covers exactly the 12 authored Kingsmead residents")
	var body_bounds: Dictionary = {}
	for id in expected_ids:
		_expect(signatures.has(id), "NPC identity signature is present for %s" % id)
		if not signatures.has(id):
			continue
		var signature: Dictionary = signatures[id]
		var asset := str(signature.get("asset", ""))
		_expect(asset == "villager_%s" % id, "NPC %s maps to its own dedicated asset identity" % id)
		var body_size := _npc_asset_body_size(asset)
		_expect(body_size.length_squared() > 0.1, "NPC dedicated GLB exposes an LOD0 body bound for %s" % id)
		var key := "%.3f|%.3f|%.3f" % [body_size.x, body_size.y, body_size.z]
		_expect(not body_bounds.has(key), "NPC %s does not collapse to the exact baked body bounds of %s" % [id, body_bounds.get(key, "another resident")])
		body_bounds[key] = id
	_expect(body_bounds.size() == 12, "All 12 residents retain distinct baked source-body dimensions")
	var fitted_capsule := NPCController.capsule_dimensions_for_body_aabb(AABB(Vector3.ZERO, Vector3(0.72, 1.84, 0.66)))
	_expect(is_equal_approx(fitted_capsule.x, 0.34) and is_equal_approx(fitted_capsule.y, 1.84), "NPC capsule fitting derives safe radius and height from each baked body")
	_expect(PlayerController.locomotion_animation_speed_scale(&"Walk", 4.2, 1.0) > 1.0, "Player walk playback follows ground speed instead of foot sliding")
	_expect(NPCController.locomotion_animation_speed_scale(&"Run", 3.8, 0.8) > 1.0, "NPC flee playback follows ground speed instead of foot sliding")

func _test_npc_runtime_garment_finish() -> void:
	_expect(NPCController.garment_finishes_are_valid(), "All 12 residents expose safe unique runtime garment finishes")
	_expect(NPCController.is_npc_tunic_surface_identity(
		"LOD0_villager_agnes_06_villager_agnes_body_rehmanpolanski_viking_tunic",
		"villager_agnes_body.rehmanpolanski_viking_tunic"
	), "NPC tunic routing recognizes the exact fitted Viking garment")
	_expect(not NPCController.is_npc_tunic_surface_identity(
		"LOD0_villager_agnes_00_villager_agnes_body",
		"villager_agnes_body.body"
	), "NPC skin can never receive the sanitized tunic material")
	_expect(not NPCController.is_npc_tunic_surface_identity(
		"LOD0_player_07_player_body_rehmanpolanski_viking_tunic",
		"player_body.rehmanpolanski_viking_tunic"
	), "Player garment remains outside the NPC-only tunic override")
	var maud := NPCController.resident_garment_finish_for("maud")
	var mira := NPCController.resident_garment_finish_for("mira")
	_expect(maud.get("base_color") != mira.get("base_color"), "Resident woven dyes remain role-distinct instead of cloned")
	var darkest := 1.0
	for y in range(96):
		for x in range(96):
			var sample := NPCController.clean_wool_pixel(maud["base_color"],x,y,int(maud["seed"]))
			darkest = minf(darkest,sample.get_luminance())
			_expect(is_equal_approx(sample.a,1.0), "Clean resident wool is fully opaque across the entire atlas")
	_expect(darkest >= 0.19, "Clean resident wool cannot reproduce corrupt black atlas regions")
	var wool := NPCController.create_clean_wool_texture(maud["base_color"],int(maud["seed"]))
	_expect(wool != null and wool.get_width() == 96 and wool.get_height() == 96, "Deterministic resident wool texture is runtime-ready")
	var corrupt_normal_image := Image.create_empty(2,2,false,Image.FORMAT_RGB8)
	corrupt_normal_image.fill(Color.BLACK)
	var corrupt_normal := ImageTexture.create_from_image(corrupt_normal_image)
	var sanitized := StandardMaterial3D.new()
	sanitized.normal_enabled = true
	sanitized.normal_texture = corrupt_normal
	NPCController.sanitize_npc_tunic_material(sanitized,wool,float(maud["roughness"]))
	_expect(not sanitized.normal_enabled and sanitized.normal_texture == null, "Solid-black resident tunic normal is disabled instead of corrupting lighting")
	_expect(sanitized.albedo_texture == wool and sanitized.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED, "Sanitized tunic keeps deterministic opaque wool albedo")
	var skin := StandardMaterial3D.new()
	skin.normal_enabled = true
	skin.normal_texture = corrupt_normal
	skin.roughness_texture = corrupt_normal
	skin.metallic_texture = corrupt_normal
	NPCController.sanitize_npc_skin_material(skin)
	_expect(not skin.normal_enabled and skin.normal_texture == null, "Solid-black resident skin normal cannot tear neck or hand lighting")
	_expect(skin.roughness_texture == null and skin.metallic_texture == null, "Invalid resident skin ORM channels are replaced by constant matte response")
	_expect(is_equal_approx(skin.roughness,0.83) and is_zero_approx(skin.metallic), "Sanitized resident skin is matte and nonmetallic")

func _test_mode_rules() -> void:
	var adventure := ModeRules.for_mode(ModeRules.GameMode.ADVENTURE)
	var roam := ModeRules.for_mode(ModeRules.GameMode.FREE_ROAM)
	_expect(adventure.combat_enabled and adventure.quests_enabled and adventure.hostile_ai_enabled, "Adventure rules enable combat, quests, and hostiles")
	_expect(roam.peaceful_world and not roam.combat_enabled and not roam.quests_enabled and not roam.hostile_ai_enabled, "Free Roam rules disable pressure and damage")
	_expect(adventure.mounts_enabled and roam.mounts_enabled, "Both modes retain mount access")
	flow.start_mode(ModeRules.GameMode.FREE_ROAM)
	quest.reset()
	quest.start()
	_expect(not quest.active, "Free Roam cannot start the Adventure quest through the real quest service")

func _test_hud_vitals_policy() -> void:
	_expect(not AldoriaHUD.vitals_should_be_visible(false,true,true,true), "Free Roam hard gate hides vitals even when every combat trigger is true")
	_expect(not AldoriaHUD.vitals_should_be_visible(true,false,false,false), "Peaceful sheathed Adventure hides vitals")
	_expect(AldoriaHUD.vitals_should_be_visible(true,true,false,false), "Combat posture reveals vitals")
	_expect(AldoriaHUD.vitals_should_be_visible(true,false,true,false), "Recent player damage reveals vitals")
	_expect(AldoriaHUD.vitals_should_be_visible(true,false,false,true), "Nearby alerted hostile reveals vitals")

func _test_data_resources_and_audio_service() -> void:
	var adventure_asset := load("res://data/modes/adventure.tres") as GameMode
	var roam_asset := load("res://data/modes/free_roam.tres") as GameMode
	var adventure_rules_asset := load("res://data/modes/adventure_rules.tres") as ModeRules
	var roam_rules_asset := load("res://data/modes/free_roam_rules.tres") as ModeRules
	var quest_asset := load("res://data/quests/bell_at_dawn.tres") as QuestDefinition
	_expect(adventure_asset != null and adventure_asset.id == &"adventure" and adventure_asset.rules == adventure_rules_asset, "Adventure GameMode loads from its authored data resource and references its ModeRules resource")
	_expect(roam_asset != null and roam_asset.id == &"free_roam" and roam_asset.rules == roam_rules_asset, "Free Roam GameMode loads from its authored data resource and references its ModeRules resource")
	_expect(quest_asset != null and quest_asset.id == "bell_at_dawn" and quest_asset.stages.size() == 13, "QuestDefinition loads the complete 13-stage Bell at Dawn chain from its authored data resource")
	flow.start_mode(ModeRules.GameMode.ADVENTURE)
	_expect(flow.mode_definition.id == adventure_asset.id and flow.rules.combat_enabled == adventure_rules_asset.combat_enabled, "Live GameFlow consumes the authored Adventure mode resources")
	flow.start_mode(ModeRules.GameMode.FREE_ROAM)
	_expect(flow.mode_definition.id == roam_asset.id and flow.rules.peaceful_world == roam_rules_asset.peaceful_world, "Live GameFlow consumes the authored Free Roam mode resources")
	_expect(quest.definition.id == quest_asset.id and quest.definition.stages == quest_asset.stages, "Live QuestService consumes the authored QuestDefinition resource")
	var expected_item_ids := [
		"travellers_bread", "hemp_rope", "dried_venison", "iron_sword",
		"round_shield", "feverroot", "bandit_token", "stolen_supplies",
		"kingsmead_favour", "royal_writ",
	]
	for item_id in expected_item_ids:
		var item_path := "res://data/items/%s.tres" % item_id
		var item_asset := load(item_path) as ItemDefinition
		_expect(item_asset != null and item_asset.id == item_id and flow.item_definition(item_id) != null, "ItemDefinition %s loads from data and is registered in live GameFlow" % item_id)
	var adventure := GameMode.create(ModeRules.GameMode.ADVENTURE)
	var roam := GameMode.create(ModeRules.GameMode.FREE_ROAM)
	_expect(adventure.id == &"adventure" and adventure.rules.combat_enabled, "GameMode resource creates an Adventure definition with combat rules")
	_expect(roam.id == &"free_roam" and roam.rules.peaceful_world and not roam.rules.quests_enabled, "GameMode resource creates a peaceful Free Roam definition")
	var source := QuestState.new()
	source.active = true
	source.stage = 3
	source.flags = {"cart_inspected": true}
	source.outcome = ""
	var restored := QuestState.new()
	restored.restore(source.serialize(), 12)
	_expect(restored.active and restored.stage == 3 and bool(restored.flags.get("cart_inspected", false)), "QuestState resource serializes and restores progression")
	var interaction := Interactable.new()
	interaction.interaction_prompt = "Open test gate"
	interaction.maximum_distance = 3.75
	interaction.one_shot = true
	var interaction_data := interaction.serialize()
	_expect(bool(interaction_data.get("enabled", false)) and is_equal_approx(float(interaction_data.get("maximum_distance", 0.0)), 3.75) and bool(interaction_data.get("one_shot", false)), "Interactable resource exposes and serializes runtime targeting defaults")
	var audio := get_tree().root.get_node_or_null("AudioService")
	_expect(audio != null and audio.has_method("play_footstep") and audio.has_method("cycle_master_level"), "AudioService autoload initializes in a headless runtime")

func _test_gamepad_bindings() -> void:
	for action in [
		&"move_left", &"move_right", &"move_forward", &"move_back",
		&"camera_left", &"camera_right", &"camera_up", &"camera_down",
		&"interact", &"jump", &"dodge", &"heavy_attack", &"sprint", &"crouch", &"draw_weapon",
		&"whistle", &"journal", &"inventory", &"light_attack", &"block", &"pause",
	]:
		var has_gamepad_event := false
		for event in InputMap.action_get_events(action):
			if event is InputEventJoypadButton or event is InputEventJoypadMotion:
				has_gamepad_event = true
				break
		_expect(has_gamepad_event, "Standard gamepad binding is missing for %s" % action)

func _test_control_settings_and_compass() -> void:
	var audio = get_tree().root.get_node("AudioService")
	var original_path := str(audio.settings_path)
	var test_path := "user://aldoria_controls_test.cfg"
	audio.settings_path = test_path
	for stale_path in [test_path, test_path + ".tmp"]:
		if FileAccess.file_exists(stale_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(stale_path))
	var original_compass := bool(audio.compass_enabled)
	var original_key: Dictionary = audio.call("_event_to_dictionary", audio.binding_event(&"move_forward", "keyboard"))
	var original_back_key: Dictionary = audio.call("_event_to_dictionary", audio.binding_event(&"move_back", "keyboard"))
	var original_pad: Dictionary = audio.call("_event_to_dictionary", audio.binding_event(&"whistle", "gamepad"))
	var key := InputEventKey.new()
	key.physical_keycode = KEY_T
	var button := InputEventJoypadButton.new()
	button.button_index = JOY_BUTTON_MISC1
	_expect(audio.rebind_action(&"move_forward", "keyboard", key, false), "Keyboard controls accept a physical-key rebind")
	_expect(audio.rebind_action(&"whistle", "gamepad", button, false), "Gamepad controls accept a button rebind")
	audio.compass_enabled = false
	audio.call("_save_settings")
	var fallback_key := InputEventKey.new()
	fallback_key.physical_keycode = KEY_W
	audio.rebind_action(&"move_forward", "keyboard", fallback_key, false)
	var fallback_button := InputEventJoypadButton.new()
	fallback_button.button_index = JOY_BUTTON_DPAD_UP
	audio.rebind_action(&"whistle", "gamepad", fallback_button, false)
	audio.compass_enabled = true
	audio.call("_load_settings")
	_expect(audio.binding_label(&"move_forward", "keyboard") == "T", "Keyboard rebind survives an atomic settings save/load")
	_expect(audio.binding_event(&"whistle", "gamepad") is InputEventJoypadButton and (audio.binding_event(&"whistle", "gamepad") as InputEventJoypadButton).button_index == JOY_BUTTON_MISC1, "Gamepad rebind survives an atomic settings save/load")
	_expect(not audio.compass_enabled, "Optional compass visibility persists with the existing settings file")
	var displaced_key: InputEvent = audio.call("_event_from_dictionary", original_back_key)
	_expect(displaced_key != null and audio.rebind_action(&"move_forward", "keyboard", displaced_key, false), "Rebinding can deliberately displace another action's keyboard slot")
	_expect(audio.binding_event(&"move_back", "keyboard") == null, "A conflicting physical key is removed from its previous action")
	audio.call("_save_settings")
	var persisted := ConfigFile.new()
	_expect(persisted.load(test_path) == OK and persisted.has_section_key("bindings", "move_back_keyboard") and persisted.get_value("bindings", "move_back_keyboard", null) is Dictionary and (persisted.get_value("bindings", "move_back_keyboard", {}) as Dictionary).is_empty(), "Settings persist a deliberately unbound keyboard slot explicitly")
	# Recreate project defaults as a fresh launch would, then load the settings.
	# The displaced action must stay unbound rather than resurrecting its default.
	audio.call("_replace_binding", &"move_forward", "keyboard", audio.call("_event_from_dictionary", original_key))
	audio.call("_replace_binding", &"move_back", "keyboard", audio.call("_event_from_dictionary", original_back_key))
	audio.call("_load_settings")
	_expect(audio.call("_events_match", audio.binding_event(&"move_forward", "keyboard"), displaced_key) and audio.binding_event(&"move_back", "keyboard") == null, "Conflict resolution and explicit unbinding survive a simulated restart")
	# Older settings files predate explicit empty slots. Loading one must still infer
	# the displaced action from the occupied custom binding and resolve the conflict.
	persisted.erase_section_key("bindings", "move_back_keyboard")
	persisted.save(test_path)
	audio.call("_replace_binding", &"move_forward", "keyboard", audio.call("_event_from_dictionary", original_key))
	audio.call("_replace_binding", &"move_back", "keyboard", audio.call("_event_from_dictionary", original_back_key))
	audio.call("_load_settings")
	_expect(audio.call("_events_match", audio.binding_event(&"move_forward", "keyboard"), displaced_key) and audio.binding_event(&"move_back", "keyboard") == null, "Legacy settings without explicit empty slots also keep displaced controls unbound")
	var hud_script: GDScript = load("res://scripts/ui/hud.gd")
	_expect(is_equal_approx(float(hud_script.compass_heading_degrees(Vector3.FORWARD)), 0.0) and hud_script.compass_cardinal(0.0) == "N", "Compass resolves Godot -Z forward as north")
	_expect(is_equal_approx(float(hud_script.compass_heading_degrees(Vector3.RIGHT)), 90.0) and hud_script.compass_cardinal(90.0) == "E", "Compass resolves east heading and cardinal correctly")
	_expect(is_equal_approx(float(hud_script.compass_relative_degrees(350.0, 10.0)), 20.0), "Compass objective bearing takes the shortest signed route across north")
	audio.call("_replace_binding", &"move_forward", "keyboard", audio.call("_event_from_dictionary", original_key))
	audio.call("_replace_binding", &"move_back", "keyboard", audio.call("_event_from_dictionary", original_back_key))
	audio.call("_replace_binding", &"whistle", "gamepad", audio.call("_event_from_dictionary", original_pad))
	audio.compass_enabled = original_compass
	audio.settings_path = original_path
	for stale_path in [test_path, test_path + ".tmp"]:
		if FileAccess.file_exists(stale_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(stale_path))

func _test_quest_transitions() -> void:
	flow.start_mode(ModeRules.GameMode.ADVENTURE)
	quest.reset()
	_expect(quest.npc_flag_for_stage("maud") == "spoke_maud", "Inactive Adventure quest exposes Maud as its only starting NPC")
	quest.start()
	_expect(quest.stage == 0 and not quest.can_recover_supplies(null), "Quest begins at Maud and cannot recover supplies early")
	quest.choose_outcome("Mercy")
	_expect(quest.active and not quest.completed and quest.stage == 0, "Outcome selection remains locked before stage 12")
	var ordered_flags: Array[String] = []
	var unique_flags: Dictionary = {}
	for stage_index in range(quest.OUTCOME_STAGE):
		var required: Array[String] = quest.required_flags_for_stage(stage_index)
		_expect(not required.is_empty(), "Every playable quest stage has at least one deterministic requirement")
		if stage_index + 1 < quest.OUTCOME_STAGE:
			var future_flags: Array[String] = quest.required_flags_for_stage(stage_index + 1)
			var future_flag := future_flags[0]
			_expect(not quest.mark(future_flag) and not bool(quest.flags.get(future_flag, false)), "Stage %d rejects out-of-order flag %s" % [stage_index, future_flag])
		if stage_index == 1:
			_expect(quest.npc_flag_for_stage("mira") == "spoke_mira" and quest.npc_dialogue_for_stage("mira").contains("blue edge-stitch"), "Mira provides the authored canvas clue during witness interviews")
			_expect(quest.npc_flag_for_stage("agnes") == "spoke_agnes" and quest.npc_flag_for_stage("alden") == "spoke_alden" and quest.npc_flag_for_stage("corin") == "spoke_corin", "The full village timeline uses the innkeeper, ferryman, and miller roles")
		if stage_index == 4:
			_expect(quest.npc_flag_for_stage("rowan") == "spoke_rowan" and quest.npc_prompt_for_stage("rowan", "Rowan").contains("interpret"), "Rowan becomes the contextual trail expert only at his authored stage")
		if stage_index == quest.RECOVERY_STAGE:
			_expect(quest.can_recover_supplies(null), "Supply recovery opens at stage 10 when the camp has no living defenders")
		if stage_index == 11:
			_expect(quest.npc_flag_for_stage("bren") == "spoke_bren_after_recovery" and quest.npc_flag_for_stage("aelis") == "spoke_aelis_after_recovery" and quest.npc_flag_for_stage("helena") == "spoke_helena_after_recovery" and quest.npc_flag_for_stage("corin") == "spoke_corin_after_recovery", "The guard, farmer, stable, healing, and milling consequences are required before judgement")
		for requirement_index in range(required.size()):
			var flag := required[requirement_index]
			ordered_flags.append(flag)
			unique_flags[flag] = true
			_expect(quest.mark(flag), "Stage %d accepts its authored flag %s" % [stage_index, flag])
			_expect(not quest.mark(flag), "Stage %d rejects duplicate progression flag %s" % [stage_index, flag])
			if requirement_index < required.size() - 1:
				_expect(quest.stage == stage_index, "Stage %d waits for every required clue or conversation" % stage_index)
		_expect(quest.stage == stage_index + 1, "Stage %d advances exactly once after its final requirement" % stage_index)
	_expect(ordered_flags.size() == 33 and unique_flags.size() == 33, "Bell at Dawn contains exactly 33 unique ordered progression flags")
	_expect(quest.stage == quest.OUTCOME_STAGE and quest.npc_prompt_for_stage("maud", "Steward Maud").contains("judgement"), "Quest reaches Maud's judgement only after the complete investigation and debrief")
	quest.choose_outcome("Unknown")
	_expect(quest.active and not quest.completed, "Quest rejects an unauthored outcome value")
	quest.choose_outcome("Mercy")
	_expect(quest.completed and quest.outcome == "Mercy", "Quest records the chosen outcome")
	quest.reset()
	quest.start()
	for stage_index in range(quest.OUTCOME_STAGE):
		for flag in quest.required_flags_for_stage(stage_index):
			quest.mark(flag)
	quest.choose_outcome("Justice")
	_expect(quest.completed and quest.outcome == "Justice", "Quest records the Justice branch independently")

func _test_quest_save_schema_and_migration() -> void:
	flow.start_mode(ModeRules.GameMode.ADVENTURE)
	for old_stage in range(3):
		quest.restore({
			"active": true,
			"completed": false,
			"stage": old_stage,
			"flags": {},
			"outcome": "",
		})
		_expect(quest.stage == old_stage, "Legacy stage %d keeps its equivalent place in the expanded quest" % old_stage)
	quest.restore({
		"active": true,
		"completed": false,
		"stage": 3,
		"flags": {"spoke_maud": true, "spoke_osric": true, "spoke_elian": true, "cart_inspected": true},
		"outcome": "",
	})
	_expect(quest.stage == 3 and not bool(quest.flags.get("harness_examined", false)), "Legacy cart save resumes at the expanded wreck-search stage")
	_expect(not quest.should_enable_quest_object("spoke_maud") and quest.should_enable_quest_object("harness_examined"), "Restored quest flags authoritatively disable consumed clues while retaining unconsumed clues")
	_expect(int(quest.serialize().get("schema_version", 0)) == quest.QUEST_SCHEMA_VERSION, "Quest serialization writes the current schema version")
	quest.restore({
		"active": true,
		"completed": false,
		"stage": 4,
		"flags": {"tracks_followed": true},
		"outcome": "",
	})
	_expect(quest.stage == 7 and bool(quest.flags.get("spoke_mira", false)) and bool(quest.flags.get("broken_bridle_found", false)), "Legacy tracks save seeds new prerequisite clues and resumes at Old Alderwatch")
	quest.restore({
		"active": true,
		"completed": false,
		"stage": 5,
		"flags": {"supplies_recovered": true},
		"outcome": "",
	})
	_expect(quest.stage == 11 and bool(quest.flags.get("camp_ledger_read", false)) and not bool(quest.flags.get("spoke_bren_after_recovery", false)), "Legacy recovery save resumes before the new consequence debrief")
	quest.restore({
		"active": false,
		"completed": true,
		"stage": 5,
		"flags": {"supplies_recovered": true},
		"outcome": "Justice",
	})
	_expect(quest.completed and not quest.active and quest.stage == 12 and quest.outcome == "Justice", "Legacy completed branch remains completed at the new outcome stage")
	quest.restore({
		"schema_version": 2,
		"active": true,
		"completed": false,
		"stage": 12,
		"flags": {"spoke_maud": true},
		"outcome": "",
	})
	_expect(quest.stage == 1, "Schema-2 restore derives progression from flags instead of trusting a drifted stage number")
	var partial_scout_flags: Dictionary = {}
	for stage_index in range(8):
		for flag in quest.required_flags_for_stage(stage_index):
			partial_scout_flags[str(flag)] = true
	partial_scout_flags["west_overlook_scouted"] = true
	quest.restore({
		"schema_version": 2,
		"active": true,
		"completed": false,
		"stage": 8,
		"flags": partial_scout_flags,
		"outcome": "",
	})
	var round_trip: Dictionary = quest.serialize()
	quest.reset()
	quest.restore(round_trip)
	_expect(quest.stage == 8 and bool(quest.flags.get("west_overlook_scouted", false)) and not bool(quest.flags.get("east_overlook_scouted", false)), "Schema-2 migration and current-schema round trip preserve partial multi-clue stage progress")
	flow.start_mode(ModeRules.GameMode.FREE_ROAM)
	_expect(not quest.should_enable_quest_object("east_overlook_scouted"), "Free Roam never enables Adventure quest objects after a restore")
	flow.start_mode(ModeRules.GameMode.ADVENTURE)
	quest.restore({"schema_version": 3, "active": "invalid", "completed": false, "stage": 0, "flags": [], "outcome": []})
	_expect(not quest.active and quest.flags.is_empty() and quest.outcome.is_empty(), "Direct quest restore sanitizes malformed nested values instead of raising typed runtime errors")
	quest.reset()

func _test_quest_duration_contract() -> void:
	var model_script: GDScript = load("res://scripts/acceptance/quest_duration_model.gd")
	var estimate: Dictionary = model_script.estimate_minutes()
	var errors: Array[String] = model_script.acceptance_errors()
	_expect(errors.is_empty(), "Quest duration acceptance failed: %s" % "; ".join(errors))
	_expect(float(estimate["distance_metres"]) >= 2500.0 and float(estimate["distance_metres"]) <= 4000.0, "Clean-save quest route stays inside the authored 2.5-4.0 km walking envelope")
	_expect(float(estimate["lower_minutes"]) >= 30.0 and float(estimate["upper_minutes"]) <= 45.0, "Evidence-based first-time quest estimate stays inside the promised 30-45 minute window")
	var route_flags: Dictionary = {}
	for waypoint in model_script.REFERENCE_ROUTE:
		var flag := str(waypoint["flag"])
		if not flag.is_empty():
			route_flags[flag] = true
	var progression_flags: Dictionary = {}
	for stage_requirements in quest.STAGE_REQUIRED_FLAGS:
		for flag in stage_requirements:
			progression_flags[str(flag)] = true
	_expect(route_flags == progression_flags, "Duration route covers every live progression interaction exactly once")

func _test_quest_journal_structure() -> void:
	var hud_script: GDScript = load("res://scripts/ui/hud.gd")
	var hud = hud_script.new()
	hud.call("_build_journal")
	var journal := hud.get("_journal_panel") as PanelContainer
	var stage_scroll := journal.get_node_or_null("VBox/StagesScroll") as ScrollContainer
	var stages_label := journal.get_node_or_null("VBox/StagesScroll/Stages") as Label
	_expect(stage_scroll != null and stages_label != null, "Quest journal places its 13-stage list inside a dedicated ScrollContainer")
	if stage_scroll:
		_expect(stage_scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_AUTO and stage_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED, "Quest journal scrolls vertically without introducing horizontal overflow")
	flow.start_mode(ModeRules.GameMode.FREE_ROAM)
	hud.call("_on_quest_updated", quest.stage, quest.objective())
	var journal_title := hud.get("_journal_quest_title") as Label
	var journal_copy := hud.get("_journal_quest_copy") as Label
	_expect(journal_title.text == "A Peaceful Chronicle" and not journal_copy.text.contains("supply cart") and stages_label.text.begins_with("No tracked quest"), "Free Roam journal is peaceful and never presents the Adventure quest as active")
	flow.start_mode(ModeRules.GameMode.ADVENTURE)
	hud.call("_on_quest_updated", quest.stage, quest.objective())
	_expect(journal_title.text == "A Bell for Dawn" and stages_label.text.contains(quest.definition.stages[0]), "Adventure restores the authored quest journal content")
	hud.free()

func _test_actual_inventory_and_combat_rules() -> void:
	_expect(PlayerController.INTERACTION_RAY_LENGTH >= PlayerController.FOOT_CAMERA_BOOM_LENGTH + PlayerController.DEFAULT_INTERACTION_DISTANCE + 0.85, "Third-person interaction ray covers full policy reach plus an open door's hinge sweep")
	# Load dynamically after autoload initialization; direct class-name resolution
	# from a --script entrypoint happens before autoload globals are registered.
	var player_script: GDScript = load("res://scripts/actors/player_controller.gd")
	var player = player_script.new()
	for direction in [Vector3.FORWARD, Vector3.BACK, Vector3.LEFT, Vector3.RIGHT]:
		var cardinal_yaw: float = player._yaw_for_forward(direction)
		var resolved_forward: Vector3 = -Basis(Vector3.UP, cardinal_yaw).z
		_expect(resolved_forward.distance_to(direction) < 0.001, "W/A/S/D facing follows movement on Godot -Z forward")
		var startup_yaw: float = player.movement_facing_yaw(0.0, direction, false, 1.0 / 60.0)
		var startup_forward: Vector3 = -Basis(Vector3.UP, startup_yaw).z
		_expect(startup_forward.dot(direction) > 0.999, "W/A/S/D startup facing is correct on the first movement frame")
	var reversal_yaw: float = player.movement_facing_yaw(0.0, Vector3.BACK, true, 1.0 / 60.0)
	_expect((-Basis(Vector3.UP, reversal_yaw).z).dot(Vector3.BACK) > 0.999, "Rapid forward-to-back reversal cannot produce a visible moonwalk window")
	var initial_feverroot := int(player.inventory.get("feverroot", 0))
	player.add_item("feverroot", 2)
	_expect(int(player.inventory.get("feverroot", 0)) == initial_feverroot + 2, "Actual player inventory stacks gathered resources")
	var open_hit := CombatMath.resolve_player_hit(20.0, false, 100.0)
	_expect(is_equal_approx(float(open_hit["damage"]), 20.0), "Adventure combat applies incoming damage")
	var blocked_hit := CombatMath.resolve_player_hit(20.0, true, 100.0)
	_expect(float(blocked_hit["damage"]) < 5.0 and float(blocked_hit["stamina"]) < 100.0, "Blocking reduces damage and spends stamina")
	flow.start_mode(ModeRules.GameMode.FREE_ROAM)
	player.health = player.MAX_HEALTH
	player.receive_hit(80.0)
	_expect(is_equal_approx(player.health, player.MAX_HEALTH), "Free Roam prevents damage on the actual player controller")
	flow.start_mode(ModeRules.GameMode.ADVENTURE)
	player.health = player.MAX_HEALTH
	player.stamina = player.MAX_STAMINA
	player.rotation.y = 0.0
	Input.action_press("block")
	player.receive_hit(20.0, Vector3.BACK)
	Input.action_release("block")
	_expect(player.health > 95.0 and player.stamina < player.MAX_STAMINA, "Actual player blocking reduces frontal damage and spends stamina")
	player.health = player.MAX_HEALTH
	player.stamina = player.MAX_STAMINA
	Input.action_press("block")
	player.receive_hit(20.0, Vector3.FORWARD)
	Input.action_release("block")
	_expect(is_equal_approx(player.health, 80.0) and is_equal_approx(player.stamina, player.MAX_STAMINA), "Rear attacks bypass the player's raised shield")
	var health_events: Array[float] = []
	player.health_changed.connect(func(value: float, _maximum: float): health_events.append(value))
	player.health = 10.0
	player.receive_hit(20.0, Vector3.ZERO)
	_expect(is_equal_approx(player.health, player.MAX_HEALTH) and not health_events.is_empty() and is_equal_approx(health_events[-1], player.MAX_HEALTH), "Death respawn emits the restored full-health HUD state")
	player.free()

func _test_bandit_corpse_collision_and_loot() -> void:
	flow.start_mode(ModeRules.GameMode.ADVENTURE)
	var bandit_script: GDScript = load("res://scripts/actors/bandit_controller.gd")
	var bandit = bandit_script.new()
	bandit.name = "CorpseCollisionRegressionBandit"
	add_child(bandit)
	await get_tree().process_frame
	await get_tree().physics_frame
	var body_collision := bandit.get("_body_collision") as CollisionShape3D
	var loot_collision := bandit.get("_loot_collision") as CollisionShape3D
	var navigation_agent := bandit.get("_agent") as NavigationAgent3D
	_expect(body_collision != null and not body_collision.disabled, "Living bandit keeps its movement capsule enabled")
	_expect(loot_collision != null and loot_collision.disabled, "Living bandit does not expose the corpse-only loot volume")
	_expect(navigation_agent != null and navigation_agent.avoidance_enabled, "Living bandit participates in navigation avoidance")
	bandit.receive_hit(1000.0, Vector3.FORWARD, true)
	await get_tree().physics_frame
	await get_tree().process_frame
	_expect(body_collision.disabled, "Defeated bandit disables its movement capsule and cannot block the quest route")
	_expect(not loot_collision.disabled and bandit.is_in_group("interactable"), "Defeated bandit remains targetable through the separate loot volume")
	_expect(not navigation_agent.avoidance_enabled, "Defeated bandit also leaves navigation avoidance and cannot remain an invisible obstacle")
	bandit.restore_state({"state": int(BanditController.State.PATROL), "health": 85.0, "looted": false})
	await get_tree().physics_frame
	await get_tree().process_frame
	_expect(not body_collision.disabled and loot_collision.disabled and navigation_agent.avoidance_enabled, "Restoring a living bandit re-enables its movement capsule and avoidance only")
	bandit.restore_state({"state": int(BanditController.State.DEAD), "health": 0.0, "looted": true})
	await get_tree().physics_frame
	await get_tree().process_frame
	_expect(body_collision.disabled and loot_collision.disabled and not bandit.is_in_group("interactable"), "A restored looted corpse remains nonblocking and cannot intercept interaction rays")
	bandit.queue_free()
	await get_tree().process_frame

func _test_bandit_los_and_mounted_stealth() -> void:
	flow.start_mode(ModeRules.GameMode.ADVENTURE)
	var original_player: Node = flow.player
	var original_quest: Dictionary = quest.serialize()
	var target := CharacterBody3D.new()
	target.name = "BanditLOSRegressionTarget"
	target.position = Vector3(0.0, 0.0, -10.0)
	var target_collision := CollisionShape3D.new()
	var target_shape := CapsuleShape3D.new()
	target_shape.radius = 0.42
	target_shape.height = 1.8
	target_collision.shape = target_shape
	target_collision.position.y = 0.9
	target.add_child(target_collision)
	add_child(target)
	flow.player = target

	var wall := StaticBody3D.new()
	wall.name = "Bandit detection LOS wall"
	wall.position = Vector3(0.0, 1.5, -5.0)
	var wall_collision := CollisionShape3D.new()
	var wall_shape := BoxShape3D.new()
	wall_shape.size = Vector3(6.0, 3.0, 0.5)
	wall_collision.shape = wall_shape
	wall.add_child(wall_collision)
	add_child(wall)

	var bandit_script: GDScript = load("res://scripts/actors/bandit_controller.gd")
	var bandit = bandit_script.new()
	bandit.name = "BanditLOSRegressionSubject"
	bandit.position = Vector3.ZERO
	add_child(bandit)
	for _frame in range(3):
		await get_tree().physics_frame
		await get_tree().process_frame
	_expect(bandit.state == BanditController.State.PATROL and not bandit.call("_has_line_of_sight", target), "Bandit cannot acquire or chase a player through a physical wall")

	wall.queue_free()
	for _frame in range(3):
		await get_tree().physics_frame
		await get_tree().process_frame
	_expect(bandit.state == BanditController.State.CHASE and bandit.call("_has_line_of_sight", target), "Bandit acquires an unobstructed in-range player through a true sight ray")

	var second_wall := StaticBody3D.new()
	second_wall.name = "Bandit lost sight wall"
	second_wall.position = Vector3(0.0, 1.5, -5.0)
	var second_wall_collision := CollisionShape3D.new()
	second_wall_collision.shape = wall_shape.duplicate()
	second_wall.add_child(second_wall_collision)
	add_child(second_wall)
	for _frame in range(3):
		await get_tree().physics_frame
		await get_tree().process_frame
	_expect(bandit.state == BanditController.State.INVESTIGATE and not bandit.call("_has_line_of_sight", target), "Bandit searches its last seen position instead of maintaining omniscient chase after LOS breaks")

	# The rider capsule is disabled in production, so mounted visibility must resolve
	# against the ridden horse rather than an uncollidable saddle-height endpoint.
	second_wall.queue_free()
	target.queue_free()
	await get_tree().physics_frame
	await get_tree().process_frame
	bandit.set_physics_process(false)
	bandit.state = BanditController.State.PATROL
	var player_script: GDScript = load("res://scripts/actors/player_controller.gd")
	var horse_script: GDScript = load("res://scripts/actors/horse_controller.gd")
	var mounted_horse_body := CharacterBody3D.new()
	mounted_horse_body.name = "MountedLOSRegressionHorseBody"
	mounted_horse_body.position = Vector3(0.0,0.0,-10.0)
	var mounted_horse = horse_script.new()
	mounted_horse.name = "HorseController"
	mounted_horse.definition = load("res://data/mounts/alder_courser.tres") as MountDefinition
	mounted_horse.mount_id = "alder_courser"
	mounted_horse.display_name = "Alder Courser"
	mounted_horse.set_physics_process(false)
	mounted_horse_body.add_child(mounted_horse)
	add_child(mounted_horse_body)
	var mounted_player = player_script.new()
	mounted_player.name = "MountedLOSRegressionPlayer"
	mounted_player.set_physics_process(false)
	add_child(mounted_player)
	mounted_player.mounted_horse = mounted_horse
	mounted_horse.set_rider(mounted_player)
	mounted_player.global_position = mounted_horse.get_rider_position()
	var mounted_player_collision := mounted_player.get("_body_collision") as CollisionShape3D
	if mounted_player_collision:
		mounted_player_collision.set_deferred("disabled",true)
	flow.player = mounted_player
	for _frame in range(3):
		await get_tree().physics_frame
		await get_tree().process_frame
	_expect(mounted_player_collision != null and mounted_player_collision.disabled and bandit.call("_has_line_of_sight",mounted_player), "Bandit acquires an unobstructed mounted player through the ridden horse torso")
	mounted_player.queue_free()
	mounted_horse_body.queue_free()
	await get_tree().process_frame

	var policy_player = player_script.new()
	policy_player.call("_set_crouching", false)
	Input.action_press("crouch")
	var raw_input_range := float(BanditController.detection_range_for(policy_player, Vector3(0.0, 0.0, -10.0), Vector3.FORWARD))
	Input.action_release("crouch")
	_expect(is_equal_approx(raw_input_range, 18.0), "Raw slower-gait/crouch input cannot grant stealth without the resolved player crouch stance")

	var policy_horse = horse_script.new()
	policy_player.call("_set_crouching", true)
	policy_player.mounted_horse = policy_horse
	var mounted_range := float(BanditController.detection_range_for(policy_player, Vector3(0.0, 0.0, -10.0), Vector3.FORWARD))
	_expect(is_equal_approx(mounted_range, 18.0), "Mounted slower-gait state retains the full standing detection range")

	quest.reset()
	quest.active = true
	quest.stage = quest.RECOVERY_STAGE
	policy_player.mounted_horse = policy_horse
	Input.action_press("crouch")
	_expect(not quest.can_recover_supplies(policy_player), "Mounted slower-gait input cannot satisfy on-foot stealth supply recovery")
	policy_player.mounted_horse = null
	policy_player.call("_set_crouching", true)
	_expect(quest.can_recover_supplies(policy_player), "Resolved on-foot crouch can recover supplies while every defender remains unaware")
	Input.action_release("crouch")

	quest.restore(original_quest)
	flow.player = original_player
	policy_player.free()
	policy_horse.free()
	bandit.queue_free()
	await get_tree().process_frame

func _test_schedule_and_mount() -> void:
	var schedule := NPCSchedule.new()
	schedule.work_position = Vector3(1, 0, 0)
	schedule.meal_position = Vector3(2, 0, 0)
	schedule.home_position = Vector3(3, 0, 0)
	_expect(schedule.target_for_hour(8.0) == schedule.work_position, "NPC work schedule resolves")
	_expect(schedule.target_for_hour(12.25) == schedule.meal_position, "NPC meal schedule resolves")
	_expect(schedule.target_for_hour(22.0) == schedule.home_position, "NPC home schedule resolves")
	var mount := MountDefinition.new()
	_expect(mount.gallop_speed > mount.trot_speed and mount.max_stamina > 0.0, "Mount definition exposes ride tuning")
	var alder_mount := load("res://data/mounts/alder_courser.tres") as MountDefinition
	var grey_mount := load("res://data/mounts/grey_destrier.tres") as MountDefinition
	_expect(alder_mount != null and grey_mount != null, "Both production MountDefinition resources load")
	if alder_mount and grey_mount:
		_expect(alder_mount.visual_scene != null and alder_mount.visual_scene.resource_path == "res://assets/animals/alder_courser.glb", "Alder Courser consumes only its dedicated GLB")
		_expect(grey_mount.visual_scene != null and grey_mount.visual_scene.resource_path == "res://assets/animals/grey_destrier.glb", "Grey Destrier consumes only its dedicated GLB")
		_expect(alder_mount.visual_scene.resource_path != grey_mount.visual_scene.resource_path, "The two mounts cannot share one recolored horse scene")
		var alder_contract := _mount_scene_contract(alder_mount)
		var grey_contract := _mount_scene_contract(grey_mount)
		_expect(bool(alder_contract.get("complete_markers", false)) and bool(grey_contract.get("complete_markers", false)), "Both production horse GLBs expose the complete authored seat/rein/stirrup/dismount/collision marker set")
		_expect(bool(alder_contract.get("authored_tack", false)) and bool(grey_contract.get("authored_tack", false)), "Both production horse GLBs contain authored saddle, leather, textile and forged-iron material surfaces")
		_expect(not bool(alder_contract.get("primitive_mesh", true)) and not bool(grey_contract.get("primitive_mesh", true)), "Production horse scenes contain no runtime primitive tack meshes")
		var alder_bounds: Vector3 = alder_contract.get("lod0_bounds", Vector3.ZERO)
		var grey_bounds: Vector3 = grey_contract.get("lod0_bounds", Vector3.ZERO)
		_expect(alder_bounds.distance_to(grey_bounds) > 0.08, "Courser and destrier retain materially distinct baked body geometry")
		for authored_mount in [alder_mount, grey_mount]:
			var authored_definition := authored_mount as MountDefinition
			var walk_cadence: float = authored_definition.walk_speed / authored_definition.walk_stride_m
			var trot_cadence: float = authored_definition.trot_speed / authored_definition.trot_stride_m
			var gallop_cadence: float = authored_definition.gallop_speed / authored_definition.gallop_stride_m
			_expect(walk_cadence > 0.8 and trot_cadence > walk_cadence + 0.45 and gallop_cadence > trot_cadence + 0.03, "%s defines increasing authored walk/trot/gallop stride cadence" % authored_definition.display_name)
	_expect(PlayerController.mounted_animation_for_gait(false, 0) == &"RideIdle", "Stationary mounted player uses the exact authored RideIdle clip")
	_expect(PlayerController.mounted_animation_for_gait(true, 0) == &"RideWalk", "Walking mounted player uses the exact authored RideWalk clip")
	_expect(PlayerController.mounted_animation_for_gait(true, 1) == &"RideTrot", "Trotting mounted player uses the exact authored RideTrot clip")
	_expect(PlayerController.mounted_animation_for_gait(true, 2) == &"RideGallop", "Galloping mounted player uses the exact authored RideGallop clip")
	_expect(PlayerController.mounted_animation_for_gait(true, 1, true) == &"RideWalk" and PlayerController.mounted_animation_for_gait(true, 2, true) == &"RideWalk", "Reverse motion always uses the controlled RideWalk clip regardless of selected forward gait")
	_expect(is_equal_approx(PlayerController.synchronized_animation_speed_scale(1.0 / 1.5, 0.875), 0.875 / 1.5), "Rider playback scale preserves normalized phase rate across mismatched horse/rider clip durations")
	_expect(PlayerController.normalized_phase_distance(0.99, 0.01) < 0.021, "Mounted phase comparison handles the loop boundary without a false desynchronization")
	var player_scene := load("res://assets/characters/player.glb") as PackedScene
	var player_model: Node = player_scene.instantiate() if player_scene else null
	var player_animator: AnimationPlayer
	if player_model:
		player_animator = player_model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	_expect(player_animator != null, "Player GLB exposes its production AnimationPlayer")
	if player_animator:
		for clip_name in PlayerController.REQUIRED_MOUNTED_ANIMATIONS:
			_expect(player_animator.has_animation(clip_name), "Player GLB contains required gait-specific mounted clip %s" % clip_name)
			_expect(not player_animator.has_animation(&"Sit"), "Player GLB cannot retain the obsolete frozen Sit production fallback")

	if player_model:
		player_model.free()
	var horse_script: GDScript = load("res://scripts/actors/horse_controller.gd")
	var horse_rules = horse_script.new()
	horse_rules.definition = mount
	# Keep this --script entrypoint free of an eager HorseController class-name
	# dependency. The script is loaded dynamically after autoload initialization;
	# its public gait order is WALK=0, TROT=1, GALLOP=2.
	var walk_gait := 0
	var trot_gait := 1
	var gallop_gait := 2
	_expect(is_equal_approx(horse_rules.speed_for_gait(mount, walk_gait), mount.walk_speed), "Mounted W/stick input begins at the authored walking gait")
	horse_rules.increase_gait()
	_expect(horse_rules.selected_gait == trot_gait and is_equal_approx(horse_rules.speed_for_gait(mount, horse_rules.selected_gait), mount.trot_speed), "Mounted faster-gait input reaches trot")
	horse_rules.increase_gait()
	_expect(horse_rules.selected_gait == gallop_gait and is_equal_approx(horse_rules.speed_for_gait(mount, horse_rules.selected_gait), mount.gallop_speed), "Mounted faster-gait input reaches gallop")
	horse_rules.decrease_gait()
	_expect(horse_rules.selected_gait == trot_gait, "Mounted slower-gait input returns from gallop to trot")
	horse_rules.stamina = 0.0
	horse_rules.call("_enforce_stamina_gait")
	_expect(horse_rules.selected_gait == walk_gait and bool(horse_rules.get("_gait_recovery_locked")), "Zero mount stamina forces a walk and locks faster gaits")
	horse_rules.increase_gait()
	_expect(horse_rules.selected_gait == walk_gait, "An exhausted horse cannot immediately return to trot")
	horse_rules.stamina = 18.0
	horse_rules.call("_enforce_stamina_gait")
	horse_rules.increase_gait()
	_expect(horse_rules.selected_gait == trot_gait and not bool(horse_rules.get("_gait_recovery_locked")), "Recovered mount stamina unlocks trot again")
	horse_rules.free()
	var player_script: GDScript = load("res://scripts/actors/player_controller.gd")
	var policy_player = player_script.new()
	var interaction := Interactable.new()
	interaction.maximum_distance = 4.0
	interaction.requires_line_of_sight = true
	_expect(policy_player.interaction_policy_allows(Vector3.ZERO, Vector3(0, 0, -3.9), interaction, true), "Production interaction policy accepts an unobstructed in-range target")
	_expect(not policy_player.interaction_policy_allows(Vector3.ZERO, Vector3(0, 0, -4.1), interaction, true), "Production interaction policy rejects a target beyond its Interactable maximum_distance")
	_expect(not policy_player.interaction_policy_allows(Vector3.ZERO, Vector3(0, 0, -3.0), interaction, false), "Production interaction policy enforces required line of sight")
	interaction.requires_line_of_sight = false
	_expect(policy_player.interaction_policy_allows(Vector3.ZERO, Vector3(0, 0, -3.0), interaction, false), "Production interaction policy permits an in-range target configured without line of sight")
	policy_player.free()
	var npc_script: GDScript = load("res://scripts/actors/npc_controller.gd")
	var npc_rules = npc_script.new()
	npc_rules.schedule = schedule
	npc_rules.work_position = schedule.work_position
	npc_rules.meal_position = schedule.meal_position
	npc_rules.home_position = schedule.home_position
	_expect(npc_rules.call("_period_for", 8.0, "clear") == "work", "NPC wandering is permitted only during an authored work period")
	_expect(npc_rules.call("_period_for", 12.25, "clear") == "meal", "NPC controller identifies meal hold period")
	_expect(npc_rules.call("_period_for", 22.0, "clear") == "home", "NPC controller identifies sleep/home hold period")
	_expect(npc_rules.call("_period_for", 8.0, "rain") == "shelter", "Rain overrides work wandering with a shelter period")
	var gaze_right: Vector2 = npc_rules.head_look_angles(Vector3(2.0, 0.0, 4.0))
	var gaze_extreme: Vector2 = npc_rules.head_look_angles(Vector3(100.0, 50.0, 0.01))
	_expect(gaze_right.x > 0.1, "NPC head-look computes a real yaw toward a side target")
	_expect(absf(gaze_extreme.x) <= deg_to_rad(55.01) and absf(gaze_extreme.y) <= deg_to_rad(24.01), "NPC head-look clamps yaw and pitch to anatomical limits")
	var maud_mercy: String = npc_rules.outcome_reaction_for("maud", "Mercy")
	var maud_justice: String = npc_rules.outcome_reaction_for("maud", "Justice")
	var guard_mercy: String = npc_rules.outcome_reaction_for("bren", "Mercy")
	var villager_justice: String = npc_rules.outcome_reaction_for("agnes", "Justice")
	_expect(maud_mercy != maud_justice and guard_mercy != villager_justice, "Mercy and Justice produce distinct steward, guard, and common-villager reactions")
	npc_rules.free()

func _mount_scene_contract(definition: MountDefinition) -> Dictionary:
	var result := {
		"complete_markers": false,
		"authored_tack": false,
		"primitive_mesh": false,
		"lod0_bounds": Vector3.ZERO,
	}
	if definition == null or definition.visual_scene == null:
		return result
	var instance := definition.visual_scene.instantiate()
	var marker_names: Array[StringName] = [
		definition.rider_seat_marker,
		definition.rein_hand_left_marker,
		definition.rein_hand_right_marker,
		definition.stirrup_foot_left_marker,
		definition.stirrup_foot_right_marker,
		definition.dismount_left_marker,
		definition.dismount_right_marker,
		definition.dismount_rear_marker,
		&"CollisionBarrelFront", &"CollisionBarrelRear", &"CollisionTop", &"CollisionBottom",
	]
	var complete_markers := true
	for marker_name in marker_names:
		complete_markers = complete_markers and instance.find_child(str(marker_name), true, false) is Node3D
	result["complete_markers"] = complete_markers
	var material_names: Array[String] = []
	for candidate in instance.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := candidate as MeshInstance3D
		if mesh_instance.mesh is BoxMesh or mesh_instance.mesh is CylinderMesh or mesh_instance.mesh is TorusMesh or mesh_instance.mesh is SphereMesh:
			result["primitive_mesh"] = true
		if str(mesh_instance.name).begins_with("LOD0_") and mesh_instance.mesh:
			result["lod0_bounds"] = mesh_instance.mesh.get_aabb().size
		for surface in range(mesh_instance.mesh.get_surface_count() if mesh_instance.mesh else 0):
			var material := mesh_instance.mesh.surface_get_material(surface)
			if material:
				material_names.append(str(material.resource_name).to_lower())
	var joined_materials := "|".join(material_names)
	result["authored_tack"] = joined_materials.contains("saddle_textile") and joined_materials.contains("saddle_leather") and joined_materials.contains("forged_iron")
	instance.free()
	return result

func _test_visual_capture_pose_sampling() -> void:
	var capture_script: GDScript = load("res://tests/visual_capture.gd")
	var player_idle_phase := float(capture_script.production_pose_sample_phase(&"Idle"))
	var player_walk_phase := float(capture_script.production_pose_sample_phase(&"Walk"))
	var horse_idle_phase := float(capture_script.production_pose_sample_phase(&"HorseIdle"))
	var horse_walk_phase := float(capture_script.production_pose_sample_phase(&"HorseWalk"))
	var horse_camera: Vector3 = capture_script.horse_pose_camera_offset()
	_expect(player_walk_phase >= 0.50 and absf(player_walk_phase - player_idle_phase) >= 0.15, "Player walk evidence samples the authored contact pose instead of near-midstance idle overlap")
	_expect(horse_walk_phase >= 0.18 and horse_walk_phase <= 0.26 and absf(horse_walk_phase - horse_idle_phase) >= 0.06, "Horse walk evidence samples the strongest authored four-beat limb separation")
	_expect(absf(horse_camera.x) >= absf(horse_camera.z) * 3.5 and horse_camera.length() >= 3.0, "Horse pose evidence uses one full-body side three-quarter camera that exposes fore/aft gait travel")

func _test_clock_signal_budget() -> void:
	var clock_script: GDScript = load("res://scripts/autoload/world_clock.gd")
	var clock = clock_script.new()
	var emissions := [0]
	clock.time_changed.connect(func(_hour: float): emissions[0] += 1)
	for _step in 10:
		clock._process(0.02)
	_expect(emissions[0] == 0, "World clock does not broadcast schedule/path updates every rendered frame")
	clock._process(0.05)
	_expect(emissions[0] == 1, "World clock keeps the HUD responsive at a bounded update cadence")
	clock.set("_weather_timer", 73.5)
	var saved_clock: Dictionary = clock.serialize()
	clock.set("_weather_timer", 1.0)
	clock.restore(saved_clock)
	_expect(is_equal_approx(float(clock.get("_weather_timer")), 73.5), "World clock preserves the remaining weather interval across save/restore")
	clock.free()

func _test_new_session_clock_reset() -> void:
	var main_script: GDScript = load("res://scripts/main.gd")
	var main_node = main_script.new()
	var world_clock = get_tree().root.get_node("WorldClock")
	world_clock.hour = 21.5
	world_clock.day = 7
	world_clock.weather = "rain"
	world_clock.set("_weather_timer", 3.0)
	main_node.call("_prepare_mode_session", false)
	_expect(is_equal_approx(world_clock.hour, 8.0) and world_clock.day == 1 and world_clock.weather == "clear" and is_equal_approx(float(world_clock.get("_weather_timer")), 180.0), "New Adventure/Free Roam chronicle resets leaked clock and weather state")
	world_clock.hour = 16.25
	world_clock.day = 4
	world_clock.weather = "overcast"
	main_node.call("_prepare_mode_session", true)
	_expect(is_equal_approx(world_clock.hour, 16.25) and world_clock.day == 4 and world_clock.weather == "overcast", "Continue path preserves clock until saved state is restored")
	world_clock.restore({"hour": 8.0, "day": 1, "weather": "clear"})
	main_node.free()

func _test_main_menu_gamepad_focus() -> void:
	var main_script: GDScript = load("res://scripts/main.gd")
	var main_node: Node = main_script.new()
	get_tree().root.add_child(main_node)
	await get_tree().process_frame
	await get_tree().process_frame
	var focus_owner: Button = main_node.get_viewport().gui_get_focus_owner() as Button
	_expect(focus_owner != null and focus_owner.text.begins_with("BEGIN ADVENTURE"), "Main menu gives keyboard/gamepad focus to Begin Adventure")
	var first_menu := main_node.get("_menu") as CanvasLayer
	if first_menu:
		first_menu.queue_free()
		main_node.set("_menu", null)
	await get_tree().process_frame
	main_node.call("_show_main_menu")
	await get_tree().process_frame
	await get_tree().process_frame
	focus_owner = main_node.get_viewport().gui_get_focus_owner() as Button
	_expect(focus_owner != null and focus_owner.text.begins_with("BEGIN ADVENTURE"), "Returning to the main menu restores a safe keyboard/gamepad focus target")
	main_node.queue_free()
	await get_tree().process_frame

func _test_navigation_budget_and_coverage() -> void:
	var world_script: GDScript = load("res://scripts/world/world_builder.gd")
	var world_rules = world_script.new()
	var quest_route_script: GDScript = load("res://tests/quest_route_acceptance.gd")
	_expect(not quest_route_script.target_arrival_requires_interaction_aim({"label":"Camp defender alder_bandit_0", "requires_interaction_aim":false}), "Physical combat arrival uses melee range instead of requiring a living non-interactable bandit to become the E-interaction target")
	_expect(quest_route_script.target_arrival_requires_interaction_aim({"label":"Bandit Ledger"}), "Quest evidence arrival still requires the production camera and interaction-ray target")
	var acquired_target := Node3D.new()
	var different_target := Node3D.new()
	_expect(quest_route_script.acquired_target_reuse_allowed(acquired_target,acquired_target,true,true), "Quest interaction can retain the exact target after live production policy revalidation")
	_expect(not quest_route_script.acquired_target_reuse_allowed(acquired_target,different_target,true,true), "Quest interaction cannot reuse a different nearby target")
	_expect(not quest_route_script.acquired_target_reuse_allowed(acquired_target,acquired_target,false,true), "Quest interaction cannot reuse a target without current production policy confirmation")
	_expect(not quest_route_script.acquired_target_reuse_allowed(acquired_target,acquired_target,true,false), "Quest interaction cannot reuse an invalid, dead, disabled or empty-prompt target")
	acquired_target.free()
	different_target.free()
	var spec: Dictionary = world_rules.navigation_grid_spec()
	var camp := Vector2(92.0, -138.0)
	var half_extent := float(spec.get("half_extent", 0.0))
	_expect(is_equal_approx(float(spec.get("world_size", 0.0)), 600.0) and is_equal_approx(half_extent, 300.0), "Navigation constants cover the complete 600x600 playable terrain")
	_expect(int(spec.get("maximum_cells", 999999)) <= 4096, "Full-region navigation keeps the generated polygon grid within its bounded budget")
	_expect(absf(camp.x) < half_extent and absf(camp.y) < half_extent, "Alderwood bandit camp lies inside full-region navigation coverage")
	# Regression: Osric formerly spawned at stable-local (-3,-6), exactly inside
	# the 0.45 m back-wall slab.  His initial position must remain at the authored
	# work anchor in the collision-safe centre aisle, with a full player-radius
	# reserve from the back wall and both stall partitions.
	var osric_schedule := load("res://data/npc_schedules/osric.tres") as NPCSchedule
	var osric_spawn_xz := Vector2(WorldBuilder.OSRIC_INITIAL_SPAWN.x,WorldBuilder.OSRIC_INITIAL_SPAWN.z)
	var stable_local_spawn := osric_spawn_xz-Vector2(41.0,28.0)
	var stable_back_wall_inner_limit := -6.0+0.45*0.5+0.48
	var stable_partition_inner_limit := 18.0*0.28-0.28*0.5-0.48
	_expect(osric_schedule != null and osric_spawn_xz.distance_to(Vector2(osric_schedule.work_position.x,osric_schedule.work_position.z)) < 0.001, "Osric starts at his authored stable work anchor")
	_expect(stable_local_spawn.y > stable_back_wall_inner_limit and absf(stable_local_spawn.x) < stable_partition_inner_limit, "Osric starts in the stable centre aisle with wall and partition clearance")
	# Regression: North Lodge is unrotated, so these are the exact local X/Z
	# values from the failed horse route observed by release review. The former
	# dominant-axis corner pair sent its first diagonal leg through the building.
	var lodge_half := Vector2(6.5,5.0)
	var horse_clearance := 0.72
	var lodge_expanded := lodge_half+Vector2.ONE*(horse_clearance+0.80)
	var lodge_start := Vector2(1.67,-7.07)
	var lodge_destination := Vector2(-24.58,18.60)
	var lodge_route: Array[Vector2] = WorldBuilder.rectangular_detour_points(lodge_start,lodge_destination,lodge_expanded)
	_expect(not lodge_route.is_empty() and _route_polyline_avoids_open_rectangle(lodge_start,lodge_destination,lodge_route,lodge_expanded), "Diagonal North Lodge horse route follows the expanded perimeter without cutting through the structure")
	# Regression: the Guard House destination is outside the actor-radius hard
	# footprint but 0.14 m inside the additional route margin. Skipping a blocker
	# merely because either endpoint was in that band produced a direct wall pass.
	var guard_half := Vector2(6.5,5.0)
	var guard_hard := guard_half+Vector2.ONE*horse_clearance
	var guard_expanded := guard_half+Vector2.ONE*(horse_clearance+0.80)
	var guard_start := Vector2(0.0,-8.0)
	var guard_destination := Vector2(0.0,6.0)
	_expect(WorldBuilder.route_segment_needs_rect_detour(guard_start,guard_destination,guard_half,horse_clearance), "Guard House route remains blocked when its destination lies only inside the extra clearance band")
	var guard_route: Array[Vector2] = WorldBuilder.rectangular_detour_points(guard_start,guard_destination,guard_expanded)
	_expect(not guard_route.is_empty() and guard_route[-1].distance_to(guard_destination) < 0.001 and _route_polyline_avoids_open_rectangle(guard_start,guard_destination,guard_route,guard_hard), "Clearance-band route detours around the hard Guard House footprint and still reaches its true endpoint")
	var first_guard_turn := guard_route[0] if not guard_route.is_empty() else Vector2.ZERO
	_expect(not guard_route.is_empty() and is_equal_approx(absf(first_guard_turn.x),guard_expanded.x) and is_equal_approx(absf(first_guard_turn.y),guard_expanded.y), "Guard House detour begins at a safe expanded corner rather than an obstacle-face midpoint")
	# The multi-blocker visibility graph uses exact open-rectangle clipping.
	# Tangent perimeter travel is safe, while an arbitrarily rotated caller can
	# transform a true interior crossing into this same local-space contract.
	_expect(WorldBuilder._route_segment_crosses_open_rect(Vector2(-4.0,0.0),Vector2(4.0,0.0),Vector2(2.0,1.0)), "Visibility graph rejects a segment through a hard blocker interior")
	_expect(not WorldBuilder._route_segment_crosses_open_rect(Vector2(-4.0,1.0),Vector2(4.0,1.0),Vector2(2.0,1.0)), "Visibility graph permits a tangent segment along a hard blocker boundary")
	_expect(not WorldBuilder._route_segment_crosses_open_rect(Vector2(-4.0,2.0),Vector2(4.0,2.0),Vector2(2.0,1.0)), "Visibility graph permits a segment fully outside a hard blocker")
	var midspan_east: Array = world_rules.call("_bridge_route_points",Vector3(-86.0,0.8,8.0),Vector3(-59.0,0.0,8.0))
	var midspan_west: Array = world_rules.call("_bridge_route_points",Vector3(-86.0,0.8,8.0),Vector3(-113.0,0.0,8.0))
	var east_repath_ordered := false
	if midspan_east.size() == 2:
		var east_first: Vector3 = midspan_east[0]
		var east_second: Vector3 = midspan_east[1]
		east_repath_ordered = east_first.x > -86.0 and east_second.x > east_first.x
	var west_repath_ordered := false
	if midspan_west.size() == 2:
		var west_first: Vector3 = midspan_west[0]
		var west_second: Vector3 = midspan_west[1]
		west_repath_ordered = west_first.x < -86.0 and west_second.x < west_first.x
	_expect(east_repath_ordered, "A mid-bridge eastbound repath preserves only the remaining deck and bank anchors")
	_expect(west_repath_ordered, "A mid-bridge westbound repath preserves only the remaining deck and bank anchors")
	var east_bank_to_deck: Array = world_rules.call("_bridge_route_points",Vector3(-42.0,0.8,-4.0),Vector3(-78.0,0.85,8.0))
	var west_bank_to_deck: Array = world_rules.call("_bridge_route_points",Vector3(-125.0,0.8,12.0),Vector3(-94.0,0.85,8.0))
	var east_bank_to_deck_ordered := false
	if east_bank_to_deck.size() == 2:
		var east_approach: Vector3 = east_bank_to_deck[0]
		var east_deck: Vector3 = east_bank_to_deck[1]
		east_bank_to_deck_ordered = east_approach.x > east_deck.x and east_deck.x > -78.0
	var west_bank_to_deck_ordered := false
	if west_bank_to_deck.size() == 2:
		var west_approach: Vector3 = west_bank_to_deck[0]
		var west_deck: Vector3 = west_bank_to_deck[1]
		west_bank_to_deck_ordered = west_approach.x < west_deck.x and west_deck.x < -94.0
	_expect(east_bank_to_deck_ordered, "East-bank route to Alden reaches the east approach and deck before its on-bridge destination")
	_expect(west_bank_to_deck_ordered, "West-bank route to an on-deck destination reaches the west approach and deck first")
	var deck_to_east_approach: Array = world_rules.call("_bridge_route_points",Vector3(-78.0,0.85,8.0),Vector3(-70.0,0.5,8.0))
	var deck_to_west_approach: Array = world_rules.call("_bridge_route_points",Vector3(-94.0,0.85,8.0),Vector3(-102.0,0.5,8.0))
	var deck_to_east_stops_before_destination := false
	if deck_to_east_approach.size() == 1:
		var east_edge_point: Vector3 = deck_to_east_approach[0]
		deck_to_east_stops_before_destination = east_edge_point.x < -70.0
	var deck_to_west_stops_before_destination := false
	if deck_to_west_approach.size() == 1:
		var west_edge_point: Vector3 = deck_to_west_approach[0]
		deck_to_west_stops_before_destination = west_edge_point.x > -102.0
	_expect(deck_to_east_stops_before_destination, "Deck-to-east-approach route uses only the remaining deck edge and never descends past its destination")
	_expect(deck_to_west_stops_before_destination, "Deck-to-west-approach route uses only the remaining deck edge and never descends past its destination")
	var east_approach_to_deck: Array = world_rules.call("_bridge_route_points",Vector3(-70.0,0.5,8.0),Vector3(-78.0,0.85,8.0))
	var west_approach_to_deck: Array = world_rules.call("_bridge_route_points",Vector3(-102.0,0.5,8.0),Vector3(-94.0,0.85,8.0))
	var east_approach_to_deck_ok := false
	if east_approach_to_deck.size() == 1:
		var east_reverse_point: Vector3 = east_approach_to_deck[0]
		east_approach_to_deck_ok = east_reverse_point.x < -70.0
	var west_approach_to_deck_ok := false
	if west_approach_to_deck.size() == 1:
		var west_reverse_point: Vector3 = west_approach_to_deck[0]
		west_approach_to_deck_ok = west_reverse_point.x > -102.0
	_expect(east_approach_to_deck_ok, "East approach can reverse onto the deck without first overshooting to the outer bank")
	_expect(west_approach_to_deck_ok, "West approach can reverse onto the deck without first overshooting to the outer bank")
	var east_bank_to_west_approach: Array = world_rules.call("_bridge_route_points",Vector3(-42.0,0.4,8.0),Vector3(-102.0,0.5,8.0))
	var west_bank_to_east_approach: Array = world_rules.call("_bridge_route_points",Vector3(-125.0,0.4,8.0),Vector3(-70.0,0.5,8.0))
	var east_bank_to_west_approach_ok := false
	if east_bank_to_west_approach.size() == 3:
		var west_destination_edge: Vector3 = east_bank_to_west_approach[-1]
		east_bank_to_west_approach_ok = west_destination_edge.x > -102.0
	var west_bank_to_east_approach_ok := false
	if west_bank_to_east_approach.size() == 3:
		var east_destination_edge: Vector3 = west_bank_to_east_approach[-1]
		west_bank_to_east_approach_ok = east_destination_edge.x < -70.0
	_expect(east_bank_to_west_approach_ok, "Opposite-bank route stops at the west deck edge before its approach destination")
	_expect(west_bank_to_east_approach_ok, "Opposite-bank route stops at the east deck edge before its approach destination")
	var west_threshold_to_landing: Array = world_rules.call("_bridge_route_points",Vector3(-102.0,0.85,8.0),Vector3(-104.0,0.0,-168.0))
	var landing_to_west_threshold: Array = world_rules.call("_bridge_route_points",Vector3(-104.0,0.0,-168.0),Vector3(-102.0,0.85,8.0))
	var mid_deck_to_north: Array = world_rules.call("_bridge_route_points",Vector3(-90.0,0.85,8.0),Vector3(-86.0,0.0,90.0))
	var lateral_west_exit_ok := false
	if west_threshold_to_landing.size() == 1:
		var west_lip: Vector3 = west_threshold_to_landing[0]
		lateral_west_exit_ok = west_lip.x < -102.0 and is_equal_approx(west_lip.z,8.0)
	var lateral_deck_exit_ok := false
	if mid_deck_to_north.size() == 2:
		var deck_edge: Vector3 = mid_deck_to_north[0]
		var bank_lip: Vector3 = mid_deck_to_north[1]
		lateral_deck_exit_ok = deck_edge.x < -90.0 and bank_lip.x < deck_edge.x and is_equal_approx(bank_lip.z,8.0)
	_expect(lateral_west_exit_ok, "West bridge threshold exits longitudinally through the bank lip before turning toward the river landing")
	var lateral_west_entry_ok := false
	if landing_to_west_threshold.size() == 1:
		var entry_lip: Vector3 = landing_to_west_threshold[0]
		lateral_west_entry_ok = entry_lip.x < -102.0 and is_equal_approx(entry_lip.z,8.0)
	_expect(lateral_west_entry_ok, "River landing route reaches the west bank lip before entering the bridge approach laterally")
	_expect(lateral_deck_exit_ok, "Mid-deck route to a lateral destination traverses the deck edge and bank approach before turning")
	var west_half_to_east_bank: Array = world_rules.call("_bridge_route_points",Vector3(-90.0,0.85,8.0),Vector3(58.0,1.0,34.0))
	var east_half_to_west_bank: Array = world_rules.call("_bridge_route_points",Vector3(-82.0,0.85,8.0),Vector3(-104.0,0.0,-168.0))
	var west_half_to_east_bank_ok := false
	if west_half_to_east_bank.size() == 2:
		var east_exit_deck: Vector3 = west_half_to_east_bank[0]
		var east_exit_lip: Vector3 = west_half_to_east_bank[1]
		west_half_to_east_bank_ok = east_exit_deck.x > -86.0 and east_exit_lip.x > east_exit_deck.x
	var east_half_to_west_bank_ok := false
	if east_half_to_west_bank.size() == 2:
		var west_exit_deck: Vector3 = east_half_to_west_bank[0]
		var west_exit_lip: Vector3 = east_half_to_west_bank[1]
		east_half_to_west_bank_ok = west_exit_deck.x < -86.0 and west_exit_lip.x < west_exit_deck.x
	_expect(west_half_to_east_bank_ok, "A lateral east-bank destination overrides the nearer west bridge exit")
	_expect(east_half_to_west_bank_ok, "A lateral west-bank destination overrides the nearer east bridge exit")
	var east_half_to_exact_west_edge: Array = world_rules.call("_bridge_route_points",Vector3(-82.0,0.85,8.0),Vector3(-100.0,0.85,90.0))
	var west_half_to_exact_east_edge: Array = world_rules.call("_bridge_route_points",Vector3(-90.0,0.85,8.0),Vector3(-72.0,0.85,90.0))
	var exact_west_edge_exit_ok := false
	if east_half_to_exact_west_edge.size() == 2:
		var exact_west_deck: Vector3 = east_half_to_exact_west_edge[0]
		var exact_west_lip: Vector3 = east_half_to_exact_west_edge[1]
		exact_west_edge_exit_ok = exact_west_deck.x < -86.0 and exact_west_lip.x < exact_west_deck.x
	var exact_east_edge_exit_ok := false
	if west_half_to_exact_east_edge.size() == 2:
		var exact_east_deck: Vector3 = west_half_to_exact_east_edge[0]
		var exact_east_lip: Vector3 = west_half_to_exact_east_edge[1]
		exact_east_edge_exit_ok = exact_east_deck.x > -86.0 and exact_east_lip.x > exact_east_deck.x
	_expect(exact_west_edge_exit_ok, "An exact west-edge lateral destination exits through the west bank")
	_expect(exact_east_edge_exit_ok, "An exact east-edge lateral destination exits through the east bank")
	var curb_lateral_exit: Array = world_rules.call("_bridge_route_points",Vector3(-86.0,0.85,8.0),Vector3(-86.0,0.85,12.0))
	var curb_lateral_exit_ok := false
	if curb_lateral_exit.size() == 2:
		var curb_deck_edge: Vector3 = curb_lateral_exit[0]
		var curb_bank_lip: Vector3 = curb_lateral_exit[1]
		curb_lateral_exit_ok = absf(curb_deck_edge.x+86.0) > 10.0 and absf(curb_bank_lip.x+86.0) > absf(curb_deck_edge.x+86.0)
	_expect(curb_lateral_exit_ok, "A near-rail destination exits longitudinally instead of cutting sideways through the curb")
	world_rules.free()

func _route_polyline_avoids_open_rectangle(start: Vector2, destination: Vector2, waypoints: Array[Vector2], half: Vector2) -> bool:
	# Independent sampled assertion: production uses exact edge intersections,
	# while this contract checks every resulting leg without calling that helper.
	var points: Array[Vector2] = [start]
	points.append_array(waypoints)
	if points[-1].distance_squared_to(destination) > 0.000001:
		points.append(destination)
	for segment_index in range(points.size()-1):
		for sample_index in range(1,64):
			var ratio := float(sample_index)/64.0
			var sample := points[segment_index].lerp(points[segment_index+1],ratio)
			if absf(sample.x) < half.x-0.001 and absf(sample.y) < half.y-0.001:
				return false
	return true

func _test_save_round_trip_migration_and_corruption() -> void:
	flow.active_mode = ModeRules.GameMode.FREE_ROAM
	_expect(save.call("_validate_payload", {"world": {"gatherables": [{"id": &"Feverroot", "enabled": true}], "quest_objects": [{"id": &"CartClue", "enabled": true, "prompt": "Inspect"}]}}), "Save schema accepts live StringName scene IDs before JSON converts them to strings")
	var payload := {"player": {"gold": 9}, "clock": {"day": 3}}
	_expect(save.save_game(payload), "Atomic save writes a mode-specific file")
	var restored: Dictionary = save.load_game(ModeRules.GameMode.FREE_ROAM)
	_expect(int(restored.get("player", {}).get("gold", 0)) == 9, "Save round-trip restores nested payload")
	var path: String = save.path_for_mode(ModeRules.GameMode.FREE_ROAM)
	var legacy := FileAccess.open(path, FileAccess.WRITE)
	legacy.store_string(JSON.stringify({"version": 0, "mode": int(ModeRules.GameMode.FREE_ROAM), "payload": {"player": {"gold": 17}, "clock": {"day": 2}}}))
	legacy.close()
	var migrated: Dictionary = save.load_game(ModeRules.GameMode.FREE_ROAM)
	_expect(int(migrated.get("player", {}).get("gold", 0)) == 17, "Previous-version saves migrate instead of being silently discarded")
	# A second successful commit creates a last-known-good backup of the migrated
	# primary. Corrupting the new primary must quarantine it, recover the backup,
	# and restore that backup as a healthy primary for the next launch.
	_expect(save.save_game({"player": {"gold": 23}, "clock": {"day": 4}}), "Second atomic save creates a recovery backup")
	var corrupt := FileAccess.open(path, FileAccess.WRITE)
	corrupt.store_string("not-json")
	corrupt.close()
	var recovered: Dictionary = save.load_game(ModeRules.GameMode.FREE_ROAM)
	_expect(int(recovered.get("player", {}).get("gold", 0)) == 17, "Corrupt primary recovers the last-known-good backup")
	var recovered_again: Dictionary = save.load_game(ModeRules.GameMode.FREE_ROAM)
	_expect(int(recovered_again.get("player", {}).get("gold", 0)) == 17 and FileAccess.file_exists(path), "Recovered backup is restored as a healthy primary")
	_expect(save.save_game({"player": {"gold": 31}, "clock": {"day": 5}}), "A healthy save is committed before nested-schema recovery testing")
	var malformed_nested := FileAccess.open(path, FileAccess.WRITE)
	malformed_nested.store_string(JSON.stringify({
		"version": 1,
		"mode": int(ModeRules.GameMode.FREE_ROAM),
		"payload": {"player": {"position": "not-a-vector"}, "quest": {"flags": []}},
	}))
	malformed_nested.close()
	var recovered_nested: Dictionary = save.load_game(ModeRules.GameMode.FREE_ROAM)
	_expect(int(recovered_nested.get("player", {}).get("gold", 0)) == 17, "Structurally malformed nested JSON is quarantined and recovers the last-known-good backup")
	_expect(save.save_game({"player": {"gold": 32}, "clock": {"day": 6}}), "A healthy save is committed before payload-type recovery testing")
	var malformed_payload := FileAccess.open(path, FileAccess.WRITE)
	malformed_payload.store_string(JSON.stringify({"version": 1, "mode": int(ModeRules.GameMode.FREE_ROAM), "payload": []}))
	malformed_payload.close()
	var recovered_payload: Dictionary = save.load_game(ModeRules.GameMode.FREE_ROAM)
	_expect(int(recovered_payload.get("player", {}).get("gold", 0)) == 17, "A valid-JSON non-dictionary payload falls back safely without a typed assignment error")
	save.clear_mode(ModeRules.GameMode.ADVENTURE)
	save.clear_mode(ModeRules.GameMode.FREE_ROAM)
