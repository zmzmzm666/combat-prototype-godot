extends SceneTree
## 截取实际游戏画面。需要有显示环境：
## xvfb-run -a godot --path . --script res://scripts/tools/capture_shots.gd

var out_dir: String
var game: Node

func _output_dir() -> String:
	var configured := OS.get_environment("CAPTURE_SHOTS_DIR").strip_edges()
	if not configured.is_empty():
		return configured
	return "shots"

func _initialize() -> void:
	out_dir = _output_dir()
	if out_dir.is_absolute_path():
		DirAccess.make_dir_recursive_absolute(out_dir)
	else:
		DirAccess.make_dir_recursive(out_dir)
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
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(out_dir.path_join(name))
	print("saved ", name)

func place(dist: float) -> void:
	game.boss.global_position = Vector3(0, 0, -dist * 0.5)
	game.player.global_position = Vector3(0, 0, dist * 0.5)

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
	await frames(30)

	# 蓄力前摇 + 打断条
	place(5.5)
	b.force_move("charge")
	await frames(40)
	await shot("02_蓄力与打断条.png")
	await wait_until(func(): return b.state != b.St.CHARGE, 7.0)
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)

	# 快刀前摇
	b.berserk_left = 0
	place(3.2)
	b.force_move("fast")
	await frames(16)
	await shot("03_快刀前摇.png")
	await wait_until(func(): return b.state == b.St.IDLE or b.state == b.St.REPOSITION, 6.0)
	await wait_until(func(): return b.state == b.St.IDLE, 3.0)

	# 输出窗口
	p.state = p.St.MOVE
	p.hp = p.max_hp()
	game.marks = 3
	place(5.0)
	b.force_move("slow")
	await frames(12)
	p.press("break_skill")
	await wait_until(func(): return game.output_window, 2.0)
	await frames(8)
	p.press("attack")
	await frames(12)
	await shot("04_输出窗口.png")
	print("shots done")
	quit(0)
