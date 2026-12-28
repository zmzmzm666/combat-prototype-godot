extends CharacterBody3D
## 玩家：移动、三段轻攻击、闪避/疾奔、防御/精准防御、喝药、破防技、精力。

const ViewScript = preload("res://scripts/actor_view.gd")

enum St { MOVE, ATTACK, DODGE, DODGE_RECOVER, BLOCK, DRINK, BREAK, STUN, DEAD }

var game: Node
var view: Node3D
var state: int = St.MOVE

var hp: float = 100.0
var stamina: float = 100.0
var exhausted: bool = false
var regen_delay: float = 0.0
var potions: int = 3

# attack
var combo_index: int = 0
var attack_phase: String = ""   # windup / active / recover
var phase_timer: float = 0.0
var combo_queued: bool = false
var combo_reset: float = 0.0
var swing_hit: bool = false

# dodge
var dodge_dir: Vector3 = Vector3.BACK
var dodge_timer: float = 0.0
var dodge_held_time: float = 0.0
var sprinting: bool = false

# block
var parry_timer: float = 0.0
var parry_cd: float = 0.0
var blocking: bool = false

# drink
var drink_timer: float = 0.0
var drink_healed: bool = false

# break
var break_timer: float = 0.0

var stun_timer: float = 0.0
var invuln_debug: bool = false

# 测试用：脚本注入输入
var scripted: bool = false
var script_move: Vector2 = Vector2.ZERO
var script_pressed: Dictionary = {}
var script_held: Dictionary = {}

func setup(g: Node) -> void:
	game = g
	hp = float(ConfigDB.p("maxHp", 100))
	stamina = float(ConfigDB.p("maxStamina", 100))
	potions = int(ConfigDB.p("potionCount", 3))
	view = ViewScript.new()
	add_child(view)
	view.setup("res://assets/models/Knight.glb", 1.0)
	view.attach_prop("res://assets/models/sword_1handed.gltf", "handslot.r")
	view.attach_prop("res://assets/models/shield_round.gltf", "handslot.l")
	var shape := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = float(ConfigDB.p("radius", 0.45))
	cap.height = 1.8
	shape.shape = cap
	shape.position.y = 0.9
	add_child(shape)
	collision_layer = 2
	collision_mask = 1 | 4

func max_hp() -> float:
	return float(ConfigDB.p("maxHp", 100))

func max_stamina() -> float:
	return float(ConfigDB.p("maxStamina", 100))

func _just(action: String) -> bool:
	if scripted:
		var v: bool = script_pressed.get(action, false)
		script_pressed[action] = false
		return v
	return Input.is_action_just_pressed(action)

func _held(action: String) -> bool:
	if scripted:
		return bool(script_held.get(action, false))
	return Input.is_action_pressed(action)

func press(action: String) -> void:
	script_pressed[action] = true
	script_held[action] = true

func release(action: String) -> void:
	script_held[action] = false

func move_input() -> Vector2:
	if scripted:
		return script_move
	return Input.get_vector("move_left", "move_right", "move_up", "move_down")

func can_act() -> bool:
	return not exhausted and state != St.DEAD

func _physics_process(delta: float) -> void:
	if game == null or not game.is_playing():
		velocity = Vector3.ZERO
		return
	_tick_timers(delta)
	_handle_input()
	_update_state(delta)
	_update_stamina(delta)
	_face_boss(delta)
	move_and_slide()
	_clamp_arena()
	_update_anim()

func _tick_timers(delta: float) -> void:
	parry_timer = maxf(0.0, parry_timer - delta)
	parry_cd = maxf(0.0, parry_cd - delta)
	combo_reset = maxf(0.0, combo_reset - delta)
	if combo_reset <= 0.0 and state != St.ATTACK:
		combo_index = 0

func _handle_input() -> void:
	if state == St.DEAD:
		return
	var dodge_pressed := _just("dodge")
	var block_pressed := _just("block")
	var attack_pressed := _just("attack")
	var break_pressed := _just("break_skill")
	var potion_pressed := _just("potion")

	if dodge_pressed:
		dodge_held_time = 0.0

	if state == St.STUN:
		return

	# 攻击前摇可以被闪避或防御取消；出招后不能取消。闪避和防御本身不能被取消。
	var can_start := state == St.MOVE
	var attack_cancel := state == St.ATTACK and attack_phase == "windup"

	if dodge_pressed and (can_start or attack_cancel) and can_act():
		if _try_spend(float(ConfigDB.p("dodgeStaminaCost", 18))):
			_start_dodge()
			return
	if block_pressed and (can_start or attack_cancel) and can_act():
		_start_block()
		return
	if break_pressed and can_start and can_act() and game.marks_full() and not game.output_window:
		_start_break()
		return
	if potion_pressed and can_start and can_act() and potions > 0 and hp < max_hp():
		_start_drink()
		return
	if attack_pressed:
		if can_start and can_act():
			if combo_reset <= 0.0:
				combo_index = 0
			_start_attack()
		elif state == St.ATTACK:
			combo_queued = true

