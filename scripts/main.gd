extends Node3D
## 战斗原型主场景：白模竞技场、锁定镜头、HUD、流程与核心循环判定。

const PlayerScript = preload("res://scripts/player.gd")
const BossScript = preload("res://scripts/boss.gd")

enum Phase { TITLE, PLAY, WIN, LOSE }

var phase: int = Phase.TITLE
var player: CharacterBody3D
var boss: CharacterBody3D
var camera: Camera3D
var cam_side: Vector3 = Vector3.RIGHT

var marks: int = 0
var output_window: bool = false
var output_timer: float = 0.0
var fight_time: float = 0.0
var damage_normal: float = 0.0
var damage_window: float = 0.0
var marks_earned: int = 0

var ui: CanvasLayer
var hud: Control
var title_panel: Control
var end_panel: Control
var end_label: Label
var hp_bar: ProgressBar
var st_bar: ProgressBar
var boss_bar: ProgressBar
var interrupt_bar: ProgressBar
var interrupt_label: Label
var potion_label: Label
var mark_rects: Array[ColorRect] = []
var status_label: Label
var banner_label: Label
var move_label: Label3D
var move_label_timer: float = 0.0
var banner_timer: float = 0.0
var hint_label: Label
var break_label: Label
var window_label: Label
var exhausted_label: Label
var dodge_bar: ProgressBar
var dodge_bar_label: Label
var dist_ring_root: Node3D
var dist_ring_close: MeshInstance3D
var dist_ring_far: MeshInstance3D
var dist_label_close: Label3D
var dist_label_far: Label3D

func _ready() -> void:
	_build_world()
	_build_ui()
	_show_title()
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a == "--autostart":
			_begin()

func is_playing() -> bool:
	return phase == Phase.PLAY

func marks_full() -> bool:
	return marks >= int(ConfigDB.a("marksRequired", 3))

func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.16, 0.18, 0.22)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.75, 0.75, 0.78)
	e.ambient_light_energy = 0.7
	env.environment = e
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 35, 0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	add_child(sun)

	var radius := float(ConfigDB.a("radius", 15))
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var floor_mesh := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = 0.4
	floor_mesh.mesh = cyl
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.78, 0.78, 0.76)
	floor_mesh.material_override = fm
	floor_mesh.position.y = -0.2
	floor_body.add_child(floor_mesh)
	var floor_shape := CollisionShape3D.new()
	var cs := CylinderShape3D.new()
	cs.radius = radius
	cs.height = 0.4
	floor_shape.shape = cs
	floor_shape.position.y = -0.2
	floor_body.add_child(floor_shape)
	add_child(floor_body)

	# 以 Boss 为圆心的距离分界环（近 closeDistance / 远 farDistance），随 Boss 移动。
	dist_ring_root = Node3D.new()
	dist_ring_root.name = "DistanceRings"
	add_child(dist_ring_root)
	dist_ring_close = _make_distance_ring(float(ConfigDB.b("closeDistance", 3.6)), Color(1.0, 0.55, 0.18, 0.85))
	dist_ring_far = _make_distance_ring(float(ConfigDB.b("farDistance", 7.5)), Color(0.35, 0.7, 1.0, 0.8))
	dist_ring_root.add_child(dist_ring_close)
	dist_ring_root.add_child(dist_ring_far)
	dist_label_close = _make_ring_label("近", Color(1.0, 0.7, 0.3))
	dist_label_far = _make_ring_label("远", Color(0.55, 0.85, 1.0))
	dist_ring_root.add_child(dist_label_close)
	dist_ring_root.add_child(dist_label_far)
	_place_ring_labels()

	# 围墙
	var segments := 32
	for i in range(segments):
		var ang := TAU * float(i) / float(segments)
		var wall := StaticBody3D.new()
		wall.collision_layer = 1
		var wm := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(TAU * radius / segments + 0.2, 1.6, 0.5)
		wm.mesh = box
		var wmat := StandardMaterial3D.new()
		wmat.albedo_color = Color(0.62, 0.63, 0.66)
		wm.material_override = wmat
		wall.add_child(wm)
		var ws := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = box.size
		ws.shape = bs
		wall.add_child(ws)
		wall.position = Vector3(sin(ang) * (radius + 0.2), 0.8, cos(ang) * (radius + 0.2))
		wall.rotation.y = ang
		add_child(wall)

	boss = BossScript.new()
	add_child(boss)
	boss.setup(self)
	player = PlayerScript.new()
	add_child(player)
	player.setup(self)
	_reset_positions()

	camera = Camera3D.new()
	camera.fov = 60
	camera.current = true
	add_child(camera)
	_update_camera(1.0)


