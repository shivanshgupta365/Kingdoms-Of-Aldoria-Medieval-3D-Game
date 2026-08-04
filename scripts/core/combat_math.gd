class_name CombatMath
extends RefCounted

static func resolve_player_hit(raw_damage: float, blocking: bool, stamina: float) -> Dictionary:
	if not blocking or stamina <= 0.0:
		return {"damage": raw_damage, "stamina": stamina}
	return {
		"damage": raw_damage * 0.18,
		"stamina": maxf(0.0, stamina - raw_damage * 0.55),
	}
