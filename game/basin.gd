extends Node3D
## The playable ground and the cut for its perimeter moat share one terrain mesh.

const WORLD_HALF := 25.0
const PLAY_HALF := 23.4
const MOAT_OUTER_BANK := 25.0
const MOAT_LEVEL := -.86
const MOAT_DEPTH := 2.35
const GRID := 65
const PHYSICS_GRID := 101
const SAND := Color("#d4bc98")
const ROCK := Color("#956c50")
const BEDDING := [Color("#ac815f"), Color("#b88d68"), Color("#a17254"),
	Color("#95654e"), Color("#ba9575"), Color("#a87858"), Color("#b28a6a")]

var ground: MeshInstance3D
var water: MeshInstance3D
var heights := PackedFloat32Array()
var obstacles: Array[Rect2] = []
var architecture: Dictionary[Material, SurfaceTool] = {}
var rng := RandomNumberGenerator.new()
var broad := FastNoiseLite.new()
var strata := FastNoiseLite.new()
var stone: StandardMaterial3D
var rock: StandardMaterial3D
var washes: StandardMaterial3D
var dark: StandardMaterial3D
var pale: StandardMaterial3D

func build(sand_scan: StandardMaterial3D, plaster: StandardMaterial3D, adobe: StandardMaterial3D) -> void:
	name = "Basin"
	rng.seed = 206172
	broad.seed = 9421
	broad.frequency = .066
	broad.fractal_octaves = 4
	strata.seed = 3617
	strata.frequency = .22
	strata.fractal_octaves = 3
	stone = sand_scan.duplicate() as StandardMaterial3D
	stone.albedo_color = Color.WHITE
	stone.vertex_color_use_as_albedo = true
	stone.uv1_triplanar = false
	stone.uv1_world_triplanar = false
	stone.uv1_scale = Vector3.ONE
	rock = sand_scan.duplicate() as StandardMaterial3D
	rock.albedo_color = Color.WHITE
	rock.vertex_color_use_as_albedo = true
	rock.uv1_scale = Vector3.ONE*.25
	rock.normal_scale = .48
	washes = stone.duplicate() as StandardMaterial3D
	washes.normal_enabled = false
	washes.ao_enabled = false
	washes.roughness_texture = null
	dark = adobe
	pale = plaster
	build_floor()
	build_moat()
	build_distance()
	build_outcrops()
	build_landmarks()
	for material in architecture:
		install_mesh("ArchitectureBatch",architecture[material].commit(),material)
	architecture.clear()
	build_scatter()
	_oasis_trees()
	build_limits()

func _oasis_trees()->void:
	var catalog:=preload("res://game/field_catalog.gd")
	for form in 3:
		var mm:=MultiMesh.new()
		mm.transform_format=MultiMesh.TRANSFORM_3D
		mm.mesh=catalog.mesh(0,3,form)
		mm.instance_count=4
		for i in 4:
			var a:=(i*3+form+.4)*TAU/12.
			var p:=Vector2(cos(a),sin(a))*22.1/maxf(absf(cos(a)),absf(sin(a)))
			mm.set_instance_transform(i,Transform3D(Basis(Vector3.UP,a).scaled_local(Vector3.ONE*(2.+i*.11)),Vector3(p.x,height_at(p.x,p.y),p.y)))
		var n:=MultiMeshInstance3D.new();n.name=catalog.TREES[0][form];n.multimesh=mm;n.material_override=catalog.material();add_child(n)

func height_at(x: float, z: float) -> float:
	var r := maxf(absf(x),absf(z))
	if r <= 9.0:
		return 0.0
	var broad_noise := broad.get_noise_2d(x,z)
	var erosion := strata.get_noise_2d(x,z)
	var drift := (.32*broad_noise+.16*erosion) * smoothstep(9.,18.,r)
	var inner_cut := smoothstep(PLAY_HALF,PLAY_HALF+1.25,r)
	var outer_cut := 1.0-smoothstep(MOAT_OUTER_BANK-.55,MOAT_OUTER_BANK,r)
	return drift*(1.0-smoothstep(21.5,PLAY_HALF,r))-MOAT_DEPTH*inner_cut*outer_cut

func floor_color(x: float, h: float, z: float) -> Color:
	var macro := broad.get_noise_2d(x+127.,z-64.)*.5+.5
	var radial := maxf(absf(x),absf(z))
	var bank := smoothstep(22.7,23.8,radial)*(1.0-smoothstep(24.2,25.0,radial))
	var wash := SAND.lerp(Color("#b99472"),macro*.62*smoothstep(8.5,13.,radial))
	# Dusty paths between the gate, well and the original outpost.
	var track := absf(x+1.8*sin((z+8.)*.14))
	var track_mark := (1.0-smoothstep(1.7,3.2,track))*smoothstep(6.,14.,absf(z))
	wash = wash.lerp(Color("#cbb495"),track_mark*.56)
	var band := .5 + .5 * sin(h*5.3 + .75*broad.get_noise_2d(x,z))
	return wash.lerp(Color("#655448").lerp(Color("#a38561"),.24+.52*band),bank*.92)

