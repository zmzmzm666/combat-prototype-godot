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
	game._begin()
	var p = game.player
	var b = game.boss
	p.scripted = true
	p.invuln_debug = true
	b.state = b.St.IDLE
	b.global_position = Vector3(0, 0, -5)
	p.global_position = Vector3(0, 0, 2)
	if game.ui: game.ui.visible = false
	await process_frame
	# Pose at mid Roll / Dodge_Forward
	p.view.play_once("Dodge_Forward", -1.0, 0.0)
	var length: float = p.view.anim_length("Dodge_Forward")
	p.view.anim.seek(length * 0.45, true)
	p.view.anim.speed_scale = 0.0
	for i in range(4):
		await process_frame
	# Side camera for clear silhouette
	game.camera.global_position = p.global_position + Vector3(3.2, 1.6, 2.4)
	game.camera.look_at(p.global_position + Vector3(0, 1.0, 0), Vector3.UP)
	await process_frame
	var img: Image = game.get_viewport().get_texture().get_image()
	img.save_png(OUT + "/05_forward_roll_mid_side.png")
	# Front-ish
	game.camera.global_position = p.global_position + Vector3(0.2, 1.8, 4.0)
	game.camera.look_at(p.global_position + Vector3(0, 1.0, 0), Vector3.UP)
	await process_frame
	img = game.get_viewport().get_texture().get_image()
	img.save_png(OUT + "/06_forward_roll_mid_front.png")
	# Strafe mid with UI for after comparison
	if game.ui: game.ui.visible = true
	p.view.play("M2M_Strafe_left", 1.0, 0.0)
	p.global_position = Vector3(-1.5, 0, 2)
	b.global_position = Vector3(0, 0, -5)
	game.camera.fov = 60
	for i in range(8):
		await process_frame
		game._update_camera(0.05)
	img = game.get_viewport().get_texture().get_image()
	img.save_png(OUT + "/07_strafe_left_clear.png")
	print("mid shots done")
	quit(0)
