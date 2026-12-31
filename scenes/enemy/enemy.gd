extends CharacterBody2D

enum BotMode { AI, IDLE, JUMPING, ATTACKING }
enum Archetype { ADAPTIVE, RUSHDOWN, FOOTSIES, ZONER, ANTI_AIR }
enum AIState { APPROACH, PRESSURE, BAIT, RETREAT, PUNISH, JUMP_IN, ANTI_AIR, RECOVER }
enum AttackPhase { NONE, STARTUP, ACTIVE, RECOVERY }

@export_group("Movement")
@export var move_speed: float = 115.0
@export var acceleration: float = 1350.0
@export var deceleration: float = 1400.0
@export var jump_velocity: float = -345.0
@export var gravity: float = 1180.0
@export var juggle_gravity_multiplier: float = 0.65
@export var knockback_friction: float = 780.0
@export var air_drag: float = 150.0
@export var bot_mode: BotMode = BotMode.AI
@export var archetype: Archetype = Archetype.ADAPTIVE

@export_group("Dash")
@export var dash_speed: float = 340.0
@export var dash_duration: float = 0.14
@export var dash_cooldown: float = 0.42
@export var dash_distance: float = 82.0

@export_group("Combat")
@export var attack_range: float = 26.0
@export var bait_range: float = 60.0
@export var attack_cooldown: float = 0.42
@export var combo_cooldown: float = 0.08
@export var max_combo_hits: int = 3
@export var hitstun_duration: float = 0.22
@export var hitstop_duration: float = 0.07

@export_group("AI Tuning")
@export var reaction_delay: float = 0.2
@export var window_size: int = 20

@export_group("Visuals")
@export var flash_duration: float = 0.22
@export var base_color: Color = Color(0, 0, 0, 1)
@export var hit_flash_color: Color = Color(1.0, 0.15, 0.15, 1)

const MOVES := {
	"neutral": {
		"startup": 0.035,
		"active": 0.06,
		"recovery": 0.1,
		"hit_recovery": 0.04,
		"offset": Vector2(16.0, -20.0),
		"knockback": Vector2(170.0, -75.0),
		"hitstun": 0.22,
	},
	"down": {
		"startup": 0.05,
		"active": 0.07,
		"recovery": 0.13,
		"hit_recovery": 0.06,
		"offset": Vector2(6.0, -4.0),
		"knockback": Vector2(100.0, -330.0),
		"hitstun": 0.32,
	},
	"up": {
		"startup": 0.04,
		"active": 0.07,
		"recovery": 0.11,
		"hit_recovery": 0.05,
		"offset": Vector2(6.0, -38.0),
		"knockback": Vector2(100.0, 330.0),
		"hitstun": 0.28,
	},
}

@onready var _visual: ColorRect = $Visual
@onready var _attack_area: Area2D = $AttackHitbox
@onready var _attack_shape: CollisionShape2D = $AttackHitbox/CollisionShape2D
@onready var _attack_visual: ColorRect = $AttackHitbox/Visual

var _target: Node2D = null
var _facing_direction: float = -1.0
var _flash_timer: float = 0.0
var _hitstun_timer: float = 0.0

var _is_dashing: bool = false
var _dash_timer: float = 0.0
var _dash_cooldown_timer: float = 0.0
var _dash_direction: float = -1.0

var _attack_phase: AttackPhase = AttackPhase.NONE
var _attack_timer: float = 0.0
var _attack_cooldown_timer: float = 0.0
var _current_move_name: String = "neutral"
var _hit_targets: Array[Node] = []
var _last_attack_hit: bool = false
var _combo_count: int = 0
var _combo_hits_taken: int = 0
var _can_wall_bounce: bool = false
var _can_ground_bounce: bool = false

var _ai_state: AIState = AIState.APPROACH
var _state_timer: float = 0.0
var _bait_cooldown_timer: float = 0.0
var _bait_flip_timer: float = 0.0
var _bait_step_dir: float = 1.0
var _pending_reaction_timer: float = 0.0
var _pending_reaction_action: String = ""
var _conditioning_counter: int = 0

