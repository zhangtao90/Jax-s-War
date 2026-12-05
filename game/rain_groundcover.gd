extends RefCounted
## One triangle per blade, distributed over the whole ground under a hard budget.
const TILES := 8
const PER_TILE := 18
const EXTENT := 48.
const TRIANGLE_BUDGET := 16000

static func blade() -> ArrayMesh:
	var st:=SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# A leaning triangle retains a silhouette from above and at eye level.
	# Double-sided shading does not duplicate the mesh's triangle.
	var vertices := [Vector3(0,0,-.10),Vector3(0,0,.10),Vector3(.22,.30,0)]
	var normal: Vector3 = (vertices[2]-vertices[0]).cross(vertices[1]-vertices[0]).normalized()
	for j in 3:
		st.set_normal(normal)
		st.set_uv(Vector2(float(j)*.5,1. if j==2 else 0.))
		st.add_vertex(vertices[j])
	return st.commit()

static func build(arena:Node3D, obstacles:Array) -> void:
	var rng:=RandomNumberGenerator.new()
	rng.seed=78083
	var mat:=ShaderMaterial.new()
	mat.shader=preload("res://game/rain_grass.gdshader")
	var mesh:=blade()
	var root:=Node3D.new()
	root.name="LowRainforestGrass"
	root.set_meta("triangles_per_blade",1)
	root.set_meta("triangle_budget",TRIANGLE_BUDGET)
	arena.add_child(root)
	var count:=TILES*PER_TILE
	var candidates: Array[Dictionary] = []
	var seen := 0
	var selection_rng := RandomNumberGenerator.new()
	selection_rng.seed = 16481
	for tz in TILES:
		for tx in TILES:
			for j in PER_TILE:
				for i in PER_TILE:
					var x:= -24.+(tx*PER_TILE+i+rng.randf_range(.08,.92))*EXTENT/count
					var z:= -24.+(tz*PER_TILE+j+rng.randf_range(.08,.92))*EXTENT/count
					if absf(x-arena.river_center(z))<2.45:continue
					if arena.bridge_centers.any(func(c:Vector3):return absf(z-c.z)<arena.BRIDGE_WIDTH*.5+.25 and absf(x-c.x)<arena.CROSSING_HALF_LENGTH+.25):continue
					var p:=Vector2(x,z)
					if obstacles.any(func(b:Rect2):return b.grow(.06).has_point(p)):continue
					var basis:=Basis(Vector3.UP,rng.randf()*TAU).scaled_local(
						Vector3(rng.randf_range(.86,1.3),rng.randf_range(.88,1.10),rng.randf_range(.86,1.3)))
					var entry := {"tile":tz*TILES+tx,"transform":Transform3D(basis,Vector3(x,arena.height_at(x,z)-.015,z)),
						"custom":Color(rng.randf(),rng.randf(),0,1)}
					seen += 1
					if candidates.size() < TRIANGLE_BUDGET:
						candidates.append(entry)
					else:
						# Reservoir selection keeps far tiles represented when
						# a changed obstacle layout exposes more usable ground.
						var replace := selection_rng.randi_range(0,seen-1)
						if replace < TRIANGLE_BUDGET: candidates[replace] = entry
	for tz in TILES:
		for tx in TILES:
			var transforms: Array[Transform3D] = []
			var colors := PackedColorArray()
			for entry in candidates:
				if entry.tile != tz*TILES+tx: continue
				transforms.append(entry.transform)
				colors.append(entry.custom)
			if transforms.is_empty():continue
			var mm:=MultiMesh.new()
			mm.transform_format=MultiMesh.TRANSFORM_3D
			mm.use_custom_data=true
			mm.mesh=mesh
			mm.instance_count=transforms.size()
			for i in transforms.size():
				mm.set_instance_transform(i,transforms[i])
				mm.set_instance_custom_data(i,colors[i])
			var n:=MultiMeshInstance3D.new()
			n.multimesh=mm
			n.material_override=mat
			n.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			n.extra_cull_margin=.16
			root.add_child(n)
	root.set_meta("blades",candidates.size())
	root.set_meta("triangles",candidates.size())