func _try_spend(cost: float) -> bool:
	if exhausted:
		return false
	if stamina < cost:
		# 精力不够时动作放不出；若因此见底则进入力竭
		if stamina <= 0.01:
			exhausted = true
		return false
	stamina -= cost
	regen_delay = float(ConfigDB.p("staminaRegenDelay", 0.7))
	if stamina <= 0.01:
		stamina = 0.0
		exhausted = true
	return true

func _start_attack() -> void:
	if not _try_spend(float(ConfigDB.p("attackStaminaCost", 10))):
		return
	state = St.ATTACK
	attack_phase = "windup"
	var c: Dictionary = _combo()
	phase_timer = float(c.get("windup", 0.16))
	combo_queued = false
	swing_hit = false
	Sfx.play("attack")

func _combo() -> Dictionary:
	var arr: Array = ConfigDB.p("combo", [])
	if arr.is_empty():
		return {}
	return arr[clampi(combo_index, 0, arr.size() - 1)]

func _start_dodge() -> void:
	state = St.DODGE
	dodge_timer = 0.0
	var input := move_input()
	if input.length() > 0.2:
		dodge_dir = game.camera_relative(input)
	else:
		var away: Vector3 = global_position - game.boss.global_position
		away.y = 0.0
		dodge_dir = away.normalized() if away.length() > 0.01 else Vector3.BACK
	attack_phase = ""

func _start_block() -> void:
	state = St.BLOCK
	blocking = true
	attack_phase = ""
	_try_spend(float(ConfigDB.p("blockStaminaCostOnPress", 4)))
	if parry_cd <= 0.0 and not exhausted:
		parry_timer = float(ConfigDB.p("parryWindow", 0.2))
		parry_cd = float(ConfigDB.p("parryCooldown", 0.55))
	else:
		parry_timer = 0.0

func _start_drink() -> void:
	state = St.DRINK
	drink_timer = 0.0
	drink_healed = false

func _start_break() -> void:
	state = St.BREAK
	break_timer = 0.0
	game.on_break_started()

func _update_state(delta: float) -> void:
	velocity.x = 0.0
	velocity.z = 0.0
	sprinting = false
	match state:
		St.MOVE:
			_move_locomotion(delta)
		St.ATTACK:
			_update_attack(delta)
		St.DODGE:
			_update_dodge(delta)
		St.DODGE_RECOVER:
			dodge_timer += delta
			if dodge_timer >= float(ConfigDB.p("dodgeRecovery", 0.12)):
				state = St.MOVE
		St.BLOCK:
			_update_block(delta)
		St.DRINK:
			_update_drink(delta)
		St.BREAK:
			_update_break(delta)
		St.STUN:
			stun_timer -= delta
			if stun_timer <= 0.0:
				state = St.MOVE
		St.DEAD:
			pass

func _move_locomotion(_delta: float) -> void:
	var input := move_input()
	var speed := float(ConfigDB.p("moveSpeed", 4.6))
	var dodge_down := _held("dodge")
	if dodge_down:
		dodge_held_time += _delta
	# 按下立刻闪避；闪避结束后继续按住则接疾奔。力竭时按住也可以疾奔。
	if dodge_down and (dodge_held_time >= float(ConfigDB.p("sprintHoldThreshold", 0.22)) or exhausted):
		sprinting = true
		speed = float(ConfigDB.p("sprintSpeed", 7.6))
	if input.length() > 0.15:
		var dir: Vector3 = game.camera_relative(input)
		velocity.x = dir.x * speed
		velocity.z = dir.z * speed