var debug_enabled: bool = true
var debug_target_pos: Vector2 = Vector2.ZERO
var _decision_reason: String = "init"

var tracked_passive_time: float = 0.0
var tracked_approaches: int = 0
var tracked_approach_areas: Dictionary = {"near": 0, "mid": 0, "far": 0, "air": 0}
var tracked_attacks: int = 0
var tracked_whiffs: int = 0
var tracked_dashes: int = 0
var tracked_jumps: int = 0
var tracked_sandes: int = 0
var est_player_attack_cd: float = 0.0
var est_player_dash_cd: float = 0.0
var est_player_sande_cd: float = 0.0

var _action_history: Array[String] = []
var _approach_history: Array[String] = []
var _ngram_counts: Dictionary = {}
var _hit_distances: Array[float] = []
var _repeated_approach_alert: String = "none"
var _predicted_next_move: String = "none"
var _preferred_safe_dist: float = 54.0
var _option_scores: Dictionary = {"PRESSURE": 0, "BAIT": 0, "RETREAT": 0, "JUMP_IN": 0, "ANTI_AIR": 0}

var _player_attack_pending: bool = false
var _player_attack_pending_timer: float = 0.0
var _player_was_approaching: bool = false
var _last_player_sande_state: bool = false


func _ready() -> void:
	randomize()
	_visual.color = base_color
	_attack_visual.visible = false
	_target = get_parent().get_node_or_null("Player")
	_update_facing()


func _physics_process(delta: float) -> void:
	if _attack_cooldown_timer > 0.0:
		_attack_cooldown_timer -= delta
	if _dash_cooldown_timer > 0.0:
		_dash_cooldown_timer -= delta
	if _hitstun_timer > 0.0:
		_hitstun_timer -= delta
		if _hitstun_timer <= 0.0:
			_combo_hits_taken = 0
			_can_wall_bounce = false
			_can_ground_bounce = false
			_notify_combo(0)
	if _state_timer > 0.0:
		_state_timer -= delta
	if _bait_cooldown_timer > 0.0:
		_bait_cooldown_timer -= delta

	_update_player_tracking(delta)

	if not is_on_floor():
		var grav_mult := juggle_gravity_multiplier if _hitstun_timer > 0.0 else 1.0
		velocity.y += gravity * grav_mult * delta

	if _hitstun_timer > 0.0:
		var drag := knockback_friction if is_on_floor() else air_drag
		velocity.x = move_toward(velocity.x, 0.0, drag * delta)
		_handle_bounces()
	elif _is_dashing:
		_dash_timer -= delta
		velocity.x = _dash_direction * dash_speed
		if _dash_timer <= 0.0:
			_is_dashing = false
			_dash_cooldown_timer = dash_cooldown
			velocity.x = _dash_direction * move_speed * 0.65
	elif _attack_phase != AttackPhase.NONE:
		velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
		_update_attack(delta)
	else:
		match bot_mode:
			BotMode.AI:
				_run_ai(delta)
			BotMode.IDLE:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
			BotMode.JUMPING:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
				if is_on_floor():
					velocity.y = jump_velocity
			BotMode.ATTACKING:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
				if _attack_cooldown_timer <= 0.0:
					_start_attack("neutral")

	move_and_slide()
	if debug_enabled:
		queue_redraw()


func _handle_bounces() -> void:
	if _can_wall_bounce and is_on_wall() and absf(velocity.x) > 100.0:
		velocity.x = -velocity.x * 0.72
		velocity.y = minf(velocity.y, -180.0)
		_can_wall_bounce = false
		_request_shake(4.0, 0.12)
	if _can_ground_bounce and is_on_floor() and velocity.y > 160.0:
		velocity.y = -240.0
		_can_ground_bounce = false
		_request_shake(4.5, 0.14)


