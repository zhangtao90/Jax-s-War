extends OutpostArena

const Terrain := preload("res://game/mr_terrain.gd")
const Layout := preload("res://game/mr_layout.gd")
const Blocks := preload("res://game/mr_blocks.gd")
const Biomes := preload("res://game/biome_arena.gd")
const PAD := Layout.HALF
const STAIR := Layout.STAIR_HALF_WIDTH

enum TerrainTheme { DESERT, JUNGLE, SNOW }
var layout: Layout
var sample_scenery := false
var live_tracking_space := false
var render_live_terrain := false
var live_obstacles := PackedVector3Array()
var theme_biome: int = TerrainTheme.DESERT
var deck_material: StandardMaterial3D
var roof_material: StandardMaterial3D
var foliage_material: StandardMaterial3D
var floor_heights := PackedFloat32Array()
var deck_sites: Array[Layout.Site] = []
var sheltered_course := PackedVector3Array()
var prepared := false
var prepare_error := ""
var cancelled := Callable()
var terrain_material: ShaderMaterial
var district_material: ShaderMaterial
var encounters: RefCounted

func _aborted() -> bool:
	if cancelled.is_valid() and cancelled.call():
		prepare_error = "已取消场景生成"
		return true
	return false

func adaptive() -> bool:
	return true

func deferred_prepare() -> bool:
	return true

func mission_start() -> Vector3:
	return ground_point(layout.start)

func mission_goal() -> Vector3:
	return ground_point(layout.goal)

func at_extraction(at: Vector3) -> bool:
	return at.distance_to(mission_goal()) < ESCAPE_RADIUS and absf(at.y-layout.goal.y) < .52

func map_bounds() -> Rect2:
	return layout.terrain.footprint()

func mission_course() -> PackedVector3Array:
	return layout.course if sheltered_course.is_empty() else sheltered_course

func camera_position(at: Vector3) -> Vector3:
	var h := _floor(Terrain.xz(at))
	if is_finite(h):
		at.y = maxf(at.y,h+2.4)
	return at

func _deck_rect(c: Vector2, half := PAD) -> Rect2:
	return Rect2(c-Vector2.ONE*half,Vector2.ONE*half*2.)

func _floor(p: Vector2) -> float:
	for site in deck_sites:
		if _deck_rect(Terrain.xz(site.center)).grow(.0001).has_point(p):
			return site.top
	for link in layout.links:
		for turn in link.turns:
			if _deck_rect(Terrain.xz(turn),Layout.LANDING_HALF).grow(.0001).has_point(p):
				return turn.y
		for flight in link.flights:
			var a := Terrain.xz(flight.a)
			var b := Terrain.xz(flight.b)
			var delta := b-a
			var t := (p-a).dot(delta)/delta.length_squared()
			if t >= -.0001 and t <= 1.0001 and absf((p-a).dot(delta.normalized().orthogonal())) <= STAIR+.0001:
				return lerpf(flight.a.y,flight.b.y,t)
	return layout.terrain.height(p)

func ground_point(at: Vector3) -> Vector3:
	return Terrain.point(Terrain.xz(at),_floor(Terrain.xz(at))+.04)

func _prepare_theme() -> void:
	stone = scan_material("gravelly_sand",Color("#dcc19a"),.47,.55)
	plaster = scan_material("yellow_plaster_02",Color("#efd5a9"),.55,.71)
	pale = scan_material("yellow_plaster_02",Color("#d4b697"),.60,.52)
	render_side = pigment(Color("#896146"))
	wood = pigment(Color("#674d37"))
	ink = pigment(Color("#343c3a"),.71)
	rust = pigment(Color("#a9532d"))
	canvas = pigment(Color("#b19361"))
	sage = pigment(Color("#766d45"))
	deck_material = scan_material("yellow_plaster_02",Color("#b68d69"),.75,.56)
	match theme_biome:
		TerrainTheme.JUNGLE:
			stone = scan_material("gravelly_sand",Color("#71835a"),.47,.45)
			wood = pigment(Color("#573b28"))
			plaster = pigment(Color("#70543a"))
			pale = pigment(Color("#a88250"))
			sage = pigment(Color("#556944"))
			deck_material = wood
			roof_material = pigment(Color("#a19350"))
			foliage_material = pigment(Color("#345a33"))
			Biomes.add_biome_lighting(self,Biomes.Kind.JUNGLE)
		TerrainTheme.SNOW:
			stone = pigment(Color("#e7eef2"),.92)
			plaster = pigment(Color("#68757e"))
			pale = pigment(Color("#b7c8d0"))
			sage = pigment(Color("#68747a"))
			deck_material = plaster
			roof_material = pigment(Color("#bdcdd5"))
			foliage_material = pigment(Color("#243e38"))
			Biomes.add_biome_lighting(self,Biomes.Kind.SNOW)
		_:
			lighting(.0015)
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = preload("res://game/mr_ground.gdshader")
	var colors: Array = [
		[Color("#a88554"),Color("#c5a670"),Color("#817768")],
		[Color("#52643a"),Color("#284b26"),Color("#6b7460")],
		[Color("#e0e9ed"),Color("#aec8d3"),Color("#7a898a")]][theme_biome]
	for i in 3:
		terrain_material.set_shader_parameter(["soil","accent","rock"][i],colors[i])
	district_material = terrain_material.duplicate()
	district_material.set_shader_parameter("soil",colors[0].lightened(.13))
	district_material.set_shader_parameter("accent",colors[1].lightened(.10))
	for child in get_children():
		if child is WorldEnvironment:
			child.environment.background_mode = Environment.BG_COLOR
			child.environment.background_color = Color(0,0,0,0)
			child.environment.sky = null
			if live_tracking_space:
				child.environment.fog_enabled = false

