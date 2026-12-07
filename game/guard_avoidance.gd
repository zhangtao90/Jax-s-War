extends RefCounted
## Nine active agents: bounded local steering with persistent detours, no grid edits.
var actor: OutpostActor
var arena: OutpostArena
var peers: Array[OutpostActor] = []
var detour := Vector3.INF
var remaining := 0.0
var stalled := 0.0
var last_position := Vector3.INF
var coordinator: RefCounted
var speed := 1.24

func _init(body: OutpostActor, field: OutpostArena) -> void:
	actor = body
	arena = field

func track(squad: Array[GuardBrain]) -> void:
	# Nodes are non-owning references. Retaining brains would form a
	# brain → avoidance → squad → brain RefCounted cycle.
	peers.clear()
	for brain in squad:
		peers.append(brain.body)

func steer(wish: Vector3, delta: float) -> Vector3:
	if coordinator != null:
		return coordinator.steer(actor,wish,speed)
	remaining -= delta
	var at := actor.global_position
	if last_position.is_finite() and not wish.is_zero_approx() and at.distance_squared_to(last_position)<pow(delta*.15,2.):
		stalled += delta
	else:
		stalled = maxf(0.,stalled-delta*2.)
	last_position = at
	if remaining > 0. and detour.is_finite():
		var toward := (detour-at).slide(Vector3.UP)
		if toward.length()>.18 and _clear(toward.normalized(),.38):
			return toward.normalized()
		remaining = 0.
	if wish.is_zero_approx():
		return wish
	var threat: OutpostActor
	var closest := 2.0
	for peer in peers:
		if not is_instance_valid(peer) or peer==actor or not peer.alive() or absf(peer.global_position.y-at.y)>1.1:
			continue
		var offset := (peer.global_position-at).slide(Vector3.UP)
		var distance := offset.length()
		var forward := wish.dot(offset)
		var side_gap := (offset-wish*forward).length()
		var approaching := forward>.05 and side_gap<.65 and distance<1.35
		if distance<closest and (approaching or distance<.65):
			threat = peer
			closest = distance
	if threat == null:
		return wish
	var lateral := wish.cross(Vector3.UP).normalized()
	var yielding := actor.get_instance_id()>threat.get_instance_id()
	# Both agents keep to their own right in head-on encounters. A stalled
	# lower-priority agent also tries backing out, leaving room for its peer.
	var choices: Array[Vector3] = [wish+lateral*1.8,lateral,wish-lateral*1.8,-lateral]
	if yielding and stalled>.3:
		choices.push_front(-wish+lateral*.7)
		choices.push_front(-wish)
	var best := Vector3.ZERO
	var best_score := -INF
	for index in choices.size():
		var direction := choices[index].normalized()
		if not _clear(direction,.75):
			continue
		var next := at+direction*.95
		var separation := 2.0
		for peer in peers:
			if not is_instance_valid(peer) or peer==actor or not peer.alive() or absf(peer.global_position.y-at.y)>1.1:
				continue
			separation = minf(separation,(next-peer.global_position).slide(Vector3.UP).length())
		if separation < .57:
			continue
		var score := separation*1.5+direction.dot(wish)*.4-index*.13
		if score>best_score:
			best_score=score
			best=direction
	if best.is_zero_approx():
		return Vector3.ZERO if yielding else wish*.25
	detour=at+best*.95
	remaining=.65 if stalled<.3 else 1.05
	return best

func _clear(direction: Vector3, length: float) -> bool:
	var at := actor.global_position
	var destination := at+direction*length
	var p := Vector2(destination.x,destination.z)
	var cell := Vector2i((p/arena.grid.cell_size).round())
	if not arena.grid.is_in_boundsv(cell) or arena.grid.is_point_solid(cell):
		return false
	if absf(arena.ground_point(destination).y-at.y)>length*.8+.2:
		return false
	var transform := actor.global_transform
	transform.origin += Vector3.UP*.06
	return not actor.test_move(transform,direction*length)
