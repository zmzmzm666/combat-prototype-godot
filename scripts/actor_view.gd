extends Node3D
## 角色外观：Quaternius Universal Base Characters（写实比例，65 骨人形骨架）
## + Universal Animation Library 1/2 的动作。负责动画混合、按段落变速播放、命中停顿、提示色与闪光。

const LIBS := [
	"res://assets/models/quaternius/UAL1_Standard.glb",
	"res://assets/models/quaternius/UAL2_Standard.glb",
]

var anim: AnimationPlayer
var model: Node3D
var skeleton: Skeleton3D
var meshes: Array[MeshInstance3D] = []
var tint: Color = Color(1, 1, 1, 0)
var flash_timer: float = 0.0
var flash_duration: float = 0.12
var flash_color: Color = Color.WHITE
var flash_energy: float = 1.2
var props: Dictionary = {}

# 分段变速：[[动画结束时间, 播放速度], ...]
var segments: Array = []
var seg_index: int = 0
var hold_at_end: bool = true

# 命中停顿（只停动画，不影响逻辑时间）
var freeze_left: float = 0.0
var frozen: bool = false

var tint_strength_scale: float = 0.16
var tint_albedo_mix: float = 0.18
var _prop_mats: Dictionary = {}
var _prop_base_colors: Dictionary = {}

func setup(scene_path: String, scale_factor: float = 1.0, body_tint: Color = Color(1, 1, 1, 0)) -> void:
	var packed: PackedScene = load(scene_path)
	model = packed.instantiate()
	model.scale = Vector3.ONE * scale_factor
	# 模型自身朝向 +Z，而角色逻辑朝向是 -Z；只转外观，不改判定用的朝向。
	model.rotation.y = PI
	add_child(model)
	skeleton = _find_skeleton(model)
	anim = AnimationPlayer.new()
	anim.name = "Anim"
	model.add_child(anim)
	var lib := AnimationLibrary.new()
	for lp in LIBS:
		var src: Node = load(lp).instantiate()
		var sap := _find_anim(src)
		for n in sap.get_animation_list():
			if not lib.has_animation(n):
				lib.add_animation(n, sap.get_animation(n).duplicate())
		src.free()
	_add_mesh2motion(lib)
	_make_forward_dodge(lib)
	anim.add_animation_library("", lib)
	anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_collect_meshes(model)
	for m in meshes:
		# 角色贴得很近：避免 LOD 切换时看起来发糊发虚。
		m.lod_bias = 128.0
		for s in range(m.mesh.get_surface_count()):
			var mat := m.get_active_material(s)
			if mat != null:
				mat = mat.duplicate()
				if mat is BaseMaterial3D:
					var bm := mat as BaseMaterial3D
					# 侧向移动时无 mipmap 的贴图会闪烁发糊。
					bm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
					if body_tint.a > 0.0:
						bm.albedo_color = bm.albedo_color.lerp(Color(body_tint.r, body_tint.g, body_tint.b), body_tint.a)
				m.set_surface_override_material(s, mat)
	play("Sword_Idle", 1.0, 0.0)
	anim.advance(0.0)


const M2M_DIR := "res://assets/anim/mesh2motion"
const M2M_LOOP := ["Strafe_left", "Strafe_right", "Walk_Backwards", "Kneeling Tired", "Tired Hunched", "Idle Hurt", "Fighting Idle", "Idle_Sword", "Weapon_Block", "Power Up"]

## Mesh2Motion（CC0）与当前角色同名骨架，但静止姿势略有差别，且 head 为小写。
## 旋转按「相对源静止姿势的变化」套到目标静止姿势上；位移只保留骨盆，并按静止高度比例缩放。
## 其余骨骼位移丢掉，避免把源骨架的骨长写到目标上。
func _add_mesh2motion(lib: AnimationLibrary) -> void:
	var dir := DirAccess.open(M2M_DIR)
	if dir == null or skeleton == null:
		return
	for f in dir.get_files():
		if not f.ends_with(".glb"):
			continue
		var src: Node = load(M2M_DIR + "/" + f).instantiate()
		var sap := _find_anim(src)
		var ssk := _find_skeleton(src)
		if sap == null or ssk == null:
			src.free()
			continue
		for n in sap.get_animation_list():
			var baked := _retarget_anim(sap.get_animation(n), ssk)
			if n in M2M_LOOP:
				baked.loop_mode = Animation.LOOP_LINEAR
			var key := "M2M_" + str(n)
			if not lib.has_animation(key):
				lib.add_animation(key, baked)
		src.free()

