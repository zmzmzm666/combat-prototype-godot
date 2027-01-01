extends Node3D
## 战斗原型主场景：白模竞技场、锁定镜头、HUD、流程与核心循环判定。

const PlayerScript = preload("res://scripts/player.gd")
const BossScript = preload("res://scripts/boss.gd")
const WeaponTrailScript = preload("res://scripts/core/weapon_trail.gd")

enum Phase { TITLE, PLAY, WIN, LOSE }

var phase: int = Phase.TITLE
var player: CharacterBody3D
var boss: CharacterBody3D
var camera: Camera3D
var cam_dir: Vector3 = Vector3.FORWARD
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
var hp_trail: ProgressBar
var hp_trail_val: float = 100.0
var hp_trail_hold: float = 0.0
var st_bar: ProgressBar
var st_fill_style: StyleBoxFlat
var boss_bar: ProgressBar
var boss_hp_trail: ProgressBar
var boss_trail_val: float = 1500.0
var boss_trail_hold: float = 0.0
var interrupt_bar: ProgressBar
var interrupt_label: Label
var potion_label: Label
var mark_rects: Array[ColorRect] = []
var mark_frames: Array[ColorRect] = []
var status_label: Label
var banner_label: Label
var move_label: Label3D
var move_label_timer: float = 0.0
var banner_timer: float = 0.0
var hint_label: Label
var break_label: Label
var window_label: Label
var window_bar: ProgressBar
var exhausted_label: Label
var dodge_bar: ProgressBar
var dodge_bar_label: Label
var hud_time: float = 0.0
var dist_ring_root: Node3D
var dist_ring_close: MeshInstance3D
var dist_ring_far: MeshInstance3D
var dist_label_close: Label3D
var dist_label_far: Label3D
var player_trail: MeshInstance3D
var boss_trail: MeshInstance3D
var boss_aura_ring: MeshInstance3D
var boss_aura_mat: StandardMaterial3D
var cam_air_blend: float = 0.0
var cam_dist_current: float = 5.2

# 慢刀高跳落点范围提示（无文字）
var slow_telegraph_root: Node3D
var slow_telegraph_outer: MeshInstance3D
var slow_telegraph_inner: MeshInstance3D
var slow_telegraph_fill: MeshInstance3D
var slow_telegraph_outer_mat: StandardMaterial3D
var slow_telegraph_inner_mat: StandardMaterial3D
var slow_telegraph_fill_mat: StandardMaterial3D
var slow_telegraph_fade: float = 0.0

# 4 步暂停式新手教学
const TUTORIAL_SAVE_PATH := "user://tutorial_done.cfg"
enum TutStep { NONE, STEP1_FAST, STEP2_SLOW, STEP3_CHARGE, STEP4_BREAK, DONE }
var tutorial_active: bool = false
var tutorial_paused: bool = false
var tutorial_step: int = TutStep.NONE
var tutorial_substate: String = ""
var tutorial_timer: float = 0.0
var tutorial_required_action: String = ""
var tutorial_panel: Control
var tutorial_step_label: Label
var tutorial_body_label: Label
var tutorial_key_label: Label
var replay_tutorial_btn: Button

func _ready() -> void:
	process_priority = 5
	_build_world()
	_build_ui()
	_show_title()
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a == "--autostart":
			_begin()
		elif a == "--tutorial":
			_begin_tutorial()

func is_playing() -> bool:
	return phase == Phase.PLAY and not tutorial_paused

func marks_full() -> bool:
	return marks >= int(ConfigDB.a("marksRequired", 3))

func _make_slate_floor_texture() -> ImageTexture:
	# 程序化 512x512 深灰石板纹理：砖缝网格 + 微弱石块明暗层次 + 细微颗粒，绝不反白刺眼。
	var sz := 512
	var img := Image.create(sz, sz, false, Image.FORMAT_RGB8)
	var tile := 64
	for y in range(sz):
		var ty := y / tile
		var ly := y % tile
		# 奇偶行交错铺砖（错缝石板）
		var x_shift := (tile / 2) if (ty % 2 == 1) else 0
		for x in range(sz):
			var sx := (x + x_shift) % sz
			var tx := sx / tile
			var lx := sx % tile
			var h := ((tx * 73856093) ^ (ty * 19349663)) & 255
			var tone := 0.165 + (float(h) / 255.0 - 0.5) * 0.042
			var n := (((x * 374761393) ^ (y * 668265263)) >> 4) & 31
			tone += (float(n) / 31.0 - 0.5) * 0.014
			# 石板边缘倒角微亮与砖缝加深
			if lx <= 1 or ly <= 1:
				tone *= 0.62
			elif lx == 2 or ly == 2:
				tone *= 1.07
			# 每 4 块石板加一条略醒目的大区块石缝，增强移动参照
			if (y % 256) <= 2 or (x % 256) <= 2:
				tone *= 0.72
			img.set_pixel(x, y, Color(tone * 0.94, tone * 1.0, tone * 1.09))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

func _build_world() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.09, 0.11, 0.15)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.56, 0.63, 0.76)
	e.ambient_light_energy = 0.55
	# 柔和远景深度雾：22m 以内完全清晰，不糊角色，只拉出远景空间纵深。
	e.fog_enabled = true
	e.fog_mode = Environment.FOG_MODE_DEPTH
	e.fog_light_color = Color(0.10, 0.12, 0.17)
	e.fog_density = 0.65
	e.fog_depth_begin = 22.0
	e.fog_depth_end = 56.0
	env.environment = e
	add_child(env)

	# 暖色主方向光（带收紧阴影）+ 冷色背向轮廓补光（无投影开销），拉出角色立体剪影。
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, 32, 0)
	sun.light_color = Color(1.0, 0.93, 0.84)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 45.0
	sun.shadow_bias = 0.03
	add_child(sun)

	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-26, -142, 0)
	rim.light_color = Color(0.56, 0.74, 1.0)
	rim.light_energy = 0.55
	rim.shadow_enabled = false
	add_child(rim)

	var radius := float(ConfigDB.a("radius", 15))
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var floor_mesh := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius + 16.0
	cyl.bottom_radius = radius + 16.0
	cyl.height = 0.4
	cyl.radial_segments = 64
	floor_mesh.mesh = cyl
	var fm := StandardMaterial3D.new()
	fm.albedo_texture = _make_slate_floor_texture()
	fm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	fm.uv1_triplanar = true
	fm.uv1_scale = Vector3(0.14, 0.14, 0.14)
	fm.roughness = 0.88
	fm.metallic = 0.04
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
	dist_ring_root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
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

	_add_floor_guides(radius)
	_add_reference_props(radius)

	# 边界改成低矮提示桩，保留碰撞，去掉高碗状围墙。
	var segments := 32
	for i in range(segments):
		var ang := TAU * float(i) / float(segments)
		var wall := StaticBody3D.new()
		wall.collision_layer = 1
		var wm := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(TAU * radius / segments + 0.2, 0.28, 0.35)
		wm.mesh = box
		var wmat := StandardMaterial3D.new()
		wmat.albedo_color = Color(0.28, 0.32, 0.36)
		wm.material_override = wmat
		wall.add_child(wm)
		var ws := CollisionShape3D.new()
		var bs := BoxShape3D.new()
		bs.size = box.size
		ws.shape = bs
		wall.add_child(ws)
		wall.position = Vector3(sin(ang) * (radius + 0.2), 0.14, cos(ang) * (radius + 0.2))
		wall.rotation.y = ang
		add_child(wall)

	boss = BossScript.new()
	add_child(boss)
	boss.setup(self)
	player = PlayerScript.new()
	add_child(player)
	player.setup(self)
	_build_slow_telegraph()
	_reset_positions()

	player_trail = WeaponTrailScript.new()
	player_trail.name = "PlayerTrail"
	add_child(player_trail)
	boss_trail = WeaponTrailScript.new()
	boss_trail.name = "BossTrail"
	add_child(boss_trail)

	# 复用单个脚下状态光环节点（蓄力紫/狂暴红/输出金蓝），零节点泄漏。
	boss_aura_ring = MeshInstance3D.new()
	boss_aura_ring.name = "BossAuraRing"
	boss_aura_ring.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var atorus := TorusMesh.new()
	atorus.inner_radius = 1.28
	atorus.outer_radius = 1.52
	boss_aura_ring.mesh = atorus
	boss_aura_mat = _unshaded(Color(0.7, 0.35, 1.0), 0.72)
	boss_aura_ring.material_override = boss_aura_mat
	boss_aura_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	boss_aura_ring.visible = false
	add_child(boss_aura_ring)

	camera = Camera3D.new()
	camera.fov = 60
	camera.current = true
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(camera)
	_update_camera(1.0, true)



