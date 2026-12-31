extends CharacterBody2D

enum AttackPhase { NONE, STARTUP, ACTIVE, RECOVERY }

@export_group("Movement")
@export var walk_speed: float = 175.0
@export var acceleration: float = 1550.0
@export var deceleration: float = 1650.0
@export var air_acceleration: float = 1050.0
@export var air_deceleration: float = 480.0

@export_group("Jump")
@export var jump_velocity: float = -355.0
@export var jump_cut_multiplier: float = 0.5
@export var gravity: float = 1180.0
@export var juggle_gravity_multiplier: float = 0.65
@export var fall_gravity_multiplier: float = 1.3
@export var coyote_time: float = 0.08
@export var jump_buffer_time: float = 0.08

@export_group("Dash")
@export var dash_speed: float = 380.0
@export var dash_duration: float = 0.14
@export var dash_cooldown: float = 0.1
@export var double_tap_window: float = 0.25
@export var dash_buffer_time: float = 0.1

@export_group("Attack")
@export var attack_buffer_time: float = 0.12
@export var hitstop_duration: float = 0.07
@export var hitstun_duration: float = 0.22

@export_group("Sandevistan")
@export var sande_time_scale: float = 0.15
@export var sande_duration: float = 2.0
@export var sande_cooldown: float = 4.0
@export var afterimage_interval: float = 0.04
@export var afterimage_lifetime: float = 0.28

const MOVES := {
	"neutral": {
		"startup": 0.03,
		"active": 0.06,
		"recovery": 0.08,
		"hit_recovery": 0.04,
		"offset": Vector2(16.0, -20.0),
		"knockback": Vector2(195.0, -90.0),
		"hitstun": 0.22,
	},
	"down": {
		"startup": 0.045,
		"active": 0.07,
		"recovery": 0.12,
		"hit_recovery": 0.06,
		"offset": Vector2(6.0, -4.0),
		"knockback": Vector2(105.0, -345.0),
		"hitstun": 0.32,
	},
	"up": {
		"startup": 0.04,
		"active": 0.07,
		"recovery": 0.1,
		"hit_recovery": 0.05,
		"offset": Vector2(6.0, -38.0),
		"knockback": Vector2(105.0, 345.0),
		"hitstun": 0.28,
	},
}

@onready var _visual: ColorRect = $Visual
@onready var _attack_area: Area2D = $AttackHitbox
@onready var _attack_shape: CollisionShape2D = $AttackHitbox/CollisionShape2D
@onready var _attack_visual: ColorRect = $AttackHitbox/Visual

var _opponent: Node2D = null
var _is_dashing: bool = false
var _dash_timer: float = 0.0
var _dash_cooldown_timer: float = 0.0
var _dash_direction: float = 0.0
var _dash_buffer_timer: float = 0.0

var _last_tap_direction: float = 0.0
var _last_tap_time: float = -1.0

var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _attack_buffer_timer: float = 0.0
var _was_on_floor: bool = true

var _facing_direction: float = 1.0
var _attack_phase: AttackPhase = AttackPhase.NONE
var _attack_timer: float = 0.0
var _current_move_name: String = "neutral"
var _last_attack_hit: bool = false
var _hit_targets: Array[Node] = []

var _is_sande_active: bool = false
var _sande_timer: float = 0.0
var _sande_cooldown_timer: float = 0.0
var _afterimage_timer: float = 0.0

var _hitstun_timer: float = 0.0
var _guardstun_timer: float = 0.0
var _flash_timer: float = 0.0
var _can_wall_bounce: bool = false
var _can_ground_bounce: bool = false
var _combo_hits_taken: int = 0


func _ready() -> void:
	_attack_visual.visible = false
	_opponent = get_parent().get_node_or_null("Enemy")
	_update_facing()


