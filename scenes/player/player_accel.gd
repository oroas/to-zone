extends RefCounted

var active: bool = false
var timer: float = 0.0
var cooldown_timer: float = 0.0
var afterimage_timer: float = 0.0


func get_time_comp(accel_time_scale: float) -> float:
	return (1.0 / accel_time_scale) if active else 1.0


func tick(player: CharacterBody2D, raw_delta: float, accel_time_scale: float, afterimage_interval: float, afterimage_lifetime: float) -> void:
	if cooldown_timer > 0.0:
		cooldown_timer -= raw_delta

	if active:
		timer -= raw_delta
		afterimage_timer -= raw_delta
		if afterimage_timer <= 0.0:
			afterimage_timer = afterimage_interval
			spawn_afterimage(player, afterimage_lifetime)
		if timer <= 0.0:
			end(player, accel_time_scale, 4.0)
	elif Input.is_action_just_pressed("accel") and cooldown_timer <= 0.0:
		start(player, accel_time_scale, 2.0)


func start(player: CharacterBody2D, accel_time_scale: float, accel_duration: float) -> void:
	active = true
	timer = accel_duration
	afterimage_timer = 0.0
	Engine.time_scale = accel_time_scale
	player.get_node("Visual").color = Color(0.25, 1.0, 0.85, 1)


func end(player: CharacterBody2D, accel_time_scale: float, accel_cooldown: float) -> void:
	active = false
	cooldown_timer = accel_cooldown
	Engine.time_scale = 1.0
	player.velocity /= (1.0 / accel_time_scale)
	if player._flash_timer <= 0.0:
		player.get_node("Visual").color = Color(1, 1, 1, 1)


func spawn_afterimage(player: CharacterBody2D, lifetime: float) -> void:
	var ghost := ColorRect.new()
	ghost.size = Vector2(16, 32)
	ghost.position = player.global_position + Vector2(-8, -32)
	ghost.color = Color(0.2, 1.0, 0.85, 0.55)
	ghost.z_index = -1
	player.get_parent().add_child(ghost)
	var tween := player.create_tween()
	tween.set_ignore_time_scale(true)
	tween.tween_property(ghost, "modulate:a", 0.0, lifetime)
	tween.tween_callback(ghost.queue_free)


func reset(player: CharacterBody2D, accel_time_scale: float) -> void:
	if active:
		end(player, accel_time_scale, 0.0)
	active = false
	timer = 0.0
	cooldown_timer = 0.0
	afterimage_timer = 0.0
