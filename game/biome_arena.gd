class_name BiomeArena
extends OutpostArena
## Two deterministic 50 m x 50 m VR arenas sharing the established gameplay contract.

enum Kind { JUNGLE, SNOW }

const WORLD_HALF := 25.0
const PLAY_HALF := 24.0
const GRID := 65
const BIOME_START := Vector3(-21,0,21)
const BIOME_GOAL := Vector3(21,0,-21)
const BRIDGES := [-15.0,0.0,15.0]
const RIVER_HALF_WIDTH := 2.05
const BRIDGE_LENGTH := 6.6
const BRIDGE_WIDTH := 3.6
const BRIDGE_DECK_Y := .23
const RAMP_LENGTH := 1.9
const OPEN_RAMP_ENTRY := .65
const CROSSING_HALF_LENGTH := BRIDGE_LENGTH*.5+RAMP_LENGTH

var kind := Kind.JUNGLE
var heights := PackedFloat32Array()
var terrain_noise := FastNoiseLite.new()
var detail_noise := FastNoiseLite.new()
var floor_material: StandardMaterial3D
var water_material: StandardMaterial3D
var leaf_material: ShaderMaterial
var trunk_material: StandardMaterial3D
var roof_material: StandardMaterial3D
var masonry_material: StandardMaterial3D
var bridge_centers: Array[Vector3] = []
var biome_building_count := 0
var vegetation_count := 0

func desert_detail() -> bool:
	return false

func adaptive() -> bool:
	return kind == Kind.SNOW

func map_bounds() -> Rect2:
	return Rect2(-Vector2.ONE*WORLD_HALF,Vector2.ONE*WORLD_HALF*2.)

func mission_start() -> Vector3:
	return ground_point(BIOME_START)

func mission_goal() -> Vector3:
	return ground_point(BIOME_GOAL)

func at_extraction(at: Vector3) -> bool:
	return at.distance_to(mission_goal()) < ESCAPE_RADIUS

func camera_position(at: Vector3) -> Vector3:
	if map_bounds().has_point(Vector2(at.x,at.z)):
		at.y = maxf(at.y,height_at(at.x,at.z)+.82)
	return at

func prepare(progress := Callable()) -> void:
	rng.seed = 31873+kind*977
	terrain_noise.seed = 17231+kind*311
	terrain_noise.frequency = .072 if kind == Kind.JUNGLE else .055
	terrain_noise.fractal_octaves = 4
	detail_noise.seed = 3911+kind*1709
	detail_noise.frequency = .19
	detail_noise.fractal_octaves = 3
	_prepare_materials()
	_lighting_biome()
	_build_terrain()
	preload("res://game/biome_horizon.gd").build(self,kind==Kind.SNOW)
	if kind == Kind.JUNGLE:
		_build_river()
		_build_bridges()
	if progress.is_valid():
		progress.call(.25,"生成%s地形" % ("雨林" if kind == Kind.JUNGLE else "雪山"))
		await get_tree().process_frame
	await _build_biome_settlements(progress)
	if kind == Kind.JUNGLE:
		_build_tropical_growth()
		preload("res://game/rain_groundcover.gd").build(self,barriers)
	else:
		_build_pines()
	add_spawn_cover(mission_start(),Vector3.FORWARD,-1.)
	_build_escape_marker()
	_build_limits()
	if progress.is_valid():
		progress.call(.70,"建立场景碰撞和导航")
		await get_tree().process_frame
	await MeshTargets.world_surface(self,progress.is_valid())
	_setup_biome_grid()
	await setup_cover(progress.is_valid())

func _prepare_materials() -> void:
	wood = pigment(Color("#5a3a24"))
	ink = pigment(Color("#202a29"),.74)
	rust = pigment(Color("#8d492e"))
	canvas = pigment(Color("#856743"))
	sage = pigment(Color("#536349"))
	pale = pigment(Color("#c9baa1"))
	render_side = pigment(Color("#5c5148"))
	if kind == Kind.JUNGLE:
		floor_material = scan_material("gravelly_sand",Color("#aab99a"),.46,.42)
		floor_material.albedo_texture=preload("res://assets/foliage/rain-ground.png")
		floor_material.vertex_color_use_as_albedo = true
		masonry_material = pigment(Color("#6c6047"))
		roof_material = pigment(Color("#978356"))
		trunk_material = pigment(Color("#553c27"))
		water_material = pigment(Color("#2b7e82"),.18)
		water_material.metallic = .08
		plaster = wood
		stone = masonry_material
	else:
		floor_material = pigment(Color.WHITE,.82)
		floor_material.vertex_color_use_as_albedo = true
		masonry_material = pigment(Color("#555e64"))
		roof_material = pigment(Color("#333b40"))
		trunk_material = pigment(Color("#4a3429"))
		plaster = masonry_material
		stone = masonry_material