func _add_floor_guides(radius: float) -> void:
	# 场地中心同心圆刻度 + 十字基准轴 + 清晰石板网格，强化双方相对位移参照。
	var grid_mat := StandardMaterial3D.new()
	grid_mat.albedo_color = Color(0.32, 0.36, 0.42)
	grid_mat.roughness = 0.95
	var axis_mat := StandardMaterial3D.new()
	axis_mat.albedo_color = Color(0.30, 0.34, 0.40)
	axis_mat.roughness = 0.92
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = Color(0.28, 0.32, 0.38)
	ring_mat.roughness = 0.92
	var rim_mat := StandardMaterial3D.new()
	rim_mat.albedo_color = Color(0.62, 0.50, 0.34)
	rim_mat.roughness = 0.85

	var step := 4.0
	var n := int((radius * 2.0 - 1.0) / step)
	for i in range(-n, n + 1):
		var offset := float(i) * step
		if absf(offset) > radius - 0.8:
			continue
		var is_axis := (i == 0)
		var half := sqrt(maxf(radius * radius - offset * offset, 0.0))
		var w := 0.11 if is_axis else 0.05
		var m_use := axis_mat if is_axis else grid_mat
		var a := MeshInstance3D.new()
		var ba := BoxMesh.new()
		ba.size = Vector3(w, 0.014, half * 2.0)
		a.mesh = ba
		a.material_override = m_use
		a.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		a.position = Vector3(offset, 0.009, 0)
		add_child(a)
		var b := MeshInstance3D.new()
		var bb := BoxMesh.new()
		bb.size = Vector3(half * 2.0, 0.014, w)
		b.mesh = bb
		b.material_override = m_use
		b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		b.position = Vector3(0, 0.010, offset)
		add_child(b)

	# 同心圆刻度（5m / 10m / 15m / 19.6m 边界微亮铜线）
	var radii := [5.0, 10.0, 15.0, radius - 0.35]
	for idx in range(radii.size()):
		var rr: float = radii[idx]
		if rr >= radius:
			continue
		var ring := MeshInstance3D.new()
		var tm := TorusMesh.new()
		var thick := 0.075 if idx == radii.size() - 1 else 0.05
		tm.inner_radius = maxf(rr - thick, 0.1)
		tm.outer_radius = rr + thick
		tm.rings = 64
		ring.mesh = tm
		ring.material_override = rim_mat if idx == radii.size() - 1 else ring_mat
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ring.scale = Vector3(1.0, 0.18, 1.0)
		ring.position.y = 0.012
		add_child(ring)

func _add_reference_props(radius: float) -> void:
	# 分层石柱参照物（底座 + 柱身 + 青铜顶环），增强空间纵深与视差。
	var spots := [
		Vector3(radius * 0.62, 0, radius * 0.28),
		Vector3(-radius * 0.55, 0, radius * 0.42),
		Vector3(radius * 0.18, 0, -radius * 0.68),
		Vector3(-radius * 0.48, 0, -radius * 0.52),
	]
	var stone_mat := StandardMaterial3D.new()
	stone_mat.albedo_color = Color(0.28, 0.30, 0.34)
	stone_mat.roughness = 0.88
	var plinth_mat := StandardMaterial3D.new()
	plinth_mat.albedo_color = Color(0.22, 0.24, 0.28)
	plinth_mat.roughness = 0.92
	var bronze_mat := StandardMaterial3D.new()
	bronze_mat.albedo_color = Color(0.56, 0.44, 0.28)
	bronze_mat.roughness = 0.55
	bronze_mat.metallic = 0.35

	for i in range(spots.size()):
		var h := 2.3 + float(i % 3) * 0.45
		var base := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(1.15, 0.32, 1.15)
		base.mesh = bm
		base.material_override = plinth_mat
		base.position = spots[i] + Vector3(0, 0.16, 0)
		add_child(base)

		var pillar := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.34
		cyl.bottom_radius = 0.42
		cyl.height = h
		pillar.mesh = cyl
		pillar.material_override = stone_mat
		pillar.position = spots[i] + Vector3(0, 0.32 + h * 0.5, 0)
		add_child(pillar)

		var cap := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.44
		cm.bottom_radius = 0.38
		cm.height = 0.18
		cap.mesh = cm
		cap.material_override = bronze_mat
		cap.position = spots[i] + Vector3(0, 0.32 + h + 0.09, 0)
		add_child(cap)

	# 边界低矮石桩 + 微暖铜环，清晰标出边界而不遮挡视线。
	var glow_mat := StandardMaterial3D.new()
	glow_mat.albedo_color = Color(0.85, 0.62, 0.34)
	glow_mat.emission_enabled = true
	glow_mat.emission = Color(0.75, 0.50, 0.22)
	glow_mat.emission_energy_multiplier = 0.65
	for i in range(12):
		var ang := TAU * float(i) / 12.0 + 0.15
		var ppos := Vector3(sin(ang) * (radius + 0.2), 0.0, cos(ang) * (radius + 0.2))
		var post := MeshInstance3D.new()
		var pc := CylinderMesh.new()
		pc.top_radius = 0.15
		pc.bottom_radius = 0.20
		pc.height = 1.05
		post.mesh = pc
		post.material_override = stone_mat
		post.position = ppos + Vector3(0, 0.525, 0)
		add_child(post)
		var band := MeshInstance3D.new()
		var bc := CylinderMesh.new()
		bc.top_radius = 0.165
		bc.bottom_radius = 0.165
		bc.height = 0.09
		band.mesh = bc
		band.material_override = glow_mat
		band.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		band.position = ppos + Vector3(0, 0.88, 0)
		add_child(band)

func _make_distance_ring(radius: float, color: Color) -> MeshInstance3D:
	# 纤细半透明战术地纹光环：外主细环 + 极淡内伴环 + 8 处方位刻度，退居辅助层不压石板与剪影。
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = maxf(radius - 0.022, 0.05)
	torus.outer_radius = radius + 0.022
	torus.rings = 64
	torus.ring_segments = 8
	ring.mesh = torus
	var is_close := radius < 5.0
	var alpha := 0.46 if is_close else 0.38
	var rm := StandardMaterial3D.new()
	rm.albedo_color = Color(color.r, color.g, color.b, alpha)
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.render_priority = -2
	ring.material_override = rm
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.scale = Vector3(1.0, 0.22, 1.0)
	ring.position.y = 0.018

	var inner_mi := MeshInstance3D.new()
	var inner_t := TorusMesh.new()
	var ir := maxf(radius - 0.14, 0.08)
	inner_t.inner_radius = maxf(ir - 0.008, 0.04)
	inner_t.outer_radius = ir + 0.008
	inner_t.rings = 64
	inner_t.ring_segments = 6
	inner_mi.mesh = inner_t
	var irm := StandardMaterial3D.new()
	irm.albedo_color = Color(color.r, color.g, color.b, alpha * 0.42)
	irm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	irm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	irm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	irm.render_priority = -2
	inner_mi.material_override = irm
	inner_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.add_child(inner_mi)

	var ticks := MeshInstance3D.new()
	var tick_imm := ImmediateMesh.new()
	var tick_mat := StandardMaterial3D.new()
	tick_mat.albedo_color = Color(color.r, color.g, color.b, alpha * 0.78)
	tick_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	tick_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	tick_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tick_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	tick_mat.render_priority = -2
	tick_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLES, tick_mat)
	var tick_len := 0.20 if is_close else 0.28
	var tick_hw := 0.024
	for i in range(8):
		var ang := float(i) * TAU / 8.0
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var side := Vector3(-sin(ang), 0.0, cos(ang)) * tick_hw
		var p_in := dir * (radius - tick_len * 0.45)
		var p_out := dir * (radius + tick_len * 0.55)
		tick_imm.surface_add_vertex(p_in - side)
		tick_imm.surface_add_vertex(p_out - side)
		tick_imm.surface_add_vertex(p_out + side)
		tick_imm.surface_add_vertex(p_in - side)
		tick_imm.surface_add_vertex(p_out + side)
		tick_imm.surface_add_vertex(p_in + side)
	tick_imm.surface_end()
	ticks.mesh = tick_imm
	ticks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.add_child(ticks)
	return ring

func _make_ring_label(text: String, color: Color) -> Label3D:
	var lb := Label3D.new()
	lb.text = text
	lb.font_size = 38
	lb.modulate = Color(color.r, color.g, color.b, 0.82)
	lb.outline_modulate = Color(0, 0, 0, 0.72)
	lb.outline_size = 5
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
	var bpos: Vector3 = boss.get_global_transform_interpolated().origin
	dist_ring_root.global_position = Vector3(bpos.x, 0.0, bpos.z)

func _reset_positions() -> void:
	var d := float(ConfigDB.a("startPlayerBossDistance", 6))
	boss.global_position = Vector3(0, 0, -d * 0.5)
	player.global_position = Vector3(0, 0, d * 0.5)
	boss.rotation.y = 0.0
	player.rotation.y = 0.0
	boss.reset_physics_interpolation()
	player.reset_physics_interpolation()
	if camera != null:
		_update_camera(1.0, true)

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
	hud_time += delta
	_update_camera(delta)
	_update_distance_rings()
	_update_weapon_trails(delta)
	_update_boss_aura(delta)
	_update_slow_telegraph(delta)
	if tutorial_paused and tutorial_required_action != "":
		if Input.is_action_just_pressed(tutorial_required_action) or (player != null and player.consume_script_press(tutorial_required_action)):
			_resume_tutorial_with_action()
	if banner_timer > 0.0:
		banner_timer -= delta
		if banner_timer <= 0.0:
			banner_label.visible = false
	if move_label_timer > 0.0:
		move_label_timer -= delta
		if move_label_timer <= 0.0 and move_label != null:
			move_label.visible = false
	if move_label != null and move_label.visible and boss != null:
		move_label.global_position = boss.get_global_transform_interpolated().origin + Vector3(0, _move_label_height(), 0)
	_update_hud(delta)

