extends Node2D

@onready var _enemy: CharacterBody2D = $Enemy


func _on_ai_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.AI)


func _on_idle_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.IDLE)


func _on_jump_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.JUMPING)


func _on_attack_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.ATTACKING)