func install_mesh(label: String, mesh: Mesh, material: Material, at := Vector3.ZERO) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.name = label
	n.mesh = mesh
	n.material_override = material
	n.position = at
	add_child(n, true)
	return n

func install_solid(parent: Node3D, shape: Shape3D, layer: int) -> void:
	var static_body := StaticBody3D.new()
	static_body.collision_layer = layer
	static_body.collision_mask = 0
	var collision := CollisionShape3D.new()
	collision.shape = shape
	static_body.add_child(collision)
	parent.add_child(static_body)

func build_floor() -> void:
	# The visual mesh and the movement/nav mesh have separate budgets.
	# Keep the original spacing and diagonal on every walkable triangle.
	var visual_heights := sample_grid(GRID,WORLD_HALF,height_at)
	heights = sample_grid(PHYSICS_GRID,WORLD_HALF,height_at)
	var spacing := WORLD_HALF*2.0/(GRID-1)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for z in GRID:
		for x in GRID:
			var nx := visual_heights[z*GRID+maxi(x-1,0)]-visual_heights[z*GRID+mini(x+1,GRID-1)]
			var nz := visual_heights[maxi(z-1,0)*GRID+x]-visual_heights[mini(z+1,GRID-1)*GRID+x]
			var px := x*spacing-WORLD_HALF
			var pz := z*spacing-WORLD_HALF
			var h := visual_heights[z*GRID+x]
			surface.set_normal(Vector3(nx,spacing*2.0,nz).normalized())
			surface.set_uv(Vector2(px,pz)*.40)
			surface.set_color(floor_color(px,h,pz))
			surface.add_vertex(Vector3(px,h,pz))
	for z in GRID-1:
		for x in GRID-1:
			var a := z*GRID+x
			for index: int in [a,a+1,a+GRID,a+1,a+GRID+1,a+GRID]:
				surface.add_index(index)
	surface.generate_tangents()
	var mesh := surface.commit()
	ground = install_mesh("ContinuousFloor50m",mesh,stone)
	var shape := ground_shape(heights,PHYSICS_GRID,WORLD_HALF)
	shape.backface_collision = true
	install_solid(ground,shape,MeshTargets.STRUCTURE | MeshTargets.LEVEL)
	# Give the flat combat area volume so an overlapping low beam cannot
	# push a character through the zero-thickness terrain triangles.
	var foundation := Node3D.new()
	foundation.name = "CoreFoundation"
	foundation.position.y = -1.0
	add_child(foundation)
	var core := BoxShape3D.new()
	core.size = Vector3(18.0,2.0,18.0)
	install_solid(foundation,core,MeshTargets.STRUCTURE)

static func sample_grid(n: int,extent: float,sample_height: Callable) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	result.resize(n*n)
	var step := 2.*extent/(n-1)
	for z in n:
		for x in n:
			result[z*n+x] = sample_height.call(x*step-extent,z*step-extent)
	return result

static func ground_shape(samples: PackedFloat32Array,n: int,extent: float) -> ConcavePolygonShape3D:
	var step := 2.*extent/(n-1)
	var verts := PackedVector3Array()
	for z in n:
		for x in n:
			verts.append(Vector3(x*step-extent,samples[z*n+x],z*step-extent))
	var faces := PackedVector3Array()
	for z in n-1:
		for x in n-1:
			var a := z*n+x
			for ix: int in [a,a+1,a+n,a+1,a+n+1,a+n]:
				faces.append(verts[ix])
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	return shape

func rim_walkable(p: Vector2) -> bool:
	var edge := maxf(absf(p.x),absf(p.y))
	if edge >= PLAY_HALF:
		return false
	if edge < 21.4:
		return true
	var spacing := WORLD_HALF*2.0/(PHYSICS_GRID-1)
	var x := floori((p.x+WORLD_HALF)/spacing)
	var z := floori((p.y+WORLD_HALF)/spacing)
	var a := z*PHYSICS_GRID+x
	var h00 := heights[a]
	var h10 := heights[a+1]
	var h01 := heights[a+PHYSICS_GRID]
	var h11 := heights[a+PHYSICS_GRID+1]
	return maxf(Vector2(h10-h00,h01-h00).length(), Vector2(h11-h01,h11-h10).length()) < .86

