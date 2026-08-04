class_name QuestDurationModel
extends RefCounted

# This is the authored, stage-valid walking route used by the clean-save route
# driver. Transit points at the bridge are explicit because a straight-line
# distance through the Alder River would under-report the journey and describe a
# route the player cannot actually walk. Every other point is a live NPC or
# QuestInteractable position in WorldBuilder.
const REFERENCE_ROUTE := [
	{"label":"Clean-save spawn", "position":Vector2(0,18), "flag":""},
	{"label":"Steward Maud", "position":Vector2(2,15), "flag":"spoke_maud"},
	{"label":"Tomas", "position":Vector2(8,5), "flag":"spoke_tomas"},
	{"label":"Elian", "position":Vector2(24,-12), "flag":"spoke_elian"},
	{"label":"Osric", "position":Vector2(40,25), "flag":"spoke_osric"},
	{"label":"Corin", "position":Vector2(58,34), "flag":"spoke_corin"},
	{"label":"Agnes", "position":Vector2(-22,-13), "flag":"spoke_agnes"},
	{"label":"Mira", "position":Vector2(-42,-4), "flag":"spoke_mira"},
	{"label":"Alden", "position":Vector2(-78,8), "flag":"spoke_alden"},
	{"label":"Abandoned Supply Cart", "position":Vector2(-3,-78), "flag":"cart_inspected"},
	{"label":"Cut Cart Harness", "position":Vector2(-9,-83), "flag":"harness_examined"},
	{"label":"Spilled Grain Trail", "position":Vector2(11,-88), "flag":"grain_trail_found"},
	{"label":"Torn Loomcloth", "position":Vector2(-34,-69), "flag":"loomcloth_scrap_found"},
	{"label":"Rowan", "position":Vector2(-18,-45), "flag":"spoke_rowan"},
	{"label":"Rowan Trail Fork", "position":Vector2(25,-94), "flag":"trail_fork_examined"},
	{"label":"Broken Bridle Sign", "position":Vector2(36,-101), "flag":"broken_bridle_found"},
	{"label":"Alderwood Tracks", "position":Vector2(47,-105), "flag":"tracks_followed"},
	{"label":"Helena", "position":Vector2(-45,37), "flag":"spoke_helena_tracks"},
	{"label":"Cold Raider Fire", "position":Vector2(122,-78), "flag":"ruin_fire_examined"},
	{"label":"Stolen Cart Manifest", "position":Vector2(140,-78), "flag":"stolen_manifest_found"},
	{"label":"Alderwatch Signal Chart", "position":Vector2(208,-182), "flag":"signal_chart_found"},
	{"label":"East Camp Overlook", "position":Vector2(125,-110), "flag":"east_overlook_scouted"},
	{"label":"West Camp Overlook", "position":Vector2(62,-119), "flag":"west_overlook_scouted"},
	{"label":"Alden with manifest", "position":Vector2(-78,8), "flag":"spoke_alden_manifest"},
	{"label":"Bridge east threshold", "position":Vector2(-70,8), "flag":""},
	{"label":"Bridge west threshold", "position":Vector2(-102,8), "flag":""},
	{"label":"Abandoned River Landing", "position":Vector2(-104,-168), "flag":"river_landing_searched"},
	{"label":"Bridge west return", "position":Vector2(-102,8), "flag":""},
	{"label":"Bridge east return", "position":Vector2(-70,8), "flag":""},
	{"label":"Bandit Ledger", "position":Vector2(87,-141), "flag":"camp_ledger_read"},
	{"label":"Empty Medicine Cache", "position":Vector2(99,-136), "flag":"medicine_cache_examined"},
	{"label":"Tomas with ledger", "position":Vector2(8,5), "flag":"spoke_tomas_ledger"},
	{"label":"Stolen Supplies", "position":Vector2(96,-139), "flag":"supplies_recovered"},
	{"label":"Bren", "position":Vector2(-8,-35), "flag":"spoke_bren_after_recovery"},
	{"label":"Osric after recovery", "position":Vector2(40,25), "flag":"spoke_osric_after_recovery"},
	{"label":"Corin after recovery", "position":Vector2(58,34), "flag":"spoke_corin_after_recovery"},
	{"label":"Aelis", "position":Vector2(-42,62), "flag":"spoke_aelis_after_recovery"},
	{"label":"Helena after recovery", "position":Vector2(-45,37), "flag":"spoke_helena_after_recovery"},
	{"label":"Maud judgement", "position":Vector2(2,15), "flag":""},
]

