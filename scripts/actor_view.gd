extends Node3D
## 角色外观：加载 KayKit glb，挂武器，播放动画。缺失的表现用简单的位移/颜色补。

var anim: AnimationPlayer
var model: Node3D
var skeleton: Skeleton3D
var meshes: Array[MeshInstance3D] = []
var base_materials: Array[Material] = []
var tint: Color = Color(1, 1, 1, 0)
var flash_timer: float = 0.0
var flash_color: Color = Color.WHITE
var prop: Node3D

func setup(scene_path: String, scale_factor: float = 1.0) -> void:
	var packed: PackedScene = load(scene_path)
	model = packed.instantiate()
	model.scale = Vector3.ONE * scale_factor
	# KayKit 模型自身朝向 +Z，而角色逻辑朝向是 -Z；只转外观，不改判定用的朝向。
	model.rotation.y = PI
	add_child(model)
	anim = _find_anim(model)
	skeleton = _find_skeleton(model)
	_collect_meshes(model)
	for m in meshes:
		var mat := m.get_active_material(0)
		if mat != null:
			mat = mat.duplicate()
			m.set_surface_override_material(0, mat)
		base_materials.append(mat)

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

func attach_prop(path: String, bone: String, scale_factor: float = 1.0) -> void:
	if skeleton == null:
		return
	var att := BoneAttachment3D.new()
	skeleton.add_child(att)
	att.bone_name = bone
	var packed: PackedScene = load(path)
	prop = packed.instantiate()
	prop.scale = Vector3.ONE * scale_factor
	att.add_child(prop)

func play(name: String, speed: float = 1.0, blend: float = 0.12) -> void:
	if anim == null or not anim.has_animation(name):
		return
	if anim.current_animation == name and anim.is_playing():
		anim.speed_scale = speed
		return
	anim.speed_scale = speed
	anim.play(name, blend)

func play_once(name: String, duration: float = -1.0, blend: float = 0.08) -> void:
	if anim == null or not anim.has_animation(name):
		return
	var speed := 1.0
	if duration > 0.0:
		speed = anim.get_animation(name).length / duration
	anim.speed_scale = speed
	anim.play(name, blend)

func pause_anim() -> void:
	if anim != null:
		anim.pause()

func set_tint(color: Color, strength: float) -> void:
	tint = Color(color.r, color.g, color.b, strength)
	_apply()

func clear_tint() -> void:
	tint.a = 0.0
	_apply()

func flash(color: Color, time: float = 0.12) -> void:
	flash_color = color
	flash_timer = time
	_apply()

func _process(delta: float) -> void:
	if flash_timer > 0.0:
		flash_timer -= delta
		if flash_timer <= 0.0:
			_apply()

func _apply() -> void:
	for i in range(meshes.size()):
		var mat := meshes[i].get_surface_override_material(0)
		if mat == null or not (mat is BaseMaterial3D):
			continue
		var bm := mat as BaseMaterial3D
		if flash_timer > 0.0:
			bm.emission_enabled = true
			bm.emission = flash_color
			bm.emission_energy_multiplier = 1.2
		elif tint.a > 0.0:
			# 提示色只轻轻叠在材质上，保留明暗和姿势可读性。
			bm.emission_enabled = true
			bm.emission = Color(tint.r, tint.g, tint.b)
			bm.emission_energy_multiplier = tint.a * 0.22
		else:
			bm.emission_enabled = false
