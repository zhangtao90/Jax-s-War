extends Node3D
const Actor := preload("res://game/presentation_actor.gd")
const Scout := preload("res://game/high_detail_scout.gd")
const CAMERA_OFFSET := Vector3(0,2.9,10.4)
const REPORT_CENTRE_HEIGHT := 1.60
const HEAD_DROP_METRES := .25
const VIEW_DISTANCE_METRES := 10.4
var actors: Array[Actor] = []
var won := false

func _ready() -> void:
	position = Vector3(0,-500,0)
	var floor_mesh := CylinderMesh.new()
	floor_mesh.top_radius = 9.
	floor_mesh.bottom_radius = 9.
	floor_mesh.height = .14
	floor_mesh.radial_segments = 48
	var floor_node := MeshInstance3D.new()
	floor_node.mesh = floor_mesh
	floor_node.position.y = -.10
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("#17252a")
	mat.roughness = .68
	floor_node.material_override = mat
	add_child(floor_node)
	for i in 3:
		var actor: Actor = Scout.new() if i==0 else Actor.new()
		actor.kind = i
		actor.fit_result_arms = i!=0
		actor.position = [Vector3(-2.9,0,0),Vector3(2.5,0,.16),Vector3(3.85,0,-.20)][i]
		actor.rotation.y = Scout.reference_yaw(CAMERA_OFFSET-actor.position) if i==0 else [PI+.16,PI-.18][i-1]
		actor.scale = Vector3.ONE*(1.55 if i==0 else 1.38)
		add_child(actor)
		actors.append(actor)
	for side in [-1.,1.]:
		var light := OmniLight3D.new()
		light.position = Vector3(side*4.5,3.2,3.5)
		light.light_color = Color("#f4d9a1") if side<0 else Color("#adcdd4")
		light.light_energy = 2.2
		light.omni_range = 10.
		light.shadow_enabled = true
		add_child(light)
	var rim := OmniLight3D.new()
	rim.position = Vector3(0,4,-2.5)
	rim.light_color = Color("#91a4ac")
	rim.light_energy = 2.
	rim.omni_range = 11.
	add_child(rim)

func sample(time: float) -> void:
	for i in actors.size(): actors[i].perform(won if i==0 else not won,time)

func camera_pose() -> Transform3D:
	return Transform3D(Basis.IDENTITY,position+CAMERA_OFFSET).looking_at(position+Vector3(0,1.7,0))

func xr_origin_from_head(head_metres: Transform3D) -> Transform3D:
	# Place the isolated virtual stage in tracking space from one saved pose.
	# Only yaw belongs in the origin: removing pitch or roll would tilt the
	# entire stage against the room's horizontal floor.
	var forward := -head_metres.basis.z
	var yaw := PoseInput.facing_yaw(forward) if Vector2(forward.x,forward.z).length_squared() > .00001 \
		else atan2(-head_metres.basis.x.z,head_metres.basis.x.x)
	var basis := Basis(Vector3.UP,-yaw)
	var eye := global_position+Vector3(0,REPORT_CENTRE_HEIGHT+HEAD_DROP_METRES,VIEW_DISTANCE_METRES)
	return Transform3D(basis,eye-basis*head_metres.origin)
