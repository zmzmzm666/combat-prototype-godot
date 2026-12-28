extends SceneTree
## 截取 v0.2 实际游戏画面。需要显示环境：
## DISPLAY=:4 godot --path . --script res://scripts/tools/capture_shots_v02.gd

const OUT := "/workspace/combat-prototype/shots-v02"
var game: Node

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	call_deferred("_run")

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

func shot(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(OUT + "/" + name)
	print("saved ", name)

func place(dist: float) -> void:
	game.boss.global_position = Vector3(0, 0, -dist * 0.5)
	game.player.global_position = Vector3(0, 0, dist * 0.5)
	game.player.velocity = Vector3.ZERO
	game.boss.velocity = Vector3.ZERO

func idle_both() -> void:
	await wait_until(func(): return game.boss.state == game.boss.St.IDLE or game.boss.state == game.boss.St.REPOSITION, 8.0)
	await wait_until(func(): return game.boss.state == game.boss.St.IDLE, 3.0)
	var p = game.player
	p.state = p.St.MOVE
	p.hp = p.max_hp()
	p.stamina = p.max_stamina()
	p.exhausted = false
	p.script_held.clear()
	p.script_pressed.clear()

func _run() -> void:
	change_scene_to_file("res://scenes/main.tscn")
	await process_frame
	await process_frame
	game = root.get_child(root.get_child_count() - 1)
	await frames(20)
	await shot("01_开始界面.png")
	game._begin()
	var p = game.player
	var b = game.boss
	p.scripted = true
	await frames(40)
	await shot("02_对峙与越肩镜头.png")

	# 蓄力
	place(5.5)
	b.force_move("charge")
	await frames(40)
	await shot("03_蓄力与打断条.png")
	await idle_both()

	# 慢刀前摇
	b.berserk_left = 0
	place(7.0)
	b.force_move("slow")
	b.slow_long = false
	await frames(40)
	await shot("04_慢刀前摇.png")
	await idle_both()

	# 快刀前摇
	place(3.4)
	b.force_move("fast")
	b.fast_hits = 2
	await frames(18)
	await shot("05_快刀前摇.png")

	# 精准防御：第一下到来前按下防御
	await wait_until(func(): return b.state == b.St.FAST_WINDUP and b.timer <= 0.1, 2.0)
	p.press("block")
	var parried := await wait_until(func(): return b.fast_results.size() > 0, 1.5)
	await frames(2)
	await shot("06_精准防御反馈.png")
	print("parry results ", b.fast_results, " pressed=", parried)
	p.release("block")
	await idle_both()

	# 完美闪避慢刀
	place(7.0)
	b.force_move("slow")
	var t := 0.0
	var dodged := false
	while t < 4.0 and not dodged:
		await physics_frame
		t += 1.0 / 60.0
		if b.state == b.St.SLOW_DASH and b.dist_to_player() < 4.2:
			p.press("dodge")
			dodged = true
	await frames(3)
	p.release("dodge")
	await shot("07_完美闪避反馈.png")
	await idle_both()

	# 玩家三段连招命中
	place(2.3)
	await frames(10)
	p.press("attack")
	await wait_until(func(): return p.state == p.St.ATTACK and p.attack_phase != "windup", 1.0)
	await frames(1)
	await shot("08_玩家攻击命中.png")
	await frames(30)

	# 喝药
	await idle_both()
	b.state = b.St.IDLE
	b.timer = 99.0
	place(6.0)
	p.hp = 40.0
	p.state = p.St.MOVE
	await frames(4)
	p.press("potion")
	await frames(24)
	await shot("09_喝药.png")
	print("drink state ", p.state, " anim ", p.view.current())
	await wait_until(func(): return p.state == p.St.MOVE, 2.0)

	# 输出窗口
	await idle_both()
	game.marks = 3
	place(5.0)
	b.force_move("slow")
	await frames(12)
	p.press("break_skill")
	await wait_until(func(): return game.output_window, 2.0)
	await frames(8)
	p.press("attack")
	await frames(12)
	await shot("10_输出窗口.png")
	print("shots done")
	quit(0)
