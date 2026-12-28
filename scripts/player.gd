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
var dodge_input: Vector2 = Vector2.ZERO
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
var dodge_buffer: float = 0.0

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
	view.setup("res://assets/models/outfits/Male_Ranger.gltf", 1.0)
	# 玩家与 Boss 同为 Ranger 服装：只把玩家服装的 albedo 贴图换成色相偏移后的蓝色副本，皮肤贴图不换。
	var outfit_tex: Texture2D = load("res://assets/models/outfits/T_Ranger_Player_Blue_BaseColor.png")
	for m in view.meshes:
		for s in range(m.mesh.get_surface_count()):
			var mat: Material = m.get_surface_override_material(s)
			if mat is BaseMaterial3D and (mat as BaseMaterial3D).albedo_texture != null and (mat as BaseMaterial3D).albedo_texture.resource_path.ends_with("T_Ranger_BaseColor.png"):
				(mat as BaseMaterial3D).albedo_texture = outfit_tex
	view.recolor(Color(1.5, 1.5, 1.6))
	view.attach_prop("res://assets/models/sword_1handed.gltf", "hand_r", float(ConfigDB.f("playerSwordScale", 0.6)), Transform3D(Basis.from_euler(Vector3(deg_to_rad(90), deg_to_rad(90), 0)), Vector3.ZERO), "sword")
	view.attach_prop("res://assets/models/shield_round.gltf", "hand_l", float(ConfigDB.f("shieldScale", 0.5)), Transform3D.IDENTITY, "shield")
	view.attach_prop("res://assets/models/mug_full.gltf", "hand_l", 0.6, Transform3D.IDENTITY, "mug")
	view.set_prop_visible("mug", false)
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
	# 只在闪避和收招期间暂停缓冲倒计时，避免收招前按下的闪避被吞。
	# 防御和受击僵直期间仍按 0.18 秒过期，避免松开防御或僵直结束后突然补一次闪避。
	if state != St.DODGE and state != St.DODGE_RECOVER:
		dodge_buffer = maxf(0.0, dodge_buffer - delta)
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
		# 表现层输入缓冲：收招/恢复刚结束时的按键不被吞掉。不缩短设计上的闪避时长。
		dodge_buffer = 0.18

	if state == St.STUN:
		return

	# 攻击前摇可以被闪避或防御取消；出招后不能取消。闪避和防御本身不能被取消。
	var can_start := state == St.MOVE
	var attack_cancel := state == St.ATTACK and attack_phase == "windup"
	var want_dodge := dodge_pressed or dodge_buffer > 0.0

	if want_dodge and (can_start or attack_cancel) and can_act():
		if _try_spend(float(ConfigDB.p("dodgeStaminaCost", 18))):
			dodge_buffer = 0.0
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
	Sfx.play("swing")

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
		dodge_input = input
	else:
		dodge_input = Vector2.ZERO
		var away: Vector3 = global_position - game.boss.global_position
		away.y = 0.0
		dodge_dir = away.normalized() if away.length() > 0.01 else Vector3.BACK
	attack_phase = ""
	Sfx.play("dodge")

func _start_block() -> void:
	state = St.BLOCK
	blocking = true
	attack_phase = ""
	_try_spend(float(ConfigDB.p("blockStaminaCostOnPress", 4)))
	Sfx.play("block")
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
				# 收招结束立刻消费缓冲，减少「连按第二下不跟手」。
				if dodge_buffer > 0.0 and can_act():
					if _try_spend(float(ConfigDB.p("dodgeStaminaCost", 18))):
						dodge_buffer = 0.0
						_start_dodge()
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
		Sfx.play("mark")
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
	var result := _resolve_boss_attack(kind, damage, from_combo)
	if state != St.DEAD or result != "hit":
		game.on_player_defense_result(result)
	return result

func _resolve_boss_attack(kind: String, damage: float, from_combo: bool) -> String:
	if state == St.DEAD:
		return "hit"
	if is_invulnerable():
		view.flash(Color(0.6, 0.9, 1.0), 0.15)
		return "perfect_dodge"
	var facing_ok := _facing_attacker()
	if state == St.BLOCK and facing_ok and kind != "slow":
		if parry_timer > 0.0:
			view.flash(Color(1.0, 0.95, 0.4), 0.18, 0.7)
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

var anim_attack_index: int = -1
var dodge_visual_yaw: float = 0.0


func _local_flat(dir: Vector3) -> Vector3:
	var local := global_transform.basis.inverse() * dir
	local.y = 0.0
	return local

## 锁定朝向时，按相对 Boss 的移动方向选前后左右步。
func _locked_locomotion() -> String:
	# 按玩家输入选方向，避免越肩镜头偏航后把左移判成后退。
	var input := move_input()
	if input.length() < 0.15:
		var local := _local_flat(Vector3(velocity.x, 0.0, velocity.z))
		if absf(local.x) > absf(local.z) + 0.15:
			return "M2M_Strafe_left" if local.x < 0.0 else "M2M_Strafe_right"
		if local.z > 0.15:
			return "M2M_Walk_Backwards"
		return "Jog_Fwd"
	if absf(input.x) > absf(input.y):
		return "M2M_Strafe_left" if input.x < 0.0 else "M2M_Strafe_right"
	if input.y > 0.0:
		return "M2M_Walk_Backwards"
	return "Jog_Fwd"

