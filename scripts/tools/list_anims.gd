extends SceneTree
func _initialize() -> void:
	call_deferred("_run")
func _run() -> void:
	var names: Array = []
	for lp in ["res://assets/models/quaternius/UAL1_Standard.glb", "res://assets/models/quaternius/UAL2_Standard.glb"]:
		var src: Node = load(lp).instantiate()
		var ap := _find(src)
		print("=== ", lp, " ===")
		for n in ap.get_animation_list():
			print(n, " len=", snappedf(ap.get_animation(n).length, 0.01))
		src.free()
	# mesh2motion names after retarget would need skeleton; just list files
	quit(0)
func _find(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer: return n
	for c in n.get_children():
		var r := _find(c)
		if r: return r
	return null
