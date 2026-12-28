extends SceneTree
## Diagnose dodge flip and strafe blur with on-screen window.

const OUT := "/workspace/combat-prototype/shots-v04"

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	var err := change_scene_to_file("res://scenes/main.tscn")
	if err != OK:
		print("scene fail", err)
		quit(1)
		return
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
	b.global_position = Vector3(0, 0, -6)
	p.global_position = Vector3(0, 0, 2)
	p.velocity = Vector3.ZERO
	# hide UI noise for clearer shots
	if game.ui:
		game.ui.visible = false
	await process_frame
	await process_frame

	var report := {"anims": {}, "strafe": {}}

	for anim_name in ["M2M_Dodge_back", "Dodge_Forward", "M2M_Dodge_left", "M2M_Dodge_right"]:
		if not p.view.has(anim_name):
			report["anims"][anim_name] = {"missing": true}
			print("MISSING ", anim_name)
			continue
		p.state = p.St.MOVE
		p.velocity = Vector3.ZERO
		p.view.play_once(anim_name, -1.0, 0.0)
		var length: float = p.view.anim_length(anim_name)
		var samples: Array = []
		for r in [0.15, 0.35, 0.55, 0.75]:
			p.view.anim.seek(length * float(r), true)
			p.view.anim.advance(0.0)
			# freeze speed so pose stays
			p.view.anim.speed_scale = 0.0
			for _i in range(3):
				await process_frame
			var sk: Skeleton3D = p.view.skeleton
			var hi: int = sk.find_bone("Head")
			var pi: int = sk.find_bone("pelvis")
			var hg: Transform3D = sk.get_bone_global_pose(hi)
			var pg: Transform3D = sk.get_bone_global_pose(pi)
			var head_basis: Basis = p.view.model.global_transform.basis * hg.basis
			var pelvis_basis: Basis = p.view.model.global_transform.basis * pg.basis
			var head_up: Vector3 = head_basis.y
			var pelvis_up: Vector3 = pelvis_basis.y
			var head_y: float = (p.view.model.global_transform * hg).origin.y
			var pelvis_y: float = (p.view.model.global_transform * pg).origin.y
			samples.append({
				"r": r,
				"head_up_y": snappedf(head_up.y, 0.001),
				"pelvis_up_y": snappedf(pelvis_up.y, 0.001),
				"head_world_y": snappedf(head_y, 0.001),
				"pelvis_world_y": snappedf(pelvis_y, 0.001),
				"head_above_pelvis": head_y > pelvis_y,
			})
			if absf(float(r) - 0.55) < 0.01:
				var img: Image = game.get_viewport().get_texture().get_image()
				if img:
					img.save_png(OUT + "/diag_" + String(anim_name) + "_r55.png")
					print("SAVED pose ", anim_name)
				else:
					print("NULL img ", anim_name)
		report["anims"][anim_name] = {"length": length, "samples": samples}
		print("ANIM ", anim_name, " ", JSON.stringify(samples))

	# Actual forward dodge motion capture (start dodge with forward input)
	p.global_position = Vector3(0, 0, 2)
	b.global_position = Vector3(0, 0, -6)
	p.state = p.St.MOVE
	p.script_move = Vector2(0, -1) # forward in camera-relative input (move_up)
	p.press("dodge")
	for i in range(8):
		await physics_frame
		if i == 4:
			var imgd: Image = game.get_viewport().get_texture().get_image()
			if imgd:
				imgd.save_png(OUT + "/diag_forward_dodge_live.png")
				print("SAVED live forward dodge")
			var skd: Skeleton3D = p.view.skeleton
			var hid: int = skd.find_bone("Head")
			var pid: int = skd.find_bone("pelvis")
			var hyd: float = (p.view.model.global_transform * skd.get_bone_global_pose(hid)).origin.y
			var pyd: float = (p.view.model.global_transform * skd.get_bone_global_pose(pid)).origin.y
			report["live_forward"] = {
				"anim": p.view.current(),
				"state": p.state,
				"head_y": snappedf(hyd, 0.001),
				"pelvis_y": snappedf(pyd, 0.001),
				"head_above": hyd > pyd,
				"dodge_input": [p.dodge_input.x, p.dodge_input.y],
			}
			print("LIVE FORWARD ", JSON.stringify(report["live_forward"]))
	p.release("dodge")
	p.script_move = Vector2.ZERO
	await process_frame
	# wait recover
	for i in range(30):
		await physics_frame

	p.state = p.St.MOVE
	p.global_position = Vector3(0, 0, 2)
	b.global_position = Vector3(0, 0, -6)
	for side_name in ["left", "right"]:
		p.script_move = Vector2(-1, 0) if side_name == "left" else Vector2(1, 0)
		for i in range(25):
			await physics_frame
		var img2: Image = game.get_viewport().get_texture().get_image()
		if img2:
			img2.save_png(OUT + "/diag_strafe_" + String(side_name) + ".png")
			print("SAVED strafe ", side_name)
		var loco: String = p._locked_locomotion()
		var sk2: Skeleton3D = p.view.skeleton
		var hi2: int = sk2.find_bone("Head")
		var pi2: int = sk2.find_bone("pelvis")
		var hy: float = (p.view.model.global_transform * sk2.get_bone_global_pose(hi2)).origin.y
		var py: float = (p.view.model.global_transform * sk2.get_bone_global_pose(pi2)).origin.y
		# camera basis check
		var cam_basis: Basis = game.camera.global_transform.basis
		report["strafe"][side_name] = {
			"loco": loco,
			"anim": p.view.current(),
			"head_y": snappedf(hy, 0.001),
			"pelvis_y": snappedf(py, 0.001),
			"cam_up_y": snappedf(cam_basis.y.y, 0.001),
			"player_pos": [snappedf(p.global_position.x,0.01), snappedf(p.global_position.z,0.01)],
			"cam_pos": [snappedf(game.camera.global_position.x,0.01), snappedf(game.camera.global_position.y,0.01), snappedf(game.camera.global_position.z,0.01)],
		}
		print("STRAFE ", side_name, " ", JSON.stringify(report["strafe"][side_name]))

	p.script_move = Vector2.ZERO
	for i in range(15):
		await physics_frame
	var img3: Image = game.get_viewport().get_texture().get_image()
	if img3:
		img3.save_png(OUT + "/diag_idle.png")

	var f := FileAccess.open(OUT + "/diag_report.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(report, "\t"))
	f.close()
	print("WROTE ", OUT)
	quit(0)