func prepare(progress := Callable()) -> void:
	rng.seed = 22750
	var measured := layout.terrain.physical_scale > 0.
	for site in layout.sites:
		if site.deck:
			deck_sites.append(site)
	_prepare_theme()
	var terrain_root := Node3D.new()
	terrain_root.name = "Terrain"
	add_child(terrain_root)
	if live_tracking_space:
		var ground := _body_for_faces(layout.terrain.faces,MeshTargets.STRUCTURE | MeshTargets.LEVEL)
		ground.name = "InputTerrainCollision"
		terrain_root.add_child(ground)
		if render_live_terrain:
			var display := MeshInstance3D.new()
			display.name = "ExtendedSceneTerrain"
			display.mesh = layout.terrain.mesh_for_display()
			display.material_override = terrain_material
			terrain_root.add_child(display)
		if not live_obstacles.is_empty():
			var walls := _body_for_faces(live_obstacles,MeshTargets.STRUCTURE | MeshTargets.LEVEL)
			walls.name = "ScannedObstacleCollision"
			terrain_root.add_child(walls)
	else:
		var display := MeshInstance3D.new()
		display.name = "InputTerrainMesh"
		display.mesh = layout.terrain.mesh_for_display()
		display.material_override = terrain_material
		display.add_child(_body_for_faces(layout.terrain.faces,MeshTargets.STRUCTURE | MeshTargets.LEVEL))
		terrain_root.add_child(display)
	if sample_scenery:
		_add_distant_scenery(terrain_root)
	_add_boundary()
	if progress.is_valid():
		progress.call(.47,"布置街区和楼梯")
		await get_tree().process_frame
	for index in layout.blocks.size():
		if _aborted(): return
		var p := layout.blocks[index]
		sector_transform = Transform3D(Basis.IDENTITY,p)
		sector_transforms.append(sector_transform)
		if theme_biome == TerrainTheme.DESERT:
			buildings()
			furniture(false)
		else:
			# The theme variants share the baked corner envelopes and central aisle.
			var plot := Layout.Site.new()
			plot.center = p
			plot.template = [2,3,4][index%3]
			plot.quarter = index%4
			_street_block(plot)
		batch_sector()
		if progress.is_valid():
			await get_tree().process_frame
	sector_transform = Transform3D.IDENTITY
	for i in layout.sites.size():
		if _aborted(): return
		var site := layout.sites[i]
		var is_goal := i == layout.sites.size()-1
		if site.deck:
			_platform(site.center,PAD,site.opens)
		elif measured:
			_paved_plot(site)
		if measured or site.deck or is_goal:
			_street_block(site)
		batch_sector()
		if measured and progress.is_valid() and i%6 == 0:
			progress.call(lerpf(.47,.66,float(i)/layout.sites.size()),"布置街区和楼梯")
			await get_tree().process_frame
	for link in layout.links:
		if _aborted(): return
		for flight in link.flights:
			_stair(flight)
		for i in link.turns.size():
			var at := link.turns[i]
			var prior := link.a if i == 0 else link.turns[i-1]
			var next := link.b if i == link.turns.size()-1 else link.turns[i+1]
			var opens: Array[Vector2] = [Terrain.xz(prior-at).normalized(),Terrain.xz(next-at).normalized()]
			_platform(at,Layout.LANDING_HALF,opens)
		if not link.flights.is_empty():
			batch_sector()
	_add_valley_gate()
	_add_theme_vegetation()
	var barrier_count := barriers.size()
	var cover_count := cover_walls.size()
	var spawn_walls := _shelter_start()
	if progress.is_valid():
		progress.call(.69,"校验地形、碰撞和路线")
		await get_tree().process_frame
	await _build_navigation(progress)
	if _aborted(): return
	await get_tree().physics_frame
	if not _validate_course():
		if sheltered_course.is_empty() and (not measured or spawn_walls.is_empty()):
			return
		# A mesh can have a valid straight route but no room for a turn.
		# Keep a flank screen and the original route in that case.
		for wall_node in spawn_walls:
			sector_meshes.erase(wall_node)
			wall_node.free()
		barriers.resize(barrier_count)
		cover_walls.resize(cover_count)
		sheltered_course.clear()
		if not measured:
			_shelter_start(false)
		await _build_navigation(progress)
		await get_tree().physics_frame
		if not _validate_course():
			return
		prepare_error = ""
	for link in layout.links:
		if link.flights.is_empty(): continue
		var course := PackedVector3Array([link.a])
		course.append_array(link.turns)
		course.append(link.b)
		if not _validate_course(course): return
	if not _validate_gate():
		return
	encounters = preload("res://game/mr_encounters.gd").new()
	if not encounters.build(self):
		prepare_error = encounters.error
		return
	_draw_course_markers()
	await setup_cover(progress.is_valid())
	# The terrain itself and simplified solid props already have exact floor
	# and cover shapes; pickable detail batches are indexed separately.
	await MeshTargets.world_surface(self,progress.is_valid())
	prepared = true

