class_name GuardBrain
extends RefCounted

enum State { IDLE, PATROL, ALERT, SEARCH, SPOTTED, ATTACK, DOWN, TAKE_COVER, HIDDEN, PEEK }
enum Cue { NONE, ALLY_FIRE, FOOTSTEP, GUNSHOT, CORPSE }
enum FireBand { CLOSE, MID, FAR }
const NAMES := ["IDLE", "PATROL", "ALERT", "SEARCH", "STARTLED", "ATTACK", "DOWN", "TAKE COVER", "HIDDEN", "PEEK"]
const SEARCH_SPOTS := [Vector3.ZERO, Vector3(2.65, 0, -1.1), Vector3(.55, 0, -2.9),
	Vector3(-2.55, 0, -1.55), Vector3(-2.25, 0, 1.7), Vector3(1.05, 0, 2.65)]
const SAMPLE_RING := [Vector2.ZERO, Vector2(-.74, 0), Vector2(.74, 0), Vector2(0, .72), Vector2(0, -.72)]
const SENSE_SECONDS := .075
const ACQUIRE_EXPOSURE := .28
const TRACK_EXPOSURE := .15
const CONFIRM_SECONDS := .24
const LOSE_SECONDS := .30
const REST_PITCH := -0.1780929382 # atan(-0.18), the original level-ground gaze
const MR_LOOK_AHEAD := [1.5, 3.6]
const MR_MIN_RELIEF := .55
const MR_MIN_PITCH := -PI * 42.0 / 180.0
const MR_MAX_PITCH := PI * 36.0 / 180.0
const PATROL_RANGE := 15.0
const ALERT_RANGE := 15.0
const CONTACT_RANGE := 25.0
const GUNSHOT_HEARING := 6.1
const HIT_ESTIMATE_LIMIT := 12.75
const PATROL_SPEED := 1.24
const SEARCH_SPEED := 1.92
const SPRINT_SPEED := 3.35
const CROUCH_SPEED := 1.05
const COVER_ARRIVAL := .19
const PANIC_KICKS := [Vector2(-.19,.08), Vector2(.16,.11), Vector2(-.105,-.045)]
const CLOSE_RANGE := 3.2
const MID_RANGE := 7.0
const AIMED_ROUNDS := [5, 3, 2]
const AIMED_GAPS := [.13, .17, .21]
const HEAVY_SHOT_GAP := .05
const HEAVY_AIMED_ROUNDS := [18, 15, 12]
const HEAVY_BURST_PAUSE := [.28, .34, .40]
const HEAVY_PRESSURE_RADIUS := 2.25
const AIMED_DELAYS := [.46, .55, .66]
# Cone radius and growth per subsequent round, in degrees.
const AIMED_SPREAD := [Vector2(7.6,1.05), Vector2(4.8,.72), Vector2(2.8,.45)]

var body: OutpostActor
var arena: OutpostArena
var patrol_points: PackedVector3Array
var state := State.IDLE
var clock := 0.0
var cooldown := 0.0
var pending_cue := Cue.NONE
var pending_point := Vector3.ZERO
var interest := Vector3.ZERO
var interest_cue := Cue.NONE
var clue_age := 0.0
var last_seen := Vector3.ZERO
var has_seen := false
var alerted := false
var recognized_corpses := {}
var recognized_deaths := {}
var avoidance: RefCounted
var dodging := false
var dodge_target := Vector3.INF
var dodge_tick := 0.0
var next_sense := 0.0
var sensing_elapsed := 0.0
var seen_time := 0.0
var unseen_time := 0.0
var exposure := 0.0
var visible := false
var visible_aim := Vector3.ZERO
var waypoint := 0
var patrol_budget := 9.0
var sweep_index := 0
var sweep_clock := 0.0
var sweep_progress_at := Vector3.ZERO
var path := PackedVector2Array()
var path_target := Vector3(INF, 0, INF)
var path_tick := 0.0
var path_index := 0
var cover: OutpostArena.CoverPocket
var previous_cover: OutpostArena.CoverPocket
var cover_planned := false
var empty_peeks := 0
var peek_observe := 0.0
var hold_seconds := 1.0
var shots_fired := 0
var fire_crouched := false
var fire_band := FireBand.MID
var burst_drift := Vector2.ZERO
var aim_rng := RandomNumberGenerator.new()
var search_reengage := .62
var trace: Array[int] = [State.IDLE]
var motion_wish := Vector3.ZERO
var motion_speed := PATROL_SPEED
var motion_accel := 12.0
var pose_travel := Vector3.ZERO
var hell: RefCounted
var reported_contact:=false
var search_offset:=Vector3.ZERO
var suspicion_left:=0.
var speculative_wait:=0.
var speculative_rounds:=0

