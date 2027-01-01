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
# 只用于限制连续蓄力。破防会清空 current_move，且不一定更新 last_move。
var latest_move: String = ""

var tutorial_controlled: bool = false

# slow (v0.10: high leap -> apex lock -> oblique dive slam)
var slow_windup_total: float = 1.2
var slow_long: bool = false
var slow_dir: Vector3 = Vector3.FORWARD
var slow_hit_done: bool = false
var slow_pose_held: bool = false
var slow_arrive_t: float = 0.0
var slow_hit_hold: float = 0.0
var slow_follow_started: bool = false
var slow_leap_height: float = 5.2
var slow_apex_hold: float = 0.16
var slow_dive_time: float = 0.28
var slow_dive_elapsed: float = 0.0
var slow_start_pos: Vector3 = Vector3.ZERO
var slow_apex_pos: Vector3 = Vector3.ZERO
var slow_target_pos: Vector3 = Vector3.ZERO
var slow_target_locked: bool = false
var slow_phase: String = ""
var slow_force_normal: bool = false
var slow_max_y_seen: float = 0.0
var react_timer: float = 0.0
var was_output: bool = false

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
var charge_hit_flicker: float = 0.0
var charge_visual_strength: float = 0.0

var berserk_left: int = 0
var reposition_target: Vector3 = Vector3.ZERO
var flash_label: String = ""

func setup(g: Node) -> void:
	game = g
	hp = float(ConfigDB.b("maxHp", 1500))
	view = ViewScript.new()
	add_child(view)
	var bt: Array = ConfigDB.f("bossBodyTint", [0.32, 0.30, 0.36, 0.55])
	view.setup("res://assets/models/outfits/Female_Ranger.gltf", float(ConfigDB.f("bossScale", 1.25)), Color(float(bt[0]), float(bt[1]), float(bt[2]), float(bt[3])))
	# 保留 Ranger 深绿兜帽，但整体提亮，避免在暗背景里轮廓发黑。
	view.recolor(Color(2.2, 2.3, 2.1))
	view.attach_prop("res://assets/models/sword_1handed.gltf", "hand_r", float(ConfigDB.f("bossSwordScale", 0.8)), Transform3D(Basis.from_euler(Vector3(0.0, deg_to_rad(90.0), deg_to_rad(90.0))), Vector3(-0.030, 0.051, 0.000)), "boss_sword")
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = float(ConfigDB.b("radius", 0.8))
	cap.height = 2.8
	shape.shape = cap
	shape.position.y = 1.4
	add_child(shape)
	collision_layer = 4
	collision_mask = 1 | 2

func _process(_delta: float) -> void:
	# 蓄力结束、被打断、破防或战斗结束时，停止蓄力音效。
	if game != null and (state != St.CHARGE or not game.is_playing()):
		Sfx.stop("boss_charge")

func _exit_tree() -> void:
	Sfx.stop("boss_charge")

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

func air_height() -> float:
	return maxf(0.0, global_position.y)

func charge_interrupt_ratio() -> float:
	var c: Dictionary = ConfigDB.b("charge", {})
	var imax := maxf(float(c.get("interruptMax", 100)), 1.0)
	return clampf(interrupt / imax, 0.0, 1.0)

func slow_time_to_impact() -> float:
	if state == St.SLOW_DASH and not slow_hit_done:
		return maxf(0.0, slow_dive_time - slow_dive_elapsed)
	if state == St.SLOW_WINDUP and slow_target_locked:
		return maxf(0.0, timer) + slow_dive_time
	return -1.0

func slow_telegraph_progress() -> float:
	if not slow_target_locked:
		return 0.0
	var span := maxf(slow_apex_hold + slow_dive_time, 0.01)
	var rem := slow_time_to_impact()
	if rem < 0.0:
		return 1.0
	return clampf(1.0 - rem / span, 0.0, 1.0)

func _set_airborne(airborne: bool) -> void:
	collision_mask = 1 if airborne else (1 | 2)

func _ground_boss() -> void:
	global_position.y = 0.0
	velocity = Vector3.ZERO
	slow_target_locked = false
	slow_phase = ""
	_set_airborne(false)

func _face_point(pt: Vector3, delta: float) -> void:
	var to_t: Vector3 = pt - global_position
	to_t.y = 0.0
	if to_t.length() < 0.05:
		return
	var target_yaw := atan2(-to_t.x, -to_t.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, clampf(float(ConfigDB.b("turnSpeed", 8)) * delta, 0.0, 1.0))

func _physics_process(delta: float) -> void:
	if game == null or not game.is_playing():
		velocity = Vector3.ZERO
		return
	velocity.x = 0.0
	velocity.z = 0.0
	if react_timer > 0.0:
		react_timer = maxf(0.0, react_timer - delta)
	if charge_hit_flicker > 0.0:
		charge_hit_flicker = maxf(0.0, charge_hit_flicker - delta)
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
	var airborne := (state == St.SLOW_WINDUP and (slow_phase == "rise" or slow_phase == "apex")) or (state == St.SLOW_DASH and not slow_hit_done)
	if state != St.SLOW_DASH and state != St.DEAD:
		if state == St.SLOW_WINDUP and slow_target_locked:
			_face_point(slow_target_pos, delta * 1.5)
		else:
			_face_player(delta)
	if not airborne:
		move_and_slide()
		global_position.y = 0.0
	_clamp_arena()
	_update_visual()

