extends SceneTree
const OUT := "/workspace/combat-prototype/shots-v04"
func _initialize() -> void:
	call_deferred("_run")
func _run() -> void:
	DisplayServer.window_set_size(Vector2i(1280, 720))
	change_scene_to_file("res://scenes/main.tscn")
	await process_frame
	await process_frame
	var game = root.get_child(root.get_child_count() - 1)
	await process_frame
	game._begin()
	var p = game.player
	var b = game.boss
	p.scripted = true
	p.invuln_debug = true
	b.state = b.St.IDLE
	b.global_position = Vector3(0, 0, -5.5)
	p.global_position = Vector3(0, 0, 2.2)
	await process_frame
	# forward dodge mid
	p.script_move = Vector2(0, -1)
	p.press("dodge")
	for i in range(6):
		await physics_frame
	var img: Image = game.get_viewport().get_texture().get_image()
	img.save_png(OUT + "/01_forward_dodge_after.png")
	print("saved forward after")
	p.release("dodge")
	p.script_move = Vector2.ZERO
	for i in range(40):
		await physics_frame
	# strafe sequence
	p.global_position = Vector3(0, 0, 2.2)
	p.script_move = Vector2(-1, 0)
	for i in range(18):
		await physics_frame
	img = game.get_viewport().get_texture().get_image()
	img.save_png(OUT + "/02_strafe_left_after.png")
	p.script_move = Vector2(1, 0)
	for i in range(24):
		await physics_frame
	img = game.get_viewport().get_texture().get_image()
	img.save_png(OUT + "/03_strafe_right_after.png")
	p.script_move = Vector2.ZERO
	for i in range(12):
		await physics_frame
	# block pose
	p.press("block")
	for i in range(8):
		await physics_frame
	img = game.get_viewport().get_texture().get_image()
	img.save_png(OUT + "/04_block_after.png")
	p.release("block")
	print("DONE shots")
	quit(0)
