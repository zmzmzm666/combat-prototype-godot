extends SceneTree
## 把指定动作定格在若干时间点，渲染成检查图。
## xvfb-run godot --path . --script res://scripts/tools/pose_sheet.gd -- outdir clip1,clip2
const ViewScript = preload("res://scripts/actor_view.gd")
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0] if args.size() > 0 else "/tmp/poses"
	DirAccess.make_dir_recursive_absolute(out)
	var clips: PackedStringArray = args[1].split(",") if args.size() > 1 else PackedStringArray()
	var vp := SubViewport.new()
	vp.size = Vector2i(420, 460)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.own_world_3d = true
	root.add_child(vp)
	var world := Node3D.new()
	vp.add_child(world)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.55, 0.58, 0.62)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.8, 0.8, 0.8)
	e.ambient_light_energy = 0.8
	env.environment = e
	world.add_child(env)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, 30, 0)
	world.add_child(light)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(3.6, 1.3, 0) if args.size() > 2 and args[2] == "side" else Vector3(0, 1.3, -3.6)
	cam.look_at(Vector3(0, 0.85, 0))
	var view: Node3D = ViewScript.new()
	world.add_child(view)
	view.setup("res://assets/models/quaternius/Superhero_Male_FullBody.gltf", 1.0)
	view.attach_prop("res://assets/models/sword_1handed.gltf", "hand_r", 0.6, Transform3D(Basis.from_euler(Vector3(deg_to_rad(90), deg_to_rad(90), 0)), Vector3.ZERO), "sword")
	var names := []
	if clips.is_empty():
		for n in view.anim.get_animation_list():
			if str(n).begins_with("M2M_"):
				names.append(str(n))
	else:
		for c in clips:
			names.append(c)
	for n in names:
		if not view.has(n):
			print("missing ", n)
			continue
		var length: float = view.anim_length(n)
		var shots := []
		for r in [0.0, 0.25, 0.5, 0.75, 0.98]:
			view.pose_at(n, length * r, 0.0)
			view.anim.advance(0.0)
			await process_frame
			await RenderingServer.frame_post_draw
			var img := vp.get_texture().get_image()
			shots.append(img)
		var sheet := Image.create(420 * shots.size(), 460, false, shots[0].get_format())
		for i in range(shots.size()):
			sheet.blit_rect(shots[i], Rect2i(0, 0, 420, 460), Vector2i(420 * i, 0))
		var fn: String = out + "/" + n.replace(" ", "_") + ".png"
		sheet.save_png(fn)
		print("saved ", fn, " len ", length)
	quit()