func _lighting_biome() -> void:
	add_biome_lighting(self,kind)

static func add_biome_lighting(parent: Node3D, theme: Kind) -> void:
	var world := WorldEnvironment.new()
	var env := Environment.new()
	if theme == Kind.JUNGLE:
		env.ambient_light_color = Color("#9ec8aa")
		env.fog_light_color = Color("#8da998")
		env.fog_density = .0065
	else:
		env.ambient_light_color = Color("#b9cad8")
		env.fog_light_color = Color("#c7d2da")
		env.fog_density = .0042
	env.background_mode = Environment.BG_SKY
	env.sky = preload("res://game/virtual_sky.gd").build(1 if theme == Kind.JUNGLE else 2)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_energy = .74
	env.ambient_light_sky_contribution = 0.
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_sky_affect = 0.
	world.environment = env
	parent.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-49,-34,-7)
	sun.light_color = Color("#fff0cf") if theme == Kind.JUNGLE else Color("#e7f2ff")
	sun.light_energy = 1.13 if theme == Kind.JUNGLE else .94
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 54.
	parent.add_child(sun)

func river_center(z: float) -> float:
	return sin(z*.135)*4.4+sin(z*.31)*1.15

func height_at(x: float,z: float) -> float:
	if kind == Kind.JUNGLE:
		var base := .18*terrain_noise.get_noise_2d(x,z)+.08*detail_noise.get_noise_2d(x,z)
		var river_distance := absf(x-river_center(z))
		return base-1.12*(1.0-smoothstep(1.55,3.15,river_distance))
	var climb := .18*(x-z)+6.8
	var broad := .72*terrain_noise.get_noise_2d(x,z)+.19*detail_noise.get_noise_2d(x,z)
	var ridge := 1.05*exp(-pow((x+z-3.)/12.,2.0))*sin((x-z)*.11)
	return climb+broad+ridge

func ground_point(at: Vector3) -> Vector3:
	return Vector3(at.x,height_at(at.x,at.z)+.04,at.z)

func _floor_color(x: float,y: float,z: float) -> Color:
	if kind == Kind.JUNGLE:
		var wet := 1.0-smoothstep(2.3,5.8,absf(x-river_center(z)))
		var green := Color("#657b47").lerp(Color("#3f5834"),terrain_noise.get_noise_2d(x+40,z-23)*.5+.5)
		green=green.lerp(Color("#987c53"),smoothstep(.05,.47,detail_noise.get_noise_2d(x-19,z+34))*.7)
		return green.lerp(Color("#62513a"),wet*.72)
	var slope := clampf((y-height_at(x-.5,z))/1.2,0.,1.)
	return Color("#edf4f5").lerp(Color("#87939b"),slope*.52)

func _build_terrain() -> void:
	heights.resize(GRID*GRID)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var spacing := WORLD_HALF*2.0/(GRID-1)
	for z in GRID:
		for x in GRID:
			var px := -WORLD_HALF+x*spacing
			var pz := -WORLD_HALF+z*spacing
			var h := height_at(px,pz)
			heights[z*GRID+x] = h
			var nx := height_at(px-spacing,pz)-height_at(px+spacing,pz)
			var nz := height_at(px,pz-spacing)-height_at(px,pz+spacing)
			surface.set_normal(Vector3(nx,spacing*2.,nz).normalized())
			surface.set_uv(Vector2(px,pz)*.24)
			surface.set_color(_floor_color(px,h,pz))
			surface.add_vertex(Vector3(px,h,pz))
	for z in GRID-1:
		for x in GRID-1:
			var a := z*GRID+x
			for index: int in [a,a+1,a+GRID,a+1,a+GRID+1,a+GRID]:
				surface.add_index(index)
	surface.generate_tangents()
	var mesh := surface.commit()
	var ground := MeshInstance3D.new()
	ground.name = "JungleGround50m" if kind == Kind.JUNGLE else "SnowGround50m"
	ground.mesh = mesh
	ground.material_override = floor_material
	add_child(ground)
	var physics_heights := Basin.sample_grid(81,WORLD_HALF,height_at)
	solid_shape(ground,Basin.ground_shape(physics_heights,81,WORLD_HALF),MeshTargets.STRUCTURE | MeshTargets.LEVEL)

