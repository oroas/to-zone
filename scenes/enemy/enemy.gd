extends CharacterBody2D

enum BotMode { AI, IDLE, JUMPING, ATTACKING }
enum AIState { APPROACH, PRESSURE, BAIT, RETREAT, PUNISH, JUMP_IN, RECOVER }

@export_group("Movement")
@export var move_speed: float = 82.0
@export var acceleration: float = 900.0
@export var deceleration: float = 950.0
@export var jump_velocity: float = -300.0
@export var gravity: float = 980.0
@export var knockback_friction: float = 700.0
@export var air_drag: float = 120.0
@export var bot_mode: BotMode = BotMode.AI

@export_group("Dash")
@export var dash_speed: float = 260.0
@export var dash_duration: float = 0.16
@export var dash_cooldown: float = 0.65
@export var dash_distance: float = 85.0

@export_group("Combat")
@export var attack_range: float = 26.0
@export var bait_range: float = 58.0
@export var attack_duration: float = 0.14
@export var attack_cooldown: float = 0.72
@export var combo_cooldown: float = 0.1
@export var max_combo_hits: int = 3
@export var attack_knockback: Vector2 = Vector2(140.0, -70.0)
@export var hitstun_duration: float = 0.2
@export var hitstop_duration: float = 0.1

@export_group("AI Personality")
@export var aggression: float = 0.62
@export var dodge_chance: float = 0.5
@export var jump_in_chance: float = 0.18
@export var bait_cooldown: float = 2.4

@export_group("Visuals")
@export var flash_duration: float = 0.25
@export var base_color: Color = Color(0, 0, 0, 1)
@export var hit_flash_color: Color = Color(1.0, 0.15, 0.15, 1)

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

var _is_attacking: bool = false
var _attack_timer: float = 0.0
var _attack_cooldown_timer: float = 0.0
var _hit_targets: Array[Node] = []
var _last_attack_hit: bool = false
var _combo_count: int = 0

var _ai_state: AIState = AIState.APPROACH
var _state_timer: float = 0.0
var _bait_cooldown_timer: float = 0.0
var _bait_flip_timer: float = 0.0
var _bait_step_dir: float = 1.0

var debug_enabled: bool = true
var debug_target_pos: Vector2 = Vector2.ZERO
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
var _player_attack_pending: bool = false
var _player_attack_pending_timer: float = 0.0
var _player_was_approaching: bool = false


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
	if _state_timer > 0.0:
		_state_timer -= delta
	if _bait_cooldown_timer > 0.0:
		_bait_cooldown_timer -= delta

	_update_player_tracking(delta)

	if not is_on_floor():
		velocity.y += gravity * delta

	if _hitstun_timer > 0.0:
		var drag := knockback_friction if is_on_floor() else air_drag
		velocity.x = move_toward(velocity.x, 0.0, drag * delta)
	elif _is_dashing:
		_dash_timer -= delta
		velocity.x = _dash_direction * dash_speed
		if _dash_timer <= 0.0:
			_is_dashing = false
			_dash_cooldown_timer = dash_cooldown
			velocity.x = _dash_direction * move_speed * 0.65
	elif _is_attacking:
		velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
		_attack_timer -= delta
		_check_attack_hits()
		if _attack_timer <= 0.0:
			_is_attacking = false
			_attack_visual.visible = false
			_attack_cooldown_timer = attack_cooldown
			_post_attack_decision()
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
					_start_attack()

	move_and_slide()
	if debug_enabled:
		queue_redraw()


