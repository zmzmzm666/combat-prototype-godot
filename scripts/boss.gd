extends CharacterBody3D
## Boss：按距离加权选招，慢刀 / 快刀 / 蓄力，主动后撤蓄力，成功应对后自己拉开。

const ViewScript = preload("res://scripts/actor_view.gd")

enum St { IDLE, DECIDE, SLOW_WINDUP, SLOW_DASH, SLOW_RECOVER, FAST_WINDUP, FAST_COMBO, FAST_RECOVER, CHARGE, CHARGE_RECOVER, RETREAT, REPOSITION, OUTPUT, DEAD }

var game: Node
var view: Node3D
var state: int = St.IDLE
var hp: float = 1500.0

var timer: float = 0.0
var last_move: String = ""
var current_move: String = ""
var close_linger: float = 0.0
var pending_charge_after_retreat: bool = false

# slow
var slow_windup_total: float = 1.2
var slow_long: bool = false
var slow_dir: Vector3 = Vector3.FORWARD
var slow_hit_done: bool = false

# fast
var fast_hits: int = 2
var fast_index: int = 0
var fast_interval: float = 0.6
var fast_slowed: bool = false
var fast_results: Array[String] = []
var fast_waiting_hit: bool = false

# charge
var interrupt: float = 0.0
var charge_total: float = 5.0

var berserk_left: int = 0
var reposition_target: Vector3 = Vector3.ZERO
var flash_label: String = ""

func setup(g: Node) -> void:
	game = g
	hp = float(ConfigDB.b("maxHp", 1500))
	view = ViewScript.new()
	add_child(view)
	view.setup("res://assets/models/Skeleton_Warrior.glb", float(ConfigDB.b("scale", 1.7)))
	view.attach_prop("res://assets/models/sword_1handed.gltf", "handslot.r", 1.3)
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = float(ConfigDB.b("radius", 0.8))
	cap.height = 2.8
	shape.shape = cap
	shape.position.y = 1.4
	add_child(shape)
	collision_layer = 4
	collision_mask = 1 | 2

func max_hp() -> float:
	return float(ConfigDB.b("maxHp", 1500))

func dist_to_player() -> float:
	var d: Vector3 = game.player.global_position - global_position
	d.y = 0.0
	return d.length()

func is_berserk() -> bool:
	return berserk_left > 0

func is_charging() -> bool:
	return state == St.CHARGE

func _physics_process(delta: float) -> void:
	if game == null or not game.is_playing():
		velocity = Vector3.ZERO
		return
	velocity.x = 0.0
	velocity.z = 0.0
	match state:
		St.IDLE, St.DECIDE:
			_update_idle(delta)
		St.SLOW_WINDUP:
			_update_slow_windup(delta)
		St.SLOW_DASH:
			_update_slow_dash(delta)
		St.SLOW_RECOVER:
			_countdown_to_idle(delta)
		St.FAST_WINDUP:
			_update_fast_windup(delta)
		St.FAST_COMBO:
			_update_fast(delta)
		St.FAST_RECOVER:
			_countdown_to_idle(delta)
		St.CHARGE:
			_update_charge(delta)
		St.CHARGE_RECOVER:
			_countdown_to_idle(delta)
		St.RETREAT:
			_update_retreat(delta)
		St.REPOSITION:
			_update_reposition(delta)
		St.OUTPUT:
			pass
		St.DEAD:
			pass
	if state != St.SLOW_DASH and state != St.DEAD:
		_face_player(delta)
	move_and_slide()
	_clamp_arena()
	_update_visual()

func _update_idle(delta: float) -> void:
	if game.output_window:
		return
	timer -= delta
	var d := dist_to_player()
	if d < float(ConfigDB.b("closeDistance", 3.6)):
		close_linger += delta
	else:
		close_linger = maxf(0.0, close_linger - delta * 0.5)
	# 调整站位：太近就稍微退开，太远就靠近，保持在偏好距离附近
	var pref := float(ConfigDB.b("preferredDistance", 5.2))
	var to_p: Vector3 = game.player.global_position - global_position
	to_p.y = 0.0
	var speed := float(ConfigDB.b("moveSpeed", 3.2))
	if d < pref - 1.0:
		var away := -to_p.normalized()
		velocity.x = away.x * speed * 0.7
		velocity.z = away.z * speed * 0.7
	elif d > pref + 1.6:
		var toward := to_p.normalized()
		velocity.x = toward.x * speed * 0.6
		velocity.z = toward.z * speed * 0.6
	if timer <= 0.0:
		_choose_move()