func _make_distance_ring(radius: float, color: Color) -> MeshInstance3D:
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = maxf(radius - 0.1, 0.05)
	torus.outer_radius = radius + 0.1
	ring.mesh = torus
	var rm := StandardMaterial3D.new()
	rm.albedo_color = color
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.roughness = 1.0
	ring.material_override = rm
	ring.position.y = 0.04
	return ring

func _make_ring_label(text: String, color: Color) -> Label3D:
	var lb := Label3D.new()
	lb.text = text
	lb.font_size = 48
	lb.modulate = color
	lb.outline_modulate = Color(0, 0, 0, 0.7)
	lb.outline_size = 6
	lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lb.position.y = 0.12
	return lb

func _place_ring_labels() -> void:
	if dist_label_close == null or dist_label_far == null:
		return
	var close_r := float(ConfigDB.b("closeDistance", 3.6))
	var far_r := float(ConfigDB.b("farDistance", 7.5))
	# 标签贴在环外侧一点，方便读。
	dist_label_close.position = Vector3(close_r + 0.35, 0.12, 0.0)
	dist_label_far.position = Vector3(far_r + 0.35, 0.12, 0.0)

func _update_distance_rings() -> void:
	if dist_ring_root == null or boss == null:
		return
	dist_ring_root.global_position = Vector3(boss.global_position.x, 0.0, boss.global_position.z)

func _reset_positions() -> void:
	var d := float(ConfigDB.a("startPlayerBossDistance", 6))
	boss.global_position = Vector3(0, 0, -d * 0.5)
	player.global_position = Vector3(0, 0, d * 0.5)
	boss.rotation.y = 0.0
	player.rotation.y = 0.0

func camera_relative(input: Vector2) -> Vector3:
	var forward := -camera.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized()
	var right := camera.global_transform.basis.x
	right.y = 0.0
	right = right.normalized()
	var dir := right * input.x + forward * (-input.y)
	if dir.length() < 0.01:
		return Vector3.ZERO
	return dir.normalized()

func _process(delta: float) -> void:
	_update_camera(delta)
	_update_distance_rings()
	if banner_timer > 0.0:
		banner_timer -= delta
		if banner_timer <= 0.0:
			banner_label.visible = false
	if move_label_timer > 0.0:
		move_label_timer -= delta
		if move_label_timer <= 0.0 and move_label != null:
			move_label.visible = false
	if move_label != null and move_label.visible and boss != null:
		move_label.global_position = boss.global_position + Vector3(0, _move_label_height(), 0)
	_update_hud()

func _physics_process(delta: float) -> void:
	if phase != Phase.PLAY:
		return
	fight_time += delta
	if output_window:
		output_timer -= delta
		if output_timer <= 0.0:
			_end_output_window()

func _update_camera(delta: float) -> void:
	if camera == null or player == null or boss == null:
		return
	var to_boss: Vector3 = boss.global_position - player.global_position
	to_boss.y = 0.0
	if to_boss.length() < 0.05:
		to_boss = Vector3.FORWARD
	var dir := to_boss.normalized()
	var dist := float(ConfigDB.a("cameraDistance", 6.2))
	var height := float(ConfigDB.a("cameraHeight", 3.0))
	# 侧向移动时如果 side 每帧硬切，镜头会左右甩，看起来发糊发飘。先平滑侧向轴。
	var desired_side := dir.cross(Vector3.UP)
	if desired_side.length() > 0.001:
		desired_side = desired_side.normalized()
		if cam_side.dot(desired_side) < 0.0:
			desired_side = -desired_side
		var side_smooth := float(ConfigDB.a("cameraSideSmooth", 4.5))
		cam_side = cam_side.lerp(desired_side, clampf(side_smooth * delta, 0.0, 1.0)).normalized()
	var side := cam_side
	var target := player.global_position - dir * dist + side * float(ConfigDB.a("cameraSideOffset", 1.6)) + Vector3(0, height, 0)
	var smooth := float(ConfigDB.a("cameraSmooth", 8))
	camera.global_position = camera.global_position.lerp(target, clampf(smooth * delta, 0.0, 1.0))
	var look := boss.global_position.lerp(player.global_position, 0.25) + Vector3(0, float(ConfigDB.a("cameraLookHeight", 1.4)), 0)
	look += side * float(ConfigDB.a("cameraLookSideOffset", 0.9))
	camera.look_at(look, Vector3.UP)
	_apply_shake(delta, side)

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("mute"):
		Sfx.toggle_muted()
	if phase == Phase.TITLE and event.is_action_pressed("confirm"):
		start_fight()
	elif (phase == Phase.WIN or phase == Phase.LOSE) and event.is_action_pressed("confirm"):
		start_fight()

