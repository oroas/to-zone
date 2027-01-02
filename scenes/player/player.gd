extends CharacterBody2D

const CombatScript := preload("res://scenes/player/player_combat.gd")
const AccelScript := preload("res://scenes/player/player_accel.gd")

@export_group("Movement")
@export var walk_speed: float = 175.0
@export var sprint_max_multiplier: float = 1.85
@export var sprint_ramp_rate: float = 0.75
@export var acceleration: float = 1550.0
@export var deceleration: float = 1650.0
@export var turn_deceleration: float = 650.0
@export var turn_speed_keep: float = 0.75
@export var air_acceleration: float = 1050.0
@export var air_deceleration: float = 480.0

@export_group("Jump")
@export var jump_velocity: float = -355.0
@export var jump_cut_multiplier: float = 0.5
@export var gravity: float = 1180.0
@export var juggle_gravity_multiplier: float = 0.65
@export var fall_gravity_multiplier: float = 1.3
@export var fast_fall_multiplier: float = 2.1
@export var coyote_time: float = 0.13
@export var jump_buffer_time: float = 0.08

@export_group("Attack")
@export var attack_buffer_time: float = 0.12
@export var hitstop_duration: float = 0.07
@export var hitstun_duration: float = 0.22

@export_group("Accel")
@export var accel_time_scale: float = 0.15
@export var accel_duration: float = 2.0
@export var accel_cooldown: float = 4.0
@export var accel_sprint_ramp_multiplier: float = 2.2
@export var afterimage_interval: float = 0.04
@export var afterimage_lifetime: float = 0.28

@export_group("Wall Jump")
@export var wall_jump_push: float = 260.0
@export var wall_jump_tuck_duration: float = 0.7

@onready var _visual: ColorRect = $Visual
@onready var _collision_shape: CollisionShape2D = $CollisionShape2D
@onready var _attack_area: Area2D = $AttackHitbox
@onready var _attack_shape: CollisionShape2D = $AttackHitbox/CollisionShape2D
@onready var _attack_visual: ColorRect = $AttackHitbox/Visual

var _combat: RefCounted = CombatScript.new()
var _accel: RefCounted = AccelScript.new()
var _opponent: Node2D = null

var _sprint_multiplier: float = 1.0
var _is_turning: bool = false
var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _attack_buffer_timer: float = 0.0
var _was_on_floor: bool = true
var _facing_direction: float = 1.0

var _hitstun_timer: float = 0.0
var _guardstun_timer: float = 0.0
var _flash_timer: float = 0.0
var _wall_tuck_timer: float = 0.0
var _can_wall_bounce: bool = false
var _can_ground_bounce: bool = false
var _combo_hits_taken: int = 0


func _ready() -> void:
	_attack_visual.visible = false
	_opponent = get_parent().get_node_or_null("Enemy")
	_update_facing()