func _retarget_anim(src_anim: Animation, src_sk: Skeleton3D) -> Animation:
	var out := Animation.new()
	out.length = src_anim.length
	out.loop_mode = src_anim.loop_mode
	var src_pelvis := src_sk.find_bone("pelvis")
	var dst_pelvis := skeleton.find_bone("pelvis")
	var scale := 1.0
	if src_pelvis >= 0 and dst_pelvis >= 0:
		var sh := src_sk.get_bone_rest(src_pelvis).origin.length()
		var dh := skeleton.get_bone_rest(dst_pelvis).origin.length()
		if sh > 0.001:
			scale = dh / sh
	for t in range(src_anim.get_track_count()):
		var path := str(src_anim.track_get_path(t))
		var bone := path.get_slice(":", 1)
		if bone == "head":
			bone = "Head"
		if bone == "head_leaf":
			continue
		var dst_i := skeleton.find_bone(bone)
		var src_i := src_sk.find_bone("head" if bone == "Head" else bone)
		if dst_i < 0 or src_i < 0:
			continue
		var typ := src_anim.track_get_type(t)
		if typ == Animation.TYPE_ROTATION_3D:
			var nt := out.add_track(Animation.TYPE_ROTATION_3D)
			out.track_set_path(nt, NodePath("Armature/Skeleton3D:" + bone))
			var src_rest := src_sk.get_bone_rest(src_i).basis.get_rotation_quaternion()
			var dst_rest := skeleton.get_bone_rest(dst_i).basis.get_rotation_quaternion()
			var corr := dst_rest * src_rest.inverse()
			for k in range(src_anim.track_get_key_count(t)):
				var q: Quaternion = src_anim.track_get_key_value(t, k)
				out.rotation_track_insert_key(nt, src_anim.track_get_key_time(t, k), (corr * q).normalized())
		elif typ == Animation.TYPE_POSITION_3D and bone == "pelvis":
			var nt2 := out.add_track(Animation.TYPE_POSITION_3D)
			out.track_set_path(nt2, NodePath("Armature/Skeleton3D:pelvis"))
			var src_rest_p := src_sk.get_bone_rest(src_i).origin
			var dst_rest_p := skeleton.get_bone_rest(dst_i).origin
			for k in range(src_anim.track_get_key_count(t)):
				var pv: Vector3 = src_anim.track_get_key_value(t, k)
				out.position_track_insert_key(nt2, src_anim.track_get_key_time(t, k), dst_rest_p + (pv - src_rest_p) * scale)
	return out