func hell_clue(snapshot: Vector3, slot: int) -> void:
	if hell==null or not body.alive():return
	var fresh:=state!=State.SEARCH or interest.distance_squared_to(snapshot)>1.
	interest=snapshot
	interest_cue=Cue.GUNSHOT
	pending_cue=Cue.NONE
	clue_age=0.
	suspicion_left=9.
	if slot>=0:
		var a:=TAU*slot/8.
		var goal:=snapshot+Vector3(cos(a),0,sin(a))*2.7
		var p:=arena.grid.get_point_position(arena.nearest_cell(goal))
		search_offset=Vector3(p.x-snapshot.x,0,p.y-snapshot.z)
	else:
		search_offset=Vector3.ZERO
	if fresh:
		_start_search()
		speculative_wait=aim_rng.randf_range(1.1,3.2)
		speculative_rounds=0

func _init(actor: OutpostActor, field: OutpostArena, points: PackedVector3Array, phase: float) -> void:
	body = actor
	arena = field
	avoidance = preload("res://game/guard_avoidance.gd").new(body,arena)
	patrol_points = points
	clock = phase
	hold_seconds = .92 + absf(phase)*.37
	aim_rng.seed = hash(patrol_points)
	body.face_motion(points[1]-points[0], 2.0)

func status() -> String:
	return NAMES[state]

func notice(point: Vector3, radius: float, kind: Cue = Cue.FOOTSTEP) -> void:
	if kind != Cue.CORPSE:
		radius = minf(radius, GUNSHOT_HEARING)
	if body.alive() and not tracking() and body.global_position.distance_squared_to(point) <= radius*radius:
		if kind >= pending_cue:
			pending_cue = kind
			pending_point = point

func set_state(next: State) -> void:
	if body.is_heavy and next == State.SPOTTED:
		next = State.ATTACK
	if state == next or (alerted and next in [State.IDLE, State.PATROL]):
		return
	if next not in [State.IDLE, State.PATROL, State.DOWN]:
		alerted = true
	state = next
	clock = 0
	path_tick = 0
	if next == State.PATROL:
		var planned := arena.route(body.position,patrol_points[waypoint])
		# Tight corners and basin slopes take longer than straight-line travel.
		patrol_budget = maxf(9.0,OutpostArena.path_length(planned)/PATROL_SPEED*1.4+3.0)
	if next == State.SEARCH:
		sweep_index = 0
		sweep_clock = 0.0
	if next == State.TAKE_COVER:
		cover_planned = false
	if next == State.PEEK:
		seen_time = 0.0
		peek_observe = 0.0
	if next in [State.SPOTTED, State.ATTACK]:
		var distance := flat(visible_aim-body.global_position).length()
		fire_band = FireBand.CLOSE if distance < CLOSE_RANGE else FireBand.MID if distance < MID_RANGE else FireBand.FAR
		cooldown = .10 if next == State.SPOTTED else AIMED_DELAYS[fire_band]
		shots_fired = 0
		fire_crouched = body.crouch_amount > .60
		burst_drift = _random_angle(AIMED_SPREAD[fire_band].x*.27)
	if trace.size() == 30:
		trace.pop_front()
	trace.append(next)

func flat(p: Vector3) -> Vector3:
	return p.slide(Vector3.UP)

func eye() -> Vector3:
	return body.joint_world(body.head_joint) + Vector3.UP*.10 + body.facing()*.12

func tracking() -> bool:
	return state == State.SPOTTED or state == State.ATTACK

func vision_parameters() -> Vector2:
	if tracking():
		return Vector2(CONTACT_RANGE, cos(deg_to_rad(68.0)))
	if alerted:
		return Vector2(ALERT_RANGE, cos(deg_to_rad(61.0)))
	return Vector2(PATROL_RANGE, cos(deg_to_rad(48.0)))