func _update_weapon_trails(delta: float) -> void:
	if player_trail != null and player != null and player.view != null:
		var ps: Dictionary = player.slash_trail_state()
		var pts: PackedVector3Array = player.view.get_prop_world_points("sword", Vector3(0.0, 0.22, 0.0), Vector3(0.0, 1.40, 0.0))
		if pts.size() == 2:
			var tip_col := Color(0.88, 0.95, 1.0, 0.70)
			var root_col := Color(0.62, 0.78, 0.98, 0.22)
			var life := 0.18
			if bool(ps.get("break", false)):
				tip_col = Color(1.0, 0.92, 0.48, 0.90)
				root_col = Color(1.0, 0.76, 0.26, 0.38)
				life = 0.24
			elif bool(ps.get("heavy", false)):
				tip_col = Color(1.0, 0.94, 0.72, 0.86)
				root_col = Color(0.86, 0.93, 1.0, 0.36)
				life = 0.23
			player_trail.update_trail(pts[0], pts[1], bool(ps.get("active", false)) and is_playing(), delta, tip_col, root_col, life, player.view.freeze_left > 0.0)
		else:
			player_trail.clear()
	if boss_trail != null and boss != null and boss.view != null:
		var bs: Dictionary = boss.slash_trail_state()
		var bpts: PackedVector3Array = boss.view.get_prop_world_points("boss_sword", Vector3(0.0, 0.22, 0.0), Vector3(0.0, 1.40, 0.0))
		if bpts.size() == 2:
			var kind := str(bs.get("kind", ""))
			var tip_col := Color(1.0, 0.90, 0.72, 0.72)
			var root_col := Color(0.95, 0.65, 0.30, 0.22)
			var life := 0.18
			if kind == "slow":
				tip_col = Color(1.0, 0.40, 0.14, 0.90)
				root_col = Color(0.78, 0.12, 0.06, 0.38)
				life = 0.25
			boss_trail.update_trail(bpts[0], bpts[1], bool(bs.get("active", false)) and is_playing(), delta, tip_col, root_col, life, boss.view.freeze_left > 0.0)
		else:
			boss_trail.clear()

func _update_boss_aura(_delta: float) -> void:
	if boss_aura_ring == null or boss == null:
		return
	var bpos: Vector3 = boss.get_global_transform_interpolated().origin
	boss_aura_ring.global_position = Vector3(bpos.x, 0.05, bpos.z)
	if boss.state == boss.St.DEAD or not is_playing():
		boss_aura_ring.visible = false
		return
	if boss.state == boss.St.OUTPUT:
		boss_aura_ring.visible = true
		var p := 0.96 + 0.06 * sin(hud_time * 6.0)
		boss_aura_ring.scale = Vector3(p, 0.25, p)
		boss_aura_mat.albedo_color = Color(0.50, 0.80, 1.0, 0.68)
		boss_aura_mat.emission = Color(0.45, 0.78, 1.0)
	elif boss.is_charging():
		boss_aura_ring.visible = true
		var cr: float = boss.charge_interrupt_ratio()
		var freq := 10.0 + 22.0 * cr
		var jitter := (0.10 + 0.08 * cr) * sin(hud_time * freq)
		var p := lerpf(0.98, 0.76, cr) + jitter
		boss_aura_ring.scale = Vector3(p, 0.25, p)
		var alpha := clampf(lerpf(0.78, 0.22, cr) + 0.12 * sin(hud_time * (freq * 1.4)) * cr, 0.12, 0.85)
		var c := Color(0.72, 0.35, 1.0).lerp(Color(0.92, 0.82, 1.0), cr * 0.5)
		boss_aura_mat.albedo_color = Color(c.r, c.g, c.b, alpha)
		boss_aura_mat.emission = c * lerpf(1.0, 0.32, cr)
	elif boss.is_berserk():
		boss_aura_ring.visible = true
		var p := 1.0 + 0.08 * sin(hud_time * 12.0)
		boss_aura_ring.scale = Vector3(p, 0.25, p)
		boss_aura_mat.albedo_color = Color(1.0, 0.22, 0.14, 0.76)
		boss_aura_mat.emission = Color(1.0, 0.18, 0.10)
	else:
		boss_aura_ring.visible = false

func _build_slow_telegraph() -> void:
	var hit_r := float(ConfigDB.b("slow", {}).get("hitRange", 2.8))
	slow_telegraph_root = Node3D.new()
	slow_telegraph_root.visible = false
	add_child(slow_telegraph_root)

	slow_telegraph_outer = MeshInstance3D.new()
	var outer_t := TorusMesh.new()
	outer_t.inner_radius = maxf(hit_r - 0.11, 0.2)
	outer_t.outer_radius = hit_r + 0.04
	outer_t.rings = 56
	outer_t.ring_segments = 10
	slow_telegraph_outer.mesh = outer_t
	slow_telegraph_outer.scale = Vector3(1.0, 0.12, 1.0)
	slow_telegraph_outer_mat = StandardMaterial3D.new()
	slow_telegraph_outer_mat.albedo_color = Color(1.0, 0.36, 0.12, 0.90)
	slow_telegraph_outer_mat.emission_enabled = true
	slow_telegraph_outer_mat.emission = Color(1.0, 0.34, 0.10)
	slow_telegraph_outer_mat.emission_energy_multiplier = 1.6
	slow_telegraph_outer_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	slow_telegraph_outer_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	slow_telegraph_outer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	slow_telegraph_outer.material_override = slow_telegraph_outer_mat
	slow_telegraph_outer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	slow_telegraph_outer.position.y = 0.04
	slow_telegraph_root.add_child(slow_telegraph_outer)

	slow_telegraph_fill = MeshInstance3D.new()
	var fill_m := CylinderMesh.new()
	fill_m.top_radius = hit_r - 0.04
	fill_m.bottom_radius = hit_r - 0.04
	fill_m.height = 0.015
	fill_m.radial_segments = 48
	slow_telegraph_fill.mesh = fill_m
	slow_telegraph_fill_mat = StandardMaterial3D.new()
	slow_telegraph_fill_mat.albedo_color = Color(1.0, 0.24, 0.08, 0.18)
	slow_telegraph_fill_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	slow_telegraph_fill_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	slow_telegraph_fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	slow_telegraph_fill.material_override = slow_telegraph_fill_mat
	slow_telegraph_fill.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	slow_telegraph_fill.position.y = 0.025
	slow_telegraph_root.add_child(slow_telegraph_fill)

	slow_telegraph_inner = MeshInstance3D.new()
	var inner_t := TorusMesh.new()
	inner_t.inner_radius = maxf(hit_r - 0.09, 0.15)
	inner_t.outer_radius = hit_r
	inner_t.rings = 48
	inner_t.ring_segments = 8
	slow_telegraph_inner.mesh = inner_t
	slow_telegraph_inner.scale = Vector3(1.0, 0.12, 1.0)
	slow_telegraph_inner_mat = StandardMaterial3D.new()
	slow_telegraph_inner_mat.albedo_color = Color(1.0, 0.78, 0.24, 0.92)
	slow_telegraph_inner_mat.emission_enabled = true
	slow_telegraph_inner_mat.emission = Color(1.0, 0.74, 0.22)
	slow_telegraph_inner_mat.emission_energy_multiplier = 1.9
	slow_telegraph_inner_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	slow_telegraph_inner_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	slow_telegraph_inner_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	slow_telegraph_inner.material_override = slow_telegraph_inner_mat
	slow_telegraph_inner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	slow_telegraph_inner.position.y = 0.045
	slow_telegraph_root.add_child(slow_telegraph_inner)

func update_slow_telegraph_now() -> void:
	_update_slow_telegraph(0.0)

func _update_slow_telegraph(delta: float) -> void:
	if slow_telegraph_root == null or boss == null:
		return
	var active: bool = phase == Phase.PLAY and boss.slow_target_locked and (boss.state == boss.St.SLOW_WINDUP or (boss.state == boss.St.SLOW_DASH and not boss.slow_hit_done))
	if active:
		slow_telegraph_fade = 1.0
		slow_telegraph_root.visible = true
		slow_telegraph_root.global_position = Vector3(boss.slow_target_pos.x, 0.0, boss.slow_target_pos.z)
		var prog: float = boss.slow_telegraph_progress()
		# 内圈随下砸进度从外向内收缩，直观提示砸地时机。
		var s := lerpf(1.0, 0.16, prog)
		slow_telegraph_inner.scale = Vector3(s, 0.12, s)
		slow_telegraph_outer_mat.albedo_color.a = 0.90
		slow_telegraph_inner_mat.albedo_color.a = 0.92
		slow_telegraph_fill_mat.albedo_color.a = lerpf(0.14, 0.30, prog)
	elif slow_telegraph_fade > 0.0:
		slow_telegraph_fade = maxf(0.0, slow_telegraph_fade - delta * 6.5)
		slow_telegraph_outer_mat.albedo_color.a = 0.90 * slow_telegraph_fade
		slow_telegraph_inner_mat.albedo_color.a = 0.92 * slow_telegraph_fade
		slow_telegraph_fill_mat.albedo_color.a = 0.24 * slow_telegraph_fade
		if slow_telegraph_fade <= 0.01:
			slow_telegraph_root.visible = false
	else:
		slow_telegraph_root.visible = false