func _choose_move() -> void:
	var d := dist_to_player()
	var close_d := float(ConfigDB.b("closeDistance", 3.6))
	var far_d := float(ConfigDB.b("farDistance", 7.5))
	# 贴脸较久：更可能主动拉开再蓄力
	if close_linger >= float(ConfigDB.b("closeLingerTime", 3.5)) and randf() < float(ConfigDB.b("closeLingerRetreatChance", 0.6)):
		close_linger = 0.0
		_start_retreat(true)
		return
	var w_fast := 0.2
	var w_slow := 0.25
	var w_charge := 0.55
	if d < close_d:
		w_fast = 0.7
		w_slow = 0.1
		w_charge = 0.2
	elif d > far_d:
		w_fast = 0.1
		w_slow = 0.75
		w_charge = 0.15
	if bool(ConfigDB.b("noRepeatLastMove", true)):
		if last_move == "fast":
			w_fast *= 0.25
		elif last_move == "slow":
			w_slow *= 0.25
		elif last_move == "charge":
			w_charge *= 0.25
	var roll := randf() * (w_fast + w_slow + w_charge)
	if roll < w_fast:
		_start_fast()
	elif roll < w_fast + w_slow:
		_start_slow()
	else:
		_start_charge()

func force_move(move: String) -> void:
	pending_charge_after_retreat = false
	match move:
		"fast":
			_start_fast()
		"slow":
			_start_slow()
		"charge":
			_start_charge()
		"retreat":
			_start_retreat(true)

func _berserk_speed() -> float:
	return float(ConfigDB.b("berserkSpeedMultiplier", 1.15)) if is_berserk() else 1.0

func _damage_mult() -> float:
	return float(ConfigDB.b("berserkDamageMultiplier", 1.6)) if is_berserk() else 1.0

func _start_slow() -> void:
	current_move = "slow"
	state = St.SLOW_WINDUP
	var s: Dictionary = ConfigDB.b("slow", {})
	slow_long = randf() < float(s.get("longVariantChance", 0.35))
	slow_windup_total = float(s.get("windupLong" if slow_long else "windup", 1.25)) / _berserk_speed()
	timer = slow_windup_total
	slow_hit_done = false
	game.move_banner("慢刀" + ("（延迟）" if slow_long else ""), Color(1.0, 0.45, 0.2))

func _update_slow_windup(delta: float) -> void:
	timer -= delta
	if timer <= 0.0:
		state = St.SLOW_DASH
		var s: Dictionary = ConfigDB.b("slow", {})
		timer = float(s.get("dashTime", 0.45))
		var to_p: Vector3 = game.player.global_position - global_position
		to_p.y = 0.0
		slow_dir = to_p.normalized() if to_p.length() > 0.01 else Vector3.FORWARD
		slow_hit_done = false

func _update_slow_dash(delta: float) -> void:
	var s: Dictionary = ConfigDB.b("slow", {})
	var sp := float(s.get("dashSpeed", 16))
	velocity.x = slow_dir.x * sp
	velocity.z = slow_dir.z * sp
	timer -= delta
	if not slow_hit_done and dist_to_player() <= float(s.get("hitRange", 2.8)):
		slow_hit_done = true
		var result: String = game.player.receive_boss_attack("slow", float(s.get("damage", 22)) * _damage_mult(), false)
		Sfx.play("slam")
		if result == "perfect_dodge":
			game.on_response_success("slow")
			return
		else:
			game.on_response_fail("slow")
	if timer <= 0.0:
		if not slow_hit_done:
			game.on_response_fail("slow")
		state = St.SLOW_RECOVER
		timer = float(s.get("recover", 0.9))
		_finish_move_count()

func _start_fast() -> void:
	current_move = "fast"
	state = St.FAST_WINDUP
	var f: Dictionary = ConfigDB.b("fast", {})
	timer = float(f.get("windup", 0.55)) / _berserk_speed()
	fast_hits = 3 if randf() < float(f.get("threeHitChance", 0.5)) else 2
	fast_index = 0
	fast_slowed = false
	fast_results.clear()
	game.move_banner("快刀 ×%d" % fast_hits, Color(1.0, 0.9, 0.25))

func _update_fast_windup(delta: float) -> void:
	timer -= delta
	var f: Dictionary = ConfigDB.b("fast", {})
	# 小幅逼近
	var to_p: Vector3 = game.player.global_position - global_position
	to_p.y = 0.0
	if to_p.length() > 2.2:
		var dir := to_p.normalized()
		velocity.x = dir.x * float(f.get("lungeSpeed", 5)) * 0.5
		velocity.z = dir.z * float(f.get("lungeSpeed", 5)) * 0.5
	if timer <= 0.0:
		state = St.FAST_COMBO
		fast_interval = float(f.get("hitInterval", 0.62)) / _berserk_speed()
		timer = 0.0
		fast_waiting_hit = true