func _update_idle(delta: float) -> void:
	if game.output_window or tutorial_controlled:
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
	elif d > pref + 0.4:
		var toward := to_p.normalized()
		# 玩家拉开时靠近要快过走路，并接近疾跑，避免只跑就能无代价甩开。
		var chase := speed * 1.25
		# 拉开后待机追击略快于玩家疾跑，避免只跑就把间距维持在远处。
		if d > pref + 0.4:
			chase = maxf(chase, float(ConfigDB.p("sprintSpeed", 7.6)) * 1.08)
		velocity.x = toward.x * chase
		velocity.z = toward.z * chase
	if timer <= 0.0:
		if tutorial_controlled:
			timer = 0.2
		else:
			_choose_move()

## 狂暴期间、以及上一招为蓄力时，AI 不能选择蓄力。
func _can_choose_charge() -> bool:
	return berserk_left <= 0 and latest_move != "charge"

func _choose_move() -> void:
	var d := dist_to_player()
	var close_d := float(ConfigDB.b("closeDistance", 3.6))
	var far_d := float(ConfigDB.b("farDistance", 7.5))
	var charge_allowed := _can_choose_charge()
	# 贴脸较久：更可能主动拉开再蓄力
	if charge_allowed and close_linger >= float(ConfigDB.b("closeLingerTime", 3.5)) and randf() < float(ConfigDB.b("closeLingerRetreatChance", 0.6)):
		close_linger = 0.0
		_start_retreat(true)
		return
	var w_fast := 0.2
	var w_slow := 0.25
	var w_charge := 0.35
	if d < close_d:
		w_fast = 0.7
		w_slow = 0.1
		w_charge = 0.2
	elif d > far_d:
		w_fast = 0.1
		w_slow = 0.75
		w_charge = 0.10
	if bool(ConfigDB.b("noRepeatLastMove", true)):
		if last_move == "fast":
			w_fast *= 0.25
		elif last_move == "slow":
			w_slow *= 0.25
		elif last_move == "charge":
			w_charge *= 0.25
	if not charge_allowed:
		w_charge = 0.0
	var roll := randf() * (w_fast + w_slow + w_charge)
	if roll < w_fast:
		_start_fast()
	elif roll < w_fast + w_slow:
		_start_slow()
	elif charge_allowed:
		_start_charge()
	else:
		# randf() 取到 1.0 时也不能选出被禁的蓄力
		_start_slow()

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
	latest_move = "slow"
	state = St.SLOW_WINDUP
	var s: Dictionary = ConfigDB.b("slow", {})
	slow_long = false if slow_force_normal else (randf() < float(s.get("longVariantChance", 0.35)))
	slow_force_normal = false
	slow_windup_total = float(s.get("windupLong" if slow_long else "windup", 1.25)) / _berserk_speed()
	slow_leap_height = float(s.get("leapHeight", 5.2))
	slow_apex_hold = float(s.get("apexHold", 0.16)) / _berserk_speed()
	slow_dive_time = float(s.get("diveTime", 0.28)) / _berserk_speed()
	timer = slow_windup_total
	slow_hit_done = false
	slow_pose_held = false
	slow_arrive_t = 0.0
	slow_dive_elapsed = 0.0
	slow_target_locked = false
	slow_phase = "crouch"
	slow_max_y_seen = 0.0
	global_position.y = 0.0
	slow_start_pos = global_position
	_set_airborne(false)
	Sfx.play("boss_slow")


## 拉开距离时朝玩家靠近。只改追击速度，不改招式判定距离和伤害。
func _chase_player(min_gap: float, speed: float) -> void:
	var to_p: Vector3 = game.player.global_position - global_position
	to_p.y = 0.0
	if to_p.length() <= min_gap:
		return
	var dir := to_p.normalized()
	velocity.x = dir.x * speed
	velocity.z = dir.z * speed

func _lock_slow_target() -> void:
	var tgt := Vector3(game.player.global_position.x, 0.0, game.player.global_position.z)
	var r := float(ConfigDB.a("radius", 15)) - 1.2
	var flat := Vector2(tgt.x, tgt.z)
	if flat.length() > r:
		flat = flat.normalized() * r
		tgt.x = flat.x
		tgt.z = flat.y
	slow_target_pos = tgt
	slow_apex_pos = Vector3(global_position.x, slow_leap_height, global_position.z)
	slow_target_locked = true
	if game != null and game.has_method("update_slow_telegraph_now"):
		game.update_slow_telegraph_now()

