extends RefCounted
## Shared reciprocal velocity constraints. All agents see one immutable snapshot;
## solving a group never reads positions already moved by an earlier agent.
const HORIZON := 1.6
const RADIUS := .31
const NEAR := 3.6
const INTERVAL := .10
const EPS := .00001
var arena: OutpostArena
var clock := 0.
var velocities := {}
var groups: Array[Array] = []
var solve_count := 0
var solve_usec := 0

func _init(field: OutpostArena) -> void:
	arena = field

static func flat(p: Vector3) -> Vector2:
	return Vector2(p.x,p.z)

func step(delta: float, squad: Array[GuardBrain], force := false) -> void:
	clock -= delta
	if clock > 0. and not force: return
	clock = INTERVAL
	var started := Time.get_ticks_usec()
	var samples: Array[Dictionary] = []
	for brain in squad:
		if not is_instance_valid(brain.body) or not brain.body.alive(): continue
		samples.append({"id":brain.body.get_instance_id(),"body":brain.body,
			"at":flat(brain.body.global_position),"y":brain.body.global_position.y,
			"velocity":flat(brain.body.velocity),"wish":flat(brain.motion_wish)*brain.motion_speed,
			"speed":brain.motion_speed})
	samples.sort_custom(func(a: Dictionary,b: Dictionary):return a.id<b.id)
	# Connected components are stable across iteration order. Only nearby
	# bodies on the same floor exchange reciprocal constraints.
	groups.clear()
	var visited := {}
	for i in samples.size():
		if visited.has(i): continue
		var group: Array[int] = [i]
		visited[i] = true
		var cursor := 0
		while cursor<group.size():
			var at: Dictionary = samples[group[cursor]]
			cursor += 1
			for j in samples.size():
				if not visited.has(j) and absf(at.y-samples[j].y)<1.1 and at.at.distance_squared_to(samples[j].at)<NEAR*NEAR:
					visited[j] = true
					group.append(j)
		groups.append(group)
	velocities.clear()
	for group in groups:
		var center := Vector2.ZERO
		for index: int in group: center += samples[index].at
		center /= group.size()
		var crossing := false
		for a: int in group:
			for b: int in group:
				if (samples[a].wish as Vector2).normalized().dot((samples[b].wish as Vector2).normalized())<-.3:
					crossing=true
		for index: int in group:
			var agent: Dictionary = samples[index]
			var preferred: Vector2 = agent.wish
			var inward: Vector2 = center-agent.at
			if crossing and group.size()>=3 and inward.length()<1.8 and inward.dot(preferred)>.05:
				# Give the entire close crossing group one clockwise circulation,
				# not independent left/right waypoint decisions. This also breaks
				# a symmetric four-body lock while keeping reciprocal clearance.
				var density := clampf((group.size()-4)/5.,0.,1.)
				preferred *= lerpf(1.,.18,density)
				preferred += Vector2(-inward.y,inward.x).normalized()*agent.speed*lerpf(.95,1.25,density)
			var lines: Array[Vector4] = []
			for other_index: int in group:
				if other_index==index: continue
				var peer: Dictionary = samples[other_index]
				var relative: Vector2 = peer.at-agent.at
				var distance := relative.length()
				if distance>NEAR or absf(peer.y-agent.y)>1.1: continue
				var dv: Vector2 = agent.velocity-peer.velocity
				var direction: Vector2
				var correction: Vector2
				var radius := RADIUS*2.
				var w := dv-relative/HORIZON
				if distance>radius:
					var dot := w.dot(relative)
					if dot<0. and dot*dot>radius*radius*w.length_squared():
						var unit := w.normalized()
						direction = Vector2(unit.y,-unit.x)
						correction = (radius/HORIZON-w.length())*unit
					else:
						var leg := sqrt(maxf(0.,distance*distance-radius*radius))
						if relative.cross(w)>0.:
							direction = Vector2(relative.x*leg-relative.y*radius,relative.x*radius+relative.y*leg)/(distance*distance)
						else:
							direction = -Vector2(relative.x*leg+relative.y*radius,-relative.x*radius+relative.y*leg)/(distance*distance)
						correction = direction*dv.dot(direction)-dv
				else:
					w = dv-relative/INTERVAL
					var unit := w.normalized()
					if unit.is_zero_approx(): unit = Vector2.RIGHT if agent.id<peer.id else Vector2.LEFT
					direction = Vector2(unit.y,-unit.x)
					correction = (radius/INTERVAL-w.length())*unit
				var responsibility := .5
				if (peer.wish as Vector2).is_zero_approx(): responsibility = 1.
				elif preferred.is_zero_approx(): responsibility = 0.
				var point: Vector2 = agent.velocity+correction*responsibility
				lines.append(Vector4(point.x,point.y,direction.x,direction.y))
				# A small, consistent right-hand preference breaks perfectly
				# symmetric head-on encounters without alternating side choices.
				if not preferred.is_zero_approx() and relative.dot(preferred)>0. and distance<2.4:
					var side := Vector2(-preferred.y,preferred.x).normalized()
					preferred += side*.12*(1.-distance/2.4)
			var result := _solve(lines,agent.speed,preferred)
			var resolved: Vector2 = result.velocity
			if result.failed<lines.size():
				resolved = _repair(lines,result.failed,agent.speed,resolved)
			if not _clear(agent,resolved):
				resolved = _obstacle_velocity(agent,lines,preferred)
			velocities[agent.id] = resolved
	solve_count += 1
	solve_usec += Time.get_ticks_usec()-started

