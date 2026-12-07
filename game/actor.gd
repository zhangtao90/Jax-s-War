class_name OutpostActor
extends CharacterBody3D

const SCOUT := preload("res://assets/actors/scout.glb")
const PATROL := preload("res://assets/actors/patrol_visual.glb")
const HEAVY_PATROL := preload("res://assets/actors/patrol_heavy_visual.glb")
const PICK_PATROL := preload("res://assets/actors/patrol.glb")
const PICK_HEAVY := preload("res://assets/actors/patrol_heavy.glb")
const DrawBatch := preload("res://game/actor_draw_batch.gd")
const StaticMesh := preload("res://game/actor_static_mesh.gd")
const LOOP_CLIPS: Array[StringName] = [&"idle", &"walk", &"run", &"strafe", &"scan", &"crouch_idle", &"crouch_walk"]
const GAIT_CLIPS: Array[StringName] = [&"walk", &"run", &"strafe", &"crouch_walk"]
const RELOAD_BONES := ["aim", "magazine", "arm.L", "elbow.L", "hand.L", "head"]
const HIT_RECOVERY := .56
const ROTOR_RATE := TAU*3.0
const STAND_HEIGHT := 1.58
const CROUCH_HEIGHT := STAND_HEIGHT * .5
const GUARD_STAND_HEIGHT := 1.68
const SCOUT_RADIUS := .225
const GUARD_RADIUS := .250
const LIVE_BODY_GROUP := &"live_movement_bodies"
# Scout targets follow the animated body. Ears and held gear aren't hit zones.
# Positions are in the imported rig's rest space, not capsule-height percentages.
const SCOUT_TARGETS := [
	["head", Vector3(0, 1.348, -.045), .174, .26],
	["chest", Vector3(0, .904, .020), .184, .36],
	["hips", Vector3(0, .617, .015), .163, .24],
	["shin.R", Vector3(-.128, .329, -.025), .092, .07],
	["shin.L", Vector3(.128, .329, -.025), .092, .07],
]
static var guard_pick_shapes := {}

class BodyTarget:
	var joint: int
	var offset: Vector3
	var radius: float
	var weight: float
	var collider: CollisionShape3D

var is_guard := false
var is_heavy := false
var health := 4
var skeleton: Skeleton3D
var anim: AnimationPlayer
var aim_bone: int
var emitter_bone: int
var rotor_bone := -1
var rotor_rest := Quaternion.IDENTITY
var rotor_axis := Vector3.FORWARD
var rotor_angle := 0.0
var rotor_speed := 0.0
var rotor_hold := 0.0
var muzzle_from_aim: Vector3
var forward_in_aim: Vector3
var weapon_arms: WeaponArms
var muzzle := Vector3.ZERO
var shoulder_pivot := Vector3.ZERO
var barrel_axis := Vector3.FORWARD
var pointing_offset := Vector2.ZERO
var weapon_contact: Dictionary = {}
var weapon_clearance := PhysicsShapeQueryParameters3D.new()
var compact_hold := false
var hit_lock := 0.0
var fire_lock := 0.0
var capsule: CollisionShape3D
var crouch_amount := 0.0
var turn_velocity := 0.0
var reloading := false
var surfaces: StaticBody3D
var surface_shapes := {}
var reload_anim: Animation
var reload_tracks := {}
var reload_overlay_active := false
var ground_stride: GroundStride
var ground_travel := Vector3.ZERO
var body_targets: Array[BodyTarget] = []
var hurt_body: StaticBody3D
var head_joint: int
var chest_joint: int
var hips_joint: int
var neck_joint: int
var crouch_joints := PackedInt32Array()
var saved_crouch_rotations: Array[Quaternion] = []
var saved_crouch_hips := Vector3.ZERO
var crouch_probe: PhysicsShapeQueryParameters3D
var ragdoll: ActorRagdoll
var hit_age := HIT_RECOVERY
var hit_push := Vector3.ZERO
var hit_tilt := Vector2.ZERO
var hit_saved := {}
var move_speed := 0.0
var torso_saved := false
var torso_weight := 0.0
var gait_hips := Vector3.ZERO
var gait_chest := Quaternion.IDENTITY
var resting_floor_at := Vector3.INF
var skin_root: Node3D
var frozen_visual: Node3D
var frozen_joints := PackedVector3Array()
var freeze_pending := false
var bake_job: StaticMesh.BakeJob
var loadout: RefCounted
signal eliminated(at: Vector3)

