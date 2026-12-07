extends "res://game/cinematic_props.gd"
## Utility snowmobile with twin skis, moving track and steerable rider grips.
const Actor := preload("res://game/presentation_actor.gd")
var passenger: Actor
var skis: Array[Node3D] = []
var lugs: Array[MeshInstance3D] = []
var left_grip := Vector3(-.32,1.10,-.40)
var right_grip := Vector3(.32,1.10,-.40)
var dark := material(Color("#213037"))
var rubber := material(Color("#171d21"),0.)
var steel := material(Color("#8b9daa"),.65)
var paint := material(Color("#a23d24"),.18)

func _ready() -> void:
	var track := CapsuleMesh.new()
	track.radius = .16
	track.height = 1.50
	track.radial_segments = 12
	track.rings = 3
	var belt := part(self,track,Vector3(0,.17,.52),rubber)
	belt.rotation.x = PI*.5
	belt.scale.x = 1.68
	for i in 14:
		lugs.append(box(self,Vector3.ZERO,Vector3(.55,.028,.057),dark))
	box(self,Vector3(0,.40,.37),Vector3(.78,.22,1.87),dark)
	box(self,Vector3(0,.55,.61),Vector3(.66,.24,1.37),paint)
	box(self,Vector3(0,.74,.37),Vector3(.45,.19,.95),rubber)
	box(self,Vector3(0,.64,.99),Vector3(.55,.075,.55),steel)
	for x: float in [-.32,.32]:
		box(self,Vector3(x,.38,.24),Vector3(.23,.055,1.05),steel)
		for i in 6:
			box(self,Vector3(x,.41,-.18+i*.166),Vector3(.15,.017,.038),dark)
	var cowl := box(self,Vector3(0,.68,-.61),Vector3(.70,.42,.88),paint)
	cowl.rotation.x = .14
	var hood := box(self,Vector3(0,.86,-.51),Vector3(.61,.12,.67),paint)
	hood.rotation.x = .29
	for x: float in [-.16,.16]:
		var lamp := material(Color("#f1e9c6"),0.)
		lamp.emission_enabled = true
		lamp.emission = Color("#ffe6b4")
		lamp.emission_energy_multiplier = .35
		box(self,Vector3(x,.75,-1.054),Vector3(.23,.104,.025),lamp).rotation.x = .14
	var windscreen := box(self,Vector3(0,1.02,-.68),Vector3(.50,.24,.034),material(Color("#3c6b79"),.65))
	windscreen.rotation.x = -.41
	strut(self,Vector3(0,.82,-.43),Vector3(0,1.04,-.32),.035,steel)
	strut(self,left_grip,right_grip,.025,steel)
	for grip: Vector3 in [left_grip,right_grip]:
		strut(self,grip-Vector3(.062,0,0),grip+Vector3(.062,0,0),.038,rubber)
	for side: float in [-1.,1.]:
		var ski := Node3D.new()
		ski.position = Vector3(side*.54,.060,-.76)
		add_child(ski)
		skis.append(ski)
		box(ski,Vector3(0,0,-.09),Vector3(.21,.074,1.30),dark)
		box(ski,Vector3(0,.094,-.81),Vector3(.20,.060,.29),dark).rotation.x = .64
		strut(self,Vector3(side*.21,.44,-.69),ski.position+Vector3(0,.09,0),.042,steel)
		strut(self,Vector3(side*.23,.64,-.57),ski.position+Vector3(0,.17,0),.036,paint)
		strut(self,Vector3(side*.21,.42,-.39),ski.position+Vector3(0,.12,.14),.030,steel)
	passenger = Actor.new()
	passenger.position = Vector3(0,.17,.12)
	add_child(passenger)

func sample(time: float, motion: float, travel: float, battlefield: Vector3) -> void:
	for i in lugs.size():
		var u := fposmod(i/float(lugs.size())+travel*.45,1.)
		var curve := (u-.5)*TAU
		lugs[i].position = Vector3(0,.17+.159*cos(curve),.52+.70*sin(curve))
		lugs[i].rotation.x = .22*sin(curve)
	for ski in skis: ski.rotation.y = motion*.09*sin(time*1.1)
	passenger.ride_pose(time,motion,to_global(left_grip),to_global(right_grip))
	if motion<.4:
		var look := battlefield.lerp(to_global(Vector3(0,1.64,-20)),smoothstep(0.,.40,motion))
		passenger.look_toward(look,.65,.55)
