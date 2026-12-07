extends RefCounted
## Refit the unarmed result models. The combat meshes and their grip binds are shared
## resources, so keep the shortened sleeves, wrists and bind poses in a separate skin.

class JointFit:
	var offset: Vector3
	var stretch := Basis.IDENTITY

static var fitted_meshes := {}

static func apply(rig: Skeleton3D, model: Node3D) -> void:
	var fits: Dictionary[int,JointFit] = {}
	var shift := Vector3.ZERO
	var shorter_rests: Dictionary[int,Transform3D] = {}
	var chain := ["arm","elbow","hand"]
	for i in chain.size():
		var left := rig.find_bone(chain[i]+".L")
		var basis := rig.get_bone_global_rest(left).basis
		var fit := JointFit.new()
		fit.offset = basis.inverse()*shift
		if i+1<chain.size():
			var child := rig.find_bone(chain[i+1]+".L")
			var rest := rig.get_bone_rest(child)
			var right := rig.get_bone_rest(rig.find_bone(chain[i+1]+".R")).origin.length()
			var ratio := right/rest.origin.length()
			var axis := rest.origin.normalized()
			var axial := axis*(ratio-1.)
			fit.stretch = Basis(Vector3.RIGHT+axial*axis.x,Vector3.UP+axial*axis.y,Vector3.BACK+axial*axis.z)
			shift += basis*rest.origin*(ratio-1.)
			rest.origin *= ratio
			shorter_rests[child] = rest
		fits[left] = fit
	for node: MeshInstance3D in model.find_children("*","MeshInstance3D",true,false):
		if node.skin==null: continue
		if not fitted_meshes.has(node.mesh):
			fitted_meshes[node.mesh] = refit_mesh(node,rig,fits)
		var fitted: Array = fitted_meshes[node.mesh]
		node.mesh = fitted[0]
		node.skin = fitted[1]
	for joint in shorter_rests:
		rig.set_bone_rest(joint,shorter_rests[joint])
	rig.reset_bone_poses()

static func refit_mesh(node: MeshInstance3D, rig: Skeleton3D, fits: Dictionary[int,JointFit]) -> Array:
	var skin := node.skin.duplicate() as Skin
	var deform: Dictionary[int,Transform3D] = {}
	var normal_deform: Dictionary[int,Basis] = {}
	for slot in skin.get_bind_count():
		var name := skin.get_bind_name(slot)
		var bone := skin.get_bind_bone(slot) if name.is_empty() else rig.find_bone(name)
		if not fits.has(bone): continue
		var fit := fits[bone]
		var bind := skin.get_bind_pose(slot)
		var moved_bind := bind
		moved_bind.origin -= fit.offset
		skin.set_bind_pose(slot,moved_bind)
		deform[slot] = moved_bind.affine_inverse()*Transform3D(fit.stretch,Vector3.ZERO)*bind
		normal_deform[slot] = deform[slot].basis.inverse().transposed()
	var mesh := ArrayMesh.new()
	for surface in node.mesh.get_surface_count():
		var arrays := node.mesh.surface_get_arrays(surface)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT] if arrays[Mesh.ARRAY_TANGENT]!=null else PackedFloat32Array()
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var flags: int = node.mesh.surface_get_format(surface)&Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS
		var stride := 8 if flags else 4
		for i in vertices.size():
			var p := vertices[i]
			var n := normals[i]
			var base_tangent := Vector3.ZERO if tangents.is_empty() else Vector3(tangents[4*i],tangents[4*i+1],tangents[4*i+2])
			var tangent := base_tangent
			var changed := false
			for j in stride:
				var index := i*stride+j
				var bind := bones[index]
				var weight := weights[index]
				if weight<=0. or not deform.has(bind): continue
				var transform := deform[bind]
				p += (transform*vertices[i]-vertices[i])*weight
				n += (normal_deform[bind]*normals[i]-normals[i])*weight
				tangent += (transform.basis*base_tangent-base_tangent)*weight
				changed = true
			if not changed: continue
			vertices[i] = p
			normals[i] = n.normalized()
			if not tangents.is_empty():
				tangent = tangent.slide(normals[i]).normalized()
				tangents[4*i] = tangent.x
				tangents[4*i+1] = tangent.y
				tangents[4*i+2] = tangent.z
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		if not tangents.is_empty(): arrays[Mesh.ARRAY_TANGENT] = tangents
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays,[],{},flags)
		mesh.surface_set_material(surface,node.mesh.surface_get_material(surface))
	return [mesh,skin]
