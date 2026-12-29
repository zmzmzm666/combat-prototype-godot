extends SceneTree
## 核心循环自动验证（无头）。用法：
## godot --headless --path . --script res://scripts/tools/verify_loop.gd

var game: Node
var results: Array[String] = []
var fails: int = 0

func _initialize() -> void:
	call_deferred("_run")

func check(name: String, ok: bool, detail: String = "") -> void:
	var line := ("PASS " if ok else "FAIL ") + name + ("  " + detail if detail != "" else "")
	results.append(line)
	if not ok:
		fails += 1
	print(line)

func frames(n: int) -> void:
	for i in range(n):
		await physics_frame

func wait_until(pred: Callable, timeout: float) -> bool:
	var t := 0.0
	while t < timeout:
		if pred.call():
			return true
		await physics_frame
		t += 1.0 / 60.0
	return false

func place(dist: float) -> void:
	game.boss.global_position = Vector3(0, 0, -dist * 0.5)
	game.player.global_position = Vector3(0, 0, dist * 0.5)
	game.player.velocity = Vector3.ZERO
	game.boss.velocity = Vector3.ZERO

func reset_player() -> void:
	var p = game.player
	p.state = p.St.MOVE
	p.hp = p.max_hp()
	p.stamina = p.max_stamina()
	p.exhausted = false
	p.blocking = false
	p.script_held.clear()
	p.script_pressed.clear()
	p.script_move = Vector2.ZERO

