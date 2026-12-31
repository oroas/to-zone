extends Node2D

@onready var _camera: Camera2D = $Camera2D
@onready var _player: CharacterBody2D = $Player
@onready var _enemy: CharacterBody2D = $Enemy
@onready var _debug_panel: PanelContainer = $HUD/DebugPanel
@onready var _debug_label: Label = $HUD/DebugPanel/DebugLabel
@onready var _combo_label: Label = $HUD/ComboLabel
@onready var _archetype_option: OptionButton = $HUD/BotControls/ArchetypeOption

var _base_camera_pos: Vector2 = Vector2.ZERO
var _shake_intensity: float = 0.0
var _shake_timer: float = 0.0


func _ready() -> void:
	_base_camera_pos = _camera.position
	_debug_panel.visible = true
	_enemy.debug_enabled = true
	_combo_label.visible = false
	_archetype_option.add_item("Adaptive", 0)
	_archetype_option.add_item("Rushdown", 1)
	_archetype_option.add_item("Footsies", 2)
	_archetype_option.add_item("Zoner", 3)
	_archetype_option.add_item("Anti-Air", 4)
	_archetype_option.selected = 0


func _process(delta: float) -> void:
	if Input.is_action_just_pressed("toggle_debug"):
		_enemy.debug_enabled = not _enemy.debug_enabled
		_debug_panel.visible = _enemy.debug_enabled
		_enemy.queue_redraw()
	if _debug_panel.visible:
		_debug_label.text = _enemy.get_debug_text()

	if _shake_timer > 0.0:
		var raw_delta := delta / maxf(Engine.time_scale, 0.05)
		_shake_timer -= raw_delta
		_camera.position = _base_camera_pos + Vector2(
			randf_range(-_shake_intensity, _shake_intensity),
			randf_range(-_shake_intensity, _shake_intensity)
		)
		if _shake_timer <= 0.0:
			_shake_intensity = 0.0
			_camera.position = _base_camera_pos


func add_screen_shake(intensity: float, duration: float) -> void:
	_shake_intensity = maxf(_shake_intensity, intensity)
	_shake_timer = maxf(_shake_timer, duration)


func set_combo_count(hits: int) -> void:
	if hits >= 2:
		_combo_label.visible = true
		_combo_label.text = "%d HIT" % hits
	else:
		_combo_label.visible = false


func _on_ai_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.AI)


func _on_idle_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.IDLE)


func _on_jump_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.JUMPING)


func _on_attack_pressed() -> void:
	_enemy.set_mode(_enemy.BotMode.ATTACKING)


func _on_archetype_selected(index: int) -> void:
	_enemy.set_archetype(index)


func _on_reset_pressed() -> void:
	_player.reset_state(Vector2(-40, 0))
	_enemy.reset_state(Vector2(40, 0))
	set_combo_count(0)