func _draw() -> void:
	if not debug_enabled:
		return
	var local_target := to_local(debug_target_pos)
	draw_line(Vector2(0, -16), local_target + Vector2(0, -16), Color(0.2, 1.0, 0.3, 0.8), 1.5)
	draw_circle(local_target + Vector2(0, -16), 3.0, Color(1.0, 0.9, 0.2, 0.9))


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
		_player_attack_pending_timer = 0.16

	if _player_attack_pending:
		_player_attack_pending_timer -= delta
		if _player_attack_pending_timer <= 0.0:
			tracked_whiffs += 1
			_player_attack_pending = false

	if player_dashing:
		tracked_dashes += 1
		est_player_dash_cd = 0.14

	if player_jumping:
		tracked_jumps += 1

	if player_sande:
		tracked_sandes += 1
		est_player_sande_cd = 4.0

	var is_approaching := player_moving_toward or player_dashing
	if is_approaching and not _player_was_approaching:
		tracked_approaches += 1
		if not _target.is_on_floor():
			tracked_approach_areas["air"] += 1
		elif dist <= bait_range:
			tracked_approach_areas["near"] += 1
		elif dist <= dash_distance:
			tracked_approach_areas["mid"] += 1
		else:
			tracked_approach_areas["far"] += 1
	_player_was_approaching = is_approaching

	if not player_moving_toward and not player_attacking and not player_dashing and not player_jumping:
		tracked_passive_time += delta


func get_debug_text() -> String:
	var state_name: String = AIState.keys()[_ai_state]
	var mode_name: String = BotMode.keys()[bot_mode]
	return (
		"Bot [%s | %s] -> x:%.0f\n" % [mode_name, state_name, debug_target_pos.x] +
		"Passive: %.1fs\n" % tracked_passive_time +
		"Approaches: %d (N:%d M:%d F:%d A:%d)\n" % [
			tracked_approaches,
			tracked_approach_areas["near"],
			tracked_approach_areas["mid"],
			tracked_approach_areas["far"],
			tracked_approach_areas["air"]
		] +
		"Attacks: %d | Whiffs: %d\n" % [tracked_attacks, tracked_whiffs] +
		"Dash: %d | Jump: %d | Sandy: %d\n" % [tracked_dashes, tracked_jumps, tracked_sandes] +
		"CDs A:%.2f D:%.2f S:%.2f" % [est_player_attack_cd, est_player_dash_cd, est_player_sande_cd]
	)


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


func _post_attack_decision() -> void:
	if _last_attack_hit and _combo_count < max_combo_hits:
		_attack_cooldown_timer = combo_cooldown
		_ai_state = AIState.PRESSURE
		_state_timer = 0.45
		return
	_combo_count = 0
	var roll := randf()
	if roll < aggression * 0.55:
		_ai_state = AIState.PRESSURE
		_state_timer = randf_range(0.35, 0.65)
	elif roll < 0.85:
		_ai_state = AIState.RECOVER
		_state_timer = randf_range(0.25, 0.45)
	else:
		_ai_state = AIState.RETREAT
		_state_timer = randf_range(0.18, 0.3)


func _pick_midrange_state() -> void:
	var roll := randf()
	if roll < jump_in_chance and is_on_floor():
		_ai_state = AIState.JUMP_IN
		_state_timer = 0.55
		velocity.y = jump_velocity
	elif roll < jump_in_chance + aggression:
		_ai_state = AIState.PRESSURE
		_state_timer = randf_range(0.5, 0.9)
	elif _bait_cooldown_timer <= 0.0:
		_ai_state = AIState.BAIT
		_state_timer = randf_range(0.3, 0.55)
		_bait_cooldown_timer = bait_cooldown
		_bait_flip_timer = 0.14
		_bait_step_dir = 1.0
	else:
		_ai_state = AIState.PRESSURE
		_state_timer = randf_range(0.45, 0.8)


