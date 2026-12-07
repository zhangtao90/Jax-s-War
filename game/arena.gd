class_name OutpostArena
extends Node3D

const Basin := preload("res://game/basin.gd")
const Catalog := preload("res://game/field_catalog.gd")
var field_inventory:Dictionary={}
const HALF := Vector2.ONE * Basin.PLAY_HALF
const CORE_HALF := Vector2(8.8, 6.8)
const RELAY := Vector3(1.34, 0, -4.70)
const START := Vector3(-21, 0, 21)
const ESCAPE := Vector3(21, 0, -21)
const ESCAPE_RADIUS := 1.65
const SECTOR_SPACING := 13.0
const STEP := .27
const NAV_CLEARANCE := .34
const SPAWN_SIDE := .78
const SPAWN_FRONT := .92
const SPAWN_WALL := .18

class CoverPocket:
	var hide: Vector3
	var peek: Vector3

var barriers: Array[Rect2] = []
var cover_pockets: Array[CoverPocket] = []
var cover_walls: Array[Rect2] = []
var basin: Basin
var grid := AStarGrid2D.new()
var rng := RandomNumberGenerator.new()
var stone: StandardMaterial3D
var render_side: StandardMaterial3D
var plaster: StandardMaterial3D
var pale: StandardMaterial3D
var wood: StandardMaterial3D
var ink: StandardMaterial3D
var rust: StandardMaterial3D
var canvas: StandardMaterial3D
var sage: StandardMaterial3D
var relay_light: MeshInstance3D
var relay_color: StandardMaterial3D
var sector_transforms: Array[Transform3D] = []
var sector_transform := Transform3D.IDENTITY
var sector_meshes: Array[MeshInstance3D] = []
var escape_color: StandardMaterial3D
var build_deferred := false

func _ready() -> void:
	if not build_deferred:
		prepare()

func prepare(progress := Callable()) -> void:
	rng.seed = 22750
	stone = scan_material("gravelly_sand", Color("#d4bd9d"), .40, .43)
	render_side = pigment(Color("#896146"))
	plaster = scan_material("yellow_plaster_02", Color("#efd5a9"), .55, .71)
	pale = scan_material("yellow_plaster_02", Color("#d4b697"), .60, .52)
	wood = pigment(Color("#674d37"))
	ink = pigment(Color("#343c3a"), .71)
	rust = pigment(Color("#a9532d"))
	canvas = pigment(Color("#b19361"))
	sage = pigment(Color("#766d45"))
	lighting()
	basin = Basin.new()
	add_child(basin)
	basin.build(stone, plaster, render_side)
	barriers.append_array(basin.obstacles)
	if progress.is_valid():
		progress.call(.26,"搭建沙漠地形")
		await get_tree().process_frame
	core_ground_detail()
	await build_settlements(progress)
	add_spawn_cover(mission_start(),Vector3.FORWARD,-1.)
	build_escape()
	if progress.is_valid():
		progress.call(.66,"建立场景碰撞")
		await get_tree().process_frame
	await MeshTargets.world_surface(self,progress.is_valid())
	if progress.is_valid():
		progress.call(.77,"计算导航和掩体")
		await get_tree().process_frame
	setup_grid()
	await setup_cover(progress.is_valid())

func build_settlements(progress := Callable()) -> void:
	# Keep the original central court; repeat its density across the basin.
	var centers: Array[Vector2i] = [Vector2i.ZERO]
	for z in range(-1, 2):
		for x in range(-1, 2):
			if x != 0 or z != 0:
				centers.append(Vector2i(x, z))
	for cell in centers:
		var at := Vector3(cell.x*SECTOR_SPACING, 0, cell.y*SECTOR_SPACING)
		at.y = basin.height_at(at.x, at.z)
		var quarter := posmod(cell.x+cell.y*2, 4)
		# Turn the southeast court toward the basin interior, clear of its rock.
		if cell == Vector2i(1, 1):
			quarter = 0
		sector_transform = Transform3D(Basis(Vector3.UP, quarter*PI*.5), at)
		sector_transforms.append(sector_transform)
		var sector:=sector_transforms.size()-1
		if sector%3==0:
			buildings()
			furniture(cell == Vector2i.ZERO)
		else:
			field_yard(0,sector)
		batch_sector()
		if progress.is_valid():
			progress.call(lerpf(.30,.64,float(sector_transforms.size())/centers.size()),"布置街区和掩体")
			await get_tree().process_frame
	sector_transform = Transform3D.IDENTITY