func _add_valley_gate() -> void:
	if layout.valley_gate.is_empty():
		return
	var gate := layout.valley_gate
	var rect: Rect2 = gate.rect
	var axis: Vector2 = gate.axis
	var across := axis.orthogonal().abs()
	var span := rect.size.dot(across)
	var count := ceili(span/2.)
	var panel := span/count
	var base := rect.get_center()-across*span*.5
	var steel := pigment(Color("#414d50"),.72)
	steel.metallic = .65
	for i in count:
		var p := base+across*(i+.5)*panel
		var h := layout.terrain.height(p)
		if not is_finite(h): h = -INF
		for fraction: float in [-.5,-.25,.25,.5]:
			var sample_y := layout.terrain.height(p+across*panel*fraction)
			if is_finite(sample_y): h = maxf(h,sample_y)
		if not is_finite(h): continue
		var crossing := absf((p-(gate.crossing as Vector2)).dot(across)) < PAD+panel*.5
		var top := float(gate.deck_y)-.33 if crossing else maxf(h+2.15,float(gate.deck_y)-.33)
		var low := layout.terrain.floor_y-.5
		var extent := across*(panel+.025)+axis.abs()*.55
		block(Terrain.point(p,(top+low)*.5),Vector3(extent.x,top-low,extent.y),steel,true,false)
		# The overpass is the only navigable opening, above a solid wall.
		if not crossing:
			barriers.append(Rect2(p-extent*.5,extent))
		var rib := across*.10+axis.abs()*.67
		block(Terrain.point(p-across*panel*.43,(top+low)*.5),
			Vector3(rib.x,top-low,rib.y),rust)
	batch_sector()

func _validate_gate() -> bool:
	if layout.valley_gate.is_empty(): return true
	var gate := layout.valley_gate
	var rect: Rect2 = gate.rect
	var step := grid.cell_size.x
	var patch := rect.grow(NAV_CLEARANCE)
	var lo := Vector2i((patch.position/step).ceil())
	var hi := Vector2i((patch.end/step).ceil())
	var cells := Rect2i(lo,hi-lo).intersection(grid.region)
	var changed: Array[Vector2i] = []
	for z in range(cells.position.y,cells.end.y):
		for x in range(cells.position.x,cells.end.x):
			var id := Vector2i(x,z)
			if not grid.is_point_solid(id):
				changed.append(id)
				grid.set_point_solid(id,true)
	var bypass := not route(mission_start(),mission_goal()).is_empty()
	for id in changed:
		grid.set_point_solid(id,false)
	layout.valley_gate.ground_bypass = bypass
	if bypass:
		return _blocked_course("封闭空中通路后仍能从地面绕过铁墙",layout.goal)
	return true

func _paved_plot(site: Layout.Site) -> void:
	# Ground-following opaque plaza, with the original collision surface.
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corner := Terrain.xz(site.center)-Vector2.ONE*PAD
	for z in 4:
		for x in 4:
			for delta: Vector2 in [Vector2.ZERO,Vector2.RIGHT,Vector2.DOWN,Vector2.RIGHT,Vector2.ONE,Vector2.DOWN]:
				var p := corner+(Vector2(x,z)+delta)*2.
				surface.add_vertex(Terrain.point(p,layout.terrain.height(p)+.025))
	surface.generate_normals()
	var node := MeshInstance3D.new()
	node.mesh = surface.commit()
	node.material_override = district_material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	sector_meshes.append(node)