func _build_river() -> void:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segments := 100
	var half_width := RIVER_HALF_WIDTH
	for i in segments+1:
		var z := lerpf(-WORLD_HALF,WORLD_HALF,float(i)/segments)
		var x := river_center(z)
		for side: float in [-1.,1.]:
			surface.set_normal(Vector3.UP)
			surface.set_uv(Vector2(float(i)/segments,(side+1.)*.5))
			surface.add_vertex(Vector3(x+side*half_width,-.46,z))
	for i in segments:
		var a := i*2
		for index: int in [a,a+1,a+2,a+1,a+3,a+2]:
			surface.add_index(index)
	var river := MeshInstance3D.new()
	river.name = "CrossMapRiver"
	river.mesh = surface.commit()
	river.material_override = preload("res://game/biome_horizon.gd").water(false)
	river.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(river)
	var from_z := -WORLD_HALF
	for bridge_z: float in BRIDGES:
		_block_river_span(from_z,bridge_z-BRIDGE_WIDTH*.5)
		from_z = bridge_z+BRIDGE_WIDTH*.5
	_block_river_span(from_z,WORLD_HALF)

func _block_river_span(from_z: float, to_z: float) -> void:
	# Split exactly at the deck edges. Skipping whole segments left a strip
	# beside each bridge where a player could step down into the river.
	var segments := ceili((to_z-from_z)/.5)
	for i in segments:
		var a := lerpf(from_z,to_z,float(i)/segments)
		var b := lerpf(from_z,to_z,float(i+1)/segments)
		var x := river_center((a+b)*.5)
		# Stop on the dry bank rather than halfway down the riverbed slope.
		var width := (RIVER_HALF_WIDTH+.46)*2.
		_movement_boundary(Vector3(x,0.,(a+b)*.5),Vector3(width,3.4,b-a+.004),true)

func _build_bridges() -> void:
	for bridge_index in BRIDGES.size():
		var z: float = BRIDGES[bridge_index]
		var x := river_center(z)
		var deck := block(Vector3(x,BRIDGE_DECK_Y-.11,z),Vector3(BRIDGE_LENGTH,.22,BRIDGE_WIDTH),wood,true,false)
		deck.name = "RiverBridge%02d" % (bridge_index+1)
		bridge_centers.append(Vector3(x,BRIDGE_DECK_Y,z))
		for side: float in [-1.,1.]:
			var tip_x := x+side*CROSSING_HALF_LENGTH
			# Sink the ramp nose into the actual bank across its width. A
			# fixed raised nose became a step on the lower north/south banks.
			var bank := height_at(tip_x,z)
			for sample in 9:
				var cross := BRIDGE_WIDTH*(float(sample)/8.-.5)
				bank = minf(bank,height_at(tip_x,z+cross))
			var tip := Vector3(tip_x,bank-.06,z)
			var lip := Vector3(x+side*(BRIDGE_LENGTH*.5-.04),BRIDGE_DECK_Y,z)
			var slope := (tip.y-lip.y)/(tip.x-lip.x)
			var normal := Vector3(-slope,1.,0.).normalized()
			var ramp_size := Vector3(lip.distance_to(tip),.15,BRIDGE_WIDTH)
			var ramp_mesh := BoxMesh.new()
			ramp_mesh.size = ramp_size
			var ramp := part(ramp_mesh,(tip+lip)*.5-normal*.075,wood,Vector3(0,0,atan(slope)))
			var ramp_shape := BoxShape3D.new()
			ramp_shape.size = ramp_size
			solid_shape(ramp,ramp_shape,MeshTargets.STRUCTURE)
		for plank in 12:
			var px := x-BRIDGE_LENGTH*.5+(plank+.5)*BRIDGE_LENGTH/12.
			block(Vector3(px,BRIDGE_DECK_Y-.025,z),Vector3(BRIDGE_LENGTH/12.-.025,.06,BRIDGE_WIDTH-.13),
				canvas if plank%2 else wood)
		# Keep the first stretch of each ramp open so players can join it diagonally.
		var rail_reach := CROSSING_HALF_LENGTH-OPEN_RAMP_ENTRY
		for side: float in [-1.,1.]:
			var rail_z := z+side*(BRIDGE_WIDTH*.5-.07)
			_movement_boundary(Vector3(x,-.06,rail_z),Vector3(rail_reach*2.,2.24,.12),true)
			pole(Vector3(x-rail_reach,.23,rail_z),Vector3(x+rail_reach,.23,rail_z),.055,wood)
			pole(Vector3(x-rail_reach,.72,rail_z),Vector3(x+rail_reach,.72,rail_z),.045,wood)
			for i in 9:
				var px := lerpf(x-rail_reach,x+rail_reach,float(i)/8.)
				pole(Vector3(px,.02,rail_z),Vector3(px,.77,rail_z),.038,wood)