func field_item(theme:int,group:int,id:int,at:Vector3,size_:Vector3,collision:=true) -> void:
	var key:=Vector3i(theme,group,id)
	field_inventory[key]=int(field_inventory.get(key,0))+1
	var n:=part(Catalog.mesh(theme,group,id),at,Catalog.material())
	n.basis=n.basis.scaled_local(size_)
	if not collision:return
	# Include the base, not floating lights, smoke stacks or projecting eaves.
	var h:=size_.y*(.7 if group==0 else .72 if group==1 else .57)
	if group==0 and id in [0,3,4,6]:
		for sign_x:float in [-1.,1.]:
			block(at+Vector3(sign_x*size_.x*.36,h*.5,0),Vector3(size_.x*.16,h,size_.z*.68),wood,true).hide()
		block(at+Vector3.UP*size_.y*.76,Vector3(size_.x*.9,size_.y*.13,size_.z*.82),wood,true,false).hide()
	else:
		block(at+Vector3.UP*(h*.5),Vector3(size_.x*.90,h,size_.z*.80),wood,true).hide()

func field_yard(theme:int,sector:int) -> void:
	var cross:=sector%3==2
	var k:=sector-floori(sector/3.)-1
	var sites:Array=[Vector2(-2.55,-2.),Vector2(2.65,2.4)] if not cross else [Vector2(-2.85,1.8),Vector2(.65,-2.98)]
	if theme==0:sites.append(Vector2(-.1,-4.8) if not cross else Vector2(.2,4.9))
	var deck:=.18 if theme==2 else 0.
	if theme==2:
		block(Vector3(0,.09,0),Vector3(8.4,.18,8.),stone,true,true)
	for i in sites.size():
		var p:Vector2=sites[i]
		field_item(theme,0,(k*sites.size()+i)%9,Vector3(p.x,deck,p.y),Vector3(2.75+.30*i,2.+.25*((i+k)%3),2.4+.15*i))
	var pockets:Array=[Vector2(-4.4,0),Vector2(.35,2.25),Vector2(4.1,-.7),Vector2(-2.4,4.0),Vector2(2.15,-4.2),Vector2(4.75,4.)]
	if cross:pockets=[Vector2(3.8,2.5),Vector2(3.85,.45),Vector2(-.05,.86),Vector2(-3.86,-2.3),Vector2(.75,-4.5),Vector2(-3.4,4.4)]
	for i in (6 if theme==0 else 4):
		var p:Vector2=pockets[i]
		field_item(theme,1,(k*5+i)%9,Vector3(p.x,deck,p.y),Vector3(1.34+.12*(i%3),.87+.13*(i%2),.52))
	var goods:Array=[Vector2(-3.9,-3.85),Vector2(4.18,2.68),Vector2(-.2,-.9),Vector2(3.5,-3.8),Vector2(-3.8,2.5),Vector2(-5.4,-1.38),Vector2(5.2,.8),Vector2(.6,4.4)]
	for i in (8 if theme==0 else 5):
		var p:Vector2=goods[i]
		if cross:p.y=-p.y
		field_item(theme,2,(k*5+i)%15,Vector3(p.x,deck,p.y),Vector3(.72+.12*(i%3),.75+.13*(i%4),.73))