func _physics_process(delta: float) -> void:
	if phase != Phase.PLAY:
		return
	if tutorial_paused:
		if tutorial_required_action != "" and player != null and player.consume_script_press(tutorial_required_action):
			_resume_tutorial_with_action()
		return
	fight_time += delta
	if tutorial_active:
		_update_tutorial(delta)
	if output_window:
		output_timer -= delta
		if output_timer <= 0.0:
			_end_output_window()

func _update_camera(delta: float, snap: bool = false) -> void:
	if camera == null or player == null or boss == null:
		return
	# 使用物理插值后的渲染坐标跟随，消除 60Hz 物理步进与渲染帧率错位导致的侧移抖动发糊。
	var ppos: Vector3 = player.global_position if snap else player.get_global_transform_interpolated().origin
	var bpos: Vector3 = boss.global_position if snap else boss.get_global_transform_interpolated().origin
	var to_boss: Vector3 = bpos - ppos
	to_boss.y = 0.0
	var desired_dir := to_boss.normalized() if to_boss.length() >= 0.05 else cam_dir
	var dir_smooth := float(ConfigDB.a("cameraSideSmooth", 4.5)) * 1.4
	if snap:
		cam_dir = desired_dir
	else:
		# 水平视线方向按角度帧率无关平滑旋转，避免贴身越过 Boss 时单帧猛甩近 1 米或越肩翻转。
		var cur_yaw := atan2(cam_dir.x, cam_dir.z)
		var dst_yaw := atan2(desired_dir.x, desired_dir.z)
		var yaw_t := 1.0 - exp(-dir_smooth * delta)
		var new_yaw := lerp_angle(cur_yaw, dst_yaw, yaw_t)
		cam_dir = Vector3(sin(new_yaw), 0.0, cos(new_yaw)).normalized()
	var dir := cam_dir
	var boss_air := maxf(0.0, bpos.y)
	var air_ratio := clampf(boss_air / 5.2, 0.0, 1.0)
	var air_rate := 7.0 if air_ratio > cam_air_blend else 5.2
	cam_air_blend = air_ratio if snap else lerpf(cam_air_blend, air_ratio, 1.0 - exp(-air_rate * delta))
	var base_dist := float(ConfigDB.a("cameraDistance", 6.2))
	var dist := base_dist + 1.80 * cam_air_blend
	cam_dist_current = dist
	var height := float(ConfigDB.a("cameraHeight", 3.0)) - 0.35 * cam_air_blend
	var side := dir.cross(Vector3.UP).normalized()
	cam_side = side
	var target := ppos - dir * dist + side * float(ConfigDB.a("cameraSideOffset", 1.6)) + Vector3(0, height, 0)
	var smooth := float(ConfigDB.a("cameraSmooth", 8))
	var cam_t := 1.0 if snap else (1.0 - exp(-smooth * delta))
	camera.global_position = camera.global_position.lerp(target, cam_t)
	var bground := Vector3(bpos.x, 0.0, bpos.z)
	if boss.slow_target_locked:
		bground = bground.lerp(boss.slow_target_pos, 0.45)
	var look := bground.lerp(ppos, 0.28) + Vector3(0, float(ConfigDB.a("cameraLookHeight", 1.4)) + boss_air * 0.32, 0)
	look += side * float(ConfigDB.a("cameraLookSideOffset", 0.9)) * (1.0 - 0.25 * cam_air_blend)
	camera.look_at(look, Vector3.UP)
	_apply_shake(delta, side)

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("mute"):
		Sfx.toggle_muted()
	if tutorial_paused and tutorial_required_action != "" and event.is_action_pressed(tutorial_required_action):
		_resume_tutorial_with_action()
		get_viewport().set_input_as_handled()
		return
	if phase == Phase.TITLE and event.is_action_pressed("confirm"):
		_start_from_title()
	elif (phase == Phase.WIN or phase == Phase.LOSE) and event.is_action_pressed("confirm"):
		start_fight()

func is_tutorial_completed() -> bool:
	var cfg := ConfigFile.new()
	var err := cfg.load(TUTORIAL_SAVE_PATH)
	if err != OK:
		return false
	return bool(cfg.get_value("tutorial", "completed", false))

func set_tutorial_completed(done: bool) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("tutorial", "completed", done)
	cfg.save(TUTORIAL_SAVE_PATH)

func _start_from_title() -> void:
	if not is_tutorial_completed():
		_begin_tutorial()
	else:
		_begin()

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
	if tutorial_panel != null:
		tutorial_panel.visible = false

func _reset_combat_actors() -> void:
	player.state = player.St.MOVE
	player.hp = player.max_hp()
	player.stamina = player.max_stamina()
	player.exhausted = false
	player.potions = int(ConfigDB.p("potionCount", 3))
	player.blocking = false
	player.parry_timer = 0.0
	player.parry_cd = 0.0
	player.velocity = Vector3.ZERO
	boss._ground_boss()
	boss.hp = boss.max_hp()
	boss.berserk_left = 0
	boss.last_move = ""
	boss.current_move = ""
	boss.latest_move = ""
	boss.interrupt = 0.0
	boss.pending_charge_after_retreat = false
	boss.state = boss.St.IDLE
	boss.timer = 1.2
	marks = 0
	output_window = false
	output_timer = 0.0
	fight_time = 0.0
	damage_normal = 0.0
	damage_window = 0.0
	marks_earned = 0
	hp_trail_val = player.max_hp()
	boss_trail_val = boss.max_hp()
	cam_air_blend = 0.0
	slow_telegraph_fade = 0.0
	if slow_telegraph_root != null:
		slow_telegraph_root.visible = false
	if player_trail != null:
		player_trail.clear()
	if boss_trail != null:
		boss_trail.clear()
	_reset_positions()

func _begin() -> void:
	tutorial_active = false
	tutorial_paused = false
	tutorial_step = TutStep.NONE
	tutorial_required_action = ""
	if tutorial_panel != null:
		tutorial_panel.visible = false
	if player != null and player.view != null:
		player.view.frozen = false
	if boss != null and boss.view != null:
		boss.view.frozen = false
	boss.tutorial_controlled = false
	phase = Phase.PLAY
	title_panel.visible = false
	end_panel.visible = false
	hud.visible = true
	_reset_combat_actors()

func _begin_tutorial() -> void:
	_begin()
	tutorial_active = true
	tutorial_paused = false
	boss.tutorial_controlled = true
	_start_tutorial_step(TutStep.STEP1_FAST)

func _start_tutorial_step(step: int) -> void:
	tutorial_step = step
	tutorial_substate = "prep"
	tutorial_timer = 0.35
	tutorial_required_action = ""
	_set_tutorial_paused(false)
	player.state = player.St.MOVE
	player.velocity = Vector3.ZERO
	player.blocking = false
	player.attack_phase = ""
	player.stamina = player.max_stamina()
	player.exhausted = false
	player.hp = maxf(player.hp, player.max_hp() * 0.8)
	player.rotation.y = 0.0
	boss.rotation.y = 0.0
	boss._ground_boss()
	boss.berserk_left = 0
	boss.state = boss.St.IDLE
	boss.timer = 99.0
	match step:
		TutStep.STEP1_FAST:
			boss.global_position = Vector3(0.0, 0.0, -1.6)
			player.global_position = Vector3(0.0, 0.0, 1.6)
			boss.reset_physics_interpolation()
			player.reset_physics_interpolation()
			_update_camera(1.0, true)
		TutStep.STEP2_SLOW:
			boss.global_position = Vector3(0.0, 0.0, -3.0)
			player.global_position = Vector3(0.0, 0.0, 2.5)
			boss.reset_physics_interpolation()
			player.reset_physics_interpolation()
			_update_camera(1.0, true)
		TutStep.STEP3_CHARGE:
			boss.global_position = Vector3(0.0, 0.0, -1.2)
			player.global_position = Vector3(0.0, 0.0, 1.2)
			boss.reset_physics_interpolation()
			player.reset_physics_interpolation()
			_update_camera(1.0, true)
		TutStep.STEP4_BREAK:
			marks = int(ConfigDB.a("marksRequired", 3))
			boss.global_position = Vector3(0.0, 0.0, -3.2)
			player.global_position = Vector3(0.0, 0.0, 2.0)
			boss.reset_physics_interpolation()
			player.reset_physics_interpolation()
			_update_camera(1.0, true)

func _set_tutorial_paused(paused: bool, step_title: String = "", body_text: String = "", key_text: String = "", req_action: String = "") -> void:
	tutorial_paused = paused
	tutorial_required_action = req_action if paused else ""
	if player != null and player.view != null:
		player.view.frozen = paused
	if boss != null and boss.view != null:
		boss.view.frozen = paused
	if tutorial_panel != null:
		tutorial_panel.visible = paused
		if paused:
			tutorial_step_label.text = step_title
			tutorial_body_label.text = body_text
			tutorial_key_label.text = key_text