func react_to_hit(incoming: Vector3, source_distance: float) -> void:
	if not body.alive():
		return
	var toward_source := flat(-incoming).normalized()
	if toward_source.is_zero_approx():
		toward_source = -body.facing()
	# A hit reveals the line of fire, not the shooter's exact position.
	var estimate_distance := minf(HIT_ESTIMATE_LIMIT,maxf(4.0,source_distance*.70))
	var estimate := body.global_position+toward_source*estimate_distance
	var area := arena.map_bounds().grow(-.5)
	var clamped := Vector2(estimate.x,estimate.z).clamp(area.position,area.end)
	interest = Vector3(clamped.x,estimate.y,clamped.y)
	interest_cue = Cue.GUNSHOT
	clue_age = 0.0
	pending_cue = Cue.NONE
	seen_time = 0.0
	unseen_time = 0.0
	visible = false
	_start_search()
	body.face_motion(toward_source,.18,12.0)
	if hell != null:
		hell.report(self,interest)

func _random_angle(cone_degrees: float) -> Vector2:
	# Uniform over a disk so no yaw or pitch direction is preferred.
	return Vector2.from_angle(aim_rng.randf_range(0.0, TAU)) * (sqrt(aim_rng.randf()) * deg_to_rad(cone_degrees))

func _shot_error(panic: bool) -> Vector2:
	var distance := flat(visible_aim-body.global_position).length()
	var close_pressure := (1.0-smoothstep(1.0, 2.5, distance))*7.0
	if panic:
		return PANIC_KICKS[shots_fired] + _random_angle(4.2+close_pressure)
	var spread: Vector2 = AIMED_SPREAD[fire_band]
	return burst_drift + _random_angle(spread.x+spread.y*shots_fired+close_pressure)

func gaze() -> Vector3:
	var forward := body.facing()
	if not arena.adaptive():
		return (forward + Vector3.DOWN*.18).normalized()
	var pitch := _terrain_pitch(forward)
	# Before discovery, only terrain and previously received cues can steer the look.
	# Losing sight does not grant access to the scout's current height or position.
	if has_seen or interest_cue != Cue.NONE:
		var to_clue := _clue_view()-eye()
		var across := flat(to_clue)
		if absf(interest.y-body.global_position.y) >= MR_MIN_RELIEF and \
				(across.length_squared() < .0001 or forward.dot(across.normalized()) > .35):
			pitch = atan2(to_clue.y,across.length())
	pitch = clampf(pitch,MR_MIN_PITCH,MR_MAX_PITCH)
	return forward*cos(pitch)+Vector3.UP*sin(pitch)

func _terrain_pitch(forward: Vector3) -> float:
	var feet := body.global_position
	var slope := 0.0
	# A second sample can see beyond the landing while the nearer one is still on it.
	for reach: float in MR_LOOK_AHEAD:
		var surface := arena.ground_point(feet+forward*reach)
		var rise := surface.y-feet.y
		if not is_finite(rise) or absf(rise) < MR_MIN_RELIEF:
			continue
		var grade := rise/reach
		if absf(grade) > absf(slope):
			slope = grade
	return REST_PITCH+atan(slope)

func _clear_sample(space: PhysicsDirectSpaceState3D, ray: PhysicsRayQueryParameters3D, view: Vector3,
		limit: Vector2, point: Vector3, forward := Vector3.ZERO) -> bool:
	var offset := point-ray.from
	if GuardProfile.active: GuardProfile.values[GuardProfile.CANDIDATES] += 1
	var d2 := offset.length_squared()
	if d2 <= .00001 or d2 > limit.x*limit.x or view.dot(offset) < limit.y*sqrt(d2):
		return false
	if forward != Vector3.ZERO:
		# A steep pitch must not turn a target off the back of the platform into a frontal target.
		var across := flat(offset)
		if forward.dot(across) < limit.y*across.length():
			return false
	ray.to = point
	var start := Time.get_ticks_usec() if GuardProfile.active else 0
	var clear := space.intersect_ray(ray).is_empty()
	if GuardProfile.active:
		GuardProfile.add_time(GuardProfile.VIS_RAY,start)
		GuardProfile.values[GuardProfile.RAYS] += 1
	return clear