func batch_sector() -> void:
	# Merge static triangles by material within each sector, retaining culling
	# between sectors and the exact original collision shapes.
	var groups := {}
	for node in sector_meshes:
		if node == relay_light:
			continue
		for child in node.get_children():
			if child is StaticBody3D:
				child.reparent(self, true)
		if node.visible:
			var mat := node.material_override
			if not groups.has(mat):
				var surface := SurfaceTool.new()
				surface.begin(Mesh.PRIMITIVE_TRIANGLES)
				groups[mat] = surface
			for index in node.mesh.get_surface_count():
				groups[mat].append_from(node.mesh, index, node.transform)
		node.free()
	for mat: Material in groups:
		var batch := MeshInstance3D.new()
		batch.name = "SettlementBatch"
		batch.mesh = groups[mat].commit()
		batch.material_override = mat
		add_child(batch, true)
	sector_meshes.clear()

func ground_point(at: Vector3) -> Vector3:
	return Vector3(at.x, basin.height_at(at.x, at.z)+.04, at.z)

func mission_start() -> Vector3:
	return ground_point(START)

func mission_goal() -> Vector3:
	return ground_point(ESCAPE)

func at_extraction(at: Vector3) -> bool:
	return Vector2(at.x-ESCAPE.x,at.z-ESCAPE.z).length() < ESCAPE_RADIUS

func map_bounds() -> Rect2:
	return Rect2(-Vector2.ONE*Basin.WORLD_HALF,Vector2.ONE*Basin.WORLD_HALF*2.)

func camera_position(at: Vector3) -> Vector3:
	if map_bounds().has_point(Vector2(at.x,at.z)):
		at.y = maxf(at.y,basin.height_at(at.x,at.z)+.72)
	return at

func adaptive() -> bool:
	return false

func deferred_prepare() -> bool:
	return false

func mission_course() -> PackedVector3Array:
	return PackedVector3Array()

func add_spawn_cover(start: Vector3, forward: Vector3, exit_side: float, frontal := true) -> Array[MeshInstance3D]:
	# Leave the rear and one flank open. Both walls use the real collision
	# layer so guard sight, firing and character movement see the same cover.
	var right := forward.cross(Vector3.UP)
	var centers := [start-right*exit_side*SPAWN_SIDE+forward*.16]
	var spans := [right.abs()*SPAWN_WALL+forward.abs()*1.70]
	if frontal:
		centers.append(start+forward*SPAWN_FRONT)
		spans.append(right.abs()*(SPAWN_SIDE*2.+SPAWN_WALL)+forward.abs()*SPAWN_WALL)
	var bottoms: Array[float] = []
	var tops: Array[float] = []
	for i in centers.size():
		var center: Vector3 = centers[i]
		var size: Vector3 = spans[i]
		var low := start.y
		var high := start.y
		for x: float in [-.5,.5]:
			for z: float in [-.5,.5]:
				var at := center+Vector3(size.x*x,0,size.z*z)
				var h := ground_point(at).y
				if not is_finite(h):
					return []
				low = minf(low,h)
				high = maxf(high,h)
		var footprint := Rect2(Vector2(center.x-size.x*.5,center.z-size.z*.5),Vector2(size.x,size.z))
		if barriers.any(func(rect: Rect2): return rect.intersects(footprint)):
			return []
		bottoms.append(low-.22)
		tops.append(high+2.25)
	var walls: Array[MeshInstance3D] = []
	for i in centers.size():
		var center: Vector3 = centers[i]
		var size: Vector3 = spans[i]
		center.y = (tops[i]+bottoms[i])*.5
		size.y = tops[i]-bottoms[i]
		var wall_node := block(center,size,plaster,true,true)
		wall_node.name = "SpawnCoverFlank" if i == 0 else "SpawnCoverFront"
		walls.append(wall_node)
	return walls

