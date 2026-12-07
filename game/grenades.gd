extends Node3D
## Small swept spheres: no rigid-body stack or per-grenade scene processing.
const RANGE := 20.0
const RADIUS := 5.0
const FUSE := 4.0
const GRAVITY := 9.8
const SIZE := .09
const CHARGE_TIME := 1.2
const MIN_ANGLE := 35.0
const MAX_ANGLE := 75.0
const Loadout := preload("res://game/scout_loadout.gd")

class Bomb:
	var position: Vector3
	var velocity: Vector3
	var age := 0.0
	var resting := false
	var visual: Node3D
	var owner_actor: OutpostActor

var game: Node3D
var bombs: Array[Bomb] = []
var preview: MeshInstance3D
var landing: MeshInstance3D
var preview_clock := 0.0
var sweep := PhysicsShapeQueryParameters3D.new()

func _ready() -> void:
	var shape := SphereShape3D.new()
	shape.radius = SIZE
	sweep.shape = shape
	sweep.collision_mask = MeshTargets.COVER | MeshTargets.BOUNDARY
	sweep.margin = .002
	preview = MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("#f2ba67")
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	preview.material_override = material
	add_child(preview)
	landing = MeshInstance3D.new()
	var ring := TorusMesh.new()
	ring.inner_radius = .22
	ring.outer_radius = .30
	ring.rings = 16
	ring.ring_segments = 6
	landing.mesh = ring
	landing.material_override = material
	add_child(landing)
	show_preview(false)

static func solution(from: Vector3, target: Vector3, charge: float) -> Dictionary:
	var finish := from+(target-from).limit_length(RANGE)
	var across := (finish-from).slide(Vector3.UP)
	var distance := across.length()
	if distance < .12:
		return {}
	var height := finish.y-from.y
	var minimum := maxf(deg_to_rad(MIN_ANGLE),atan2(height,distance)+deg_to_rad(5.))
	if minimum > deg_to_rad(MAX_ANGLE):
		return {}
	var angle := lerpf(minimum,deg_to_rad(MAX_ANGLE),clampf(charge/CHARGE_TIME,0.,1.))
	var denominator := 2.*pow(cos(angle),2.)*(distance*tan(angle)-height)
	if denominator <= .001:
		return {}
	var speed := sqrt(GRAVITY*distance*distance/denominator)
	var velocity := across.normalized()*speed*cos(angle)+Vector3.UP*speed*sin(angle)
	return {"target":finish,"velocity":velocity,"angle":rad_to_deg(angle),
		"time":distance/(speed*cos(angle)),"limited":from.distance_to(target)>RANGE}

func throw_from(owner_actor: OutpostActor, from: Vector3, target: Vector3, charge: float) -> bool:
	var plan := solution(from,target,charge)
	if plan.is_empty():
		return false
	var bomb := Bomb.new()
	bomb.position = from
	bomb.velocity = plan.velocity
	bomb.owner_actor = owner_actor
	bomb.visual = Loadout.grenade_model()
	add_child(bomb.visual)
	bomb.visual.position = from
	bombs.append(bomb)
	return true

func step(delta: float) -> void:
	for bomb in bombs.duplicate():
		# Never integrate beyond the detonation instant, even after a slow frame.
		var remaining := minf(delta,FUSE-bomb.age)
		while remaining > .00001 and not bomb.resting:
			var dt := minf(remaining,1./60.)
			_integrate(bomb,dt)
			remaining -= dt
		bomb.age += delta
		bomb.visual.position = bomb.position
		if not bomb.resting:
			bomb.visual.rotate_x(delta*5.)
		if bomb.age >= FUSE:
			detonate(bomb)
			bomb.visual.queue_free()
			bombs.erase(bomb)