func sample_exposure(hero: OutpostActor) -> float:
	var origin := eye()
	var limit := vision_parameters()
	var coarse_range := limit.x+.98
	if origin.distance_squared_to(hero.global_position+Vector3.UP*.7) > coarse_range*coarse_range:
		return 0.0
	var view := gaze()
	var forward := body.facing() if arena.adaptive() else Vector3.ZERO
	var space := body.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(origin, origin, MeshTargets.COVER)
	ray.hit_from_inside = true
	var ratio := 0.0
	var best := -1.0
	for section in hero.body_targets:
		var center := hero.target_center(section)
		var to := center-origin
		var right := to.cross(Vector3.UP).normalized()
		if right.is_zero_approx():
			right = body.global_basis.x.normalized()
		var up := right.cross(to.normalized()).normalized()
		for i in SAMPLE_RING.size():
			var uv: Vector2 = SAMPLE_RING[i]
			var point := center+(right*uv.x+up*uv.y)*section.radius
			if _clear_sample(space, ray, view, limit, point, forward):
				# The five rays estimate projected exposure; they don't count
				# overlapping screen pixels or measure an exact mesh area.
				ratio += section.weight*(.28 if i == 0 else .18)
				# Prefer a clear center to an edge sample of the same body zone.
				var preference: float = section.weight + (.07 if i == 0 else 0.0)
				if preference > best:
					best = preference
					visible_aim = point
	return clampf(ratio, 0, 1)

func sees_corpse(other: OutpostActor) -> bool:
	var space := body.get_world_3d().direct_space_state
	var origin := eye()
	var view := gaze()
	var limit := vision_parameters()
	var forward := body.facing() if arena.adaptive() else Vector3.ZERO
	var ray := PhysicsRayQueryParameters3D.create(origin, origin, MeshTargets.COVER)
	ray.hit_from_inside = true
	var exposed := 0
	for joint in [other.head_joint, other.chest_joint, other.hips_joint]:
		if _clear_sample(space, ray, view, limit, other.joint_world(joint), forward):
			exposed += 1
	return exposed >= 2

func sees_marker(point: Vector3) -> bool:
	var ray := PhysicsRayQueryParameters3D.create(eye(),eye(),MeshTargets.COVER)
	ray.hit_from_inside = true
	return _clear_sample(body.get_world_3d().direct_space_state,ray,gaze(),vision_parameters(),
		point+Vector3.UP*.25,body.facing() if arena.adaptive() else Vector3.ZERO)

func _perceive(delta: float, hero: OutpostActor, squad: Array[GuardBrain]) -> void:
	next_sense -= delta
	sensing_elapsed += delta
	if next_sense > 0.0:
		return
	next_sense += SENSE_SECONDS
	if GuardProfile.active: GuardProfile.values[GuardProfile.SCANS] += 1
	var tick := sensing_elapsed
	sensing_elapsed = 0
	var range_limit := vision_parameters().x+1.0
	# sample_exposure bounds the true eye-to-target distance. A feet-to-feet
	# prefilter could discard a valid uphill sample before testing it.
	exposure = sample_exposure(hero) if hero.alive() else 0.0
	visible = exposure >= (TRACK_EXPOSURE if tracking() else ACQUIRE_EXPOSURE)
	if visible:
		unseen_time = 0.0
		seen_time += tick
		if hell!=null and seen_time>=CONFIRM_SECONDS and not reported_contact:
			reported_contact=true
			hell.report(self,hero.global_position)
		if tracking():
			_remember_sight(hero.global_position)
		elif seen_time >= CONFIRM_SECONDS:
			if not has_seen:
				_remember_sight(hero.global_position)
				set_state(State.SPOTTED)
			elif _can_reengage():
				_remember_sight(hero.global_position)
				set_state(State.ATTACK)
	else:
		seen_time = 0.0
		unseen_time += tick
		if unseen_time>=LOSE_SECONDS:reported_contact=false
	if hell != null:
		hell.discover_deaths(self)
	if tracking() or hell != null:
		return
	for ally in squad:
		var other := ally.body
		var id := other.get_instance_id()
		if not other.alive() and other != body and not recognized_corpses.has(id) and body.position.distance_squared_to(other.corpse_location()) < range_limit*range_limit and sees_corpse(other):
			recognized_corpses[id] = true
			notice(other.corpse_location(), vision_parameters().x+1.0, Cue.CORPSE)

func _react_to_cue() -> void:
	var kind := pending_cue
	pending_cue = Cue.NONE
	if kind == Cue.NONE or tracking() or (alerted and kind == Cue.ALLY_FIRE):
		return
	if kind == Cue.FOOTSTEP and state in [State.TAKE_COVER, State.HIDDEN, State.PEEK] and clue_age < 3.0:
		return
	var new_location := (pending_point-interest).length_squared() > .88
	if alerted and kind <= interest_cue and not (new_location and (kind == interest_cue or clue_age > 5.0)):
		return
	interest = pending_point
	interest_cue = kind
	clue_age = 0.0
	if body.is_heavy:
		_start_search()
		return
	_release_cover()
	if state == State.ALERT:
		clock = minf(clock, .20)
	else:
		set_state(State.ALERT)