func _resume_tutorial_with_action() -> void:
	var act := tutorial_required_action
	_set_tutorial_paused(false)
	if player != null and act != "":
		player.trigger_tutorial_action(act)
	tutorial_substate = "wait_resolve"
	if tutorial_step == TutStep.STEP4_BREAK:
		tutorial_substate = "wait_window"

func _update_tutorial(delta: float) -> void:
	if not tutorial_active or tutorial_paused:
		return
	match tutorial_step:
		TutStep.STEP1_FAST:
			if tutorial_substate == "prep":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0:
					boss.force_move("fast")
					boss.fast_hits = 1
					tutorial_substate = "wait_pause"
			elif tutorial_substate == "wait_pause":
				if boss.state == boss.St.FAST_WINDUP and boss.timer <= 0.09:
					_set_tutorial_paused(
						true,
						"新手教学 1 / 4 · 快刀精准防御",
						"Boss 出快刀了！在命中瞬间按下防御键，触发【精准防御】弹开攻击并获得印记。",
						"按【鼠标右键 / LB】精准防御",
						"block"
					)
			elif tutorial_substate == "wait_resolve":
				if boss.state == boss.St.REPOSITION or boss.state == boss.St.IDLE:
					if marks >= 1:
						tutorial_substate = "next_delay"
						tutorial_timer = 0.75
					else:
						tutorial_substate = "retry_wait"
						tutorial_timer = 0.75
				elif boss.state == boss.St.FAST_RECOVER:
					tutorial_substate = "retry_wait"
					tutorial_timer = 0.75
			elif tutorial_substate == "retry_wait":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0:
					banner("未触发精准防御，再试一次", Color(1.0, 0.75, 0.4))
					_start_tutorial_step(TutStep.STEP1_FAST)
			elif tutorial_substate == "next_delay":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0:
					_start_tutorial_step(TutStep.STEP2_SLOW)

		TutStep.STEP2_SLOW:
			if tutorial_substate == "prep":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0:
					boss.slow_force_normal = true
					boss.force_move("slow")
					tutorial_substate = "wait_pause"
			elif tutorial_substate == "wait_pause":
				if boss.state == boss.St.SLOW_DASH and not boss.slow_hit_done and boss.slow_time_to_impact() <= 0.20:
					_set_tutorial_paused(
						true,
						"新手教学 2 / 4 · 慢刀跳劈闪避",
						"高跳斜劈不可防御！看准地面落点红圈，在砸地瞬间按下闪避触发【完美闪避】。",
						"按【空格 / B】完美闪避",
						"dodge"
					)
			elif tutorial_substate == "wait_resolve":
				if boss.state == boss.St.REPOSITION or boss.state == boss.St.IDLE:
					if marks >= 2:
						tutorial_substate = "next_delay"
						tutorial_timer = 0.75
					else:
						tutorial_substate = "retry_wait"
						tutorial_timer = 0.75
				elif boss.state == boss.St.SLOW_RECOVER:
					tutorial_substate = "retry_wait"
					tutorial_timer = 0.75
			elif tutorial_substate == "retry_wait":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0:
					banner("未触发完美闪避，再试一次", Color(1.0, 0.75, 0.4))
					_start_tutorial_step(TutStep.STEP2_SLOW)
			elif tutorial_substate == "next_delay":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0:
					_start_tutorial_step(TutStep.STEP3_CHARGE)

		TutStep.STEP3_CHARGE:
			if tutorial_substate == "prep":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0:
					boss.force_move("charge")
					boss.charge_total = 9.0
					boss.timer = 9.0
					tutorial_substate = "wait_pause"
			elif tutorial_substate == "wait_pause":
				if boss.state == boss.St.CHARGE and boss.timer <= 8.75:
					_set_tutorial_paused(
						true,
						"新手教学 3 / 4 · 攻击打断蓄力",
						"Boss 正在紫色蓄力，放任不管会进入狂暴！连续轻攻击即可打断蓄力并获得印记。",
						"按【鼠标左键 / RB】开始攻击（连砍打断）",
						"attack"
					)
			elif tutorial_substate == "wait_resolve":
				if boss.state == boss.St.REPOSITION or boss.state == boss.St.IDLE:
					tutorial_substate = "next_delay"
					tutorial_timer = 0.75
				elif boss.state == boss.St.CHARGE_RECOVER:
					boss.berserk_left = 0
					tutorial_substate = "retry_wait"
					tutorial_timer = 0.75
			elif tutorial_substate == "retry_wait":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0:
					banner("蓄力未打断，再来一次", Color(1.0, 0.75, 0.4))
					_start_tutorial_step(TutStep.STEP3_CHARGE)
			elif tutorial_substate == "next_delay":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0:
					_start_tutorial_step(TutStep.STEP4_BREAK)

		TutStep.STEP4_BREAK:
			if tutorial_substate == "prep":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0:
					_set_tutorial_paused(
						true,
						"新手教学 4 / 4 · 破防技与输出",
						"3 格印记已满！释放【破防技】瞬间突进打断 Boss，使其跪地进入高伤害输出状态。",
						"按【F / Y】释放破防技",
						"break_skill"
					)
			elif tutorial_substate == "wait_window":
				if output_window:
					tutorial_substate = "window"
					tutorial_timer = 2.8
					banner("Boss 破防跪地！按左键全力输出", Color(1.0, 0.85, 0.35))
				elif player.state != player.St.BREAK:
					tutorial_substate = "prep"
					tutorial_timer = 0.3
			elif tutorial_substate == "window":
				tutorial_timer -= delta
				if tutorial_timer <= 0.0 or not output_window:
					_finish_tutorial()

func _finish_tutorial() -> void:
	set_tutorial_completed(true)
	tutorial_step = TutStep.DONE
	tutorial_active = false
	tutorial_paused = false
	boss.tutorial_controlled = false
	_set_tutorial_paused(false)
	_reset_combat_actors()
	banner("教学完成，正式战斗开始！", Color(0.55, 1.0, 0.72))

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
	# 慢刀完美闪避的反馈入口已经播过更响的 mark。这里再播一声会叠在同一帧，成功提示发糊。
	if move != "slow":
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
	shake(0.18, -cam_dir)
	fov_kick(2.0)
	spawn_ring(boss.global_position + Vector3(0, 0.12, 0), Color(1.0, 0.20, 0.12), 4.6, 0.45)
	Sfx.play("slam")

func on_player_healed() -> void:
	spawn_ring(player.global_position + Vector3(0, 0.12, 0), Color(0.35, 1.0, 0.55), 2.2, 0.42)
	spawn_flash(player.global_position + Vector3(0, 1.15, 0), Color(0.45, 1.0, 0.65), 1.1)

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
		var iph := 35.0 if (tutorial_active and tutorial_step == TutStep.STEP3_CHARGE) else float(c.get("interruptPerHit", 18))
		boss.add_interrupt(iph)
		var cr: float = boss.charge_interrupt_ratio()
		popup("-%d" % int(round(damage * 0.5)), Color(0.86, 0.72, 1.0), boss.global_position + Vector3(0, 3.0, 0))
		Sfx.duck("swing", -12.0)
		Sfx.play("hit", 1.04 + 0.36 * cr, 0.4 + 2.2 * cr)
		_impact_feedback("interrupt")
		return
	boss.take_damage(damage)
	if output_window:
		damage_window += damage
	else:
		damage_normal += damage
	var hit_combo := int(player.combo_index) if player != null else 0
	var hit_pitch := 0.84 if hit_combo == 2 else (1.08 if output_window else 1.02 - 0.05 * hit_combo)
	var hit_vol := 2.4 if hit_combo == 2 else (1.8 if output_window else 0.0)
	Sfx.duck("swing", -12.0)
	Sfx.play("hit", hit_pitch, hit_vol)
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
	shake(minf(float(ConfigDB.f("shakeBreak", 0.35)), 0.22), cam_dir)
	fov_kick(-2.4)
	var bpos := _contact_point(player, boss)
	spawn_flash(bpos, ConfigDB.fcol("colorWindowHit", Color(1, 0.75, 0.25)), 1.5)
	spawn_starburst(bpos, Color(1.0, 0.86, 0.38), 1.35)
	spawn_sparks(bpos, ConfigDB.fcol("colorWindowHit", Color(1, 0.75, 0.25)), 1.85, (boss.global_position - player.global_position).normalized())
	spawn_ring(boss.global_position + Vector3(0, 0.08, 0), Color(1.0, 0.82, 0.30), 4.4, 0.42)
	output_window = true
	output_timer = float(ConfigDB.b("outputWindow", {}).get("duration", 6.0))
	Sfx.play("slam", 0.78, 3.5)

func on_slow_slam_impact(pos: Vector3, hit_player: bool) -> void:
	spawn_ring(pos + Vector3(0, 0.06, 0), Color(1.0, 0.42, 0.14), 5.6, 0.38)
	spawn_sparks(pos + Vector3(0, 0.2, 0), Color(1.0, 0.55, 0.20), 1.35)
	shake(0.18 if hit_player else 0.11, Vector3.UP)