func start_fight() -> void:
	get_tree().set_meta("autostart", true)
	get_tree().reload_current_scene.call_deferred()

func restart_fight() -> void:
	_begin()

func _enter_tree() -> void:
	pass

func _show_title() -> void:
	if get_tree().has_meta("autostart") and bool(get_tree().get_meta("autostart")):
		get_tree().set_meta("autostart", false)
		_begin()
		return
	phase = Phase.TITLE
	title_panel.visible = true
	hud.visible = false
	end_panel.visible = false

func _begin() -> void:
	phase = Phase.PLAY
	title_panel.visible = false
	end_panel.visible = false
	hud.visible = true
	marks = 0
	output_window = false
	fight_time = 0.0
	boss.state = boss.St.IDLE
	boss.timer = 1.2

# ---------- 核心循环 ----------

func on_response_success(move: String) -> void:
	if phase != Phase.PLAY:
		return
	var gained := false
	if not marks_full():
		marks += 1
		gained = true
		marks_earned += 1
	player.restore_stamina(float(ConfigDB.p("successStaminaRestore", 25)))
	Sfx.play("mark")
	var text := "应对成功 +1 印记" if gained else "应对成功（印记已满）"
	popup(text, Color(1.0, 0.85, 0.3), player.global_position + Vector3(0, 2.2, 0))
	if marks_full() and gained:
		banner("印记已满：按 F / Y 释放破防技", Color(1.0, 0.85, 0.3))
	boss.last_move = move
	boss._finish_move_count()
	boss.start_reposition()

func on_response_fail(_move: String) -> void:
	pass

func on_charge_failed() -> void:
	banner("蓄力完成！Boss 狂暴", Color(1.0, 0.25, 0.2))
	Sfx.play("slam")

func player_swing_hits(damage: float, reach: float, arc_deg: float) -> void:
	if boss.state == boss.St.DEAD:
		return
	var to_boss: Vector3 = boss.global_position - player.global_position
	to_boss.y = 0.0
	var dist := to_boss.length()
	if dist > reach + float(ConfigDB.b("radius", 0.8)) * 0.5:
		return
	var forward := -player.global_transform.basis.z
	forward.y = 0.0
	if dist > 0.05 and rad_to_deg(forward.normalized().angle_to(to_boss.normalized())) > arc_deg * 0.5:
		return
	if boss.is_charging():
		var c: Dictionary = ConfigDB.b("charge", {})
		boss.take_damage(damage * 0.5)
		if output_window:
			damage_window += damage
		else:
			damage_normal += damage
		boss.add_interrupt(float(c.get("interruptPerHit", 15)))
		popup("打断 +%d" % int(c.get("interruptPerHit", 15)), Color(0.8, 0.6, 1.0), boss.global_position + Vector3(0, 3.0, 0))
		Sfx.play("hit")
		_impact_feedback("interrupt")
		return
	boss.take_damage(damage)
	if output_window:
		damage_window += damage
	else:
		damage_normal += damage
	Sfx.play("hit")
	popup("-%d" % int(round(damage)), Color(1, 1, 1) if not output_window else Color(1.0, 0.8, 0.3), boss.global_position + Vector3(0, 3.0, 0))
	_impact_feedback("window" if output_window else "hit")

func on_break_started() -> void:
	banner("破防技！", Color(1.0, 0.8, 0.25))

