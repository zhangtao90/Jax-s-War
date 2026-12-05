class_name GuardProfile
extends RefCounted
## Only enabled during guard updates of an explicit debug benchmark. Nested
## probes are reported separately; raw rows represent physics ticks, not frames.
enum {SENSE, VIS_RAY, ROUTE, MOVE, SLIDE, POSE, FEET, FOOT_RAY, FOOT_SWEEP,
	HOLD, HELD_SWEEP, COVER, FULL, LIGHT, SCANS, CANDIDATES, RAYS, ROUTES, SLIDES,
	FLOOR_RAYS, FOOT_SWEEPS, HELD_SWEEPS, GUARDS, TOTAL, ENGAGED, SLIDE_CONTACTS, COUNT}
const HEADER := "sense_us,vision_ray_us,route_us,motion_us,slide_us,pose_us,feet_us,foot_ray_us,foot_sweep_us,hold_us,held_sweep_us,cover_us,full_updates,motion_only,sense_due,vision_candidates,vision_rays,routes,slides,foot_rays,foot_sweeps,held_sweeps,guards_us,total_us,engaged_guards,slide_contacts"
static var active := false
static var motion_probe:RefCounted
static var values := PackedInt64Array()
var file: FileAccess
var ticks := 0
var pending := PackedStringArray()

func open(theme: int) -> void:
	var dir := "user://performance"
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir+"/guard-%s-%d.csv"%[["desert","jungle","snow"][theme],int(Time.get_unix_time_from_system())]
	file = FileAccess.open(path,FileAccess.WRITE)
	if file != null:
		file.store_line("tick,monotonic_us,physics_monitor_ms,active_objects,collision_pairs,"+HEADER)
		print("SWAN_GUARD_PROFILE ",ProjectSettings.globalize_path(path))
	values.resize(COUNT)

func begin() -> void:
	values.fill(0)
	active = true

static func add_time(key: int, start: int) -> void:
	values[key] += Time.get_ticks_usec()-start

func finish(start: int, guard_start: int) -> void:
	if not active: return
	var end := Time.get_ticks_usec()
	active = false
	values[GUARDS] = end-guard_start
	values[TOTAL] = end-start
	ticks += 1
	if file == null: return
	var row := PackedStringArray([str(ticks),str(end),str(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)*1000.),
		str(PhysicsServer3D.get_process_info(PhysicsServer3D.INFO_ACTIVE_OBJECTS)),
		str(PhysicsServer3D.get_process_info(PhysicsServer3D.INFO_COLLISION_PAIRS))])
	for value in values: row.append(str(value))
	pending.append(",".join(row))
	if ticks%30==0: flush()

func flush() -> void:
	if not pending.is_empty() and file != null:
		file.store_line("\n".join(pending))
		file.flush()
		pending.clear()

## A separate opt-in load case. Keep the normal decision logic and put the
## player near a patrol with an unobstructed sight line (extra HP for capture).
func contact_fixture(game: Node3D) -> void:
	for guard: GuardBrain in game.guards:
		var eye := guard.eye()
		for angle: float in [0.,.28,-.28,.56,-.56]:
			for reach: float in [4.,3.,6.]:
				var guess := guard.body.global_position+guard.body.facing().rotated(Vector3.UP,angle)*reach
				var id: Vector2i = game.arena.nearest_cell(guess)
				var xz: Vector2 = game.arena.grid.get_point_position(id)
				var feet: Vector3 = game.arena.ground_point(Vector3(xz.x,0.,xz.y))
				if feet.distance_to(guess)>1.25: continue
				var ray := PhysicsRayQueryParameters3D.create(eye,feet+Vector3.UP*.9,MeshTargets.COVER)
				if not game.get_world_3d().direct_space_state.intersect_ray(ray).is_empty(): continue
				game.hero.position = feet
				game.hero.health = 10000
				game.enemy_stream.refresh(0.,true)
				print("SWAN_GUARD_CONTACT_FIXTURE pos=",feet)
				return