func _update_attack(delta: float) -> void:
	_attack_timer -= delta
	var move: Dictionary = MOVES[_current_move_name]
	match _attack_phase:
		AttackPhase.STARTUP:
			if _attack_timer <= 0.0:
				_attack_phase = AttackPhase.ACTIVE
				_attack_timer = move["active"]
				_attack_visual.visible = true
				_check_attack_hits()
		AttackPhase.ACTIVE:
			_check_attack_hits()
			if _attack_timer <= 0.0:
				_attack_phase = AttackPhase.RECOVERY
				_attack_visual.visible = false
				_attack_timer = move["hit_recovery"] if _last_attack_hit else move["recovery"]
		AttackPhase.RECOVERY:
			if _attack_timer <= 0.0:
				_attack_phase = AttackPhase.NONE
				_attack_visual.visible = false
				_attack_cooldown_timer = combo_cooldown if _last_attack_hit else attack_cooldown
				_update_facing()
				_post_attack_decision()


func _draw() -> void:
	if not debug_enabled:
		return
	var local_target := to_local(debug_target_pos)
	draw_line(Vector2(0, -16), local_target + Vector2(0, -16), Color(0.2, 1.0, 0.3, 0.8), 1.5)
	draw_circle(local_target + Vector2(0, -16), 3.0, Color(1.0, 0.9, 0.2, 0.9))


func _process(delta: float) -> void:
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0:
			_visual.color = base_color


func set_mode(new_mode: BotMode) -> void:
	bot_mode = new_mode
	_is_dashing = false
	_ai_state = AIState.APPROACH
	_state_timer = 0.0
	_pending_reaction_timer = 0.0
	_pending_reaction_action = ""


func set_archetype(new_archetype: Archetype) -> void:
	archetype = new_archetype
	_ai_state = AIState.APPROACH
	_state_timer = 0.0
	_pending_reaction_timer = 0.0
	_pending_reaction_action = ""


func reset_state(spawn_pos: Vector2) -> void:
	global_position = spawn_pos
	velocity = Vector2.ZERO
	_attack_phase = AttackPhase.NONE
	_attack_visual.visible = false
	_is_dashing = false
	_dash_timer = 0.0
	_dash_cooldown_timer = 0.0
	_attack_cooldown_timer = 0.0
	_hitstun_timer = 0.0
	_flash_timer = 0.0
	_combo_count = 0
	_combo_hits_taken = 0
	_can_wall_bounce = false
	_can_ground_bounce = false
	_ai_state = AIState.APPROACH
	_state_timer = 0.0
	_pending_reaction_timer = 0.0
	_pending_reaction_action = ""
	_visual.color = base_color
	_update_facing()


func _record_player_action(action: String) -> void:
	if not _action_history.is_empty():
		var prev := _action_history[-1]
		var key := "%s->%s" % [prev, action]
		_ngram_counts[key] = _ngram_counts.get(key, 0) + 1
	_action_history.append(action)
	if _action_history.size() > window_size:
		_action_history.pop_front()
	_update_prediction(action)


func _update_prediction(last_action: String) -> void:
	var best_next := "none"
	var best_count := 0
	var prefix := "%s->" % last_action
	for key in _ngram_counts.keys():
		if key.begins_with(prefix):
			var count: int = _ngram_counts[key]
			if count > best_count:
				best_count = count
				best_next = key.trim_prefix(prefix)
	_predicted_next_move = best_next


