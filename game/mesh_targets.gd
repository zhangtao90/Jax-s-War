class_name MeshTargets
extends RefCounted
## Movement and animated clearance use solid geometry; tiny visual debris can
## still be picked and hit without becoming a walking obstacle.

const STRUCTURE := 1
const RABBIT_BODY := 2
const CAMEL_BODY := 4
const BOUNDARY := 8
const MOVEMENT := STRUCTURE | RABBIT_BODY | CAMEL_BODY | BOUNDARY
const LEVEL := 16
const ENEMY := 32
const SCOUT := 64
const MASK := LEVEL | ENEMY
const COVER := STRUCTURE | LEVEL
const ENEMY_QUERY_CENTER := Vector3.UP*.85
const ENEMY_QUERY_RADIUS := 3.0

static func world_surface(arena: Node3D, spread := false) -> void:
	var faces := PackedVector3Array()
	var body := StaticBody3D.new()
	body.name = "VisibleArenaTriangles"
	body.collision_layer = LEVEL
	body.collision_mask = 0
	var parts := arena.get_children()
	for index in parts.size():
		var child := parts[index]
		if child is MeshInstance3D and child.is_visible_in_tree() and child.mesh != null:
			var xf: Transform3D = child.transform
			for v: Vector3 in child.mesh.get_faces():
				faces.append(xf * v)
		elif child is MultiMeshInstance3D and child.is_visible_in_tree() and child.multimesh != null:
			var multimesh: MultiMesh = child.multimesh
			var local_faces := multimesh.mesh.get_faces()
			for i in multimesh.instance_count:
				var xf: Transform3D = child.transform * multimesh.get_instance_transform(i)
				for v in local_faces:
					faces.append(xf * v)
		if spread and faces.size() >= 12000:
			body.add_child(collision(faces))
			faces.clear()
			await arena.get_tree().process_frame
	if not faces.is_empty():
		body.add_child(collision(faces))
	arena.add_child(body)

static func collision(faces: PackedVector3Array) -> CollisionShape3D:
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	shape.backface_collision = true
	var node := CollisionShape3D.new()
	node.shape = shape
	return node

static func dominant_bind(index: int, joints: PackedInt32Array, weights: PackedFloat32Array, stride: int) -> int:
	var start := index * stride
	for i in stride:
		if weights[start+i] > .999:
			return joints[start+i]
	return -1

## The character assets use one rig joint per vertex. Each batch's exact
## triangles can therefore move in joint space without re-skinning for each ray.
static func rigid_skin(mesh_node: MeshInstance3D) -> Dictionary:
	var groups := {}
	var mesh := mesh_node.mesh
	var skin := mesh_node.skin
	if skin == null or mesh == null:
		return groups
	for surface in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(surface)
		if arrays[Mesh.ARRAY_BONES] == null:
			continue
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var joints: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if verts.is_empty():
			continue
		@warning_ignore("integer_division")
		var stride := joints.size() / verts.size()
		if stride < 1:
			continue
		var bind_ids := PackedInt32Array()
		bind_ids.resize(verts.size())
		for i in verts.size():
			bind_ids[i] = dominant_bind(i, joints, weights, stride)
			if bind_ids[i] >= 0:
				verts[i] = skin.get_bind_pose(bind_ids[i]) * verts[i]
		for t in range(0, verts.size() if indices.is_empty() else indices.size(), 3):
			var a := t if indices.is_empty() else indices[t]
			var b := t+1 if indices.is_empty() else indices[t+1]
			var c := t+2 if indices.is_empty() else indices[t+2]
			var bind := bind_ids[a]
			if bind < 0 or bind_ids[b] != bind or bind_ids[c] != bind:
				continue
			if not groups.has(bind):
				groups[bind] = []
			var buffer: Array = groups[bind]
			buffer.append(verts[a])
			buffer.append(verts[b])
			buffer.append(verts[c])
			groups[bind] = buffer
	return groups

static func trace(world: World3D, from: Vector3, to: Vector3, mask := MASK) -> Dictionary:
	if from.distance_squared_to(to) < .000001:
		return {}
	var pick_bodies: Array[RID] = []
	if mask & ENEMY:
		# Exact skinned triangles are queried by pointer and player bullets.
		# Refresh only actors whose conservative bounds intersect this ray,
		# instead of moving every triangle collider on every physics tick.
		var tree := Engine.get_main_loop() as SceneTree
		for actor: OutpostActor in tree.get_nodes_in_group(OutpostActor.LIVE_BODY_GROUP):
			if not actor.is_guard or not actor.alive() or actor.get_world_3d() != world:
				continue
			var center := actor.global_position+ENEMY_QUERY_CENTER
			var nearest := Geometry3D.get_closest_point_to_segment(center, from, to)
			if center.distance_squared_to(nearest) <= ENEMY_QUERY_RADIUS*ENEMY_QUERY_RADIUS:
				actor.sync_visual_surface()
				var pick_body := actor.surfaces.get_rid()
				PhysicsServer3D.body_set_space(pick_body, world.space)
				pick_bodies.append(pick_body)
	var query := PhysicsRayQueryParameters3D.create(from, to, mask)
	var result := world.direct_space_state.intersect_ray(query)
	for pick_body in pick_bodies:
		PhysicsServer3D.body_set_space(pick_body, RID())
	return result