func _run() -> void:
	var err := change_scene_to_file("res://scenes/main.tscn")
	if err != OK:
		print("scene load failed")
		quit(1)
		return
	await process_frame
	await process_frame
	game = root.get_child(root.get_child_count() - 1)
	await frames(5)
	game._begin()
	var p = game.player
	var b = game.boss
	p.scripted = true
	p.invuln_debug = false
	await frames(2)

	# ---- 慢刀：完美闪避给印记 ----
	game.marks = 0
	reset_player()
	place(7.0)
	b.force_move("slow")
	var dodged := false
	var t := 0.0
	while t < 4.0 and not dodged:
		await physics_frame
		t += 1.0 / 60.0
		if b.state == b.St.SLOW_DASH and b.dist_to_player() < 4.2:
			p.press("dodge")
			dodged = true
	await frames(2)
	p.release("dodge")
	var got := await wait_until(func(): return game.marks >= 1, 1.5)
	check("慢刀完美闪避获得印记", got and game.marks == 1, "marks=%d dodged_input=%s" % [game.marks, str(dodged)])
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)

	# ---- 慢刀：防御挡不住 ----
	reset_player()
	place(7.0)
	var hp_before: float = p.hp
	var marks_before: int = game.marks
	b.force_move("slow")
	t = 0.0
	var blocked_pressed := false
	while t < 4.0:
		await physics_frame
		t += 1.0 / 60.0
		if b.state == b.St.SLOW_DASH and b.dist_to_player() < 4.0 and not blocked_pressed:
			p.press("block")
			blocked_pressed = true
		if b.state == b.St.SLOW_RECOVER or b.state == b.St.REPOSITION:
			break
	p.release("block")
	await frames(3)
	check("慢刀不能被防御（按住/精准都受伤）", p.hp < hp_before and game.marks == marks_before, "hp %.0f->%.0f marks=%d" % [hp_before, p.hp, game.marks])
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)

	# ---- 快刀：连续精准防御（混合） ----
	reset_player()
	place(3.0)
	marks_before = game.marks
	b.force_move("fast")
	b.fast_hits = 3
	await wait_until(func(): return b.state == b.St.FAST_WINDUP and b.timer <= 0.12, 2.0)
	p.press("block")
	var last_index := -1
	var mode := 0
	t = 0.0
	while t < 8.0:
		await physics_frame
		t += 1.0 / 60.0
		if b.state == b.St.FAST_COMBO and b.fast_waiting_hit and b.timer <= 0.12 and b.fast_index != last_index and b.fast_index < b.fast_hits:
			last_index = b.fast_index
			# 下一击到来前：第 2 下完美闪避，第 3 下精准防御。第 1 下在前摇末尾已按防御
			if b.fast_index == 1:
				p.release("block")
				p.press("dodge")
			else:
				p.release("dodge")
				p.release("block")
				p.press("block")
		if b.state == b.St.FAST_COMBO and not b.fast_waiting_hit:
			p.release("dodge")
			if b.fast_index != 2:
				p.release("block")
		if b.state != b.St.FAST_COMBO and b.state != b.St.FAST_WINDUP and t > 0.6:
			break
	p.release("block")
	p.release("dodge")
	await frames(3)
	check("快刀连续精准防御/闪避混合获得印记", game.marks == marks_before + 1, "marks %d->%d results=%s" % [marks_before, game.marks, str(b.fast_results)])
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)

	# ---- 快刀：漏防一轮不给印记，但后续仍可防 ----
	reset_player()
	place(3.0)
	marks_before = game.marks
	hp_before = p.hp
	b.force_move("fast")
	b.fast_hits = 3
	last_index = -1
	t = 0.0
	while t < 8.0:
		await physics_frame
		t += 1.0 / 60.0
		if b.state == b.St.FAST_COMBO and b.fast_waiting_hit and b.timer <= 0.08 and b.fast_index != last_index:
			last_index = b.fast_index
			if b.fast_index > 0:
				p.release("block")
				p.press("block")
		if b.state == b.St.FAST_COMBO and not b.fast_waiting_hit:
			p.release("block")
		if b.state != b.St.FAST_COMBO and b.state != b.St.FAST_WINDUP and t > 0.6:
			break
	p.release("block")
	await frames(3)
	check("快刀漏掉第一下则本轮不给印记", game.marks == marks_before and p.hp < hp_before, "marks=%d hp %.0f->%.0f results=%s" % [game.marks, hp_before, p.hp, str(b.fast_results)])
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)

	# ---- 普通防御：提前按住不算精准防御 ----
	reset_player()
	place(3.0)
	marks_before = game.marks
	b.force_move("fast")
	b.fast_hits = 2
	p.press("block")
	t = 0.0
	while t < 8.0:
		await physics_frame
		t += 1.0 / 60.0
		if b.state != b.St.FAST_COMBO and b.state != b.St.FAST_WINDUP and t > 0.6:
			break
	p.release("block")
	await frames(3)
	var all_block: bool = b.fast_results.size() > 0
	for r in b.fast_results:
		if r != "block":
			all_block = false
	check("提前按住防御是普通防御，不给印记", all_block and game.marks == marks_before, "results=%s marks=%d" % [str(b.fast_results), game.marks])
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)

	# ---- 精准防御冷却：连续点按不能每次都是精准 ----
	reset_player()
	p.press("block")
	await frames(1)
	var first_parry: bool = p.parry_timer > 0.0
	p.release("block")
	await frames(6)
	p.press("block")
	await frames(1)
	var second_parry: bool = p.parry_timer > 0.0
	p.release("block")
	check("精准防御窗口有冷却，防止连点刷", first_parry and not second_parry, "first=%s second=%s" % [str(first_parry), str(second_parry)])
	await frames(40)

	# ---- 蓄力：连续攻击打断并获得印记 ----
	reset_player()
	place(5.5)
	marks_before = game.marks
	b.force_move("charge")
	await frames(2)
	# 冲过去
	p.script_move = Vector2(0, -1)
	await wait_until(func(): return b.dist_to_player() < 2.4, 2.0)
	p.script_move = Vector2.ZERO
	t = 0.0
	var atk_cd := 0.0
	while t < 6.0 and b.state == b.St.CHARGE:
		await physics_frame
		t += 1.0 / 60.0
		atk_cd -= 1.0 / 60.0
		if atk_cd <= 0.0 and p.state == p.St.MOVE:
			p.press("attack")
			atk_cd = 0.12
	await frames(3)
	check("蓄力被连续攻击打断并获得印记", game.marks == marks_before + 1 and b.interrupt >= 100.0, "marks %d->%d interrupt=%.0f dist=%.1f" % [marks_before, game.marks, b.interrupt, b.dist_to_player()])
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)

	# ---- 蓄力失败：狂暴两招 ----
	reset_player()
	place(9.0)
	b.berserk_left = 0
	b.force_move("charge")
	var failed := await wait_until(func(): return b.state != b.St.CHARGE, 7.0)
	await frames(2)
	check("蓄力未打断则进入狂暴", failed and b.berserk_left > 0, "berserk_left=%d" % b.berserk_left)
	b.berserk_left = 0
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)

	# ---- 蓄力站桩：蓄力期间不追玩家 ----
	reset_player()
	place(6.0)
	b.force_move("charge")
	await frames(2)
	var charge_start: Vector3 = b.global_position
	var max_charge_drift: float = 0.0
	t = 0.0
	while t < 2.2 and b.state == b.St.CHARGE:
		await physics_frame
		t += 1.0 / 60.0
		# 玩家绕圈，引诱旧逻辑里的蓄力追击
		p.global_position = Vector3(sin(t * 3.0) * 4.0, 0.0, 3.0 + cos(t * 2.2) * 2.0)
		var drift: float = Vector2(b.global_position.x - charge_start.x, b.global_position.z - charge_start.z).length()
		if drift > max_charge_drift:
			max_charge_drift = drift
	check("蓄力期间站桩不追玩家", b.state == b.St.CHARGE and max_charge_drift < 0.15, "drift=%.3f state=%s" % [max_charge_drift, b.state_name()])
	b.state = b.St.IDLE
	b.timer = 0.5
	await wait_until(func(): return b.state == b.St.IDLE, 2.0)

	# ---- 快刀精防第一下：不再放慢后续，改为加宽防御窗口 ----
	reset_player()
	place(3.0)
	b.force_move("fast")
	b.fast_hits = 3
	await wait_until(func(): return b.state == b.St.FAST_WINDUP and b.timer <= 0.10, 2.0)
	p.press("block")
	var saw_bonus := false
	var interval_ok := false
	# hitInterval=0.62 / slowedHitInterval=0.95（data/boss.json）；本脚本作 SceneTree 入口时不直接引用 autoload。
	var base_interval: float = 0.62
	var slowed_interval: float = 0.95
	t = 0.0
	while t < 5.0:
		await physics_frame
		t += 1.0 / 60.0
		if b.state == b.St.FAST_COMBO and b.fast_index >= 1:
			saw_bonus = p.combo_defense_bonus >= 0.07
			# 后续间隔应保持正常 hitInterval（允许狂暴倍率），不得切到 slowedHitInterval
			interval_ok = b.fast_interval <= base_interval * 1.05 + 0.001 and b.fast_interval < slowed_interval * 0.9
			break
		if b.state != b.St.FAST_COMBO and b.state != b.St.FAST_WINDUP and t > 0.8:
			break
	p.release("block")
	await frames(3)
	check("精防第一下后后续快刀不放慢", interval_ok, "fast_interval=%.3f base=%.3f slowed=%.3f results=%s" % [b.fast_interval, base_interval, slowed_interval, str(b.fast_results)])
	check("精防第一下后防御窗口加宽", saw_bonus, "bonus=%.3f expect>=0.07 results=%s" % [p.combo_defense_bonus, str(b.fast_results)])
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)

	# ---- 破防技与输出窗口 ----
	reset_player()
	place(6.0)
	game.marks = 3
	p.stamina = 30.0
	b.force_move("slow")
	await frames(10)
	var boss_hp_before: float = b.hp
	p.press("break_skill")
	var opened := await wait_until(func(): return game.output_window, 2.0)
	check("印记满后破防技打断 Boss 并开启输出窗口", opened and b.state == b.St.OUTPUT, "window=%s boss=%s" % [str(game.output_window), b.state_name()])
	check("进入输出窗口时精力回满", p.stamina >= p.max_stamina() - 0.5, "stamina=%.0f" % p.stamina)
	# 窗口内连砍
	place(2.2)
	await frames(2)
	t = 0.0
	atk_cd = 0.0
	while t < 2.5 and game.output_window:
		await physics_frame
		t += 1.0 / 60.0
		atk_cd -= 1.0 / 60.0
		if atk_cd <= 0.0 and p.state == p.St.MOVE:
			p.press("attack")
			atk_cd = 0.1
	var dealt: float = boss_hp_before - b.hp
	check("输出窗口内攻击造成高伤害", dealt >= 100.0, "dealt=%.0f" % dealt)
	var ended := await wait_until(func(): return not game.output_window, 8.0)
	check("输出窗口按时间结束并清空印记", ended and game.marks == 0, "marks=%d" % game.marks)

	# ---- 喝药 ----
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)
	reset_player()
	p.potions = 3
	p.hp = 40.0
	p.press("potion")
	await frames(2)
	# 回血前打断
	p.receive_boss_attack("fast", 5.0, false)
	await frames(2)
	check("喝药在回血前被打断：不回血、不扣次数", p.potions == 3 and p.hp <= 35.5, "potions=%d hp=%.0f" % [p.potions, p.hp])
	await wait_until(func(): return p.state == p.St.MOVE, 2.0)
	p.hp = 40.0
	p.press("potion")
	var healed := await wait_until(func(): return p.potions == 2, 1.5)
	var hp_after_heal: float = p.hp
	p.receive_boss_attack("fast", 5.0, false)
	await frames(2)
	check("喝药在回血后被打断：血已回、次数已扣", healed and hp_after_heal >= 79.0 and p.potions == 2 and p.hp < hp_after_heal, "potions=%d hp_after_heal=%.0f hp=%.0f" % [p.potions, hp_after_heal, p.hp])

	# ---- 精力耗尽 ----
	await wait_until(func(): return p.state == p.St.MOVE, 2.0)
	reset_player()
	p.stamina = 12.0
	p.press("dodge")
	await frames(2)
	# 闪避消耗 18，精力不足放不出；直接把精力打空
	p.stamina = 5.0
	p.press("dodge")
	await frames(30)
	p.stamina = 0.0
	p.exhausted = true
	p.state = p.St.MOVE
	await frames(1)
	p.press("attack")
	await frames(2)
	var attack_blocked: bool = p.state != p.St.ATTACK
	p.press("block")
	await frames(2)
	var block_blocked: bool = p.state != p.St.BLOCK
	p.release("block")
	p.press("dodge")
	await frames(1)
	var dodge_blocked: bool = p.state != p.St.DODGE
	p.script_move = Vector2(1, 0)
	await frames(10)
	var moved: bool = Vector2(p.velocity.x, p.velocity.z).length() > 1.0
	var sprint_ok: bool = p.sprinting
	p.script_move = Vector2.ZERO
	p.release("dodge")
	check("精力耗尽后不能攻击/防御/闪避，但能移动和疾奔", attack_blocked and block_blocked and dodge_blocked and moved and sprint_ok, "atk=%s block=%s dodge=%s moved=%s sprint=%s" % [str(attack_blocked), str(block_blocked), str(dodge_blocked), str(moved), str(sprint_ok)])
	var recovered := await wait_until(func(): return not p.exhausted, 4.0)
	check("精力恢复到 20% 后解除力竭", recovered and p.stamina >= p.max_stamina() * 0.2 - 1.0, "stamina=%.0f" % p.stamina)

	# ---- 攻击前摇可被闪避取消，出招后不可 ----
	reset_player()
	await frames(2)
	p.press("attack")
	await frames(2)
	var in_windup: bool = p.is_attack_windup()
	p.press("dodge")
	await frames(2)
	var cancelled: bool = p.state == p.St.DODGE
	check("攻击前摇可以被闪避取消", in_windup and cancelled, "windup=%s state=%d" % [str(in_windup), p.state])
	await wait_until(func(): return p.state == p.St.MOVE, 2.0)
	await frames(60)
	p.press("attack")
	await wait_until(func(): return p.state == p.St.ATTACK and p.attack_phase == "active", 1.0)
	p.press("dodge")
	await frames(1)
	check("攻击出招后不能被闪避取消", p.state == p.St.ATTACK, "state=%d phase=%s" % [p.state, p.attack_phase])

	print("---- 验证结束：%d 项失败 ----" % fails)
	quit(1 if fails > 0 else 0)