func _update_attack(delta: float) -> void:
	phase_timer -= delta
	var c := _combo()
	if phase_timer > 0.0:
		if attack_phase == "active" and not swing_hit:
			swing_hit = true
			game.player_swing_hits(float(c.get("windowDamage" if game.output_window else "damage", 5)), float(ConfigDB.p("attackRange", 2.5)), float(ConfigDB.p("attackArcDeg", 130)))
		return
	match attack_phase:
		"windup":
			attack_phase = "active"
			phase_timer = float(c.get("active", 0.1))
			swing_hit = false
		"active":
			attack_phase = "recover"
			phase_timer = float(c.get("recover", 0.26))
		"recover":
			var arr: Array = ConfigDB.p("combo", [])
			if combo_queued and combo_index < arr.size() - 1 and can_act():
				combo_index += 1
				_start_attack()
			else:
				combo_index = 0 if combo_index >= arr.size() - 1 else combo_index + 1
				combo_reset = float(ConfigDB.p("comboResetTime", 0.9))
				state = St.MOVE
				attack_phase = ""

func _update_dodge(delta: float) -> void:
	dodge_timer += delta
	var dur := float(ConfigDB.p("dodgeDuration", 0.42))
	var dist := float(ConfigDB.p("dodgeDistance", 3.2))
	var speed := dist / dur
	velocity.x = dodge_dir.x * speed
	velocity.z = dodge_dir.z * speed
	if dodge_timer >= dur:
		state = St.DODGE_RECOVER
		dodge_timer = 0.0
		dodge_held_time = float(ConfigDB.p("sprintHoldThreshold", 0.22))

func is_invulnerable() -> bool:
	if state != St.DODGE:
		return false
	return dodge_timer >= float(ConfigDB.p("dodgeIFrameStart", 0.04)) and dodge_timer <= float(ConfigDB.p("dodgeIFrameEnd", 0.3))

func _update_block(delta: float) -> void:
	if not _held("block") or exhausted:
		blocking = false
		state = St.MOVE
		return
	stamina -= float(ConfigDB.p("blockDrainPerSec", 14)) * delta
	regen_delay = float(ConfigDB.p("staminaRegenDelay", 0.7))
	if stamina <= 0.0:
		stamina = 0.0
		exhausted = true
		blocking = false
		state = St.MOVE

func _update_drink(delta: float) -> void:
	drink_timer += delta
	var heal_at := float(ConfigDB.p("potionHealAt", 0.5))
	if not drink_healed and drink_timer >= heal_at:
		drink_healed = true
		potions -= 1
		hp = minf(max_hp(), hp + float(ConfigDB.p("potionHeal", 40)))
		Sfx.play("parry")
		game.popup("回血", Color(0.5, 1.0, 0.5), global_position)
	if drink_timer >= float(ConfigDB.p("potionDuration", 0.9)):
		state = St.MOVE

func _update_break(delta: float) -> void:
	break_timer += delta
	var to_boss: Vector3 = game.boss.global_position - global_position
	to_boss.y = 0.0
	var stop := float(ConfigDB.p("breakDashStopDistance", 1.8))
	if to_boss.length() <= stop or break_timer >= float(ConfigDB.p("breakDashMaxTime", 0.8)):
		state = St.MOVE
		game.on_break_arrived()
		return
	var dir := to_boss.normalized()
	var sp := float(ConfigDB.p("breakDashSpeed", 22))
	velocity.x = dir.x * sp
	velocity.z = dir.z * sp

func _update_stamina(delta: float) -> void:
	if regen_delay > 0.0:
		regen_delay -= delta
		return
	if state == St.BLOCK:
		return
	if stamina < max_stamina():
		stamina = minf(max_stamina(), stamina + float(ConfigDB.p("staminaRegenPerSec", 22)) * delta)
	if exhausted and stamina >= max_stamina() * float(ConfigDB.p("exhaustedRecoverRatio", 0.2)):
		exhausted = false

func restore_stamina(amount: float) -> void:
	stamina = minf(max_stamina(), stamina + amount)
	if exhausted and stamina >= max_stamina() * float(ConfigDB.p("exhaustedRecoverRatio", 0.2)):
		exhausted = false

func refill_stamina() -> void:
	stamina = max_stamina()
	exhausted = false

## Boss 命中判定。kind: "slow" 不可防御，"fast" 可防御。
## 返回 "perfect_dodge" / "perfect_parry" / "block" / "hit"
func receive_boss_attack(kind: String, damage: float, from_combo: bool) -> String:
	if state == St.DEAD:
		return "hit"
	if is_invulnerable():
		view.flash(Color(0.6, 0.9, 1.0), 0.15)
		return "perfect_dodge"
	var facing_ok := _facing_attacker()
	if state == St.BLOCK and facing_ok and kind != "slow":
		if parry_timer > 0.0:
			view.flash(Color(1.0, 0.95, 0.4), 0.18)
			Sfx.play("parry")
			return "perfect_parry"
		stamina -= float(ConfigDB.p("blockHitStaminaCost", 16))
		regen_delay = float(ConfigDB.p("staminaRegenDelay", 0.7))
		var ratio := float(ConfigDB.p("blockDamageRatio", 0.0))
		if stamina <= 0.0:
			stamina = 0.0
			exhausted = true
			blocking = false
			state = St.MOVE
			_apply_damage(damage, from_combo)
			game.popup("破防", Color(1, 0.4, 0.3), global_position)
			return "hit"
		if ratio > 0.0:
			_apply_damage(damage * ratio, from_combo, false)
		view.flash(Color(0.7, 0.7, 0.8), 0.1)
		Sfx.play("hit")
		return "block"
	_apply_damage(damage, from_combo)
	return "hit"