func on_break_arrived() -> void:
	if not marks_full() or output_window:
		return
	boss.interrupt_by_break()
	player.refill_stamina()
	hitstop(float(ConfigDB.f("hitstopBreak", 0.16)))
	shake(float(ConfigDB.f("shakeBreak", 0.35)))
	spawn_flash(_contact_point(player, boss), ConfigDB.fcol("colorWindowHit", Color(1, 0.75, 0.25)), 1.8)
	spawn_sparks(_contact_point(player, boss), ConfigDB.fcol("colorWindowHit", Color(1, 0.75, 0.25)), 2.0)
	output_window = true
	output_timer = float(ConfigDB.b("outputWindow", {}).get("duration", 6.0))
	Sfx.play("slam")
	banner("输出窗口", Color(1.0, 0.75, 0.2))

func _end_output_window() -> void:
	output_window = false
	output_timer = 0.0
	marks = 0
	boss.exit_output()
	banner("输出窗口结束", Color(0.8, 0.85, 1.0))

func on_player_dead() -> void:
	phase = Phase.LOSE
	end_panel.visible = true
	end_label.text = "失败\n用时 %d 秒\n按 Enter / 手柄 A 重新开始" % int(fight_time)
	Sfx.play("gameover")

func on_boss_dead() -> void:
	phase = Phase.WIN
	output_window = false
	end_panel.visible = true
	var total := damage_normal + damage_window
	var pct := 0 if total <= 0.0 else int(round(damage_window / total * 100.0))
	end_label.text = "胜利\n用时 %d 秒，输出窗口伤害占比 %d%%\n按 Enter / 手柄 A 重新开始" % [int(fight_time), pct]
	Sfx.play("victory")


# ---------- 打击感（只影响表现，不改变判定时间） ----------

var shake_amp: float = 0.0
var shake_time: float = 0.0

func _contact_point(a: Node3D, b: Node3D) -> Vector3:
	var mid: Vector3 = a.global_position.lerp(b.global_position, 0.55)
	mid.y = 1.25
	return mid

func hitstop(time: float) -> void:
	if time <= 0.0:
		return
	if player != null and player.view != null:
		player.view.freeze(time)
	if boss != null and boss.view != null:
		boss.view.freeze(time)

func shake(amount: float) -> void:
	shake_amp = maxf(shake_amp, amount)

func _apply_shake(delta: float, side: Vector3) -> void:
	if shake_amp <= 0.001:
		return
	shake_time += delta
	var freq := float(ConfigDB.f("shakeFrequency", 38.0))
	var off := side * sin(shake_time * freq) * shake_amp + Vector3.UP * cos(shake_time * freq * 1.3) * shake_amp * 0.6
	camera.global_position += off
	shake_amp = move_toward(shake_amp, 0.0, float(ConfigDB.f("shakeDecay", 9.0)) * shake_amp * delta + 0.05 * delta)

func _unshaded(color: Color, alpha: float = 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(color.r, color.g, color.b, alpha)
	if alpha < 1.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = 2.0
	return m

func spawn_sparks(pos: Vector3, color: Color, scale_mult: float = 1.0) -> void:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	p.amount = int(ConfigDB.f("sparkCount", 14))
	p.lifetime = float(ConfigDB.f("sparkLifetime", 0.28))
	p.explosiveness = 1.0
	p.direction = Vector3.UP
	p.spread = 180.0
	p.initial_velocity_min = float(ConfigDB.f("sparkSpeed", 5.5)) * 0.5 * scale_mult
	p.initial_velocity_max = float(ConfigDB.f("sparkSpeed", 5.5)) * scale_mult
	p.gravity = Vector3(0, -9.0, 0)
	p.damping_min = 2.0
	p.damping_max = 4.0
	var mesh := BoxMesh.new()
	var sz := float(ConfigDB.f("sparkSize", 0.07)) * scale_mult
	mesh.size = Vector3(sz, sz, sz * 2.2)
	mesh.material = _unshaded(color)
	p.mesh = mesh
	add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(p.lifetime + 0.2).timeout.connect(p.queue_free)

func spawn_flash(pos: Vector3, color: Color, scale_mult: float = 1.0) -> void:
	var mi := MeshInstance3D.new()
	var sph := SphereMesh.new()
	var sz := float(ConfigDB.f("flashSize", 0.55)) * scale_mult
	sph.radius = sz * 0.5
	sph.height = sz
	mi.mesh = sph
	var mat := _unshaded(color, 0.85)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3.ONE * 0.4
	var t := float(ConfigDB.f("flashTime", 0.10))
	var tw := create_tween()
	tw.tween_property(mi, "scale", Vector3.ONE * 1.3, t)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, t)
	tw.tween_callback(mi.queue_free)

