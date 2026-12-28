extends Node3D
## 战斗原型主场景：白模竞技场、锁定镜头、HUD、流程与核心循环判定。

const PlayerScript = preload("res://scripts/player.gd")
const BossScript = preload("res://scripts/boss.gd")

enum Phase { TITLE, PLAY, WIN, LOSE }

var phase: int = Phase.TITLE
var player: CharacterBody3D
var boss: CharacterBody3D
var camera: Camera3D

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

	# 地面圆环，帮助判断距离
	for ring_r in [3.6, 7.5]:
		var ring := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = ring_r - 0.06
		torus.outer_radius = ring_r + 0.06
		ring.mesh = torus
		var rm := StandardMaterial3D.new()
		rm.albedo_color = Color(0.55, 0.55, 0.58)
		ring.material_override = rm
		ring.position.y = 0.02
		add_child(ring)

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
	var side := dir.cross(Vector3.UP).normalized()
	var target := player.global_position - dir * dist + side * float(ConfigDB.a("cameraSideOffset", 1.6)) + Vector3(0, height, 0)
	var smooth := float(ConfigDB.a("cameraSmooth", 8))
	camera.global_position = camera.global_position.lerp(target, clampf(smooth * delta, 0.0, 1.0))
	var look := boss.global_position.lerp(player.global_position, 0.25) + Vector3(0, float(ConfigDB.a("cameraLookHeight", 1.4)), 0)
	camera.look_at(look, Vector3.UP)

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
		return
	boss.take_damage(damage)
	if output_window:
		damage_window += damage
	else:
		damage_normal += damage
	Sfx.play("hit")
	popup("-%d" % int(round(damage)), Color(1, 1, 1) if not output_window else Color(1.0, 0.8, 0.3), boss.global_position + Vector3(0, 3.0, 0))

func on_break_started() -> void:
	banner("破防技！", Color(1.0, 0.8, 0.25))

func on_break_arrived() -> void:
	if not marks_full() or output_window:
		return
	boss.interrupt_by_break()
	player.refill_stamina()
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
	return 2.15 * float(ConfigDB.b("scale", 1.7)) + 1.15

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

func _bar(size: Vector2, color: Color) -> ProgressBar:
	var b := ProgressBar.new()
	b.custom_minimum_size = size
	b.size = size
	b.show_percentage = false
	b.max_value = 100
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.08, 0.08, 0.1, 0.75)
	var fg := StyleBoxFlat.new()
	fg.bg_color = color
	b.add_theme_stylebox_override("background", bg)
	b.add_theme_stylebox_override("fill", fg)
	return b

func _build_ui() -> void:
	ui = CanvasLayer.new()
	add_child(ui)

	hud = Control.new()
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(hud)

	var hp_name := _label("生命", 18)
	hp_name.position = Vector2(24, 18)
	hud.add_child(hp_name)
	hp_bar = _bar(Vector2(320, 22), Color(0.8, 0.2, 0.22))
	hp_bar.position = Vector2(80, 20)
	hud.add_child(hp_bar)

	var st_name := _label("精力", 18)
	st_name.position = Vector2(24, 48)
	hud.add_child(st_name)
	st_bar = _bar(Vector2(260, 16), Color(0.35, 0.8, 0.35))
	st_bar.position = Vector2(80, 50)
	hud.add_child(st_bar)

	exhausted_label = _label("力竭", 18, Color(1.0, 0.4, 0.3))
	exhausted_label.position = Vector2(350, 46)
	exhausted_label.visible = false
	hud.add_child(exhausted_label)

	potion_label = _label("药水 ×3", 18)
	potion_label.position = Vector2(24, 76)
	hud.add_child(potion_label)

	var mark_name := _label("印记", 18)
	mark_name.position = Vector2(24, 106)
	hud.add_child(mark_name)
	for i in range(3):
		var r := ColorRect.new()
		r.size = Vector2(26, 26)
		r.position = Vector2(80 + i * 34, 104)
		r.color = Color(0.15, 0.15, 0.18, 0.85)
		hud.add_child(r)
		mark_rects.append(r)

	break_label = _label("破防技就绪（F / Y）", 18, Color(1.0, 0.85, 0.3))
	break_label.position = Vector2(190, 106)
	break_label.visible = false
	hud.add_child(break_label)

	boss_bar = _bar(Vector2(520, 20), Color(0.65, 0.2, 0.55))
	boss_bar.position = Vector2(700, 22)
	hud.add_child(boss_bar)
	var boss_name := _label("Boss", 18)
	boss_name.position = Vector2(648, 18)
	hud.add_child(boss_name)

	status_label = _label("", 20, Color(1.0, 0.35, 0.3))
	status_label.position = Vector2(700, 48)
	hud.add_child(status_label)

	interrupt_label = _label("打断条", 16, Color(0.85, 0.7, 1.0))
	interrupt_label.position = Vector2(700, 76)
	hud.add_child(interrupt_label)
	interrupt_bar = _bar(Vector2(240, 14), Color(0.7, 0.45, 1.0))
	interrupt_bar.position = Vector2(760, 80)
	hud.add_child(interrupt_bar)

	window_label = _label("", 22, Color(1.0, 0.8, 0.3))
	window_label.position = Vector2(700, 104)
	hud.add_child(window_label)

	banner_label = _label("", 36)
	banner_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	banner_label.position = Vector2(-280, 52)
	banner_label.size = Vector2(560, 48)
	banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_label.visible = false
	hud.add_child(banner_label)

	hint_label = _label("WASD 移动 · 左键 攻击 · 右键 防御 · 空格 闪避/按住疾奔 · F 破防技 · R 喝药 · M 静音", 15, Color(0.9, 0.9, 0.9))
	hint_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hint_label.position = Vector2(24, -36)
	hud.add_child(hint_label)

	# 开始界面
	title_panel = Control.new()
	title_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui.add_child(title_panel)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.05, 0.07, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	title_panel.add_child(dim)
	var title := _label("战斗向微型原型 v0.1", 44)
	title.set_anchors_preset(Control.PRESET_CENTER_TOP)
	title.position = Vector2(-230, 70)
	title_panel.add_child(title)
	var controls := _label("看清 Boss 的出招信号，用对应方式应对，攒满 3 个印记后释放破防技，进入输出窗口。\n\n操作\n移动：WASD / 左摇杆\n轻攻击（三段连招）：鼠标左键 / RB\n防御（按下瞬间为精准防御，按住为普通防御）：鼠标右键 / LB\n闪避（按住接疾奔）：空格 / B\n破防技：F / Y\n喝药：R / X\n\n招式提示\n橙色：慢刀，不能防御，只能完美闪避\n黄色：快刀，连续精准防御或连续闪避\n紫色：蓄力，冲上去连续攻击打断\n青色：Boss 主动后撤，随后蓄力\n\n按 Enter / 空格 / 手柄 A 开始", 20)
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