func _ready() -> void:
	add_to_group(LIVE_BODY_GROUP)
	collision_layer = MeshTargets.CAMEL_BODY if is_guard else MeshTargets.RABBIT_BODY
	collision_mask = MeshTargets.MOVEMENT
	floor_snap_length = .2
	var model := HEAVY_PATROL if is_heavy else PATROL if is_guard else SCOUT
	var skin := model.instantiate() as Node3D
	skin_root = skin
	add_child(skin)
	DrawBatch.apply(skin)
	if is_guard:
		preload("res://game/guard_detail.gd").attach(skin,is_heavy)
	StaticMesh.prepare_geometry(skin)
	skeleton = skin.find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton == null:
		skeleton = _find_skin(skin)
	anim = skin.find_child("AnimationPlayer", true, false) as AnimationPlayer
	assert(skeleton != null and anim != null, "Rig must have skin and clips")
	ground_stride = GroundStride.new(skeleton, is_guard)
	head_joint = skeleton.find_bone("head")
	chest_joint = skeleton.find_bone("chest")
	hips_joint = skeleton.find_bone("hips")
	neck_joint = skeleton.find_bone("neck")
	aim_bone = skeleton.find_bone("aim")
	emitter_bone = skeleton.find_bone("emitter")
	assert(aim_bone >= 0 and emitter_bone >= 0, "Rig must contain aim and emitter joints")
	var aim_rest := skeleton.get_bone_global_rest(aim_bone)
	if is_heavy:
		rotor_bone = skeleton.find_bone("rotor")
		assert(rotor_bone >= 0,"Heavy patrol model requires a rotor bone")
		rotor_rest = skeleton.get_bone_rest(rotor_bone).basis.get_rotation_quaternion()
		rotor_axis = (skeleton.get_bone_global_rest(rotor_bone).basis.inverse()*Vector3.FORWARD).normalized()
	muzzle_from_aim = aim_rest.affine_inverse() * skeleton.get_bone_global_rest(emitter_bone).origin
	forward_in_aim = aim_rest.basis.inverse() * Vector3.FORWARD
	weapon_arms = WeaponArms.new(skeleton, chest_joint, aim_bone)
	if not is_guard:
		loadout = preload("res://game/scout_loadout.gd").new(self)
	var hand_space := SphereShape3D.new()
	hand_space.radius = .113 if is_heavy else .072
	weapon_clearance.shape = hand_space
	weapon_clearance.collision_mask = MeshTargets.MOVEMENT
	weapon_clearance.exclude = [get_rid()]
	weapon_clearance.margin = .004
	for clip in LOOP_CLIPS:
		assert(anim.has_animation(clip), "Missing clip " + clip)
		anim.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	reload_anim = anim.get_animation(&"reload")
	for track in reload_anim.get_track_count():
		var bone_name := reload_anim.track_get_path(track).get_concatenated_subnames()
		if bone_name in RELOAD_BONES:
			reload_tracks[track] = skeleton.find_bone(bone_name)
	capsule = CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = GUARD_RADIUS if is_guard else SCOUT_RADIUS
	shape.height = GUARD_STAND_HEIGHT if is_guard else STAND_HEIGHT
	capsule.shape = shape
	capsule.position.y = shape.height * .5
	add_child(capsule)
	play(&"idle")
	# Apply the quiet frame before querying the global joint chain for the first time.
	skeleton.reset_bone_poses()
	anim.advance(0)
	skeleton.force_update_all_bone_transforms()
	pose_barrel(Vector3.FORWARD.lerp(Vector3.DOWN, .16).normalized())
	if is_guard:
		crouch_joints = PackedInt32Array([chest_joint, neck_joint, head_joint])
		_build_surface_model(model)
	else:
		crouch_joints = PackedInt32Array([chest_joint, neck_joint, head_joint,
			skeleton.find_bone("ear.L"), skeleton.find_bone("ear.R"),
			skeleton.find_bone("ear_tip.L"), skeleton.find_bone("ear_tip.R")])
		crouch_probe = PhysicsShapeQueryParameters3D.new()
		var head_clearance := SphereShape3D.new()
		head_clearance.radius = .224
		crouch_probe.shape = head_clearance
		crouch_probe.collision_mask = MeshTargets.MOVEMENT
		crouch_probe.exclude = [get_rid()]
		_build_scout_targets()

func _build_scout_targets() -> void:
	hurt_body = StaticBody3D.new()
	hurt_body.name = "ScoutBodyTargets"
	hurt_body.collision_layer = MeshTargets.SCOUT
	hurt_body.collision_mask = 0
	hurt_body.set_meta("target", self)
	add_child(hurt_body)
	for entry: Array in SCOUT_TARGETS:
		var target := BodyTarget.new()
		target.joint = skeleton.find_bone(entry[0])
		target.offset = skeleton.get_bone_global_rest(target.joint).affine_inverse() * Vector3(entry[1])
		target.radius = entry[2]
		target.weight = entry[3]
		var sphere := SphereShape3D.new()
		sphere.radius = target.radius
		target.collider = CollisionShape3D.new()
		target.collider.shape = sphere
		target.collider.set_meta("joint", target.joint)
		hurt_body.add_child(target.collider)
		body_targets.append(target)
	_sync_scout_targets()

func _exit_tree() -> void:
	if bake_job != null:
		StaticMesh.cancel(bake_job)
		bake_job = null

func joint_world(joint: int) -> Vector3:
	if skeleton == null:
		return to_global(frozen_joints[joint])
	return skeleton.to_global(skeleton.get_bone_global_pose(joint).origin)

func target_center(target: BodyTarget) -> Vector3:
	return skeleton.to_global(skeleton.get_bone_global_pose(target.joint) * target.offset)

func _sync_scout_targets() -> void:
	for target in body_targets:
		target.collider.position = to_local(target_center(target))