func _build_biome_settlements(progress: Callable) -> void:
	var centers: Array[Vector2] = []
	if kind == Kind.JUNGLE:
		# Keep every settlement on a dry bank and leave the bridge approaches open.
		centers.assign([
			Vector2(-14,-18),Vector2(14,-18),Vector2(-14,-9),
			Vector2(14,-9),Vector2(-14,0),Vector2(14,0),
			Vector2(-14,9),Vector2(14,9),Vector2(-14,18),
		])
	else:
		for z in range(-1,2):
			for x in range(-1,2):
				centers.append(Vector2(x*15.,z*15.))
	for center_index in centers.size():
		var center := centers[center_index]
		var at := Vector3(center.x,0.,center.y)
		at.y = height_at(at.x,at.z)
		sector_transform = Transform3D(Basis(Vector3.UP,posmod(center_index,4)*PI*.5),at)
		sector_transforms.append(sector_transform)
		if center_index%3!=0:
			field_yard(kind+1,center_index)
			biome_building_count+=2
		else:
			if kind == Kind.JUNGLE:_jungle_huts()
			else:_snow_lodge()
			_biome_props()
		batch_sector()
		if progress.is_valid():
			progress.call(lerpf(.30,.62,float(sector_transforms.size())/centers.size()),
				"布置%s据点" % ("草棚" if kind == Kind.JUNGLE else "石屋"))
			await get_tree().process_frame
	sector_transform = Transform3D.IDENTITY

func _jungle_huts() -> void:
	_raised_hut(Vector3(-2.5,0,-2.0),Vector3(3.8,2.1,3.4))
	_raised_hut(Vector3(2.7,0,2.4),Vector3(3.0,1.8,2.8))
	wall(3.5,-2.5,2.8,.24,.78,wood)
	wall(-3.7,2.7,.24,2.5,.92,wood)

func _raised_hut(at: Vector3,size: Vector3) -> void:
	biome_building_count += 1
	var deck_y := .42
	var deck := block(at+Vector3.UP*deck_y,Vector3(size.x,.18,size.z),wood,true)
	deck.name = "TropicalHut"
	for x: float in [-size.x*.43,size.x*.43]:
		for z: float in [-size.z*.42,size.z*.42]:
			pole(at+Vector3(x,0,z),at+Vector3(x,size.y,z),.09,trunk_material)
	for side: float in [-1.,1.]:
		var roof := block(at+Vector3(0,size.y,side*size.z*.23),Vector3(size.x+.45,.10,size.z*.62),roof_material)
		roof.rotation.x = side*.45
	for side: float in [-1.,1.]:
		block(at+Vector3(side*size.x*.48,1.22,0),Vector3(.13,1.55,size.z*.90),wood,true)
	block(at+Vector3(0,1.04,size.z*.48),Vector3(size.x*.82,1.22,.12),wood,true)

func _snow_lodge() -> void:
	var platform_y := .18
	block(Vector3(0,platform_y*.5,0),Vector3(8.4,platform_y,8.0),masonry_material,true,true)
	for x: float in [-3.7,3.7]:
		for z: float in [-3.5,3.5]:
			var world := sector_transform*Vector3(x,0,z)
			var depth := maxf(.4,sector_transform.origin.y-height_at(world.x,world.z)+.25)
			block(Vector3(x,-depth*.5,z),Vector3(.55,depth,.55),masonry_material,true,false)
	_stone_house(Vector3(-2.15,platform_y,-1.5),Vector3(4.0,2.4,3.4))
	_stone_house(Vector3(2.65,platform_y,2.65),Vector3(2.8,2.0,2.5))
	wall(2.8,-2.7,2.9,.35,.83,masonry_material)