func build_moat() -> void:
	# Both ends of the flat ring lie under the dry slopes. The terrain
	# naturally clips the shoreline on all four sides and at the corners.
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for radius: float in [PLAY_HALF,MOAT_OUTER_BANK]:
		for i in 4:
			var at := _ring_pt(i*100,radius)
			surface.set_normal(Vector3.UP)
			surface.set_uv(at)
			surface.add_vertex(Vector3(at.x,MOAT_LEVEL,at.y))
	for i in 4:
		var next := (i+1)%4
		for index: int in [i,next,i+4,next,next+4,i+4]:
			surface.add_index(index)
	surface.generate_tangents()
	var mesh := surface.commit()
	var material := ShaderMaterial.new()
	material.shader = preload("res://game/moat_water.gdshader")
	water = install_mesh("PerimeterMoat",mesh,material)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Pointing at water gets the visible surface. Only the independent
	# shoreline boundary, not the water plane, participates in movement.
	var shape := mesh.create_trimesh_shape()
	shape.backface_collision = true
	install_solid(water,shape,MeshTargets.LEVEL)

func _ring_pt(index: int, extent: float) -> Vector2:
	var t := (-1.0+float(index%100)*.02)*extent
	if index < 100:
		return Vector2(-extent,t)
	if index < 200:
		return Vector2(t,extent)
	if index < 300:
		return Vector2(extent,-t)
	return Vector2(-t,-extent)

func build_distance() -> void:
	# A low exterior apron fades into VST outside the opaque playable tile.
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings := [WORLD_HALF, 34.0, 49.0, 72.0, 112.0, 190.0]
	for radius: float in rings:
		for i in 200:
			var inner := _ring_pt(i*2,WORLD_HALF)
			var at := inner*(radius/WORLD_HALF)
			var fade := smoothstep(WORLD_HALF,72.,radius)
			var height := lerpf(height_at(inner.x,inner.y),-1.35+1.25*broad.get_noise_2d(at.x*.55,at.y*.55),fade)
			surface.set_uv(at*.40)
			var tint := floor_color(inner.x,height,inner.y).lerp(Color("#bba48c"),fade*.94)
			tint.a = preload("res://game/biome_horizon.gd").opacity(at)
			surface.set_color(tint)
			surface.add_vertex(Vector3(at.x,height,at.y))
	for row in rings.size()-1:
		for i in 200:
			var a := row*200+i
			var b := row*200+(i+1)%200
			for index: int in [a,b,a+200,b,b+200,a+200]:
				surface.add_index(index)
	surface.generate_normals()
	var material := preload("res://game/biome_horizon.gd").faded_material(washes)
	var node := install_mesh("HazeApron",surface.commit(),material)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _rock_mesh(seed_value: int, sectors := 15, detailed := true) -> ArrayMesh:
	var rand := RandomNumberGenerator.new()
	rand.seed = seed_value
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var profile := [Vector2(1.0,0.),Vector2(.98,.14),Vector2(.96,.29),Vector2(.82,.32),
		Vector2(.79,.57),Vector2(.71,.60),Vector2(.65,.88),Vector2(.52,.98)]
	if not detailed:
		profile = [Vector2(.95,.19)]
	var ribs := PackedFloat32Array()
	var tilt := PackedFloat32Array()
	for i in sectors:
		ribs.append(rand.randf_range(.79,1.21))
		tilt.append(rand.randf_range(-.028,.028))
	for row in profile.size():
		var contour: Vector2 = profile[row]
		for i in sectors:
			var theta := float(i)*TAU/sectors
			var radius := contour.x*ribs[i]
			var x := cos(theta)*radius+.11*contour.y
			var h := contour.y + tilt[i]*contour.y
			var z := sin(theta)*radius-.08*contour.y
			var tint: Color = BEDDING[(row+seed_value%3)%BEDDING.size()]
			surface.set_color(tint.lerp(ROCK,rand.randf_range(.04,.24)))
			surface.add_vertex(Vector3(x,h,z))
	var top := profile.size()*sectors
	surface.set_color(Color("#bd9876"))
	surface.add_vertex(Vector3(.1,1.0,-.09))
	surface.set_color(ROCK)
	surface.add_vertex(Vector3.ZERO)
	for i in sectors:
		var next := (i+1)%sectors
		for row in profile.size()-1:
			var a := row*sectors+i
			var b := row*sectors+next
			for index: int in [a,b,a+sectors,b,b+sectors,a+sectors]:
				surface.add_index(index)
		surface.add_index(top-sectors+i)
		surface.add_index(top-sectors+next)
		surface.add_index(top)
		surface.add_index(next)
		surface.add_index(i)
		surface.add_index(top+1)
	surface.generate_normals()
	return surface.commit()