func _update_slow_windup(delta: float) -> void:
	timer -= delta
	var elapsed := slow_windup_total - timer
	var pre_apex := maxf(slow_windup_total - slow_apex_hold, 0.4)
	var crouch_dur := pre_apex * 0.48
	var rise_dur := maxf(pre_apex - crouch_dur, 0.22)
	if elapsed < crouch_dur:
		slow_phase = "crouch"
		global_position.y = 0.0
		_set_airborne(false)
		_chase_player(3.6, float(ConfigDB.p("sprintSpeed", 7.6)) * 0.95)
		slow_start_pos = Vector3(global_position.x, 0.0, global_position.z)
	elif elapsed < crouch_dur + rise_dur:
		slow_phase = "rise"
		_set_airborne(true)
		var u := clampf((elapsed - crouch_dur) / rise_dur, 0.0, 1.0)
		var h := slow_leap_height * (1.0 - pow(1.0 - u, 2.2))
		var to_p: Vector3 = game.player.global_position - global_position
		to_p.y = 0.0
		if to_p.length() > 3.2:
			var step := to_p.normalized() * minf(2.4 * delta, to_p.length() - 3.2)
			global_position.x += step.x
			global_position.z += step.z
		global_position.y = h
		slow_max_y_seen = maxf(slow_max_y_seen, h)
	else:
		slow_phase = "apex"
		_set_airborne(true)
		global_position.y = slow_leap_height
		slow_max_y_seen = maxf(slow_max_y_seen, slow_leap_height)
		if not slow_target_locked:
			_lock_slow_target()
	if timer <= 0.0:
		if not slow_target_locked:
			_lock_slow_target()
		state = St.SLOW_DASH
		slow_phase = "dive"
		slow_dive_elapsed = 0.0
		Sfx.play("boss_slow_dash")
		timer = slow_dive_time + 0.16
		var to_t := slow_target_pos - slow_apex_pos
		to_t.y = 0.0
		slow_dir = to_t.normalized() if to_t.length() > 0.01 else Vector3.FORWARD
		slow_hit_done = false
		slow_hit_hold = 0.0
		slow_follow_started = false

func _update_slow_dash(delta: float) -> void:
	var s: Dictionary = ConfigDB.b("slow", {})
	var hit_range := float(s.get("hitRange", 2.8))
	timer -= delta
	if not slow_hit_done:
		slow_dive_elapsed += delta
		var u := clampf(slow_dive_elapsed / maxf(slow_dive_time, 0.05), 0.0, 1.0)
		var ease_u := lerpf(u, u * u, 0.55)
		global_position = slow_apex_pos.lerp(slow_target_pos, ease_u)
		_face_point(slow_target_pos, delta * 2.5)
		if u >= 1.0:
			# 落地瞬间严格归地并按玩家到锁定落点的水平距离结算命中，空中绝不提前结算。
			global_position = Vector3(slow_target_pos.x, 0.0, slow_target_pos.z)
			velocity = Vector3.ZERO
			_set_airborne(false)
			slow_phase = "land"
			slow_target_locked = false
			slow_hit_done = true
			slow_hit_hold = 0.08
			slow_follow_started = false
			if view != null:
				view.scrub("Sword_Attack", 0.52)
			var impact_dist := Vector2(game.player.global_position.x - slow_target_pos.x, game.player.global_position.z - slow_target_pos.z).length()
			if impact_dist <= hit_range:
				var result: String = game.player.receive_boss_attack("slow", float(s.get("damage", 22)) * _damage_mult(), false)
				game.on_slow_slam_impact(slow_target_pos, result != "perfect_dodge")
				if result != "perfect_dodge":
					Sfx.play("slam")
				if result == "perfect_dodge":
					game.on_response_success("slow")
					return
				else:
					game.on_response_fail("slow")
			else:
				# 玩家提前跑出落点圈外：不掉血也不算完美闪避成功，Boss 正常落地进收招。
				game.on_slow_slam_impact(slow_target_pos, false)
				Sfx.play("slam", 0.92, -3.0)
				game.on_response_fail("slow")
	else:
		global_position.y = 0.0
		velocity = Vector3.ZERO
		if slow_hit_hold > 0.0:
			slow_hit_hold -= delta
		elif not slow_follow_started and timer > 0.02:
			slow_follow_started = true
			if view != null:
				view.play_timed("Sword_Attack", [0.52, 0.78], [maxf(timer, 0.08)], 0.0)
	if timer <= 0.0:
		_ground_boss()
		state = St.SLOW_RECOVER
		timer = float(s.get("recover", 0.9))
		_finish_move_count()

func _start_fast() -> void:
	fast_swing_driving = false
	current_move = "fast"
	latest_move = "fast"
	state = St.FAST_WINDUP
	var f: Dictionary = ConfigDB.b("fast", {})
	timer = float(f.get("windup", 0.55)) / _berserk_speed()
	fast_hits = 3 if randf() < float(f.get("threeHitChance", 0.5)) else 2
	fast_index = 0
	fast_slowed = false
	fast_results.clear()
	if game.player != null:
		game.player.clear_combo_defense_bonus()
	Sfx.play("boss_fast")