func _build_surface_model(model: PackedScene) -> void:
	if not guard_pick_shapes.has(model):
		var joint_shapes := {}
		var skin := (PICK_HEAVY if is_heavy else PICK_PATROL).instantiate()
		for child in skin.find_children("*", "MeshInstance3D", true, false):
			var mesh := child as MeshInstance3D
			if mesh.skin == null:
				continue
			var sections := MeshTargets.rigid_skin(mesh)
			for bind: int in sections:
				var bone_name := mesh.skin.get_bind_name(bind)
				var bone := skeleton.find_bone(bone_name) if not bone_name.is_empty() else mesh.skin.get_bind_bone(bind)
				if bone >= 0:
					var geom := ConcavePolygonShape3D.new()
					geom.set_faces(PackedVector3Array(sections[bind]))
					geom.backface_collision = true
					joint_shapes[bone] = geom
			break
		skin.free()
		guard_pick_shapes[model] = joint_shapes
	surfaces = StaticBody3D.new()
	surfaces.name = "AnimatedVisualTriangles"
	# These ray-only bodies are placed on demand. Inheriting every movement
	# would otherwise update all per-joint triangle bounds at 60 Hz.
	surfaces.top_level = true
	surfaces.collision_layer = MeshTargets.ENEMY
	surfaces.collision_mask = 0
	surfaces.set_meta("target", self)
	add_child(surfaces)
	for bone: int in guard_pick_shapes[model]:
		var shape := CollisionShape3D.new()
		shape.shape = guard_pick_shapes[model][bone]
		shape.set_meta("joint", bone)
		surfaces.add_child(shape)
		surface_shapes[bone] = shape
	sync_visual_surface()
	# Keep precise pick geometry out of the world's ongoing simulation.
	# MeshTargets.trace temporarily attaches only intersecting actors.
	PhysicsServer3D.body_set_space(surfaces.get_rid(), RID())

func sync_visual_surface() -> void:
	if surfaces == null or not alive():
		return
	surfaces.global_transform = global_transform
	surfaces.force_update_transform()
	var local_skin := global_transform.affine_inverse() * skeleton.global_transform
	for bone: int in surface_shapes:
		var shape: CollisionShape3D = surface_shapes[bone]
		shape.transform = local_skin * skeleton.get_bone_global_pose(bone)
		# Ray queries immediately following this call must see this pose,
		# rather than waiting for the scene tree's deferred transform flush.
		shape.force_update_transform()

func _find_skin(branch: Node) -> Skeleton3D:
	if branch is Skeleton3D:
		return branch as Skeleton3D
	for child in branch.get_children():
		var found := _find_skin(child)
		if found != null:
			return found
	return null

func alive() -> bool:
	return health > 0

func facing() -> Vector3:
	return -global_basis.z

func aim_at(axis: Vector3) -> void:
	var horizontal := axis.slide(Vector3.UP)
	if horizontal.length_squared() > .0001:
		rotation.y = PoseInput.facing_yaw(horizontal)
	pose_barrel(axis)

func pose_barrel(world_axis: Vector3, shove := 0.0, avoid_contact := false, shooting := false) -> void:
	if not alive():
		return
	weapon_contact.clear()
	compact_hold = false
	weapon_arms.restore()
	if loadout != null:
		loadout.prepare_pose()
	var base := skeleton.get_bone_global_pose_no_override(aim_bone)
	var neutral := (base.basis * forward_in_aim).normalized()
	var requested := world_axis.normalized() if not world_axis.is_zero_approx() else facing()
	var target := (skeleton.global_basis.inverse()*_angular_offset(requested, aim_disturbance())).normalized()
	var pose := weapon_arms.aimed_pose(base, neutral, target, shove)
	if avoid_contact and Engine.is_in_physics_frame() and is_on_floor():
		pose = _clear_held_weapon(base, neutral, target, pose, shooting)
	_apply_weapon_pose(pose)

func _held_reach(pose: Transform3D, space: PhysicsDirectSpaceState3D, peers: Array[Vector4]) -> float:
	var tip := skeleton.to_global(pose*muzzle_from_aim)
	var stock := skeleton.to_global(pose.origin)
	var start := Vector3(global_position.x, maxf(global_position.y+.085,stock.y), global_position.z)
	weapon_clearance.transform = Transform3D(Basis.IDENTITY,start)
	weapon_clearance.motion = tip-start
	if weapon_clearance.motion.length_squared() < .00001:
		return 1.
	var stamp := Time.get_ticks_usec() if GuardProfile.active else 0
	var fractions := space.cast_motion(weapon_clearance)
	if GuardProfile.active:
		GuardProfile.add_time(GuardProfile.HELD_SWEEP,stamp)
		GuardProfile.values[GuardProfile.HELD_SWEEPS] += 1
	var safe: float = fractions[0] if fractions.size() == 2 else 1.
	# Both characters can reach past their core capsule. Share the space
	# between them so their hands don't cross the middle from both directions.
	for peer in peers:
		var reach := weapon_clearance.motion.dot(Vector3(peer.x,0.,peer.z))
		if reach > peer.w:
			safe = minf(safe,peer.w/reach)
	return safe