func _end_output_window() -> void:
	output_window = false
	output_timer = 0.0
	marks = 0
	boss.exit_output()

func on_player_dead() -> void:
	Sfx.stop("boss_charge")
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
var shake_dir: Vector3 = Vector3.ZERO
var shake_punch: float = 0.0
var fov_offset: float = 0.0
const BASE_FOV: float = 60.0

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

func shake(amount: float, dir: Vector3 = Vector3.ZERO) -> void:
	# 极克制上限，确保清晰重量感同时绝不晃晕。
	var clamped := minf(amount, 0.22)
	shake_amp = maxf(shake_amp, clamped * 0.65)
	if dir.length() > 0.01:
		shake_dir = dir.normalized()
		shake_punch = maxf(shake_punch, clamped * 0.85)

func fov_kick(deg: float) -> void:
	fov_offset = clampf(fov_offset + deg, -3.2, 3.2)

func _apply_shake(delta: float, side: Vector3) -> void:
	if camera == null:
		return
	if absf(fov_offset) > 0.01:
		fov_offset = lerpf(fov_offset, 0.0, 1.0 - exp(-14.0 * delta))
		camera.fov = BASE_FOV + fov_offset
	elif absf(camera.fov - BASE_FOV) > 0.01:
		camera.fov = BASE_FOV
	if shake_amp <= 0.001 and shake_punch <= 0.001:
		return
	shake_time += delta
	var freq := float(ConfigDB.f("shakeFrequency", 38.0))
	var off := side * sin(shake_time * freq) * shake_amp + Vector3.UP * cos(shake_time * freq * 1.3) * shake_amp * 0.55
	off += shake_dir * shake_punch
	camera.global_position += off
	var decay := float(ConfigDB.f("shakeDecay", 9.0)) + 4.0
	shake_amp *= exp(-decay * delta)
	shake_punch *= exp(-18.0 * delta)
	if shake_amp < 0.001:
		shake_amp = 0.0
	if shake_punch < 0.001:
		shake_punch = 0.0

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

func spawn_sparks(pos: Vector3, color: Color, scale_mult: float = 1.0, dir: Vector3 = Vector3.ZERO) -> void:
	# 细长高速放射状金属火星（沿速度方向拉长 + 渐细消散），彻底替换粗方块。
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	p.amount = clampi(int(round(float(ConfigDB.f("sparkCount", 14)) * (0.95 + 0.45 * scale_mult))), 12, 32)
	p.lifetime = clampf(float(ConfigDB.f("sparkLifetime", 0.28)) * 0.85, 0.18, 0.28)
	p.explosiveness = 1.0
	p.particle_flag_align_y = true
	var spray := dir
	spray.y = 0.0
	if spray.length() > 0.05:
		p.direction = (spray.normalized() + Vector3(0.0, 0.38, 0.0)).normalized()
		p.spread = 68.0
	else:
		p.direction = Vector3(0.0, 0.45, 0.0).normalized()
		p.spread = 135.0
	var spd := maxf(float(ConfigDB.f("sparkSpeed", 5.5)), 6.0) * (1.15 + 0.25 * scale_mult)
	p.initial_velocity_min = spd * 0.65
	p.initial_velocity_max = spd * 1.45
	p.gravity = Vector3(0, -11.5, 0)
	p.damping_min = 3.5
	p.damping_max = 6.5
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(0.45, 0.68))
	curve.add_point(Vector2(1.0, 0.0))
	p.scale_amount_curve = curve
	var mesh := BoxMesh.new()
	var s := clampf(scale_mult, 0.75, 1.75)
	mesh.size = Vector3(0.014 * s, 0.26 * s, 0.014 * s)
	var hot_col := color.lerp(Color(1.0, 0.98, 0.92), 0.35)
	var smat := _unshaded(hot_col, 0.96)
	smat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	smat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mesh.material = smat
	p.mesh = mesh
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(p.lifetime + 0.2).timeout.connect(p.queue_free)

## 凌厉十字星芒（完美格挡 / 重劈 / 破防技瞬间迸发），0 节点泄漏。
func spawn_starburst(pos: Vector3, color: Color, scale_mult: float = 1.0) -> void:
	var root := Node3D.new()
	add_child(root)
	root.global_position = pos
	if camera != null:
		root.look_at(camera.global_position, Vector3.UP)
	var mat := _unshaded(color.lerp(Color(1.0, 0.99, 0.94), 0.55), 0.96)
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var specs := [
		[0.0, 1.45 * scale_mult, 0.045 * scale_mult],
		[PI * 0.5, 1.15 * scale_mult, 0.045 * scale_mult],
		[PI * 0.25, 0.62 * scale_mult, 0.026 * scale_mult],
		[-PI * 0.25, 0.62 * scale_mult, 0.026 * scale_mult],
	]
	for sp in specs:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(float(sp[1]), float(sp[2]), 0.012)
		mi.mesh = bm
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.rotation.z = float(sp[0])
		root.add_child(mi)
	root.scale = Vector3(0.35, 0.35, 1.0)
	var tw := create_tween()
	tw.tween_property(root, "scale", Vector3(1.22, 1.22, 1.0), 0.16).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, 0.17)
	tw.tween_callback(root.queue_free)

func spawn_flash(pos: Vector3, color: Color, scale_mult: float = 1.0) -> void:
	var mi := MeshInstance3D.new()
	var sph := SphereMesh.new()
	var sz := minf(float(ConfigDB.f("flashSize", 0.55)) * 0.44, 0.26) * scale_mult
	sph.radius = sz * 0.5
	sph.height = sz
	mi.mesh = sph
	var mat := _unshaded(color.lerp(Color(1.0, 0.99, 0.95), 0.45), 0.72)
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3.ONE * 0.55
	var t := clampf(float(ConfigDB.f("flashTime", 0.10)) * 0.9, 0.07, 0.11)
	var tw := create_tween()
	tw.tween_property(mi, "scale", Vector3.ONE * 1.25, t)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, t)
	tw.tween_callback(mi.queue_free)

func spawn_ring(pos: Vector3, color: Color, size: float, time: float) -> void:
	var mi := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = size * 0.468
	torus.outer_radius = size * 0.50
	torus.rings = 48
	torus.ring_segments = 8
	mi.mesh = torus
	var mat := _unshaded(color, 0.78)
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = pos
	mi.scale = Vector3(0.32, 0.28, 0.32)
	var tw := create_tween()
	tw.tween_property(mi, "scale", Vector3(1.22, 0.24, 1.22), time).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(mat, "albedo_color:a", 0.0, time)
	tw.tween_callback(mi.queue_free)

func _impact_feedback(kind: String) -> void:
	var pos := _contact_point(player, boss)
	var hit_dir := (boss.global_position - player.global_position).normalized()
	var heavy: bool = player != null and int(player.combo_index) == 2
	match kind:
		"window":
			hitstop(float(ConfigDB.f("hitstopWindowHit", 0.09)) + (0.03 if heavy else 0.0))
			shake(0.14 if heavy else 0.10, cam_dir)
			fov_kick(-1.5 if heavy else -0.9)
			spawn_sparks(pos, ConfigDB.fcol("colorWindowHit", Color(1, 0.75, 0.25)), 1.55 if heavy else 1.25, hit_dir)
			spawn_flash(pos, ConfigDB.fcol("colorWindowHit", Color(1, 0.75, 0.25)), 1.35 if heavy else 1.1)
			if heavy:
				spawn_starburst(pos, Color(1.0, 0.88, 0.42), 1.05)
				spawn_ring(pos, Color(1.0, 0.85, 0.35), 1.5, 0.20)
			boss.react_hit()
		"interrupt":
			hitstop(float(ConfigDB.f("hitstopInterruptHit", 0.05)))
			shake(0.08, cam_dir)
			fov_kick(-0.6)
			spawn_sparks(pos, Color(0.82, 0.62, 1.0), 1.05, hit_dir)
			spawn_flash(pos, Color(0.82, 0.62, 1.0), 0.85)
		_:
			if heavy:
				hitstop(float(ConfigDB.f("hitstopPlayerHit", 0.07)) + 0.035)
				shake(0.13, cam_dir)
				fov_kick(-1.4)
				spawn_sparks(pos, Color(1.0, 0.88, 0.50), 1.45, hit_dir)
				spawn_starburst(pos, Color(1.0, 0.92, 0.60), 0.92)
				spawn_flash(pos, Color(1.0, 0.92, 0.65), 1.2)
				spawn_ring(pos, Color(1.0, 0.90, 0.58), 1.35, 0.19)
			else:
				hitstop(float(ConfigDB.f("hitstopPlayerHit", 0.07)))
				shake(0.065, cam_dir)
				fov_kick(-0.55)
				spawn_sparks(pos, ConfigDB.fcol("colorHit", Color(1, 0.92, 0.65)), 0.95, hit_dir)
				spawn_flash(pos, ConfigDB.fcol("colorHit", Color(1, 0.92, 0.65)), 0.85)
			boss.react_hit()

