extends RefCounted
## Bake skinning once, keeping the original PBR attributes and imported LODs.
## Only the immutable standing templates are shared. Corpse poses are unique.

const DrawBatch := preload("res://game/actor_draw_batch.gd")
static var standing_cache := {}
static var geometry_cache := {}

class BakeJob:
	extends RefCounted
	var task_id := -1
	var recipient: WeakRef
	var entries: Array

static func relative_transform(node: Node3D, ancestor: Node3D) -> Transform3D:
	var result := Transform3D.IDENTITY
	while node != ancestor:
		result = node.transform * result
		node = node.get_parent() as Node3D
	return result

static func standing(model: PackedScene) -> Node3D:
	if not standing_cache.has(model):
		var source := model.instantiate() as Node3D
		DrawBatch.apply(source)
		if model == OutpostActor.PATROL or model == OutpostActor.HEAVY_PATROL:
			preload("res://game/guard_detail.gd").attach(source,model == OutpostActor.HEAVY_PATROL)
		var rig := source.find_child("Skeleton3D", true, false) as Skeleton3D
		var animator := source.find_child("AnimationPlayer", true, false) as AnimationPlayer
		var idle := animator.get_animation(&"idle")
		rig.reset_bone_poses()
		# Sample without entering a World3D or creating an active actor.
		for track in idle.get_track_count():
			var bone := rig.find_bone(idle.track_get_path(track).get_concatenated_subnames())
			if bone < 0:
				continue
			match idle.track_get_type(track):
				Animation.TYPE_POSITION_3D:
					rig.set_bone_pose_position(bone, idle.position_track_interpolate(track, 0.0))
				Animation.TYPE_ROTATION_3D:
					rig.set_bone_pose_rotation(bone, idle.rotation_track_interpolate(track, 0.0))
				Animation.TYPE_SCALE_3D:
					rig.set_bone_pose_scale(bone, idle.scale_track_interpolate(track, 0.0))
		var aim := rig.find_bone("aim")
		var arms := WeaponArms.new(rig, rig.find_bone("chest"), aim)
		var base := rig.get_bone_global_pose(aim)
		var forward := rig.get_bone_global_rest(aim).basis.inverse() * Vector3.FORWARD
		arms.apply(arms.aimed_pose(base, (base.basis*forward).normalized(),
			Vector3.FORWARD.lerp(Vector3.DOWN, .33).normalized(), 0.0))
		var frozen := capture(source)
		var entries := []
		for mesh: MeshInstance3D in frozen.get_children():
			entries.append({"mesh":mesh.mesh, "transform":mesh.transform,
				"shadow":mesh.cast_shadow, "layers":mesh.layers,
				"begin":mesh.visibility_range_begin, "end":mesh.visibility_range_end,"bounds":mesh.custom_aabb})
		standing_cache[model] = entries
		frozen.free()
		source.free()
	var result := Node3D.new()
	result.name = "StaticStanding"
	for entry: Dictionary in standing_cache[model]:
		var mesh := MeshInstance3D.new()
		mesh.mesh = entry.mesh
		mesh.transform = entry.transform
		mesh.cast_shadow = entry.shadow
		mesh.layers = entry.layers
		mesh.visibility_range_begin = entry.begin
		mesh.visibility_range_end = entry.end
		mesh.custom_aabb = entry.bounds
		result.add_child(mesh)
	preload("res://game/guard_detail.gd").restore_range_parent(result)
	return result

static func capture(branch: Node3D) -> Node3D:
	return make_visual(bake_snapshot(snapshot(branch)))

static func capture_async(branch: Node3D, recipient: WeakRef) -> BakeJob:
	# Copy pose/geometry on the main thread. The worker holds no actor nodes.
	var job := BakeJob.new()
	job.recipient = recipient
	job.entries = snapshot(branch)
	job.task_id = WorkerThreadPool.add_task(run_job.bind(job))
	return job

static func run_job(job: BakeJob) -> void:
	job.entries = bake_snapshot(job.entries)
	deliver.call_deferred(job)

static func deliver(job: BakeJob) -> void:
	if job.task_id < 0:
		return
	WorkerThreadPool.wait_for_task_completion(job.task_id)
	job.task_id = -1
	var actor := job.recipient.get_ref() as Node
	if actor != null and not actor.is_queued_for_deletion():
		actor.call("_commit_corpse", job.entries)
	job.entries.clear()
	job.recipient = null

static func cancel(job: BakeJob) -> void:
	# Reap tasks and their resource references before a session/renderer exits.
	if job.task_id >= 0:
		WorkerThreadPool.wait_for_task_completion(job.task_id)
		job.task_id = -1
	job.entries.clear()
	job.recipient = null

static func snapshot(branch: Node3D) -> Array:
	var entries := []
	for source: MeshInstance3D in branch.find_children("*", "MeshInstance3D", true, false):
		if source.mesh == null:
			continue
		entries.append({"name":source.name, "mesh":source.mesh if source.skin == null else null,
			"data":skin_data(source) if source.skin != null else {},
			"transform":relative_transform(source, branch),
			"shadow":source.cast_shadow, "layers":source.layers, "visible":source.visible,
			"begin":source.visibility_range_begin,"end":source.visibility_range_end,"bounds":source.custom_aabb})
	return entries