func _clear_held_weapon(base: Transform3D, neutral: Vector3, target: Vector3, pose: Transform3D, shooting: bool) -> Transform3D:
	var space := get_world_3d().direct_space_state
	var peers: Array[Vector4] = []
	# Free aiming remains possible at contact range; the shared gap is for
	# moving and idle stances, when both actors might carry forward.
	if not shooting:
		for other: OutpostActor in get_tree().get_nodes_in_group(LIVE_BODY_GROUP):
			if other == self or other.get_world_3d() != get_world_3d():
				continue
			var separation := other.global_position-global_position
			var flat := separation.slide(Vector3.UP)
			var distance := flat.length()
			if absf(separation.y)<.66 and distance>.01 and distance<1.66:
				var axis := flat/distance
				peers.append(Vector4(axis.x,0.,axis.z,maxf(.10,distance*.5-.080)))
	var original := _held_reach(pose,space,peers)
	if original >= .999:
		return pose
	if not peers.is_empty():
		# At body contact carry across the front of the vest. Pulling the
		# ordinary shoulder position straight back would bury the stock.
		var center := global_position + facing()*.208
		center.y = joint_world(chest_joint).y - .115
		var middle := muzzle_from_aim-forward_in_aim*.38
		for side: float in [1.,-1.]:
			var across := (global_basis.x*side-Vector3.UP*.27).normalized()
			across = (skeleton.global_basis.inverse()*across).normalized()
			var tucked := weapon_arms.aimed_pose(base, neutral, across, 0.)
			tucked.origin = skeleton.to_local(center)-tucked.basis*middle
			if _held_reach(tucked,space,peers) >= .999:
				compact_hold = true
				return tucked
	var pull := minf(.245, skeleton.to_global(pose*muzzle_from_aim).distance_to(global_position)* (1.-original)+.023)
	var drawn_in := pose
	drawn_in.origin -= target*pull
	var reach := _held_reach(drawn_in,space,peers)
	if reach >= .999:
		return drawn_in
	if shooting:
		# Preserve the obstruction from the requested pose. Raising the rig to
		# keep it outside the surface must not make the gun fire over the wall.
		var to := skeleton.to_global(pose*muzzle_from_aim)
		var start := Vector3(global_position.x,skeleton.to_global(pose.origin).y,global_position.z)
		weapon_contact = MeshTargets.trace(get_world_3d(),start,to,
			MeshTargets.COVER)
		if weapon_contact.is_empty():
			# There can still be room for a shot if only a little clearance
			# around the actual barrel was lost.
			return drawn_in
	var best := drawn_in
	var best_reach := reach
	var forward := (skeleton.global_basis*target).normalized()
	var side := global_basis.x.normalized()
	var tilt := Vector3.UP*(.25 if crouch_amount > .5 else .72)
	var to_local := skeleton.global_basis.inverse()
	for fraction in [.25,.50,.75,1.0]:
		for axis: Vector3 in [(side+tilt).normalized(),(-side+tilt).normalized(),Vector3.UP]:
			if forward.dot(axis) < -.96:
				continue
			var stowed := (to_local*forward.slerp(axis,fraction)).normalized()
			var next := weapon_arms.aimed_pose(base, neutral, stowed, pull*.68)
			var safe := _held_reach(next,space,peers)
			if safe < .999 and not peers.is_empty():
				# The ordinary aiming pivot sits near the hands. In the shared
				# gap they also need to fold back toward the chest.
				var toward_body := -weapon_clearance.motion.slide(Vector3.UP)
				next.origin += to_local*(toward_body*(1.-safe)*1.06).limit_length(.39)
				safe = _held_reach(next,space,peers)
			if safe >= .999:
				return next
			if safe > best_reach:
				best_reach = safe
				best = next
	return best

func _apply_weapon_pose(pose: Transform3D) -> void:
	weapon_arms.apply(pose, false, compact_hold)
	if loadout != null:
		loadout.sync(pose)
	shoulder_pivot = joint_world(weapon_arms.arms[0].shoulder)
	muzzle = skeleton.to_global(pose * muzzle_from_aim)
	barrel_axis = (skeleton.global_basis * (pose.basis * forward_in_aim)).normalized()

func _angular_offset(axis: Vector3, offset: Vector2) -> Vector3:
	if offset.is_zero_approx():
		return axis
	var y := atan2(-axis.x,-axis.z)
	var p := asin(clampf(axis.y,-1.,1.))
	return Basis.from_euler(Vector3(clampf(p+offset.y,-1.56,1.56),y+offset.x,0.))*Vector3.FORWARD

func carry_barrel(lowering: float, kick := Vector2.ZERO) -> void:
	if not alive():
		return
	pointing_offset = kick
	weapon_arms.restore()
	var rest_axis := (skeleton.global_basis*skeleton.get_bone_global_pose_no_override(aim_bone).basis*forward_in_aim).normalized()
	var horizontal := rest_axis.slide(Vector3.UP)
	var yaw := rotation.y
	if horizontal.length_squared() > .08:
		yaw = rotation.y+clampf(angle_difference(rotation.y,PoseInput.facing_yaw(horizontal)), -.30,.30)
	var pitch := -lowering+asin(clampf(rest_axis.y,-1.,1.))*.24
	var carry := Basis.from_euler(Vector3(clampf(pitch+kick.y,-.72,.20),yaw+kick.x,0.))*Vector3.FORWARD
	pose_barrel(carry, minf(.037,kick.y*.22), true)