func patrol_routes() -> Array[PackedVector3Array]:
	var base: Array[PackedVector3Array] = [
		PackedVector3Array([Vector3(1.20,0,-1.20), Vector3(2.74,0,-.03), Vector3(2.19,0,-2.41), Vector3(.30,0,-3.04)]),
		PackedVector3Array([Vector3(-5.41,0,-2.89), Vector3(-2.72,0,-3.47), Vector3(-1.63,0,-4.77), Vector3(-5.82,0,-4.87)]),
		PackedVector3Array([Vector3(5.72,0,1.65), Vector3(5.44,0,-.31), Vector3(6.65,0,-2.59), Vector3(6.51,0,2.85)]),
	]
	var routes: Array[PackedVector3Array] = []
	for xf in sector_transforms:
		for points in base:
			var points_world := PackedVector3Array()
			for point in points:
				var world := xf*point
				var id := nearest_cell(world)
				var snapped := grid.get_point_position(id)
				points_world.append(ground_point(Vector3(snapped.x, 0, snapped.y)))
			routes.append(points_world)
	return routes

func build_escape() -> void:
	var at := ground_point(ESCAPE)
	escape_color = pigment(Color("#79d5b1"))
	escape_color.emission_enabled = true
	escape_color.emission = Color("#79d5b1")
	escape_color.emission_energy_multiplier = .45
	var ring := TorusMesh.new()
	ring.inner_radius = 1.50
	ring.outer_radius = 1.64
	ring.rings = 48
	ring.ring_segments = 8
	var arrays := ring.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in vertices.size():
		vertices[i].y += basin.height_at(at.x+vertices[i].x,at.z+vertices[i].z)-at.y+.10
	arrays[Mesh.ARRAY_VERTEX] = vertices
	var contour := ArrayMesh.new()
	contour.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	part(contour, at, escape_color)
	for side: float in [-1., 1.]:
		pole(at+Vector3(side*1.7,0,-1.5), at+Vector3(side*1.7,2.8,-1.5), .065, wood)
		block(at+Vector3(side*1.7,2.35,-1.5), Vector3(.15,.27,.15), escape_color)
	block(at+Vector3(0,2.55,-1.5), Vector3(3.45,.48,.14), ink)
	plate(at+Vector3(0,2.56,-1.41), "撤离点", Color("#b3ffe1"), 0, .015)

func pigment(color: Color, rough := .93) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	return m

func scan_material(id: String, tint: Color, quant: float, bump: float) -> StandardMaterial3D:
	var m := pigment(tint)
	m.set_meta(&"arena_scan_material", true)
	var prefix := "res://assets/materials/" + id
	m.albedo_texture = load(prefix + "_diff_1k.jpg")
	m.normal_enabled = true
	m.normal_texture = load(prefix + "_nor_gl_1k.jpg")
	m.normal_scale = bump
	var arm := load(prefix + "_arm_1k.jpg") as Texture2D
	m.roughness_texture = arm
	m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	m.ao_enabled = true
	m.ao_texture = arm
	m.ao_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE * quant
	return m

func lighting(fog_density := .0042) -> void:
	var world_env := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = preload("res://game/virtual_sky.gd").build(0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#a5b6c0")
	env.ambient_light_energy = .61
	env.ambient_light_sky_contribution = 0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 3.5
	env.ssao_enabled = RenderingServer.get_current_rendering_method() == "forward_plus"
	env.ssao_radius = 1.25
	env.ssao_intensity = 1.65
	env.fog_enabled = true
	env.fog_density = fog_density
	env.fog_light_color = Color("#d4b69d")
	env.fog_sky_affect = 0.
	world_env.environment = env
	add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-51, -44, -8)
	sun.light_color = Color("#ffe0ae")
	sun.light_energy = 1.27
	sun.light_angular_distance = .8
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 64
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-34, 133, 10)
	fill.light_color = Color("#bfcedd")
	fill.light_energy = .17
	add_child(fill)

func part(mesh: Mesh, at: Vector3, mat: Material, turning := Vector3.ZERO) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.mesh = mesh
	n.material_override = mat
	n.transform = sector_transform * Transform3D(Basis.from_euler(turning), at)
	add_child(n)
	sector_meshes.append(n)
	return n

func solid_shape(on: MeshInstance3D, shape: Shape3D, layer: int) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	on.add_child(body)

