extends Node3D
## This small set renders live into a fixed camera, independently of the XR rig.

var scout: OutpostActor
var clock := 0.0
var sand := StandardMaterial3D.new()
var clay := StandardMaterial3D.new()
var stone := StandardMaterial3D.new()
var timber := StandardMaterial3D.new()

func build_set() -> void:
	sand.albedo_texture = load("res://assets/materials/gravelly_sand_diff_1k.jpg")
	sand.albedo_color = Color("#c9ad84")
	sand.uv1_scale = Vector3(7,7,1)
	clay.albedo_texture = load("res://assets/materials/yellow_plaster_02_diff_1k.jpg")
	clay.albedo_color = Color("#bca07c")
	clay.uv1_triplanar = true
	clay.uv1_world_triplanar = true
	clay.uv1_scale = Vector3.ONE*.66
	stone.albedo_color = Color("#906e4e")
	timber.albedo_color = Color("#543a2b")
	var sky := Sky.new()
	var panorama := PanoramaSkyMaterial.new()
	panorama.panorama = load("res://assets/environment/dust_basin_sky.jpg")
	sky.sky_material = panorama
	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#c9d5df")
	env.ambient_light_energy = .68
	env.ambient_light_sky_contribution = 0.0
	env.fog_enabled = true
	env.fog_density = .014
	env.fog_light_color = Color("#d2b18b")
	env.fog_sky_affect = .08
	world.environment = env
	add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42,32,-11)
	sun.light_color = Color("#ffe2b7")
	sun.light_energy = 1.08
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 24.0
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-24,164,0)
	fill.light_color = Color("#bcd9eb")
	fill.light_energy = .26
	add_child(fill)
	box(Vector3(0,-.13,9),Vector3(55,.24,56),sand)
	house(Vector3(3.2,0,5.7),Vector3(3.3,2.9,3.3))
	house(Vector3(-5.7,0,9.5),Vector3(4.2,3.15,3.7))
	house(Vector3(-.8,0,15.2),Vector3(5.3,2.6,4.5))
	box(Vector3(-2.7,.40,4.4),Vector3(3.7,.82,.35),clay)
	box(Vector3(-2.7,.86,4.4),Vector3(3.78,.11,.46),stone)
	for p: Vector3 in [Vector3(3.3,.30,2.7),Vector3(4.08,.37,2.84),Vector3(-3.2,.30,3.55)]:
		box(p,Vector3(.72,p.y*2,.68),timber)
		for y in [-.18,.19]:
			box(p+Vector3(0,y,-.345),Vector3(.74,.052,.045),stone)
	var rng := RandomNumberGenerator.new()
	rng.seed = 6173
	for i in 32:
		var p := Vector3(rng.randf_range(-8,8),0,rng.randf_range(-.9,18))
		var r := rng.randf_range(.07,.26)
		box(p,Vector3(r,.35*r,r*.8),stone).rotation.y = rng.randf_range(0.,TAU)
	var camera := Camera3D.new()
	camera.fov = 34.
	camera.near = .05
	camera.far = 110.
	add_child(camera)
	camera.look_at_from_position(Vector3(.1,1.6,-4.75),Vector3(0,1.08,.40))
	camera.make_current()

func build_scout() -> void:
	scout = OutpostActor.new()
	scout.position = Vector3(1.07,0,0)
	scout.rotation.y = -.39
	add_child(scout)

func _process(delta: float) -> void:
	if scout == null:
		return
	clock = fposmod(clock+delta,11.7)
	var inspect_rifle := clock >= 2.9 and clock < 5.15
	var look_around := clock >= 5.15 and clock < 10.1
	scout.play(&"scan" if look_around else &"idle")
	scout.tick_pose(delta)
	if inspect_rifle:
		scout.pose_reload((clock-2.9)/2.25)
	else:
		var sweep := sin(clock*1.75)*.23 if look_around else .04*sin(clock*1.1)
		scout.pose_barrel(Basis(Vector3.UP,scout.rotation.y+sweep)*Vector3(0,-.11,-1).normalized())

func box(at: Vector3, extent: Vector3, material: Material) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = extent
	instance.mesh = mesh
	instance.material_override = material
	instance.position = at
	add_child(instance)
	return instance

func house(at: Vector3, extent: Vector3) -> void:
	box(at+Vector3.UP*extent.y*.5,extent,clay)
	box(at+Vector3.UP*(extent.y+.07),Vector3(extent.x+.13,.15,extent.z+.16),stone)
	var front := Vector3(0,0,-extent.z*.5-.012)
	box(at+front+Vector3(.32,.76,0),Vector3(.77,1.52,.035),timber)
	box(at+front+Vector3(-extent.x*.29,extent.y*.68,0),Vector3(.48,.52,.034),timber)
	for i in 5:
		box(at+front+Vector3(lerpf(-extent.x*.43,extent.x*.43,i/4.),extent.y-.20,-.10),
			Vector3(.105,.12,.30),timber)