func spawn_ring(pos: Vector3, color: Color, size: float, time: float) -> void:
	var mi := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = size * 0.42
	torus.outer_radius = size * 0.5
	mi.mesh = torus
	var mat := _unshaded(color, 0.9)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3.ONE * 0.3
	var tw := create_tween()
	tw.tween_property(mi, "scale", Vector3.ONE * 1.2, time)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, time)
	tw.tween_callback(mi.queue_free)

func _impact_feedback(kind: String) -> void:
	var pos := _contact_point(player, boss)
	match kind:
		"window":
			hitstop(float(ConfigDB.f("hitstopWindowHit", 0.09)))
			shake(float(ConfigDB.f("shakeWindowHit", 0.16)))
			spawn_sparks(pos, ConfigDB.fcol("colorWindowHit", Color(1, 0.75, 0.25)), 1.4)
			spawn_flash(pos, ConfigDB.fcol("colorWindowHit", Color(1, 0.75, 0.25)), 1.3)
			boss.react_hit()
		"interrupt":
			hitstop(float(ConfigDB.f("hitstopInterruptHit", 0.05)))
			shake(float(ConfigDB.f("shakeHit", 0.10)) * 0.7)
			spawn_sparks(pos, Color(0.8, 0.6, 1.0), 0.9)
			spawn_flash(pos, Color(0.8, 0.6, 1.0), 0.8)
		_:
			hitstop(float(ConfigDB.f("hitstopPlayerHit", 0.07)))
			shake(float(ConfigDB.f("shakeHit", 0.10)))
			spawn_sparks(pos, ConfigDB.fcol("colorHit", Color(1, 0.92, 0.65)))
			spawn_flash(pos, ConfigDB.fcol("colorHit", Color(1, 0.92, 0.65)))
			boss.react_hit()

## 玩家应对 Boss 攻击的结果反馈。result 同 player.receive_boss_attack 的返回值。
func on_player_defense_result(result: String) -> void:
	var pos := _contact_point(boss, player)
	pos.y = 1.2
	match result:
		"perfect_parry":
			hitstop(float(ConfigDB.f("hitstopParry", 0.13)))
			shake(float(ConfigDB.f("shakeParry", 0.14)))
			var c := ConfigDB.fcol("colorParry", Color(1, 0.85, 0.25))
			spawn_sparks(pos, c, 1.6)
			spawn_flash(pos, Color(1, 1, 0.85), 1.2)
			spawn_ring(pos, c, float(ConfigDB.f("parryRingSize", 1.3)), float(ConfigDB.f("parryRingTime", 0.28)))
			boss.react_parried()
		"block":
			hitstop(float(ConfigDB.f("hitstopBlock", 0.05)))
			shake(float(ConfigDB.f("shakeBlock", 0.05)))
			spawn_sparks(pos, ConfigDB.fcol("colorBlock", Color(0.7, 0.75, 0.9)), 0.7)
		"perfect_dodge":
			shake(float(ConfigDB.f("shakePerfectDodge", 0.04)))
			var c := ConfigDB.fcol("colorPerfectDodge", Color(0.45, 0.8, 1.0))
			player.view.flash(c, 0.22, 1.4)
			spawn_ring(player.global_position + Vector3(0, 0.08, 0), c, 1.6, 0.3)
			spawn_dodge_ghost(c)
		"hit":
			hitstop(float(ConfigDB.f("hitstopPlayerHurt", 0.08)))
			shake(float(ConfigDB.f("shakePlayerHurt", 0.22)))
			var c := ConfigDB.fcol("colorPlayerHurt", Color(1, 0.3, 0.25))
			spawn_flash(pos, c, 1.0)
			spawn_sparks(pos, c, 0.9)

## 完美闪避残影：在闪避起点留下一个淡蓝色半透明人形轮廓，原地淡出。
func spawn_dodge_ghost(color: Color) -> void:
	var life := float(ConfigDB.f("dodgeGhostTime", 0.32))
	var ghost := Node3D.new()
	add_child(ghost)
	ghost.global_transform = player.global_transform
	var mat := _unshaded(color, 0.32)
	var body := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.28
	cap.height = 1.5
	body.mesh = cap
	body.material_override = mat
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.position = Vector3(0, 0.85, 0)
	ghost.add_child(body)
	var head := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.16
	sph.height = 0.32
	head.mesh = sph
	head.material_override = mat
	head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	head.position = Vector3(0, 1.68, 0)
	ghost.add_child(head)
	var tw := create_tween()
	tw.tween_property(mat, "albedo_color:a", 0.0, life)
	tw.tween_callback(ghost.queue_free)