func _update_player_tracking(delta: float) -> void:
	est_player_attack_cd = maxf(est_player_attack_cd - delta, 0.0)
	est_player_dash_cd = maxf(est_player_dash_cd - delta, 0.0)
	est_player_sande_cd = maxf(est_player_sande_cd - delta, 0.0)

	if _target == null:
		return

	var dx := _target.global_position.x - global_position.x
	var dist := absf(dx)
	var dir_to_player := signf(dx) if dx != 0.0 else _facing_direction
	var player_moving_toward := (
		(dir_to_player < 0.0 and Input.is_action_pressed("move_right")) or
		(dir_to_player > 0.0 and Input.is_action_pressed("move_left"))
	)
	var player_attacking := Input.is_action_just_pressed("attack")
	var player_dashing := Input.is_action_just_pressed("dash")
	var player_jumping := Input.is_action_just_pressed("jump")
	var player_sande := Input.is_action_just_pressed("sandevistan")

	if player_attacking:
		tracked_attacks += 1
		est_player_attack_cd = 0.15
		_player_attack_pending = true
		_player_attack_pending_timer = 0.2
		_record_player_action("attack")

	if _player_attack_pending:
		_player_attack_pending_timer -= delta
		if _player_attack_pending_timer <= 0.0:
			tracked_whiffs += 1
			_player_attack_pending = false

	if player_dashing:
		tracked_dashes += 1
		est_player_dash_cd = 0.14
		_record_player_action("dash")

	if player_jumping:
		tracked_jumps += 1
		_record_player_action("jump")

	if player_sande:
		tracked_sandes += 1
		est_player_sande_cd = 4.0
		_record_player_action("sandy")

	var is_approaching := player_moving_toward or player_dashing
	if is_approaching and not _player_was_approaching:
		tracked_approaches += 1
		var zone := "far"
		if not _target.is_on_floor():
			zone = "air"
		elif dist <= bait_range:
			zone = "near"
		elif dist <= dash_distance:
			zone = "mid"
		tracked_approach_areas[zone] += 1
		_approach_history.append(zone)
		if _approach_history.size() > 6:
			_approach_history.pop_front()
		_detect_repeated_approach()
	_player_was_approaching = is_approaching

	if not player_moving_toward and not player_attacking and not player_dashing and not player_jumping:
		tracked_passive_time += delta

	_last_player_sande_state = Engine.time_scale < 0.5


func _detect_repeated_approach() -> void:
	if _approach_history.size() < 3:
		_repeated_approach_alert = "none"
		return
	var last := _approach_history[-1]
	if _approach_history[-2] == last and _approach_history[-3] == last:
		_repeated_approach_alert = last
	else:
		_repeated_approach_alert = "none"


func _get_top_habit() -> String:
	if _action_history.is_empty():
		return "none"
	var counts: Dictionary = {}
	for a in _action_history:
		counts[a] = counts.get(a, 0) + 1
	var top := "none"
	var top_count := 0
	for a in counts.keys():
		if counts[a] > top_count:
			top_count = counts[a]
			top = a
	return top


func _get_whiff_rate() -> float:
	if tracked_attacks == 0:
		return 0.0
	return float(tracked_whiffs) / float(tracked_attacks)


func _get_effective_profile() -> Dictionary:
	match archetype:
		Archetype.RUSHDOWN:
			return {"aggression": 0.85, "dodge": 0.25, "jump_in": 0.26, "bait_cd": 3.5, "safe_dist": 34.0}
		Archetype.FOOTSIES:
			return {"aggression": 0.48, "dodge": 0.72, "jump_in": 0.1, "bait_cd": 1.2, "safe_dist": _preferred_safe_dist}
		Archetype.ZONER:
			return {"aggression": 0.28, "dodge": 0.82, "jump_in": 0.08, "bait_cd": 1.6, "safe_dist": 88.0}
		Archetype.ANTI_AIR:
			return {"aggression": 0.55, "dodge": 0.5, "jump_in": 0.12, "bait_cd": 2.0, "safe_dist": 52.0}
		_:
			var whiff_rate := _get_whiff_rate()
			var agg := 0.58
			var dodge := 0.5
			if whiff_rate > 0.45:
				agg = 0.78
				_decision_reason = "high whiff rate"
			elif est_player_sande_cd <= 0.0:
				agg = 0.42
				dodge = 0.68
				_decision_reason = "sandy ready"
			elif est_player_dash_cd > 0.0:
				agg = 0.75
				_decision_reason = "dash on cd"
			return {"aggression": agg, "dodge": dodge, "jump_in": 0.18, "bait_cd": 2.2, "safe_dist": _preferred_safe_dist}