## 玩家应对 Boss 攻击的结果反馈。result 同 player.receive_boss_attack 的返回值。
func on_player_defense_result(result: String) -> void:
	var pos := _contact_point(boss, player)
	pos.y = 1.2
	match result:
		"perfect_parry":
			hitstop(float(ConfigDB.f("hitstopParry", 0.13)) + 0.04)
			shake(0.13, -cam_dir)
			fov_kick(1.8)
			var c := ConfigDB.fcol("colorParry", Color(1, 0.85, 0.25))
			var parry_dir := (boss.global_position - player.global_position).normalized()
			spawn_sparks(pos, c, 1.65, parry_dir)
			spawn_starburst(pos, Color(1.0, 0.93, 0.48), 1.35)
			spawn_flash(pos, Color(1, 0.96, 0.60), 1.35)
			spawn_ring(pos, c, float(ConfigDB.f("parryRingSize", 1.3)) * 2.0, float(ConfigDB.f("parryRingTime", 0.28)) + 0.14)
			# 脚下再扩一圈纤细金环，和普通防御一目了然区分。
			spawn_ring(player.global_position + Vector3(0, 0.05, 0), Color(1.0, 0.84, 0.24), 3.8, 0.42)
			# 玩家身上闪一下金色，和完美闪避的青色残影区分开，精防瞬间更容易认。
			player.view.flash(Color(1.0, 0.84, 0.22), 0.22, 0.55)
			Sfx.play("parry")
			boss.react_parried()
		"block":
			hitstop(float(ConfigDB.f("hitstopBlock", 0.05)))
			shake(0.06, -cam_dir)
			fov_kick(-0.5)
			spawn_sparks(pos, ConfigDB.fcol("colorBlock", Color(0.72, 0.80, 0.95)), 0.9)
			spawn_ring(pos, Color(0.72, 0.82, 0.98), 1.0, 0.18)
		"perfect_dodge":
			shake(0.045, cam_side)
			fov_kick(2.1)
			hitstop(0.06)
			var c := ConfigDB.fcol("colorPerfectDodge", Color(0.45, 0.8, 1.0))
			player.view.flash(c, 0.32, 1.8)
			spawn_flash(player.global_position + Vector3(0, 1.15, 0), c, 1.8)
			spawn_ring(player.global_position + Vector3(0, 0.08, 0), c, 2.6, 0.38)
			spawn_ring(player.global_position + Vector3(0, 1.0, 0), Color(0.75, 0.95, 1.0), 1.5, 0.26)
			spawn_dodge_ghost(c)
			Sfx.duck("dodge", -10.0)
			Sfx.play("perfect_dodge")
		"hit":
			hitstop(float(ConfigDB.f("hitstopPlayerHurt", 0.08)))
			shake(0.15, -cam_dir)
			fov_kick(-1.3)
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
	bg.bg_color = Color(0.03, 0.04, 0.06, 0.88)
	bg.border_color = Color(0.24, 0.28, 0.34, 0.82)
	bg.set_border_width_all(1)
	bg.set_corner_radius_all(1)
	var fg := StyleBoxFlat.new()
	fg.bg_color = color
	fg.set_corner_radius_all(1)
	bg.set_content_margin_all(1)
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

	# Boss：屏幕上方居中，细血条；加极淡暗底托提升层次。
	var boss_plate := Panel.new()
	var bp_style := StyleBoxFlat.new()
	bp_style.bg_color = Color(0.02, 0.03, 0.05, 0.42)
	bp_style.border_color = Color(0.24, 0.28, 0.34, 0.32)
	bp_style.set_border_width_all(1)
	bp_style.set_corner_radius_all(3)
	boss_plate.add_theme_stylebox_override("panel", bp_style)
	boss_plate.set_anchors_preset(Control.PRESET_CENTER_TOP)
	boss_plate.position = Vector2(-286, 10)
	boss_plate.size = Vector2(534, 34)
	hud.add_child(boss_plate)

	var boss_name := _label("Boss", 14, Color(0.92, 0.9, 0.88))
	boss_name.set_anchors_preset(Control.PRESET_CENTER_TOP)
	# 标签放在血条左侧，右边缘与血条左端留 10px 间距，避免压住血条。
	boss_name.position = Vector2(-286, 13)
	boss_name.size = Vector2(46, 20)
	boss_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hud.add_child(boss_name)
	boss_hp_trail = _bar(Vector2(460, 9), Color(0.95, 0.72, 0.32))
	boss_hp_trail.set_anchors_preset(Control.PRESET_CENTER_TOP)
	boss_hp_trail.position = Vector2(-230, 20)
	hud.add_child(boss_hp_trail)
	boss_bar = _bar(Vector2(460, 9), Color(0.78, 0.18, 0.22))
	var b_trans := StyleBoxEmpty.new()
	boss_bar.add_theme_stylebox_override("background", b_trans)
	boss_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	boss_bar.position = Vector2(-230, 20)
	hud.add_child(boss_bar)

	interrupt_label = _label("打断", 12, Color(0.86, 0.74, 1.0))
	interrupt_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	# 与 Boss 标签同样的对齐方式：贴在打断条左侧，留同样间距。
	interrupt_label.position = Vector2(-234, 29)
	interrupt_label.size = Vector2(74, 16)
	interrupt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hud.add_child(interrupt_label)
	interrupt_bar = _bar(Vector2(300, 4), Color(0.68, 0.42, 0.95))
	interrupt_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	interrupt_bar.position = Vector2(-150, 36)
	interrupt_bar.visible = false
	interrupt_label.visible = false
	hud.add_child(interrupt_bar)

	status_label = _label("", 14, Color(1.0, 0.38, 0.32))
	status_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	status_label.position = Vector2(238, 14)
	status_label.size = Vector2(160, 20)
	hud.add_child(status_label)

	window_label = _label("", 16, Color(1.0, 0.84, 0.36))
	window_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	window_label.position = Vector2(-160, 44)
	window_label.size = Vector2(320, 22)
	window_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	window_label.visible = false
	hud.add_child(window_label)
	window_bar = _bar(Vector2(240, 4), Color(1.0, 0.82, 0.30))
	window_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	window_bar.position = Vector2(-120, 68)
	window_bar.visible = false
	hud.add_child(window_bar)

	banner_label = _label("", 28)
	banner_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	banner_label.position = Vector2(-280, 74)
	banner_label.size = Vector2(560, 40)
	banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner_label.visible = false
	hud.add_child(banner_label)

	# 玩家：左下角细状态条（加柔和暗底托与细腻描边）。
	var player_plate := Panel.new()
	var pp_style := StyleBoxFlat.new()
	pp_style.bg_color = Color(0.02, 0.03, 0.05, 0.46)
	pp_style.border_color = Color(0.24, 0.28, 0.34, 0.35)
	pp_style.set_border_width_all(1)
	pp_style.set_corner_radius_all(4)
	player_plate.add_theme_stylebox_override("panel", pp_style)
	player_plate.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	player_plate.position = Vector2(18, -94)
	player_plate.size = Vector2(276, 86)
	hud.add_child(player_plate)

	var hp_name := _label("生命", 13, Color(0.92, 0.9, 0.88))
	hp_name.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hp_name.position = Vector2(28, -86)
	hud.add_child(hp_name)
	hp_trail = _bar(Vector2(210, 9), Color(0.98, 0.64, 0.34))
	hp_trail.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hp_trail.position = Vector2(68, -82)
	hud.add_child(hp_trail)
	hp_bar = _bar(Vector2(210, 9), Color(0.80, 0.20, 0.22))
	hp_bar.add_theme_stylebox_override("background", StyleBoxEmpty.new())
	hp_bar.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	hp_bar.position = Vector2(68, -82)
	hud.add_child(hp_bar)

	var st_name := _label("精力", 13, Color(0.92, 0.9, 0.88))
	st_name.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	st_name.position = Vector2(28, -68)
	hud.add_child(st_name)
	st_bar = _bar(Vector2(168, 7), Color(0.36, 0.80, 0.42))
	st_fill_style = st_bar.get_theme_stylebox("fill") as StyleBoxFlat
	st_bar.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	st_bar.position = Vector2(68, -64)
	hud.add_child(st_bar)
	# 20% 力竭解除刻度线，余光一眼看清恢复阈值。
	var rec_ratio := float(ConfigDB.p("exhaustedRecoverRatio", 0.2))
	var st_tick := ColorRect.new()
	st_tick.size = Vector2(2, 9)
	st_tick.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	st_tick.position = Vector2(68.0 + round(168.0 * rec_ratio), -65)
	st_tick.color = Color(1.0, 0.92, 0.72, 0.88)
	hud.add_child(st_tick)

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
		var fr := ColorRect.new()
		fr.size = Vector2(16, 16)
		fr.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		fr.position = Vector2(144 + i * 20, -44)
		fr.color = Color(0.30, 0.32, 0.38, 0.92)
		hud.add_child(fr)
		mark_frames.append(fr)
		var r := ColorRect.new()
		r.size = Vector2(12, 12)
		r.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		r.position = Vector2(146 + i * 20, -42)
		r.color = Color(0.12, 0.12, 0.15, 0.88)
		hud.add_child(r)
		mark_rects.append(r)

	break_label = _label("破防技就绪（F / Y）", 13, Color(1.0, 0.85, 0.35))
	break_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	break_label.position = Vector2(206, -48)
	break_label.visible = false
	hud.add_child(break_label)

	var hint_plate := Panel.new()
	var hp_style := StyleBoxFlat.new()
	hp_style.bg_color = Color(0.02, 0.03, 0.05, 0.48)
	hp_style.border_color = Color(0.24, 0.28, 0.34, 0.34)
	hp_style.set_border_width_all(1)
	hp_style.set_corner_radius_all(4)
	hint_plate.add_theme_stylebox_override("panel", hp_style)
	hint_plate.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	hint_plate.position = Vector2(-496, -60)
	hint_plate.size = Vector2(480, 48)
	hud.add_child(hint_plate)

	hint_label = _label("WASD 移动 · 左键 攻击 · 右键 防御 · 空格 闪避/按住疾奔\nF 破防技 · R 喝药 · M 静音", 13, Color(0.92, 0.93, 0.96, 0.80))
	hint_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	hint_label.position = Vector2(-488, -55)
	hint_label.size = Vector2(460, 40)
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hud.add_child(hint_label)

	_lock_bar_size(boss_hp_trail, Vector2(460, 9))
	_lock_bar_size(boss_bar, Vector2(460, 9))
	_lock_bar_size(interrupt_bar, Vector2(300, 5))
	_lock_bar_size(window_bar, Vector2(240, 4))
	_lock_bar_size(hp_trail, Vector2(210, 9))
	_lock_bar_size(hp_bar, Vector2(210, 9))
	_lock_bar_size(st_bar, Vector2(168, 7))
	_lock_bar_size(dodge_bar, Vector2(96, 5))

	# 开始界面
	title_panel = Control.new()
	title_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui.add_child(title_panel)
	var dim := ColorRect.new()
	dim.color = Color(0.05, 0.05, 0.07, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	title_panel.add_child(dim)
	var title := _label("战斗向微型原型 v0.10", 44)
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
	start_btn.pressed.connect(_start_from_title)
	title_panel.add_child(start_btn)

	replay_tutorial_btn = Button.new()
	replay_tutorial_btn.text = "重玩教学"
	replay_tutorial_btn.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	replay_tutorial_btn.position = Vector2(150, -120)
	replay_tutorial_btn.size = Vector2(160, 44)
	replay_tutorial_btn.pressed.connect(_begin_tutorial)
	title_panel.add_child(replay_tutorial_btn)

	# 新手教学暂停提示卡（底部偏上居中，不遮挡角色与地面落点圈）
	tutorial_panel = Panel.new()
	var tp_style := StyleBoxFlat.new()
	tp_style.bg_color = Color(0.05, 0.06, 0.09, 0.90)
	tp_style.border_color = Color(1.0, 0.80, 0.30, 0.95)
	tp_style.set_border_width_all(2)
	tp_style.set_corner_radius_all(8)
	tutorial_panel.add_theme_stylebox_override("panel", tp_style)
	tutorial_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	tutorial_panel.position = Vector2(-280, -230)
	tutorial_panel.size = Vector2(560, 146)
	tutorial_panel.visible = false
	ui.add_child(tutorial_panel)

	tutorial_step_label = _label("", 16, Color(1.0, 0.84, 0.34))
	tutorial_step_label.position = Vector2(20, 12)
	tutorial_step_label.size = Vector2(520, 24)
	tutorial_panel.add_child(tutorial_step_label)

	tutorial_body_label = _label("", 16, Color(0.95, 0.96, 0.98))
	tutorial_body_label.position = Vector2(20, 42)
	tutorial_body_label.size = Vector2(520, 52)
	tutorial_body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tutorial_panel.add_child(tutorial_body_label)

	var key_bg := Panel.new()
	var kb_style := StyleBoxFlat.new()
	kb_style.bg_color = Color(1.0, 0.82, 0.28, 0.18)
	kb_style.border_color = Color(1.0, 0.84, 0.36, 0.85)
	kb_style.set_border_width_all(1)
	kb_style.set_corner_radius_all(5)
	key_bg.add_theme_stylebox_override("panel", kb_style)
	key_bg.position = Vector2(20, 98)
	key_bg.size = Vector2(520, 34)
	tutorial_panel.add_child(key_bg)

	tutorial_key_label = _label("", 18, Color(1.0, 0.92, 0.50))
	tutorial_key_label.position = Vector2(20, 102)
	tutorial_key_label.size = Vector2(520, 28)
	tutorial_key_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tutorial_panel.add_child(tutorial_key_label)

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

func _update_hud(delta: float = 0.016) -> void:
	if player == null or boss == null:
		return
	# 玩家血条 + 平滑掉血缓降底条
	var pmax: float = player.max_hp()
	hp_bar.max_value = pmax
	hp_bar.value = player.hp
	if player.hp > hp_trail_val:
		hp_trail_val = player.hp
		hp_trail_hold = 0.0
	elif player.hp < hp_trail_val:
		if hp_trail_hold <= 0.0 and absf(hp_trail_val - player.hp) > 0.5:
			hp_trail_hold = 0.22
		if hp_trail_hold > 0.0:
			hp_trail_hold -= delta
		else:
			hp_trail_val = move_toward(hp_trail_val, player.hp, pmax * 0.55 * delta)
	hp_trail.max_value = pmax
	hp_trail.value = hp_trail_val

	# 精力条 + 力竭变色提示
	st_bar.max_value = player.max_stamina()
	st_bar.value = player.stamina
	exhausted_label.visible = player.exhausted
	if st_fill_style != null:
		if player.exhausted:
			var ep := 0.5 + 0.5 * sin(hud_time * 9.0)
			st_fill_style.bg_color = Color(0.92, 0.34, 0.24).lerp(Color(1.0, 0.58, 0.32), ep * 0.45)
			exhausted_label.modulate = Color(1.0, 0.85 + 0.15 * ep, 0.85 + 0.15 * ep)
		else:
			st_fill_style.bg_color = Color(0.36, 0.80, 0.42)

	if dodge_bar != null:
		var ready: float = player.dodge_ready_ratio()
		dodge_bar.max_value = 1.0
		dodge_bar.value = ready
		var locked: bool = player.dodge_locked()
		if locked:
			dodge_bar.modulate = Color(0.7, 0.82, 1.0)
		elif ready >= 0.999:
			dodge_bar.modulate = Color(1, 1, 1)
		else:
			dodge_bar.modulate = Color(0.85, 0.7, 0.55)
		if dodge_bar_label != null:
			dodge_bar_label.modulate = Color(0.75, 0.88, 1.0) if ready >= 0.999 and not locked else Color(0.6, 0.65, 0.7)

	potion_label.text = "药水 ×%d" % player.potions
	potion_label.modulate = Color(0.95, 0.95, 0.95) if player.potions > 0 else Color(0.55, 0.55, 0.58)

	# 印记格 + 满 3 格破防技就绪金色脉冲
	var ready_break := marks_full() and not output_window
	var pulse := 0.5 + 0.5 * sin(hud_time * 7.5)
	for i in range(mark_rects.size()):
		if i < marks:
			var col := Color(1.0, 0.84, 0.25).lerp(Color(1.0, 0.97, 0.72), pulse * 0.55 if ready_break else 0.0)
			mark_rects[i].color = col
			mark_frames[i].color = Color(1.0, 0.90, 0.45, 0.95) if ready_break else Color(0.72, 0.58, 0.22, 0.95)
		else:
			mark_rects[i].color = Color(0.11, 0.12, 0.15, 0.90)
			mark_frames[i].color = Color(0.28, 0.30, 0.36, 0.85)
	break_label.visible = ready_break
	if ready_break:
		break_label.modulate = Color(1.0, 0.88 + 0.12 * pulse, 0.40 + 0.45 * pulse)

	# Boss 血条 + 平滑掉血缓降底条
	var bmax: float = boss.max_hp()
	boss_bar.max_value = bmax
	boss_bar.value = boss.hp
	if boss.hp > boss_trail_val:
		boss_trail_val = boss.hp
		boss_trail_hold = 0.0
	elif boss.hp < boss_trail_val:
		if boss_trail_hold <= 0.0 and absf(boss_trail_val - boss.hp) > 1.0:
			boss_trail_hold = 0.24
		if boss_trail_hold > 0.0:
			boss_trail_hold -= delta
		else:
			boss_trail_val = move_toward(boss_trail_val, boss.hp, bmax * 0.35 * delta)
	boss_hp_trail.max_value = bmax
	boss_hp_trail.value = boss_trail_val

	# v0.10：去掉蓄力打断百分比和进度条，改用 Boss 紫光与音效反馈。
	interrupt_bar.visible = false
	interrupt_label.visible = false
	interrupt_label.text = ""

	# Boss 狂暴状态脉冲提示
	if boss.is_berserk():
		var bp := 0.5 + 0.5 * sin(hud_time * 10.0)
		status_label.text = "狂暴 · 剩 %d 招" % boss.berserk_left
		status_label.modulate = Color(1.0, 0.38 + 0.35 * bp, 0.30 + 0.25 * bp)
	else:
		status_label.text = ""

	# v0.10：去掉输出窗口倒计时文字与进度条，让玩家直接通过 Boss 跪地姿态和伤害数字读。
	window_label.text = ""
	window_label.visible = false
	window_bar.visible = false