func block(at: Vector3, size: Vector3, mat: Material, solid := false, nav := true, yaw := 0.0, layer := MeshTargets.STRUCTURE) -> MeshInstance3D:
	var box := BoxMesh.new()
	box.size = size
	var n := part(box, at, mat, Vector3(0, yaw, 0))
	if solid:
		var shape := BoxShape3D.new()
		shape.size = size
		solid_shape(n, shape, layer)
		if nav:
			assert(is_zero_approx(sin(yaw*2)), "Navigation cover uses quarter turns")
			var world := sector_transform*at
			var axes := n.basis
			var extent := axes.x.abs()*size.x + axes.z.abs()*size.z
			var bounds := Rect2(Vector2(world.x-extent.x/2, world.z-extent.z/2), Vector2(extent.x, extent.z))
			barriers.append(bounds)
			if at.y + size.y*.5 >= .80 and at.y - size.y*.5 < .15:
				cover_walls.append(bounds)
	return n

func pole(a: Vector3, b: Vector3, width: float, mat: Material, tops := 1.0) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = width
	mesh.top_radius = width * tops
	mesh.height = a.distance_to(b)
	mesh.radial_segments = 8
	mesh.rings = 1
	if desert_detail():
		mesh.radial_segments = 7 if width > .10 else 4
		mesh.rings = 0
		mesh.cap_bottom = width > .10
		mesh.cap_top = width > .035
	var p := part(mesh, (a+b)*.5, mat)
	p.basis = sector_transform.basis * Basis(Quaternion(Vector3.UP, (b-a).normalized()))
	return p

func desert_detail() -> bool:
	return true

# Painted/chipped details lie on an existing opaque face. No hidden box sides.
func face_mark(at: Vector3, size: Vector2, mat: Material, rotation_local := Vector3.ZERO) -> void:
	var quad := QuadMesh.new()
	quad.size = size
	part(quad, at, mat, rotation_local)

func pebble_mesh() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array[Vector3] = []
	for row in 3:
		for col in 7:
			var a := col * TAU / 7
			var r := rng.randf_range(.73, 1.22) * [.73, 1., .55][row] as float
			rings.append(Vector3(cos(a)*r, [-.31, .11, .46][row] + rng.randf_range(-.09, .09), sin(a)*r))
	for col in 7:
		surface.add_vertex(rings[7+col]-Vector3.UP*.16)
		surface.add_vertex(rings[7+(col+1)%7]-Vector3.UP*.16)
		surface.add_vertex(Vector3(.09,.52,-.08))
	surface.generate_normals()
	return surface.commit()

func core_ground_detail() -> void:
	for set_index in 4:
		var scatter := MultiMeshInstance3D.new()
		var data := MultiMesh.new()
		data.transform_format = MultiMesh.TRANSFORM_3D
		data.mesh = pebble_mesh()
		data.instance_count = 95
		scatter.multimesh = data
		scatter.material_override = pigment([Color("#ae8e6e"), Color("#a28568"), Color("#bd9c72"), Color("#816d56")][set_index])
		for i in data.instance_count:
			var s := rng.randf_range(.026, .095) if i > 16 else rng.randf_range(.082, .173)
			var pt := Vector3(rng.randf_range(-7.42, 7.42), s*.12, rng.randf_range(-5.65, 5.65))
			data.set_instance_transform(i, Transform3D(Basis(Vector3.UP, rng.randf()*TAU).scaled_local(Vector3(s, s*.75, s*.72)), pt))
		add_child(scatter)
	for i in 19:
		var x := -7.25 if i%2 else 7.25
		var at := Vector3(x + rng.randf_range(-.20, .20), 0, rng.randf_range(-5.50, 5.53))
		for j in 4:
			pole(at, at+Vector3(rng.randf_range(-.075,.075), rng.randf_range(.08,.23), rng.randf_range(-.09,.09)), .014, sage, .06)

