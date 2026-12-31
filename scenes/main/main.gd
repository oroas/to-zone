extends Node2D

@onready var _enemy: CharacterBody2D = $Enemy
@onready var _debug_panel: PanelContainer = $HUD/DebugPanel
@onready var _debug_label: Label = $HUD/DebugPanel/DebugLabel


func _ready() -> void:
	_debug_panel.visible = true
	_enemy.debug_enabled = true


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("toggle_debug"):
		_enemy.debug_enabled = not _enemy.debug_enabled
		_debug_panel.visible = _enemy.debug_enabled
		_enemy.queue_redraw()
	if _debug_panel.visible:
		_debug_label.text = _enemy.get_debug_text()


func _on_ai_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.AI)


func _on_idle_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.IDLE)


func _on_jump_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.JUMPING)


func _on_attack_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.ATTACKING)