func _post_attack_decision() -> void:
	if _last_attack_hit and _combo_count < max_combo_hits:
		_attack_cooldown_timer = combo_cooldown
		_ai_state = AIState.PRESSURE
		_state_timer = 0.42
		_decision_reason = "combo %d" % _combo_count
		return
	_combo_count = 0
	var prof := _get_effective_profile()
	var roll := randf()
	if roll < prof["aggression"] * 0.6:
		_ai_state = AIState.PRESSURE
		_state_timer = randf_range(0.32, 0.58)
		_decision_reason = "keep pressure"
	elif roll < 0.85:
		_ai_state = AIState.RECOVER
		_state_timer = randf_range(0.2, 0.4)
		_decision_reason = "reset spacing"
	else:
		_ai_state = AIState.RETREAT
		_state_timer = randf_range(0.18, 0.28)
		_decision_reason = "back off"


func _score_options() -> Dictionary:
	var prof := _get_effective_profile()
	var whiff_rate := _get_whiff_rate()
	var player_airborne: bool = _target != null and not _target.is_on_floor()

	var p_score := int(clampf(prof["aggression"] * 100.0 + whiff_rate * 22.0 + (18.0 if est_player_dash_cd > 0.0 else 0.0) - (16.0 if _repeated_approach_alert == "near" else 0.0), 0.0, 100.0))
	var b_score := int(clampf((1.0 - prof["aggression"]) * 65.0 + (22.0 if _bait_cooldown_timer <= 0.0 else -45.0) + (15.0 if _predicted_next_move == "attack" else 0.0), 0.0, 100.0))
	var r_score := int(clampf(prof["dodge"] * 70.0 + (32.0 if _last_player_sande_state else 0.0) + (28.0 if (_repeated_approach_alert == "near" or _repeated_approach_alert == "mid") else 0.0) + (14.0 if est_player_sande_cd <= 0.0 else 0.0), 0.0, 100.0))
	var j_score := int(clampf(prof["jump_in"] * 115.0 + (18.0 if tracked_passive_time > 2.5 else 0.0) + (12.0 if not is_on_floor() else 0.0), 0.0, 100.0))
	var a_score := int(clampf((88.0 if player_airborne else 8.0) + (22.0 if archetype == Archetype.ANTI_AIR else 0.0) + (25.0 if _repeated_approach_alert == "air" else 0.0) + (15.0 if _predicted_next_move == "jump" else 0.0), 0.0, 100.0))

	_option_scores = {
		"PRESSURE": p_score,
		"BAIT": b_score,
		"RETREAT": r_score,
		"JUMP_IN": j_score,
		"ANTI_AIR": a_score,
	}
	return _option_scores


func _pick_midrange_state() -> void:
	var scores := _score_options()
	var best_option := "PRESSURE"
	var best_score: int = -1
	for opt in scores.keys():
		if scores[opt] > best_score:
			best_score = scores[opt]
			best_option = opt

	_decision_reason = "%s (%d%%)" % [best_option.to_lower(), best_score]
	match best_option:
		"ANTI_AIR":
			_ai_state = AIState.ANTI_AIR
			_state_timer = 0.32
		"RETREAT":
			_ai_state = AIState.RETREAT
			_state_timer = 0.24
		"JUMP_IN":
			_ai_state = AIState.JUMP_IN
			_state_timer = 0.5
			if is_on_floor():
				velocity.y = jump_velocity
		"BAIT":
			_ai_state = AIState.BAIT
			_state_timer = randf_range(0.26, 0.44)
			_bait_cooldown_timer = _get_effective_profile()["bait_cd"]
			_bait_flip_timer = 0.12
			_bait_step_dir = 1.0
		_:
			_ai_state = AIState.PRESSURE
			_state_timer = randf_range(0.4, 0.72)


