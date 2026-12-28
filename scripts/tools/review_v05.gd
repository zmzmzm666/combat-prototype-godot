extends SceneTree
## v0.5 验收：精防后 Boss 后续挥砍、慢刀反应窗口、距离环、闪避起手与 CD 条。
const OUT := "/workspace/combat-prototype/shots-v05"

func snap(game, name: String) -> void:
	await process_frame
	var img: Image = game.get_viewport().get_texture().get_image()
	if img:
		img.save_png(OUT + "/" + name + ".png")
		print("SNAP ", name)

func wait_phys(n: int) -> void:
	for i in range(n):
		await physics_frame

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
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
	print("BEGIN v0.5 review")

	# ---- 1) Distance rings follow boss ----
	b.global_position = Vector3(2.0, 0, -3.0)
	p.global_position = Vector3(2.0, 0, 3.0)
	await wait_phys(4)
	await process_frame
	var ring_pos: Vector3 = game.dist_ring_root.global_position
	print("RING_POS ", ring_pos, " boss=", b.global_position, " match_xz=", is_equal_approx(ring_pos.x, b.global_position.x) and is_equal_approx(ring_pos.z, b.global_position.z))
	print("RING_LABELS close=", game.dist_label_close.text, " far=", game.dist_label_far.text)
	game.camera.global_position = Vector3(2.0, 9.0, 6.0)
	game.camera.look_at(Vector3(2.0, 0.0, -1.0), Vector3.UP)
	await snap(game, "01_distance_rings_top")

	# ---- 2) Perfect parry then watch boss continue swinging ----
	p.global_position = Vector3(0, 0, 2.5)
	b.global_position = Vector3(0, 0, -1.5)
	p.velocity = Vector3.ZERO
	b.velocity = Vector3.ZERO
	# Force fast combo 3 hits
	b.state = b.St.FAST_WINDUP
	b.current_move = "fast"
	b.timer = 0.15
	b.fast_hits = 3
	b.fast_index = 0
	b.fast_slowed = false
	b.fast_results.clear()
	b.fast_waiting_hit = false
	b.next_swing_delay = -1.0
	b.visual_key = ""
	game.move_banner("快刀 ×3", Color(1.0, 0.9, 0.25))
	# Hold block for parry window on first hit
	p.press("block")
	var frames: Array = []
	var saw_parry := false
	var after_parry_anims: Array = []
	var hit_while_idleish := false
	for i in range(180):
		await physics_frame
		if i == 2:
			# release after parry window starts; keep holding for successive? Hold for first only
			pass
		var anim: String = str(b.view.current())
		var st: String = b.state_name()
		var info := {
			"i": i,
			"st": st,
			"anim": anim,
			"fi": b.fast_index,
			"slowed": b.fast_slowed,
			"nsw": snappedf(b.next_swing_delay, 0.01),
			"results": b.fast_results.duplicate(),
			"pos_anim": snappedf(b.view.anim.current_animation_position if b.view.anim else 0.0, 0.01),
		}
		if b.fast_results.has("perfect_parry") and not saw_parry:
			saw_parry = true
			p.release("block")
			print("PARRY_AT ", i, " ", info)
			await snap(game, "02_parry_moment")
		if saw_parry and b.state == b.St.FAST_COMBO:
			after_parry_anims.append(anim)
			if i % 6 == 0:
				print("AFTER_PARRY ", info)
				await snap(game, "03_after_parry_%02d" % i)
		# Detect bad case: hit resolved but anim is Hit_Chest / idle during later hits
		if saw_parry and b.fast_index >= 1 and b.state == b.St.FAST_COMBO:
			if anim == "Hit_Chest" or anim == "Hit_Head" or anim == "Sword_Idle":
				hit_while_idleish = true
				print("BAD_IDLE_HIT ", info)
		if b.state == b.St.REPOSITION or b.state == b.St.FAST_RECOVER or b.state == b.St.IDLE:
			if saw_parry:
				print("FAST_END ", info)
				await snap(game, "04_fast_end")
				break
	p.release("block")
	print("PARRY_OK saw=", saw_parry, " slowed=", b.fast_slowed, " results=", b.fast_results, " after_anims=", after_parry_anims, " bad_idle_hit=", hit_while_idleish)
	var swung_after := false
	for a in after_parry_anims:
		if str(a).begins_with("Sword_Regular"):
			swung_after = true
			break
	print("SWUNG_AFTER_PARRY ", swung_after)

	# ---- 3) Slow windup readability ----
	p.global_position = Vector3(0, 0, 4.0)
	b.global_position = Vector3(0, 0, -2.0)
	b._start_slow()
	b.slow_long = false
	b.slow_windup_total = 1.25
	b.timer = b.slow_windup_total
	b.slow_pose_held = false
	b.visual_key = ""
	var slow_samples: Array = []
	for i in range(90):
		await physics_frame
		var ratio: float = 1.0 - (b.timer / maxf(b.slow_windup_total, 0.01))
		if b.state == b.St.SLOW_WINDUP and (i % 8 == 0):
			var sinfo := {
				"i": i,
				"ratio": snappedf(ratio, 0.01),
				"timer": snappedf(b.timer, 0.01),
				"held": b.slow_pose_held,
				"anim": b.view.current(),
				"pos": snappedf(b.view.anim.current_animation_position, 0.01),
				"speed": snappedf(b.view.anim.speed_scale, 0.01),
				"tint_a": snappedf(b.view.tint.a, 0.01),
			}
			slow_samples.append(sinfo)
			print("SLOW_WU ", sinfo)
			await snap(game, "05_slow_wu_%02d" % i)
		if b.state == b.St.SLOW_DASH:
			print("SLOW_DASH_START i=", i, " anim=", b.view.current(), " pos=", snappedf(b.view.anim.current_animation_position, 0.01))
			await snap(game, "06_slow_dash_00")
			for j in range(12):
				await physics_frame
				if j % 3 == 0:
					print("SLOW_DASH ", j, " anim=", b.view.current(), " pos=", snappedf(b.view.anim.current_animation_position, 0.01))
					await snap(game, "06_slow_dash_%02d" % (j + 1))
			break
	var held_seen := false
	for s in slow_samples:
		if bool(s["held"]):
			held_seen = true
			break
	print("SLOW_HOLD_SEEN ", held_seen, " samples=", slow_samples.size())

	# ---- 4) Dodge responsiveness + CD bar ----
	p.global_position = Vector3(0, 0, 3.0)
	b.global_position = Vector3(0, 0, -3.0)
	b.state = b.St.IDLE
	b.timer = 99.0
	p.state = p.St.MOVE
	p.stamina = p.max_stamina()
	p.exhausted = false
	p.script_move = Vector2(0, -1)
	await wait_phys(4)
	var ready_before: float = p.dodge_ready_ratio()
	print("DODGE_READY_BEFORE ", ready_before, " bar=", game.dodge_bar.value if game.dodge_bar else -1)
	await snap(game, "07_dodge_ready")
	p.press("dodge")
	await physics_frame
	p.release("dodge")
	var start_state = p.state
	var start_anim = p.view.current()
	print("DODGE_START_FRAME state=", start_state, " anim=", start_anim, " ready=", p.dodge_ready_ratio())
	await snap(game, "08_dodge_start")
	for i in range(40):
		await physics_frame
		if i % 5 == 0:
			print("DODGE_TICK ", i, " state=", p.state, " ready=", snappedf(p.dodge_ready_ratio(), 0.01), " bar=", snappedf(game.dodge_bar.value, 0.01), " anim=", p.view.current())
			await snap(game, "09_dodge_%02d" % i)
	# Buffer test: press during recover
	# Force into recover
	p.state = p.St.DODGE_RECOVER
	p.dodge_timer = 0.0
	p.stamina = p.max_stamina()
	p.press("dodge")
	await physics_frame
	p.release("dodge")
	print("BUFFER_DURING_RECOVER buf=", p.dodge_buffer, " state=", p.state)
	for i in range(20):
		await physics_frame
		if p.state == p.St.DODGE:
			print("BUFFER_FIRED at", i, " anim=", p.view.current())
			await snap(game, "10_dodge_buffer_fire")
			break
	print("BUFFER_FINAL state=", p.state, " buf=", p.dodge_buffer)

	# HUD visible with dodge bar
	if game.ui:
		game.ui.visible = true
	p.state = p.St.MOVE
	await wait_phys(3)
	await snap(game, "11_hud_dodge_bar")

	print("DONE v0.5 review")
	quit(0)
