extends SceneTree
## 截取 v0.3 实际游戏画面。

const OUT := "/workspace/combat-prototype/shots-v03"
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
	print("saved ", name, " player=", game.player.view.current(), " boss=", game.boss.view.current())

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
	p.script_move = Vector2.ZERO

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
	await shot("02_HUD对峙.png")

	await idle_both()
	b.state = b.St.IDLE
	b.timer = 99.0
	place(5.0)
	p.script_move = Vector2(1, 0)
	await frames(18)
	await shot("03_右横移.png")
	p.script_move = Vector2(-1, 0)
	await frames(18)
	await shot("04_左横移.png")
	p.script_move = Vector2(0, 1)
	await frames(18)
	await shot("05_后退.png")
	p.script_move = Vector2.ZERO

	await idle_both()
	b.state = b.St.IDLE
	b.timer = 99.0
	place(5.5)
	p.script_move = Vector2(1, 0)
	p.press("dodge")
	await frames(2)
	p.release("dodge")
	await frames(8)
	await shot("06_右侧闪.png")
	p.script_move = Vector2.ZERO
	await wait_until(func(): return p.state == p.St.MOVE, 1.5)

	place(5.5)
	p.script_move = Vector2(-1, 0)
	p.press("dodge")
	await frames(2)
	p.release("dodge")
	await frames(8)
	await shot("07_左侧闪.png")
	var local_l = p.global_transform.basis.inverse() * p.dodge_dir
	print("left dodge dir ", p.dodge_dir, " local ", local_l, " state ", p.state, " move ", p.script_move)
	p.script_move = Vector2.ZERO
	await wait_until(func(): return p.state == p.St.MOVE, 1.5)

	place(5.5)
	p.script_move = Vector2.ZERO
	p.press("dodge")
	await frames(2)
	p.release("dodge")
	await frames(8)
	await shot("08_后闪.png")
	await wait_until(func(): return p.state == p.St.MOVE, 1.5)

	place(5.5)
	p.script_move = Vector2(0, -1)
	p.press("dodge")
	await frames(2)
	p.release("dodge")
	await frames(8)
	await shot("09_前闪.png")
	p.script_move = Vector2.ZERO
	await wait_until(func(): return p.state == p.St.MOVE, 1.5)

	await idle_both()
	b.state = b.St.IDLE
	b.timer = 99.0
	place(6.0)
	p.hp = 40.0
	p.press("potion")
	await frames(22)
	await shot("10_喝药.png")
	await wait_until(func(): return p.state == p.St.MOVE, 2.0)

	await idle_both()
	place(5.5)
	b.force_move("charge")
	await frames(36)
	await shot("11_Boss蓄力.png")
	await idle_both()

	b.berserk_left = 0
	place(7.0)
	b.force_move("slow")
	b.slow_long = false
	await frames(36)
	await shot("12_慢刀前摇.png")
	await wait_until(func(): return b.state == b.St.SLOW_DASH, 2.0)
	await frames(6)
	await shot("13_慢刀突进.png")
	await idle_both()

	place(3.4)
	b.force_move("fast")
	b.fast_hits = 3
	await frames(16)
	await shot("14_快刀前摇.png")
	await wait_until(func(): return b.state == b.St.FAST_COMBO, 2.0)
	await frames(10)
	await shot("15_快刀连击.png")
	await idle_both()

	place(6.5)
	b.force_move("retreat")
	await frames(16)
	await shot("16_Boss后撤.png")
	await idle_both()

	await idle_both()
	game.marks = 3
	place(5.0)
	b.force_move("slow")
	await frames(10)
	p.press("break_skill")
	await frames(3)
	await shot("17_破防技突进.png")
	print("break state ", p.state, " anim ", p.view.current())
	await wait_until(func(): return game.output_window, 2.0)
	await frames(18)
	await shot("18_输出窗口跪地.png")
	p.press("attack")
	await frames(10)
	await shot("19_输出窗口攻击.png")
	print("shots done")
	quit(0)
