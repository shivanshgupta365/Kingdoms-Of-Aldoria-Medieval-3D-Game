extends Node

signal save_completed(path: String)
signal load_completed(data: Dictionary)
signal save_failed(reason: String)

const SAVE_VERSION := 1

func path_for_mode(mode: ModeRules.GameMode) -> String:
	return "user://free_roam_v1.save" if mode == ModeRules.GameMode.FREE_ROAM else "user://adventure_v1.save"

func has_save(mode: ModeRules.GameMode) -> bool:
	return FileAccess.file_exists(path_for_mode(mode))

func save_game(payload: Dictionary) -> bool:
	if not _validate_payload(payload):
		save_failed.emit("Refusing to write an invalid save payload.")
		return false
	var path := path_for_mode(GameFlow.active_mode)
	var temp_path := path + ".tmp"
	var backup_path := path + ".bak"
	var wrapper := {
		"version": SAVE_VERSION,
		"mode": int(GameFlow.active_mode),
		"saved_at": Time.get_datetime_string_from_system(true),
		"payload": payload,
	}
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file == null:
		save_failed.emit("Unable to open temporary save file.")
		return false
	file.store_string(JSON.stringify(wrapper, "  "))
	file.flush()
	file.close()
	var absolute_path := ProjectSettings.globalize_path(path)
	var absolute_temp := ProjectSettings.globalize_path(temp_path)
	var absolute_backup := ProjectSettings.globalize_path(backup_path)
	if FileAccess.file_exists(path):
		if FileAccess.file_exists(backup_path):
			DirAccess.remove_absolute(absolute_backup)
		DirAccess.copy_absolute(absolute_path, absolute_backup)
	# On macOS this replaces the destination through one atomic filesystem
	# rename. The backup remains a last-known-good recovery point.
	var error := DirAccess.rename_absolute(absolute_temp, absolute_path)
	if error != OK and FileAccess.file_exists(path):
		# Conservative fallback for platforms whose rename implementation refuses
		# replacement. The copied backup prevents a failed commit losing the save.
		DirAccess.remove_absolute(absolute_path)
		error = DirAccess.rename_absolute(absolute_temp, absolute_path)
	if error != OK:
		if not FileAccess.file_exists(path) and FileAccess.file_exists(backup_path):
			DirAccess.copy_absolute(absolute_backup, absolute_path)
		save_failed.emit("Unable to commit save file: %s" % error_string(error))
		return false
	save_completed.emit(path)
	return true

func load_game(mode: ModeRules.GameMode) -> Dictionary:
	var path := path_for_mode(mode)
	var backup_path := path + ".bak"
	var result := _load_path(path, mode, true)
	if not result.is_empty():
		load_completed.emit(result)
		return result
	result = _load_path(backup_path, mode, false)
	if not result.is_empty():
		# Restore the usable backup so the next load starts from a healthy primary.
		DirAccess.copy_absolute(ProjectSettings.globalize_path(backup_path), ProjectSettings.globalize_path(path))
		load_completed.emit(result)
	return result

func _load_path(path: String, mode: ModeRules.GameMode, quarantine: bool) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return _reject_invalid_save(path, quarantine)
	var parsed: Dictionary = parser.data
	var raw_version: Variant = parsed.get("version", 0)
	if not _is_number(raw_version):
		return _reject_invalid_save(path, quarantine)
	var version := int(raw_version)
	if version == 0:
		parsed = _migrate_v0(parsed, mode)
	elif version != SAVE_VERSION:
		return _reject_invalid_save(path, quarantine)
	var raw_mode: Variant = parsed.get("mode", -1)
	if not _is_number(raw_mode) or int(raw_mode) != int(mode):
		return _reject_invalid_save(path, quarantine)
	var payload_value: Variant = parsed.get("payload", {})
	if not _validate_payload(payload_value):
		return _reject_invalid_save(path, quarantine)
	var payload: Dictionary = payload_value
	return payload

func clear_mode(mode: ModeRules.GameMode) -> void:
	var path := path_for_mode(mode)
	for candidate in [path, path + ".tmp", path + ".bak"]:
		if FileAccess.file_exists(candidate):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(candidate))

