extends CharacterBody2D

enum BotMode { AI, IDLE, JUMPING, ATTACKING }
enum AIState { APPROACH, BAIT, RETREAT, PUNISH }

@export_group("Movement")
@export var move_speed: float = 75.0
@export var acceleration: float = 850.0
@export var deceleration: float = 950.0
@export var jump_velocity: float = -300.0
@export var gravity: float = 980.0
@export var knockback_friction: float = 700.0
@export var air_drag: float = 120.0
@export var bot_mode: BotMode = BotMode.AI

@export_group("Dash")
@export var dash_speed: float = 250.0
@export var dash_duration: float = 0.16
@export var dash_cooldown: float = 0.75
@export var dash_distance: float = 85.0

@export_group("Combat")
@export var attack_range: float = 26.0
@export var bait_range: float = 58.0
@export var attack_duration: float = 0.14
@export var attack_cooldown: float = 0.9
@export var attack_knockback: Vector2 = Vector2(140.0, -70.0)
@export var hitstun_duration: float = 0.25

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

var _ai_state: AIState = AIState.APPROACH
var _state_timer: float = 0.0
var _bait_flip_timer: float = 0.0
var _bait_step_dir: float = 1.0


func _ready() -> void:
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

	# Gravity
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
			velocity.x = _dash_direction * move_speed * 0.6
	elif _is_attacking:
		velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
		_attack_timer -= delta
		_check_attack_hits()
		if _attack_timer <= 0.0:
			_is_attacking = false
			_attack_visual.visible = false
			_attack_cooldown_timer = attack_cooldown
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


func set_mode(new_mode: BotMode) -> void:
	bot_mode = new_mode
	_is_dashing = false
	_ai_state = AIState.APPROACH


func _process(delta: float) -> void:
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0:
			_visual.color = base_color


func _run_ai(delta: float) -> void:
	if _target == null:
		velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
		return

	var dx := _target.global_position.x - global_position.x
	var dist := absf(dx)
	var dir_to_player := signf(dx) if dx != 0.0 else _facing_direction

	_facing_direction = dir_to_player
	_update_facing()

	# Read player inputs for reactive decisions
	var player_attack_pressed := Input.is_action_just_pressed("attack") or Input.is_action_pressed("attack")
	var player_dashing_in := Input.is_action_just_pressed("dash") and (
		(dir_to_player < 0.0 and Input.is_action_pressed("move_right")) or
		(dir_to_player > 0.0 and Input.is_action_pressed("move_left"))
	)
	var player_moving_toward := (
		(dir_to_player < 0.0 and Input.is_action_pressed("move_right")) or
		(dir_to_player > 0.0 and Input.is_action_pressed("move_left"))
	)

	# React to player attack input by backing off to bait a whiff, then punish
	if player_attack_pressed and dist <= bait_range:
		_ai_state = AIState.RETREAT
		_state_timer = 0.24
		if _dash_cooldown_timer <= 0.0:
			_start_dash(-dir_to_player)
			return

	# State transitions
	match _ai_state:
		AIState.RETREAT:
			if _state_timer <= 0.0:
				_ai_state = AIState.PUNISH
				_state_timer = 0.35
		AIState.PUNISH:
			if _state_timer <= 0.0 or dist > bait_range + 20.0:
				_ai_state = AIState.APPROACH
		AIState.BAIT:
			if dist > bait_range + 16.0:
				_ai_state = AIState.APPROACH
			elif _state_timer <= 0.0:
				_ai_state = AIState.APPROACH
		AIState.APPROACH:
			if dist <= bait_range and dist > attack_range and _attack_cooldown_timer <= 0.2:
				_ai_state = AIState.BAIT
				_state_timer = 0.55
				_bait_flip_timer = 0.14
				_bait_step_dir = 1.0

	# Execute current state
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

		AIState.BAIT:
			# Shimmy slightly in and out to bait out the player's attack
			_bait_flip_timer -= delta
			if _bait_flip_timer <= 0.0:
				_bait_flip_timer = 0.14
				_bait_step_dir *= -1.0
			var desired_dir := -dir_to_player if (player_moving_toward or player_dashing_in) else (dir_to_player * _bait_step_dir)
			velocity.x = move_toward(velocity.x, desired_dir * move_speed * 0.85, accel * delta)

		AIState.RETREAT:
			velocity.x = move_toward(velocity.x, -dir_to_player * move_speed * 1.15, accel * delta)

		AIState.PUNISH:
			if dist > attack_range:
				if dist >= attack_range + 18.0 and _dash_cooldown_timer <= 0.0:
					_start_dash(dir_to_player)
				else:
					velocity.x = move_toward(velocity.x, dir_to_player * move_speed * 1.25, accel * delta)
			else:
				velocity.x = move_toward(velocity.x, 0.0, deceleration * delta)
				if _attack_cooldown_timer <= 0.0:
					_start_attack()
					_ai_state = AIState.APPROACH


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
			var kb := Vector2(_facing_direction * attack_knockback.x, attack_knockback.y)
			target.take_hit(kb)


func take_hit(knockback: Vector2 = Vector2.ZERO) -> void:
	_visual.color = hit_flash_color
	_flash_timer = flash_duration
	_hitstun_timer = hitstun_duration
	_is_attacking = false
	_is_dashing = false
	_attack_visual.visible = false
	if knockback != Vector2.ZERO:
		velocity = knockback
