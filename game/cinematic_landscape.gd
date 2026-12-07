extends Node3D
## Scenery that only exists while the intro camera can see outside the arena.
const Props := preload("res://game/cinematic_props.gd")
const CREST := Vector2(63.,51.)
const TRAIL := Vector2(-.821275,-.570532) # Unit vectors along and across the ridge.
const CROSS := Vector2(.570532,-.821275)
const CELL := 16.
var vertices := PackedVector3Array()
var indices := PackedInt32Array()
var nearby: Dictionary[Vector2i,PackedInt32Array] = {}
var track_marks: MultiMesh

func sample_mesh(mesh: Mesh) -> void:
	var arrays := mesh.surface_get_arrays(0)
	vertices = arrays[Mesh.ARRAY_VERTEX]
	indices = arrays[Mesh.ARRAY_INDEX]
	for i in range(0,indices.size(),3):
		var a := flat(vertices[indices[i]])
		var b := flat(vertices[indices[i+1]])
		var c := flat(vertices[indices[i+2]])
		var first := bucket(a.min(b).min(c))
		var last := bucket(a.max(b).max(c))
		for x in range(first.x,last.x+1):
			for z in range(first.y,last.y+1):
				var key := Vector2i(x,z)
				if not nearby.has(key): nearby[key] = PackedInt32Array()
				nearby[key].append(i)

static func flat(value: Vector3) -> Vector2:
	return Vector2(value.x,value.z)

static func bucket(p: Vector2) -> Vector2i:
	return Vector2i((p/CELL).floor())

func base_height(p: Vector2) -> float:
	var candidates: PackedInt32Array = nearby.get(bucket(p),PackedInt32Array())
	for i in candidates:
		var a := vertices[indices[i]]
		var b := vertices[indices[i+1]]
		var c := vertices[indices[i+2]]
		var ab := flat(b-a)
		var ac := flat(c-a)
		var ap := p-flat(a)
		var det := ab.cross(ac)
		if absf(det)<.0001: continue
		var v := ap.cross(ac)/det
		var w := ab.cross(ap)/det
		if v>=-.0001 and w>=-.0001 and v+w<=1.0001:
			return a.y+(b.y-a.y)*v+(c.y-a.y)*w
	return 0.

func stand_of_trees(snow: bool) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 157581
	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	var mesh: PrimitiveMesh
	if snow:
		var pine := CylinderMesh.new()
		pine.top_radius = 0.
		pine.bottom_radius = .58
		pine.height = 1.85
		pine.radial_segments = 6
		pine.rings = 1
		mesh = pine
	else:
		var canopy := SphereMesh.new()
		canopy.radius = .90
		canopy.height = 1.48
		canopy.radial_segments = 6
		canopy.rings = 2
		mesh = canopy
	var interval := 5 if snow else 6
	var radius := 115 if snow else 168
	for x in range(-radius,radius,interval):
		for z in range(-radius,radius,interval):
			var p := Vector2(x+rng.randf_range(-2.4,2.4),z+rng.randf_range(-2.4,2.4))
			var edge := maxf(absf(p.x),absf(p.y))
			var density := .80+.16*sin(p.x*.041+p.y*.028)*cos(p.y*.06)
			if edge<26.5 or rng.randf()>(.38 if snow else density): continue
			if snow:
				var d := p-CREST
				if d.dot(TRAIL)>-58. and d.dot(TRAIL)<22. and absf(d.dot(CROSS))<23.: continue
			elif absf(p.x)<4. or (edge<74. and base_height(p)<-.4): continue
			var size_ := rng.randf_range(.80,1.72) if snow else rng.randf_range(2.1,4.3)
			var y := base_height(p)
			var color := Color("#92a7a9").lerp(Color("#ebf2f2"),rng.randf()) if snow else \
				Color("#748e7d").lerp(Color("#efe6a8"),rng.randf())
			var basis := Basis(Vector3.UP,rng.randf()*TAU).scaled(Vector3(1.,2.1 if snow else 1.24,1.)*size_)
			transforms.append(Transform3D(basis,Vector3(p.x,y+size_*(1.65 if snow else .80),p.y)))
			colors.append(color)
			if snow:
				transforms.append(Transform3D(basis.scaled(Vector3(.72,.57,.72)),Vector3(p.x,y+size_*2.70,p.y)))
				colors.append(color.lerp(Color("#cdcfd2"),.33))
	var mat := Props.material(Color("#536c70") if snow else Color("#476139"),0.)
	mat.vertex_color_use_as_albedo = true
	mat.roughness = .95
	mat.metallic_specular = .08
	mesh.material = mat
	instances(mesh,transforms,colors)

