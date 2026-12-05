class_name ActorRagdoll
extends Node3D
## Builds a physical rig at the final animated pose; never plays a fall clip.

# bone, endpoint bone (empty for a sphere), radius, mass, swing limit, twist limit
const LINKS := [
	["hips", "", .161, 3.2, 0.0, 0.0],
	["chest", "neck", .169, 4.0, .47, .35],
	["head", "", .172, 1.65, .66, .55],
	["thigh.L", "shin.L", .100, 1.30, 1.04, .48],
	["shin.L", "foot.L", .065, .75, 1.10, .24],
	["foot.L", "", .073, .38, .61, .35],
	["thigh.R", "shin.R", .100, 1.30, 1.04, .48],
	["shin.R", "foot.R", .065, .75, 1.10, .24],
	["foot.R", "", .073, .38, .61, .35],
	["arm.L", "elbow.L", .072, .75, 1.22, .60],
	["elbow.L", "hand.L", .052, .53, 1.02, .30],
	["hand.L", "", .054, .24, .56, .42],
	["arm.R", "elbow.R", .072, .75, 1.22, .60],
	["elbow.R", "hand.R", .052, .53, 1.02, .30],
	["hand.R", "", .054, .24, .56, .42],
]
const CORPSE_LAYER := 128
const MAX_FALL_SECONDS := 3.0
signal pose_settled

class Link:
	var bone: int
	var body: RigidBody3D
	var joint_to_center: Vector3
	var scale := Vector3.ONE

var skeleton: Skeleton3D
var links: Array[Link] = []
var by_bone := {}
var joints: Array[ConeTwistJoint3D] = []
var applied_joint := -1
var still_frames := 0
var fall_age := 0.0
var settled := false

func start(rig: Skeleton3D, momentum: Vector3, direction: Vector3, point: Vector3, struck: int) -> void:
	skeleton = rig
	skeleton.force_update_all_bone_transforms()
	var captured: Array[Transform3D] = []
	for index in skeleton.get_bone_count():
		captured.append(skeleton.get_bone_global_pose(index))
	# Keep nonphysical joints (ears, gear, and aim) in the pose seen at impact.
	skeleton.clear_bones_global_pose_override()
	for index in captured.size():
		var ancestor := skeleton.get_bone_parent(index)
		skeleton.set_bone_pose(index, captured[ancestor].affine_inverse()*captured[index] if ancestor >= 0 else captured[index])

	for spec: Array in LINKS:
		var bone := skeleton.find_bone(spec[0])
		var tail := skeleton.find_bone(spec[1]) if not spec[1].is_empty() else -1
		_make_link(spec, bone, tail, captured[bone])
	links.sort_custom(func(a: Link, b: Link) -> bool: return a.bone < b.bone)
	for spec: Array in LINKS:
		var index := skeleton.find_bone(spec[0])
		var parent := _linked_parent(index)
		if parent != null:
			_connect(parent, by_bone[index], captured[index], spec[4], spec[5])

	var hit := _impact_link(struck, point)
	applied_joint = hit.bone
	var launch := momentum.limit_length(3.4)*.80 + direction*1.03 + Vector3.UP*.17
	for link in links:
		link.body.linear_velocity = launch
	# An off-center hit turns just the struck link first; the joints carry it
	# through the rest of the body instead of rotating the whole mesh as a block.
	var at := (point-hit.body.global_position).limit_length(.24)
	hit.body.apply_impulse(direction*minf(6.2,hit.body.mass*2.9), at)
	set_physics_process(true)