func _run_ai(delta: float) -> void:
	if _target == null:
		velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
		return

	var dx := _target.global_position.x - global_position.x
	var dist := absf(dx)
	var dir_to_player := signf(dx) if dx != 0.0 else _facing_direction

	_facing_direction = dir_to_player
	_update_facing()

	var player_attack_just_pressed := Input.is_action_just_pressed("attack")
	var player_moving_toward := (
		(dir_to_player < 0.0 and Input.is_action_pressed("move_right")) or
		(dir_to_player > 0.0 and Input.is_action_pressed("move_left"))
	)

	if player_attack_just_pressed and dist <= bait_range and _ai_state != AIState.RETREAT:
		if randf() < dodge_chance:
			_ai_state = AIState.RETREAT
			_state_timer = randf_range(0.18, 0.28)
			if _dash_cooldown_timer <= 0.0:
				_start_dash(-dir_to_player)
				return
		else:
			_ai_state = AIState.PRESSURE
			_state_timer = 0.45

	match _ai_state:
		AIState.RETREAT:
			if _state_timer <= 0.0:
				_ai_state = AIState.PUNISH if randf() < 0.7 else AIState.PRESSURE
				_state_timer = randf_range(0.3, 0.5)
		AIState.PUNISH:
			if _state_timer <= 0.0 or dist > bait_range + 28.0:
				_ai_state = AIState.APPROACH
		AIState.BAIT:
			if dist > bait_range + 18.0 or _state_timer <= 0.0:
				_ai_state = AIState.PRESSURE if randf() < aggression else AIState.APPROACH
				_state_timer = randf_range(0.4, 0.7)
		AIState.PRESSURE:
			if _state_timer <= 0.0 or dist > bait_range + 26.0:
				_ai_state = AIState.APPROACH
		AIState.JUMP_IN:
			if is_on_floor() and _state_timer < 0.4:
				_ai_state = AIState.PRESSURE
				_state_timer = 0.4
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
			if dist >= dash_distance and _dash_cooldown_timer <= 0.0:
				_start_dash(dir_to_player)
			elif dist > attack_range:
				velocity.x = move_toward(velocity.x, dir_to_player * move_speed, accel * delta)
			else:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
				if _attack_cooldown_timer <= 0.0:
					_start_attack()

		AIState.PRESSURE:
			if dist > attack_range:
				if dist >= attack_range + 28.0 and _dash_cooldown_timer <= 0.0 and randf() < 0.12:
					_start_dash(dir_to_player)
				else:
					velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 1.18, accel * delta)
			else:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
				if _attack_cooldown_timer <= 0.0:
					_start_attack()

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
					_start_attack()
					_ai_state = AIState.APPROACH

		AIState.JUMP_IN:
			velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 1.2, accel * delta)
			if dist <= attack_range + 6.0 and _attack_cooldown_timer <= 0.0:
				_start_attack()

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
	_attack_area.position.x = _facing_direction * 16.0


func _start_attack() -> void:
	_is_attacking = true
	_attack_timer = attack_duration
	_hit_targets.clear()
	_last_attack_hit = false
	_attack_visual.visible = true
	_check_attack_hits()


func _check_attack_hits() -> void:
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = _attack_shape.shape
	query.transform = _attack_shape.global_transform
	query.collide_with_bodies = true
	query.collide_with_areas = true
	query.exclude = [get_rid()]

	var results := get_world_2d().direct_space_state.intersect_shape(query)
	for hit in results:
		var target: Node = hit.collider
		if target != null and target not in _hit_targets and target.has_method("take_hit"):
			_hit_targets.append(target)
			_last_attack_hit = true
			_combo_count += 1
			var kb := Vector2(_facing_direction * attack_knockback.x, attack_knockback.y)
			target.take_hit(kb)
			_apply_hitstop(hitstop_duration)


func _apply_hitstop(duration: float) -> void:
	if get_tree().paused:
		return
	get_tree().paused = true
	await get_tree().create_timer(duration, true, false, true).timeout
	get_tree().paused = false


func take_hit(knockback: Vector2 = Vector2.ZERO) -> void:
	_player_attack_pending = false
	_visual.color = hit_flash_color
	_flash_timer = flash_duration
	_hitstun_timer = hitstun_duration
	_is_attacking = false
	_is_dashing = false
	_attack_visual.visible = false
	if knockback != Vector2.ZERO:
		velocity = knockback
