extends Node

const QUEST_DEFINITION: QuestDefinition = preload("res://data/quests/bell_at_dawn.tres")

signal quest_started(quest_id: String)
signal quest_updated(stage: int, objective: String)
signal quest_completed(outcome: String)

const QUEST_SCHEMA_VERSION := 3
# This legacy table describes schema-two saves only. Current progression comes
# exclusively from the QuestStageDefinition resources in `definition`.
const SCHEMA_TWO_REQUIRED_FLAGS := [
	["spoke_maud"],
	["spoke_osric", "spoke_elian", "spoke_mira"],
	["cart_inspected"],
	["harness_examined", "grain_trail_found"],
	["spoke_rowan"],
	["trail_fork_examined", "broken_bridle_found"],
	["tracks_followed"],
	["ruin_fire_examined", "stolen_manifest_found"],
	["west_overlook_scouted", "east_overlook_scouted"],
	["camp_ledger_read", "medicine_cache_examined"],
	["supplies_recovered"],
	["spoke_bren_after_recovery", "spoke_aelis_after_recovery"],
]
var definition: QuestDefinition = QUEST_DEFINITION.duplicate(true) as QuestDefinition
var state := QuestState.new()
# Preserve the public compatibility surface used by HUD, NPC, and acceptance
# callers without retaining a second hard-coded source of truth.
var RECOVERY_STAGE: int:
	get: return definition.recovery_stage
var OUTCOME_STAGE: int:
	get: return definition.outcome_stage
var STAGE_REQUIRED_FLAGS: Array:
	get:
		var authored: Array = []
		for stage_index in range(definition.outcome_stage):
			authored.append(definition.required_flags_for_stage(stage_index))
		return authored
var active: bool:
	get: return state.active
	set(value): state.active = value
var completed: bool:
	get: return state.completed
	set(value): state.completed = value
var stage: int:
	get: return state.stage
	set(value): state.stage = value
var flags: Dictionary:
	get: return state.flags
	set(value): state.flags = value
var outcome: String:
	get: return state.outcome
	set(value): state.outcome = value

func reset() -> void:
	state.reset()

func start() -> void:
	if not GameFlow.rules.quests_enabled or active or completed:
		return
	active = true
	stage = 0
	quest_started.emit(definition.id)
	quest_updated.emit(stage, objective())

func can_mark(flag: String) -> bool:
	if not active or completed:
		return false
	if bool(flags.get(flag, false)):
		return false
	return flag in required_flags_for_stage(stage)

func should_enable_quest_object(flag: String) -> bool:
	# Saved quest progress is the authority for one-shot world clues. World restore
	# can call this after quest restore so a stale object payload never resurrects
	# an already-consumed clue (or disables an unconsumed one).
	return GameFlow.rules.quests_enabled and not flag.is_empty() and not bool(flags.get(flag, false))

func mark(flag: String) -> bool:
	if not can_mark(flag):
		return false
	flags[flag] = true
	_match_progression()
	return true

func choose_outcome(value: String) -> void:
	if completed or not active or stage != OUTCOME_STAGE or not definition.is_allowed_outcome(value):
		return
	outcome = value
	completed = true
	active = false
	quest_completed.emit(value)

func can_recover_supplies(actor: Node) -> bool:
	if not active or completed or stage != RECOVERY_STAGE:
		return false
	var living_bandits: Array[BanditController] = []
	for candidate in get_tree().get_nodes_in_group("damageable"):
		if candidate is BanditController and candidate.state != BanditController.State.DEAD:
			living_bandits.append(candidate)
	# Combat route: once the camp defenders are defeated, the supplies are safe.
	if living_bandits.is_empty():
		return true
	# Stealth route: a crouched player may take the provisions while every living
	# defender remains unaware. Investigating already means the camp has detected
	# evidence of intrusion, so search/chase/attack all block stealth recovery.
	if not _actor_is_stealth_crouched(actor):
		return false
	for bandit in living_bandits:
		if bandit.state in [BanditController.State.INVESTIGATE, BanditController.State.CHASE, BanditController.State.ATTACK]:
			return false
	return true

func _actor_is_stealth_crouched(actor: Node) -> bool:
	if actor is not PlayerController:
		return false
	var player := actor as PlayerController
	# Use the controller's resolved stance, not the shared raw action.  The same
	# Ctrl/right-stick input means "slower gait" on horseback and must not satisfy
	# the on-foot stealth recovery rule.
	return player.mounted_horse == null and player.is_crouching()

func objective() -> String:
	if completed:
		return definition.completed_objective
	if not active:
		return definition.inactive_objective
	return definition.objective_for_stage(stage)

func serialize() -> Dictionary:
	var payload := state.serialize()
	payload["schema_version"] = QUEST_SCHEMA_VERSION
	return payload

func restore(data: Dictionary) -> void:
	var migrated := _migrate_payload(_sanitize_payload(data))
	state.restore(migrated, definition.maximum_stage_index())
	_recompute_stage_from_flags()
	quest_updated.emit(stage, objective())

func _match_progression() -> void:
	if stage < OUTCOME_STAGE and _requirements_met(stage):
		stage += 1
		quest_updated.emit(stage, objective())

func required_flags_for_stage(stage_index: int) -> Array[String]:
	return definition.required_flags_for_stage(stage_index)

