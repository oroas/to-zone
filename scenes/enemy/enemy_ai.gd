extends RefCounted

enum Archetype { ADAPTIVE, RUSHDOWN, FOOTSIES, ZONER, ANTI_AIR }
enum AIState { APPROACH, PRESSURE, BAIT, RETREAT, PUNISH, JUMP_IN, ANTI_AIR, RECOVER }

var state: AIState = AIState.APPROACH
var state_timer: float = 0.0
var bait_cooldown_timer: float = 0.0
var bait_flip_timer: float = 0.0
var bait_step_dir: float = 1.0
var pending_reaction_timer: float = 0.0
var pending_reaction_action: String = ""
var decision_reason: String = "init"
var option_scores: Dictionary = {"PRESSURE": 0, "BAIT": 0, "RETREAT": 0, "JUMP_IN": 0, "ANTI_AIR": 0}


func reset() -> void:
	state = AIState.APPROACH
	state_timer = 0.0
	pending_reaction_timer = 0.0
	pending_reaction_action = ""


func get_profile(archetype: int, tracker: RefCounted) -> Dictionary:
	match archetype:
		Archetype.RUSHDOWN:
			return {"aggression": 0.85, "dodge": 0.25, "jump_in": 0.26, "bait_cd": 3.5, "safe_dist": 34.0}
		Archetype.FOOTSIES:
			return {"aggression": 0.48, "dodge": 0.72, "jump_in": 0.1, "bait_cd": 1.2, "safe_dist": tracker.preferred_safe_dist}
		Archetype.ZONER:
			return {"aggression": 0.28, "dodge": 0.82, "jump_in": 0.08, "bait_cd": 1.6, "safe_dist": 88.0}
		Archetype.ANTI_AIR:
			return {"aggression": 0.55, "dodge": 0.5, "jump_in": 0.12, "bait_cd": 2.0, "safe_dist": 52.0}
		_:
			var whiff_rate: float = tracker.get_whiff_rate()
			var agg := 0.58
			var dodge := 0.5
			if whiff_rate > 0.45:
				agg = 0.78
			elif tracker.est_sande_cd <= 0.0:
				agg = 0.42
				dodge = 0.68
			elif tracker.est_dash_cd > 0.0:
				agg = 0.75
			return {"aggression": agg, "dodge": dodge, "jump_in": 0.18, "bait_cd": 2.2, "safe_dist": tracker.preferred_safe_dist}


func score_options(archetype: int, target: Node2D, enemy: CharacterBody2D, tracker: RefCounted) -> Dictionary:
	var prof := get_profile(archetype, tracker)
	var whiff_rate: float = tracker.get_whiff_rate()
	var player_airborne: bool = target != null and not target.is_on_floor()

	var p_score := int(clampf(prof["aggression"] * 100.0 + whiff_rate * 22.0 + (18.0 if tracker.est_dash_cd > 0.0 else 0.0) - (16.0 if tracker.repeated_approach_alert == "near" else 0.0), 0.0, 100.0))
	var b_score := int(clampf((1.0 - prof["aggression"]) * 65.0 + (22.0 if bait_cooldown_timer <= 0.0 else -45.0) + (15.0 if tracker.predicted_next_move == "attack" else 0.0), 0.0, 100.0))
	var r_score := int(clampf(prof["dodge"] * 70.0 + (32.0 if tracker.last_player_sande_state else 0.0) + (28.0 if (tracker.repeated_approach_alert == "near" or tracker.repeated_approach_alert == "mid") else 0.0) + (14.0 if tracker.est_sande_cd <= 0.0 else 0.0), 0.0, 100.0))
	var j_score := int(clampf(prof["jump_in"] * 115.0 + (18.0 if tracker.passive_time > 2.5 else 0.0) + (12.0 if not enemy.is_on_floor() else 0.0), 0.0, 100.0))
	var a_score := int(clampf((88.0 if player_airborne else 8.0) + (22.0 if archetype == Archetype.ANTI_AIR else 0.0) + (25.0 if tracker.repeated_approach_alert == "air" else 0.0) + (15.0 if tracker.predicted_next_move == "jump" else 0.0), 0.0, 100.0))

	option_scores = {
		"PRESSURE": p_score,
		"BAIT": b_score,
		"RETREAT": r_score,
		"JUMP_IN": j_score,
		"ANTI_AIR": a_score,
	}
	return option_scores


func pick_midrange(archetype: int, target: Node2D, enemy: CharacterBody2D, tracker: RefCounted) -> void:
	var scores := score_options(archetype, target, enemy, tracker)
	var best_option := "PRESSURE"
	var best_score: int = -1
	for opt in scores.keys():
		if scores[opt] > best_score:
			best_score = scores[opt]
			best_option = opt

	decision_reason = "%s (%d%%)" % [best_option.to_lower(), best_score]
	match best_option:
		"ANTI_AIR":
			state = AIState.ANTI_AIR
			state_timer = 0.32
		"RETREAT":
			state = AIState.RETREAT
			state_timer = 0.24
		"JUMP_IN":
			state = AIState.JUMP_IN
			state_timer = 0.5
			if enemy.is_on_floor():
				enemy.velocity.y = enemy.jump_velocity
		"BAIT":
			state = AIState.BAIT
			state_timer = randf_range(0.26, 0.44)
			bait_cooldown_timer = get_profile(archetype, tracker)["bait_cd"]
			bait_flip_timer = 0.12
			bait_step_dir = 1.0
		_:
			state = AIState.PRESSURE
			state_timer = randf_range(0.4, 0.72)


func post_attack(last_hit: bool, combo_count: int, max_combo_hits: int, combo_cooldown: float, archetype: int, tracker: RefCounted) -> float:
	if last_hit and combo_count < max_combo_hits:
		state = AIState.PRESSURE
		state_timer = 0.42
		decision_reason = "combo %d" % combo_count
		return combo_cooldown
	var prof := get_profile(archetype, tracker)
	var roll := randf()
	if roll < prof["aggression"] * 0.6:
		state = AIState.PRESSURE
		state_timer = randf_range(0.32, 0.58)
		decision_reason = "keep pressure"
	elif roll < 0.85:
		state = AIState.RECOVER
		state_timer = randf_range(0.2, 0.4)
		decision_reason = "reset spacing"
	else:
		state = AIState.RETREAT
		state_timer = randf_range(0.18, 0.28)
		decision_reason = "back off"
	return -1.0