func _shelter_start(allow_dogleg := true) -> Array[MeshInstance3D]:
	var start := mission_start()
	var approach := layout.course[1]-layout.course[0]
	# The layout's edge approach is cardinal; use its actual direction so
	# the screen fits the measured ground on this particular mesh.
	var forward := Vector3(signf(approach.x),0,0) if absf(approach.x) > absf(approach.z) else Vector3(0,0,signf(approach.z))
	var right := forward.cross(Vector3.UP)
	if allow_dogleg and approach.dot(forward) >= 1.6:
		for side: float in [-1.,1.]:
			var corner := start+right*side*1.32
			var past := corner+forward*1.55
			if not layout._walkable(Terrain.xz(start),Terrain.xz(corner),.34) \
					or not layout._walkable(Terrain.xz(corner),Terrain.xz(past),.34) \
					or not layout._walkable(Terrain.xz(past),Terrain.xz(layout.course[1]),.34):
				continue
			var walls := add_spawn_cover(start,forward,side)
			if not walls.is_empty():
				sheltered_course = PackedVector3Array([layout.start,
					Terrain.point(Terrain.xz(corner),_floor(Terrain.xz(corner))),
					Terrain.point(Terrain.xz(past),_floor(Terrain.xz(past)))])
				sheltered_course.append_array(layout.course.slice(1))
				return walls
	for side: float in [-1.,1.]:
		var walls := add_spawn_cover(start,forward,side,false)
		if not walls.is_empty():
			return walls
	return []

func _draw_course_markers() -> void:
	_marker(layout.start,"出发",Color("#f4bf70"))
	_marker(layout.goal,"高地撤离" if not layout.flat_map else "撤离",Color("#79d5b1"))
	var course := mission_course()
	for i in range(1,course.size()-1):
		var at := course[i]
		var direction := (course[i+1]-at).slide(Vector3.UP).normalized()
		var facing := atan2(direction.x,direction.z)
		var mat := pigment(Color("#ead7af"))
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		for turn: float in [-.54,.54]:
			var axis := direction.rotated(Vector3.UP,turn)
			block(at+direction*.35-axis*.23+Vector3.UP*.065,Vector3(.087,.02,.46),mat,false,false,facing+turn)

func _body_for_faces(faces: PackedVector3Array, layer: int) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	body.add_child(MeshTargets.collision(faces))
	return body

func _add_distant_scenery(parent: Node3D) -> void:
	# A visual surround for the example maps. File inputs keep their true edge.
	var area := map_bounds()
	var center := area.get_center()
	var noise := FastNoiseLite.new()
	noise.seed = 4333
	noise.frequency = .046
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rim := PackedVector2Array()
	for side in 4:
		for i in 64:
			var t := float(i)/64.
			match side:
				0: rim.append(Vector2(area.position.x,lerpf(area.position.y,area.end.y,t)))
				1: rim.append(Vector2(lerpf(area.position.x,area.end.x,t),area.end.y))
				2: rim.append(Vector2(area.end.x,lerpf(area.end.y,area.position.y,t)))
				3: rim.append(Vector2(lerpf(area.end.x,area.position.x,t),area.position.y))
	var scales := [1.,1.08,1.22,1.45,1.8,2.4,3.3,5.5,7.]
	for ratio: float in scales:
		for edge in rim:
			var p := center+(edge-center)*ratio
			var y := layout.terrain.height(edge)
			y += smoothstep(1.,1.65,ratio)*(1.45*noise.get_noise_2dv(p)-.72)
			surface.add_vertex(Terrain.point(p,y))
	for row in scales.size()-1:
		for i in rim.size():
			var a := row*rim.size()+i
			var b := row*rim.size()+(i+1)%rim.size()
			for index: int in [a,b,a+rim.size(),b,b+rim.size(),a+rim.size()]:
				surface.add_index(index)
	surface.generate_normals()
	var node := MeshInstance3D.new()
	node.name = "SampleDistantScenery"
	node.mesh = surface.commit()
	node.material_override = terrain_material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)

func _add_boundary() -> void:
	# Enclose measured edges and open holes, without filling them with a floor.
	var rect := map_bounds()
	var step := maxf(.78,layout.terrain.grid_cell*.5) if layout.terrain.physical_scale > 0. else .78
	var size := Vector2i((rect.size/step).ceil())
	var pitch := rect.size/Vector2(size)
	var mask := PackedByteArray()
	mask.resize(size.x*size.y)
	for z in size.y:
		for x in size.x:
			var p := rect.position+(Vector2(x,z)+Vector2.ONE*.5)*pitch
			mask[z*size.x+x] = int(is_finite(layout.terrain.height(p)))
	var faces := PackedVector3Array()
	var top := layout.terrain.bounds.end.y+3.
	var bottom := layout.terrain.bounds.position.y-4.
	for z in size.y:
		for x in size.x:
			if mask[z*size.x+x] == 0:
				continue
			var p := rect.position+Vector2(x,z)*pitch
			for dir: Vector2i in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]:
				var q := Vector2i(x,z)+dir
				if q.x >= 0 and q.y >= 0 and q.x < size.x and q.y < size.y and mask[q.y*size.x+q.x] != 0:
					continue
				var a := p+Vector2(pitch.x if dir.x > 0 else 0.,pitch.y if dir.y > 0 else 0.)
				var b := a+Vector2(pitch.x if dir.y != 0 else 0.,pitch.y if dir.x != 0 else 0.)
				faces.append_array(PackedVector3Array([Terrain.point(a,bottom),Terrain.point(b,bottom),Terrain.point(a,top),
					Terrain.point(a,top),Terrain.point(b,bottom),Terrain.point(b,top)]))
	if not faces.is_empty():
		var body := _body_for_faces(faces,MeshTargets.BOUNDARY)
		body.name = "TerrainEdgeBoundary"
		add_child(body)