func npc_flag_for_stage(npc_id: String) -> String:
	if completed or not GameFlow.rules.quests_enabled:
		return ""
	var authored_stage := stage if active else 0
	var candidate := definition.npc_flag_for_stage(authored_stage, npc_id)
	return "" if candidate.is_empty() or bool(flags.get(candidate, false)) else candidate

func npc_prompt_for_stage(npc_id: String, display_name: String) -> String:
	if active and stage == OUTCOME_STAGE and npc_id == definition.outcome_npc_id:
		return definition.outcome_prompt
	var flag := npc_flag_for_stage(npc_id)
	var authored_stage := stage if active else 0
	return definition.npc_prompt_for_stage(authored_stage, flag, display_name)

func npc_dialogue_for_stage(npc_id: String, contextual_flag := "") -> String:
	var flag := contextual_flag if not contextual_flag.is_empty() else npc_flag_for_stage(npc_id)
	return definition.dialogue_for_flag(flag)

func _requirements_met(stage_index: int) -> bool:
	var required := required_flags_for_stage(stage_index)
	if required.is_empty():
		return false
	for flag in required:
		if not bool(flags.get(flag, false)):
			return false
	return true

func _recompute_stage_from_flags() -> void:
	if completed:
		active = false
		stage = OUTCOME_STAGE
		return
	if not active:
		stage = 0
		return
	var resolved_stage := 0
	while resolved_stage < OUTCOME_STAGE and _requirements_met(resolved_stage):
		resolved_stage += 1
	stage = resolved_stage

func _migrate_payload(data: Dictionary) -> Dictionary:
	var migrated: Dictionary = data.duplicate(true)
	var source_schema := int(migrated.get("schema_version", 1))
	if source_schema >= QUEST_SCHEMA_VERSION:
		return migrated
	var migrated_flags: Dictionary = migrated.get("flags", {}).duplicate(true)
	if source_schema == 2:
		# Schema 2 already used the same 13 chapter boundaries. Preserve the
		# player's reached chapter while seeding only newly-authored prerequisites
		# in chapters they had already completed. Partial current-chapter evidence
		# remains partial instead of being silently granted.
		var schema_two_stage := 0
		while schema_two_stage < OUTCOME_STAGE and _legacy_schema_two_requirements_met(schema_two_stage, migrated_flags):
			schema_two_stage += 1
		if bool(migrated.get("completed", false)) or not str(migrated.get("outcome", "")).is_empty():
			schema_two_stage = OUTCOME_STAGE
			migrated["completed"] = true
			migrated["active"] = false
		_seed_requirements_before(schema_two_stage, migrated_flags)
		migrated["flags"] = migrated_flags
		migrated["stage"] = schema_two_stage
		migrated["schema_version"] = QUEST_SCHEMA_VERSION
		return migrated
	var old_stage := clampi(int(migrated.get("stage", 0)), 0, 5)
	var target_stage := mini(old_stage, 3)
	if bool(migrated_flags.get("cart_inspected", false)):
		target_stage = maxi(target_stage, 3)
	if old_stage >= 4 or bool(migrated_flags.get("tracks_followed", false)):
		target_stage = 7
	if old_stage >= 5 or bool(migrated_flags.get("supplies_recovered", false)):
		target_stage = 11
	if bool(migrated.get("completed", false)) or not str(migrated.get("outcome", "")).is_empty():
		target_stage = OUTCOME_STAGE
		migrated["completed"] = true
		migrated["active"] = false
	_seed_requirements_before(target_stage, migrated_flags)
	migrated["flags"] = migrated_flags
	migrated["stage"] = target_stage
	migrated["schema_version"] = QUEST_SCHEMA_VERSION
	return migrated

func _sanitize_payload(data: Dictionary) -> Dictionary:
	var sanitized := data.duplicate(true)
	for key in ["active", "completed"]:
		if sanitized.has(key) and typeof(sanitized[key]) != TYPE_BOOL:
			sanitized[key] = false
	for key in ["stage", "schema_version"]:
		if sanitized.has(key) and typeof(sanitized[key]) != TYPE_INT and typeof(sanitized[key]) != TYPE_FLOAT:
			sanitized[key] = 0 if key == "stage" else 1
	var cleaned_flags: Dictionary = {}
	var raw_flags: Variant = sanitized.get("flags", {})
	if raw_flags is Dictionary:
		var source_flags: Dictionary = raw_flags
		for flag in source_flags:
			if typeof(source_flags[flag]) == TYPE_BOOL:
				cleaned_flags[str(flag)] = source_flags[flag]
	sanitized["flags"] = cleaned_flags
	var raw_outcome: Variant = sanitized.get("outcome", "")
	sanitized["outcome"] = str(raw_outcome) if typeof(raw_outcome) == TYPE_STRING and (str(raw_outcome).is_empty() or definition.is_allowed_outcome(str(raw_outcome))) else ""
	return sanitized

func _seed_requirements_before(target_stage: int, target_flags: Dictionary) -> void:
	for stage_index in range(clampi(target_stage, 0, OUTCOME_STAGE)):
		for flag in required_flags_for_stage(stage_index):
			target_flags[str(flag)] = true

func _legacy_schema_two_requirements_met(stage_index: int, source_flags: Dictionary) -> bool:
	if stage_index < 0 or stage_index >= SCHEMA_TWO_REQUIRED_FLAGS.size():
		return false
	for flag in SCHEMA_TWO_REQUIRED_FLAGS[stage_index]:
		if not bool(source_flags.get(str(flag), false)):
			return false
	return true
