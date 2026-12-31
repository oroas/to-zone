extends CharacterBody2D

@export_group("Movement")
@export var walk_speed: float = 135.0
@export var acceleration: float = 1100.0
@export var deceleration: float = 1200.0
@export var air_acceleration: float = 750.0
@export var air_deceleration: float = 350.0

@export_group("Jump")
@export var jump_velocity: float = -320.0
@export var jump_cut_multiplier: float = 0.5
@export var gravity: float = 980.0
@export var fall_gravity_multiplier: float = 1.25
@export var coyote_time: float = 0.08
@export var jump_buffer_time: float = 0.08

@export_group("Dash")
@export var dash_speed: float = 300.0
@export var dash_duration: float = 0.16
@export var dash_cooldown: float = 0.14
@export var double_tap_window: float = 0.25

@export_group("Attack")
@export var attack_duration: float = 0.12
@export var attack_cooldown: float = 0.15
@export var attack_knockback: Vector2 = Vector2(180.0, -90.0)
@export var down_attack_knockback: Vector2 = Vector2(90.0, -320.0)
@export var up_attack_knockback: Vector2 = Vector2(90.0, 320.0)

@export_group("Parry")
@export var parry_duration: float = 0.18
@export var parry_cooldown: float = 0.25

@onready var _visual: ColorRect = $Visual
@onready var _attack_area: Area2D = $AttackHitbox
@onready var _attack_shape: CollisionShape2D = $AttackHitbox/CollisionShape2D
@onready var _attack_visual: ColorRect = $AttackHitbox/Visual

var _is_dashing: bool = false
var _dash_timer: float = 0.0
var _dash_cooldown_timer: float = 0.0
var _dash_direction: float = 0.0

var _last_tap_direction: float = 0.0
var _last_tap_time: float = -1.0

var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _was_on_floor: bool = true

var _facing_direction: float = 1.0
var _is_attacking: bool = false
var _attack_timer: float = 0.0
var _attack_cooldown_timer: float = 0.0
var _current_attack_knockback: Vector2 = Vector2.ZERO
var _hit_targets: Array[Node] = []
var _is_parrying: bool = false
var _parry_timer: float = 0.0
var _parry_cooldown_timer: float = 0.0
var _flash_timer: float = 0.0


func _ready() -> void:
	_attack_visual.visible = false
	_update_facing()


func _physics_process(delta: float) -> void:
	# Timers
	if _dash_cooldown_timer > 0.0:
		_dash_cooldown_timer -= delta
	if _attack_cooldown_timer > 0.0:
		_attack_cooldown_timer -= delta
	if _parry_cooldown_timer > 0.0:
		_parry_cooldown_timer -= delta

	if is_on_floor():
		_coyote_timer = coyote_time
	else:
		_coyote_timer = maxf(_coyote_timer - delta, 0.0)

	if Input.is_action_just_pressed("jump"):
		_jump_buffer_timer = jump_buffer_time
	else:
		_jump_buffer_timer = maxf(_jump_buffer_timer - delta, 0.0)

	# Gravity (slightly heavier while falling for a snappier arc)
	if not is_on_floor():
		var grav_mult := fall_gravity_multiplier if velocity.y > 0.0 else 1.0
		velocity.y += gravity * grav_mult * delta

	# Handle parry state
	if _is_parrying:
		_parry_timer -= delta
		if _parry_timer <= 0.0:
			_is_parrying = false
			_parry_cooldown_timer = parry_cooldown
			if _flash_timer <= 0.0:
				_visual.color = Color(1, 1, 1, 1)
	elif Input.is_action_just_pressed("parry") and _parry_cooldown_timer <= 0.0 and not _is_attacking:
		_is_parrying = true
		_parry_timer = parry_duration
		_visual.color = Color(0.3, 0.85, 1.0, 1)

	# Handle attack state
	if _is_attacking:
		_attack_timer -= delta
		_check_attack_hits()
		if _attack_timer <= 0.0:
			_is_attacking = false
			_attack_visual.visible = false
			_attack_cooldown_timer = attack_cooldown
			_update_facing()
	elif Input.is_action_just_pressed("attack") and _attack_cooldown_timer <= 0.0 and not _is_parrying:
		_start_attack()

	# Handle dash / walk with smooth acceleration & deceleration
	if _is_dashing:
		_dash_timer -= delta
		velocity.x = _dash_direction * dash_speed
		if _dash_timer <= 0.0:
			_is_dashing = false
			_dash_cooldown_timer = dash_cooldown
			velocity.x = _dash_direction * walk_speed * 0.75
	else:
		_handle_double_tap_dash()
		if not _is_dashing:
			var direction := Input.get_axis("move_left", "move_right")
			var target_speed := direction * walk_speed
			var accel: float
			if is_on_floor():
				accel = acceleration if direction != 0.0 else deceleration
			else:
				accel = air_acceleration if direction != 0.0 else air_deceleration
			velocity.x = move_toward(velocity.x, target_speed, accel * delta)

			if direction != 0.0 and not _is_attacking:
				_facing_direction = signf(direction)
				_update_facing()

	# Jump (with coyote time & jump buffering)
	if _jump_buffer_timer > 0.0 and _coyote_timer > 0.0:
		velocity.y = jump_velocity
		_jump_buffer_timer = 0.0
		_coyote_timer = 0.0
		_visual.scale = Vector2(0.8, 1.2)

	# Variable jump height on early release
	if Input.is_action_just_released("jump") and velocity.y < 0.0:
		velocity.y *= jump_cut_multiplier

	move_and_slide()

	# Landing squash
	if is_on_floor() and not _was_on_floor:
		_visual.scale = Vector2(1.2, 0.8)
	_was_on_floor = is_on_floor()
	_visual.scale = _visual.scale.lerp(Vector2.ONE, minf(delta * 14.0, 1.0))


