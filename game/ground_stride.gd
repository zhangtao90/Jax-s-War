class_name GroundStride
extends RefCounted
## Distance-driven two-bone foot planting. The imported clips still drive the
## upper body, pelvic motion and poses in the inspection viewer.

# Step length (one footfall to the next), fraction of a cycle on the ground,
# swing height, and peak toe pitch. A run at 4.55 m/s keeps the 0.5 s film cycle.
const PROFILES := {
	&"walk": Vector4(.60, .56, .10, .25),
	&"crouch_walk": Vector4(.38, .67, .072, .16),
	&"run": Vector4(1.1375, .29, .18, .40),
	&"strafe": Vector4(.51, .56, .091, .23),
}
const MIN_SPEED := .045

class Leg:
	var thigh: int
	var shin: int
	var foot: int
	var rest: Transform3D
	var planted := false
	var valid := false
	var anchor := Vector3.ZERO
	var anchor_yaw := 0.0
	var last_target := Vector3.ZERO
	var last_yaw := 0.0
	var settle_from := Vector3.ZERO
	var settle := 1.0
	var swinging := false
	var swing_from := Vector3.ZERO
	var swing_start := 0.0
	var swing_yaw := 0.0
	var landing := Vector3.ZERO

var phase := 0.0
var step_length := .60
var strength := 0.0
var support_share := .56
var lift := .10
var pitch := .25
var legs: Array[Leg] = []
var bones: Skeleton3D
var pelvis: int
var saved_pelvis := Vector3.ZERO
var saved_rotations: Array[Quaternion] = []
var restore_pending := false
var is_guard := false
var ankle_height := .105
var stopped := false
var travel_axis := Vector3.ZERO
var made_contact := false
var contact_position := Vector3.ZERO
var last_root := Vector3.ZERO
var foot_clearance := PhysicsShapeQueryParameters3D.new()

func _init(skeleton: Skeleton3D, guard: bool) -> void:
	bones = skeleton
	is_guard = guard
	ankle_height = .121 if guard else .105
	var shoe := CapsuleShape3D.new()
	shoe.radius = .057 if guard else .082
	shoe.height = .146 if guard else .319
	foot_clearance.shape = shoe
	foot_clearance.collision_mask = MeshTargets.MOVEMENT
	foot_clearance.margin = .003
	pelvis = bones.find_bone("hips")
	for side in ["R", "L"]:
		var leg := Leg.new()
		leg.thigh = bones.find_bone("thigh." + side)
		leg.shin = bones.find_bone("shin." + side)
		leg.foot = bones.find_bone("foot." + side)
		assert(leg.thigh >= 0 and leg.shin >= 0 and leg.foot >= 0)
		leg.rest = bones.get_bone_global_rest(leg.foot)
		assert(pelvis >= 0)
		legs.append(leg)

func advance(travel: Vector3, clip: StringName, delta: float) -> float:
	var profile: Vector4 = PROFILES[clip]
	if is_guard:
		profile.x *= .90
	# Preserve the stride phase and ease the cadence when changing gaits.
	step_length = move_toward(step_length, profile.x, 2.85*delta)
	support_share = move_toward(support_share, profile.y, .94*delta)
	lift = move_toward(lift, profile.z, .55*delta)
	pitch = move_toward(pitch, profile.w, 1.30*delta)
	var travelled := travel.length()
	# Distance is post-collision, so blocked input can't advance the feet.
	if travelled < MIN_SPEED * delta:
		return 0.0
	travel_axis = travel.normalized()
	var cycles := travelled / (2.0*step_length)
	phase = fposmod(phase + cycles, 1.0)
	return cycles

func restore_animation() -> void:
	if not restore_pending:
		return
	bones.set_bone_pose_position(pelvis, saved_pelvis)
	var index := 0
	for leg in legs:
		for bone in [leg.thigh, leg.shin, leg.foot]:
			bones.set_bone_pose_rotation(bone, saved_rotations[index])
			index += 1
	restore_pending = false

func reset() -> void:
	for leg in legs:
		leg.valid = false
		leg.planted = false
		leg.swinging = false
		leg.settle = 1.0
	strength = 0.0
	stopped = false
	made_contact = false