func _platform(p: Vector3, half: float, opens: Array[Vector2]) -> void:
	block(p-Vector3.UP*.16,Vector3(half*2.,.32,half*2.),deck_material,true,false)
	for z: float in [-half+.37,half-.37]:
		for x: float in [-half+.37,half-.37]:
			var post := p+Vector3(x,0,z)
			var low := layout.terrain.height(Terrain.xz(post))-.22
			var height := maxf(.45,p.y-low)
			block(post-Vector3.UP*height*.5,Vector3(.47,height,.47),deck_material,true,false)
	var center := Terrain.xz(p)
	for dir: Vector2 in Blocks.PORTS:
		var edge := center+dir*half
		var across := dir.orthogonal()
		if opens.any(func(opening: Vector2): return opening.dot(dir) > .995):
			_rail(Terrain.point(edge-across*half,p.y),Terrain.point(edge-across*STAIR,p.y))
			_rail(Terrain.point(edge+across*STAIR,p.y),Terrain.point(edge+across*half,p.y))
		else:
			_rail(Terrain.point(edge-across*half,p.y),Terrain.point(edge+across*half,p.y))

func _stair(flight: Layout.Flight) -> void:
	var a := flight.a
	var b := flight.b
	if b.y < a.y:
		a = flight.b
		b = flight.a
	var dir := (b-a).slide(Vector3.UP).normalized()
	var across := dir.cross(Vector3.UP)*STAIR
	var span := Terrain.xz(a).distance_to(Terrain.xz(b))
	var yaw := atan2(dir.x,dir.z)
	var tread := span/flight.steps
	for i in flight.steps:
		var p := a.lerp(b,(i+.5)/flight.steps)
		block(p-Vector3.UP*.18,Vector3(STAIR*2.,.36,tread+.007),deck_material,false,false,yaw)
	# Render actual treads and use one continuous floor for capsule motion.
	var strip := PackedVector3Array([a-across,a+across,b-across,a+across,b+across,b-across])
	var floor_body := _body_for_faces(strip,MeshTargets.STRUCTURE)
	floor_body.name = "StairWalkingSurface"
	add_child(floor_body)
	_rail(a-across,b-across)
	_rail(a+across,b+across)
	for t: float in [.25,.75]:
		# The flat top of the support must be below the lowest edge of
		# the ramp at its footprint, or it catches the actor from below.
		var top := a.lerp(b,t)-Vector3.UP*.25
		var low := layout.terrain.height(Terrain.xz(top))-.14
		if top.y > low:
			var height := top.y-low
			block(top-Vector3.UP*height*.5,Vector3(.34,height,.34),wood,true,false)

func _rail(a: Vector3, b: Vector3) -> void:
	var span := a.distance_to(b)
	if span < .03:
		return
	var up := Vector3.UP
	for i in maxi(2,ceili(span/1.15)+1):
		var p := a.lerp(b,float(i)/maxi(1,ceili(span/1.15)))
		pole(p,p+up*.83,.048,wood)
	pole(a+up*.80,b+up*.80,.057,wood)
	pole(a+up*.42,b+up*.42,.037,wood)
	var wall := PackedVector3Array([a-up*.12,b-up*.12,a+up*.9,a+up*.9,b-up*.12,b+up*.9])
	add_child(_body_for_faces(wall,MeshTargets.BOUNDARY))
	var p := Terrain.xz(a)
	var q := Terrain.xz(b)
	barriers.append(Rect2(p.min(q),(p-q).abs()).grow(.055))

func _street_block(site: Layout.Site) -> void:
	sector_transform = Transform3D(Basis(Vector3.UP,site.quarter*PI*.5),site.center)
	for item: Array in Blocks.ITEMS[site.template]:
		var c: Vector2 = item[1]
		var s: Vector2 = item[2]
		var p := Terrain.point(c,0.)
		match int(item[0]):
			Blocks.Kind.COVER:
				block(p+Vector3.UP*.40,Vector3(s.x-.08,.80,s.y-.08),plaster,true)
				block(p+Vector3.UP*.815,Vector3(s.x,.075,s.y),pale)
			Blocks.Kind.PARTITION:
				block(p+Vector3.UP*.68,Vector3(s.x-.06,1.36,s.y-.06),sage,true)
				block(p+Vector3.UP*.10,Vector3(s.x,.20,s.y),ink)
				block(p+Vector3.UP*1.34,Vector3(s.x,.12,s.y),wood)
				for offset: float in [-.36,.36]:
					var crossbar := Vector3(s.x*offset,0,0) if s.x > s.y else Vector3(0,0,s.y*offset)
					block(p+crossbar+Vector3.UP*.68,Vector3(.095,1.36,.095),rust)
			Blocks.Kind.CRATE:
				var size := Vector3(s.x-.12,.70,s.y-.12)
				crate(p+Vector3.UP*.35,size,canvas)
				if s.x > 1.2:
					crate(p+Vector3(.16,.885,-.11),Vector3(s.x*.53,.37,s.y*.61),sage)
			Blocks.Kind.SHELTER:
				_shelter(p,s,false)
			Blocks.Kind.LOOKOUT:
				_shelter(p,s,true)
			_:
				var code:=int(item[0])
				var group:=0 if code>=40 else 2 if code>=20 else 1
				field_item(theme_biome,group,code-(40 if group==0 else 20 if group==2 else 10),p,
					Vector3(s.x,2.36 if group==0 else 1. if group==1 else .82,s.y))
	sector_transform = Transform3D.IDENTITY

