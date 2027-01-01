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
	b.state = b.St.IDLE
	b.timer = 5.0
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

	_run_v09_checks()
	await _run_v10_checks()

	print("---- 验证结束：%d 项失败 ----" % fails)
	quit(1 if fails > 0 else 0)

# ---- v0.9：数值调整与蓄力限制 ----
func _v09_set_previous(prev: String) -> void:
	var b = game.boss
	b.state = b.St.IDLE
	b.pending_charge_after_retreat = false
	b.last_move = prev
	b.latest_move = prev
	b.current_move = prev

func _v09_draw(dist: float, linger: bool = false) -> String:
	var b = game.boss
	place(dist)
	b.state = b.St.IDLE
	b.pending_charge_after_retreat = false
	b.close_linger = 10.0 if linger else 0.0
	b._choose_move()
	match b.state:
		b.St.RETREAT:
			return "retreat"
		b.St.CHARGE:
			return "charge"
		b.St.FAST_WINDUP:
			return "fast"
		b.St.SLOW_WINDUP:
			return "slow"
	return "unknown"

func _v09_empty() -> Dictionary:
	return {"fast": 0, "slow": 0, "charge": 0, "retreat": 0, "unknown": 0}

func _v09_format(c: Dictionary, n: int) -> String:
	var parts: Array[String] = []
	for k in ["fast", "slow", "charge", "retreat", "unknown"]:
		if k != "unknown" or int(c[k]) > 0:
			parts.append("%s=%d (%.2f%%)" % [k, int(c[k]), 100.0 * float(c[k]) / float(n)])
	return "n=%d " % n + " ".join(parts)

func _v09_end_charge(ending: String, retreat: bool = false) -> void:
	var b = game.boss
	reset_player()
	game.output_window = false
	game.marks = 0
	b.berserk_left = 0
	b.hp = b.max_hp()
	_v09_set_previous("fast")
	if retreat:
		b.force_move("retreat")
	else:
		b.force_move("charge")
	if retreat and ending != "break_retreat":
		b.timer = 0.0
		b._update_retreat(0.01)
	match ending:
		"complete":
			b._update_charge(100.0)
			b.timer = 0.0
			b._countdown_to_idle(0.01)
		"interrupt":
			b.add_interrupt(1000.0)
		"break", "break_retreat":
			game.marks = int(root.get_node("/root/ConfigDB").a("marksRequired", 3))
			game.on_break_arrived()
			game._end_output_window()
	reset_player()
	game.marks = 0

func _v09_repeat_draw(dist: float, linger: bool, saved_last: String, saved_latest: String) -> String:
	var b = game.boss
	b.last_move = saved_last
	b.latest_move = saved_latest
	return _v09_draw(dist, linger)

func _v09_matches(c: Dictionary, n: int, weights: Array) -> bool:
	var total := 0.0
	for w in weights:
		total += float(w)
	var keys := ["fast", "slow", "charge"]
	for i in range(3):
		var expected := float(weights[i]) / total
		if absf(float(c[keys[i]]) / float(n) - expected) > 0.03:
			return false
	return int(c["retreat"]) == 0 and int(c["unknown"]) == 0

func _v09_sample(n: int, dist: float, prev: String) -> Dictionary:
	var c := _v09_empty()
	for i in range(n):
		_v09_set_previous(prev)
		var m := _v09_draw(dist)
		c[m] = int(c[m]) + 1
	return c

func _v09_attack(index: int) -> float:
	var p = game.player
	var b = game.boss
	reset_player()
	place(2.0)
	p.look_at(b.global_position, Vector3.UP)
	p.combo_index = index
	var before: float = b.hp
	p._start_attack()
	for i in range(200):
		p._update_attack(0.01)
		if p.state != p.St.ATTACK:
			break
	return before - b.hp

