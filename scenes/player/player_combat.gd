extends RefCounted

enum AttackPhase { NONE, STARTUP, ACTIVE, RECOVERY }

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

var phase: AttackPhase = AttackPhase.NONE
var timer: float = 0.0
var move_name: String = "neutral"
var last_hit: bool = false
var hit_targets: Array[Node] = []


func is_active() -> bool:
	return phase == AttackPhase.ACTIVE


func can_cancel() -> bool:
	return phase == AttackPhase.RECOVERY and last_hit


func start(_player: CharacterBody2D, attack_area: Area2D, visual: ColorRect, attack_visual: ColorRect, facing: float) -> void:
	hit_targets.clear()
	last_hit = false
	if Input.is_action_pressed("move_down"):
		move_name = "down"
	elif Input.is_action_pressed("jump"):
		move_name = "up"
	else:
		move_name = "neutral"

	var move: Dictionary = MOVES[move_name]
	var offset: Vector2 = move["offset"]
	attack_area.position = Vector2(facing * offset.x, offset.y)
	phase = AttackPhase.STARTUP
	timer = move["startup"]
	attack_visual.visible = false
	visual.scale = Vector2(1.12, 0.92)


func update(player: CharacterBody2D, raw_delta: float, attack_shape: CollisionShape2D, attack_visual: ColorRect, facing: float, hitstop_duration: float) -> void:
	if phase == AttackPhase.NONE:
		return

	timer -= raw_delta
	var move: Dictionary = MOVES[move_name]
	match phase:
		AttackPhase.STARTUP:
			if timer <= 0.0:
				phase = AttackPhase.ACTIVE
				timer = move["active"]
				attack_visual.visible = true
				check_hits(player, attack_shape, facing, hitstop_duration)
		AttackPhase.ACTIVE:
			check_hits(player, attack_shape, facing, hitstop_duration)
			if timer <= 0.0:
				phase = AttackPhase.RECOVERY
				attack_visual.visible = false
				timer = move["hit_recovery"] if last_hit else move["recovery"]
		AttackPhase.RECOVERY:
			if timer <= 0.0:
				end(player, attack_visual)


func end(player: CharacterBody2D, attack_visual: ColorRect) -> void:
	phase = AttackPhase.NONE
	attack_visual.visible = false
	player._update_facing()


func check_hits(player: CharacterBody2D, attack_shape: CollisionShape2D, facing: float, hitstop_duration: float) -> void:
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = attack_shape.shape
	query.transform = attack_shape.global_transform
	query.collide_with_bodies = true
	query.collide_with_areas = true
	query.exclude = [player.get_rid()]

	var move: Dictionary = MOVES[move_name]
	var base_kb: Vector2 = move["knockback"]
	var results := player.get_world_2d().direct_space_state.intersect_shape(query)
	for hit in results:
		var target: Node = hit.collider
		if target != null and target not in hit_targets and target.has_method("take_hit"):
			hit_targets.append(target)
			if target.has_method("is_attack_active") and target.is_attack_active():
				trigger_clash(player, target, facing)
				return
			last_hit = true
			var kb := Vector2(facing * base_kb.x, base_kb.y)
			target.take_hit(kb, move["hitstun"], move_name)
			apply_hitstop(player, hitstop_duration)
			request_shake(player, 3.0, 0.1)


func trigger_clash(player: CharacterBody2D, target: Node, facing: float) -> void:
	var dir := signf(player.global_position.x - target.global_position.x)
	if dir == 0.0:
		dir = -facing
	player.on_clash(dir)
	if target.has_method("on_clash"):
		target.on_clash(-dir)
	apply_hitstop(player, 0.14)
	request_shake(player, 5.5, 0.18)


func apply_hitstop(node: Node, duration: float) -> void:
	if node.get_tree().paused:
		return
	node.get_tree().paused = true
	await node.get_tree().create_timer(duration, true, false, true).timeout
	node.get_tree().paused = false


func request_shake(node: Node, intensity: float, duration: float) -> void:
	if node.get_parent().has_method("add_screen_shake"):
		node.get_parent().add_screen_shake(intensity, duration)