func _remember_sight(point: Vector3) -> void:
	has_seen = true
	last_seen = point
	interest = last_seen
	interest_cue = Cue.NONE
	clue_age = 0.0

func _can_reengage() -> bool:
	match state:
		State.PEEK:
			return clock > .30 and arrive(cover.peek, .30)
		State.HIDDEN:
			return clock > .32 # A clearly visible flank can interrupt a wait.
		State.ALERT:
			return clock > .62
		State.SEARCH:
			return clock > search_reengage
	return false

func _release_cover() -> void:
	if cover != null:
		previous_cover = cover
		cover = null

func _start_search(reposition := false) -> void:
	_release_cover()
	set_state(State.SEARCH)
	# This can also be a new lead while already in SEARCH. Treat it as a
	# fresh approach rather than carrying over the old sweep or path.
	clock = 0.0
	sweep_index = 0
	sweep_clock = 0.0
	sweep_progress_at = body.global_position
	path_tick = 0.0
	motion_wish = Vector3.ZERO
	search_reengage = 1.16 if reposition else .62
	if reposition and has_seen and not body.is_heavy:
		sweep_index = 1 + (int(absf(hold_seconds-.92)*10.) % 2)

func _clue_view() -> Vector3:
	return interest+Vector3.UP*1.02

func _blocked(ray: PhysicsRayQueryParameters3D, space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> bool:
	ray.from = from
	ray.to = to
	return not space.intersect_ray(ray).is_empty()

func _concealed(at: Vector3, clue: Vector3, ray: PhysicsRayQueryParameters3D, space: PhysicsDirectSpaceState3D) -> bool:
	var side := flat(at-clue).normalized().cross(Vector3.UP)*.23
	return (_blocked(ray, space, clue, at+Vector3.UP*1.23)
		and _blocked(ray, space, clue, at+Vector3.UP*.96+side)
		and _blocked(ray, space, clue, at+Vector3.UP*.96-side))

func _free_cover(pocket: OutpostArena.CoverPocket, squad: Array[GuardBrain]) -> bool:
	for other in squad:
		if other == self or not other.body.alive():
			continue
		if other.cover != null and (
				pocket.hide.distance_squared_to(other.cover.hide) < .88
				or pocket.peek.distance_squared_to(other.cover.peek) < .74):
			return false
		if other.body.global_position.distance_squared_to(pocket.hide) < .55:
			return false
	return true

func _pick_cover(squad: Array[GuardBrain]) -> OutpostArena.CoverPocket:
	var clue := _clue_view()
	var from := body.global_position
	var space := body.get_world_3d().direct_space_state
	var ray := PhysicsRayQueryParameters3D.create(clue, clue, MeshTargets.COVER)
	ray.hit_from_inside = true
	var choice: OutpostArena.CoverPocket
	var best := INF
	for pocket in arena.cover_pockets:
		var approach := from.distance_to(pocket.hide)
		var viewing_distance := clue.distance_to(pocket.peek+Vector3.UP*1.10)
		if approach > 6.4 or viewing_distance < 1.14 or viewing_distance > CONTACT_RANGE-.34:
			continue
		var estimate := approach + pocket.hide.distance_to(pocket.peek)*.39
		if previous_cover != null and pocket.hide.distance_squared_to(previous_cover.hide) < .60:
			estimate += 2.5
		if estimate >= best or not _free_cover(pocket, squad):
			continue
		if not _concealed(pocket.hide, clue, ray, space):
			continue
		if _blocked(ray, space, clue, pocket.peek+Vector3.UP*1.55) or _blocked(ray, space, clue, pocket.peek+Vector3.UP*1.10):
			continue
		var approach_path := arena.route(from, pocket.hide)
		if approach_path.is_empty():
			continue
		var detour := OutpostArena.path_length(approach_path)
		var score := estimate + maxf(0.0, detour-approach)
		if detour <= 7.1 and score < best:
			best = score
			choice = pocket
	return choice

func _cover_still_works() -> bool:
	var clue := _clue_view()
	var ray := PhysicsRayQueryParameters3D.create(clue, clue, MeshTargets.COVER)
	ray.hit_from_inside = true
	return _concealed(body.global_position, clue, ray, body.get_world_3d().direct_space_state)

func towards(point: Vector3, delta: float, final_radius := .265) -> Vector3:
	path_tick -= delta
	var from := body.global_position
	if path_tick <= 0.0 or flat(point - path_target).length_squared() > .13:
		path = arena.route(from, point)
		path_index = 0
		path_target = point
		path_tick = .28
	while path_index < path.size():
		var next := path[path_index]
		var diff := Vector3(next.x-from.x, 0, next.y-from.z)
		var radius := final_radius if path_index == path.size()-1 else .265
		if diff.length_squared() > radius*radius:
			return diff.normalized()
		path_index += 1
	return Vector3.ZERO

func arrive(p: Vector3, radius := .42) -> bool:
	return flat(body.global_position-p).length_squared() < radius*radius

func advance_motion(delta: float) -> void:
	if not body.alive():
		return
	avoidance.speed = motion_speed
	var start := Time.get_ticks_usec() if GuardProfile.active else 0
	body.move_ground(avoidance.steer(motion_wish,delta), motion_speed, delta, motion_accel)
	if GuardProfile.active: GuardProfile.add_time(GuardProfile.MOVE,start)
	pose_travel += body.ground_travel

## Returns true only on the simulation frame that emits a fictional shot.
func step(delta: float, hero: OutpostActor, squad: Array[GuardBrain] = [], motion_delta := -1.0) -> bool:
	if not body.alive():
		_release_cover()
		set_state(State.DOWN)
		body.tick_pose(delta)
		return false
	clock += delta
	avoidance.track(squad)
	clue_age += delta
	cooldown -= delta
	var sample_start := Time.get_ticks_usec() if GuardProfile.active else 0
	_perceive(delta, hero, squad)
	if GuardProfile.active: GuardProfile.add_time(GuardProfile.SENSE,sample_start)
	_react_to_cue()
	if body.is_heavy and state in [State.TAKE_COVER, State.HIDDEN, State.PEEK]:
		_start_search(has_seen)
	var wish := Vector3.ZERO
	var facing := Vector3.ZERO
	var speed := PATROL_SPEED
	var clip: StringName = &"idle"
	var lower := false
	var run := false
	var strafe := false
	var aim := false
	var try_shot := false
	var suspect_fire:=false
	if hell!=null:
		suspicion_left=maxf(0.,suspicion_left-delta)
		speculative_wait-=delta
	match state:
		State.IDLE:
			if clock > .65:
				waypoint = (waypoint+1) % patrol_points.size()
				set_state(State.PATROL)
		State.PATROL:
			if arrive(patrol_points[waypoint]) or clock > patrol_budget:
				set_state(State.IDLE)
			else:
				wish = towards(patrol_points[waypoint], delta)
		State.ALERT:
			facing = flat(interest - body.global_position)
			clip = &"scan"
			if body.is_heavy:
				_start_search()
			elif clock > .55:
				set_state(State.TAKE_COVER)
		State.SEARCH:
			clip = &"scan"
			speed = SEARCH_SPEED
			sweep_clock += delta
			var spot: Vector3 = interest + SEARCH_SPOTS[sweep_index]
			if hell!=null and suspicion_left>0.:
				spot+=search_offset
				if not visible and speculative_wait<=0.:
					suspect_fire=true
			wish = towards(spot, delta)
			if has_seen and clue_age < 3.0 and not arrive(spot, 2.6):
				run = true
				speed = SPRINT_SPEED
			if wish.is_zero_approx():
				facing = body.facing().rotated(Vector3.UP, .38 if sweep_index%2 == 0 else -.38)
			var reached_or_unreachable := arrive(spot) or wish.is_zero_approx()
			var timed_out := sweep_clock > 3.3
			var closing_on_clue := body.is_heavy and sweep_index == 0 and not reached_or_unreachable
			if closing_on_clue and timed_out and body.global_position.distance_squared_to(sweep_progress_at) > .10:
				# A long route is still an approach, even if it takes several seconds.
				sweep_progress_at = body.global_position
				sweep_clock = 0.0
				timed_out = false
			if (reached_or_unreachable and sweep_clock > .35) or timed_out:
				sweep_index += 1
				sweep_clock = 0.0
			if sweep_index == SEARCH_SPOTS.size() or (clock > 14.0 and not closing_on_clue):
				if body.is_heavy:
					sweep_index = 0
					sweep_clock = 0.0
					sweep_progress_at = body.global_position
					clock = 0.0
				else:
					set_state(State.TAKE_COVER)
		State.TAKE_COVER:
			if not cover_planned:
				cover_planned = true
				if cover == null:
					var pick_start := Time.get_ticks_usec() if GuardProfile.active else 0
					cover = _pick_cover(squad)
					if GuardProfile.active: GuardProfile.add_time(GuardProfile.COVER,pick_start)
					empty_peeks = 0
			if cover == null or clock > 4.4:
				_start_search(has_seen and clue_age < 2.0)
			elif arrive(cover.hide, .085) and _cover_still_works():
				lower = true
				set_state(State.HIDDEN)
			elif arrive(cover.hide, .031):
				_start_search()
			else:
				wish = towards(cover.hide, delta, .025)
				var gap := flat(cover.hide-body.global_position).length()
				lower = gap < .93 or (body.crouch_amount > .23 and gap < 1.35)
				run = not lower
				# Stop inside the occluded pocket, not one whole nav cell early.
				speed = minf(SPRINT_SPEED, maxf(.21, gap*5.1))
		State.HIDDEN:
			facing = flat(interest-body.global_position)
			lower = true
			if clock > hold_seconds + empty_peeks*.23:
				set_state(State.PEEK)
		State.PEEK:
			facing = flat(interest-body.global_position)
			clip = &"scan"
			strafe = true
			speed = 1.50
			var near_peek := arrive(cover.peek, .34)
			if near_peek:
				peek_observe += delta
			# Try looking from a crouch first, then rise once if the edge still blocks sight.
			lower = not near_peek or peek_observe < .34
			if not arrive(cover.peek, COVER_ARRIVAL):
				wish = towards(cover.peek, delta, .13)
			if peek_observe > .98 or clock > 3.65:
				empty_peeks += 1
				if empty_peeks >= 2:
					_start_search()
				else:
					set_state(State.TAKE_COVER)
		State.SPOTTED, State.ATTACK:
			var panic := state == State.SPOTTED and not body.is_heavy
			var limit: int = HEAVY_AIMED_ROUNDS[fire_band] if body.is_heavy else \
				(2 if fire_band == FireBand.FAR else PANIC_KICKS.size()) if panic else AIMED_ROUNDS[fire_band]
			if body.is_heavy and not visible and unseen_time >= LOSE_SECONDS:
				if has_seen:
					interest = last_seen
					interest_cue = Cue.NONE
					clue_age = 0.0
				_start_search(true)
			elif body.is_heavy and (shots_fired >= limit or clock > 2.40):
				var distance := flat(visible_aim-body.global_position).length()
				fire_band = FireBand.CLOSE if distance < CLOSE_RANGE else FireBand.MID if distance < MID_RANGE else FireBand.FAR
				shots_fired = 0
				cooldown = HEAVY_BURST_PAUSE[fire_band]
				clock = 0.0
			elif not body.is_heavy and (shots_fired >= limit or clock > (1.15 if panic else 1.80) or
					(not visible and unseen_time >= LOSE_SECONDS)):
				set_state(State.TAKE_COVER)
			else:
				aim = visible
				lower = fire_crouched and not body.is_heavy
				var pressure_target := visible_aim if aim else last_seen
				facing = flat(pressure_target-body.global_position)
				if body.is_heavy and flat(pressure_target-body.global_position).length() > HEAVY_PRESSURE_RADIUS:
					wish = towards(pressure_target,delta,HEAVY_PRESSURE_RADIUS)
				try_shot = aim and cooldown <= (.000001 if body.is_heavy else 0.0)
	if suspect_fire:
		facing=flat(interest-body.global_position)
	var danger := _grenade_escape(delta)
	if danger.is_finite():
		wish = towards(danger,delta,.2)
		facing = wish
		speed = SPRINT_SPEED
		lower = false
		run = true
		aim = false
		try_shot = false
		suspect_fire = false
	body.set_stance(lower, delta)
	var crouch := lower or body.crouch_amount > .23
	if crouch:
		speed = minf(speed, CROUCH_SPEED)
	elif run and body.crouch_amount > 0.0:
		speed = minf(speed, SEARCH_SPEED)
	if body.is_heavy:
		speed = minf(speed,PATROL_SPEED)
	run = run and not body.is_heavy and body.crouch_amount == 0.0
	motion_wish = wish
	motion_speed = speed
	motion_accel = 10.0 if run else 8.0 if crouch else 12.0
	advance_motion(delta if motion_delta < 0.0 else motion_delta)
	var pose_start := Time.get_ticks_usec() if GuardProfile.active else 0
	body.face_motion(facing if not facing.is_zero_approx() else body.velocity.slide(Vector3.UP), delta, 12.0 if aim else 8.5)
	var frame_travel := body.ground_travel
	body.ground_travel = pose_travel
	body.choose_locomotion(crouch, run, strafe, delta, clip)
	body.tick_pose(delta, true)
	if GuardProfile.active: GuardProfile.add_time(GuardProfile.POSE,pose_start)
	body.ground_travel = frame_travel
	pose_travel = Vector3.ZERO
	if suspect_fire and state==State.SEARCH and not facing.is_zero_approx() and body.facing().dot(facing.normalized())>.85:
		# Aim only at the remembered marker. The shared gameplay ray still
		# resolves the first obstacle; guesses never grant direct sight.
		var stamp:=Time.get_ticks_usec() if GuardProfile.active else 0
		body.point_barrel(interest+Vector3.UP*.85,_random_angle(7.))
		if GuardProfile.active:
			GuardProfile.add_time(GuardProfile.HOLD,stamp)
			hell.event_us.z+=Time.get_ticks_usec()-stamp
		if speculative_rounds<=0:speculative_rounds=aim_rng.randi_range(1,3)
		speculative_rounds-=1
		speculative_wait=.15 if speculative_rounds>0 else aim_rng.randf_range(1.9,3.8)
		if body.weapon_contact.is_empty():
			hell.speculative_shots+=1
			return true
	if try_shot:
		var panic := state == State.SPOTTED
		var aligned := body.facing().dot(flat(visible_aim-body.global_position).normalized()) > (.88 if panic else .965)
		# Recheck vision on the firing frame; the hero may have ducked since the last sample.
		sample_start = Time.get_ticks_usec() if GuardProfile.active else 0
		var can_fire := aligned and hero.alive() and sample_exposure(hero) >= TRACK_EXPOSURE
		if GuardProfile.active: GuardProfile.add_time(GuardProfile.SENSE,sample_start)
		if can_fire:
			var aim_start := Time.get_ticks_usec() if GuardProfile.active else 0
			body.point_barrel(visible_aim, _shot_error(panic))
			if GuardProfile.active: GuardProfile.add_time(GuardProfile.HOLD,aim_start)
			var ray := PhysicsRayQueryParameters3D.create(body.muzzle, visible_aim, MeshTargets.COVER)
			ray.hit_from_inside = true
			if body.weapon_contact.is_empty() and body.get_world_3d().direct_space_state.intersect_ray(ray).is_empty():
				_remember_sight(hero.global_position)
				shots_fired += 1
				cooldown = HEAVY_SHOT_GAP if body.is_heavy else (.19 if panic else AIMED_GAPS[fire_band])
				return true
			cooldown = .25 if fire_crouched else .09
			fire_crouched = false
		else:
			cooldown = .06
	var hold_start := Time.get_ticks_usec() if GuardProfile.active else 0
	if aim:
		body.point_barrel(visible_aim, Vector2.ZERO)
	else:
		body.carry_barrel(.33)
	if GuardProfile.active: GuardProfile.add_time(GuardProfile.HOLD,hold_start)
	return false

func _grenade_escape(delta: float) -> Vector3:
	if hell == null or body.is_heavy:
		return Vector3.INF
	var mission := body.get_parent()
	if mission == null or not ("grenades" in mission) or mission.grenades == null:
		return Vector3.INF
	var threat: Vector3 = mission.grenades.danger(body.global_position+Vector3.UP*.5)
	if not threat.is_finite():
		if dodging:
			dodging = false
			_start_search()
		return Vector3.INF
	if not dodging:
		dodging = true
		dodge_tick = 0.
		if not alerted:
			interest = threat
			interest_cue = Cue.GUNSHOT
			_start_search()
	dodge_tick -= delta
	if dodge_tick <= 0.:
		dodge_tick = .35
		var away := flat(body.global_position-threat).normalized()
		if away.is_zero_approx():
			away = body.facing()
		var best := -INF
		dodge_target = body.global_position
		for angle: float in [0.,.6,-.6,1.2,-1.2,2.,-2.,PI]:
			var candidate := body.global_position+away.rotated(Vector3.UP,angle)*7.
			var cell := arena.nearest_cell(candidate)
			if arena.grid.is_point_solid(cell):
				continue
			var p := arena.grid.get_point_position(cell)
			candidate = arena.ground_point(Vector3(p.x,body.position.y,p.y))
			var planned := arena.route(body.global_position,candidate)
			if planned.size()<2:
				continue
			var length := OutpostArena.path_length(planned)
			var score := candidate.distance_to(threat)-length*.25
			if score > best:
				best = score
				dodge_target = candidate
	return dodge_target
