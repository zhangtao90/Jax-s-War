extends "res://game/cinematic_props.gd"
## Rounded open-door light helicopter, with a sideways seated scout.
const Actor := preload("res://game/presentation_actor.gd")
const Rotor := preload("res://game/cinematic_rotor.gdshader")
const MAIN_RAD_PER_SEC := TAU*390./60.
const TAIL_RAD_PER_SEC := 51.
const SHUTTER_SECONDS := .014
const HULL_SIDES := 24
# Longitudinal station: (z, center height, half-width, half-height).
const HULL := [
	Vector4(-1.89,1.15,0.,0.), Vector4(-1.83,1.16,.22,.23),
	Vector4(-1.70,1.21,.46,.40), Vector4(-1.52,1.26,.62,.54),
	Vector4(-1.27,1.29,.73,.62), Vector4(-.92,1.31,.79,.67),
	Vector4(-.64,1.31,.81,.68), Vector4(.18,1.31,.81,.68),
	Vector4(.92,1.32,.76,.62), Vector4(1.11,1.35,.66,.53),
	Vector4(1.33,1.41,.46,.35), Vector4(1.55,1.49,.25,.19),
	Vector4(1.73,1.55,.10,.11), Vector4(1.77,1.55,0.,0.),
]
const DOOR_FRONT := 6
const DOOR_REAR := 8
var main_blur: ShaderMaterial
var tail_blur: ShaderMaterial
var passenger: Actor
var olive := material(Color("#454c3b"))
var dark := material(Color("#182226"))
var trim := material(Color("#899285"))
var glass := material(Color("#385767"),.38)

func _ready() -> void:
	# The open doorway exposes the inside of the shell and the opposite window.
	olive.cull_mode = BaseMaterial3D.CULL_DISABLED
	glass.cull_mode = BaseMaterial3D.CULL_DISABLED
	glass.roughness = .23
	build_hull()
	box(self,Vector3(0,.755,.13),Vector3(1.02,.085,1.53),dark)
	for x in [-.72,.72]:
		box(self,Vector3(x,.82,.30),Vector3(.28,.095,1.19),dark)
		strut(self,Vector3(x,.757,-.31),Vector3(x,.757,.89),.035,trim)
	var nacelle := SphereMesh.new()
	nacelle.radial_segments = 16
	nacelle.rings = 7
	var engine := part(self,nacelle,Vector3(0,1.99,.42),olive)
	engine.scale = Vector3(.86,.58,1.65)
	for sign_x in [-1.,1.]:
		for i in 5:
			var z := .09+i*.12
			var vent := box(self,Vector3(sign_x*(.40+.022*sin(i*PI/4.)),2.05,z),Vector3(.018,.083,.046),dark)
			vent.rotation.z = sign_x*-.22
		taper(self,Vector3(.28*sign_x,1.78,1.04),Vector3(.20*sign_x,1.70,1.41),.088,.074,dark,10)
	taper(self,Vector3(0,1.52,1.40),Vector3(0,1.68,4.22),.142,.081,olive,12)
	var tailplane := SphereMesh.new()
	tailplane.radial_segments = 12
	tailplane.rings = 4
	var stabilizer := part(self,tailplane,Vector3(0,1.66,3.51),olive)
	stabilizer.scale = Vector3(1.36,.084,.51)
	build_tail_fin()
	for x in [-.98,.98]:
		taper(self,Vector3(x,.18,1.67),Vector3(x,.18,-1.44),.065,.065,dark,10)
		taper(self,Vector3(x,.18,-1.44),Vector3(x,.242,-1.63),.065,.065,dark,10)
		taper(self,Vector3(x,.242,-1.63),Vector3(x,.42,-1.83),.065,.055,dark,10)
		for z in [-.66,.83]:
			strut(self,Vector3(x,.20,z),Vector3(x*.58,.73,z),.055,trim)
	strut(self,Vector3(0,2.04,.12),Vector3(0,2.62,.12),.075,trim)
	var main_center := Vector3(0,2.6,.12)
	var tail_center := Vector3(.18,1.95,4.1)
	strut(self,main_center-Vector3.UP*.06,main_center+Vector3.UP*.06,.15,dark)
	strut(self,tail_center-Vector3.RIGHT*.055,tail_center+Vector3.RIGHT*.055,.065,dark)
	batch_airframe()
	main_blur = rotor_disc(main_center,PlaneMesh.FACE_Y,3.775,5,.085,MAIN_RAD_PER_SEC)
	tail_blur = rotor_disc(tail_center,PlaneMesh.FACE_X,.525,4,.0375,TAIL_RAD_PER_SEC)
	passenger = Actor.new()
	passenger.armed = true
	passenger.position = Vector3(.85,.32,.30)
	passenger.rotation.y = -PI*.5
	add_child(passenger)
	passenger.sit(0.)

func hull_point(station: int, side: int) -> Vector3:
	var profile: Vector4 = HULL[station]
	var angle := TAU*side/HULL_SIDES
	return Vector3(profile.z*cos(angle),profile.y+profile.w*sin(angle),profile.x)

func door_side(side: int) -> bool:
	var angle := TAU*(side+.5)/HULL_SIDES
	return cos(angle)>0. and sin(angle)>-.7071 and sin(angle)<.866

func hull_vertex(surface: SurfaceTool, station: int, side: int) -> void:
	var point := hull_point(station,side)
	var along := hull_point(mini(station+1,HULL.size()-1),side)-hull_point(maxi(0,station-1),side)
	var around := hull_point(station,side+1)-hull_point(station,side-1)
	var normal := around.cross(along).normalized()
	if around.length_squared()<.00001: normal = Vector3.FORWARD if station==0 else Vector3.BACK
	surface.set_normal(normal)
	surface.set_uv(Vector2(side/float(HULL_SIDES),station/float(HULL.size()-1)))
	surface.add_vertex(point)