func _quarantine_corrupt(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	var quarantine_stem := absolute + ".corrupt-%s" % Time.get_unix_time_from_system()
	var quarantine := quarantine_stem
	var suffix := 1
	while FileAccess.file_exists(quarantine):
		quarantine = "%s-%d" % [quarantine_stem, suffix]
		suffix += 1
	DirAccess.rename_absolute(absolute, quarantine)

func _reject_invalid_save(path: String, quarantine: bool) -> Dictionary:
	if quarantine:
		_quarantine_corrupt(path)
	return {}

func _migrate_v0(legacy: Dictionary, mode: ModeRules.GameMode) -> Dictionary:
	var legacy_mode: Variant = legacy.get("mode", int(mode))
	if not _is_number(legacy_mode):
		return {}
	var payload_value: Variant = legacy.get("payload", legacy.get("data", {}))
	if payload_value is not Dictionary:
		return {}
	var payload: Dictionary = payload_value
	# The earliest prototype stored player fields directly in the payload.
	if not payload.has("player") and (payload.has("position") or payload.has("inventory") or payload.has("gold")):
		payload = {"player": payload}
	return {
		"version": SAVE_VERSION,
		"mode": int(legacy_mode),
		"saved_at": str(legacy.get("saved_at", "legacy-v0")),
		"payload": payload,
	}

func _validate_payload(value: Variant) -> bool:
	if value is not Dictionary:
		return false
	var payload: Dictionary = value
	if payload.has("player") and not _validate_player_payload(payload["player"]):
		return false
	if payload.has("world") and not _validate_world_payload(payload["world"]):
		return false
	if payload.has("quest") and not _validate_quest_payload(payload["quest"]):
		return false
	if payload.has("clock") and not _validate_clock_payload(payload["clock"]):
		return false
	return true

func _validate_player_payload(value: Variant) -> bool:
	if value is not Dictionary:
		return false
	var player: Dictionary = value
	if player.has("position") and not _is_vec3_array(player["position"]):
		return false
	for key in ["rotation_y", "camera_yaw", "camera_pitch"]:
		if player.has(key) and not _is_number(player[key]):
			return false
	for key in ["health", "stamina"]:
		if player.has(key) and (not _is_number(player[key]) or float(player[key]) < 0.0):
			return false
	if player.has("gold") and (not _is_whole_number(player["gold"]) or int(player["gold"]) < 0):
		return false
	if player.has("weapon_drawn") and typeof(player["weapon_drawn"]) != TYPE_BOOL:
		return false
	for key in ["mounted_horse_id", "preferred_mount_id", "equipped_weapon_id", "equipped_shield_id"]:
		if player.has(key) and not _is_string(player[key]):
			return false
	if player.has("inventory"):
		if player["inventory"] is not Dictionary:
			return false
		var inventory: Dictionary = player["inventory"]
		for raw_item_id in inventory:
			if not _is_string(raw_item_id):
				return false
			var definition := GameFlow.item_definition(str(raw_item_id))
			var amount: Variant = inventory[raw_item_id]
			if definition == null or not _is_whole_number(amount):
				return false
			var quantity := int(amount)
			if quantity <= 0 or quantity > definition.stack_limit():
				return false
	return true

func _validate_world_payload(value: Variant) -> bool:
	if value is not Dictionary:
		return false
	var world: Dictionary = value
	for collection_key in ["horses", "npcs", "bandits", "gatherables", "doors", "quest_objects"]:
		if not world.has(collection_key):
			continue
		if world[collection_key] is not Array:
			return false
		for entry_value in world[collection_key]:
			if not _validate_world_entry(entry_value):
				return false
	return true

func _validate_world_entry(value: Variant) -> bool:
	if value is not Dictionary:
		return false
	var entry: Dictionary = value
	for key in ["position", "target", "schedule_destination", "investigate_target"]:
		if entry.has(key) and not _is_vec3_array(entry[key]):
			return false
	for key in ["rotation_y", "rotation_z", "stamina", "line_index", "wander_timer", "state", "health", "patrol_index", "investigate_timer", "respawn_remaining"]:
		if entry.has(key) and not _is_number(entry[key]):
			return false
	for key in ["follow_player", "looted", "enabled", "open"]:
		if entry.has(key) and typeof(entry[key]) != TYPE_BOOL:
			return false
	for key in ["id", "schedule_period", "prompt"]:
		if entry.has(key) and not _is_string(entry[key]):
			return false
	if entry.has("merchant_stock"):
		if entry["merchant_stock"] is not Array:
			return false
		for stock_value in entry["merchant_stock"]:
			if stock_value is not Dictionary:
				return false
			var stock: Dictionary = stock_value
			if stock.has("id") and not _is_string(stock["id"]):
				return false
			if stock.has("price"):
				if not _is_whole_number(stock["price"]) or int(stock["price"]) < 1:
					return false
			if stock.has("stock"):
				if not _is_whole_number(stock["stock"]) or int(stock["stock"]) < 0:
					return false
	return true

func _validate_quest_payload(value: Variant) -> bool:
	if value is not Dictionary:
		return false
	var quest: Dictionary = value
	for key in ["active", "completed"]:
		if quest.has(key) and typeof(quest[key]) != TYPE_BOOL:
			return false
	for key in ["stage", "schema_version"]:
		if quest.has(key) and not _is_number(quest[key]):
			return false
	if quest.has("outcome"):
		if not _is_string(quest["outcome"]) or str(quest["outcome"]) not in ["", "Mercy", "Justice"]:
			return false
	if quest.has("flags"):
		if quest["flags"] is not Dictionary:
			return false
		var flags: Dictionary = quest["flags"]
		for flag_value in flags.values():
			if typeof(flag_value) != TYPE_BOOL:
				return false
	return true

func _validate_clock_payload(value: Variant) -> bool:
	if value is not Dictionary:
		return false
	var clock: Dictionary = value
	if clock.has("hour"):
		if not _is_number(clock["hour"]):
			return false
		var hour := float(clock["hour"])
		if hour < 0.0 or hour >= 24.0:
			return false
	if clock.has("day"):
		if not _is_whole_number(clock["day"]) or int(clock["day"]) < 1:
			return false
	if clock.has("weather_timer"):
		if not _is_number(clock["weather_timer"]):
			return false
		var weather_timer := float(clock["weather_timer"])
		if weather_timer <= 0.0 or weather_timer > 180.0:
			return false
	if clock.has("weather"):
		if not _is_string(clock["weather"]) or str(clock["weather"]) not in ["clear", "overcast", "rain"]:
			return false
	return true

func _is_vec3_array(value: Variant) -> bool:
	if value is not Array:
		return false
	var coordinates: Array = value
	if coordinates.size() != 3:
		return false
	for coordinate in coordinates:
		if not _is_number(coordinate):
			return false
	return true

func _is_number(value: Variant) -> bool:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return false
	var numeric := float(value)
	return not is_nan(numeric) and not is_inf(numeric)

func _is_whole_number(value: Variant) -> bool:
	return _is_number(value) and is_equal_approx(float(value), roundf(float(value)))

func _is_string(value: Variant) -> bool:
	return typeof(value) == TYPE_STRING or typeof(value) == TYPE_STRING_NAME