func _stone_house(at: Vector3,size: Vector3) -> void:
	biome_building_count += 1
	var body := block(at+Vector3.UP*size.y*.5,size,masonry_material,true)
	body.name = "StoneHouse"
	for side: float in [-1.,1.]:
		var roof := block(at+Vector3(0,size.y+.14,side*size.z*.23),
			Vector3(size.x+.35,.14,size.z*.62),roof_material)
		roof.basis = sector_transform.basis*Basis(Vector3.RIGHT,side*.55)
	block(at+Vector3(.55,.75,-size.z*.51),Vector3(.76,1.5,.18),wood,true)
	block(at+Vector3(-size.x*.27,1.38,-size.z*.51),Vector3(.55,.48,.12),ink)
	# Deep eaves, a chimney, timber gable ends and recessed window frames
	# read from the valley. All dressing stays inside the existing footprint.
	var snow := floor_material
	for side: float in [-1.,1.]:
		var cap := block(at+Vector3(0,size.y+.22,side*size.z*.23),
			Vector3(size.x+.39,.08,size.z*.62),snow)
		cap.basis = sector_transform.basis*Basis(Vector3.RIGHT,side*.55)
		for end_sign: float in [-1.,1.]:
			var gable := block(at+Vector3(end_sign*(size.x*.5+.03),size.y+.14,side*size.z*.23),
				Vector3(.12,.15,size.z*.62),wood)
			gable.basis = sector_transform.basis*Basis(Vector3.RIGHT,side*.55)
		var z := side*(size.z*.5+.04)
		block(at+Vector3(0,.18,z),Vector3(size.x,.22,.14),render_side)
		for sign_x: float in [-1.,1.]:
			block(at+Vector3(sign_x*size.x*.46,size.y*.52,z),Vector3(.13,size.y*.93,.15),wood)
		var cx := -size.x*.27
		block(at+Vector3(cx,1.38,z+side*.035),Vector3(.59,.50,.09),ink)
		for sign_x: float in [-1.,1.]:
			block(at+Vector3(cx+sign_x*.31,1.38,z+side*.10),Vector3(.06,.60,.08),wood)
			block(at+Vector3(cx,1.38+sign_x*.27,z+side*.10),Vector3(.68,.07,.11),wood)
		block(at+Vector3(cx,1.38,z+side*.12),Vector3(.045,.50,.05),wood)
		block(at+Vector3(cx,1.07,z+side*.14),Vector3(.75,.07,.20),snow)
	for side: float in [-1.,1.]:
		var x := side*(size.x*.50+.04)
		for row in 3:
			for col in 3:
				var z := (col-1)*size.z*.30+(row%2)*.12
				block(at+Vector3(x,.34+row*.43,z),Vector3(.11,.18,size.z*.20),render_side)
	var chimney := at+Vector3(size.x*.28,size.y+.72,size.z*.15)
	block(chimney,Vector3(.38,1.1,.43),masonry_material)
	block(chimney+Vector3.UP*.55,Vector3(.50,.12,.55),roof_material)
	block(chimney+Vector3.UP*.62,Vector3(.51,.06,.54),snow)

func _biome_props() -> void:
	crate(Vector3(-4.3,.34,3.9),Vector3(.85,.68,.78),canvas)
	crate(Vector3(4.2,.27,-4.1),Vector3(.67,.54,.66),sage)
	block(Vector3(.3,.36,-4.25),Vector3(2.1,.72,.48),wood,true)