func _shelter(p: Vector3, size: Vector2, lookout: bool) -> void:
	if theme_biome != TerrainTheme.DESERT:
		_themed_shelter(p,size,lookout)
		return
	var h := 3.45 if lookout else 2.08
	var reach := size*.5-Vector2.ONE*.15
	for x: float in [-reach.x,reach.x]:
		for z: float in [-reach.y,reach.y]:
			block(p+Vector3(x,h*.5,z),Vector3(.19,h,.19),wood,true)
	block(p+Vector3.UP*h,Vector3(size.x,.16,size.y),canvas,true,false)
	if lookout:
		var standing := 1.95
		block(p+Vector3.UP*standing,Vector3(size.x*.92,.13,size.y*.94),wood,true,false)
		for z: float in [-reach.y,reach.y]:
			block(p+Vector3(0,standing+.34,z),Vector3(size.x*.90,.61,.13),sage)
		block(p+Vector3(-reach.x,standing+.34,0),Vector3(.13,.61,size.y*.84),sage)
		for level in 7:
			block(p+Vector3(0,.24+level*.26,-reach.y+.06),Vector3(.48,.07,.08),wood)
	else:
		block(p+Vector3(0,.70,-reach.y),Vector3(size.x*.88,1.40,.14),pale,true)
		block(p+Vector3(reach.x,.42,0),Vector3(.15,.84,size.y*.81),plaster,true)

func _themed_shelter(p: Vector3, size: Vector2, lookout: bool) -> void:
	var h := 2.70 if lookout else 1.90
	var reach := size*.5-Vector2.ONE*.20
	if theme_biome == TerrainTheme.SNOW:
		block(p+Vector3.UP*h*.5,Vector3(size.x*.82,h,size.y*.80),plaster,true)
		block(p+Vector3(.19,.62,reach.y+.02),Vector3(.47,1.24,.10),wood)
		block(p+Vector3(-.40,1.10,reach.y+.02),Vector3(.33,.30,.10),ink)
	else:
		for x: float in [-reach.x,reach.x]:
			for z: float in [-reach.y,reach.y]:
				block(p+Vector3(x,h*.5,z),Vector3(.15,h,.15),wood,true)
		block(p+Vector3.UP*.30,Vector3(size.x*.88,.15,size.y*.85),wood,true)
		block(p+Vector3(0,.94,-reach.y),Vector3(size.x*.80,1.12,.12),plaster,true)
	for side: float in [-1.,1.]:
		var roof := BoxMesh.new()
		roof.size = Vector3(size.x,.11,size.y*.53)
		part(roof,p+Vector3(0,h+.22,side*size.y*.23),roof_material,Vector3(side*.43,0,0))