func _dodge_anim() -> String:
	# 无输入向后闪。有输入时按输入方向选左右前后侧跳。
	if dodge_input.length() < 0.2:
		return "M2M_Dodge_back"
	if absf(dodge_input.x) > absf(dodge_input.y):
		return "M2M_Dodge_left" if dodge_input.x < 0.0 else "M2M_Dodge_right"
	if dodge_input.y > 0.0:
		return "M2M_Dodge_back"
	return "Dodge_Forward"

func _combo_anim(i: int) -> String:
	var names := ["Sword_Regular_A", "Sword_Regular_B", "Sword_Regular_C"]
	return names[clampi(i, 0, 2)]

## 每段挥砍的接触帧（动画内秒），由手部速度峰值测得。
func _combo_contact(i: int) -> float:
	var ts := [0.25, 0.27, 0.65]
	return ts[clampi(i, 0, 2)]

func _update_anim() -> void:
	if view == null:
		return
	var blend := float(ConfigDB.f("animBlend", 0.16))
	var blend_a := float(ConfigDB.f("animBlendAction", 0.07))
	# 锁定 Boss：闪避不再把外观转到闪避方向，改用前后左右侧跳，保持面向 Boss。
	dodge_visual_yaw = lerp_angle(dodge_visual_yaw, 0.0, 0.35)
	view.rotation.y = dodge_visual_yaw
	view.set_prop_visible("mug", state == St.DRINK)
	if state != St.ATTACK:
		anim_attack_index = -1
	match state:
		St.MOVE:
			var sp := Vector2(velocity.x, velocity.z).length()
			if exhausted and sp <= 0.3:
				view.play("M2M_Tired Hunched", 1.0, blend)
			elif sp > 5.5:
				view.play("Sprint", 1.05, blend)
			elif sp > 0.3:
				var loco := _locked_locomotion()
				view.play(loco, clampf(sp / 3.4, 0.85, 1.35), blend)
			else:
				view.play("Sword_Idle", 1.0, blend)
		St.ATTACK:
			var c := _combo()
			if anim_attack_index != combo_index or (attack_phase == "windup" and view.current() != _combo_anim(combo_index)):
				anim_attack_index = combo_index
				var nm := _combo_anim(combo_index)
				var contact := _combo_contact(combo_index)
				var length: float = view.anim_length(nm)
				var w := float(c.get("windup", 0.16))
				var rest := float(c.get("active", 0.1)) + float(c.get("recover", 0.26))
				# 起手到接触帧对应前摇；接触帧到收招对应判定+后摇
				view.play_timed(nm, [0.0, contact, length], [w, rest], blend_a)
		St.DODGE, St.DODGE_RECOVER:
			var dodge_anim := _dodge_anim()
			if view.current() != dodge_anim:
				var dur := float(ConfigDB.p("dodgeDuration", 0.42)) + float(ConfigDB.p("dodgeRecovery", 0.12))
				var length: float = view.anim_length(dodge_anim)
				view.play_timed(dodge_anim, [0.0, length * 0.55, length], [dur * 0.62, dur * 0.38], blend_a)
		St.BLOCK:
			# Sword_Block 是一下一下的格挡动作，停在前段也不是举盾姿势。
			# 按住期间改用循环的 Idle_Shield：盾在身前，保持持续防御姿态。
			if view.current() != "Idle_Shield":
				view.play("Idle_Shield", 1.0, blend_a)
		St.DRINK:
			if view.current() != "M2M_Consume Item":
				view.play_timed("M2M_Consume Item", [0.7, 1.7, 2.6], [float(ConfigDB.p("potionDuration", 0.9)) * 0.7, float(ConfigDB.p("potionDuration", 0.9)) * 0.55], blend_a)
		St.BREAK:
			if view.current() != "Sword_Dash":
				view.play_once("Sword_Dash", float(ConfigDB.p("breakDashMaxTime", 0.8)) + 0.15, blend_a, 0.15)
		St.STUN:
			if view.current() != "Hit_Knockback" and view.current() != "Hit_Chest" and view.current() != "Hit_Head":
				# 受击用站立后仰，不用会把人打倒在地的 Hit_Knockback。
				var hit_anim := "Hit_Chest" if view.has("Hit_Chest") else "Hit_Head"
				view.play_once(hit_anim, maxf(stun_timer, 0.28), blend_a)
		St.DEAD:
			if view.current() != "Death01":
				view.play_once("Death01", 1.6, blend)


## 闪避可用比例：1 可用，0 刚进入闪避锁。给 HUD 对照「跟不跟手」用，不是额外 CD 数值。
func dodge_ready_ratio() -> float:
	var dur := float(ConfigDB.p("dodgeDuration", 0.42))
	var rec := float(ConfigDB.p("dodgeRecovery", 0.12))
	var total := dur + rec
	if total <= 0.001:
		return 1.0
	if state == St.DODGE:
		return clampf(dodge_timer / total, 0.0, 1.0)
	if state == St.DODGE_RECOVER:
		return clampf((dur + dodge_timer) / total, 0.0, 1.0)
	if exhausted:
		return 0.0
	if stamina < float(ConfigDB.p("dodgeStaminaCost", 18)):
		return 0.0
	return 1.0

func dodge_locked() -> bool:
	return state == St.DODGE or state == St.DODGE_RECOVER

func is_attack_windup() -> bool:
	return state == St.ATTACK and attack_phase == "windup"

func dodge_evaded_recently() -> bool:
	return is_invulnerable()