func _update_fast_windup(delta: float) -> void:
	timer -= delta
	var f: Dictionary = ConfigDB.b("fast", {})
	# 前摇期间追进快刀距离。远处或玩家正在拉开时加快逼近，减少原地空挥。
	var to_p: Vector3 = game.player.global_position - global_position
	to_p.y = 0.0
	var gap := to_p.length()
	if gap > 2.2:
		var dir := to_p.normalized()
		var approach := float(f.get("lungeSpeed", 5)) * 0.5
		if gap > 3.4:
			approach = maxf(approach, float(ConfigDB.p("sprintSpeed", 7.6)) + 1.6)
		# 玩家直线疾跑拉开时，前摇结束仍可能停在快刀判定距离外，第一下空挥。
		# 只提高远处前摇的接近速度，不改判定距离和伤害。
		if gap > 5.2:
			approach = maxf(approach, float(ConfigDB.p("sprintSpeed", 7.6)) + 3.2)
		velocity.x = dir.x * approach
		velocity.z = dir.z * approach
	if timer <= 0.0:
		state = St.FAST_COMBO
		fast_interval = float(f.get("hitInterval", 0.62)) / _berserk_speed()
		timer = 0.0
		fast_waiting_hit = true

func _update_fast(delta: float) -> void:
	var f: Dictionary = ConfigDB.b("fast", {})
	# 连段中若玩家已经跑出贴身距离，继续跟上，避免快刀原地空挥。
	var to_p: Vector3 = game.player.global_position - global_position
	to_p.y = 0.0
	var gap := to_p.length()
	if gap > 2.6:
		var dir := to_p.normalized()
		var approach := float(ConfigDB.p("sprintSpeed", 7.6)) + 1.2
		if gap > float(f.get("hitRange", 3.0)):
			approach += 2.0
		velocity.x = dir.x * approach
		velocity.z = dir.z * approach
	_tick_fast_swing(delta)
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
	# 这一刀的接触姿势要留到判定这一帧画出来。
	fast_contact_hold = true
	fast_contact_hold_name = _swing_for(fast_index)
	fast_contact_hold_time = _swing_contact(fast_index)
	# 接触姿势多留约 5 帧，避免下一帧立刻切到下一刀起手，接触帧看不见。
	fast_contact_hold_left = 0.08
	# 先结算本击，再按（可能已放慢的）间隔排队下一挥，避免精防后动画提前播完、判定还在打。
	if dist_to_player() > float(f.get("hitRange", 3.0)):
		# 闪避会把玩家带出范围：只要闪避时机正确，仍算完美闪避
		if game.player.dodge_evaded_recently():
			fast_results.append("perfect_dodge")
			game.popup("完美闪避", Color(0.6, 0.9, 1.0), game.player.global_position)
			game.on_player_defense_result("perfect_dodge")
			_queue_next_fast_swing()
			return
		fast_results.append("miss")
		game.popup("落空", Color(0.8, 0.8, 0.8), game.player.global_position)
		_queue_next_fast_swing()
		return
	var result: String = game.player.receive_boss_attack("fast", float(f.get("damage", 9)) * _damage_mult(), true)
	fast_results.append(result)
	if result == "perfect_parry" and fast_index == 0 and not fast_slowed:
		# 精防第一下后不再放慢后续连段；改为给玩家后续精防/闪避窗口奖励。
		fast_slowed = true
		game.player.grant_combo_defense_bonus()
		game.popup("精准防御！后续窗口加宽", Color(1.0, 0.95, 0.4), global_position + Vector3(0, 3.2, 0))
		view.flash(Color(1.0, 0.95, 0.5), 0.16, 0.32)
	elif result == "perfect_parry":
		game.popup("精准防御", Color(1.0, 0.95, 0.4), game.player.global_position)
	elif result == "perfect_dodge":
		game.popup("完美闪避", Color(0.6, 0.9, 1.0), game.player.global_position)
	elif result == "block":
		game.popup("普通防御", Color(0.75, 0.75, 0.85), game.player.global_position)
	_queue_next_fast_swing()

## 当前一击已经挥出后，立刻开始下一击起手：整段间隔拉到接触帧，避免停在上一刀末势。
func _queue_next_fast_swing() -> void:
	if fast_index + 1 >= fast_hits:
		return
	var gap := fast_interval
	var nm := _swing_for(fast_index + 1)
	var contact := _swing_contact(fast_index + 1)
	var length: float = view.anim_length(nm)
	next_swing_delay = -1.0
	next_swing_name = nm
	next_swing_contact = contact
	next_swing_windup = gap
	next_swing_len = length
	# 按经过时间直接摆姿势：抬剑、停住、再挥到接触。
	# 不用极短的停顿段，避免一帧跨过去后提前挥完，再弹回起手。
	fast_swing_driving = true
	fast_swing_elapsed = 0.0
	swing_blend_ready = false
	fast_swing_gap = maxf(gap, 0.2)
	# 命中当帧先留在这一刀的接触姿势，下一帧再从起手抬剑。
	# 立刻 scrub 到下一刀起点，会让判定发生时刀已经回到起手。
	if not fast_contact_hold:
		_drive_fast_swing()

