class_name WeaponArms
extends RefCounted
## Keep the shoulder sockets attached to the chest while both hands follow
## the aiming branch. All transforms here are in skeleton space.

class Arm:
	var shoulder: int
	var elbow: int
	var hand: int
	var socket: Vector3
	var grip: Vector3
	var grip_offset := Vector3.ZERO
	var upper_length: float
	var lower_length: float

var skeleton: Skeleton3D
var chest: int
var aim: int
var arms: Array[Arm] = []
var grip_pivot := Vector3.ZERO
var animated := {}

func _init(rig: Skeleton3D, chest_joint: int, aim_joint: int) -> void:
	skeleton = rig
	chest = chest_joint
	aim = aim_joint
	assert(rig.get_bone_parent(aim) == chest)
	var to_chest := rig.get_bone_global_rest(chest).affine_inverse()
	var to_aim := rig.get_bone_global_rest(aim).affine_inverse()
	for side in [".R",".L"]:
		var arm := Arm.new()
		arm.shoulder = rig.find_bone("arm"+side)
		arm.elbow = rig.find_bone("elbow"+side)
		arm.hand = rig.find_bone("hand"+side)
		assert(arm.shoulder >= 0 and arm.elbow >= 0 and arm.hand >= 0)
		assert(rig.get_bone_parent(arm.shoulder) == aim and rig.get_bone_parent(arm.elbow) == arm.shoulder
			and rig.get_bone_parent(arm.hand) == arm.elbow)
		var shoulder := rig.get_bone_global_rest(arm.shoulder).origin
		var elbow := rig.get_bone_global_rest(arm.elbow).origin
		var hand := rig.get_bone_global_rest(arm.hand).origin
		arm.socket = to_chest*shoulder
		arm.grip = to_aim*hand
		arm.upper_length = shoulder.distance_to(elbow)
		arm.lower_length = elbow.distance_to(hand)
		arms.append(arm)
	grip_pivot = arms[0].grip.lerp(arms[1].grip,.20)

func aimed_pose(base: Transform3D, neutral: Vector3, direction: Vector3, shove: float) -> Transform3D:
	var pose := base
	pose.basis = Basis(Quaternion(neutral, direction))*base.basis
	# Rotate near the firing hand. This keeps a low stance from lifting its
	# hands to standing height just to point along a shallow ray.
	pose.origin += ((base.basis*grip_pivot)-(pose.basis*grip_pivot))*.73 - direction*shove
	var torso := skeleton.get_bone_global_pose_no_override(chest)
	# Move the intact grip assembly if a large pitch/yaw would overextend an arm.
	for iteration in 3:
		for arm in arms:
			var socket := torso*arm.socket
			var reach := arm.upper_length+arm.lower_length-.012
			var from_shoulder := pose*arm.grip-socket
			if from_shoulder.length_squared() > reach*reach:
				pose.origin += from_shoulder.limit_length(reach)-from_shoulder
	return pose

func restore() -> void:
	for joint: int in animated:
		skeleton.set_bone_pose(joint,animated[joint])
	animated.clear()

func apply(pose: Transform3D, animated_arms := false, compact := false) -> void:
	var torso := skeleton.get_bone_global_pose(chest)
	var relative_aim := pose*skeleton.get_bone_global_pose(aim).affine_inverse()
	animated[aim] = skeleton.get_bone_pose(aim)
	for arm in arms:
		for joint in [arm.shoulder,arm.elbow,arm.hand]:
			animated[joint] = skeleton.get_bone_pose(joint)
		var shoulder := torso*skeleton.get_bone_pose(aim)*skeleton.get_bone_pose(arm.shoulder)
		var elbow := shoulder*skeleton.get_bone_pose(arm.elbow)
		var hand := elbow*skeleton.get_bone_pose(arm.hand)
		var elbow_hint := elbow.origin if animated_arms else (relative_aim*elbow).origin
		var rest_forearm := hand.origin-elbow.origin
		if not animated_arms:
			hand = relative_aim*hand
			hand.origin += pose.basis*arm.grip_offset
		var socket := torso*arm.socket
		if compact:
			var outward := signf(socket.x-torso.origin.x)
			elbow_hint = socket + Vector3(.11*outward,-.28,.21)
		var delta := hand.origin-socket
		var length := clampf(delta.length(), absf(arm.upper_length-arm.lower_length)+.002,
			arm.upper_length+arm.lower_length-.002)
		var axis := delta.normalized()
		if axis.is_zero_approx():
			axis = (elbow.origin-shoulder.origin).normalized()
		var bend := (elbow_hint-socket).slide(axis).normalized()
		if bend.is_zero_approx():
			bend = Vector3.DOWN.slide(axis).normalized()
			if bend.is_zero_approx():
				bend = Vector3.RIGHT
		var a := arm.upper_length
		var b := arm.lower_length
		var along := (a*a+length*length-b*b)/(2.0*length)
		var upper := axis*along+bend*sqrt(maxf(0.,a*a-along*along))
		var lower := axis*length-upper
		var upper_arm := Basis(Quaternion((elbow.origin-shoulder.origin).normalized(),upper.normalized()))*shoulder.basis
		var forearm := Basis(Quaternion(rest_forearm.normalized(),lower.normalized()))*elbow.basis
		var resolved_upper := Transform3D(upper_arm,socket)
		var resolved_lower := Transform3D(forearm,socket+upper)
		hand.origin = socket+axis*length
		skeleton.set_bone_pose(arm.shoulder, pose.affine_inverse()*resolved_upper)
		skeleton.set_bone_pose(arm.elbow, resolved_upper.affine_inverse()*resolved_lower)
		skeleton.set_bone_pose(arm.hand, resolved_lower.affine_inverse()*hand)
	skeleton.set_bone_pose(aim,torso.affine_inverse()*pose)
