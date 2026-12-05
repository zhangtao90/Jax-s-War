extends RefCounted
## Use a second skin on the same animated skeleton only when the tabletop
## viewer gets close. Distances are measured to the camera, not the player.
const DISTANCE := 16.
const NORMAL := preload("res://assets/actors/patrol_close.res")
const HEAVY := preload("res://assets/actors/patrol_heavy_close.res")

static func attach(branch: Node3D, heavy: bool) -> void:
	var far_mesh := branch.find_children("*","MeshInstance3D",true,false)[0] as MeshInstance3D
	var close := MeshInstance3D.new()
	close.name = "CloseDetail"
	close.mesh = HEAVY if heavy else NORMAL
	far_mesh.get_parent().add_child(close)
	close.transform = far_mesh.transform
	close.skin = far_mesh.skin
	close.skeleton = far_mesh.skeleton
	# Identical visibility origins prevent gaps where the two bounds would
	# otherwise straddle the distance cutoff during a pose.
	far_mesh.custom_aabb = AABB(Vector3(-2,-1,-2),Vector3(4,4,4))
	close.custom_aabb = far_mesh.custom_aabb
	close.visibility_range_end = DISTANCE
	far_mesh.visibility_range_begin = DISTANCE
	close.visibility_parent = close.get_path_to(far_mesh)

static func restore_range_parent(branch: Node3D) -> void:
	var far: GeometryInstance3D
	var close: GeometryInstance3D
	for mesh in branch.get_children():
		if mesh.visibility_range_begin > 0.:
			far = mesh
		elif mesh.visibility_range_end > 0.:
			close = mesh
	if close != null and far != null:
		close.visibility_parent = close.get_path_to(far)