static func bake_snapshot(entries: Array) -> Array:
	for entry: Dictionary in entries:
		if not entry.data.is_empty():
			entry.data = deform_data(entry.data)
	return entries

static func make_visual(entries: Array) -> Node3D:
	var result := Node3D.new()
	result.name = "StaticPose"
	for entry: Dictionary in entries:
		var mesh := MeshInstance3D.new()
		mesh.name = entry.name
		# Rendering resources belong to the main thread, including headless
		# renderers. Workers produce arrays only, even for simultaneous deaths.
		mesh.mesh = mesh_from_data(entry.data) if entry.mesh == null else entry.mesh
		mesh.transform = entry.transform
		mesh.cast_shadow = entry.shadow
		mesh.layers = entry.layers
		mesh.visible = entry.visible
		mesh.visibility_range_begin = entry.begin
		mesh.visibility_range_end = entry.end
		mesh.custom_aabb = entry.bounds
		result.add_child(mesh)
	preload("res://game/guard_detail.gd").restore_range_parent(result)
	return result

static func bake(source: MeshInstance3D) -> ArrayMesh:
	return mesh_from_data(deform_data(skin_data(source)))

static func prepare_geometry(branch: Node3D) -> void:
	for source: MeshInstance3D in branch.find_children("*", "MeshInstance3D", true, false):
		if source.skin != null:
			geometry_sections(source.mesh)

static func geometry_sections(original: ArrayMesh) -> Array:
	if not geometry_cache.has(original):
		var sections := []
		for surface in original.get_surface_count():
			sections.append({"arrays":original.surface_get_arrays(surface),
				"primitive":original.surface_get_primitive_type(surface),
				"lods":DrawBatch.read_lods(original, surface)})
		geometry_cache[original] = sections
	return geometry_cache[original]

static func skin_data(source: MeshInstance3D) -> Dictionary:
	var original := source.mesh as ArrayMesh
	var rig := source.get_node(source.skeleton) as Skeleton3D
	var poses: Array[Transform3D] = []
	var normals: Array[Basis] = []
	for bind in source.skin.get_bind_count():
		var name := source.skin.get_bind_name(bind)
		var bone := rig.find_bone(name) if not name.is_empty() else source.skin.get_bind_bone(bind)
		var pose := rig.get_bone_global_pose(bone) * source.skin.get_bind_pose(bind)
		poses.append(pose)
		normals.append(pose.basis.inverse().transposed())
	var sections := []
	for surface in original.get_surface_count():
		var section: Dictionary = geometry_sections(original)[surface].duplicate()
		# Copy the array wrapper here; the worker duplicates mutable attributes.
		section.arrays = section.arrays.duplicate()
		section.material = source.get_active_material(surface)
		sections.append(section)
	return {"poses":poses, "normals":normals, "sections":sections}

static func deform_data(data: Dictionary) -> Dictionary:
	var poses: Array[Transform3D] = data.poses
	var normals: Array[Basis] = data.normals
	for section: Dictionary in data.sections:
		var arrays: Array = section.arrays
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX].duplicate()
		var directions: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL].duplicate()
		var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT].duplicate()
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		@warning_ignore("integer_division")
		var stride := bones.size()/vertices.size()
		for vertex in vertices.size():
			var position := Vector3.ZERO
			var normal := Vector3.ZERO
			var tangent := Vector3.ZERO
			var has_tangent := not tangents.is_empty()
			var original_tangent := Vector3(tangents[vertex*4], tangents[vertex*4+1],
				tangents[vertex*4+2]) if has_tangent else Vector3.ZERO
			for influence in stride:
				var at := vertex*stride+influence
				var weight := weights[at]
				if weight <= 0.0:
					continue
				var bind := bones[at]
				position += (poses[bind]*vertices[vertex])*weight
				if not directions.is_empty():
					normal += (normals[bind]*directions[vertex])*weight
				if has_tangent:
					tangent += (poses[bind].basis*original_tangent)*weight
			vertices[vertex] = position
			if not directions.is_empty():
				directions[vertex] = normal.normalized()
			if has_tangent:
				tangent = tangent.normalized()
				tangents[vertex*4] = tangent.x
				tangents[vertex*4+1] = tangent.y
				tangents[vertex*4+2] = tangent.z
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = directions
		arrays[Mesh.ARRAY_TANGENT] = tangents
		arrays[Mesh.ARRAY_BONES] = null
		arrays[Mesh.ARRAY_WEIGHTS] = null
	return data

static func mesh_from_data(data: Dictionary) -> ArrayMesh:
	var result := ArrayMesh.new()
	for section: Dictionary in data.sections:
		result.add_surface_from_arrays(section.primitive, section.arrays, [], section.lods)
		result.surface_set_material(result.get_surface_count()-1, section.material)
	return result
