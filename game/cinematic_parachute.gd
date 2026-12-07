extends "res://game/cinematic_props.gd"
## Ram-air canopy, suspension lines and a connected riser pose.
const Actor := preload("res://game/presentation_actor.gd")
const SPAN := 5.3
const CELLS := 10
var passenger: Actor
var left_grip := Vector3(-.31,1.46,-.20)
var right_grip := Vector3(.31,1.46,-.20)

func skin_vertex(st: SurfaceTool, u: float, v: float, upper: bool) -> void:
	st.set_uv(Vector2(u,v))
	st.add_vertex(canopy(u,v,upper))

func canopy(u: float, v: float, upper: bool) -> Vector3:
	var span := u*2.-1.
	var crown := sin(pow(v,.75)*PI)
	var ripple := .042*absf(sin(PI*u*CELLS))*crown
	var y := 3.95-.80*span*span+.15*v
	y += (.40*crown+ripple) if upper else -.13*crown
	return Vector3(span*SPAN*.5,y,lerpf(-1.37,1.02,v)+span*span*.48)

func _ready() -> void:
	var shades := [Color("#5b634e"),Color("#70775a"),Color("#a8a077"),Color("#c68f54")]
	for cell in CELLS:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var a := float(cell)/CELLS
		var b := float(cell+1)/CELLS
		for upper: bool in [true,false]:
			for i in 8:
				var t := i/8.
				var n := (i+1)/8.
				var uv := [Vector2(a,t),Vector2(a,n),Vector2(b,t),Vector2(b,t),Vector2(a,n),Vector2(b,n)]
				if upper: uv.reverse()
				for p: Vector2 in uv: skin_vertex(st,p.x,p.y,upper)
		st.generate_normals()
		var color: Color = shades[3 if cell in [1,8] else 2 if cell in [4,5] else cell%2]
		var fabric := material(color,0.)
		fabric.cull_mode = BaseMaterial3D.CULL_DISABLED
		fabric.roughness = .94
		part(self,st.commit(),Vector3.ZERO,fabric)
	var line := material(Color("#d5c6a7"),0.)
	var strap := material(Color("#47483a"),0.)
	for side: float in [-1.,1.]:
		var grip := left_grip if side<0 else right_grip
		var riser := grip+Vector3(side*.09,.33,.035)
		strut(self,Vector3(side*.18,.83,.13),riser,.023,strap)
		for offset: float in [.13,.28,.43]:
			for chord: float in [.20,.73]:
				strut(self,riser,canopy(.5+side*offset,chord,false),.009,line)
		var latch := box(self,grip,Vector3(.035,.15,.04),material(Color("#d7a264")))
		latch.rotation.z = side*-.22
	passenger = Actor.new()
	add_child(passenger)

func sample(time: float, battlefield: Vector3) -> void:
	passenger.position = Vector3(.036*sin(time*1.6),.016*sin(time*2.4),0.)
	passenger.rotation.z = .025*sin(time*1.6)
	passenger.parachute_pose(time,to_global(left_grip),to_global(right_grip))
	passenger.look_toward(battlefield,.52,.5)
