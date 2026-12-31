extends CharacterBody2D

@export var flash_duration: float = 0.25
@export var base_color: Color = Color(0, 0, 0, 1)
@export var hit_flash_color: Color = Color(1.0, 0.15, 0.15, 1)
@export var gravity: float = 980.0
@export var knockback_friction: float = 700.0
@export var air_drag: float = 120.0

@onready var _visual: ColorRect = $Visual

var _flash_timer: float = 0.0


func _ready() -> void:
	_visual.color = base_color


func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity.y += gravity * delta
		velocity.x = move_toward(velocity.x, 0.0, air_drag * delta)
	else:
		velocity.x = move_toward(velocity.x, 0.0, knockback_friction * delta)

	move_and_slide()


func _process(delta: float) -> void:
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0:
			_visual.color = base_color


func take_hit(knockback: Vector2 = Vector2.ZERO) -> void:
	_visual.color = hit_flash_color
	_flash_timer = flash_duration
	if knockback != Vector2.ZERO:
		velocity = knockback