func _run_ai(delta: float) -> void:
	if _target == null:
		velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
		return

	var dx := _target.global_position.x - global_position.x
	var dist := absf(dx)
	var dir_to_player := signf(dx) if dx != 0.0 else _facing_direction
	var prof := _get_effective_profile()

	_facing_direction = dir_to_player
	_update_facing()

	if _last_player_sande_state and _ai_state != AIState.RETREAT:
		_ai_state = AIState.RETREAT
		_state_timer = 0.35
		_decision_reason = "evade sandy"
		if is_on_floor() and randf() < 0.35:
			velocity.y = jump_velocity

	if _pending_reaction_timer > 0.0:
		_pending_reaction_timer -= delta
		if _pending_reaction_timer <= 0.0:
			if _pending_reaction_action == "retreat":
				_ai_state = AIState.RETREAT
				_state_timer = 0.22
				_decision_reason = "react attack"
				if _dash_cooldown_timer <= 0.0:
					_start_dash(-dir_to_player)
					return
			elif _pending_reaction_action == "anti_air":
				_ai_state = AIState.ANTI_AIR
				_state_timer = 0.3
				_decision_reason = "react jump"

	var player_moving_toward := (
		(dir_to_player < 0.0 and Input.is_action_pressed("move_right")) or
		(dir_to_player > 0.0 and Input.is_action_pressed("move_left"))
	)

	if Input.is_action_just_pressed("attack") and dist <= bait_range and _pending_reaction_timer <= 0.0:
		if randf() < prof["dodge"]:
			_pending_reaction_action = "retreat"
			_pending_reaction_timer = reaction_delay * (0.7 if _get_whiff_rate() > 0.4 else 1.0)
	elif Input.is_action_just_pressed("jump") and dist <= bait_range + 16.0 and _pending_reaction_timer <= 0.0:
		if archetype == Archetype.ANTI_AIR or _predicted_next_move == "jump" or randf() < 0.35:
			_pending_reaction_action = "anti_air"
			_pending_reaction_timer = reaction_delay * 0.75

	match _ai_state:
		AIState.RETREAT:
			if _state_timer <= 0.0:
				_ai_state = AIState.PUNISH if randf() < 0.72 else AIState.PRESSURE
				_state_timer = randf_range(0.28, 0.48)
				_decision_reason = "punish window"
		AIState.PUNISH:
			if _state_timer <= 0.0 or dist > bait_range + 28.0:
				_ai_state = AIState.APPROACH
		AIState.BAIT:
			if dist > bait_range + 18.0 or _state_timer <= 0.0:
				_ai_state = AIState.PRESSURE if randf() < prof["aggression"] else AIState.APPROACH
				_state_timer = randf_range(0.35, 0.65)
		AIState.PRESSURE:
			if _state_timer <= 0.0 or dist > bait_range + 26.0:
				_ai_state = AIState.APPROACH
		AIState.JUMP_IN:
			if is_on_floor() and _state_timer < 0.4:
				_ai_state = AIState.PRESSURE
				_state_timer = 0.4
		AIState.ANTI_AIR:
			if _state_timer <= 0.0:
				_ai_state = AIState.APPROACH
		AIState.RECOVER:
			if _state_timer <= 0.0:
				_ai_state = AIState.APPROACH
		AIState.APPROACH:
			if dist <= bait_range and dist > attack_range:
				_pick_midrange_state()

	debug_target_pos = Vector2(_target.global_position.x, global_position.y)
	var accel := acceleration if is_on_floor() else air_drag
	match _ai_state:
		AIState.APPROACH:
			if archetype == Archetype.ZONER and dist < prof["safe_dist"]:
				debug_target_pos = Vector2(global_position.x - dir_to_player * 40.0, global_position.y)
				velocity.x = move_toward(velocity.x, -dir_to_player * move_speed, accel * delta)
			elif dist >= dash_distance and _dash_cooldown_timer <= 0.0:
				_start_dash(dir_to_player)
			elif dist > attack_range:
				velocity.x = move_toward(velocity.x, dir_to_player * move_speed, accel * delta)
			else:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
				if _attack_cooldown_timer <= 0.0:
					_start_attack("neutral")

		AIState.PRESSURE:
			if dist > attack_range:
				if dist >= attack_range + 28.0 and _dash_cooldown_timer <= 0.0 and randf() < 0.14:
					_start_dash(dir_to_player)
				else:
					velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 1.18, accel * delta)
			else:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
				if _attack_cooldown_timer <= 0.0:
					var move_choice := "down" if randf() < 0.25 else "neutral"
					_start_attack(move_choice)

		AIState.BAIT:
			_bait_flip_timer -= delta
			if _bait_flip_timer <= 0.0:
				_bait_flip_timer = randf_range(0.11, 0.18)
				_bait_step_dir *= -1.0
			var desired_dir := -dir_to_player if player_moving_toward else (dir_to_player * _bait_step_dir)
			debug_target_pos = Vector2(global_position.x + desired_dir * 24.0, global_position.y)
			velocity.x = move_toward(velocity.x, desired_dir * move_speed * 0.85, accel * delta)

		AIState.RETREAT:
			debug_target_pos = Vector2(global_position.x - dir_to_player * 40.0, global_position.y)
			velocity.x = move_toward(velocity.x, -dir_to_player * move_speed * 1.15, accel * delta)

		AIState.PUNISH:
			if dist > attack_range:
				if dist >= attack_range + 18.0 and _dash_cooldown_timer <= 0.0:
					_start_dash(dir_to_player)
				else:
					velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 1.28, accel * delta)
			else:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
				if _attack_cooldown_timer <= 0.0:
					_start_attack("neutral")
					_ai_state = AIState.APPROACH

		AIState.JUMP_IN:
			velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 1.2, accel * delta)
			if dist <= attack_range + 8.0 and _attack_cooldown_timer <= 0.0:
				_start_attack("up")

		AIState.ANTI_AIR:
			velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 0.8, accel * delta)
			if dist <= attack_range + 12.0 and _attack_cooldown_timer <= 0.0:
				_start_attack("up")

		AIState.RECOVER:
			var recover_dir := -dir_to_player if dist < attack_range + 8.0 else 0.0
			velocity.x = move_toward(velocity.x, recover_dir * move_speed * 0.7, accel * delta)


