class_name PulseFX
extends Node3D

const GUIDE := Color(.77, 1.0, .92, .51)
const PLAYER_SHOT := Color(1.0, .82, .49, .68)
const GUARD_SHOT := Color(1.0, .53, .26, .75)

var line: MeshInstance3D
var endpoint: MeshInstance3D
var guide_radius := .012
var guide_hit_radius := .042
var cylinder := CylinderMesh.new()
var rng := RandomNumberGenerator.new()
var dark_guide:=false
var aiming:=false
var aim_camera:Camera3D
var recoil_open:=0.
var crosshair:Node3D
var arms:Array[MeshInstance3D]=[]
var edges:Array[MeshInstance3D]=[]

func _ready() -> void:
	rng.seed = 48277
	cylinder.height = 1.0
	cylinder.top_radius = 1.0
	cylinder.bottom_radius = 1.0
	cylinder.radial_segments = 8
	cylinder.rings = 1
	line = mesh_node(cylinder, GUIDE)
	var bead := SphereMesh.new()
	bead.radial_segments = 12
	bead.rings = 6
	bead.radius = 1.0
	bead.height = 2.0
	endpoint = mesh_node(bead, GUIDE.lightened(.14))
	crosshair=Node3D.new()
	add_child(crosshair)
	var bar:=BoxMesh.new()
	bar.size=Vector3.ONE
	for i in 4:
		for border in [true,false]:
			var n:=mesh_node(bar,Color.WHITE if border else GUIDE)
			remove_child(n)
			crosshair.add_child(n)
			(n.material_override as StandardMaterial3D).no_depth_test=true
			(n.material_override as StandardMaterial3D).render_priority=119 if border else 120
			(edges if border else arms).append(n)
	guide(false, Vector3.ZERO, Vector3.ZERO, false)

func mesh_node(mesh: Mesh, color: Color) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	n.material_override = mat
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(n)
	return n

func endpoints(mesh: MeshInstance3D, start: Vector3, finish: Vector3, width: float) -> void:
	var diff := finish-start
	var length := diff.length()
	mesh.global_transform = Transform3D(Basis(Quaternion(Vector3.UP, diff / maxf(length, .001))).scaled_local(Vector3(width, length, width)), (start+finish)*.5) if length > .001 else Transform3D(Basis.IDENTITY.scaled(Vector3.ONE*.001), start)

func guide(show: bool, start: Vector3, finish: Vector3, hit: bool, blocked := false) -> void:
	line.visible = show
	endpoint.visible = show and hit
	crosshair.visible=show and hit and aiming and is_instance_valid(aim_camera)
	if show:
		var color:=Color("#071a27") if dark_guide else GUIDE
		(line.material_override as StandardMaterial3D).albedo_color = color if not blocked else Color("#d9813e")
		(endpoint.material_override as StandardMaterial3D).albedo_color = color if dark_guide else GUIDE.lightened(.14)
		endpoints(line, start, finish, guide_radius)
		endpoint.scale = Vector3.ONE*guide_hit_radius
		endpoint.global_position = finish
		if crosshair.visible:
			endpoint.hide()
			var relative:=aim_camera.global_position-finish
			# Reticle occupies a constant visual angle even on distant slopes.
			var pixel:=maxf(guide_radius*1.3,relative.length()*.0011)
			var gap:=pixel*(3.6+clampf(recoil_open,0,1)*6.)
			var length:=pixel*5.
			crosshair.global_position=finish
			crosshair.global_basis=aim_camera.global_basis.orthonormalized()
			for i in 4:
				var d:Vector2=[Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN][i]
				var axis:=Vector3(d.x,d.y,0)
				arms[i].position=axis*(gap+length*.5)+Vector3.BACK*pixel*.2
				edges[i].position=axis*(gap+length*.5)
				arms[i].scale=Vector3(length if i<2 else pixel, pixel if i<2 else length,pixel*.1)
				edges[i].scale=arms[i].scale+Vector3(pixel*.9,pixel*.9,0)
				(arms[i].material_override as StandardMaterial3D).albedo_color=color if dark_guide else Color("#b9fff0")
				(edges[i].material_override as StandardMaterial3D).albedo_color=Color("#e5f4ee") if dark_guide else Color("#102a32")

func fade(n: MeshInstance3D, time: float) -> void:
	var tween := create_tween()
	tween.tween_property(n.material_override, "albedo_color:a", 0.0, time)
	tween.tween_callback(n.queue_free)

func discharge(start: Vector3, finish: Vector3, guard: bool, hit: bool) -> void:
	var color := GUARD_SHOT if guard else PLAYER_SHOT
	var streak := mesh_node(cylinder, color)
	endpoints(streak, start, finish, .009)
	fade(streak, .062)
	var spark := SphereMesh.new()
	spark.radial_segments = 9
	spark.rings = 4
	spark.radius = .046
	spark.height = .092
	var flash_cone := CylinderMesh.new()
	flash_cone.top_radius = .001
	flash_cone.bottom_radius = .055
	flash_cone.height = .21
	flash_cone.radial_segments = 7
	var flash := mesh_node(flash_cone, Color(1.0,.85,.55,.95))
	var shot_axis := (finish-start).normalized()
	flash.global_position = start+shot_axis*.10
	flash.quaternion = Quaternion(Vector3.UP, shot_axis) if not shot_axis.is_zero_approx() else Quaternion.IDENTITY
	fade(flash, .046)
	var light := OmniLight3D.new()
	light.light_color = Color("#ffb969")
	light.light_energy = .57
	light.omni_range = 1.65
	add_child(light)
	light.global_position = start
	var glint := create_tween()
	glint.tween_property(light, "light_energy", 0.0, .039)
	glint.tween_callback(light.queue_free)
	if hit:
		var glow := mesh_node(spark, color.lightened(.18))
		glow.global_position = finish
		fade(glow, .23)
		for i in 4:
			var flake := mesh_node(spark, color)
			flake.scale = Vector3.ONE * .34
			flake.global_position = finish
			var tween := create_tween()
			tween.tween_property(flake, "global_position", finish + Vector3(rng.randf_range(-.29,.29), rng.randf_range(.12,.38), rng.randf_range(-.29,.29)), .21).set_ease(Tween.EASE_OUT)
			fade(flake, .21)

func explosion(at: Vector3) -> void:
	var mesh := SphereMesh.new()
	mesh.radius = .35
	mesh.height = .7
	mesh.radial_segments = 12
	mesh.rings = 5
	var flash := mesh_node(mesh,Color("#ffd698"))
	flash.global_position = at
	create_tween().tween_property(flash,"scale",Vector3.ONE*6.,.20)
	fade(flash,.28)
	for i in 8:
		var fragment := mesh_node(mesh,Color("#8f7d66"))
		fragment.global_position = at
		fragment.scale = Vector3.ONE*.30
		var direction := Vector3(cos(i*TAU/8.),.4+float(i%3)*.17,sin(i*TAU/8.))
		create_tween().tween_property(fragment,"global_position",at+direction*1.8,.48).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		fade(fragment,.5)
