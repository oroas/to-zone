extends CharacterBody2D

const TrackerScript := preload("res://scenes/enemy/enemy_tracker.gd")
const AIScript := preload("res://scenes/enemy/enemy_ai.gd")

enum BotMode { AI, IDLE, JUMPING, ATTACKING }
enum Archetype { ADAPTIVE, RUSHDOWN, FOOTSIES, ZONER, ANTI_AIR }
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

var _tracker: RefCounted = TrackerScript.new()
var _ai: RefCounted = AIScript.new()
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

var debug_enabled: bool = true
var debug_target_pos: Vector2 = Vector2.ZERO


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
	if _ai.state_timer > 0.0:
		_ai.state_timer -= delta
	if _ai.bait_cooldown_timer > 0.0:
		_ai.bait_cooldown_timer -= delta

	_tracker.update(self, _target, delta, bait_range, dash_distance, window_size)

	if not is_on_floor():
		velocity.y += gravity * (juggle_gravity_multiplier if _hitstun_timer > 0.0 else 1.0) * delta

	if _hitstun_timer > 0.0:
		velocity.x = move_toward(velocity.x, 0.0, (knockback_friction if is_on_floor() else air_drag) * delta)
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


func _process(delta: float) -> void:
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0:
			_visual.color = base_color


func _draw() -> void:
	if not debug_enabled:
		return
	var local_target := to_local(debug_target_pos)
	draw_line(Vector2(0, -16), local_target + Vector2(0, -16), Color(0.2, 1.0, 0.3, 0.8), 1.5)
	draw_circle(local_target + Vector2(0, -16), 3.0, Color(1.0, 0.9, 0.2, 0.9))


func set_mode(new_mode: BotMode) -> void:
	bot_mode = new_mode
	_is_dashing = false
	_ai.reset()


func set_archetype(new_archetype: Archetype) -> void:
	archetype = new_archetype
	_ai.reset()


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
	_ai.reset()
	_visual.color = base_color
	_update_facing()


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


