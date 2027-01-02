extends CharacterBody2D

@export_group("Patrol")
@export var patrol_points: PackedVector2Array = PackedVector2Array([Vector2(-48, 0), Vector2(48, 0)])
@export var detect_range: float = 140.0
@export var lose_range: float = 210.0

@export_group("Movement")
@export var hop_speed: float = 95.0
@export var chase_hop_speed: float = 135.0
@export var hop_velocity: float = -240.0
@export var hop_interval: float = 0.45
@export var gravity: float = 1100.0
@export var friction: float = 700.0

@export_group("Combat")
@export var attack_range: float = 18.0
@export var attack_cooldown: float = 0.85
@export var attack_knockback: Vector2 = Vector2(140.0, -140.0)
@export var hitstun_duration: float = 0.25

@export_group("Visuals")
@export var base_color: Color = Color(0.55, 0.32, 0.16, 1)
@export var hit_flash_color: Color = Color(1.0, 0.15, 0.15, 1)
@export var flash_duration: float = 0.18

@onready var _visual: ColorRect = $Visual

var _spawn_pos: Vector2 = Vector2.ZERO
var _patrol_index: int = 0
var _target: Node2D = null
var _chasing: bool = false
var _hop_timer: float = 0.0
var _attack_cooldown_timer: float = 0.0
var _hitstun_timer: float = 0.0
var _flash_timer: float = 0.0


func _ready() -> void:
	_spawn_pos = global_position
	_visual.color = base_color
	_target = get_parent().get_node_or_null("Player")


func _physics_process(delta: float) -> void:
	if _attack_cooldown_timer > 0.0:
		_attack_cooldown_timer -= delta
	if _hitstun_timer > 0.0:
		_hitstun_timer -= delta
	if _hop_timer > 0.0:
		_hop_timer -= delta

	if not is_on_floor():
		velocity.y += gravity * delta

	if _hitstun_timer > 0.0:
		velocity.x = move_toward(velocity.x, 0.0, friction * delta)
		move_and_slide()
		return

	if _target != null:
		var dist_to_player := global_position.distance_to(_target.global_position)
		if not _chasing and dist_to_player <= detect_range:
			_chasing = true
		elif _chasing and dist_to_player > lose_range:
			_chasing = false

	if is_on_floor():
		velocity.x = move_toward(velocity.x, 0.0, friction * delta)
		if _hop_timer <= 0.0:
			_do_hop()
	else:
		if _chasing and _target != null and _attack_cooldown_timer <= 0.0:
			_try_attack()

	if _chasing and _target != null and _attack_cooldown_timer <= 0.0:
		_try_attack()

	move_and_slide()


func _process(delta: float) -> void:
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0:
			_visual.color = base_color


func _do_hop() -> void:
	var target_x: float
	var speed: float
	if _chasing and _target != null:
		target_x = _target.global_position.x
		speed = chase_hop_speed
	elif not patrol_points.is_empty():
		var wp := _spawn_pos + patrol_points[_patrol_index]
		if absf(global_position.x - wp.x) <= 10.0:
			_patrol_index = (_patrol_index + 1) % patrol_points.size()
			wp = _spawn_pos + patrol_points[_patrol_index]
		target_x = wp.x
		speed = hop_speed
	else:
		return

	var dir := signf(target_x - global_position.x)
	if dir == 0.0:
		dir = 1.0
	velocity.x = dir * speed
	velocity.y = hop_velocity
	_hop_timer = hop_interval


func _try_attack() -> void:
	var dx := _target.global_position.x - global_position.x
	var dy := _target.global_position.y - global_position.y
	if absf(dx) <= attack_range and absf(dy) <= 22.0 and _target.has_method("take_hit"):
		var dir := signf(dx) if dx != 0.0 else 1.0
		_target.take_hit(Vector2(dir * attack_knockback.x, attack_knockback.y), 0.2, "neutral")
		_attack_cooldown_timer = attack_cooldown


func take_hit(knockback: Vector2 = Vector2.ZERO, stun_override: float = -1.0, _move_name: String = "neutral") -> void:
	_visual.color = hit_flash_color
	_flash_timer = flash_duration
	_hitstun_timer = stun_override if stun_override > 0.0 else hitstun_duration
	_chasing = true
	if knockback != Vector2.ZERO:
		velocity = knockback