func _tick_fast_swing(delta: float) -> void:
	if not fast_swing_driving:
		return
	# 接触保留期间不推进下一刀的时间，保留结束后从下一刀起点重新抬剑。
	if fast_contact_hold or fast_contact_hold_left > 0.0:
		return
	fast_swing_elapsed += delta
	_drive_fast_swing()

## 下一刀从当前击结算后开始，到下一次判定时到达接触帧，然后停在接触姿势，不弹回起手。

func _drive_fast_recover_follow(_delta: float) -> void:
	# A 在接触 0.20 之后会突然抬到头顶，顺着播会弹一下。
	# 接触保留结束后从当前接触姿势混到 Sword_Idle。
	fast_recover_follow = false
	view.play("Sword_Idle", 1.0, 0.28)


func _capture_bone_pose() -> Array:
	var sk: Skeleton3D = view.skeleton
	var out: Array = []
	if sk == null:
		return out
	for i in range(sk.get_bone_count()):
		out.append([sk.get_bone_pose_position(i), sk.get_bone_pose_rotation(i), sk.get_bone_pose_scale(i)])
	return out

func _apply_bone_lerp(u: float) -> void:
	var sk: Skeleton3D = view.skeleton
	if sk == null or swing_blend_from.is_empty() or swing_blend_to.size() != swing_blend_from.size():
		return
	var k := clampf(u, 0.0, 1.0)
	for i in range(sk.get_bone_count()):
		var pa: Vector3 = swing_blend_from[i][0]
		var pb: Vector3 = swing_blend_to[i][0]
		var ra: Quaternion = swing_blend_from[i][1]
		var rb: Quaternion = swing_blend_to[i][1]
		var sa: Vector3 = swing_blend_from[i][2]
		var sb: Vector3 = swing_blend_to[i][2]
		sk.set_bone_pose_position(i, pa.lerp(pb, k))
		sk.set_bone_pose_rotation(i, ra.slerp(rb, k))
		sk.set_bone_pose_scale(i, sa.lerp(sb, k))

func _drive_fast_swing() -> void:
	if view == null or next_swing_name == "":
		return
	# 接触保留约占 0.08 秒。保留结束后先顺着这一刀收到举剑，再经收势把剑放回身侧站姿（收到 0.84；停在 0.62 时剑还举着，切回起手会跳一下），然后抬下一刀。
	# 直接跳回起手站姿会从接触姿势弹一下。
	var span := maxf(fast_swing_gap - 0.08, 0.24)
	var contact := next_swing_contact
	var raise_pt := 0.12
	var follow_end := 0.36
	var follow_dur := minf(0.09, span * 0.18)
	var rec_dur := minf(0.14, span * 0.26)
	var rest_start := follow_dur + rec_dur
	if rest_start > span - 0.16:
		rest_start = maxf(span - 0.16, 0.08)
		follow_dur = rest_start * 0.42
		rec_dur = rest_start - follow_dur
	# 接触后继续播 A 会在 0.20 之后突然抬剑。改成从接触姿势直接混到下一刀的举剑 0.12。
	var blend_dur := minf(0.20, span * 0.40)
	if fast_swing_elapsed <= blend_dur:
		if not swing_blend_ready:
			swing_blend_from = _capture_bone_pose()
			view.scrub(next_swing_name, raise_pt)
			swing_blend_to = _capture_bone_pose()
			swing_blend_ready = true
		var u := clampf(fast_swing_elapsed / maxf(blend_dur, 0.01), 0.0, 1.0)
		_apply_bone_lerp(u)
		return
	swing_blend_ready = false
	# 混合结束时已经在举剑 0.12。后面只停一下，再挥到接触，不再从站姿重新抬。
	var local := fast_swing_elapsed - blend_dur
	var remain := maxf(span - blend_dur, 0.12)
	var hold_pause := minf(0.08, remain * 0.22)
	var swing_start := hold_pause
	if swing_start > remain - 0.08:
		swing_start = maxf(remain - 0.08, 0.0)
	var t := raise_pt
	if local > swing_start and local < remain:
		var u := (local - swing_start) / maxf(remain - swing_start, 0.01)
		t = lerpf(raise_pt, contact, clampf(u, 0.0, 1.0))
	elif local >= remain:
		t = contact
	view.scrub(next_swing_name, t)

var fast_contact_hold: bool = false
var fast_contact_hold_left: float = 0.0
var fast_contact_hold_name: String = ""
var fast_contact_hold_time: float = 0.25
var fast_swing_driving: bool = false
# 第三下接触保留结束后，顺着收势回到站姿，避免停在接触姿势或直接弹回待机。
var fast_recover_follow: bool = false
var fast_recover_follow_t: float = 0.0
var fast_swing_elapsed: float = 0.0
var swing_blend_ready: bool = false
var swing_blend_from: Array = []
var swing_blend_to: Array = []
var fast_swing_gap: float = 0.6