func point_forward(kick: Vector2) -> void:
	_point_with_kick(facing(), kick)

func _point_with_kick(axis: Vector3, kick: Vector2) -> void:
	pointing_offset = kick
	pose_barrel(_angular_offset(axis,kick), clampf(kick.y*.22,0.,.037), true, true)

func point_barrel(point: Vector3, kick: Vector2) -> float:
	weapon_arms.restore()
	var base := skeleton.get_bone_global_pose_no_override(aim_bone)
	var neutral := (base.basis * forward_in_aim).normalized()
	var to_local := skeleton.global_transform.affine_inverse()
	var local_point := to_local * point
	var target := (local_point - base.origin).normalized()
	if target.is_zero_approx():
		target = neutral
	for i in 4:
		var solved := weapon_arms.aimed_pose(base, neutral, target, 0.)
		var offset := local_point - solved*muzzle_from_aim
		if offset.length_squared() < .001 or offset.dot(target) <= 0:
			break
		target = offset.normalized()
	var ideal := (skeleton.global_basis * target).normalized()
	var temp_yaw := rotation.y
	var planar := ideal.slide(Vector3.UP)
	if planar.length_squared() > .0001:
		temp_yaw = PoseInput.facing_yaw(planar)
	var swivel := clampf(angle_difference(rotation.y, temp_yaw), -1.22, 1.22)
	var requested := Basis.from_euler(Vector3(asin(ideal.y), rotation.y+swivel,0.))*Vector3.FORWARD
	var pose := weapon_arms.aimed_pose(base, neutral, (skeleton.global_basis.inverse()*requested).normalized(),0.)
	var nominal_muzzle := skeleton.to_global(pose*muzzle_from_aim)
	_point_with_kick(requested, kick)
	# Neither a recoil cone nor a hit flinch should artificially lock the trigger.
	return requested.dot((point-nominal_muzzle).normalized())

func move_ground(intent: Vector3, speed: float, delta: float, accel := 12.0, brake := 17.0) -> void:
	var desired := Vector2(intent.x, intent.z) * speed
	var current := Vector2(velocity.x, velocity.z)
	var rate := brake if desired.length() < current.length() else accel
	var next := current.move_toward(desired, rate * delta)
	velocity.x = next.x
	velocity.z = next.y
	# This level has static floors. A stopped actor's existing capsule still
	# blocks approaching actors, without sweeping the same floor each tick.
	# A teleport or fresh spawn always takes the ordinary collision path.
	if next.length_squared() < .000001 and is_on_floor() and global_position == resting_floor_at:
		velocity = Vector3.ZERO
		ground_travel = Vector3.ZERO
		move_speed = 0.0
		return
	velocity.y = -.5 if is_on_floor() else maxf(velocity.y - 18.0 * delta, -12.0)
	var probing:=is_guard and GuardProfile.active and GuardProfile.motion_probe!=null
	var before:Transform3D
	var before_v:=Vector3.ZERO
	if probing:before=global_transform;before_v=velocity
	var stamp := Time.get_ticks_usec() if GuardProfile.active else 0
	move_and_slide()
	if GuardProfile.active:
		GuardProfile.add_time(GuardProfile.SLIDE,stamp)
		GuardProfile.values[GuardProfile.SLIDES] += 1
		GuardProfile.values[GuardProfile.SLIDE_CONTACTS] += get_slide_collision_count()
		if probing:GuardProfile.motion_probe.capture(self,before,before_v,delta,Time.get_ticks_usec()-stamp)
	resting_floor_at = global_position if is_on_floor() else Vector3.INF
	ground_travel = get_position_delta().slide(Vector3.UP) if is_on_floor() else Vector3.ZERO
	move_speed = ground_travel.length()/delta

func face_motion(intent: Vector3, delta: float, top_speed := 9.0) -> void:
	if intent.length_squared() > .008:
		var angle := angle_difference(rotation.y, PoseInput.facing_yaw(intent))
		turn_velocity = move_toward(turn_velocity, clampf(angle*11.0, -top_speed, top_speed), 31.0*delta)
		var step := turn_velocity*delta
		if signf(angle) == signf(step) and absf(step) >= absf(angle):
			step = angle
			turn_velocity = 0.0
		rotation.y = wrapf(rotation.y+step, -PI, PI)
	else:
		turn_velocity = move_toward(turn_velocity, 0, delta*29.0)

