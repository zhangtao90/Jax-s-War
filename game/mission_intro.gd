extends Node3D
## A short rendered shot of each preset map; use the actual mission as the destination.
const Bird := preload("res://game/little_bird.gd")
const Chute := preload("res://game/cinematic_parachute.gd")
const Snowmobile := preload("res://game/cinematic_snowmobile.gd")
const Landscape := preload("res://game/cinematic_landscape.gd")
const DURATION := 12.
const DESERT := 0
const JUNGLE := 1
const SNOW := 2
const HORIZON_NAMES := ["HazeApron","Floodplain","MountainCirque"]
const AERIAL_START_REFERENCE := [Vector3(-91.,53.,171.),Vector3(-91.,78.,171.)]
const AERIAL_START_DISTANCE_SCALE := 1.25
# Keep the framing of the original shots at six seconds as the closest approach.
const AERIAL_FINISH := [Vector3(-52.,31.5,98.),Vector3(-55.51,51.435,104.57)]
var biome := DESERT
var field: OutpostArena
var battlefield := Vector3.ZERO
var horizon: MeshInstance3D
var saved_material: Material
var saved_mesh: Mesh
var water: MeshInstance3D
var saved_water: Material
var vehicle: Node3D
var scenery: Landscape
var stop_progress := 0.
var snow_motion := 0.

func _ready() -> void:
	var center := field.map_bounds().get_center()
	battlefield = field.ground_point(Vector3(center.x,0,center.y))+Vector3.UP*1.2
	horizon = field.find_child(HORIZON_NAMES[biome],true,false) as MeshInstance3D
	if is_instance_valid(horizon):
		saved_material = horizon.material_override
		saved_mesh = horizon.mesh
		if saved_material is StandardMaterial3D:
			var solid := saved_material.duplicate() as StandardMaterial3D
			solid.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
			horizon.material_override = solid
		elif biome==SNOW:
			# Setting ALPHA to 1 still uses the transparent pass. This material
			# writes depth so distant triangles cannot draw over slopes in front.
			var solid := ShaderMaterial.new()
			solid.shader = preload("res://game/cinematic_snow_terrain.gdshader")
			horizon.material_override = solid
		horizon.mesh = Landscape.extended_horizon(saved_mesh,biome)
	scenery = Landscape.new()
	add_child(scenery)
	if biome!=DESERT:
		scenery.sample_mesh(saved_mesh)
		water = field.find_child("WetlandWater" if biome==JUNGLE else "GlacialTarn",true,false) as MeshInstance3D
		if is_instance_valid(water):
			saved_water = water.material_override
			water.material_override = preload("res://game/biome_horizon.gd").water(biome==SNOW)
		scenery.stand_of_trees(biome==SNOW)
	match biome:
		DESERT: vehicle = Bird.new()
		JUNGLE: vehicle = Chute.new()
		SNOW:
			scenery.build_ridge()
			vehicle = Snowmobile.new()
	add_child(vehicle)

func environment() -> Environment:
	var original := field.find_children("*","WorldEnvironment",false,false)[0] as WorldEnvironment
	var env := original.environment.duplicate() as Environment
	env.background_mode = Environment.BG_SKY
	env.sky = preload("res://game/virtual_sky.gd").build(biome)
	env.fog_sky_affect = .13
	env.ambient_light_energy = .78
	if biome==DESERT:
		env.ambient_light_color = Color("#c1cbd0")
		env.fog_density = .0017
	else:
		env.fog_density = .0021 if biome==JUNGLE else .0029
		env.fog_light_color = Color("#b4c7bb") if biome==JUNGLE else Color("#bed5e3")
	return env

func fov() -> float:
	return [65.,65.,58.][biome]

func sample(time: float) -> Transform3D:
	var t := clampf(time/DURATION,0.,1.)
	if biome==SNOW:
		# Cruise up the ridge, brake smoothly and hold on the crest for the reveal.
		var u := minf(1.,t/.76)
		stop_progress = 1.-pow(1.-u,1.85)
		var along := lerpf(-40.,.30,stop_progress)
		var at := scenery.trail_point(along)
		var ahead := scenery.trail_point(along+.45)
		snow_motion = pow(1.-u,.85)
		var facing := (ahead-at).normalized()
		vehicle.position = at+Vector3.UP*(.039+.026*sin(time*23.)*snow_motion)
		vehicle.basis = Basis.looking_at(facing)
		vehicle.sample(time,snow_motion,along+40.,battlefield)
		scenery.update_tracks(along)
		var reveal := smoothstep(.42,.85,t)
		var frame := Transform3D(Basis.looking_at(facing.slide(Vector3.UP)),vehicle.position)
		var from := frame*Vector3(lerpf(3.65,3.04,reveal),lerpf(2.10,4.15,reveal),4.25)
		var target := frame*Vector3(lerpf(.04,.90,reveal),lerpf(1.03,-.38,reveal),lerpf(-1.55,-4.65,reveal))
		return Transform3D(Basis.IDENTITY,from).looking_at(target)
	var start: Vector3 = battlefield.lerp(AERIAL_START_REFERENCE[biome],AERIAL_START_DISTANCE_SCALE)
	var finish: Vector3 = AERIAL_FINISH[biome]
	vehicle.position = start.lerp(finish,t)
	vehicle.basis = Basis.looking_at((finish-start).slide(Vector3.UP))
	if biome==DESERT:
		var steady_frame := vehicle.global_transform
		vehicle.position += vehicle.basis*Vector3(.055*sin(time*.92),.092*sin(time*1.44),0.)
		vehicle.rotate_object_local(Vector3.FORWARD,.034*sin(time*1.08)+.008*sin(time*1.86))
		vehicle.rotate_object_local(Vector3.RIGHT,.018*sin(time*1.56))
		vehicle.sample(time,battlefield)
		# Follow the route fully, but only pick up a little of the airframe's sway.
		var camera_frame := steady_frame.interpolate_with(vehicle.global_transform,.35)
		# The wider side-rear shot keeps the entire rotor sweep above the passenger.
		return framed(camera_frame,Vector3(3.85,1.62,5.25),Vector3(.53,1.40,-.56))
	vehicle.position.y += .19*sin(time*1.5)
	vehicle.rotate_object_local(Vector3.FORWARD,.085*sin(time*1.12))
	vehicle.sample(time,battlefield)
	return framed(vehicle.global_transform,Vector3(3.75,2.85,4.22),Vector3(.35,1.82,-1.7))

func framed(frame: Transform3D, from: Vector3, target: Vector3) -> Transform3D:
	return Transform3D(Basis.IDENTITY,frame*from).looking_at(frame*target)

func restore_horizon() -> void:
	if is_instance_valid(horizon):
		horizon.material_override = saved_material
		horizon.mesh = saved_mesh
	if is_instance_valid(water): water.material_override = saved_water
	horizon = null
	water = null

func _exit_tree() -> void:
	restore_horizon()