func _run_v09_checks() -> void:
	var p = game.player
	var b = game.boss
	var cfg = root.get_node("/root/ConfigDB")
	var sfx = root.get_node("/root/Sfx")
	var saved_streams: Dictionary = sfx._streams
	sfx._streams = {}
	seed(909)
	if game.output_window:
		game._end_output_window()
	reset_player()
	game.marks = 0
	b.hp = b.max_hp()

	# d. 运行时数值
	check("v0.9 ConfigDB 精力回复", is_equal_approx(float(cfg.p("staminaRegenPerSec")), 28.0), "staminaRegenPerSec=%.1f" % float(cfg.p("staminaRegenPerSec")))
	check("v0.9 ConfigDB 成功应对回精力", is_equal_approx(float(cfg.p("successStaminaRestore")), 50.0), "successStaminaRestore=%.1f" % float(cfg.p("successStaminaRestore")))
	p.stamina = 0.0
	p.regen_delay = 0.0
	p._update_stamina(1.0)
	check("v0.9 实际自然回复 1 秒", is_equal_approx(p.stamina, 28.0), "0 -> %.1f" % p.stamina)

	b.berserk_left = 0
	b.force_move("fast")
	p.stamina = 10.0
	game.on_response_success("fast")
	check("v0.9 实际成功应对回精力", is_equal_approx(p.stamina, 60.0), "10 -> %.1f" % p.stamina)
	game.marks = 0

	var combo: Array = cfg.p("combo", [])
	var configured: Array = []
	var windows: Array = []
	for c in combo:
		configured.append(float(c.get("damage", -1)))
		windows.append(float(c.get("windowDamage", -1)))
	check("v0.9 ConfigDB 连招伤害", configured == [6.0, 6.0, 10.0] and windows == [34.0, 34.0, 48.0], "damage=%s windowDamage=%s" % [str(configured), str(windows)])

	b.berserk_left = 0
	b.force_move("slow")
	b.state = b.St.IDLE
	b.hp = b.max_hp()
	game.output_window = false
	var normal: Array = []
	var total := 0.0
	for i in range(3):
		var hit := _v09_attack(i)
		normal.append(hit)
		total += hit
	check("v0.9 实际三段连招平时总伤害", normal == [6.0, 6.0, 10.0] and is_equal_approx(total, 22.0), "damage=%s total=%.1f" % [str(normal), total])

	game.output_window = true
	b.hp = b.max_hp()
	var window_hits: Array = []
	for i in range(3):
		window_hits.append(_v09_attack(i))
	game.output_window = false
	check("v0.9 输出窗口实际伤害不变", window_hits == [34.0, 34.0, 48.0], "damage=%s" % str(window_hits))
	b.hp = b.max_hp()

	b.force_move("charge")
	_v09_attack(0)
	var charge_cfg: Dictionary = cfg.b("charge", {})
	check("v0.9 蓄力命中打断值", is_equal_approx(float(charge_cfg.get("interruptPerHit", -1)), 18.0) and is_equal_approx(b.interrupt, 18.0), "interruptPerHit=%.1f actual=%.1f" % [float(charge_cfg.get("interruptPerHit", -1)), b.interrupt])

	var distances := [2.0, 5.5, 10.0]
	# a. 狂暴期间：上一招设为快刀或慢刀，单独验证狂暴限制
	_v09_end_charge("complete")
	var berserk_start: int = b.berserk_left
	var ac := _v09_empty()
	var a_cover := [0, 0, 0]
	var a_linger := 0
	for i in range(2000):
		var di := i % 3
		var linger := (i % 2) == 0
		b.berserk_left = 2 if (i % 4) < 2 else 1
		_v09_set_previous("fast" if (i % 6) < 3 else "slow")
		var m := _v09_draw(distances[di], linger)
		ac[m] = int(ac[m]) + 1
		a_cover[di] += 1
		if linger:
			a_linger += 1
	check("v0.9 狂暴期间不蓄力、不后撤蓄力", berserk_start == 2 and int(ac["charge"]) == 0 and int(ac["retreat"]) == 0 and int(ac["unknown"]) == 0, _v09_format(ac, 2000) + " 近/中/远=%s 贴脸条件=%d" % [str(a_cover), a_linger])

	# 禁用蓄力后其余招式重新归一化，并保留上一招 25% 权重
	for idx in range(3):
		for prev in ["fast", "slow"]:
			b.berserk_left = 1
			var c := _v09_sample(2000, distances[idx], prev)
			var weights: Array = [[0.7, 0.1, 0.0], [0.2, 0.25, 0.0], [0.1, 0.75, 0.0]][idx].duplicate()
			weights[0 if prev == "fast" else 1] *= 0.25
			check("v0.9 狂暴归一化 距离%.1f 上一招%s" % [distances[idx], prev], _v09_matches(c, 2000, weights), _v09_format(c, 2000))
	b.berserk_left = 0

	# 完整蓄力 -> 两招狂暴 -> 狂暴结束可再次蓄力
	_v09_end_charge("complete")
	var sequence: Array[String] = []
	var remaining: Array[int] = [b.berserk_left]
	for i in range(2):
		var m := _v09_draw(2.0, true)
		sequence.append(m)
		game.on_response_success(m)
		remaining.append(int(b.berserk_left))
		game.marks = 0
	var after_prev: String = b.latest_move
	var after := _v09_empty()
	for i in range(200):
		_v09_set_previous(after_prev)
		var m := _v09_draw(2.0, true)
		after[m] = int(after[m]) + 1
	check("v0.9 狂暴两招结束后恢复蓄力", remaining == [2, 1, 0] and not sequence.has("charge") and not sequence.has("retreat") and int(after["charge"]) > 0 and int(after["retreat"]) > 0, "狂暴招式=%s 剩余=%s 结束后 %s" % [str(sequence), str(remaining), _v09_format(after, 200)])

	# b. 各种蓄力结束方式之后，下一招不能蓄力
	for retreat in [false, true]:
		for ending in ["complete", "interrupt", "break"]:
			_v09_end_charge(ending, retreat)
			var saved_last: String = b.last_move
			var saved_latest: String = b.latest_move
			# 清掉狂暴，单独验证「不连续蓄力」
			b.berserk_left = 0
			var c := _v09_empty()
			for i in range(600):
				var m := _v09_repeat_draw(distances[i % 3], (i % 2) == 0, saved_last, saved_latest)
				c[m] = int(c[m]) + 1
			check("v0.9 蓄力后不连续蓄力 %s retreat=%s" % [ending, str(retreat)], saved_latest == "charge" and int(c["charge"]) == 0 and int(c["retreat"]) == 0 and int(c["unknown"]) == 0, _v09_format(c, 600))

	_v09_end_charge("break_retreat", true)
	var rc := _v09_empty()
	var r_last: String = b.last_move
	var r_latest: String = b.latest_move
	for i in range(300):
		var m := _v09_repeat_draw(2.0, true, r_last, r_latest)
		rc[m] = int(rc[m]) + 1
	check("v0.9 后撤蓄力途中被破防后不连续蓄力", int(rc["charge"]) == 0 and int(rc["retreat"]) == 0 and int(rc["unknown"]) == 0, _v09_format(rc, 300))

	cfg.boss["noRepeatLastMove"] = false
	_v09_end_charge("interrupt")
	var nc := _v09_empty()
	var n_last: String = b.last_move
	var n_latest: String = b.latest_move
	for i in range(300):
		var m := _v09_repeat_draw(2.0, true, n_last, n_latest)
		nc[m] = int(nc[m]) + 1
	cfg.boss["noRepeatLastMove"] = true
	check("v0.9 关闭降权后仍不连续蓄力", int(nc["charge"]) == 0 and int(nc["retreat"]) == 0 and int(nc["unknown"]) == 0, _v09_format(nc, 300))

	# c. 允许蓄力时的实际频率
	b.berserk_left = 0
	var base := [[0.7, 0.1, 0.2], [0.2, 0.25, 0.35], [0.1, 0.75, 0.10]]
	for idx in range(3):
		for prev in ["", "fast", "slow"]:
			if idx == 0 and prev != "":
				continue
			var c := _v09_sample(4000, distances[idx], prev)
			var weights: Array = base[idx].duplicate()
			if prev == "fast":
				weights[0] *= 0.25
			elif prev == "slow":
				weights[1] *= 0.25
			check("v0.9 允许蓄力频率 距离%.1f 上一招'%s'" % [distances[idx], prev], int(c["charge"]) > 0 and _v09_matches(c, 4000, weights), _v09_format(c, 4000))

	# 蓄力 -> 另一招 -> 再允许蓄力；另一招被破防也一样
	_v09_end_charge("interrupt")
	var between := _v09_draw(5.5)
	game.marks = int(cfg.a("marksRequired", 3))
	game.on_break_arrived()
	game._end_output_window()
	var between_last: String = b.last_move
	var between_latest: String = b.latest_move
	var restored := _v09_empty()
	for i in range(500):
		var m := _v09_repeat_draw(2.0, true, between_last, between_latest)
		restored[m] = int(restored[m]) + 1
	check("v0.9 蓄力后隔一招恢复直接蓄力和后撤蓄力", (between == "fast" or between == "slow") and int(restored["charge"]) > 0 and int(restored["retreat"]) > 0, "中间招式=%s %s" % [between, _v09_format(restored, 500)])

	sfx._streams = saved_streams