func set_stance(lower: bool, delta: float) -> void:
	var actor_shape := capsule.shape as CapsuleShape3D
	var standing := GUARD_STAND_HEIGHT if is_guard else STAND_HEIGHT
	if not lower and crouch_amount > 0.0:
		# Test the entire space swept by the rising top of the capsule.
		# A beam between the two heights must also prevent standing.
		var clearance := CapsuleShape3D.new()
		clearance.radius = actor_shape.radius-.008
		var low := actor_shape.height - actor_shape.radius
		var high := standing - actor_shape.radius
		clearance.height = high-low+2*clearance.radius
		var check := PhysicsShapeQueryParameters3D.new()
		check.shape = clearance
		check.transform = Transform3D(Basis.IDENTITY, global_position + Vector3.UP*(low+high)*.5)
		check.collision_mask = MeshTargets.MOVEMENT
		check.exclude = [get_rid()]
		lower = not get_world_3d().direct_space_state.intersect_shape(check, 1).is_empty()
	var next := move_toward(crouch_amount, 1.0 if lower else 0.0, delta*(4.6 if lower else 4.15))
	if next == crouch_amount:
		return
	crouch_amount = next
	var lowered := GUARD_STAND_HEIGHT*.5 if is_guard else CROUCH_HEIGHT
	actor_shape.height = lerpf(standing, lowered, crouch_amount)
	capsule.position.y = actor_shape.height*.5

func target_height(fraction: float) -> float:
	return (capsule.shape as CapsuleShape3D).height * fraction

func tick_pose(delta: float, solve_ground := false) -> void:
	if not alive():
		return
	weapon_arms.restore()
	ground_stride.restore_animation()
	_restore_hit_pose()
	_restore_crouch_pose()
	if torso_saved:
		skeleton.set_bone_pose_position(hips_joint, gait_hips)
		skeleton.set_bone_pose_rotation(chest_joint, gait_chest)
		torso_saved = false
	if reload_overlay_active:
		for bone: int in reload_tracks.values():
			skeleton.reset_bone_pose(bone)
		reload_overlay_active = false
	anim.advance(delta)
	if rotor_bone >= 0 and (rotor_hold > 0.0 or rotor_speed > 0.0):
		rotor_speed = move_toward(rotor_speed,ROTOR_RATE if rotor_hold > 0.0 else 0.0,delta*80.0)
		rotor_hold = maxf(0.0,rotor_hold-delta)
		rotor_angle = fposmod(rotor_angle+rotor_speed*delta,TAU)
		skeleton.set_bone_pose_rotation(rotor_bone,rotor_rest*Quaternion(rotor_axis,rotor_angle))
	skeleton.force_update_all_bone_transforms()
	if solve_ground:
		_apply_gait_torso(delta)
		if crouch_amount > 0.0:
			if is_guard:
				_tuck_pose(crouch_amount, Vector3(0, -.19, .06), [-.27, .08, .14])
			else:
				_tuck_crouch_pose()
		var stamp := Time.get_ticks_usec() if GuardProfile.active else 0
		ground_stride.solve(self, ground_travel, delta, crouch_amount)
		if GuardProfile.active: GuardProfile.add_time(GuardProfile.FEET,stamp)
		skeleton.force_update_all_bone_transforms()
	hit_age = minf(HIT_RECOVERY, hit_age + delta)
	_apply_hit_pose()
	if not is_guard:
		_sync_scout_targets()

func _apply_gait_torso(delta: float) -> void:
	torso_weight = move_toward(torso_weight, clampf(move_speed/.82,0.,1.), delta*5.)
	if torso_weight < .001:
		return
	var cycle := ground_stride.phase*TAU
	var running := smoothstep(2.1,4.50,move_speed)
	var quiet := smoothstep(0.,1.,crouch_amount)
	torso_saved = true
	gait_hips = skeleton.get_bone_pose_position(hips_joint)
	gait_chest = skeleton.get_bone_pose_rotation(chest_joint)
	var parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(hips_joint))
	var hip := skeleton.get_bone_global_pose(hips_joint).origin
	# Begin low enough for the longest stance rather than dropping a nearly
	# straight leg only at full extension and rebounding on each step.
	var height := lerpf(.465,.457,running)-cos(cycle*2.)*lerpf(.005,.009,running)
	var shift := Vector3(.015*sin(cycle), (height-hip.y)*(1.-quiet),0.)*torso_weight
	skeleton.set_bone_pose_position(hips_joint, gait_hips+parent.basis.inverse()*shift)
	var into_hips := skeleton.get_bone_global_pose(hips_joint).basis.inverse()
	var yaw := Quaternion((into_hips*Vector3.UP).normalized(), lerpf(.095,.012,quiet)*sin(cycle-.40)*torso_weight)
	var roll := Quaternion((into_hips*Vector3.FORWARD).normalized(), .033*sin(cycle-.80)*torso_weight)
	skeleton.set_bone_pose_rotation(chest_joint, yaw*roll*gait_chest)

func _restore_hit_pose() -> void:
	for joint: int in hit_saved:
		skeleton.set_bone_pose_rotation(joint, hit_saved[joint])
	hit_saved.clear()

func _lean_hit_joint(joint: int, axis: Vector3, angle: float) -> void:
	var q := skeleton.get_bone_pose_rotation(joint)
	hit_saved[joint] = q
	var parent_world := skeleton.global_basis*skeleton.get_bone_global_pose(skeleton.get_bone_parent(joint)).basis
	skeleton.set_bone_pose_rotation(joint, Quaternion((parent_world.inverse()*axis).normalized(), angle)*q)