var next_swing_delay: float = -1.0
var next_swing_name: String = ""
var next_swing_contact: float = 0.25
var next_swing_windup: float = 0.15
var next_swing_len: float = 0.43

func _end_fast() -> void:
	fast_swing_driving = false
	if game.player != null:
		game.player.clear_combo_defense_bonus()
	var ok := fast_results.size() == fast_hits
	for r in fast_results:
		if r != "perfect_parry" and r != "perfect_dodge":
			ok = false
	if ok:
		game.on_response_success("fast")
		return
	game.on_response_fail("fast")
	state = St.FAST_RECOVER
	fast_recover_follow = true
	fast_recover_follow_t = 0.0
	var f: Dictionary = ConfigDB.b("fast", {})
	timer = float(f.get("recover", 0.8))
	_finish_move_count()

func _start_charge() -> void:
	current_move = "charge"
	latest_move = "charge"
	state = St.CHARGE
	var c: Dictionary = ConfigDB.b("charge", {})
	charge_total = float(c.get("duration", 5.0))
	timer = charge_total
	interrupt = 0.0
	Sfx.play("boss_charge")

func _update_charge(delta: float) -> void:
	timer -= delta
	# 蓄力站桩：停在起手位置，不再边蓄力边追玩家（追击只保留在慢刀/快刀前摇）。
	velocity.x = 0.0
	velocity.z = 0.0
	if timer <= 0.0:
		# 未打断：狂暴接下来两招
		berserk_left = int(ConfigDB.b("berserkMoves", 2)) + 1  # 本招结束时会减 1，所以 +1
		Sfx.stop("boss_charge")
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
		view.flash(Color(0.85, 0.6, 1.0), 0.28, 1.2)
		view.play_once("Hit_Chest" if view.has("Hit_Chest") else "Hit_Head", 0.34, 0.05)
		react_timer = 0.30
		visual_key = "react"
		Sfx.stop("boss_charge")
		Sfx.play("boss_interrupt")
		game.on_response_success("charge")
		return true
	charge_hit_flicker = 0.22
	var r := charge_interrupt_ratio()
	if view != null:
		view.flash(Color(0.92, 0.72, 1.0), 0.12, 0.65 + 0.60 * r)
	return false

func _start_retreat(then_charge: bool) -> void:
	state = St.RETREAT
	pending_charge_after_retreat = then_charge
	if then_charge:
		latest_move = "charge"
	var r: Dictionary = ConfigDB.b("retreat", {})
	timer = float(r.get("time", 0.9))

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
	_ground_boss()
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
	_ground_boss()
	Sfx.stop("boss_charge")
	state = St.OUTPUT
	was_output = true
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
	# 收招追击原先慢于玩家疾跑，收招期间会被拉开。略快于疾跑，不改判定。
	_chase_player(3.8, float(ConfigDB.p("sprintSpeed", 7.6)) * 1.06)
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
	view.flash(Color(1.0, 0.94, 0.82), 0.09, 0.85)
	if hp <= 0.0:
		_ground_boss()
		hp = 0.0
		state = St.DEAD
		Sfx.stop("boss_charge")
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

var visual_key: String = ""
var telegraph_time: float = 0.0


func _locked_locomotion() -> String:
	var local := global_transform.basis.inverse() * Vector3(velocity.x, 0.0, velocity.z)
	local.y = 0.0
	if absf(local.x) > absf(local.z) + 0.15:
		return "M2M_Strafe_left" if local.x < 0.0 else "M2M_Strafe_right"
	if local.z > 0.15:
		return "M2M_Walk_Backwards"
	return "Jog_Fwd"

func _swing_for(i: int) -> String:
	# Sword_Regular_B 全程刀身竖着，命中帧刀碰不到玩家。快刀三下都用能落到玩家身上的 A。
	return "Sword_Regular_A"

func _swing_contact(i: int) -> float:
	# 侧视核对：A 在 0.20 刀还垂在 Boss 身侧，0.24 刀才横着伸向玩家。0.28 已经抬起。
	return 0.24