const MINIMUM_AUTHORED_ROUTE_METRES := 2500.0
const MAXIMUM_AUTHORED_ROUTE_METRES := 4000.0
const MINIMUM_EXPECTED_MINUTES := 30.0
const MAXIMUM_EXPECTED_MINUTES := 45.0

static func reference_distance_metres() -> float:
	var distance := 0.0
	for index in range(1, REFERENCE_ROUTE.size()):
		var previous: Vector2 = REFERENCE_ROUTE[index - 1]["position"]
		var current: Vector2 = REFERENCE_ROUTE[index]["position"]
		distance += previous.distance_to(current)
	return distance

static func interaction_count() -> int:
	var count := 0
	for waypoint in REFERENCE_ROUTE:
		if not str(waypoint["flag"]).is_empty():
			count += 1
	return count

static func estimate_minutes() -> Dictionary:
	var distance := reference_distance_metres()
	var interactions := interaction_count()
	# Lower bound: a focused first-time player walks at the controller's full
	# authored 4.2 m/s pace, reads each evidence beat for ten seconds, spends ten
	# seconds searching/positioning at each beat, takes six minutes to resolve the
	# four-defender camp, and 3.5 minutes reviewing evidence and choosing judgement.
	var lower_seconds := (
		distance / 4.2
		+ float(interactions) * 10.0
		+ float(interactions) * 10.0
		+ 360.0
		+ 210.0
	)
	# Upper bound: an exploratory player averages 3 m/s through interiors, forest,
	# bridge, and camp, reads for fifteen seconds, searches/frames each clue for
	# fourteen seconds, takes eight minutes on stealth/combat, and five minutes on
	# inventory, journal, route choice, and the final moral decision.
	var upper_seconds := (
		distance / 3.0
		+ float(interactions) * 15.0
		+ float(interactions) * 14.0
		+ 480.0
		+ 300.0
	)
	return {
		"distance_metres": distance,
		"interaction_count": interactions,
		"lower_minutes": lower_seconds / 60.0,
		"upper_minutes": upper_seconds / 60.0,
	}

static func acceptance_errors() -> Array[String]:
	var errors: Array[String] = []
	var estimate := estimate_minutes()
	var distance := float(estimate["distance_metres"])
	var lower := float(estimate["lower_minutes"])
	var upper := float(estimate["upper_minutes"])
	if distance < MINIMUM_AUTHORED_ROUTE_METRES or distance > MAXIMUM_AUTHORED_ROUTE_METRES:
		errors.append("Authored walking route %.1fm is outside %.0f-%.0fm" % [distance, MINIMUM_AUTHORED_ROUTE_METRES, MAXIMUM_AUTHORED_ROUTE_METRES])
	if int(estimate["interaction_count"]) != 33:
		errors.append("Duration model must cover all 33 ordered progression interactions")
	if lower < MINIMUM_EXPECTED_MINUTES:
		errors.append("Focused first-time estimate %.1f minutes is below 30 minutes" % lower)
	if upper > MAXIMUM_EXPECTED_MINUTES:
		errors.append("Exploratory estimate %.1f minutes exceeds 45 minutes" % upper)
	if upper <= lower:
		errors.append("Exploratory estimate must exceed the focused lower bound")
	return errors