func _build_tropical_growth() -> void:
	var trunks := MultiMesh.new()
	var crowns := MultiMesh.new()
	trunks.transform_format = MultiMesh.TRANSFORM_3D
	crowns.transform_format = MultiMesh.TRANSFORM_3D
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.bottom_radius = .095
	trunk_mesh.top_radius = .065
	trunk_mesh.height = 2.5
	trunk_mesh.radial_segments = 5
	trunk_mesh.rings = 0
	trunk_mesh.cap_top=false;trunk_mesh.cap_bottom=false
	var crown_mesh := _foliage(false)
	trunks.mesh = trunk_mesh
	crowns.mesh = crown_mesh
	var transforms: Array[Transform3D] = []
	for i in 320:
		var p := Vector2(rng.randf_range(-23.2,23.2),rng.randf_range(-23.2,23.2))
		if _clear_for_growth(p,1.6):
			var s := rng.randf_range(.70,1.35)
			var y := height_at(p.x,p.y)
			transforms.append(Transform3D(Basis(Vector3.UP,rng.randf()*TAU).scaled_local(Vector3(s,s,s)),
				Vector3(p.x,y+1.25*s,p.y)))
	trunks.instance_count = transforms.size()
	crowns.instance_count = transforms.size()
	vegetation_count = transforms.size()
	for i in transforms.size():
		trunks.set_instance_transform(i,transforms[i])
		var crown := transforms[i]
		crown.origin.y += 1.05*crown.basis.get_scale().y
		crown.basis = crown.basis.scaled_local(Vector3(1.6,.72,1.6))
		crowns.set_instance_transform(i,crown)
	var trunk_node := MultiMeshInstance3D.new()
	trunk_node.name = "TropicalTrunks"
	trunk_node.multimesh = trunks
	trunk_node.material_override = trunk_material
	add_child(trunk_node)
	var crown_node := MultiMeshInstance3D.new()
	crown_node.name = "TropicalCanopies"
	_tree_species(crown_node,crowns,false)

func _build_pines() -> void:
	var trunks := MultiMesh.new()
	var crowns := MultiMesh.new()
	trunks.transform_format = MultiMesh.TRANSFORM_3D
	crowns.transform_format = MultiMesh.TRANSFORM_3D
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.bottom_radius = .11
	trunk_mesh.top_radius = .018
	trunk_mesh.height = 4.18
	trunk_mesh.radial_segments = 5
	trunk_mesh.rings = 0
	var crown_mesh := _foliage(true)
	trunks.mesh = trunk_mesh
	crowns.mesh = crown_mesh
	var transforms: Array[Transform3D] = []
	for i in 260:
		var p := Vector2(rng.randf_range(-23.,23.),rng.randf_range(-23.,23.))
		if _clear_for_growth(p,1.7):
			var s := rng.randf_range(.70,1.35)
			var y := height_at(p.x,p.y)
			transforms.append(Transform3D(Basis(Vector3.UP,rng.randf()*TAU).scaled_local(Vector3(s,s,s)),
				Vector3(p.x,y+2.09*s,p.y)))
	trunks.instance_count = transforms.size()
	crowns.instance_count = transforms.size()
	vegetation_count = transforms.size()
	for i in transforms.size():
		trunks.set_instance_transform(i,transforms[i])
		var crown := transforms[i]
		crown.origin.y += .71*crown.basis.get_scale().y
		crowns.set_instance_transform(i,crown)
	var trunk_node := MultiMeshInstance3D.new()
	trunk_node.name = "PineTrunks"
	trunk_node.multimesh = trunks
	trunk_node.material_override = trunk_material
	add_child(trunk_node)
	var crown_node := MultiMeshInstance3D.new()
	crown_node.name = "PineCanopies"
	_tree_species(crown_node,crowns,true)

func _tree_species(first:MultiMeshInstance3D,source:MultiMesh,pine:bool)->void:
	var old_material:=leaf_material
	for form in 3:
		var selected:=MultiMesh.new()
		selected.transform_format=MultiMesh.TRANSFORM_3D
		selected.mesh=source.mesh if form==0 else _alternate_crown(pine,form)
		selected.instance_count=ceili((source.instance_count-form)/3.)
		for j in selected.instance_count:selected.set_instance_transform(j,source.get_instance_transform(form+3*j))
		var node:=first if form==0 else MultiMeshInstance3D.new()
		if form!=0:node.name=Catalog.TREES[kind+1][form]
		node.multimesh=selected
		node.material_override=old_material if form==0 else leaf_material
		field_inventory[Vector3i(kind+1,3,form)]=selected.instance_count
		add_child(node)

