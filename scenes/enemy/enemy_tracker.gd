extends RefCounted

var passive_time: float = 0.0
var approaches: int = 0
var approach_areas: Dictionary = {"near": 0, "mid": 0, "far": 0, "air": 0}
var attacks: int = 0
var whiffs: int = 0
var dashes: int = 0
var jumps: int = 0
var sandes: int = 0
var est_attack_cd: float = 0.0
var est_dash_cd: float = 0.0
var est_sande_cd: float = 0.0

var action_history: Array[String] = []
var approach_history: Array[String] = []
var ngram_counts: Dictionary = {}
var hit_distances: Array[float] = []
var repeated_approach_alert: String = "none"
var predicted_next_move: String = "none"
var preferred_safe_dist: float = 54.0
var last_player_sande_state: bool = false

var _attack_pending: bool = false
var _attack_pending_timer: float = 0.0
var _was_approaching: bool = false


func update(enemy: CharacterBody2D, target: Node2D, delta: float, bait_range: float, dash_distance: float, window_size: int) -> void:
	est_attack_cd = maxf(est_attack_cd - delta, 0.0)
	est_dash_cd = maxf(est_dash_cd - delta, 0.0)
	est_sande_cd = maxf(est_sande_cd - delta, 0.0)

	if target == null:
		return

	var dx := target.global_position.x - enemy.global_position.x
	var dist := absf(dx)
	var dir_to_player: float = signf(dx) if dx != 0.0 else float(enemy._facing_direction)
	var player_moving_toward: bool = (
		(dir_to_player < 0.0 and Input.is_action_pressed("move_right")) or
		(dir_to_player > 0.0 and Input.is_action_pressed("move_left"))
	)
	var player_attacking := Input.is_action_just_pressed("attack")
	var player_dashing := false
	var player_jumping := Input.is_action_just_pressed("jump")
	var player_sande := Input.is_action_just_pressed("accel")

	if player_attacking:
		attacks += 1
		est_attack_cd = 0.15
		_attack_pending = true
		_attack_pending_timer = 0.2
		_record_action("attack", window_size)

	if _attack_pending:
		_attack_pending_timer -= delta
		if _attack_pending_timer <= 0.0:
			whiffs += 1
			_attack_pending = false

	if player_dashing:
		dashes += 1
		est_dash_cd = 0.1
		_record_action("dash", window_size)

	if player_jumping:
		jumps += 1
		_record_action("jump", window_size)

	if player_sande:
		sandes += 1
		est_sande_cd = 4.0
		_record_action("sandy", window_size)

	var is_approaching: bool = player_moving_toward or player_dashing
	if is_approaching and not _was_approaching:
		approaches += 1
		var zone := "far"
		if not target.is_on_floor():
			zone = "air"
		elif dist <= bait_range:
			zone = "near"
		elif dist <= dash_distance:
			zone = "mid"
		approach_areas[zone] += 1
		approach_history.append(zone)
		if approach_history.size() > 6:
			approach_history.pop_front()
		_detect_repeated_approach()
	_was_approaching = is_approaching

	if not player_moving_toward and not player_attacking and not player_dashing and not player_jumping:
		passive_time += delta

	last_player_sande_state = Engine.time_scale < 0.5


func on_enemy_hit(enemy: CharacterBody2D, target: Node2D) -> void:
	_attack_pending = false
	if target != null:
		hit_distances.append(absf(target.global_position.x - enemy.global_position.x))
		if hit_distances.size() > 10:
			hit_distances.pop_front()
		var total := 0.0
		for d in hit_distances:
			total += d
		preferred_safe_dist = clampf((total / hit_distances.size()) + 20.0, 38.0, 96.0)


func _record_action(action: String, window_size: int) -> void:
	if not action_history.is_empty():
		var key := "%s->%s" % [action_history[-1], action]
		ngram_counts[key] = ngram_counts.get(key, 0) + 1
	action_history.append(action)
	if action_history.size() > window_size:
		action_history.pop_front()
	_update_prediction(action)


func _update_prediction(last_action: String) -> void:
	var best_next := "none"
	var best_count := 0
	var prefix := "%s->" % last_action
	for key in ngram_counts.keys():
		if key.begins_with(prefix):
			var count: int = ngram_counts[key]
			if count > best_count:
				best_count = count
				best_next = key.trim_prefix(prefix)
	predicted_next_move = best_next


func _detect_repeated_approach() -> void:
	if approach_history.size() < 3:
		repeated_approach_alert = "none"
		return
	var last := approach_history[-1]
	repeated_approach_alert = last if (approach_history[-2] == last and approach_history[-3] == last) else "none"


func get_top_habit() -> String:
	if action_history.is_empty():
		return "none"
	var counts: Dictionary = {}
	for a in action_history:
		counts[a] = counts.get(a, 0) + 1
	var top := "none"
	var top_count := 0
	for a in counts.keys():
		if counts[a] > top_count:
			top_count = counts[a]
			top = a
	return top


func get_whiff_rate() -> float:
	return float(whiffs) / float(attacks) if attacks > 0 else 0.0