func build_hull() -> void:
	var skin := SurfaceTool.new()
	var glazing := SurfaceTool.new()
	skin.begin(Mesh.PRIMITIVE_TRIANGLES)
	glazing.begin(Mesh.PRIMITIVE_TRIANGLES)
	skin.set_material(olive)
	glazing.set_material(glass)
	for station in HULL.size()-1:
		for side in HULL_SIDES:
			var cabin := station>=DOOR_FRONT and station<DOOR_REAR
			if cabin and door_side(side): continue
			var windshield := side<12 and station>0 and station<DOOR_FRONT
			var window := cabin and side>=8 and side<11
			var surface := glazing if windshield or window else skin
			if station>0:
				hull_vertex(surface,station,side)
				hull_vertex(surface,station+1,side)
				hull_vertex(surface,station,side+1)
			if station+1<HULL.size()-1:
				hull_vertex(surface,station,side+1)
				hull_vertex(surface,station+1,side)
				hull_vertex(surface,station+1,side+1)
	skin.index()
	glazing.index()
	part(self,glazing.commit(skin.commit()),Vector3.ZERO,null)
	# Thin gasket around the windscreen, with a split down the front centre.
	for j in range(1,DOOR_FRONT):
		for side in [0,6,12]:
			gasket(hull_point(j,side),hull_point(j+1,side),.017)
	for side in range(12):
		gasket(hull_point(DOOR_FRONT,side),hull_point(DOOR_FRONT,side+1),.019)
	for j in [DOOR_FRONT,DOOR_REAR]:
		for side in HULL_SIDES:
			if door_side(side):
				gasket(hull_point(j,side),hull_point(j,side+1),.019)
	for side in [4,8,11,21]:
		for j in range(DOOR_FRONT,DOOR_REAR):
			gasket(hull_point(j,side),hull_point(j+1,side),.019)

func gasket(a: Vector3, b: Vector3, radius: float) -> void:
	taper(self,a,b,radius,radius,dark,4,false)

func build_tail_fin() -> void:
	# Cross sections from the bottom of the tail fin to the rounded swept tip.
	var profile := [
		Vector4(1.40,4.28,.015,.007), Vector4(1.48,4.26,.17,.035),
		Vector4(1.68,4.20,.28,.055), Vector4(2.02,4.20,.29,.062),
		Vector4(2.42,4.28,.20,.046), Vector4(2.56,4.32,.135,.032),
		Vector4(2.61,4.32,.045,.014), Vector4(2.62,4.32,0.,0.),
	]
	const SIDES := 10
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for station: Vector4 in profile:
		for i in SIDES:
			var angle := TAU*i/SIDES
			surface.add_vertex(Vector3(station.w*cos(angle),station.x,station.y+station.z*sin(angle)))
	for station in profile.size()-1:
		for i in SIDES:
			var a := station*SIDES+i
			var b := station*SIDES+(i+1)%SIDES
			for j: int in [a,b,a+SIDES,b,b+SIDES,a+SIDES]: surface.add_index(j)
	surface.generate_normals()
	part(self,surface.commit(),Vector3.ZERO,olive)

func taper(parent: Node3D, a: Vector3, b: Vector3, r0: float, r1: float, mat: Material, sides: int,
		capped := true) -> void:
	var mesh := CylinderMesh.new()
	mesh.bottom_radius = r0
	mesh.top_radius = r1
	mesh.height = a.distance_to(b)
	mesh.radial_segments = sides
	mesh.rings = 0
	mesh.cap_top = capped
	mesh.cap_bottom = capped
	var node := part(parent,mesh,(a+b)*.5,mat)
	node.quaternion = Quaternion(Vector3.UP,(b-a).normalized())

func batch_airframe() -> void:
	# The extra contours should not cost a draw call per seal or strut.
	var batches: Dictionary[Material,SurfaceTool] = {}
	for piece: MeshInstance3D in get_children():
		for surface in piece.mesh.get_surface_count():
			var mat := piece.material_override if piece.material_override!=null else piece.mesh.surface_get_material(surface)
			if not batches.has(mat):
				var builder := SurfaceTool.new()
				builder.begin(Mesh.PRIMITIVE_TRIANGLES)
				batches[mat] = builder
			batches[mat].append_from(piece.mesh,surface,piece.transform)
		piece.free()
	for mat in batches:
		var node := part(self,batches[mat].commit(),Vector3.ZERO,mat)
		node.name = "Airframe"

func rotor_disc(at: Vector3, axis: PlaneMesh.Orientation, radius: float, blades: int,
		chord_radius: float, speed: float) -> ShaderMaterial:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE*(2.*radius)
	quad.orientation = axis
	var blur := ShaderMaterial.new()
	blur.shader = Rotor
	blur.set_shader_parameter(&"blade_count",float(blades))
	blur.set_shader_parameter(&"half_chord",chord_radius/radius)
	blur.set_shader_parameter(&"shutter_sectors",minf(.47,SHUTTER_SECONDS*speed*blades/TAU))
	part(self,quad,at,blur).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return blur

func sample(time: float, battlefield: Vector3) -> void:
	main_blur.set_shader_parameter(&"angle_rad",time*MAIN_RAD_PER_SEC)
	tail_blur.set_shader_parameter(&"angle_rad",time*TAIL_RAD_PER_SEC)
	passenger.sit(time)
	passenger.look_toward(battlefield,deg_to_rad(67.),deg_to_rad(27.))