func solve(body: CharacterBody3D, travel: Vector3, delta: float, crouch := 0.0) -> void:
	made_contact = false
	if not body.is_on_floor():
		reset()
		return
	if strength > 0.0 and last_root.distance_squared_to(body.global_position) > .28:
		reset()
	last_root = body.global_position
	var walking := travel.length() >= MIN_SPEED * delta
	if walking:
		strength = move_toward(strength, 1.0, delta*9.0)
	elif strength == 0.0 and crouch == 0.0:
		return
	var yaw := body.global_rotation.y
	var right := body.global_basis.x.normalized()
	var forward := -body.global_basis.z.normalized()
	var ground_height := _on_floor(body, body.global_position).y
	var was_stopped := stopped
	stopped = not walking
	var to_local := bones.global_transform.affine_inverse()
	var targets: Array[Vector3] = []
	var yaws: Array[float] = []
	var angles: Array[float] = []
	var contact_leg := -1
	foot_clearance.exclude = [body.get_rid()]
	for i in legs.size():
		var leg := legs[i]
		var baseline := bones.to_global(leg.rest.origin)
		baseline.y = ground_height
		# Shorten the sideways reach near crossover without moving the foot
		# after touchdown.
		var axis := travel_axis
		var opposite := -1.0 if i == 0 else 1.0
		var inward := absf(axis.dot(right))
		baseline += right * (-opposite*.078*inward)
		var p := fposmod(phase + i*.5, 1.0)
		var in_stance := p < support_share
		var ground := baseline
		var foot_yaw := yaw
		var foot_pitch := 0.0
		if walking:
			leg.settle = 1.0
			if not leg.valid:
				# Begin at this phase without a fictitious footfall.
				leg.anchor = _on_floor(body, baseline + axis*(support_share-2.0*minf(p,support_share))*step_length)
				leg.anchor_yaw = yaw
				leg.last_target = leg.anchor
				leg.last_yaw = yaw
				leg.valid = true
			elif in_stance and not leg.planted:
				var predicted := baseline + axis*(support_share-2.0*p)*step_length
				if leg.swinging:
					predicted = leg.landing.move_toward(predicted,.058)
				leg.anchor = _on_floor(body, predicted)
				leg.anchor_yaw = yaw
				made_contact = true
				contact_leg = i
				contact_position = leg.anchor - Vector3.UP*ankle_height
			if in_stance:
				ground = leg.anchor
				foot_yaw = leg.anchor_yaw
				leg.swinging = false
			else:
				var swing := (p-support_share)/(1.0-support_share)
				# Predict the next landing by remaining distance, so acceleration
				# and slow input don't skew the stride.
				var ahead := (2.0*(1.0-p)+support_share)*step_length
				var predicted := baseline + axis*ahead
				if not leg.swinging:
					leg.swinging = true
					leg.swing_from = leg.last_target
					leg.swing_yaw = leg.last_yaw
					leg.swing_start = minf(.70,swing) if was_stopped else 0.0
					leg.landing = predicted
				else:
					# A quick direction change steers a foot in the air, but
					# must not teleport it across the body.
					leg.landing = leg.landing.move_toward(predicted, delta*3.1)
				var arc := clampf((swing-leg.swing_start)/(1.0-leg.swing_start),0.,1.)
				var t := smoothstep(0.0, 1.0, arc)
				ground = leg.swing_from.lerp(leg.landing, t)
				ground.y += lift*sin(PI*arc)
				foot_yaw = lerp_angle(leg.swing_yaw, yaw, t)
				foot_pitch = -pitch*sin(TAU*arc)*sin(PI*arc)
			leg.planted = in_stance
		else:
			# Finish a swing when releasing input, while keeping the support
			# foot where it landed. Keep the settled stance through idle.
			if not was_stopped and not leg.planted:
				leg.settle_from = leg.last_target
				leg.settle = 0.0
				leg.swinging = false
			if leg.settle < 1.0:
				leg.settle = minf(1.0, leg.settle + delta*6.5)
				var t := smoothstep(0.0, 1.0, leg.settle)
				ground = leg.settle_from.lerp(baseline, t) + Vector3.UP*.036*sin(PI*leg.settle)
				if leg.settle >= 1.0:
					leg.anchor = _on_floor(body, ground)
					leg.anchor_yaw = yaw
					leg.planted = true
			elif leg.valid:
				ground = leg.anchor
				foot_yaw = leg.anchor_yaw
		# When turning in place a badly twisted foot pivots about its contact
		# point, rather than dragging across the floor.
		if absf(angle_difference(yaw, foot_yaw)) > .82:
			foot_yaw = rotate_toward(foot_yaw, yaw, delta*6.0)
			leg.anchor_yaw = foot_yaw
		ground = _clear_foot(body, ground, foot_yaw)
		if leg.valid and leg.planted and leg.settle >= 1.0:
			leg.anchor = ground
		if made_contact and i == contact_leg:
			contact_position = ground - Vector3.UP*ankle_height
		leg.last_target = ground
		leg.last_yaw = foot_yaw
		var base := bones.to_global(bones.get_bone_global_pose(leg.foot).origin)
		var blend := maxf(strength, crouch)
		targets.append(to_local * base.lerp(ground, blend))
		yaws.append(lerp_angle(yaw, foot_yaw, blend))
		angles.append(foot_pitch*blend)

	saved_pelvis = bones.get_bone_pose_position(pelvis)
	saved_rotations.clear()
	for leg in legs:
		for bone in [leg.thigh, leg.shin, leg.foot]:
			saved_rotations.append(bones.get_bone_pose_rotation(bone))
	restore_pending = true
	# Lower the animated pelvis only as much as needed for reachable contacts.
	# Short hind legs cannot sustain long steps by playback speed alone.
	var up := (to_local.basis*Vector3.UP).normalized()
	var drop := 0.0
	for i in legs.size():
		var leg := legs[i]
		var hip := bones.get_bone_global_pose(leg.thigh).origin
		var knee := bones.get_bone_global_pose(leg.shin).origin
		var foot := bones.get_bone_global_pose(leg.foot).origin
		var reach := (hip.distance_to(knee)+knee.distance_to(foot))*.981
		var offset := hip-targets[i]
		var h := offset.dot(up)
		var max_h := sqrt(maxf(.057, reach*reach - offset.slide(up).length_squared()))
		drop = maxf(drop, h-max_h)
	if drop > .0:
		var parent := bones.get_bone_global_pose(bones.get_bone_parent(pelvis))
		bones.set_bone_pose_position(pelvis, saved_pelvis - parent.basis.inverse()*up*minf(drop,.168))

	var pole := (to_local.basis * forward).normalized()
	for i in legs.size():
		var heading := Basis(Vector3.UP, yaws[i])
		var ankle := (to_local.basis * heading * Basis(Vector3.RIGHT, angles[i])).orthonormalized() * legs[i].rest.basis
		_solve_leg(legs[i], targets[i], pole, ankle)

