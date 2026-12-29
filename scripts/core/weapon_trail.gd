extends MeshInstance3D
## 轻量程序化 3D 剑刃刀光轨迹（ImmediateMesh 三角带）。
## 仅在挥砍活跃帧采样剑根与剑尖世界坐标，高速挥刀自动弧形细分，命中定格同步冻结，挥完快速淡出，零节点泄漏。

var _imm: ImmediateMesh
var _mat: StandardMaterial3D
var _points: Array[Dictionary] = []

func _init() -> void:
	_imm = ImmediateMesh.new()
	mesh = _imm
	extra_cull_margin = 100.0
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_mat = StandardMaterial3D.new()
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_mat.vertex_color_use_as_albedo = true
	material_override = _mat

func clear() -> void:
	_points.clear()
	_imm.clear_surfaces()

func update_trail(root_pos: Vector3, tip_pos: Vector3, active: bool, delta: float, tip_col: Color, root_col: Color, lifetime: float = 0.18, frozen: bool = false) -> void:
	var dt := minf(delta, 0.05)
	if not frozen:
		for i in range(_points.size() - 1, -1, -1):
			_points[i]["age"] = float(_points[i]["age"]) + dt
			if float(_points[i]["age"]) >= float(_points[i]["life"]):
				_points.remove_at(i)

	if active and not frozen:
		var should_add := _points.is_empty()
		if not should_add:
			var prev_tip: Vector3 = _points[_points.size() - 1]["tip"]
			var dist := prev_tip.distance_to(tip_pos)
			if dist > 0.02:
				should_add = true
				# 高速挥砍或低帧率时沿刀身方向球面细分，保证刀光始终是顺滑弧线。
				if dist > 0.18:
					var prev_root: Vector3 = _points[_points.size() - 1]["root"]
					var prev_vec := prev_tip - prev_root
					var cur_vec := tip_pos - root_pos
					var prev_len := prev_vec.length()
					var cur_len := cur_vec.length()
					var prev_dir := prev_vec.normalized() if prev_len > 0.001 else Vector3.UP
					var cur_dir := cur_vec.normalized() if cur_len > 0.001 else Vector3.UP
					var steps := clampi(int(ceil(dist / 0.16)), 2, 8)
					for s in range(1, steps):
						var t := float(s) / float(steps)
						var mr := prev_root.lerp(root_pos, t)
						var md := prev_dir.slerp(cur_dir, t) if prev_dir.dot(cur_dir) > -0.98 else prev_dir.lerp(cur_dir, t).normalized()
						var ml := lerpf(prev_len, cur_len, t)
						_points.append({
							"root": mr,
							"tip": mr + md * ml,
							"age": dt * (1.0 - t),
							"life": lifetime,
							"tc": tip_col,
							"rc": root_col,
						})
		if should_add:
			_points.append({
				"root": root_pos,
				"tip": tip_pos,
				"age": 0.0,
				"life": lifetime,
				"tc": tip_col,
				"rc": root_col,
			})
			while _points.size() > 32:
				_points.remove_at(0)

	_rebuild()

func _rebuild() -> void:
	_imm.clear_surfaces()
	var count := _points.size()
	if count < 2:
		return
	_imm.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _mat)
	for i in range(count - 1):
		var p0: Dictionary = _points[i]
		var p1: Dictionary = _points[i + 1]
		var u0 := 1.0 - clampf(float(p0["age"]) / maxf(float(p0["life"]), 0.01), 0.0, 1.0)
		var u1 := 1.0 - clampf(float(p1["age"]) / maxf(float(p1["life"]), 0.01), 0.0, 1.0)
		var s0 := float(i) / float(count - 1)
		var s1 := float(i + 1) / float(count - 1)
		var f0 := pow(u0 * (0.10 + 0.90 * s0), 1.35)
		var f1 := pow(u1 * (0.10 + 0.90 * s1), 1.35)
		var tip0: Vector3 = p0["tip"]
		var tip1: Vector3 = p1["tip"]
		var root0: Vector3 = (p0["root"] as Vector3).lerp(tip0, (1.0 - u0) * 0.42)
		var root1: Vector3 = (p1["root"] as Vector3).lerp(tip1, (1.0 - u1) * 0.42)
		# 靠近剑尖 25% 设亮芯分界，形成锋利刃口高亮 + 柔和尾迹衰减。
		var mid0: Vector3 = root0.lerp(tip0, 0.74)
		var mid1: Vector3 = root1.lerp(tip1, 0.74)
		var tc0: Color = p0["tc"]
		var rc0: Color = p0["rc"]
		var tc1: Color = p1["tc"]
		var rc1: Color = p1["rc"]
		var core0 := tc0.lerp(Color(1.0, 0.99, 0.96, 1.0), 0.48)
		var core1 := tc1.lerp(Color(1.0, 0.99, 0.96, 1.0), 0.48)
		var c_t0 := Color(core0.r, core0.g, core0.b, clampf(tc0.a * f0 * 1.15, 0.0, 1.0))
		var c_t1 := Color(core1.r, core1.g, core1.b, clampf(tc1.a * f1 * 1.15, 0.0, 1.0))
		var c_m0 := Color(tc0.r, tc0.g, tc0.b, tc0.a * f0 * 0.52)
		var c_m1 := Color(tc1.r, tc1.g, tc1.b, tc1.a * f1 * 0.52)
		var c_r0 := Color(rc0.r, rc0.g, rc0.b, rc0.a * f0 * 0.14)
		var c_r1 := Color(rc1.r, rc1.g, rc1.b, rc1.a * f1 * 0.14)
		# 外带（剑尖 25% 锐利亮芯）
		_imm.surface_set_color(c_t0)
		_imm.surface_add_vertex(tip0)
		_imm.surface_set_color(c_m0)
		_imm.surface_add_vertex(mid0)
		_imm.surface_set_color(c_t1)
		_imm.surface_add_vertex(tip1)
		_imm.surface_set_color(c_t1)
		_imm.surface_add_vertex(tip1)
		_imm.surface_set_color(c_m0)
		_imm.surface_add_vertex(mid0)
		_imm.surface_set_color(c_m1)
		_imm.surface_add_vertex(mid1)
		# 内带（向剑根平滑衰减至近透明）
		_imm.surface_set_color(c_m0)
		_imm.surface_add_vertex(mid0)
		_imm.surface_set_color(c_r0)
		_imm.surface_add_vertex(root0)
		_imm.surface_set_color(c_m1)
		_imm.surface_add_vertex(mid1)
		_imm.surface_set_color(c_m1)
		_imm.surface_add_vertex(mid1)
		_imm.surface_set_color(c_r0)
		_imm.surface_add_vertex(root0)
		_imm.surface_set_color(c_r1)
		_imm.surface_add_vertex(root1)
	_imm.surface_end()
