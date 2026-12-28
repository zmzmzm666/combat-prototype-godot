extends SceneTree
const ViewScript = preload("res://scripts/actor_view.gd")
func _initialize() -> void:
	call_deferred("_run")
func _run() -> void:
	var view: Node3D = ViewScript.new()
	root.add_child(view)
	view.setup("res://assets/models/quaternius/Superhero_Male_FullBody.gltf", 1.0)
	var sk: Skeleton3D = view.skeleton
	var pi := sk.find_bone("pelvis")
	for n in ["M2M_Jump_Start","M2M_NinjaJump_Start","M2M_Shield_Dash_RM","M2M_Dodge_back"]:
		if not view.has(n):
			print("missing ", n)
			continue
		var length: float = view.anim_length(n)
		var line: String = n + " len %.2f" % length
		for r in [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]:
			view.pose_at(n, length * r, 0.0)
			view.anim.advance(0.0)
			var p := sk.get_bone_global_pose(pi).origin
			line += " | %.2f:(%.2f,%.2f,%.2f)" % [r, p.x, p.y, p.z]
		print(line)
	quit()