func _clear_foot(body: CharacterBody3D, ankle: Vector3, yaw: float) -> Vector3:
	# Sweep a rounded approximation of the actual paw, not just the ankle
	# pivot. This clips the swing and the toe at walls without widening every
	# walkway to the length of an extended step.
	var heading := Basis(Vector3.UP,yaw)
	var offset := -heading.z*(.043 if is_guard else .125)
	var foot := ankle+offset
	var start := Vector3(body.global_position.x,foot.y,body.global_position.z)
	foot_clearance.transform = Transform3D(heading*Basis(Vector3.RIGHT,PI*.5),start)
	foot_clearance.motion = foot-start
	if foot_clearance.motion.length_squared() < .000001:
		return ankle
	var stamp := Time.get_ticks_usec() if GuardProfile.active else 0
	var fractions := body.get_world_3d().direct_space_state.cast_motion(foot_clearance)
	if GuardProfile.active:
		GuardProfile.add_time(GuardProfile.FOOT_SWEEP,stamp)
		GuardProfile.values[GuardProfile.FOOT_SWEEPS] += 1
	if fractions.size() == 2 and fractions[0] < 1.0:
		return start+foot_clearance.motion*fractions[0]-offset
	return ankle

func _on_floor(body: CharacterBody3D, at: Vector3) -> Vector3:
	var y := body.global_position.y
	var from := Vector3(at.x, y+.28, at.z)
	var to := Vector3(at.x, y-.23, at.z)
	var query := PhysicsRayQueryParameters3D.create(from, to, MeshTargets.STRUCTURE)
	var stamp := Time.get_ticks_usec() if GuardProfile.active else 0
	var hit := body.get_world_3d().direct_space_state.intersect_ray(query)
	if GuardProfile.active:
		GuardProfile.add_time(GuardProfile.FOOT_RAY,stamp)
		GuardProfile.values[GuardProfile.FLOOR_RAYS] += 1
	var floor_y := y
	if not hit.is_empty():
		var normal: Vector3 = hit["normal"]
		if normal.dot(Vector3.UP) >= cos(body.floor_max_angle):
			floor_y = hit["position"].y
	return Vector3(at.x, floor_y+ankle_height, at.z)

func _solve_leg(leg: Leg, target: Vector3, pole: Vector3, ankle: Basis) -> void:
	var hip := bones.get_bone_global_pose(leg.thigh)
	var knee := bones.get_bone_global_pose(leg.shin)
	var foot := bones.get_bone_global_pose(leg.foot)
	var ab := knee.origin-hip.origin
	var bc := foot.origin-knee.origin
	var a := ab.length()
	var b := bc.length()
	var line := target-hip.origin
	var axis := line.normalized()
	if axis.is_zero_approx():
		return
	var length := clampf(line.length(), absf(a-b)+.002, a+b-.002)
	var offset := (a*a + length*length - b*b)/(2*length)
	var bend := pole.slide(axis).normalized()
	var knee_goal := axis*offset + bend*sqrt(maxf(0.0, a*a-offset*offset))
	var thigh_basis := Basis(Quaternion(ab.normalized(), knee_goal.normalized())) * hip.basis
	var shin_basis := Basis(Quaternion(bc.normalized(), (axis*length-knee_goal).normalized())) * knee.basis
	var parent := bones.get_bone_global_pose(bones.get_bone_parent(leg.thigh)).basis
	bones.set_bone_pose_rotation(leg.thigh, (parent.inverse()*thigh_basis).get_rotation_quaternion())
	bones.set_bone_pose_rotation(leg.shin, (thigh_basis.inverse()*shin_basis).get_rotation_quaternion())
	bones.set_bone_pose_rotation(leg.foot, (shin_basis.inverse()*ankle).get_rotation_quaternion())