func _apply_hit_pose() -> void:
	if hit_age >= .34:
		return
	var horizontal := hit_push.slide(Vector3.UP)
	if horizontal.length_squared() < .0001:
		horizontal = -facing()*.7
	var axis := Vector3.UP.cross(horizontal).normalized()
	var snap := lerpf(.62, 1.0, smoothstep(0., .047, hit_age))*(1.0 - smoothstep(.055, .31, hit_age))
	var rebound := .15*sin(PI*smoothstep(.14, .34, hit_age))
	_lean_hit_joint(chest_joint, axis, .38*(snap-rebound))
	_lean_hit_joint(head_joint, axis, .24*snap - .075*rebound)
	skeleton.force_update_all_bone_transforms()

func _hit_envelope() -> float:
	return lerpf(.83, 1.0, smoothstep(0.0, .045, hit_age))*(1.0-smoothstep(.07,HIT_RECOVERY,hit_age))

func aim_disturbance() -> Vector2:
	return hit_tilt*_hit_envelope()

func struck_joint(collider: Object, shape_index: int) -> int:
	if collider is CollisionObject3D and shape_index >= 0:
		var shape_node := collider.shape_owner_get_owner(collider.shape_find_owner(shape_index)) as CollisionShape3D
		if shape_node != null:
			return shape_node.get_meta("joint", -1)
	return -1

func corpse_location() -> Vector3:
	return joint_world(hips_joint)

func freeze_corpse() -> void:
	if alive() or freeze_pending or frozen_visual != null:
		return
	freeze_pending = true
	skeleton.force_update_all_bone_transforms()
	for joint in skeleton.get_bone_count():
		frozen_joints.append(to_local(joint_world(joint)))
	bake_job = StaticMesh.capture_async(skin_root, weakref(self))

func _commit_corpse(entries: Array) -> void:
	bake_job = null
	frozen_visual = StaticMesh.make_visual(entries)
	frozen_visual.transform = skin_root.transform
	add_child(frozen_visual)
	# Retain this inert actor's identity for health, streaming and corpse clues.
	# The rendered picture no longer contains a skin, animator or collision.
	ragdoll.skeleton = null
	skeleton = null
	anim = null
	weapon_arms = null
	ground_stride = null
	skin_root.free()
	skin_root = null
	for node in [capsule, surfaces, hurt_body]:
		if node != null:
			node.free()
	capsule = null
	surfaces = null
	hurt_body = null
	surface_shapes.clear()
	body_targets.clear()
	reload_tracks.clear()
	reload_anim = null
	hit_saved.clear()
	set_process(false)
	set_physics_process(false)

func _restore_crouch_pose() -> void:
	if saved_crouch_rotations.is_empty():
		return
	skeleton.set_bone_pose_position(hips_joint, saved_crouch_hips)
	for i in crouch_joints.size():
		skeleton.set_bone_pose_rotation(crouch_joints[i], saved_crouch_rotations[i])
	saved_crouch_rotations.clear()

func _tuck_pose(blend: float, shift: Vector3, angles: Array) -> void:
	var amount := smoothstep(0.0, 1.0, blend)
	saved_crouch_hips = skeleton.get_bone_pose_position(hips_joint)
	for joint in crouch_joints:
		saved_crouch_rotations.append(skeleton.get_bone_pose_rotation(joint))
	var parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(hips_joint))
	var into_parent := parent.basis.inverse()
	skeleton.set_bone_pose_position(hips_joint, saved_crouch_hips + into_parent*shift*amount)
	for i in crouch_joints.size():
		var joint := crouch_joints[i]
		var basis := skeleton.get_bone_global_pose(skeleton.get_bone_parent(joint)).basis
		var axis := (basis.inverse()*Vector3.RIGHT).normalized()
		var folded := Quaternion(axis, angles[i]*amount) * saved_crouch_rotations[i]
		skeleton.set_bone_pose_rotation(joint, folded)

func _tuck_crouch_pose() -> void:
	# Fold the torso and lay the ears back; keep the head facing ahead.
	_tuck_pose(crouch_amount, Vector3(0,-.102,.105), [-1.03, .31, .46, 1.38, 1.38, .33, .33])
	# The movement capsule can be flush with cover, so the forward lean needs
	# its own clearance check. Keep the face out of the wall and re-solve the
	# legs from that corrected hip position.
	var head := target_center(body_targets[0])
	var start := Vector3(global_position.x, head.y, global_position.z)
	var lean := head-start
	if lean.length_squared() > .0001:
		crouch_probe.transform = Transform3D(Basis.IDENTITY,start)
		crouch_probe.motion = lean
		var clearances := get_world_3d().direct_space_state.cast_motion(crouch_probe)
		if clearances.size() == 2 and clearances[0] < 1.0:
			var offset := skeleton.global_basis.inverse() * lean * (1.0 - clearances[0])
			var into_parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(hips_joint)).basis.inverse()
			skeleton.set_bone_pose_position(hips_joint, skeleton.get_bone_pose_position(hips_joint) - into_parent*offset)