func _make_link(spec: Array, bone: int, tail: int, pose: Transform3D) -> void:
	var link := Link.new()
	link.bone = bone
	var unscaled := skeleton.global_transform * pose
	link.scale = pose.basis.get_scale()
	var rig_scale := skeleton.global_basis.get_scale().y
	var basis := unscaled.basis.orthonormalized()
	var rest := skeleton.get_bone_global_rest(bone)
	var segment := Vector3.ZERO
	if tail >= 0:
		segment = (rest.affine_inverse()*skeleton.get_bone_global_rest(tail).origin)*rig_scale
	var local_center := segment*.49
	if String(spec[0]) == "head":
		# Include the skull above its pivot; the ears stay attached as visual joints.
		local_center = rest.basis.inverse()*Vector3(0,.112,-.024)*rig_scale
	elif String(spec[0]).begins_with("foot"):
		local_center = rest.basis.inverse()*Vector3(0,-.025,-.047)*rig_scale
	link.joint_to_center = local_center
	var rb := RigidBody3D.new()
	rb.name = "Physics_" + String(spec[0]).replace(".", "_")
	rb.collision_layer = CORPSE_LAYER
	rb.collision_mask = 1 | 8
	rb.mass = spec[3]
	rb.linear_damp = .25
	rb.angular_damp = 1.40
	rb.continuous_cd = true
	var material := PhysicsMaterial.new()
	material.friction = .87
	material.bounce = .025
	rb.physics_material_override = material
	var fixture := CollisionShape3D.new()
	var radius: float = spec[2]*rig_scale
	if segment.length_squared() > .0001:
		var capsule := CapsuleShape3D.new()
		capsule.radius = radius
		capsule.height = maxf(radius*2.0, segment.length()+radius*.75)
		fixture.shape = capsule
		fixture.quaternion = Quaternion(Vector3.UP, segment.normalized())
	else:
		var sphere := SphereShape3D.new()
		sphere.radius = radius
		fixture.shape = sphere
	rb.add_child(fixture)
	add_child(rb)
	rb.top_level = true
	rb.global_transform = Transform3D(basis, unscaled.origin + basis*local_center)
	link.body = rb
	links.append(link)
	by_bone[bone] = link

func _linked_parent(index: int) -> Link:
	var parent := skeleton.get_bone_parent(index)
	while parent >= 0 and not by_bone.has(parent):
		parent = skeleton.get_bone_parent(parent)
	return by_bone.get(parent) as Link

func _connect(parent: Link, child: Link, pose: Transform3D, swing: float, twist: float) -> void:
	var joint := ConeTwistJoint3D.new()
	joint.swing_span = swing
	joint.twist_span = twist
	joint.bias = .26
	joint.relaxation = 1.0
	var world := skeleton.global_transform*pose
	add_child(joint)
	joint.global_transform = world.orthonormalized()
	joint.node_a = joint.get_path_to(parent.body)
	joint.node_b = joint.get_path_to(child.body)
	joints.append(joint)

func _impact_link(struck: int, point: Vector3) -> Link:
	if by_bone.has(struck):
		return by_bone[struck]
	if struck >= 0:
		var parent := _linked_parent(struck)
		if parent != null:
			return parent
	var best: Link = links[0]
	var distance := INF
	for link in links:
		var d := link.body.global_position.distance_squared_to(point)
		if d < distance:
			best = link
			distance = d
	return best

func _physics_process(delta: float) -> void:
	if settled:
		return
	fall_age += delta
	var local := skeleton.global_transform.affine_inverse()
	var sleeping := true
	for link in links:
		var rig_pose := link.body.global_transform
		rig_pose.origin -= rig_pose.basis*link.joint_to_center
		rig_pose = local*rig_pose
		rig_pose.basis = rig_pose.basis.orthonormalized().scaled_local(link.scale)
		skeleton.set_bone_global_pose(link.bone, rig_pose)
		sleeping = sleeping and link.body.sleeping
	skeleton.force_update_all_bone_transforms()
	still_frames = still_frames+1 if sleeping else 0
	if still_frames >= 3 or fall_age >= MAX_FALL_SECONDS:
		settle()

func settle() -> void:
	if settled:
		return
	settled = true
	set_physics_process(false)
	# The skeleton already contains the final world pose. Keep that picture,
	# and remove every body/constraint instead of leaving sleeping physics.
	for joint in joints:
		joint.queue_free()
	for link in links:
		link.body.collision_layer = 0
		link.body.collision_mask = 0
		PhysicsServer3D.body_set_space(link.body.get_rid(),RID())
		link.body.queue_free()
	joints.clear()
	links.clear()
	by_bone.clear()
	pose_settled.emit()
