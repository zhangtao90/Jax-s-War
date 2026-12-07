extends Node3D
## A visual-only rig: no AI, collision, hit zones or mission actor registration.
const MODELS := [
	preload("res://assets/actors/scout.glb"),
	preload("res://assets/actors/patrol.glb"),
	preload("res://assets/actors/patrol_heavy.glb"),
]
static var unarmed_meshes := {}
var skeleton: Skeleton3D
var kind := 0
var armed := false
var fit_result_arms := false
var base_y := 0.

func _ready() -> void:
	var model: Node3D = MODELS[kind].instantiate()
	add_child(model)
	skeleton = model.find_child("Skeleton3D",true,false) as Skeleton3D
	var animator := model.find_child("AnimationPlayer",true,false) as AnimationPlayer
	animator.stop()
	animator.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	skeleton.reset_bone_poses()
	if not armed:
		for node: MeshInstance3D in model.find_children("*","MeshInstance3D",true,false):
			if node.skin == null: continue
			if not unarmed_meshes.has(node.mesh):
				unarmed_meshes[node.mesh] = without_weapon(node)
			node.mesh = unarmed_meshes[node.mesh]
	if fit_result_arms:
		preload("res://game/result_arm_fit.gd").apply(skeleton,model)
	base_y = position.y

func without_weapon(node: MeshInstance3D) -> ArrayMesh:
	var hidden := {}
	for bind in node.skin.get_bind_count():
		var bone := node.skin.get_bind_name(bind)
		if bone.is_empty(): bone = skeleton.get_bone_name(node.skin.get_bind_bone(bind))
		if bone in [&"aim",&"magazine",&"emitter",&"rotor"]: hidden[bind] = true
	var output := ArrayMesh.new()
	for surface in node.mesh.get_surface_count():
		var arrays := node.mesh.surface_get_arrays(surface)
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var stride := 8 if node.mesh.surface_get_format(surface)&Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS else 4
		var kept := PackedInt32Array()
		for i in range(0,indices.size(),3):
			var weapon := true
			for corner in 3:
				var bound := false
				for slot in stride:
					var index := indices[i+corner]*stride+slot
					if weights[index]>.99 and hidden.has(bones[index]): bound = true
				weapon = weapon and bound
			if not weapon: kept.append_array(indices.slice(i,i+3))
		if kept.is_empty(): continue
		arrays[Mesh.ARRAY_INDEX] = kept
		output.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		output.surface_set_material(output.get_surface_count()-1,node.mesh.surface_get_material(surface))
	return output

func tilt(bone: String, axis: Vector3, amount: float) -> void:
	var index := bone_index(bone)
	if index<0: return
	var rest := skeleton.get_bone_global_rest(index)
	skeleton.set_bone_pose_rotation(index,skeleton.get_bone_pose_rotation(index)*
		Quaternion(rest.basis.inverse()*axis,amount))

func joint(bone: String) -> Vector3:
	return skeleton.get_bone_global_pose(bone_index(bone)).origin

func bone_index(bone: String) -> int:
	return skeleton.find_bone(bone)

func rest_forward() -> Vector3:
	return Vector3.FORWARD

func point_joint(bone: String, child: String, target: Vector3) -> void:
	var index := bone_index(bone)
	var pose := skeleton.get_bone_global_pose(index)
	var before := (joint(child)-pose.origin).normalized()
	var after := (target-pose.origin).normalized()
	pose.basis = Basis(Quaternion(before,after))*pose.basis
	var parent := skeleton.get_bone_parent(index)
	skeleton.set_bone_pose(index,skeleton.get_bone_global_pose(parent).affine_inverse()*pose)