# ---------- 表现 ----------

func popup(text: String, color: Color, pos: Vector3) -> void:
	var l := Label3D.new()
	l.text = text
	l.modulate = color
	l.font_size = 48
	l.outline_size = 10
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	var font: Font = load("res://assets/fonts/NotoSansSC-Game.otf")
	if font != null:
		l.font = font
	add_child(l)
	l.global_position = pos + Vector3(0, 2.0, 0) + Vector3(randf_range(-0.3, 0.3), 0, 0)
	var tw := create_tween()
	tw.tween_property(l, "global_position", l.global_position + Vector3(0, 1.0, 0), 0.8)
	tw.parallel().tween_property(l, "modulate:a", 0.0, 0.8)
	tw.tween_callback(l.queue_free)

func _move_label_height() -> float:
	return 2.05 * float(ConfigDB.f("bossScale", 1.45)) + 0.35

func move_banner(text: String, color: Color) -> void:
	if move_label == null:
		move_label = Label3D.new()
		move_label.font_size = 64
		move_label.outline_size = 14
		move_label.pixel_size = 0.012
		move_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		move_label.no_depth_test = true
		var font: Font = load("res://assets/fonts/NotoSansSC-Game.otf")
		if font != null:
			move_label.font = font
		add_child(move_label)
	move_label.global_position = boss.global_position + Vector3(0, _move_label_height(), 0)
	if banner_label != null:
		banner_label.visible = false
		banner_timer = 0.0
	move_label.text = text
	move_label.modulate = color
	move_label.visible = true
	move_label_timer = 1.1

func banner(text: String, color: Color) -> void:
	if move_label != null:
		move_label.visible = false
		move_label_timer = 0.0
	banner_label.text = text
	banner_label.modulate = color
	banner_label.visible = true
	banner_timer = 1.1

# ---------- UI ----------

func _label(text: String, size: int, color: Color = Color.WHITE) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	l.add_theme_constant_override("outline_size", 4)
	return l


func _lock_bar_size(b: Control, size: Vector2) -> void:
	b.custom_minimum_size = size
	b.offset_right = b.offset_left + size.x
	b.offset_bottom = b.offset_top + size.y

func _bar(size: Vector2, color: Color) -> ProgressBar:
	var b := ProgressBar.new()
	b.custom_minimum_size = size
	b.size = size
	b.show_percentage = false
	b.max_value = 100
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.04, 0.04, 0.06, 0.82)
	bg.border_color = Color(0.02, 0.02, 0.03, 0.9)
	bg.set_border_width_all(1)
	var fg := StyleBoxFlat.new()
	fg.bg_color = color
	bg.set_content_margin_all(0)
	fg.set_content_margin_all(0)
	b.add_theme_stylebox_override("background", bg)
	b.add_theme_stylebox_override("fill", fg)
	# ProgressBar 默认会按字体高度撑开，细条必须把字体高度压掉。
	b.add_theme_font_size_override("font_size", 1)
	b.custom_minimum_size = size
	b.size = size
	return b