func _add_theme_vegetation() -> void:
	var area := map_bounds().grow(-1.3)
	var reserved: Array[Rect2] = []
	for at in layout.blocks:
		reserved.append(_deck_rect(Terrain.xz(at),7.6))
	for site in layout.sites:
		reserved.append(_deck_rect(Terrain.xz(site.center),PAD+1.0))
	for link in layout.links:
		for footprint in link.reserved:
			reserved.append(footprint.grow(1.1))
	var seed_rng := RandomNumberGenerator.new()
	seed_rng.seed = layout.placement_seed
	var trees: Array[Transform3D] = []
	var jungle := theme_biome == TerrainTheme.JUNGLE
	var pitch := maxf(2.9 if jungle else 3.8,sqrt(area.get_area()/160.0))
	var samples := Vector2i((area.size/pitch).floor())
	for z in samples.y:
		for x in samples.x:
			var at := area.position+(Vector2(x,z)+Vector2(seed_rng.randf_range(.23,.77),seed_rng.randf_range(.23,.77)))*pitch
			if reserved.any(func(rect: Rect2): return rect.has_point(at)):
				continue
			var on_route := false
			for i in range(1,layout.course.size()):
				var near := Geometry2D.get_closest_point_to_segment(at,Terrain.xz(layout.course[i-1]),Terrain.xz(layout.course[i]))
				if at.distance_squared_to(near) < 2.85*2.85:
					on_route = true
					break
			if on_route:
				continue
			if not layout.terrain.can_place(Rect2(at-Vector2.ONE*1.5,Vector2.ONE*3.)):
				continue
			var y := layout.terrain.height(at)
			if not is_finite(y):
				continue
			var size := seed_rng.randf_range(.65,1.25)
			trees.append(Transform3D(Basis(Vector3.UP,seed_rng.randf()*TAU).scaled(Vector3.ONE*size),Terrain.point(at,y)))
	# Small accents occupy open ground and slopes, without collision or AI work.
	var accents: Array[Transform3D] = []
	for i in mini(600,maxi(30,int(area.get_area()/22.))):
		var at := area.position+Vector2(seed_rng.randf(),seed_rng.randf())*area.size
		if reserved.any(func(rect: Rect2): return rect.has_point(at)):
			continue
		var y := layout.terrain.height(at)
		if not is_finite(y): continue
		var s := seed_rng.randf_range(.22,.65)
		accents.append(Transform3D(Basis(Vector3.UP,seed_rng.randf()*TAU).scaled(Vector3(s,s*.60,s)),Terrain.point(at,y+.035)))
	_tree_batch("MRGroundStones",pebble_mesh(),render_side,accents,[0.])
	if jungle:
		var sprouts: Array[Transform3D] = []
		for i in accents.size():
			if i%3 != 0: sprouts.append(accents[i])
		_tree_batch("MRGroundFerns",Catalog.mesh(1,3,1),Catalog.material(),sprouts,[0.])
	if theme_biome==TerrainTheme.DESERT:
		for form in 3:
			var group:Array[Transform3D]=[]
			for i in range(form,trees.size(),3):
				var t:=trees[i]
				t.basis=t.basis.scaled_local(Vector3.ONE*2.45)
				group.append(t)
			_tree_batch(Catalog.TREES[0][form],Catalog.mesh(0,3,form),Catalog.material(),group,[0.])
		return
	var trunk := CylinderMesh.new()
	trunk.top_radius = .075
	trunk.bottom_radius = .14
	trunk.height = 2.
	trunk.radial_segments = 6
	trunk.rings=0
	_tree_batch("MRTrunks",trunk,wood,trees,[1.0])
	var factory:=Biomes.new();factory.kind=Biomes.Kind.JUNGLE if jungle else Biomes.Kind.SNOW
	for form in 3:
		var group:Array[Transform3D]=[]
		for i in range(form,trees.size(),3):group.append(trees[i])
		var crown:=factory._foliage(not jungle) if form==0 else factory._alternate_crown(not jungle,form)
		var mat:Material=factory.leaf_material
		var label:String=("MRTropicalCanopy" if jungle else "MRPineCanopy") if form==0 else Catalog.TREES[theme_biome][form]
		_tree_batch(label,crown,mat,group,[2.15 if jungle else 2.65])
	factory.free()

func _tree_batch(label: String, mesh: Mesh, mat: Material, trees: Array[Transform3D], levels: Array) -> void:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = mesh
	batch.instance_count = trees.size()*levels.size()
	for i in trees.size():
		for j in levels.size():
			var at := trees[i]
			at.origin.y += at.basis.y.y*float(levels[j])
			at.basis = at.basis.scaled(Vector3.ONE*pow(.76,j))
			batch.set_instance_transform(i*levels.size()+j,at)
	var props := MultiMeshInstance3D.new()
	props.name = label
	props.multimesh = batch
	props.material_override = mat
	add_child(props)

func _marker(p: Vector3, title: String, tint: Color) -> void:
	var at := ground_point(p)
	var ring := TorusMesh.new()
	ring.inner_radius = 1.22
	ring.outer_radius = 1.33
	var mat := pigment(tint)
	mat.emission_enabled = true
	mat.emission = tint
	mat.emission_energy_multiplier = .7
	part(ring,at+Vector3.UP*.035,mat)
	var label := Label3D.new()
	label.text = title
	label.font = preload("res://assets/fonts/swan_chinese.ttf")
	label.font_size = 42
	label.pixel_size = .011
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = at+Vector3.UP*2.25
	label.modulate = tint
	add_child(label)