func _update_fast(delta: float) -> void:
	var f: Dictionary = ConfigDB.b("fast", {})
	timer -= delta
	if timer > 0.0:
		return
	if fast_waiting_hit:
		_fast_hit()
		fast_waiting_hit = false
		fast_index += 1
		if fast_index >= fast_hits:
			_end_fast()
			return
		timer = fast_interval * 0.35
	else:
		fast_waiting_hit = true
		timer = fast_interval * 0.65

func _fast_hit() -> void:
	var f: Dictionary = ConfigDB.b("fast", {})
	view.play_once("1H_Melee_Attack_Slice_Horizontal" if fast_index % 2 == 0 else "1H_Melee_Attack_Slice_Diagonal", 0.35)
	if dist_to_player() > float(f.get("hitRange", 3.0)):
		# 闪避会把玩家带出范围：只要闪避时机正确，仍算完美闪避
		if game.player.dodge_evaded_recently():
			fast_results.append("perfect_dodge")
			game.popup("完美闪避", Color(0.6, 0.9, 1.0), game.player.global_position)
			return
		fast_results.append("miss")
		game.popup("落空", Color(0.8, 0.8, 0.8), game.player.global_position)
		return
	var result: String = game.player.receive_boss_attack("fast", float(f.get("damage", 9)) * _damage_mult(), true)
	fast_results.append(result)
	if result == "perfect_parry" and fast_index == 0 and not fast_slowed:
		fast_slowed = true
		fast_interval = float(f.get("slowedHitInterval", 0.95)) / _berserk_speed()
		game.popup("精准防御！动作放慢", Color(1.0, 0.95, 0.4), global_position + Vector3(0, 3.2, 0))
		view.flash(Color(1.0, 0.95, 0.5), 0.25)
	elif result == "perfect_parry":
		game.popup("精准防御", Color(1.0, 0.95, 0.4), game.player.global_position)
	elif result == "perfect_dodge":
		game.popup("完美闪避", Color(0.6, 0.9, 1.0), game.player.global_position)
	elif result == "block":
		game.popup("普通防御", Color(0.75, 0.75, 0.85), game.player.global_position)

func _end_fast() -> void:
	var ok := fast_results.size() == fast_hits
	for r in fast_results:
		if r != "perfect_parry" and r != "perfect_dodge":
			ok = false
	if ok:
		game.on_response_success("fast")
		return
	game.on_response_fail("fast")
	state = St.FAST_RECOVER
	var f: Dictionary = ConfigDB.b("fast", {})
	timer = float(f.get("recover", 0.8))
	_finish_move_count()

func _start_charge() -> void:
	current_move = "charge"
	state = St.CHARGE
	var c: Dictionary = ConfigDB.b("charge", {})
	charge_total = float(c.get("duration", 5.0))
	timer = charge_total
	interrupt = 0.0
	game.move_banner("蓄力", Color(0.75, 0.45, 1.0))

func _update_charge(delta: float) -> void:
	timer -= delta
	if timer <= 0.0:
		# 未打断：狂暴接下来两招
		berserk_left = int(ConfigDB.b("berserkMoves", 2)) + 1  # 本招结束时会减 1，所以 +1
		game.on_charge_failed()
		state = St.CHARGE_RECOVER
		var c: Dictionary = ConfigDB.b("charge", {})
		timer = float(c.get("failRecover", 0.6))
		_finish_move_count()
		last_move = "charge"

func add_interrupt(amount: float) -> bool:
	if state != St.CHARGE:
		return false
	interrupt += amount
	var c: Dictionary = ConfigDB.b("charge", {})
	if interrupt >= float(c.get("interruptMax", 100)):
		interrupt = float(c.get("interruptMax", 100))
		game.on_response_success("charge")
		return true
	return false

func _start_retreat(then_charge: bool) -> void:
	state = St.RETREAT
	pending_charge_after_retreat = then_charge
	var r: Dictionary = ConfigDB.b("retreat", {})
	timer = float(r.get("time", 0.9))
	game.move_banner("后撤", Color(0.4, 0.9, 0.9))

func _update_retreat(delta: float) -> void:
	var r: Dictionary = ConfigDB.b("retreat", {})
	var away: Vector3 = global_position - game.player.global_position
	away.y = 0.0
	if away.length() > 0.01:
		away = away.normalized()
		velocity.x = away.x * float(r.get("speed", 7))
		velocity.z = away.z * float(r.get("speed", 7))
	timer -= delta
	if timer <= 0.0:
		if pending_charge_after_retreat:
			pending_charge_after_retreat = false
			_start_charge()
		else:
			state = St.IDLE
			timer = float(ConfigDB.b("decisionDelay", 0.9))