func steer(actor: OutpostActor, wish: Vector3, speed: float) -> Vector3:
	if not velocities.has(actor.get_instance_id()) or speed<.001: return wish
	var velocity: Vector2 = velocities[actor.get_instance_id()]
	# Respect newly reached destinations immediately rather than moving for
	# another planning interval on the previous intention.
	if wish.is_zero_approx(): return Vector3.ZERO
	return Vector3(velocity.x,0,velocity.y)/speed

static func _point(line: Vector4) -> Vector2: return Vector2(line.x,line.y)
static func _direction(line: Vector4) -> Vector2: return Vector2(line.z,line.w)

static func _line_solve(lines: Array[Vector4], index: int, radius: float, ideal: Vector2, direction_only: bool) -> Dictionary:
	var point := _point(lines[index])
	var direction := _direction(lines[index])
	var dot := point.dot(direction)
	var disc := dot*dot+radius*radius-point.length_squared()
	if disc<0.: return {"ok":false}
	var lo := -dot-sqrt(disc)
	var hi := -dot+sqrt(disc)
	for i in index:
		var other := _direction(lines[i])
		var denominator := direction.cross(other)
		var numerator := other.cross(point-_point(lines[i]))
		if absf(denominator)<EPS:
			if numerator<0.: return {"ok":false}
			continue
		var t := numerator/denominator
		if denominator>=0.: hi=minf(hi,t)
		else: lo=maxf(lo,t)
		if lo>hi: return {"ok":false}
	var t := hi if direction.dot(ideal)>0. else lo
	if not direction_only: t=clampf(direction.dot(ideal-point),lo,hi)
	return {"ok":true,"velocity":point+direction*t}

static func _solve(lines: Array[Vector4], radius: float, ideal: Vector2, direction_only := false) -> Dictionary:
	var velocity := ideal*radius if direction_only else ideal.limit_length(radius)
	for i in lines.size():
		if _direction(lines[i]).cross(_point(lines[i])-velocity)>0.:
			var result := _line_solve(lines,i,radius,ideal,direction_only)
			if not result.ok: return {"velocity":velocity,"failed":i}
			velocity=result.velocity
	return {"velocity":velocity,"failed":lines.size()}

static func _repair(lines: Array[Vector4], begin: int, radius: float, velocity: Vector2) -> Vector2:
	var distance := 0.
	for i in range(begin,lines.size()):
		var direction := _direction(lines[i])
		var point := _point(lines[i])
		if direction.cross(point-velocity)<=distance: continue
		var projections: Array[Vector4] = []
		for j in i:
			var other := _direction(lines[j])
			var denominator := direction.cross(other)
			var p: Vector2
			if absf(denominator)<EPS:
				if direction.dot(other)>0.: continue
				p=(point+_point(lines[j]))*.5
			else:
				p=point+direction*(other.cross(point-_point(lines[j]))/denominator)
			var d := (other-direction).normalized()
			projections.append(Vector4(p.x,p.y,d.x,d.y))
		var result := _solve(projections,radius,Vector2(-direction.y,direction.x),true)
		if result.failed==projections.size(): velocity=result.velocity
		distance=direction.cross(point-velocity)
	return velocity

func _clear(agent: Dictionary, velocity: Vector2) -> bool:
	if velocity.length_squared()<.0001: return true
	var from: Vector3 = agent.body.global_position
	var reach := velocity*.5
	for fraction: float in [.33,.66,1.]:
		var p: Vector2 = agent.at+reach*fraction
		var cell := Vector2i((p/arena.grid.cell_size).round())
		if not arena.grid.is_in_boundsv(cell) or arena.grid.is_point_solid(cell): return false
		var floor_at := arena.ground_point(Vector3(p.x,from.y,p.y))
		if absf(floor_at.y-from.y)>reach.length()*fraction*.8+.20: return false
	return true

func _obstacle_velocity(agent: Dictionary, lines: Array[Vector4], ideal: Vector2) -> Vector2:
	var best := Vector2.ZERO
	var best_score := INF
	for angle in 24:
		for fraction: float in [1.,.5]:
			var candidate: Vector2 = Vector2.from_angle(TAU*angle/24.)*agent.speed*fraction
			if not _clear(agent,candidate): continue
			var violation := 0.
			for line in lines:
				violation += maxf(0.,_direction(line).cross(_point(line)-candidate))
			var score: float = candidate.distance_squared_to(ideal)+violation*30.
			if score<best_score:
				best_score=score
				best=candidate
	return best if best_score<ideal.length_squared()+.5 else Vector2.ZERO