func _integrate(bomb: Bomb, delta: float) -> void:
	var space := get_world_3d().direct_space_state
	var motion := bomb.velocity*delta+Vector3.DOWN*GRAVITY*delta*delta*.5
	bomb.velocity += Vector3.DOWN*GRAVITY*delta
	sweep.transform = Transform3D(Basis.IDENTITY,bomb.position)
	sweep.motion = motion
	var fractions := space.cast_motion(sweep)
	if fractions.size() < 2 or fractions[0] >= 1.0:
		bomb.position += motion
		return
	bomb.position += motion*maxf(0.,fractions[0]-.002)
	sweep.transform.origin += motion*minf(1.,fractions[1]+.003)
	sweep.motion = Vector3.ZERO
	var hit := space.get_rest_info(sweep)
	if hit.is_empty():
		var ray := PhysicsRayQueryParameters3D.create(bomb.position-motion.normalized()*SIZE,
			bomb.position+motion.normalized()*(SIZE+.06),MeshTargets.COVER|MeshTargets.BOUNDARY)
		hit = space.intersect_ray(ray)
	var normal: Vector3 = hit.get("normal",-motion.normalized())
	var inward := bomb.velocity.dot(normal)
	if inward < 0.:
		var tangent := bomb.velocity.slide(normal)
		bomb.velocity = tangent*(.66 if normal.y>.5 else .82)-normal*inward*.38
	bomb.position += normal*.004
	if normal.y > .5 and bomb.velocity.length() < .65:
		bomb.velocity = Vector3.ZERO
		bomb.resting = true

func exposed(origin: Vector3, target: OutpostActor) -> bool:
	var center := target.global_position+Vector3.UP*(.5 if target.crouch_amount>.5 else .8)
	if center.distance_squared_to(origin) > RADIUS*RADIUS:
		return false
	var ray := PhysicsRayQueryParameters3D.create(origin,center,MeshTargets.COVER|MeshTargets.BOUNDARY)
	ray.hit_from_inside = true
	return get_world_3d().direct_space_state.intersect_ray(ray).is_empty()

func detonate(bomb: Bomb) -> void:
	var origin := bomb.position+Vector3.UP*.035
	var hero_snapshot: Vector3 = game.hero.global_position
	var targets: Array[OutpostActor] = [game.hero]
	for guard: GuardBrain in game.guards:
		targets.append(guard.body)
	for target in targets:
		if target.alive() and exposed(origin,target):
			game.damage_actor(target,origin,target.global_position+Vector3.UP*.8,null,-1,bomb.owner_actor)
	game.fx.explosion(origin)
	game.audio.explosion(origin)
	if game.hell_director != null:
		# Hearing follows the blast; the search clue is frozen at detonation.
		game.hell_director.sound(origin,true,hero_snapshot)
	else:
		for guard: GuardBrain in game.guards:
			guard.notice(origin,18.,GuardBrain.Cue.GUNSHOT)

func danger(at: Vector3) -> Vector3:
	var threat := Vector3.INF
	var score := INF
	for bomb in bombs:
		# Account for incoming motion without tracing the player's current position.
		var predicted := bomb.position+bomb.velocity*minf(.25,FUSE-bomb.age)
		var distance := at.distance_squared_to(predicted)
		if distance < 6.5*6.5 and distance < score:
			threat = predicted
			score = distance
	return threat

func show_preview(show: bool, from := Vector3.ZERO, target := Vector3.ZERO, charge := 0., delta := .1) -> void:
	preview.visible = show
	landing.visible = show
	if not show:
		preview_clock = 0.
		return
	preview_clock -= delta
	if preview_clock > 0.:
		return
	preview_clock = .06
	var plan := solution(from,target,charge)
	if plan.is_empty():
		preview.hide()
		landing.hide()
		return
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	var prior := from
	var finish: Vector3 = plan.target
	var time := minf(FUSE,float(plan.time))
	for i in range(1,33):
		var t := time*i/32.
		var point: Vector3 = from+plan.velocity*t+Vector3.DOWN*GRAVITY*t*t*.5
		var ray := PhysicsRayQueryParameters3D.create(prior,point,MeshTargets.COVER|MeshTargets.BOUNDARY)
		var hit := get_world_3d().direct_space_state.intersect_ray(ray)
		if not hit.is_empty():
			point = hit.position
		mesh.surface_add_vertex(prior)
		mesh.surface_add_vertex(point)
		prior = point
		finish = point
		if not hit.is_empty():
			break
	mesh.surface_end()
	preview.mesh = mesh
	landing.position = finish+Vector3.UP*.025