func instances(mesh: Mesh, transforms: Array[Transform3D], colors: Array[Color]) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = transforms.size()
	for i in transforms.size():
		mm.set_instance_transform(i,transforms[i])
		mm.set_instance_color(i,colors[i])
	var node := MultiMeshInstance3D.new()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.multimesh = mm
	add_child(node)
	return mm

func ridge_point(along: float, across: float) -> Vector3:
	var p := CREST+TRAIL*along+CROSS*across
	var ground := base_height(p)
	if along < -55. or along > 20. or absf(across)>20.:
		return Vector3(p.x,ground,p.y)
	var weight := smoothstep(-55.,-40.,along)*(1.-smoothstep(4.,20.,along))*(1.-smoothstep(8.,20.,absf(across)))
	var summit := lerpf(29.,46.,smoothstep(-44.,-.5,along))-1.46*maxf(along-1.25,0.)
	summit += .22*sin(along*.67+across*.56)*sin(across*.9)-.041*across*across
	return Vector3(p.x,lerpf(ground,maxf(ground,summit),weight),p.y)

func trail_point(along: float) -> Vector3:
	return ridge_point(along,.8*sin((along+4.)*.112))

func build_ridge() -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const LENGTH := 76
	const WIDTH := 41
	for z in LENGTH:
		for x in WIDTH:
			var p := ridge_point(z-55.,x-20.)
			var edge := smoothstep(3.,19.,absf(x-20.))
			var variegation := .5+.5*sin(p.x*.37+p.z*.29)*sin(p.z*.31)
			var tint := Color("#e9f4fa").lerp(Color("#8c9fa9"),edge*(.20+.48*variegation))
			st.set_color(tint)
			st.add_vertex(p+Vector3.UP*.025)
	for z in LENGTH-1:
		for x in WIDTH-1:
			var i := z*WIDTH+x
			for index: int in [i,i+WIDTH,i+1,i+1,i+WIDTH,i+WIDTH+1]:
				st.add_index(index)
	st.generate_normals()
	var node := MeshInstance3D.new()
	node.mesh = st.commit()
	var mat := Props.material(Color.WHITE,0.)
	mat.vertex_color_use_as_albedo = true
	mat.roughness = .92
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	node.material_override = mat
	add_child(node)
	var ski_line := BoxMesh.new()
	ski_line.size = Vector3(.125,.018,.59)
	var tread_mat := Props.material(Color.WHITE,0.)
	tread_mat.vertex_color_use_as_albedo = true
	ski_line.material = tread_mat
	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	for i in 81:
		var at := -40.+i*.50
		for side in [-.54,.54]:
			var p := ridge_point(at,.8*sin((at+4.)*.112)+side)+Vector3.UP*.078
			var next := ridge_point(at+.5,.8*sin((at+4.5)*.112)+side)
			transforms.append(Transform3D(Basis.looking_at((next+Vector3.UP*.078-p).normalized()),p))
			colors.append(Color("#a6bec7"))
	track_marks = instances(ski_line,transforms,colors)
	track_marks.visible_instance_count = 0

func update_tracks(along: float) -> void:
	track_marks.visible_instance_count = clampi(floori((along+38.)*2.)*2,0,track_marks.instance_count)

static func extended_horizon(mesh: Mesh, biome: int) -> ArrayMesh:
	# Stitch new bands onto the actual last ring so its shape, tint and UVs
	# remain continuous at 190 m. This copy is only used by the intro.
	var arrays := mesh.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var triangles: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var count: int = [200,64,128][biome]
	var start := points.size()-count
	var uv_scale := .40 if biome==0 else .24
	var fog_tint: Color = [Color("#c1aa92"),Color("#5f6e50"),Color("#b8cdd6")][biome]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in points.size():
		st.set_color(colors[i])
		st.set_uv(uv[i])
		st.add_vertex(points[i])
	for index in triangles: st.add_index(index)
	for row in 3:
		var radius: float = [232.,355.,570.][row]
		for i in count:
			var edge := points[start+i]
			var p := flat(edge)*radius/190.
			var wave := sin(p.x*.032)+.46*cos(p.y*.047+p.x*.045)
			var relief := wave*4. if biome==0 else 8.+wave*9. if biome==1 else wave*8.
			var height := edge.y+relief*(row+1)*.42
			var tint := colors[start+i].lerp(fog_tint,(row+1)/4.)
			st.set_color(tint)
			st.set_uv(p*uv_scale)
			st.add_vertex(Vector3(p.x,height,p.y))
		for i in count:
			var a := start+row*count+i
			var b := start+row*count+(i+1)%count
			for index: int in [a,b,a+count,b,b+count,a+count]: st.add_index(index)
	st.generate_normals()
	if biome==1: st.generate_tangents()
	return st.commit()