func _physics_process(delta: float) -> void:
	var raw_delta := delta / maxf(Engine.time_scale, 0.05)
	var time_comp: float = _accel.get_time_comp(accel_time_scale)

	if _hitstun_timer > 0.0:
		_hitstun_timer -= raw_delta
		if _hitstun_timer <= 0.0:
			_combo_hits_taken = 0
			_can_wall_bounce = false
			_can_ground_bounce = false
	if _guardstun_timer > 0.0:
		_guardstun_timer -= raw_delta
	if _wall_tuck_timer > 0.0:
		_wall_tuck_timer -= raw_delta
		if _wall_tuck_timer <= 0.0:
			_set_tucked(false)

	_coyote_timer = coyote_time if is_on_floor() else maxf(_coyote_timer - raw_delta, 0.0)
	_jump_buffer_timer = jump_buffer_time if Input.is_action_just_pressed("jump") else maxf(_jump_buffer_timer - raw_delta, 0.0)
	_attack_buffer_timer = attack_buffer_time if Input.is_action_just_pressed("attack") else maxf(_attack_buffer_timer - raw_delta, 0.0)

	if not is_on_floor():
		var grav_mult := fall_gravity_multiplier if velocity.y > 0.0 else 1.0
		if Input.is_action_pressed("move_down") and _hitstun_timer <= 0.0:
			grav_mult = maxf(grav_mult, fast_fall_multiplier)
		if _hitstun_timer > 0.0:
			grav_mult *= juggle_gravity_multiplier
		velocity.y += gravity * grav_mult * raw_delta * time_comp

	if _hitstun_timer > 0.0 or _guardstun_timer > 0.0:
		var drag := deceleration if is_on_floor() else air_deceleration
		velocity.x = move_toward(velocity.x, 0.0, drag * raw_delta * time_comp)
		_handle_bounces(time_comp)
		move_and_slide()
		return

	_accel.tick(self, raw_delta, accel_time_scale, afterimage_interval, afterimage_lifetime)
	_combat.update(self, raw_delta, _attack_shape, _attack_visual, _facing_direction, hitstop_duration)

	var can_cancel: bool = _combat.can_cancel()
	var is_idle_attack: bool = _combat.phase == CombatScript.AttackPhase.NONE
	if (is_idle_attack or can_cancel) and _attack_buffer_timer > 0.0:
		_attack_buffer_timer = 0.0
		_combat.start(self, _attack_area, _visual, _attack_visual, _facing_direction)

	var direction := Input.get_axis("move_left", "move_right")
	var turning_opposite := direction != 0.0 and velocity.x != 0.0 and signf(direction) != signf(velocity.x) and absf(velocity.x) > walk_speed * 0.55 * time_comp

	if turning_opposite and is_on_floor():
		if not _is_turning:
			_is_turning = true
			_sprint_multiplier = maxf(_sprint_multiplier * turn_speed_keep, 1.0)
			_visual.scale = Vector2(0.86, 1.14)
		var slide_target := direction * walk_speed * _sprint_multiplier * time_comp
		velocity.x = move_toward(velocity.x, slide_target, turn_deceleration * time_comp * raw_delta)
	else:
		_is_turning = false
		var ramp_mult := accel_sprint_ramp_multiplier if _accel.active else 1.0
		if Input.is_action_pressed("sprint") and direction != 0.0:
			_sprint_multiplier = minf(_sprint_multiplier + sprint_ramp_rate * ramp_mult * raw_delta, sprint_max_multiplier)
		else:
			_sprint_multiplier = move_toward(_sprint_multiplier, 1.0, sprint_ramp_rate * 2.5 * raw_delta)

		var move_scale := 0.2 if _combat.phase != CombatScript.AttackPhase.NONE else 1.0
		var target_speed := direction * walk_speed * _sprint_multiplier * time_comp * move_scale
		var accel := ((acceleration if direction != 0.0 else deceleration) if is_on_floor() else (air_acceleration if direction != 0.0 else air_deceleration)) * time_comp
		velocity.x = move_toward(velocity.x, target_speed, accel * raw_delta)

	if direction != 0.0 and _combat.phase == CombatScript.AttackPhase.NONE:
		_facing_direction = signf(direction)
		_update_facing()

	if (is_idle_attack or can_cancel) and _jump_buffer_timer > 0.0:
		if _coyote_timer > 0.0:
			if can_cancel:
				_combat.end(self, _attack_visual)
			velocity.y = jump_velocity * time_comp
			_visual.scale = Vector2(0.8, 1.2)
			_jump_buffer_timer = 0.0
			_coyote_timer = 0.0
		elif is_on_wall_only():
			if can_cancel:
				_combat.end(self, _attack_visual)
			var wall_normal := get_wall_normal()
			velocity.x = wall_normal.x * wall_jump_push * time_comp
			velocity.y = jump_velocity * 0.96 * time_comp
			_facing_direction = signf(wall_normal.x)
			_update_facing()
			_wall_tuck_timer = wall_jump_tuck_duration
			_set_tucked(true)
			_jump_buffer_timer = 0.0

	if Input.is_action_just_released("jump") and velocity.y < 0.0:
		velocity.y *= jump_cut_multiplier

	move_and_slide()

	if is_on_floor() and not _was_on_floor:
		_visual.scale = Vector2(1.2, 0.8)
	_was_on_floor = is_on_floor()
	_visual.scale = _visual.scale.lerp(Vector2.ONE, minf(raw_delta * 14.0, 1.0))