func _physics_process(delta: float) -> void:
	var raw_delta := delta / maxf(Engine.time_scale, 0.05)
	var time_comp := (1.0 / sande_time_scale) if _is_sande_active else 1.0

	if _dash_cooldown_timer > 0.0:
		_dash_cooldown_timer -= raw_delta
	if _sande_cooldown_timer > 0.0:
		_sande_cooldown_timer -= raw_delta
	if _hitstun_timer > 0.0:
		_hitstun_timer -= raw_delta
		if _hitstun_timer <= 0.0:
			_combo_hits_taken = 0
			_can_wall_bounce = false
			_can_ground_bounce = false
	if _guardstun_timer > 0.0:
		_guardstun_timer -= raw_delta

	if is_on_floor():
		_coyote_timer = coyote_time
	else:
		_coyote_timer = maxf(_coyote_timer - raw_delta, 0.0)

	if Input.is_action_just_pressed("jump"):
		_jump_buffer_timer = jump_buffer_time
	else:
		_jump_buffer_timer = maxf(_jump_buffer_timer - raw_delta, 0.0)

	if Input.is_action_just_pressed("attack"):
		_attack_buffer_timer = attack_buffer_time
	else:
		_attack_buffer_timer = maxf(_attack_buffer_timer - raw_delta, 0.0)

	if Input.is_action_just_pressed("dash"):
		_dash_buffer_timer = dash_buffer_time
	else:
		_dash_buffer_timer = maxf(_dash_buffer_timer - raw_delta, 0.0)

	if not is_on_floor():
		var grav_mult := fall_gravity_multiplier if velocity.y > 0.0 else 1.0
		if _hitstun_timer > 0.0:
			grav_mult *= juggle_gravity_multiplier
		velocity.y += gravity * grav_mult * raw_delta * time_comp

	if _hitstun_timer > 0.0 or _guardstun_timer > 0.0:
		var drag := deceleration if is_on_floor() else air_deceleration
		velocity.x = move_toward(velocity.x, 0.0, drag * raw_delta * time_comp)
		_handle_bounces(time_comp)
		move_and_slide()
		return

	if _is_sande_active:
		_sande_timer -= raw_delta
		_afterimage_timer -= raw_delta
		if _afterimage_timer <= 0.0:
			_afterimage_timer = afterimage_interval
			_spawn_afterimage()
		if _sande_timer <= 0.0:
			_end_sandevistan()
	elif Input.is_action_just_pressed("sandevistan") and _sande_cooldown_timer <= 0.0:
		_start_sandevistan()

	_update_attack(raw_delta)

	var can_cancel := _attack_phase == AttackPhase.RECOVERY and _last_attack_hit
	if (_attack_phase == AttackPhase.NONE or can_cancel) and _attack_buffer_timer > 0.0:
		_start_attack()

	var speed_mult := time_comp
	if _is_dashing:
		_dash_timer -= raw_delta
		velocity.x = _dash_direction * dash_speed * speed_mult
		if _dash_timer <= 0.0:
			_is_dashing = false
			_dash_cooldown_timer = dash_cooldown
			velocity.x = _dash_direction * walk_speed * 0.75 * speed_mult
	else:
		if _attack_phase == AttackPhase.NONE or can_cancel:
			_handle_dash_input(can_cancel)
		if not _is_dashing:
			var direction := Input.get_axis("move_left", "move_right")
			var move_scale := 0.2 if _attack_phase != AttackPhase.NONE else 1.0
			var target_speed := direction * walk_speed * speed_mult * move_scale
			var accel: float
			if is_on_floor():
				accel = (acceleration if direction != 0.0 else deceleration) * speed_mult
			else:
				accel = (air_acceleration if direction != 0.0 else air_deceleration) * speed_mult
			velocity.x = move_toward(velocity.x, target_speed, accel * raw_delta)

			if direction != 0.0 and _attack_phase == AttackPhase.NONE:
				_facing_direction = signf(direction)
				_update_facing()

	if (_attack_phase == AttackPhase.NONE or can_cancel) and _jump_buffer_timer > 0.0 and _coyote_timer > 0.0:
		if can_cancel:
			_end_attack()
		velocity.y = jump_velocity * time_comp
		_jump_buffer_timer = 0.0
		_coyote_timer = 0.0
		_visual.scale = Vector2(0.8, 1.2)

	if Input.is_action_just_released("jump") and velocity.y < 0.0:
		velocity.y *= jump_cut_multiplier

	move_and_slide()

	if is_on_floor() and not _was_on_floor:
		_visual.scale = Vector2(1.2, 0.8)
	_was_on_floor = is_on_floor()
	_visual.scale = _visual.scale.lerp(Vector2.ONE, minf(raw_delta * 14.0, 1.0))


func _handle_bounces(time_comp: float) -> void:
	if _can_wall_bounce and is_on_wall() and absf(velocity.x) > 100.0 * time_comp:
		velocity.x = -velocity.x * 0.72
		velocity.y = minf(velocity.y, -180.0 * time_comp)
		_can_wall_bounce = false
		_request_shake(4.0, 0.12)
	if _can_ground_bounce and is_on_floor() and velocity.y > 160.0 * time_comp:
		velocity.y = -240.0 * time_comp
		_can_ground_bounce = false
		_request_shake(4.5, 0.14)


func _update_attack(raw_delta: float) -> void:
	if _attack_phase == AttackPhase.NONE:
		return

	_attack_timer -= raw_delta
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
				_end_attack()


func _end_attack() -> void:
	_attack_phase = AttackPhase.NONE
	_attack_visual.visible = false
	_update_facing()


func _update_facing() -> void:
	_attack_area.position = Vector2(_facing_direction * 16.0, -20.0)