func _facing_attacker() -> bool:
	var to_boss: Vector3 = game.boss.global_position - global_position
	to_boss.y = 0.0
	if to_boss.length() < 0.01:
		return true
	var forward := -global_transform.basis.z
	forward.y = 0.0
	var ang := rad_to_deg(forward.normalized().angle_to(to_boss.normalized()))
	return ang <= float(ConfigDB.p("blockArcDeg", 150)) * 0.5 + 40.0

func _apply_damage(damage: float, from_combo: bool, interrupt: bool = true) -> void:
	if invuln_debug:
		damage = 0.0
	hp -= damage
	view.flash(Color(1, 0.2, 0.2), 0.15)
	Sfx.play("hurt")
	game.popup("-%d" % int(round(damage)), Color(1, 0.45, 0.4), global_position)
	if hp <= 0.0:
		hp = 0.0
		state = St.DEAD
		blocking = false
		game.on_player_dead()
		return
	if not interrupt:
		return
	# 喝药：回血前被打断不回血也不扣次数；回血后被打断血已经回了
	if state == St.DRINK and not drink_healed:
		game.popup("喝药被打断", Color(1, 0.8, 0.4), global_position)
	var stun := float(ConfigDB.p("hitStun", 0.35))
	if from_combo:
		stun = float(ConfigDB.p("fastComboMissStun", 0.3))
	state = St.STUN
	stun_timer = stun
	blocking = false
	attack_phase = ""

func _face_boss(delta: float) -> void:
	if state == St.DEAD or game.boss == null:
		return
	var to_boss: Vector3 = game.boss.global_position - global_position
	to_boss.y = 0.0
	if to_boss.length() < 0.05:
		return
	var target_yaw := atan2(-to_boss.x, -to_boss.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, clampf(float(ConfigDB.p("turnSpeed", 14)) * delta, 0.0, 1.0))

func _clamp_arena() -> void:
	var r := float(ConfigDB.a("radius", 15)) - 0.6
	var flat := Vector2(global_position.x, global_position.z)
	if flat.length() > r:
		flat = flat.normalized() * r
		global_position.x = flat.x
		global_position.z = flat.y

func _update_anim() -> void:
	if view == null:
		return
	match state:
		St.MOVE:
			var sp := Vector2(velocity.x, velocity.z).length()
			if sp > 5.5:
				view.play("Running_A")
			elif sp > 0.3:
				view.play("Walking_A")
			else:
				view.play("Idle")
		St.ATTACK:
			var c := _combo()
			var total := float(c.get("windup", 0.16)) + float(c.get("active", 0.1)) + float(c.get("recover", 0.26))
			if attack_phase == "windup" and view.anim != null and view.anim.current_animation != str(c.get("anim", "")):
				view.play_once(str(c.get("anim", "1H_Melee_Attack_Chop")), total)
			elif view.anim != null and not view.anim.is_playing() and attack_phase == "windup":
				view.play_once(str(c.get("anim", "1H_Melee_Attack_Chop")), total)
		St.DODGE, St.DODGE_RECOVER:
			view.play(_dodge_anim(), 1.3)
		St.BLOCK:
			view.play("Blocking")
		St.DRINK:
			view.play("Use_Item")
		St.BREAK:
			view.play("Running_A", 1.6)
		St.STUN:
			view.play("Hit_A", 1.4)
		St.DEAD:
			view.play("Death_A")

func _dodge_anim() -> String:
	var local := global_transform.basis.inverse() * dodge_dir
	if absf(local.x) > absf(local.z):
		return "Dodge_Right" if local.x > 0.0 else "Dodge_Left"
	return "Dodge_Backward" if local.z > 0.0 else "Dodge_Forward"

func is_attack_windup() -> bool:
	return state == St.ATTACK and attack_phase == "windup"

func dodge_evaded_recently() -> bool:
	return is_invulnerable()