func wall(x: float, z: float, w: float, d: float, h: float, mat: Material = null) -> void:
	if mat == null:
		mat = plaster
	block(Vector3(x, h*.5, z), Vector3(w, h, d), mat, true)
	block(Vector3(x, h+.035, z), Vector3(w+.075, .076, d+.066), pale)
	var horizontal := w > d
	var length := maxf(w, d)
	for i in maxi(2, int(length * 5)):
		var along := rng.randf_range(-length*.48, length*.48)
		var y := rng.randf_range(.08, h*.90)
		var depth := d*.5 if horizontal else w*.5
		var j := rng.randf_range(.07, .25)
		var center := Vector3(x+along, y, z+depth) if horizontal else Vector3(x+depth, y, z+along)
		var dimensions := Vector3(j, j*.40, .022) if horizontal else Vector3(.022, j*.38, j)
		if desert_detail():
			if i%2 == 0:
				face_mark(center+(Vector3.BACK if horizontal else Vector3.RIGHT)*.002,
					Vector2(j,dimensions.y),pale if i%4 else render_side,
					Vector3.ZERO if horizontal else Vector3.UP*PI*.5)
		else:
			block(center, dimensions, pale if i%4 else render_side, false, false)

func buildings() -> void:
	# Open-front building at left, a ruined court and a relay facade at the back.
	wall(-4.74, -1.93, 3.56, .31, 2.15)
	wall(-6.45, -.83, .29, 2.35, 1.87)
	wall(-3.05, -.97, .26, 1.64, 1.36)
	wall(-5.75, .37, 1.57, .29, .97)
	wall(-3.58, .37, .85, .29, .81)
	for i in 7:
		var x := -6.25 + i*.44
		pole(Vector3(x, 1.89, -2.10), Vector3(x, 1.89, -.94 - rng.randf()*.32), .062, wood)
	block(Vector3(-4.74, 1.99, -1.47), Vector3(3.55, .094, .94), wood)
	block(Vector3(-5.03, 1.19, -1.758), Vector3(.71, .53, .038), ink)
	block(Vector3(-5.03, .923, -1.718), Vector3(.81, .074, .13), wood)
	for i in 4:
		block(Vector3(-5.27+i*.163, 1.19, -1.725), Vector3(.032, .52, .030), wood)
	wall(5.07, -3.97, 2.52, .34, 1.97, pale)
	wall(3.92, -2.83, .34, 2.01, 1.74)
	wall(5.89, -2.08, .32, 1.22, 1.00)
	wall(5.09, -1.09, 1.97, .32, 1.18)
	wall(1.35, -5.42, 3.35, .30, 2.05)
	wall(-.38, -4.42, .27, 1.65, 1.41)
	wall(3.06, -5.01, .28, .82, 1.46)
	plate(Vector3(1.36, 1.51, -5.252), "哨站", Color("#473c2b"), 0, .007)
	wall(-.35, 1.21, 2.00, .36, .83)
	wall(-1.30, 1.77, .36, .94, .69)
	wall(3.22, 1.95, .32, 1.33, .98, pale)
	wall(-3.88, 3.61, 1.71, .38, .58)

func crate(p: Vector3, size: Vector3, mat: Material, solid := true) -> void:
	block(p, size, mat, solid)
	if desert_detail():
		for s in [-1.,1.]:
			var x: float = s*(size.x*.5-.082)
			face_mark(p+Vector3(x,0,size.z*.5+.002),Vector2(.096,size.y),wood)
			face_mark(p+Vector3(x,size.y*.5+.002,0),Vector2(.096,size.z),wood,Vector3.LEFT*PI*.5)
		for i in range(1,4):
			face_mark(p+Vector3(0,(i*.25-.5)*size.y,size.z*.5+.001),Vector2(size.x,.009),ink)
		return
	for s: int in [-1, 1]:
		var d := s * (size.x*.5-.082)
		block(p+Vector3(d, 0, size.z*.5+.018), Vector3(.096, size.y, .046), wood)
		block(p+Vector3(d, size.y*.5+.018, 0), Vector3(.096, .045, size.z), wood)
	for i in range(1, 4):
		block(p+Vector3(0, (i*.25-.5)*size.y, size.z*.5+.006), Vector3(size.x, .009, .019), ink)