## 由后闪沿前后方向镜像，得到面向不变、保持直立的前跳闪避。素材库没有 dodge-forward。
## 直接镜像会把 root 旋转翻到相反一侧。前闪播放期间骨盆会补偿，所以过程中仍直立；
## 但待机等动作不写 root，前闪结束后 root 留在翻转姿态，人物整个上下颠倒。
## 因此生成时把 root 旋转锁回后闪当时的 root 旋转，再按锁定后的父骨骼重算子骨骼局部变换，
## 全局姿势仍是前后镜像，结束后也不会把 root 留在翻转状态。
func _make_forward_dodge(lib: AnimationLibrary) -> void:
	if not lib.has_animation("M2M_Dodge_back") or skeleton == null:
		return
	var src: Animation = lib.get_animation("M2M_Dodge_back")
	var out := Animation.new()
	out.length = src.length
	var bones: Array[int] = []
	for i in range(skeleton.get_bone_count()):
		bones.append(i)
	var rot_tracks := {}
	var pos_tracks := {}
	for i in bones:
		var bn := skeleton.get_bone_name(i)
		var rt := out.add_track(Animation.TYPE_ROTATION_3D)
		out.track_set_path(rt, NodePath("Armature/Skeleton3D:" + bn))
		rot_tracks[i] = rt
		if bn == "pelvis":
			var pt := out.add_track(Animation.TYPE_POSITION_3D)
			out.track_set_path(pt, NodePath("Armature/Skeleton3D:" + bn))
			pos_tracks[i] = pt
	var mirror := Basis(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, -1))
	var fps := 30.0
	var steps := int(ceil(src.length * fps))
	var saved := []
	for i in range(skeleton.get_bone_count()):
		saved.append([skeleton.get_bone_pose_position(i), skeleton.get_bone_pose_rotation(i), skeleton.get_bone_pose_scale(i)])
	for s in range(steps + 1):
		var t := minf(float(s) / fps, src.length)
		_apply_anim_pose(src, t)
		var globals: Array[Transform3D] = []
		for i in bones:
			globals.append(skeleton.get_bone_global_pose(i))
		var mirrored: Array[Transform3D] = []
		for g in globals:
			var mb := mirror * g.basis * mirror
			var mo := mirror * g.origin
			mirrored.append(Transform3D(mb, mo))
		# 骨骼按父先子后排列。root 用后闪自己的旋转，避免镜像把 root 翻面后残留到后续动作。
		var corrected: Array[Transform3D] = []
		corrected.resize(bones.size())
		for i in bones:
			var parent := skeleton.get_bone_parent(i)
			var local := mirrored[i]
			if parent >= 0:
				local = corrected[parent].affine_inverse() * mirrored[i]
			if skeleton.get_bone_name(i) == "root":
				var keep := Transform3D(Basis(skeleton.get_bone_pose_rotation(i)), skeleton.get_bone_pose_position(i))
				local = keep
			if parent < 0:
				corrected[i] = local
			else:
				corrected[i] = corrected[parent] * local
			var q := local.basis.get_rotation_quaternion()
			out.rotation_track_insert_key(rot_tracks[i], t, q)
			if pos_tracks.has(i):
				out.position_track_insert_key(pos_tracks[i], t, local.origin)
	for i in range(skeleton.get_bone_count()):
		skeleton.set_bone_pose_position(i, saved[i][0])
		skeleton.set_bone_pose_rotation(i, saved[i][1])
		skeleton.set_bone_pose_scale(i, saved[i][2])
	if not lib.has_animation("Dodge_Forward"):
		lib.add_animation("Dodge_Forward", out)

func _apply_anim_pose(a: Animation, t: float) -> void:
	for tr in range(a.get_track_count()):
		var bone := str(a.track_get_path(tr)).get_slice(":", 1)
		var i := skeleton.find_bone(bone)
		if i < 0:
			continue
		if a.track_get_type(tr) == Animation.TYPE_ROTATION_3D:
			skeleton.set_bone_pose_rotation(i, a.rotation_track_interpolate(tr, t))
		elif a.track_get_type(tr) == Animation.TYPE_POSITION_3D:
			skeleton.set_bone_pose_position(i, a.position_track_interpolate(tr, t))