func _start_attack() -> void:
	_attack_buffer_timer = 0.0
	_hit_targets.clear()
	_last_attack_hit = false
	if Input.is_action_pressed("move_down"):
		_current_move_name = "down"
	elif Input.is_action_pressed("jump"):
		_current_move_name = "up"
	else:
		_current_move_name = "neutral"

	var move: Dictionary = MOVES[_current_move_name]
	var offset: Vector2 = move["offset"]
	_attack_area.position = Vector2(_facing_direction * offset.x, offset.y)
	_attack_phase = AttackPhase.STARTUP
	_attack_timer = move["startup"]
	_attack_visual.visible = false
	_visual.scale = Vector2(1.12, 0.92)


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
			var kb := Vector2(_facing_direction * base_kb.x, base_kb.y)
			target.take_hit(kb, move["hitstun"], _current_move_name)
			_apply_hitstop(hitstop_duration)
			_request_shake(3.0, 0.1)


func is_attack_active() -> bool:
	return _attack_phase == AttackPhase.ACTIVE


func on_clash(push_dir: float) -> void:
	_end_attack()
	_is_dashing = false
	_visual.color = Color(1.0, 0.95, 0.4, 1)
	_flash_timer = 0.16
	var time_comp := (1.0 / sande_time_scale) if _is_sande_active else 1.0
	velocity = Vector2(push_dir * 145.0, -40.0) * time_comp


func _trigger_clash(target: Node) -> void:
	var dir := signf(global_position.x - target.global_position.x)
	if dir == 0.0:
		dir = -_facing_direction
	on_clash(dir)
	if target.has_method("on_clash"):
		target.on_clash(-dir)
	_apply_hitstop(0.14)
	_request_shake(5.5, 0.18)


func _is_blocking() -> bool:
	if _opponent == null or _attack_phase != AttackPhase.NONE or _is_dashing:
		return false
	var dx := _opponent.global_position.x - global_position.x
	if dx > 0.0:
		return Input.is_action_pressed("move_left")
	return Input.is_action_pressed("move_right")


func _start_sandevistan() -> void:
	_is_sande_active = true
	_sande_timer = sande_duration
	_afterimage_timer = 0.0
	Engine.time_scale = sande_time_scale
	_visual.color = Color(0.25, 1.0, 0.85, 1)


func _end_sandevistan() -> void:
	_is_sande_active = false
	_sande_cooldown_timer = sande_cooldown
	Engine.time_scale = 1.0
	velocity /= (1.0 / sande_time_scale)
	if _flash_timer <= 0.0:
		_visual.color = Color(1, 1, 1, 1)


func _spawn_afterimage() -> void:
	var ghost := ColorRect.new()
	ghost.size = Vector2(16, 32)
	ghost.position = global_position + Vector2(-8, -32)
	ghost.color = Color(0.2, 1.0, 0.85, 0.55)
	ghost.z_index = -1
	get_parent().add_child(ghost)
	var tween := create_tween()
	tween.set_ignore_time_scale(true)
	tween.tween_property(ghost, "modulate:a", 0.0, afterimage_lifetime)
	tween.tween_callback(ghost.queue_free)


func _apply_hitstop(duration: float) -> void:
	if get_tree().paused:
		return
	get_tree().paused = true
	await get_tree().create_timer(duration, true, false, true).timeout
	get_tree().paused = false


func _request_shake(intensity: float, duration: float) -> void:
	if get_parent().has_method("add_screen_shake"):
		get_parent().add_screen_shake(intensity, duration)


func _process(delta: float) -> void:
	var raw_delta := delta / maxf(Engine.time_scale, 0.05)
	if _flash_timer > 0.0:
		_flash_timer -= raw_delta
		if _flash_timer <= 0.0:
			_visual.color = Color(0.25, 1.0, 0.85, 1) if _is_sande_active else Color(1, 1, 1, 1)


func reset_state(spawn_pos: Vector2) -> void:
	if _is_sande_active:
		_end_sandevistan()
	_end_attack()
	global_position = spawn_pos
	velocity = Vector2.ZERO
	_is_dashing = false
	_dash_timer = 0.0
	_dash_cooldown_timer = 0.0
	_sande_cooldown_timer = 0.0
	_hitstun_timer = 0.0
	_guardstun_timer = 0.0
	_flash_timer = 0.0
	_combo_hits_taken = 0
	_can_wall_bounce = false
	_can_ground_bounce = false
	_visual.color = Color(1, 1, 1, 1)
	_visual.scale = Vector2.ONE


func take_hit(knockback: Vector2 = Vector2.ZERO, stun_override: float = -1.0, move_name: String = "neutral") -> void:
	_end_attack()
	_is_dashing = false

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
		var time_comp := (1.0 / sande_time_scale) if _is_sande_active else 1.0
		velocity = knockback * (1.0 + (_combo_hits_taken - 1) * 0.05) * time_comp
		_can_wall_bounce = absf(knockback.x) >= 160.0
		_can_ground_bounce = knockback.y >= 240.0


func _handle_dash_input(can_cancel: bool) -> void:
	if _dash_cooldown_timer > 0.0:
		return

	if _dash_buffer_timer > 0.0:
		_dash_buffer_timer = 0.0
		if can_cancel:
			_end_attack()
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
			if can_cancel:
				_end_attack()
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