func furniture(include_relay := true) -> void:
	crate(Vector3(4.99, .40, 3.40), Vector3(1.13, .80, 1.00), canvas)
	crate(Vector3(5.09, 1.00, 3.47), Vector3(.64, .40, .52), sage, false)
	crate(Vector3(-5.52, .34, 2.19), Vector3(.87, .68, .75), sage)
	crate(Vector3(-4.78, .25, 2.24), Vector3(.52, .50, .56), canvas)
	crate(Vector3(.40, .33, -2.28), Vector3(.78, .66, .80), canvas)
	crate(Vector3(2.57, .28, -3.58), Vector3(.56, .56, .73), sage)
	for i in 3:
		var p := Vector3(-2.06+i*.38, .385, -3.63 - .13*(i%2))
		pole(p-Vector3.UP*.376, p+Vector3.UP*.372, .172, rust if i%2 else sage)
		for y in [-.20, .21]:
			pole(p+Vector3.UP*(y-.018), p+Vector3.UP*(y+.018), .183, ink)
		block(p, Vector3(.34, .75, .34), ink, true).hide()
	for p: Vector3 in [Vector3(-6.90, 0, .91), Vector3(-2.22, 0, .91), Vector3(6.7, 0, -4.75)]:
		pole(p, p+Vector3.UP*2.31, .046, wood)
		pole(p+Vector3.UP*2.13-Vector3.RIGHT*.23, p+Vector3.UP*2.13+Vector3.RIGHT*.23, .030, wood)
	for i in range(10):
		var a := i/10.0
		var b := (i+1)/10.0
		pole(Vector3(lerpf(-6.90,-2.22,a),2.145-.36*sin(a*PI),.91),
			Vector3(lerpf(-6.90,-2.22,b),2.145-.36*sin(b*PI),.91), .012, ink)
	var canopy := PlaneMesh.new()
	canopy.size = Vector2(1.71, .82)
	var cloth := pigment(Color("#796244"))
	cloth.cull_mode = BaseMaterial3D.CULL_DISABLED
	part(canopy, Vector3(-5.15, 1.64, -.62), cloth, Vector3(.35, .05, 0))
	for pt: Vector3 in [Vector3(-6.00, 0, -.26), Vector3(-4.30, 0, -.26)]:
		pole(pt, pt+Vector3.UP*1.49, .027, wood)
	if include_relay:
		block(RELAY+Vector3.UP*.155, Vector3(.77,.31,.63), ink, true)
		block(RELAY+Vector3.UP*.44, Vector3(.48,.34,.41), sage)
		pole(RELAY+Vector3(.18,.53,0), RELAY+Vector3(.18,1.43,0), .017, ink, .50)
		pole(RELAY+Vector3(-.06,1.11,0), RELAY+Vector3(.38,1.11,0), .014, ink)
		relay_color = pigment(Color("#a65c39"))
		relay_color.emission_enabled = true
		relay_color.emission = Color("#f1a156")
		relay_color.emission_energy_multiplier = .65
		relay_light = block(RELAY+Vector3(0,.53,.217), Vector3(.23,.088,.020), relay_color)
		for x in [-.39,.39]:
			block(RELAY+Vector3(x,.017,.26), Vector3(.032,.034,.51), rust)
	plate(Vector3(4.92,.74,3.926), "补给", Color("#dec195"), 0, .006)

func plate(at: Vector3, value: String, color: Color, yaw: float, size: float) -> void:
	var label := Label3D.new()
	label.text = value
	label.font_size = 32
	label.pixel_size = size
	label.modulate = color
	label.outline_size = 0
	label.shaded = true
	label.transform = sector_transform * Transform3D(Basis(Vector3.UP, yaw), at)
	add_child(label)

func set_relay_open(open: bool) -> void:
	var color := Color("#8ce0c5") if open else Color("#f1a156")
	relay_color.albedo_color = color.darkened(.29)
	relay_color.emission = color