## 只在进入新状态时切换动作，避免每帧重播打断混合。
func _update_visual() -> void:
	if view == null:
		return
	var blend := float(ConfigDB.f("animBlend", 0.16))
	var blend_a := float(ConfigDB.f("animBlendAction", 0.07))
	var tint := Color(1, 1, 1)
	var strength := 0.0
	var key := ""
	match state:
		St.IDLE, St.DECIDE, St.REPOSITION:
			if react_timer > 0.0 and visual_key == "react":
				key = "react"
			else:
				var sp := Vector2(velocity.x, velocity.z).length()
				var loco := _locked_locomotion() if sp > 0.3 else "Sword_Idle"
				if loco == "Jog_Fwd" and sp > 5.5:
					loco = "Sprint"
				key = loco
				if key != visual_key:
					var anim_sp := clampf(sp / 4.2, 0.9, 1.35) if loco != "Sword_Idle" else 1.0
					var b_use := 0.24 if was_output else blend
					was_output = false
					view.play(loco, anim_sp, b_use)
		St.SLOW_WINDUP:
			var elapsed: float = slow_windup_total - timer
			var pre_apex := maxf(slow_windup_total - slow_apex_hold, 0.4)
			var crouch_dur := pre_apex * 0.48
			var rise_dur := maxf(pre_apex - crouch_dur, 0.22)
			if slow_phase == "crouch":
				key = "slow_crouch"
				var cu := clampf(elapsed / maxf(crouch_dur, 0.10), 0.0, 1.0)
				if view.has("Jump_Start"):
					var jlen: float = float(view.anim_length("Jump_Start"))
					view.scrub("Jump_Start", clampf(cu * jlen * 0.85, 0.0, maxf(jlen - 0.02, 0.0)))
				else:
					view.scrub("Sword_Attack", lerpf(0.0, 0.14, cu))
				tint = Color(1.0, 0.38, 0.12)
				strength = 0.16
			elif slow_phase == "rise":
				key = "slow_rise"
				var ru := clampf((elapsed - crouch_dur) / rise_dur, 0.0, 1.0)
				view.scrub("Sword_Attack", lerpf(0.06, 0.20, ru))
				tint = Color(1.0, 0.46, 0.14)
				strength = 0.24
			else:
				key = "slow_apex"
				slow_pose_held = true
				view.scrub("Sword_Attack", 0.20)
				tint = Color(1.0, 0.52, 0.16)
				strength = 0.34
		St.SLOW_DASH:
			key = "slow_dash"
			if not slow_hit_done:
				var u := clampf(slow_dive_elapsed / maxf(slow_dive_time, 0.05), 0.0, 1.0)
				var ease_u := lerpf(u, u * u, 0.55)
				view.scrub("Sword_Attack", lerpf(0.20, 0.52, ease_u))
			tint = Color(1.0, 0.22, 0.06)
			strength = 1.0
		St.SLOW_RECOVER, St.FAST_RECOVER, St.CHARGE_RECOVER:
			if react_timer > 0.0 and visual_key == "react":
				key = "react"
			else:
				var sp := Vector2(velocity.x, velocity.z).length()
				var can_loco := not fast_contact_hold and fast_contact_hold_left <= 0.0 and not fast_recover_follow
				if can_loco and sp > 0.3:
					var loco := _locked_locomotion()
					if loco == "Jog_Fwd" and sp > 5.5:
						loco = "Sprint"
					key = "recover_" + loco
					if key != visual_key:
						view.play(loco, clampf(sp / 4.2, 0.9, 1.35), blend)
				else:
					key = "recover"
					if key != visual_key:
						view.play("Sword_Idle", 1.0, blend)
		St.FAST_WINDUP:
			key = "fast_windup"
			if key != visual_key:
				var fw := timer
				# 快刀前摇：先侧身举剑，末段开始挥出，接触帧对准第一下判定
				view.play_timed("Sword_Regular_A", [0.0, 0.12, 0.24], [maxf(fw - 0.12, 0.05), 0.12], blend_a)
			tint = Color(1.0, 0.88, 0.12)
			strength = 1.0
		St.FAST_COMBO:
			key = "fast_combo"
			# 下一刀的骨骼推进已在 _update_fast -> _tick_fast_swing 中统一驱动，
			# 不在此重复调用，避免接触保留期内提前触发骨骼混合采样。
			tint = Color(1.0, 0.92, 0.25) if fast_slowed else Color(1.0, 0.85, 0.2)
			# 连段里黄色提示会把身体和刀身冲淡。前摇仍保持亮黄，接触阶段降低叠色，方便看清刀有没有打到。
			strength = 0.32 if fast_slowed else 0.22
		St.CHARGE:
			var csp := Vector2(velocity.x, velocity.z).length()
			if csp > 0.3:
				var cloco := "Sprint" if csp > 5.5 else "Jog_Fwd"
				key = "charge_" + cloco
				if key != visual_key:
					view.play(cloco, clampf(csp / 4.2, 0.95, 1.35), blend)
			else:
				key = "charge_idle"
				if key != visual_key:
					view.play("M2M_Power Up", 0.95, blend)
			var cr := charge_interrupt_ratio()
			var base_str := lerpf(1.05, 0.24, cr)
			var flick_amp := (0.06 + 0.26 * cr) + (0.28 if charge_hit_flicker > 0.0 else 0.0)
			var flick := sin(telegraph_time * (14.0 + 28.0 * cr)) * flick_amp
			charge_visual_strength = base_str
			tint = Color(0.65, 0.28, 1.0).lerp(Color(0.90, 0.78, 1.0), cr * 0.55)
			strength = clampf(base_str + flick, 0.10, 1.25)
		St.RETREAT:
			key = "retreat"
			if key != visual_key:
				view.play("M2M_Walk_Backwards", 1.35, blend)
			tint = Color(0.25, 0.9, 0.9)
			strength = 0.9
		St.OUTPUT:
			key = "output"
			if key != visual_key:
				view.play("M2M_Kneeling Tired", 1.0, blend)
			tint = Color(0.4, 0.68, 1.0)
			strength = 0.8
		St.DEAD:
			key = "dead"
			if key != visual_key:
				view.play_once("Death01", 1.8, blend)
	if fast_contact_hold and view != null and fast_contact_hold_name != "":
		view.scrub(fast_contact_hold_name, fast_contact_hold_time)
		fast_contact_hold = false
	elif fast_contact_hold_left > 0.0 and view != null and fast_contact_hold_name != "":
		view.scrub(fast_contact_hold_name, fast_contact_hold_time)
		fast_contact_hold_left -= get_physics_process_delta_time()
	elif fast_recover_follow and state == St.FAST_RECOVER and visual_key != "react":
		_drive_fast_recover_follow(get_physics_process_delta_time())
	if state != St.FAST_RECOVER:
		fast_recover_follow = false
	visual_key = key
	if is_berserk() and state != St.DEAD and state != St.OUTPUT:
		tint = tint.lerp(Color(1.0, 0.12, 0.08), 0.55) if strength > 0.0 else Color(1.0, 0.14, 0.10)
		strength = maxf(strength, 0.72)
	if strength > 0.0:
		var pulse := float(ConfigDB.f("telegraphPulse", 0.25))
		telegraph_time += get_physics_process_delta_time()
		var wave := 1.0 + pulse * sin(telegraph_time * 14.0)
		var k := float(ConfigDB.f("telegraphStrength", 0.85)) * strength * wave
		# 预警主信号聚焦在 Boss 巨剑剑身发光，角色本体只保留极克制的微光，杜绝纯色塑料感。
		var blade_col := tint
		var blade_str := clampf(strength * 1.05 * wave, 0.35, 1.35)
		if state == St.SLOW_WINDUP or state == St.SLOW_DASH:
			blade_col = Color(1.0, 0.28, 0.08)
			blade_str = clampf(strength * 1.15 * wave, 0.75, 1.40)
		elif state == St.CHARGE:
			blade_col = Color(0.76, 0.34, 1.0)
			blade_str = clampf(1.10 * wave, 0.85, 1.35)
		elif state == St.OUTPUT:
			blade_col = Color(0.45, 0.72, 1.0)
			blade_str = 0.35
		view.set_prop_glow("boss_sword", blade_col, blade_str)
		view.set_tint(tint, k)
	else:
		view.clear_prop_glow("boss_sword")
		view.clear_tint()