func pose_reload(progress: float) -> void:
	if not alive():
		return
	if loadout != null and loadout.kind == Carbine.Kind.PISTOL:
		loadout.reload_pose(progress)
		_sync_scout_targets()
		return
	reload_overlay_active = true
	weapon_arms.restore()
	var t := reload_anim.length * clampf(progress, 0.0, 1.0)
	var envelope := smoothstep(0.0, .10, progress) * (1.0 - smoothstep(.91, 1.0, progress))
	for track: int in reload_tracks:
		var joint: int = reload_tracks[track]
		match reload_anim.track_get_type(track):
			Animation.TYPE_POSITION_3D:
				var value := reload_anim.position_track_interpolate(track, t)
				skeleton.set_bone_pose_position(joint, skeleton.get_bone_pose_position(joint).lerp(value, envelope))
			Animation.TYPE_ROTATION_3D:
				var value := reload_anim.rotation_track_interpolate(track, t)
				skeleton.set_bone_pose_rotation(joint, skeleton.get_bone_pose_rotation(joint).slerp(value, envelope))
	skeleton.force_update_all_bone_transforms()
	weapon_arms.apply(skeleton.get_bone_global_pose_no_override(aim_bone), true)
	skeleton.force_update_all_bone_transforms()
	muzzle = skeleton.to_global(skeleton.get_bone_global_pose(emitter_bone).origin)
	if loadout != null:
		loadout.sync(skeleton.get_bone_global_pose(aim_bone))
	if not is_guard and alive():
		_sync_scout_targets()

func choose_locomotion(crouch: bool, run: bool, strafe: bool, delta: float, rest := &"idle") -> void:
	var gait: StringName = &"crouch_walk" if crouch else &"run" if run else &"strafe" if strafe else &"walk"
	choose_clip(&"crouch_idle" if crouch else rest, gait, delta)

func choose_clip(rest: StringName, moving: StringName, delta: float) -> void:
	if not alive():
		return
	hit_lock = maxf(0, hit_lock - delta)
	fire_lock = maxf(0, fire_lock - delta)
	var cycles := ground_stride.advance(ground_travel, moving, delta)
	if not alive() or fire_lock > 0.0:
		return
	var moving_now := cycles > 0.0
	var entering := moving_now and moving != anim.current_animation
	play(moving if moving_now else rest)
	if moving_now:
		if entering:
			var previous_phase := fposmod(ground_stride.phase-cycles, 1.0)
			anim.seek(anim.get_animation(moving).length * previous_phase, false)
		anim.speed_scale = cycles * anim.get_animation(moving).length / delta
	else:
		anim.speed_scale = 1.0

func play(clip: StringName, restart := false) -> void:
	if restart and anim.current_animation == clip:
		anim.stop()
	if anim.current_animation != clip:
		var phase := -1.0
		if clip in GAIT_CLIPS and anim.current_animation in GAIT_CLIPS:
			phase = anim.current_animation_position / maxf(.001, anim.current_animation_length)
		anim.speed_scale = 1
		anim.play(clip, .23 if clip in LOOP_CLIPS else .085)
		if phase >= 0.0:
			anim.seek(anim.get_animation(clip).length * phase, false)

func start_reload() -> void:
	reloading = true
	# The last shot can start a full-body fire clip just before reloading.
	# Let locomotion take over while the reload pose uses its upper-body tracks.
	fire_lock = 0.0

func animate_fire() -> void:
	if rotor_bone >= 0 and alive():
		rotor_hold = .17
	if hit_lock <= 0.0 and alive():
		fire_lock = .27
		play(&"fire", true)

func impact(direction := Vector3.ZERO, point := Vector3.INF, joint := -1) -> void:
	if not alive():
		return
	var has_direction := not direction.is_zero_approx()
	var incoming := direction.normalized() if has_direction else -facing()
	var contact := point if point.is_finite() else joint_world(chest_joint)
	health -= 1
	if not alive():
		eliminated.emit(global_position)
		var momentum := velocity
		remove_from_group(LIVE_BODY_GROUP)
		collision_layer = 0
		collision_mask = 0
		PhysicsServer3D.body_set_space(get_rid(),RID())
		velocity = Vector3.ZERO
		if surfaces != null:
			surfaces.collision_layer = 0
		if hurt_body != null:
			hurt_body.collision_layer = 0
			PhysicsServer3D.body_set_space(hurt_body.get_rid(),RID())
		anim.pause()
		ragdoll = ActorRagdoll.new()
		ragdoll.name = "DirectionalRagdoll"
		add_child(ragdoll)
		ragdoll.pose_settled.connect(freeze_corpse, CONNECT_DEFERRED)
		ragdoll.start(skeleton, momentum, incoming if has_direction else incoming*.14, contact, joint)
	else:
		hit_lock = .21
		fire_lock = 0.0
		hit_push = incoming
		var lateral := incoming.dot(global_basis.x)
		var off_center := clampf((contact-joint_world(chest_joint)).dot(global_basis.x)*1.3,-.22,.22)
		var high := clampf((contact-joint_world(chest_joint)).y,-.28,.37)
		hit_tilt = (aim_disturbance()*.37 + Vector2(-lateral*.42 - off_center*.34, .36+high*.15-incoming.y*.10)).limit_length(.68)
		hit_age = 0.0