func perform(win: bool, time: float) -> void:
	skeleton.reset_bone_poses()
	position.y = base_y
	var breath := sin(time*1.85+kind*.73)
	var shift := sin(time*1.03+kind*1.1)
	tilt("chest",Vector3.FORWARD,.018*shift if win else .035*sin(time))
	tilt("chest",Vector3.RIGHT,.018*breath if win else -.18)
	tilt("head",Vector3.RIGHT,-.014*breath if win else -.38-.04*sin(time*1.7))
	if win: tilt("head",Vector3.UP,.034*shift)
	for side in [".R",".L"]:
		var shoulder := joint("arm"+side)
		var sign_x := signf(shoulder.x)
		var elbow := shoulder+Vector3(sign_x*.07,-.25,.025+.012*breath) if win else shoulder+Vector3(sign_x*.09,-.23,.02)
		point_joint("arm"+side,"elbow"+side,elbow)
		var hand := joint("elbow"+side)+Vector3(-sign_x*.025,-.24,-.045+.009*shift) if win else \
			joint("elbow"+side)+Vector3(-sign_x*.04,-.22,-.035)
		point_joint("elbow"+side,"hand"+side,hand)
	skeleton.force_update_all_bone_transforms()

func sit(time: float) -> void:
	skeleton.reset_bone_poses()
	tilt("chest",Vector3.RIGHT,.10)
	tilt("chest",Vector3.FORWARD,.014*sin(time*1.6))
	for side in [".R",".L"]:
		var hip := joint("thigh"+side)
		var spread := signf(hip.x)*.035
		point_joint("thigh"+side,"shin"+side,hip+Vector3(spread,-.055,-.32))
		point_joint("shin"+side,"foot"+side,joint("shin"+side)+Vector3(0,-.32,.025))
	skeleton.force_update_all_bone_transforms()

func look_toward(target: Vector3, yaw_limit: float, pitch_limit: float) -> void:
	var head := bone_index("head")
	var pose := skeleton.get_bone_global_pose(head)
	var rest := skeleton.get_bone_global_rest(head)
	var toward := (skeleton.to_local(target)-pose.origin).normalized()
	var yaw := clampf(atan2(-toward.x,-toward.z),-yaw_limit,yaw_limit)
	var pitch := clampf(asin(toward.y),-pitch_limit,pitch_limit)
	pose.basis = Basis(Vector3.UP,yaw)*Basis(Vector3.RIGHT,pitch)*rest.basis
	var parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(head))
	skeleton.set_bone_pose(head,parent.affine_inverse()*pose)
	skeleton.force_update_all_bone_transforms()

func reach(side: String, target: Vector3, bend_hint: Vector3) -> void:
	# Solve a two-link chain so the hand remains on its handle/line as the torso leans.
	var shoulder := joint("arm"+side)
	var elbow := joint("elbow"+side)
	var wrist := joint("hand"+side)
	var a := shoulder.distance_to(elbow)
	var b := elbow.distance_to(wrist)
	var offset := skeleton.to_local(target)-shoulder
	var axis := offset.normalized()
	var distance := clampf(offset.length(),absf(a-b)+.001,a+b-.001)
	var bend := bend_hint.slide(axis).normalized()
	var along := (a*a+distance*distance-b*b)/(2.*distance)
	var elbow_at := shoulder+axis*along+bend*sqrt(maxf(0.,a*a-along*along))
	point_joint("arm"+side,"elbow"+side,elbow_at)
	point_joint("elbow"+side,"hand"+side,shoulder+axis*distance)

func parachute_pose(time: float, left: Vector3, right: Vector3) -> void:
	skeleton.reset_bone_poses()
	tilt("chest",Vector3.RIGHT,.08)
	for side in [".R",".L"]:
		var hip := joint("thigh"+side)
		var spread := signf(hip.x)*.09
		point_joint("thigh"+side,"shin"+side,hip+Vector3(spread,-.29,-.13))
		point_joint("shin"+side,"foot"+side,joint("shin"+side)+Vector3(0,-.29,.15+.034*sin(time*2.+spread*6.)))
	reach(".L",left,Vector3(-.75,-1,0))
	reach(".R",right,Vector3(.75,-1,0))
	skeleton.force_update_all_bone_transforms()

func ride_pose(time: float, motion: float, left: Vector3, right: Vector3) -> void:
	sit(time)
	tilt("chest",Vector3.RIGHT,-.04-.17*motion)
	reach(".L",left,Vector3(-.5,-1,0))
	reach(".R",right,Vector3(.5,-1,0))
	skeleton.force_update_all_bone_transforms()