func build_outcrops() -> void:
	# Preserve the original interior cover footprints and patrol clearance.
	# This is the seeded stream's state immediately after the old rim pass.
	rng.state = -1908209939862555650
	var variations: Array[ArrayMesh] = []
	for i in 6:
		variations.append(_rock_mesh(127+37*i))
	for mark: Vector2 in [Vector2(-20,-15),Vector2(19,-17),Vector2(-20,16),Vector2(20,8),
			Vector2(-15,-20),Vector2(15,19),Vector2(12,-20),Vector2(-20,-2)]:
		var y := height_at(mark.x,mark.y)-.30
		var rock_outcrop := install_mesh("BrokenScree",variations[rng.randi_range(0,5)],rock,Vector3(mark.x,y,mark.y))
		var extent := Vector3(rng.randf_range(1.17,2.65),rng.randf_range(1.10,3.28),rng.randf_range(1.35,2.9))
		rock_outcrop.scale = extent
		var collision := rock_outcrop.mesh.create_trimesh_shape()
		collision.backface_collision = true
		install_solid(rock_outcrop,collision,MeshTargets.STRUCTURE | MeshTargets.LEVEL)
		var p := Vector2(extent.x,extent.z)
		obstacles.append(Rect2(mark-p,p*2.0))

func _block(p: Vector3, size: Vector3, material: Material, solid := false) -> void:
	var box := BoxMesh.new()
	box.size = size
	if not architecture.has(material):
		var surface := SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		architecture[material] = surface
	architecture[material].append_from(box,0,Transform3D(Basis.IDENTITY,p))
	if solid:
		var node := Node3D.new()
		node.name = "SolidArchitecture"
		node.position = p
		add_child(node,true)
		var shape := BoxShape3D.new()
		shape.size = size
		install_solid(node,shape,MeshTargets.STRUCTURE | MeshTargets.LEVEL)
		var half := Vector2(size.x,size.z)*.5
		obstacles.append(Rect2(Vector2(p.x,p.z)-half,half*2.0))

func build_landmarks() -> void:
	# Preserve the interior ruins for cover. Leave the shoreline open.
	for xz: Vector2 in [Vector2(-15.5,-12.0),Vector2(17.3,2.7),Vector2(-14.2,15.4),Vector2(12.9,-17.6)]:
		var y := height_at(xz.x,xz.y)-.13
		var axis := 1.0 if xz.y > 0.0 else -1.0
		_block(Vector3(xz.x,y+1.03,xz.y),Vector3(4.4,2.06,.42),pale,true)
		_block(Vector3(xz.x+1.96,y+.68,xz.y+axis*1.41),Vector3(.48,1.36,2.45),dark,true)
		_block(Vector3(xz.x-1.48,y+.41,xz.y+axis*.98),Vector3(1.05,.82,1.04),dark,true)
		_block(Vector3(xz.x,y+2.08,xz.y),Vector3(4.55,.15,.48),pale)

func build_scatter() -> void:
	var pebbles := MultiMesh.new()
	pebbles.transform_format = MultiMesh.TRANSFORM_3D
	pebbles.mesh = _rock_mesh(154,6,false)
	pebbles.instance_count = 395
	for i in pebbles.instance_count:
		var radial := rng.randf_range(9.5,PLAY_HALF-1.0)
		var theta := rng.randf_range(0.0,TAU)
		var on := Vector2(cos(theta),sin(theta))
		on *= radial/maxf(absf(on.x),absf(on.y))
		var s := rng.randf_range(.07,.38) if i%7 else rng.randf_range(.38,.74)
		var scale_3d := Vector3(s,s*rng.randf_range(.32,.67),s*rng.randf_range(.54,1.11))
		var basis := Basis(Vector3.UP,rng.randf_range(-PI,PI)).scaled_local(scale_3d)
		pebbles.set_instance_transform(i,Transform3D(basis,Vector3(on.x,height_at(on.x,on.y)-.04,on.y)))
	var scatter := MultiMeshInstance3D.new()
	scatter.name = "ScreeScatter"
	scatter.multimesh = pebbles
	scatter.material_override = rock
	scatter.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(scatter)

func build_limits() -> void:
	# Stop actors at the wet drop. This layer never blocks aim or sight.
	for side: float in [-1.,1.]:
		for axis in 2:
			var fence := Node3D.new()
			fence.name = "PlayableLimit"
			fence.position = Vector3(side*PLAY_HALF,0.,0.) if axis == 0 else Vector3(0.,0.,side*PLAY_HALF)
			add_child(fence,true)
			var shape := BoxShape3D.new()
			var span := PLAY_HALF*2.0+.4
			shape.size = Vector3(.20,8.,span) if axis == 0 else Vector3(span,8.,.20)
			install_solid(fence,shape,MeshTargets.BOUNDARY)
