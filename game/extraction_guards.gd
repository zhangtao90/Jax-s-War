extends RefCounted
## Additional Hell sentries; choose distinct, reachable capsule-clear positions.
static func routes(arena: OutpostArena, existing: Array[PackedVector3Array]) -> Array[PackedVector3Array]:
	var result: Array[PackedVector3Array] = []
	var goal := arena.mission_goal()
	var points: Array[Vector3] = []
	var shape := CapsuleShape3D.new()
	shape.radius = OutpostActor.GUARD_RADIUS+.04
	shape.height = OutpostActor.GUARD_STAND_HEIGHT
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape=shape
	query.collision_mask=MeshTargets.STRUCTURE|MeshTargets.BOUNDARY
	for radius: float in [5.5,7.,4.,2.5]:
		for i in 32:
			var angle := TAU*i/32.
			var desired := goal+Vector3(cos(angle),0,sin(angle))*radius
			var cell := arena.nearest_cell(desired)
			if arena.grid.is_point_solid(cell): continue
			var p := arena.grid.get_point_position(cell)
			var at := arena.ground_point(Vector3(p.x,goal.y,p.y))
			if not at.is_finite() or at.distance_to(goal)>7.9 or at.distance_to(goal)<2.: continue
			if points.any(func(other: Vector3):return other.distance_to(at)<.7): continue
			if existing.any(func(path: PackedVector3Array):return path[0].distance_to(at)<.85): continue
			if arena.route(at,goal).is_empty(): continue
			query.transform=Transform3D(Basis.IDENTITY,at+Vector3.UP*(shape.height*.5+.065))
			if not arena.get_world_3d().direct_space_state.intersect_shape(query,1).is_empty(): continue
			points.append(at)
	if points.size()<2:
		return result
	var first := 0
	var second := 1
	var best := -INF
	for i in points.size():
		for j in range(i+1,points.size()):
			var score := points[i].distance_to(points[j])
			if score>best:
				best=score
				first=i
				second=j
	for index in [first,second]:
		var at := points[index]
		var end := at
		var distance := INF
		for candidate in points:
			var gap := at.distance_to(candidate)
			if gap>.7 and gap<2.2 and gap<distance and not arena.route(at,candidate).is_empty():
				end=candidate
				distance=gap
		# Stationary sentries remain valid on tiny platforms.
		result.append(PackedVector3Array([at,end]))
	return result