func _update_facing() -> void:
	_attack_area.position = Vector2(_facing_direction * 16.0, -20.0)


func _start_attack() -> void:
	_is_attacking = true
	_attack_timer = attack_duration
	_hit_targets.clear()
	if Input.is_action_pressed("move_down"):
		_current_attack_knockback = down_attack_knockback
		_attack_area.position = Vector2(_facing_direction * 6.0, -4.0)
	elif Input.is_action_pressed("jump"):
		_current_attack_knockback = up_attack_knockback
		_attack_area.position = Vector2(_facing_direction * 6.0, -38.0)
	else:
		_current_attack_knockback = attack_knockback
		_attack_area.position = Vector2(_facing_direction * 16.0, -20.0)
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
			var kb := Vector2(_facing_direction * _current_attack_knockback.x, _current_attack_knockback.y)
			target.take_hit(kb)
			_apply_hitstop(0.04)


func _apply_hitstop(duration: float) -> void:
	Engine.time_scale = 0.05
	await get_tree().create_timer(duration, true, false, true).timeout
	Engine.time_scale = 1.0


func _process(delta: float) -> void:
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0:
			_visual.color = Color(1, 1, 1, 1)


func take_hit(knockback: Vector2 = Vector2.ZERO) -> void:
	if _is_parrying:
		_is_parrying = false
		_parry_cooldown_timer = 0.0
		_visual.color = Color(0.9, 1.0, 1.0, 1)
		_flash_timer = 0.15
		_apply_hitstop(0.06)
		return
	_visual.color = Color(1.0, 0.25, 0.25, 1)
	_flash_timer = 0.2
	if knockback != Vector2.ZERO:
		velocity = knockback


func _handle_double_tap_dash() -> void:
	if _dash_cooldown_timer > 0.0:
		return

	# Dedicated dash key (X)
	if Input.is_action_just_pressed("dash"):
		var input_dir := Input.get_axis("move_left", "move_right")
		var dash_dir := signf(input_dir) if input_dir != 0.0 else _facing_direction
		_start_dash(dash_dir)
		return

	var now := Time.get_ticks_msec() / 1000.0
	var tap_dir := 0.0

	if Input.is_action_just_pressed("move_left"):
		tap_dir = -1.0
	elif Input.is_action_just_pressed("move_right"):
		tap_dir = 1.0

	if tap_dir != 0.0:
		if tap_dir == _last_tap_direction and (now - _last_tap_time) <= double_tap_window:
			_start_dash(tap_dir)
			_last_tap_direction = 0.0
			_last_tap_time = -1.0
		else:
			_last_tap_direction = tap_dir
			_last_tap_time = now


func _start_dash(dir: float) -> void:
	_is_dashing = true
	_dash_timer = dash_duration
	_dash_direction = dir
	_facing_direction = dir
	_update_facing()