func _start_dash(dir: float) -> void:
	_is_dashing = true
	_dash_timer = dash_duration
	_dash_direction = dir
	_facing_direction = dir
	_update_facing()


func _update_facing() -> void:
	_attack_area.position = Vector2(_facing_direction * 16.0, -20.0)


func _start_attack(move_name: String = "neutral") -> void:
	_current_move_name = move_name
	var move: Dictionary = MOVES[move_name]
	var offset: Vector2 = move["offset"]
	_attack_area.position = Vector2(_facing_direction * offset.x, offset.y)
	_attack_phase = AttackPhase.STARTUP
	_attack_timer = move["startup"]
	_hit_targets.clear()
	_last_attack_hit = false
	_attack_visual.visible = false


func _check_attack_hits() -> void:
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = _attack_shape.shape
	query.transform = _attack_shape.global_transform
	query.collide_with_bodies = true
	query.collide_with_areas = true
	query.exclude = [get_rid()]

	var move: Dictionary = MOVES[_current_move_name]
	var base_kb: Vector2 = move["knockback"]
	var results := get_world_2d().direct_space_state.intersect_shape(query)
	for hit in results:
		var target: Node = hit.collider
		if target != null and target not in _hit_targets and target.has_method("take_hit"):
			_hit_targets.append(target)
			if target.has_method("is_attack_active") and target.is_attack_active():
				_trigger_clash(target)
				return
			_last_attack_hit = true
			_combo_count += 1
			var kb := Vector2(_facing_direction * base_kb.x, base_kb.y)
			target.take_hit(kb, move["hitstun"], _current_move_name)
			_apply_hitstop(hitstop_duration)
			_request_shake(3.0, 0.1)


func is_attack_active() -> bool:
	return _attack_phase == AttackPhase.ACTIVE