func start_reposition() -> void:
	state = St.REPOSITION
	timer = float(ConfigDB.b("repositionTime", 0.8))
	var away: Vector3 = global_position - game.player.global_position
	away.y = 0.0
	if away.length() < 0.01:
		away = Vector3.BACK
	away = away.normalized()
	# 稍微偏一点方向，避免总落在同一距离
	away = away.rotated(Vector3.UP, randf_range(-0.6, 0.6))
	var dist := float(ConfigDB.b("repositionDistance", 5.4)) + randf_range(-0.6, 0.8)
	reposition_target = game.player.global_position + away * dist
	reposition_target.y = 0.0
	var r := float(ConfigDB.a("radius", 15)) - 1.5
	var flat := Vector2(reposition_target.x, reposition_target.z)
	if flat.length() > r:
		flat = flat.normalized() * r
		reposition_target.x = flat.x
		reposition_target.z = flat.y

func _update_reposition(delta: float) -> void:
	timer -= delta
	var to_t: Vector3 = reposition_target - global_position
	to_t.y = 0.0
	if to_t.length() > 0.3:
		var dir := to_t.normalized()
		var sp := maxf(float(ConfigDB.b("moveSpeed", 3.2)) * 2.2, to_t.length() / maxf(timer, 0.05))
		velocity.x = dir.x * sp
		velocity.z = dir.z * sp
	if timer <= 0.0:
		state = St.IDLE
		timer = float(ConfigDB.b("decisionDelay", 0.9)) * 0.6

func enter_output() -> void:
	state = St.OUTPUT
	current_move = ""
	view.flash(Color(0.6, 0.8, 1.0), 0.3)

func exit_output() -> void:
	if state == St.DEAD:
		return
	start_reposition()

func interrupt_by_break() -> void:
	pending_charge_after_retreat = false
	enter_output()

func _countdown_to_idle(delta: float) -> void:
	timer -= delta
	if timer <= 0.0:
		last_move = current_move
		state = St.IDLE
		timer = float(ConfigDB.b("decisionDelay", 0.9))

func _finish_move_count() -> void:
	if berserk_left > 0:
		berserk_left -= 1

func take_damage(amount: float) -> void:
	if state == St.DEAD:
		return
	hp -= amount
	view.flash(Color(1, 1, 1), 0.1)
	if hp <= 0.0:
		hp = 0.0
		state = St.DEAD
		game.on_boss_dead()

func _face_player(delta: float) -> void:
	var to_p: Vector3 = game.player.global_position - global_position
	to_p.y = 0.0
	if to_p.length() < 0.05:
		return
	var target_yaw := atan2(-to_p.x, -to_p.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, clampf(float(ConfigDB.b("turnSpeed", 8)) * delta, 0.0, 1.0))

func _clamp_arena() -> void:
	var r := float(ConfigDB.a("radius", 15)) - 1.0
	var flat := Vector2(global_position.x, global_position.z)
	if flat.length() > r:
		flat = flat.normalized() * r
		global_position.x = flat.x
		global_position.z = flat.y

func _update_visual() -> void:
	if view == null:
		return
	var tint := Color(1, 1, 1)
	var strength := 0.0
	match state:
		St.IDLE, St.DECIDE, St.REPOSITION:
			var sp := Vector2(velocity.x, velocity.z).length()
			view.play("Walking_A" if sp > 0.3 else "Idle_Combat")
		St.SLOW_WINDUP:
			view.play("2H_Melee_Attack_Chop", 0.35 if not slow_long else 0.22)
			tint = Color(1.0, 0.25, 0.1) if slow_long else Color(1.0, 0.5, 0.15)
			strength = 0.9
		St.SLOW_DASH:
			view.play("Running_A", 1.8)
			tint = Color(1.0, 0.3, 0.1)
			strength = 0.7
		St.SLOW_RECOVER, St.FAST_RECOVER, St.CHARGE_RECOVER:
			view.play("Idle_Combat")
		St.FAST_WINDUP:
			view.play("1H_Melee_Attack_Slice_Horizontal", 0.5)
			tint = Color(1.0, 0.9, 0.15)
			strength = 0.9
		St.FAST_COMBO:
			tint = Color(1.0, 0.85, 0.2)
			strength = 0.45
		St.CHARGE:
			view.play("Spellcasting", 1.0)
			tint = Color(0.65, 0.3, 1.0)
			strength = 1.0
		St.RETREAT:
			view.play("Dodge_Backward", 1.0)
			tint = Color(0.3, 0.9, 0.9)
			strength = 0.8
		St.OUTPUT:
			view.play("Hit_B", 0.6)
			tint = Color(0.45, 0.7, 1.0)
			strength = 0.7
		St.DEAD:
			view.play("Death_A")
	if is_berserk() and state != St.DEAD and state != St.OUTPUT:
		tint = Color(1.0, 0.1, 0.1)
		strength = maxf(strength, 0.55)
	if strength > 0.0:
		view.set_tint(tint, strength)
	else:
		view.clear_tint()

func state_name() -> String:
	return St.keys()[state]