func _alternate_crown(pine:bool,form:int)->ArrayMesh:
	if pine and form==1:return _foliage(true,1)
	var texture_name:="snow-spray" if pine else "banana" if form==1 else "broadleaf"
	leaf_material=ShaderMaterial.new()
	leaf_material.shader=preload("res://game/foliage.gdshader")
	leaf_material.set_shader_parameter("leaves",load("res://assets/foliage/%s.png"%texture_name))
	leaf_material.set_shader_parameter("clusters",load("res://assets/foliage/%s-clusters.png"%texture_name))
	leaf_material.set_shader_parameter("cluster_tint",Color("#71938b") if pine else Color("#416634") if form==1 else Color("#2c5938"))
	var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var count:=22 if pine else 10 if form==1 else 18
	for i in count:
		var q:=float(i)/(count-1)
		var axis:=Vector3(cos(i*2.4),0,sin(i*2.4))
		var base:=Vector3.UP*(-.98+q*2.3) if pine else Vector3.UP*(.28-q*.38)
		var length:=1.18-.91*q if pine else .98+.13*cos(i)
		var w:=axis.cross(Vector3.UP)*length*(.53 if pine else .34)
		var rise:=.02 if pine else .30
		if not pine and form==2:
			var a:=floori(i/6.)*TAU/3.
			base+=Vector3(cos(a)*.46,.21*sin(a),sin(a)*.46)
			length*=.63;rise=.14
		var mid:=base+axis*length*.5+Vector3.UP*rise
		var end:=base+axis*length-Vector3.UP*length*(.66 if pine else .38)
		var points:=[base-w*.65,base+w*.65,mid-w,mid+w,end-w*.42,end+w*.42]
		var uv:=[Vector2(0,1),Vector2(1,1),Vector2(0,.5),Vector2(1,.5),Vector2.ZERO,Vector2(1,0)]
		# 4 triangles along the bent centreline; the alpha contains the
		# actual lance, leaflets or snowy needles, not a solid polygon.
		for j:int in [0,2,1,1,2,3,2,4,3,3,4,5]:
			st.set_uv(uv[j]);st.set_normal((Vector3.UP+axis*.30).normalized());st.add_vertex(points[j])
	st.index();return st.commit()

func _foliage(pine: bool,form:=0) -> ArrayMesh:
	leaf_material = ShaderMaterial.new()
	leaf_material.shader = preload("res://game/foliage.gdshader")
	leaf_material.set_shader_parameter("leaves",preload("res://assets/foliage/fir.png") if pine else preload("res://assets/foliage/frond.png"))
	leaf_material.set_shader_parameter("clusters",preload("res://assets/foliage/fir-clusters.png") if pine else preload("res://assets/foliage/frond-clusters.png"))
	leaf_material.set_shader_parameter("cluster_tint",Color("#294c38") if pine else Color("#36613c"))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Each folded strip has a raised spine and two drooping edges. Offset
	# successive whorls so gaps reveal the branches on the far side.
	var count := (20 if form==1 else 25) if pine else 20
	for i in count:
		var layer := floorf(i/5.)
		var angle := i*2.39996+sin(i*5.12)*.12
		var axis := Vector3(cos(angle),0,sin(angle))
		var across := Vector3(-axis.z,0,axis.x)
		var radius := ((1.08-layer*.17)*(.94+.09*cos(i*2.7))) if pine else (.70+.12*sin(i*4.2))
		var y := (-.94+layer*.50+.18*sin(i*3.7)) if pine else (.3-layer*.10)
		var base := Vector3.UP*y
		var end := base+axis*radius-Vector3.UP*(radius*(.42+.16*sin(i)) if pine else .56)
		if pine and i == count-1:
			end = base+Vector3.UP*.51+axis*.05
		var width := radius*(.60 if pine else .32)
		if form==1:
			base.y=-1.+i*.12
			radius=1.03-.035*i
			end=base+axis*radius*.93-Vector3.UP*.24
			width*=.66
		var drop := Vector3.UP*width*.48
		# Sample the *whole* branching silhouette, including its transparent
		# border. Cropping a needle spray to triangular UVs left straight edges.
		var points := [base-across*width-drop,base,base+across*width-drop,
			end-across*width*.70-drop,end,end+across*width*.70-drop]
		var uv := [Vector2(0,1),Vector2(.5,1),Vector2(1,1),Vector2.ZERO,Vector2(.5,0),Vector2(1,0)]
		for j: int in [0,1,3,3,1,4,1,2,4,4,2,5]:
			st.set_uv(uv[j])
			st.set_normal((Vector3.UP+axis*.35).normalized())
			st.add_vertex(points[j])
	st.index()
	return st.commit()