func _run_ai(delta: float) -> void:
	if _target == null:
		velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
		return

	var dx := _target.global_position.x - global_position.x
	var dist := absf(dx)
	var dir_to_player := signf(dx) if dx != 0.0 else _facing_direction
	var prof: Dictionary = _ai.get_profile(archetype, _tracker)

	_facing_direction = dir_to_player
	_update_facing()

	if _tracker.last_player_sande_state and _ai.state != AIScript.AIState.RETREAT:
		_ai.state = AIScript.AIState.RETREAT
		_ai.state_timer = 0.35
		_ai.decision_reason = "evade sandy"
		if is_on_floor() and randf() < 0.35:
			velocity.y = jump_velocity

	if _ai.pending_reaction_timer > 0.0:
		_ai.pending_reaction_timer -= delta
		if _ai.pending_reaction_timer <= 0.0:
			if _ai.pending_reaction_action == "retreat":
				_ai.state = AIScript.AIState.RETREAT
				_ai.state_timer = 0.22
				_ai.decision_reason = "react attack"
				if _dash_cooldown_timer <= 0.0:
					_start_dash(-dir_to_player)
					return
			elif _ai.pending_reaction_action == "anti_air":
				_ai.state = AIScript.AIState.ANTI_AIR
				_ai.state_timer = 0.3
				_ai.decision_reason = "react jump"

	var player_moving_toward := (
		(dir_to_player < 0.0 and Input.is_action_pressed("move_right")) or
		(dir_to_player > 0.0 and Input.is_action_pressed("move_left"))
	)

	if Input.is_action_just_pressed("attack") and dist <= bait_range and _ai.pending_reaction_timer <= 0.0:
		if randf() < prof["dodge"]:
			_ai.pending_reaction_action = "retreat"
			_ai.pending_reaction_timer = reaction_delay * (0.7 if _tracker.get_whiff_rate() > 0.4 else 1.0)
	elif Input.is_action_just_pressed("jump") and dist <= bait_range + 16.0 and _ai.pending_reaction_timer <= 0.0:
		if archetype == Archetype.ANTI_AIR or _tracker.predicted_next_move == "jump" or randf() < 0.35:
			_ai.pending_reaction_action = "anti_air"
			_ai.pending_reaction_timer = reaction_delay * 0.75

	match _ai.state:
		AIScript.AIState.RETREAT:
			if _ai.state_timer <= 0.0:
				_ai.state = AIScript.AIState.PUNISH if randf() < 0.72 else AIScript.AIState.PRESSURE
				_ai.state_timer = randf_range(0.28, 0.48)
		AIScript.AIState.PUNISH:
			if _ai.state_timer <= 0.0 or dist > bait_range + 28.0:
				_ai.state = AIScript.AIState.APPROACH
		AIScript.AIState.BAIT:
			if dist > bait_range + 18.0 or _ai.state_timer <= 0.0:
				_ai.state = AIScript.AIState.PRESSURE if randf() < prof["aggression"] else AIScript.AIState.APPROACH
				_ai.state_timer = randf_range(0.35, 0.65)
		AIScript.AIState.PRESSURE:
			if _ai.state_timer <= 0.0 or dist > bait_range + 26.0:
				_ai.state = AIScript.AIState.APPROACH
		AIScript.AIState.JUMP_IN:
			if is_on_floor() and _ai.state_timer < 0.4:
				_ai.state = AIScript.AIState.PRESSURE
				_ai.state_timer = 0.4
		AIScript.AIState.ANTI_AIR, AIScript.AIState.RECOVER:
			if _ai.state_timer <= 0.0:
				_ai.state = AIScript.AIState.APPROACH
		AIScript.AIState.APPROACH:
			if dist <= bait_range and dist > attack_range:
				_ai.pick_midrange(archetype, _target, self, _tracker)

	debug_target_pos = Vector2(_target.global_position.x, global_position.y)
	var accel := acceleration if is_on_floor() else air_drag
	match _ai.state:
		AIScript.AIState.APPROACH:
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
		AIScript.AIState.PRESSURE:
			if dist > attack_range:
				if dist >= attack_range + 28.0 and _dash_cooldown_timer <= 0.0 and randf() < 0.14:
					_start_dash(dir_to_player)
				else:
					velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 1.18, accel * delta)
			else:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
				if _attack_cooldown_timer <= 0.0:
					_start_attack("down" if randf() < 0.25 else "neutral")
		AIScript.AIState.BAIT:
			_ai.bait_flip_timer -= delta
			if _ai.bait_flip_timer <= 0.0:
				_ai.bait_flip_timer = randf_range(0.11, 0.18)
				_ai.bait_step_dir *= -1.0
			var desired_dir: float = -dir_to_player if player_moving_toward else (dir_to_player * float(_ai.bait_step_dir))
			debug_target_pos = Vector2(global_position.x + desired_dir * 24.0, global_position.y)
			velocity.x = move_toward(velocity.x, desired_dir * move_speed * 0.85, accel * delta)
		AIScript.AIState.RETREAT:
			debug_target_pos = Vector2(global_position.x - dir_to_player * 40.0, global_position.y)
			velocity.x = move_toward(velocity.x, -dir_to_player * move_speed * 1.15, accel * delta)
		AIScript.AIState.PUNISH:
			if dist > attack_range:
				if dist >= attack_range + 18.0 and _dash_cooldown_timer <= 0.0:
					_start_dash(dir_to_player)
				else:
					velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 1.28, accel * delta)
			else:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
				if _attack_cooldown_timer <= 0.0:
					_start_attack("neutral")
					_ai.state = AIScript.AIState.APPROACH
		AIScript.AIState.JUMP_IN:
			velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 1.2, accel * delta)
			if dist <= attack_range + 8.0 and _attack_cooldown_timer <= 0.0:
				_start_attack("up")
		AIScript.AIState.ANTI_AIR:
			velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 0.8, accel * delta)
			if dist <= attack_range + 12.0 and _attack_cooldown_timer <= 0.0:
				_start_attack("up")
		AIScript.AIState.RECOVER:
			var recover_dir := -dir_to_player if dist < attack_range + 8.0 else 0.0
			velocity.x = move_toward(velocity.x, recover_dir * move_speed * 0.7, accel * delta)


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
				var override_cd: float = _ai.post_attack(_last_attack_hit, _combo_count, max_combo_hits, combo_cooldown, archetype, _tracker)
				if override_cd >= 0.0:
					_attack_cooldown_timer = override_cd
				else:
					_combo_count = 0
					_attack_cooldown_timer = attack_cooldown
				_update_facing()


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
			target.take_hit(Vector2(_facing_direction * base_kb.x, base_kb.y), move["hitstun"], _current_move_name)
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
	_tracker.on_enemy_hit(self, _target)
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
	var state_name: String = AIScript.AIState.keys()[_ai.state]
	var mode_name: String = BotMode.keys()[bot_mode]
	var arch_name: String = Archetype.keys()[archetype]
	return (
		"Bot [%s | %s | %s]\n" % [mode_name, arch_name, state_name] +
		"Why: %s | Target x:%.0f\n" % [_ai.decision_reason, debug_target_pos.x] +
		"Opts P:%d%% B:%d%% R:%d%% J:%d%% A:%d%%\n" % [
			_ai.option_scores["PRESSURE"],
			_ai.option_scores["BAIT"],
			_ai.option_scores["RETREAT"],
			_ai.option_scores["JUMP_IN"],
			_ai.option_scores["ANTI_AIR"]
		] +
		"Habit: %s | Pred: %s\n" % [_tracker.get_top_habit(), _tracker.predicted_next_move] +
		"Repeat App: %s | SafeD: %.0f\n" % [_tracker.repeated_approach_alert, _tracker.preferred_safe_dist] +
		"Passive: %.1fs | Whiff: %d/%d\n" % [_tracker.passive_time, _tracker.whiffs, _tracker.attacks] +
		"App: %d (N:%d M:%d F:%d A:%d)\n" % [
			_tracker.approaches,
			_tracker.approach_areas["near"],
			_tracker.approach_areas["mid"],
			_tracker.approach_areas["far"],
			_tracker.approach_areas["air"]
		] +
		"D:%d J:%d S:%d | CDs A:%.1f D:%.1f S:%.1f" % [
			_tracker.dashes, _tracker.jumps, _tracker.sandes,
			_tracker.est_attack_cd, _tracker.est_dash_cd, _tracker.est_sande_cd
		]
	)