func state_name() -> String:
	return St.keys()[state]

## 被玩家打中时的受击反应（只改表现）。蓄力、输出窗口、死亡时不打断当前姿势。
func react_hit() -> void:
	if state == St.CHARGE or state == St.OUTPUT or state == St.DEAD:
		return
	if state == St.IDLE or state == St.DECIDE or state == St.REPOSITION or state == St.SLOW_RECOVER or state == St.FAST_RECOVER or state == St.CHARGE_RECOVER:
		view.play_once("Hit_Chest" if view.has("Hit_Chest") else "Hit_Head", 0.35, 0.05)
		react_timer = 0.30
		visual_key = "react"

## 被精准防御弹开：短促后仰。
## 快刀连招中不能切掉后续挥砍队列，否则会出现「站着不动却还能打中」的假动作。
func react_parried() -> void:
	if state == St.DEAD or state == St.OUTPUT:
		return
	if state == St.FAST_COMBO or state == St.FAST_WINDUP:
		# 只闪白，不 freeze：冻动画会把后续挥砍卡在上一刀末势。
		view.flash(Color(1.0, 0.95, 0.55), 0.14, 0.28)
		return
	view.play_once("Hit_Chest" if view.has("Hit_Chest") else "Hit_Head", 0.38, 0.04)
	react_timer = 0.32
	visual_key = "react"
	next_swing_delay = -1.0

## 供主场景驱动 Boss 剑刃刀光轨迹（严格对齐慢刀/快刀实际挥砍活跃段）。
func slash_trail_state() -> Dictionary:
	if state == St.SLOW_DASH:
		var active_slow := (not slow_hit_done) or slow_hit_hold > 0.0 or (slow_follow_started and timer > 0.04)
		return { "active": active_slow, "kind": "slow" }
	if state == St.FAST_WINDUP:
		return { "active": timer <= 0.13, "kind": "fast" }
	if state == St.FAST_COMBO:
		var active_fast := fast_contact_hold or fast_contact_hold_left > 0.0 or (fast_swing_driving and not swing_blend_ready and fast_swing_elapsed > 0.18)
		return { "active": active_fast, "kind": "fast" }
	return { "active": false, "kind": "" }