func _clear_for_growth(p: Vector2,margin: float) -> bool:
	if p.distance_to(Vector2(BIOME_START.x,BIOME_START.z)) < 3.2 or p.distance_to(Vector2(BIOME_GOAL.x,BIOME_GOAL.z)) < 3.2:
		return false
	if sector_transforms.any(func(xf: Transform3D): return p.distance_to(Vector2(xf.origin.x,xf.origin.z))<7.0):
		return false
	if kind == Kind.JUNGLE:
		if absf(p.x-river_center(p.y)) < RIVER_HALF_WIDTH+1.35:
			return false
		for bridge_z in BRIDGES:
			if absf(p.y-bridge_z)<BRIDGE_WIDTH*.5+.6 and absf(p.x-river_center(bridge_z))<CROSSING_HALF_LENGTH+.35:
				return false
	return true

func _build_escape_marker() -> void:
	var at := mission_goal()
	escape_color = pigment(Color("#79d5b1"))
	escape_color.emission_enabled = true
	escape_color.emission = Color("#79d5b1")
	escape_color.emission_energy_multiplier = .58
	var ring := TorusMesh.new()
	ring.inner_radius = 1.35
	ring.outer_radius = 1.49
	ring.rings = 40
	ring.ring_segments = 8
	part(ring,at+Vector3.UP*.06,escape_color)
	plate(at+Vector3.UP*2.0,"撤离点",Color("#b3ffe1"),0,.012)

func _build_limits() -> void:
	var low := heights[0]
	var high := low
	# Bound the actual perimeter, including the high end of the snow slope.
	for i in GRID:
		for h in [heights[i],heights[(GRID-1)*GRID+i],heights[i*GRID],heights[i*GRID+GRID-1]]:
			low = minf(low,h)
			high = maxf(high,h)
	var height := high-low+6.
	var center_y := (low+high)*.5
	for side: float in [-1.,1.]:
		_movement_boundary(Vector3(side*WORLD_HALF,center_y,0.),Vector3(.25,height,WORLD_HALF*2.+.25))
		_movement_boundary(Vector3(0.,center_y,side*WORLD_HALF),Vector3(WORLD_HALF*2.+.25,height,.25))

func _movement_boundary(center: Vector3, size: Vector3, navigation := false) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = MeshTargets.BOUNDARY
	body.collision_mask = 0
	body.position = center
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	body.add_child(collision)
	add_child(body)
	if navigation:
		var footprint := Vector2(size.x,size.z)
		barriers.append(Rect2(Vector2(center.x,center.z)-footprint*.5,footprint))

func _setup_biome_grid() -> void:
	var last := Vector2i(floor((PLAY_HALF-.38)/STEP),floor((PLAY_HALF-.38)/STEP))
	grid.region = Rect2i(-last,last*2+Vector2i.ONE)
	grid.cell_size = Vector2.ONE*STEP
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	grid.update()
	for y in range(grid.region.position.y,grid.region.end.y):
		for x in range(grid.region.position.x,grid.region.end.x):
			var id := Vector2i(x,y)
			var p := grid.get_point_position(id)
			var h := height_at(p.x,p.y)
			var hx := height_at(p.x+STEP,p.y)
			var hz := height_at(p.x,p.y+STEP)
			var bridge_approach := kind == Kind.JUNGLE \
				and bridge_centers.any(func(bridge: Vector3):
					return absf(p.y-bridge.z)<BRIDGE_WIDTH*.5 and absf(p.x-bridge.x)<CROSSING_HALF_LENGTH)
			if maxf(absf(hx-h),absf(hz-h)) > STEP*.72 and not bridge_approach:
				grid.set_point_solid(id)
	for bound in barriers:
		var patch := bound.grow(NAV_CLEARANCE)
		var begin := Vector2i(ceil(patch.position.x/STEP),ceil(patch.position.y/STEP))
		var finish := Vector2i(ceil(patch.end.x/STEP),ceil(patch.end.y/STEP))
		grid.fill_solid_region(Rect2i(begin,finish-begin).intersection(grid.region))

func patrol_routes() -> Array[PackedVector3Array]:
	var routes: Array[PackedVector3Array] = []
	var local := PackedVector3Array([
		Vector3(-4.7,0,-4.4),Vector3(4.5,0,-4.2),
		Vector3(4.6,0,4.4),Vector3(-4.5,0,4.3)])
	for xf in sector_transforms:
		for variant in 3:
			var points := PackedVector3Array()
			for j in local.size():
				var point := local[(j+variant)%local.size()]
				var world := xf*point
				var id := nearest_cell(world)
				var snapped := grid.get_point_position(id)
				points.append(ground_point(Vector3(snapped.x,0,snapped.y)))
			routes.append(points)
	return routes