func _find_anim(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var r := _find_anim(c)
		if r != null:
			return r
	return null

func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n
	for c in n.get_children():
		var r := _find_skeleton(c)
		if r != null:
			return r
	return null

func _collect_meshes(n: Node) -> void:
	if n is MeshInstance3D:
		meshes.append(n)
	for c in n.get_children():
		_collect_meshes(c)

func has(name: String) -> bool:
	return anim != null and anim.has_animation(name)

func anim_length(name: String) -> float:
	if not has(name):
		return 0.0
	return anim.get_animation(name).length

func current() -> String:
	return anim.current_animation if anim != null else ""

func is_playing() -> bool:
	return anim != null and anim.is_playing()

## 把道具挂到骨骼上。offset 在骨骼局部空间。
func attach_prop(path: String, bone: String, scale_factor: float = 1.0, offset: Transform3D = Transform3D.IDENTITY, key: String = "") -> Node3D:
	if skeleton == null:
		return null
	var att := BoneAttachment3D.new()
	skeleton.add_child(att)
	att.bone_name = bone
	var packed: PackedScene = load(path)
	var p: Node3D = packed.instantiate()
	p.transform = offset
	p.scale = Vector3.ONE * scale_factor
	att.add_child(p)
	var prop_key := key if key != "" else path
	props[prop_key] = p
	# GL Compatibility 下，开着方向光阴影时，侧移中横过来的剑会被画成发白、边缘发虚的长条。
	# 剑改为不受光照和阴影影响，保留原贴图。
	if prop_key == "sword":
		# 保留贴图，剑柄/护手才能辨认；只关光照与投影（与 boss_sword 一致）。
		_make_unshaded(p, Color.WHITE, true)
	# Boss 的剑若也改成深钢色，快刀接触帧会变成压在玩家身上的一块深色板，刀形看不清。
	# Boss 剑保留原贴图，只关光照和投影。
	if prop_key == "boss_sword":
		_make_unshaded(p, Color.WHITE, true)
	# 侧移时左手圆盾正对镜头，浅色盾面会糊成一块发白的团。
	# 改成不受光照的木色，并关掉盾的投影，让盾的圆边能看清。
	if prop_key == "shield":
		_make_unshaded(p, Color(0.42, 0.36, 0.28))
	_cache_prop_materials(prop_key, p)
	return p

func _cache_prop_materials(key: String, n: Node) -> void:
	var mats: Array = []
	var cols: Array = []
	_collect_prop_mats(n, mats, cols)
	_prop_mats[key] = mats
	_prop_base_colors[key] = cols

func _collect_prop_mats(n: Node, mats: Array, cols: Array) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		for s in range(mi.mesh.get_surface_count()):
			var mat := mi.get_surface_override_material(s)
			if mat == null:
				mat = mi.get_active_material(s)
			if mat is BaseMaterial3D:
				var bm := mat as BaseMaterial3D
				mats.append(bm)
				cols.append(bm.albedo_color)
	for c in n.get_children():
		_collect_prop_mats(c, mats, cols)

## 武器剑身发光：高辨识度招式信号集中在剑刃，不把角色本体染成纯色塑料。
func set_prop_glow(key: String, color: Color, strength: float) -> void:
	if not _prop_mats.has(key):
		return
	var mats: Array = _prop_mats[key]
	var cols: Array = _prop_base_colors[key]
	var k := clampf(strength, 0.0, 1.5)
	for i in range(mats.size()):
		var bm: BaseMaterial3D = mats[i]
		var base_col: Color = cols[i]
		if k <= 0.01:
			bm.albedo_color = base_col
			bm.emission_enabled = false
		else:
			var boost := 1.0 + k * 0.75
			var target := Color(color.r * boost, color.g * boost, color.b * boost, base_col.a)
			bm.albedo_color = base_col.lerp(target, clampf(k * 0.72, 0.0, 0.90))
			if bm.shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED:
				bm.emission_enabled = true
				bm.emission = color
				bm.emission_energy_multiplier = k * 1.4

func clear_prop_glow(key: String) -> void:
	set_prop_glow(key, Color.WHITE, 0.0)

func _make_unshaded(n: Node, col: Color = Color(0.20, 0.22, 0.26), keep_texture: bool = false) -> void:
	if n is MeshInstance3D:
		var mi := n as MeshInstance3D
		mi.lod_bias = 128.0
		for s in range(mi.mesh.get_surface_count()):
			var mat := mi.get_active_material(s)
			if mat is BaseMaterial3D:
				var bm := (mat as BaseMaterial3D).duplicate()
				bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				bm.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
				# 剑的图集是灰渐变。侧移时剑横过来，浅色纯色剑身会变成一块发虚的浅灰。
				# 改成深钢色，横过来时轮廓仍能和地面、距离环分开。
				if not keep_texture:
					bm.albedo_texture = null
					bm.albedo_color = col
				mi.set_surface_override_material(s, bm)
				# 侧移时横过来的剑会在地上投出一条发虚的长影，看起来像剑本身糊掉。
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in n.get_children():
		_make_unshaded(c, col, keep_texture)

## 外观调色：把所有表面的 albedo 乘上 mult（可大于 1 提亮），再按 mix 比例混向 tint。只改外观。
func recolor(mult: Color, tint: Color = Color.WHITE, mix: float = 0.0) -> void:
	for m in meshes:
		for s in range(m.mesh.get_surface_count()):
			var mat := m.get_surface_override_material(s)
			if mat is BaseMaterial3D:
				var bm := mat as BaseMaterial3D
				var c := bm.albedo_color
				c = Color(c.r * mult.r, c.g * mult.g, c.b * mult.b, c.a)
				if mix > 0.0:
					c = c.lerp(Color(tint.r, tint.g, tint.b, c.a), mix)
				bm.albedo_color = c

func set_prop_visible(key: String, v: bool) -> void:
	if props.has(key):
		(props[key] as Node3D).visible = v

## 返回挂点道具上两个局部点在世界空间中的实时位置（用于贴合剑刃的刀光轨迹）。
func get_prop_world_points(key: String, local_a: Vector3, local_b: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	if not props.has(key):
		return out
	var p: Node3D = props[key]
	if not is_instance_valid(p) or not p.visible:
		return out
	var xf := p.global_transform
	out.append(xf * local_a)
	out.append(xf * local_b)
	return out

## 循环动作（待机、走、跑）。同一动作正在播时不重播。
func play(name: String, speed: float = 1.0, blend: float = 0.18) -> void:
	if not has(name):
		return
	if anim.current_animation == name and anim.is_playing() and segments.is_empty():
		anim.speed_scale = speed
		return
	segments.clear()
	anim.speed_scale = speed
	anim.play(name, blend)

## 一次性动作，整段拉伸/压缩到 duration 秒。
func play_once(name: String, duration: float = -1.0, blend: float = 0.1, from: float = 0.0) -> void:
	if not has(name):
		return
	var length := anim.get_animation(name).length
	var speed := 1.0
	if duration > 0.0:
		speed = maxf(length - from, 0.01) / duration
	segments.clear()
	anim.speed_scale = speed
	anim.play(name, blend)
	anim.seek(from, true)

## 分段播放：pts 为动画时间点，durs 为相邻两点之间希望占用的实际秒数。
## 例：pts=[0, 接触帧, 结尾]，durs=[前摇时长, 判定+后摇时长]，让挥砍接触帧正好落在判定开始。
func play_timed(name: String, pts: Array, durs: Array, blend: float = 0.08) -> void:
	if not has(name):
		return
	segments.clear()
	for i in range(durs.size()):
		var span: float = float(pts[i + 1]) - float(pts[i])
		var d: float = maxf(float(durs[i]), 0.01)
		segments.append([float(pts[i + 1]), maxf(span, 0.0) / d])
	seg_index = 0
	anim.play(name, blend)
	anim.seek(float(pts[0]), true)
	anim.speed_scale = segments[0][1] if not segments.is_empty() else 1.0

## 停在某个姿势（用于前摇蓄势）。
func pose_at(name: String, time: float, blend: float = 0.12) -> void:
	if not has(name):
		return
	segments.clear()
	anim.play(name, blend)
	anim.seek(time, true)
	anim.speed_scale = 0.0

## 直接摆到指定动画时间，不重新混合，供按判定时刻驱动的挥砍使用。
func scrub(name: String, time: float) -> void:
	if not has(name):
		return
	segments.clear()
	# 精防会触发 hitstop。动画停住后，同一动作上只 seek 会改时间但不改骨骼，
	# 后续挥砍就停在上一刀末势。重新 play 后再 seek，姿势才会跟上。
	anim.play(name, 0.0)
	anim.seek(clampf(time, 0.0, anim_length(name)), true)
	anim.speed_scale = 0.0

func seek_ratio(r: float) -> void:
	if anim != null and anim.current_animation != "":
		anim.seek(anim_length(anim.current_animation) * r, true)


## Sword_Idle、Jog_Fwd 等 Quaternius 动作不写 spine_01。
## 前闪由后闪前后镜像生成，会把 spine_01 留在与静止姿势相反的弯曲上；
## 后续动作不覆盖这根骨头，所以前闪结束后会一直深弯腰。
## 当前动作没有 spine_01 轨道时，把它恢复成静止姿势。
var _spine01_tracked: Dictionary = {}

func _restore_untracked_spine() -> void:
	if skeleton == null or anim == null:
		return
	var cur := anim.current_animation
	if cur == "":
		return
	if not _spine01_tracked.has(cur):
		var tracked := false
		var a := anim.get_animation(cur)
		if a != null:
			for t in range(a.get_track_count()):
				if str(a.track_get_path(t)).get_slice(":", 1) == "spine_01":
					tracked = true
					break
		_spine01_tracked[cur] = tracked
	if bool(_spine01_tracked[cur]):
		return
	var i := skeleton.find_bone("spine_01")
	if i < 0:
		return
	skeleton.set_bone_pose_rotation(i, skeleton.get_bone_rest(i).basis.get_rotation_quaternion())

func freeze(time: float) -> void:
	if time <= 0.0:
		return
	freeze_left = maxf(freeze_left, time)

func _process(delta: float) -> void:
	if anim != null:
		if freeze_left > 0.0:
			freeze_left -= delta
			frozen = true
		else:
			frozen = false
			if not segments.is_empty():
				var pos := anim.current_animation_position
				while seg_index < segments.size() - 1 and pos >= float(segments[seg_index][0]) - 0.0001:
					seg_index += 1
				if seg_index < segments.size():
					anim.speed_scale = segments[seg_index][1]
				if seg_index >= segments.size() - 1 and pos >= float(segments[segments.size() - 1][0]) - 0.0001:
					var end_t: float = float(segments[segments.size() - 1][0])
					segments.clear()
					# 段落结束停在目标帧（避免一帧过冲），连招间隙不把 current_animation 放空。
					if hold_at_end and anim.current_animation != "":
						anim.speed_scale = 0.0
						anim.seek(minf(end_t, anim.current_animation_length), true)
			# speed_scale 为 0 时 advance 仍安全，姿势保持。
			if anim.speed_scale != 0.0 or not hold_at_end:
				anim.advance(delta)
				# 结束检查在 advance 之前，非循环动作会先越过目标帧，下一帧再被拉回。
				# 快刀前摇因此会先冲过接触 0.20，判定帧再弹回接触姿势。推进后立刻停在终点。
				if hold_at_end and not segments.is_empty() and anim.current_animation != "":
					var end_t: float = float(segments[segments.size() - 1][0])
					var looping := anim.get_animation(anim.current_animation).loop_mode != Animation.LOOP_NONE
					if not looping and seg_index >= segments.size() - 1 and anim.current_animation_position > end_t:
						segments.clear()
						anim.speed_scale = 0.0
						anim.seek(minf(end_t, anim.current_animation_length), true)
			elif anim.is_playing():
				# 保持激活，但不往前走时间。
				pass
		_restore_untracked_spine()
	if flash_timer > 0.0:
		flash_timer -= delta
		_apply()

func set_tint(color: Color, strength: float) -> void:
	tint = Color(color.r, color.g, color.b, strength)
	_apply()

func clear_tint() -> void:
	tint.a = 0.0
	_apply()

func flash(color: Color, time: float = 0.12, energy: float = 1.2) -> void:
	flash_color = color
	flash_timer = time
	flash_duration = maxf(time, 0.01)
	flash_energy = energy
	_apply()

func _apply() -> void:
	for m in meshes:
		for s in range(m.mesh.get_surface_count()):
			var mat := m.get_surface_override_material(s)
			if mat == null or not (mat is BaseMaterial3D):
				continue
			var bm := mat as BaseMaterial3D
			if flash_timer > 0.0:
				# 克制的短促受击/状态微光：保留铠甲明暗与立体层次，不再洗成死白纸片。
				var decay := pow(clampf(flash_timer / flash_duration, 0.0, 1.0), 1.35)
				bm.emission_enabled = true
				bm.emission = flash_color
				bm.emission_energy_multiplier = minf(flash_energy * 0.42, 0.62) * decay
			elif tint.a > 0.0:
				# 本体仅留极克制的轮廓气氛提亮，主预警信号交给剑身发光。
				bm.emission_enabled = true
				bm.emission = Color(tint.r, tint.g, tint.b)
				bm.emission_energy_multiplier = minf(tint.a * tint_strength_scale, 0.26)
			else:
				bm.emission_enabled = false
