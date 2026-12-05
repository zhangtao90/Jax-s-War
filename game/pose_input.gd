class_name PoseInput
extends RefCounted
## Shared pose convention: right aim's local -Z points forward.
## World up is the arena normal, so a tipped left hand cannot add vertical lift.

static func ground_direction(stick: Vector2, left_pose: Basis, up := Vector3.UP) -> Vector3:
	var rotation_basis := left_pose.orthonormalized()
	var forward := (-rotation_basis.z).slide(up)
	if forward.length_squared() < 0.0004:
		forward = up.cross(rotation_basis.x.slide(up))
	forward = forward.normalized()
	var right := forward.cross(up).normalized()
	return (right * stick.x - forward * stick.y).limit_length()

static func aim_direction(right_aim_pose: Basis) -> Vector3:
	return -right_aim_pose.orthonormalized().z

static func facing_yaw(forward: Vector3) -> float:
	return atan2(-forward.x, -forward.z)