func _build_navigation(progress: Callable) -> void:
	var area := map_bounds().grow(-.42)
	var step := STEP
	if layout.terrain.physical_scale > 0.:
		step = maxf(STEP,maxf(sqrt(area.get_area()/480000.),maxf(area.size.x,area.size.y)/1300.))
	var begin := Vector2i((area.position/step).ceil())
	var end := Vector2i((area.end/step).floor())
	var size := end-begin+Vector2i.ONE
	grid.region = Rect2i(begin,size)
	grid.cell_size = Vector2.ONE*step
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.update()
	floor_heights.resize(size.x*size.y)
	for z in size.y:
		if _aborted(): return
		for x in size.x:
			floor_heights[z*size.x+x] = layout.terrain.height(Vector2(begin+Vector2i(x,z))*step)
		if progress.is_valid() and z%24 == 0:
			progress.call(lerpf(.70,.82,float(z)/size.y),"计算地形导航")
			await get_tree().process_frame
	# The scan's navigation grid can be large at miniature scale. Only
	# rasterize platform/step elevations where a raised structure exists.
	var raised: Array[Rect2] = []
	for site in deck_sites:
		raised.append(_deck_rect(Terrain.xz(site.center)))
	for link in layout.links:
		if not link.flights.is_empty():
			raised.append_array(link.reserved)
	for rect in raised:
		var patch := rect.grow(.001)
		var lo := Vector2i((patch.position/step).ceil()).max(begin)
		var hi := Vector2i((patch.end/step).floor()).min(end)
		for z in range(lo.y,hi.y+1):
			for x in range(lo.x,hi.x+1):
				floor_heights[(z-begin.y)*size.x+x-begin.x] = _floor(Vector2(x,z)*step)
	for z in size.y:
		if _aborted(): return
		for x in size.x:
			var id := begin+Vector2i(x,z)
			var h := floor_heights[z*size.x+x]
			var walkable := is_finite(h) and x > 1 and z > 1 and x+2 < size.x and z+2 < size.y
			if walkable:
				for i: int in [-1,1,-size.x,size.x]:
					if absf(floor_heights[z*size.x+x+i]-h) > step*(Layout.MAX_STAIR_GRADE+.13):
						walkable = false
						break
			if not walkable:
				grid.set_point_solid(id)
		if layout.terrain.physical_scale > 0. and progress.is_valid() and z%32 == 0:
			await get_tree().process_frame
	for bound in barriers:
		var patch := bound.grow(NAV_CLEARANCE)
		var lo := Vector2i((patch.position/step).ceil())
		var hi := Vector2i((patch.end/step).ceil())
		grid.fill_solid_region(Rect2i(lo,hi-lo).intersection(grid.region))

func _validate_course(test_course := PackedVector3Array()) -> bool:
	var space := get_world_3d().direct_space_state
	var shape := CapsuleShape3D.new()
	shape.radius = OutpostActor.GUARD_RADIUS+.02
	shape.height = OutpostActor.GUARD_STAND_HEIGHT
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.collision_mask = MeshTargets.STRUCTURE | MeshTargets.BOUNDARY
	var ray := PhysicsRayQueryParameters3D.new()
	ray.collision_mask = MeshTargets.STRUCTURE
	var last := Vector3.INF
	var course := mission_course() if test_course.is_empty() else test_course
	for i in range(1,course.size()):
		var a := course[i-1]
		var b := course[i]
		var path := route(a,b)
		if path.is_empty() or path_length(path) > a.distance_to(b)*1.65+1.4:
			return _blocked_course("导航网格不连通",b)
		var n := maxi(1,ceili(Terrain.xz(a).distance_to(Terrain.xz(b))/.18))
		for j in n+1:
			var p := Terrain.xz(a.lerp(b,float(j)/n))
			var floor_y := _floor(p)
			if not is_finite(floor_y):
				return _blocked_course("路线下方缺少地面",a)
			var foot := Terrain.point(p,floor_y)
			ray.from = foot+Vector3.UP*.19
			ray.to = foot-Vector3.UP*.17
			var contact := space.intersect_ray(ray)
			if contact.is_empty() or absf(contact.position.y-floor_y) > .095:
				return _blocked_course("无可用的碰撞落脚面",foot)
			if last.is_finite() and absf(foot.y-last.y) > Terrain.xz(foot-last).length()*.77+.019:
				return _blocked_course("坡面接缝高差过大",foot)
			query.transform = Transform3D(Basis.IDENTITY,foot+Vector3.UP*(shape.height*.5+.081))
			var hits := space.intersect_shape(query,1)
			if not hits.is_empty():
				print("MR_COURSE_OBSTACLE point=",foot," collider=",hits[0].collider.get_path(),
					" transform=",hits[0].collider.global_transform)
				return _blocked_course("通道净空不足",foot)
			last = foot
	return true

func _blocked_course(reason: String, point: Vector3) -> bool:
	prepare_error = "路线检查未通过：%s（%s）。" % [reason,point]
	return false

func patrol_routes() -> Array[PackedVector3Array]:
	if encounters != null:
		return encounters.routes
	var paths := super.patrol_routes()
	var measured := layout.terrain.physical_scale > 0.
	var local: Array[Vector2] = [Vector2(-1.5,0),Vector2(0,-1.5),Vector2(1.5,0),Vector2(0,1.5)]
	for i in layout.sites.size():
		if i == 0 and layout.sites.size() > 1 and not measured:
			continue
		var site := layout.sites[i]
		if not site.deck and not measured and i != layout.sites.size()-1:
			continue
		var points := PackedVector3Array()
		for delta in local:
			var p := Terrain.point(Terrain.xz(site.center)+delta,site.center.y)
			var cell := nearest_cell(p)
			if grid.is_point_solid(cell):
				break
			points.append(ground_point(Terrain.point(grid.get_point_position(cell),site.center.y)))
		if points.size() == local.size():
			paths.append(points)
	return paths