# ---- v0.10：精简 HUD、慢刀高跳斜劈与镜头联动、蓄力纯视觉反馈、4 步新手教学 ----
func _run_v10_checks() -> void:
	var p = game.player
	var b = game.boss
	var cfg: Node = root.get_node("ConfigDB")
	var base_cam_dist: float = float(cfg.a("cameraDistance", 5.2))

	# 1. HUD 精简：蓄力时无打断条/百分比；输出窗口时无倒计时/进度条/横幅
	game._begin()
	p.scripted = true
	reset_player()
	place(2.4)
	b.force_move("charge")
	await frames(4)
	var charge_hud_clean: bool = (not game.interrupt_bar.visible) and (not game.interrupt_label.visible) and game.interrupt_label.text == ""
	check("v0.10 蓄力期间隐藏打断进度条与百分比", charge_hud_clean, "bar_vis=%s lbl_vis=%s txt='%s'" % [str(game.interrupt_bar.visible), str(game.interrupt_label.visible), game.interrupt_label.text])

	# 2. 蓄力无条视觉反馈：受击后 charge_visual_strength 明显下降，打满 100 正常打断
	var str_start: float = b.charge_visual_strength
	b.add_interrupt(36.0)
	await frames(3)
	var str_mid: float = b.charge_visual_strength
	b.add_interrupt(36.0)
	await frames(3)
	var str_high: float = b.charge_visual_strength
	var broken: bool = b.add_interrupt(36.0)
	check("v0.10 蓄力受击紫光强度随打断进度递减且正常打断", str_mid < str_start and str_high < str_mid and broken, "str %.2f->%.2f->%.2f broken=%s" % [str_start, str_mid, str_high, str(broken)])

	# 3. 输出窗口期间隐藏倒计时与进度条、无输出窗口横幅
	game.marks = int(cfg.a("marksRequired", 3))
	game.banner_label.visible = false
	game.banner_label.text = ""
	game.on_break_arrived()
	await frames(3)
	var win_hud_clean: bool = game.output_window and (not game.window_bar.visible) and (not game.window_label.visible) and game.window_label.text == "" and (not game.banner_label.text.contains("输出窗口"))
	check("v0.10 输出窗口期间隐藏倒计时、进度条与提示横幅", win_hud_clean, "win=%s bar=%s lbl=%s txt='%s' banner='%s'" % [str(game.output_window), str(game.window_bar.visible), str(game.window_label.visible), game.window_label.text, game.banner_label.text])
	game._end_output_window()
	await frames(2)

	# 4. 慢刀高跳斜劈：高度、最高点锁点、落点圈可见、空中不提前判定、跑出圈外不掉血、落地 y=0、镜头拉远/视锥内/回正
	game._begin()
	p.scripted = true
	reset_player()
	place(6.0)
	await frames(5)
	var cam_dist_ground: float = game.cam_dist_current
	b.slow_force_normal = true
	b.force_move("slow")
	var max_y: float = 0.0
	var locked_pos: Vector3 = Vector3.ZERO
	var saw_lock: bool = false
	var ring_visible_at_lock: bool = false
	var midair_hit_occurred: bool = false
	var max_cam_dist: float = cam_dist_ground
	var max_cam_air_blend: float = 0.0
	var frustum_ok: bool = false
	var moved_out: bool = false
	var recorded_land: bool = false
	var land_pos: Vector3 = Vector3.ZERO
	var hp_start: float = p.hp
	var t: float = 0.0
	while t < 3.5:
		await physics_frame
		await process_frame
		t += 1.0 / 60.0
		max_y = maxf(max_y, b.global_position.y)
		max_cam_dist = maxf(max_cam_dist, game.cam_dist_current)
		max_cam_air_blend = maxf(max_cam_air_blend, game.cam_air_blend)
		if b.global_position.y > 0.25 and (b.slow_hit_done or p.hp < hp_start):
			midair_hit_occurred = true
		if b.slow_target_locked and not saw_lock:
			saw_lock = true
			locked_pos = b.slow_target_pos
			ring_visible_at_lock = game.slow_telegraph_root.visible
			# 检查最高点相机视锥是否同时包含玩家、落点与空中 Boss
			var cam: Camera3D = game.camera
			frustum_ok = cam.is_position_in_frustum(p.global_position + Vector3(0, 1.0, 0)) and cam.is_position_in_frustum(locked_pos + Vector3(0, 0.1, 0)) and cam.is_position_in_frustum(b.global_position + Vector3(0, 1.0, 0))
		if saw_lock and not moved_out:
			# 锁点后把玩家移到落点圈外 4.5m，验证落点不跟随且出圈不受伤
			p.global_position = locked_pos + Vector3(4.5, 0.0, 0.0)
			moved_out = true
		if b.slow_hit_done and not recorded_land:
			recorded_land = true
			land_pos = b.global_position
		if b.state == b.St.SLOW_RECOVER:
			break
	var land_err: float = Vector2(land_pos.x - locked_pos.x, land_pos.z - locked_pos.z).length()
	var target_stayed_locked: bool = saw_lock and recorded_land and land_err < 0.05
	var landed_clean: bool = b.state == b.St.SLOW_RECOVER and absf(b.global_position.y) < 0.01
	var out_of_ring_safe: bool = absf(p.hp - hp_start) < 0.01
	# 等待落点圈淡出和镜头回正
	await frames(45)
	await process_frame
	var ring_hidden_after: bool = not game.slow_telegraph_root.visible
	var cam_recovered: bool = game.cam_air_blend < 0.10 and absf(game.cam_dist_current - base_cam_dist) < 0.25
	check("v0.10 慢刀高跳到达明显高度 (>=4.0m)", max_y >= 4.0, "max_y=%.2fm" % max_y)
	check("v0.10 慢刀最高点锁死落点且显示地面落点圈", saw_lock and ring_visible_at_lock and target_stayed_locked, "lock=%s ring=%s land_err=%.3f" % [str(saw_lock), str(ring_visible_at_lock), land_err])
	check("v0.10 慢刀空中绝不提前判定命中", not midair_hit_occurred, "midair_hit=%s" % str(midair_hit_occurred))
	check("v0.10 玩家跑出落点圈外不受伤且 Boss 正常落地收招", out_of_ring_safe and landed_clean and ring_hidden_after, "hp=%.0f->%.0f y=%.3f state=%s ring_after=%s" % [hp_start, p.hp, b.global_position.y, b.state_name(), str(ring_hidden_after)])
	check("v0.10 3C 镜头联动：高跳拉远且三要素在视锥内、落地平滑回正", (max_cam_dist - cam_dist_ground) >= 1.0 and frustum_ok and cam_recovered, "dist %.2f->%.2f->%.2f blend_max=%.2f frustum=%s" % [cam_dist_ground, max_cam_dist, game.cam_dist_current, max_cam_air_blend, str(frustum_ok)])

	# 5. 新手教学完整 4 步状态机 + 持久化 + 开始界面「重玩教学」按钮
	game.set_tutorial_completed(false)
	game._show_title()
	await frames(2)
	var has_replay_btn: bool = game.replay_tutorial_btn != null and game.replay_tutorial_btn.text == "重玩教学"
	check("v0.10 开始界面包含「重玩教学」按钮", has_replay_btn, "text='%s'" % (game.replay_tutorial_btn.text if game.replay_tutorial_btn != null else "null"))

	# 首次进入应自动启动新手教学
	game._start_from_title()
	p.scripted = true
	await frames(2)
	var entered_tut: bool = game.tutorial_active and game.tutorial_step == game.TutStep.STEP1_FAST
	check("v0.10 首次进入自动开启新手教学（第 1 步）", entered_tut, "active=%s step=%d" % [str(game.tutorial_active), game.tutorial_step])

	# 第 1 步：快刀窗口暂停 -> 注入 block -> 弹反成功获得印记
	var s1_paused := await wait_until(func(): return game.tutorial_paused and game.tutorial_required_action == "block", 3.0)
	var s1_panel: bool = game.tutorial_panel.visible
	p.press("block")
	await frames(3)
	p.release("block")
	var s1_done := await wait_until(func(): return game.tutorial_step == game.TutStep.STEP2_SLOW, 4.0)
	check("v0.10 教学第 1 步：快刀窗口暂停并按右键弹反推进", s1_paused and s1_panel and s1_done, "paused=%s panel=%s step=%d marks=%d" % [str(s1_paused), str(s1_panel), game.tutorial_step, game.marks])

	# 第 2 步：慢刀跳劈窗口暂停 -> 注入 dodge -> 完美闪避推进
	var s2_paused := await wait_until(func(): return game.tutorial_paused and game.tutorial_required_action == "dodge", 4.0)
	p.press("dodge")
	await frames(3)
	p.release("dodge")
	var s2_done := await wait_until(func(): return game.tutorial_step == game.TutStep.STEP3_CHARGE, 4.0)
	check("v0.10 教学第 2 步：慢刀跳劈窗口暂停并按空格闪避推进", s2_paused and s2_done, "paused=%s step=%d marks=%d" % [str(s2_paused), game.tutorial_step, game.marks])

	# 第 3 步：蓄力暂停 -> 注入 attack 连砍打断 -> 推进到第 4 步
	var s3_paused := await wait_until(func(): return game.tutorial_paused and game.tutorial_required_action == "attack", 3.0)
	p.press("attack")
	await frames(3)
	p.release("attack")
	var atk_t: float = 0.0
	while atk_t < 5.0 and game.tutorial_step == game.TutStep.STEP3_CHARGE:
		await frames(12)
		atk_t += 0.2
		if game.boss.is_charging():
			p.press("attack")
			await frames(2)
			p.release("attack")
	var s3_done: bool = game.tutorial_step == game.TutStep.STEP4_BREAK
	check("v0.10 教学第 3 步：蓄力暂停并连续攻击打断推进", s3_paused and s3_done, "paused=%s step=%d" % [str(s3_paused), game.tutorial_step])

	# 第 4 步：满印记暂停 -> 注入 break_skill -> 破防输出窗口 -> 自动写入完成标记并无缝进正式战斗
	var s4_paused := await wait_until(func(): return game.tutorial_paused and game.tutorial_required_action == "break_skill", 3.0)
	p.press("break_skill")
	await frames(3)
	p.release("break_skill")
	var s4_win := await wait_until(func(): return game.output_window, 2.5)
	var tut_finished := await wait_until(func(): return (not game.tutorial_active) and game.is_tutorial_completed(), 5.0)
	var seamless_fight: bool = game.phase == game.Phase.PLAY and (not b.tutorial_controlled) and game.marks == 0 and absf(p.hp - p.max_hp()) < 0.5
	check("v0.10 教学第 4 步：破防技→输出窗口→写完成标记并无缝进正式战", s4_paused and s4_win and tut_finished and seamless_fight, "paused=%s win=%s finished=%s done_cfg=%s" % [str(s4_paused), str(s4_win), str(tut_finished), str(game.is_tutorial_completed())])

	# 再次打开默认跳过教学；点击「重玩教学」可重新触发
	game._show_title()
	await frames(2)
	game._start_from_title()
	await frames(2)
	var skipped_next: bool = (not game.tutorial_active) and game.phase == game.Phase.PLAY
	game._show_title()
	await frames(2)
	game.replay_tutorial_btn.pressed.emit()
	await frames(2)
	var replayed: bool = game.tutorial_active and game.tutorial_step == game.TutStep.STEP1_FAST
	check("v0.10 完成后默认跳过教学，重玩按钮可重新进入教学", skipped_next and replayed, "skipped=%s replayed=%s" % [str(skipped_next), str(replayed)])