func on_clash(push_dir: float) -> void:
	_attack_phase = AttackPhase.NONE
	_attack_visual.visible = false
	_is_dashing = false
	_visual.color = Color(1.0, 0.95, 0.4, 1)
	_flash_timer = 0.16
	velocity = Vector2(push_dir * 145.0, -40.0)


func _trigger_clash(target: Node) -> void:
	var dir := signf(global_position.x - target.global_position.x)
	if dir == 0.0:
		dir = -_facing_direction
	on_clash(dir)
	if target.has_method("on_clash"):
		target.on_clash(-dir)
	_apply_hitstop(0.14)
	_request_shake(5.5, 0.18)


func _apply_hitstop(duration: float) -> void:
	if get_tree().paused:
		return
	get_tree().paused = true
	await get_tree().create_timer(duration, true, false, true).timeout
	get_tree().paused = false


func _request_shake(intensity: float, duration: float) -> void:
	if get_parent().has_method("add_screen_shake"):
		get_parent().add_screen_shake(intensity, duration)


func _notify_combo(hits: int) -> void:
	if get_parent().has_method("set_combo_count"):
		get_parent().set_combo_count(hits)


func take_hit(knockback: Vector2 = Vector2.ZERO, stun_override: float = -1.0, _move_name: String = "neutral") -> void:
	_player_attack_pending = false
	if _target != null:
		_hit_distances.append(absf(_target.global_position.x - global_position.x))
		if _hit_distances.size() > 10:
			_hit_distances.pop_front()
		var total := 0.0
		for d in _hit_distances:
			total += d
		_preferred_safe_dist = clampf((total / _hit_distances.size()) + 20.0, 38.0, 96.0)

	_combo_hits_taken += 1
	_notify_combo(_combo_hits_taken)
	var stun_scale := maxf(1.0 - (_combo_hits_taken - 1) * 0.08, 0.5)
	_visual.color = hit_flash_color
	_flash_timer = flash_duration
	_hitstun_timer = (stun_override if stun_override > 0.0 else hitstun_duration) * stun_scale
	_attack_phase = AttackPhase.NONE
	_is_dashing = false
	_attack_visual.visible = false
	if knockback != Vector2.ZERO:
		velocity = knockback * (1.0 + (_combo_hits_taken - 1) * 0.05)
		_can_wall_bounce = absf(knockback.x) >= 160.0
		_can_ground_bounce = knockback.y >= 240.0


func get_debug_text() -> String:
	var state_name: String = AIState.keys()[_ai_state]
	var mode_name: String = BotMode.keys()[bot_mode]
	var arch_name: String = Archetype.keys()[archetype]
	return (
		"Bot [%s | %s | %s]\n" % [mode_name, arch_name, state_name] +
		"Why: %s | Target x:%.0f\n" % [_decision_reason, debug_target_pos.x] +
		"Opts P:%d%% B:%d%% R:%d%% J:%d%% A:%d%%\n" % [
			_option_scores["PRESSURE"],
			_option_scores["BAIT"],
			_option_scores["RETREAT"],
			_option_scores["JUMP_IN"],
			_option_scores["ANTI_AIR"]
		] +
		"Habit: %s | Pred: %s\n" % [_get_top_habit(), _predicted_next_move] +
		"Repeat App: %s | SafeD: %.0f\n" % [_repeated_approach_alert, _preferred_safe_dist] +
		"Passive: %.1fs | Whiff: %d/%d\n" % [tracked_passive_time, tracked_whiffs, tracked_attacks] +
		"App: %d (N:%d M:%d F:%d A:%d)\n" % [
			tracked_approaches,
			tracked_approach_areas["near"],
			tracked_approach_areas["mid"],
			tracked_approach_areas["far"],
			tracked_approach_areas["air"]
		] +
		"D:%d J:%d S:%d | CDs A:%.1f D:%.1f S:%.1f" % [
			tracked_dashes, tracked_jumps, tracked_sandes,
			est_player_attack_cd, est_player_dash_cd, est_player_sande_cd
		]
	)