func _process(delta: float) -> void:
	var raw_delta := delta / maxf(Engine.time_scale, 0.05)
	if _flash_timer > 0.0:
		_flash_timer -= raw_delta
		if _flash_timer <= 0.0:
			_visual.color = Color(0.25, 1.0, 0.85, 1) if _accel.active else Color(1, 1, 1, 1)


func _handle_bounces(time_comp: float) -> void:
	if _can_wall_bounce and is_on_wall() and absf(velocity.x) > 100.0 * time_comp:
		velocity.x = -velocity.x * 0.72
		velocity.y = minf(velocity.y, -180.0 * time_comp)
		_can_wall_bounce = false
		_combat.request_shake(self, 4.0, 0.12)
	if _can_ground_bounce and is_on_floor() and velocity.y > 160.0 * time_comp:
		velocity.y = -240.0 * time_comp
		_can_ground_bounce = false
		_combat.request_shake(self, 4.5, 0.14)


func _set_tucked(tucked: bool) -> void:
	var rect_shape := _collision_shape.shape as RectangleShape2D
	if tucked:
		rect_shape.size = Vector2(16, 16)
		_collision_shape.position = Vector2(0, -8)
		_visual.offset_top = -16.0
	else:
		rect_shape.size = Vector2(16, 32)
		_collision_shape.position = Vector2(0, -16)
		_visual.offset_top = -32.0


func _update_facing() -> void:
	_attack_area.position = Vector2(_facing_direction * 16.0, -20.0)


func _is_blocking() -> bool:
	if _opponent == null or _combat.phase != CombatScript.AttackPhase.NONE:
		return false
	var dx := _opponent.global_position.x - global_position.x
	return Input.is_action_pressed("move_left") if dx > 0.0 else Input.is_action_pressed("move_right")


func is_attack_active() -> bool:
	return _combat.is_active()


func on_clash(push_dir: float) -> void:
	_combat.end(self, _attack_visual)
	_visual.color = Color(1.0, 0.95, 0.4, 1)
	_flash_timer = 0.16
	velocity = Vector2(push_dir * 145.0, -40.0) * _accel.get_time_comp(accel_time_scale)


func take_hit(knockback: Vector2 = Vector2.ZERO, stun_override: float = -1.0, move_name: String = "neutral") -> void:
	_combat.end(self, _attack_visual)

	if _is_blocking() and move_name != "down":
		_guardstun_timer = 0.14
		_visual.color = Color(0.55, 0.75, 1.0, 1)
		_flash_timer = 0.12
		velocity = Vector2(knockback.x * 0.35, 0.0)
		return

	_combo_hits_taken += 1
	var stun_scale := maxf(1.0 - (_combo_hits_taken - 1) * 0.08, 0.5)
	_visual.color = Color(1.0, 0.25, 0.25, 1)
	_flash_timer = 0.2
	_hitstun_timer = (stun_override if stun_override > 0.0 else hitstun_duration) * stun_scale
	if knockback != Vector2.ZERO:
		velocity = knockback * (1.0 + (_combo_hits_taken - 1) * 0.05) * _accel.get_time_comp(accel_time_scale)
		_can_wall_bounce = absf(knockback.x) >= 160.0
		_can_ground_bounce = knockback.y >= 240.0


func reset_state(spawn_pos: Vector2) -> void:
	_accel.reset(self, accel_time_scale)
	_combat.end(self, _attack_visual)
	global_position = spawn_pos
	velocity = Vector2.ZERO
	_sprint_multiplier = 1.0
	_is_turning = false
	_hitstun_timer = 0.0
	_guardstun_timer = 0.0
	_flash_timer = 0.0
	_wall_tuck_timer = 0.0
	_set_tucked(false)
	_combo_hits_taken = 0
	_can_wall_bounce = false
	_can_ground_bounce = false
	_visual.color = Color(1, 1, 1, 1)
	_visual.scale = Vector2.ONE