func _build_ui() -> void:
	ui = CanvasLayer.new()
	add_child(ui)

	hud = Control.new()
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(hud)

	# Boss：屏幕上方居中，细血条；打断条紧贴其下。
	var boss_name := _label("Boss", 14, Color(0.92, 0.9, 0.88))
	boss_name.set_anchors_preset(Control.PRESET_CENTER_TOP)
	# 标签放在血条左侧，右边缘与血条左端留 10px 间距，避免压住血条。
	boss_name.position = Vector2(-286, 13)
	boss_name.size = Vector2(46, 20)
	boss_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hud.add_child(boss_name)
	boss_bar = _bar(Vector2(460, 8), Color(0.72, 0.18, 0.22))
	boss_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	boss_bar.position = Vector2(-230, 20)
	hud.add_child(boss_bar)

	interrupt_label = _label("打断", 12, Color(0.86, 0.74, 1.0))
	interrupt_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	# 与 Boss 标签同样的对齐方式：贴在打断条左侧，留同样间距。
	interrupt_label.position = Vector2(-206, 29)
	interrupt_label.size = Vector2(46, 16)
	interrupt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hud.add_child(interrupt_label)
	interrupt_bar = _bar(Vector2(300, 4), Color(0.68, 0.42, 0.95))
	interrupt_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	interrupt_bar.position = Vector2(-150, 36)
	hud.add_child(interrupt_bar)

	status_label = _label("", 14, Color(1.0, 0.38, 0.32))
	status_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	status_label.position = Vector2(238, 14)
	status_label.size = Vector2(160, 20)
	hud.add_child(status_label)

	window_label = _label("", 16, Color(1.0, 0.82, 0.38))
	window_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	window_label.position = Vector2(-160, 46)
	window_label.size = Vector2(320, 22)
	window_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud.add_child(window_label)

	banner_label = _label("", 28)
	banner_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	banner_label.position = Vector2(-280, 74)
	banner_label.size = Vector2(560, 40)
	banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_label.visible = false
	hud.add_child(banner_label)

	# 玩家：左下角细状态条。
	var hp_name := _label("生命", 13, Color(0.92, 0.9, 0.88))
	hp_name.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hp_name.position = Vector2(28, -86)
	hud.add_child(hp_name)
	hp_bar = _bar(Vector2(210, 8), Color(0.78, 0.2, 0.22))
	hp_bar.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hp_bar.position = Vector2(68, -82)
	hud.add_child(hp_bar)

	var st_name := _label("精力", 13, Color(0.92, 0.9, 0.88))
	st_name.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	st_name.position = Vector2(28, -68)
	hud.add_child(st_name)
	st_bar = _bar(Vector2(168, 6), Color(0.38, 0.78, 0.4))
	st_bar.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	st_bar.position = Vector2(68, -64)
	hud.add_child(st_bar)

	exhausted_label = _label("力竭", 13, Color(1.0, 0.42, 0.32))
	exhausted_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	exhausted_label.position = Vector2(244, -70)
	exhausted_label.visible = false
	hud.add_child(exhausted_label)

	# 小闪避冷却对照条：单独一行，满条可闪，闪避/收招中回填。
	dodge_bar_label = _label("闪避", 12, Color(0.75, 0.88, 1.0))
	dodge_bar_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	dodge_bar_label.position = Vector2(28, -26)
	hud.add_child(dodge_bar_label)
	dodge_bar = _bar(Vector2(96, 5), Color(0.45, 0.78, 1.0))
	dodge_bar.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	dodge_bar.position = Vector2(68, -22)
	dodge_bar.max_value = 1.0
	dodge_bar.value = 1.0
	hud.add_child(dodge_bar)

	potion_label = _label("药水 ×3", 13)
	potion_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	potion_label.position = Vector2(28, -46)
	hud.add_child(potion_label)

	var mark_name := _label("印记", 13)
	mark_name.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	mark_name.position = Vector2(108, -46)
	hud.add_child(mark_name)
	for i in range(3):
		var r := ColorRect.new()
		r.size = Vector2(12, 12)
		r.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		r.position = Vector2(146 + i * 18, -42)
		r.color = Color(0.12, 0.12, 0.15, 0.88)
		hud.add_child(r)
		mark_rects.append(r)

	break_label = _label("破防技就绪（F / Y）", 13, Color(1.0, 0.85, 0.35))
	break_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	break_label.position = Vector2(206, -48)
	break_label.visible = false
	hud.add_child(break_label)

	hint_label = _label("WASD 移动 · 左键 攻击 · 右键 防御 · 空格 闪避/按住疾奔\nF 破防技 · R 喝药 · M 静音", 13, Color(0.92, 0.92, 0.92, 0.62))
	hint_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	hint_label.position = Vector2(-560, -58)
	hint_label.size = Vector2(536, 42)
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hud.add_child(hint_label)

	_lock_bar_size(boss_bar, Vector2(460, 8))
	_lock_bar_size(interrupt_bar, Vector2(300, 4))
	_lock_bar_size(hp_bar, Vector2(210, 8))
	_lock_bar_size(st_bar, Vector2(168, 6))
	_lock_bar_size(dodge_bar, Vector2(96, 5))

	# 开始界面
	title_panel = Control.new()
	title_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui.add_child(title_panel)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.05, 0.07, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	title_panel.add_child(dim)
	var title := _label("战斗向微型原型 v0.5", 44)
	title.set_anchors_preset(Control.PRESET_CENTER_TOP)
	title.position = Vector2(-230, 70)
	title_panel.add_child(title)
	var controls := _label("看清 Boss 的出招信号，用对应方式应对，攒满 3 个印记后释放破防技，进入输出窗口。

操作
移动：WASD / 左摇杆
轻攻击（三段连招）：鼠标左键 / RB
防御（按下瞬间为精准防御，按住为普通防御）：鼠标右键 / LB
闪避（按住接疾奔）：空格 / B
破防技：F / Y
喝药：R / X

招式提示
橙色：慢刀，不能防御，只能完美闪避
黄色：快刀，连续精准防御或连续闪避
紫色：蓄力，冲上去连续攻击打断
青色：Boss 主动后撤，随后蓄力

按 Enter / 空格 / 手柄 A 开始", 20)
	controls.set_anchors_preset(Control.PRESET_CENTER_TOP)
	controls.position = Vector2(-420, 140)
	title_panel.add_child(controls)
	var start_btn := Button.new()
	start_btn.text = "开始战斗"
	start_btn.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	start_btn.position = Vector2(330, -120)
	start_btn.size = Vector2(160, 44)
	start_btn.pressed.connect(_begin)
	title_panel.add_child(start_btn)

	end_panel = Control.new()
	end_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	end_panel.visible = false
	ui.add_child(end_panel)
	var dim2 := ColorRect.new()
	dim2.color = Color(0.05, 0.05, 0.07, 0.6)
	dim2.set_anchors_preset(Control.PRESET_FULL_RECT)
	end_panel.add_child(dim2)
	end_label = _label("", 32)
	end_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	end_label.set_anchors_preset(Control.PRESET_CENTER)
	end_label.position = Vector2(-260, -80)
	end_label.size = Vector2(520, 160)
	end_panel.add_child(end_label)
	var restart := Button.new()
	restart.text = "重新开始"
	restart.set_anchors_preset(Control.PRESET_CENTER)
	restart.position = Vector2(-80, 100)
	restart.size = Vector2(160, 44)
	restart.pressed.connect(start_fight)
	end_panel.add_child(restart)

func _update_hud() -> void:
	if player == null or boss == null:
		return
	hp_bar.max_value = player.max_hp()
	hp_bar.value = player.hp
	st_bar.max_value = player.max_stamina()
	st_bar.value = player.stamina
	exhausted_label.visible = player.exhausted
	if dodge_bar != null:
		var ready: float = player.dodge_ready_ratio()
		dodge_bar.max_value = 1.0
		dodge_bar.value = ready
		var locked: bool = player.dodge_locked()
		# 满条=可闪；闪避/收招中条在回填。颜色只做对照，不改判定。
		if locked:
			dodge_bar.modulate = Color(0.7, 0.82, 1.0)
		elif ready >= 0.999:
			dodge_bar.modulate = Color(1, 1, 1)
		else:
			dodge_bar.modulate = Color(0.85, 0.7, 0.55)
		if dodge_bar_label != null:
			dodge_bar_label.modulate = Color(0.75, 0.88, 1.0) if ready >= 0.999 and not locked else Color(0.6, 0.65, 0.7)
	potion_label.text = "药水 ×%d" % player.potions
	for i in range(mark_rects.size()):
		mark_rects[i].color = Color(1.0, 0.82, 0.25) if i < marks else Color(0.15, 0.15, 0.18, 0.85)
	break_label.visible = marks_full() and not output_window
	boss_bar.max_value = boss.max_hp()
	boss_bar.value = boss.hp
	var charging: bool = boss.is_charging()
	interrupt_bar.visible = charging
	interrupt_label.visible = charging
	if charging:
		var c: Dictionary = ConfigDB.b("charge", {})
		interrupt_bar.max_value = float(c.get("interruptMax", 100))
		interrupt_bar.value = boss.interrupt
	var st := ""
	if boss.is_berserk():
		st = "狂暴（剩 %d 招）" % boss.berserk_left
	status_label.text = st
	if output_window:
		window_label.text = "输出窗口 %.1f 秒" % maxf(output_timer, 0.0)
	else:
		window_label.text = ""