func setup_grid() -> void:
	var last := Vector2i(floor((HALF.x-.38)/STEP),floor((HALF.y-.38)/STEP))
	grid.region = Rect2i(-last,last*2+Vector2i.ONE)
	grid.cell_size = Vector2.ONE * STEP
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.update()
	for y in range(grid.region.position.y, grid.region.end.y):
		for x in range(grid.region.position.x, grid.region.end.x):
			var id := Vector2i(x,y)
			if not basin.rim_walkable(grid.get_point_position(id)):
				grid.set_point_solid(id)
	for bound in barriers:
		var patch := bound.grow(NAV_CLEARANCE)
		var start := Vector2i(ceil(patch.position.x/STEP),ceil(patch.position.y/STEP))
		var end := Vector2i(ceil(patch.end.x/STEP),ceil(patch.end.y/STEP))
		grid.fill_solid_region(Rect2i(start,end-start).intersection(grid.region))

func nearest_cell(point: Vector3) -> Vector2i:
	var guess := Vector2i((Vector2(point.x,point.z)/grid.cell_size).round())
	guess = guess.clamp(grid.region.position, grid.region.end - Vector2i.ONE)
	if not grid.is_point_solid(guess):
		return guess
	var best := guess
	var distance := INF
	for y in range(-5,6):
		for x in range(-5,6):
			var alt := guess+Vector2i(x,y)
			if not grid.is_in_boundsv(alt) or grid.is_point_solid(alt):
				continue
			var p := grid.get_point_position(alt)
			var squared := p.distance_squared_to(Vector2(point.x,point.z))
			if squared < distance:
				best = alt
				distance = squared
	return best

func route(from: Vector3, to: Vector3) -> PackedVector2Array:
	var start := Time.get_ticks_usec() if GuardProfile.active else 0
	var a := nearest_cell(from)
	var b := nearest_cell(to)
	var path := PackedVector2Array() if grid.is_point_solid(a) or grid.is_point_solid(b) else grid.get_point_path(a,b)
	if GuardProfile.active:
		GuardProfile.add_time(GuardProfile.ROUTE,start)
		GuardProfile.values[GuardProfile.ROUTES] += 1
	return path

func setup_cover(spread := false) -> void:
	# Sample both faces and both ends of each usable wall or crate. The guard
	# checks these pairs against the current clue and actual occlusion later.
	for wall in cover_walls.size():
		if spread and wall%24 == 0:
			await get_tree().process_frame
		var wall_bounds := cover_walls[wall]
		for along_x: bool in [true, false]:
			var tangent := Vector2.RIGHT if along_x else Vector2.DOWN
			var normal := Vector2(-tangent.y, tangent.x)
			var half_length := wall_bounds.size.dot(tangent)*.5
			var half_depth := absf(wall_bounds.size.dot(normal))*.5
			if half_length < .40:
				continue
			for face: float in [-1., 1.]:
				var row := wall_bounds.get_center() + normal*face*(half_depth+NAV_CLEARANCE+.14)
				for side: float in [-1., 1.]:
					var end := row + tangent*side*half_length
					for inset: float in [minf(.56, half_length*.8), minf(1.03, half_length*1.35)]:
						var hide := _cover_cell(end - tangent*side*inset)
						if not hide.is_finite():
							continue
						for offset: float in [.65, 1.05]:
							var peek := _cover_cell(end + tangent*side*offset)
							if not peek.is_finite():
								continue
							var link := route(hide, peek)
							var direct := hide.distance_to(peek)
							if link.is_empty() or direct < .64 or path_length(link) > direct+.55:
								continue
							var pocket := CoverPocket.new()
							pocket.hide = hide
							pocket.peek = peek
							cover_pockets.append(pocket)

func _cover_cell(point: Vector2) -> Vector3:
	var id := nearest_cell(Vector3(point.x, 0, point.y))
	var snapped := grid.get_point_position(id)
	if grid.is_point_solid(id) or snapped.distance_squared_to(point) > .28*.28:
		return Vector3.INF
	return ground_point(Vector3(snapped.x, 0, snapped.y))

static func path_length(points: PackedVector2Array) -> float:
	var length := 0.0
	for i in range(1, points.size()):
		length += points[i-1].distance_to(points[i])
	return length
