extends "res://game/presentation_actor.gd"
## Use the supplied Tripo skin only for the menu and mission results.
## Keep native arm lengths; relaxed arms and a right-hand rifle pointing down.

const MODEL_PATH := "res://assets/actors/scout_high.glb"
const RIFLE_PATH := "res://assets/actors/presentation_m4a1.glb"
const BODY_SCALE := 1.625
const RIFLE_SCALE := .96
const RIGHT_GRIP := Vector3(.289,.121,.0155)
# Native R_Hand is the wrist. Measured centre of the glove in its bone space.
const RIGHT_PALM_LOCAL := Vector3(.003803,.050616,.002069)
const BARREL_DIRECTION := Vector3(.21,-1.,.05)
const REFERENCE_VIEW_YAW := deg_to_rad(30.)
const HIP_SHIFT := Vector3(.039,-.013,-.010)
const RIGHT_FOOT_OFFSET := Vector3(-.016,0,-.040)
const LEFT_FOOT_OFFSET := Vector3(-.039,0,-.095)
const BONES := {
	"root":"Root", "hips":"Hip", "chest":"Spine02", "neck":"NeckTwist01", "head":"Head",
	"arm.R":"R_Upperarm", "elbow.R":"R_Forearm", "hand.R":"R_Hand",
	"arm.L":"L_Upperarm", "elbow.L":"L_Forearm", "hand.L":"L_Hand",
	"thigh.R":"R_Thigh", "shin.R":"R_Calf", "foot.R":"R_Foot",
	"thigh.L":"L_Thigh", "shin.L":"L_Calf", "foot.L":"L_Foot",
}
var rifle: Node3D
var rifle_rest := Transform3D.IDENTITY
var right_hand_rest := Transform3D.IDENTITY
var rest_poses: Array[Transform3D] = []
var foot_rest: Dictionary[String,Transform3D] = {}

func _ready() -> void:
	armed = true
	var model := (load(MODEL_PATH) as PackedScene).instantiate() as Node3D
	# Tripo's native character faces +X and stands one unit tall.
	model.rotation.y = PI*.5
	model.scale = Vector3.ONE*BODY_SCALE
	add_child(model)
	skeleton = model.find_child("Skeleton3D",true,false) as Skeleton3D
	assert(skeleton!=null)
	for simulator in model.find_children("*","PhysicalBoneSimulator3D",true,false):
		simulator.queue_free()
	for bone in BONES:
		assert(bone_index(bone)>=0,"Missing high scout joint "+bone)
	for i in skeleton.get_bone_count():
		rest_poses.append(skeleton.get_bone_rest(i))
	skeleton.reset_bone_poses()
	for side in [".R",".L"]:
		foot_rest[side] = rig_to_actor()*skeleton.get_bone_global_rest(bone_index("foot"+side))
	rifle = (load(RIFLE_PATH) as PackedScene).instantiate() as Node3D
	rifle.name = "PresentationM4A1"
	add_child(rifle)
	base_y = position.y
	standing_pose(true,0.)
	relax_arms(0.)
	right_hand_rest = rig_to_actor()*skeleton.get_bone_global_pose(bone_index("hand.R"))
	# Source +X is the barrel, +Y the rail. Point the barrel down and let the
	# receiver sit outside the right leg, keeping it clear of the mesh.
	var forward := BARREL_DIRECTION.normalized()
	var top := Vector3.RIGHT.slide(forward).normalized()
	var orientation := Basis(forward,top,forward.cross(top))
	rifle_rest.basis = orientation.scaled(Vector3.ONE*RIFLE_SCALE)
	rifle_rest.origin = right_hand_rest*RIGHT_PALM_LOCAL-rifle_rest.basis*RIGHT_GRIP
	perform(true,0.)

func bone_index(bone: String) -> int:
	return skeleton.find_bone(BONES.get(bone,bone))

static func reference_yaw(to_viewer: Vector3) -> float:
	# The reference shows the right shoulder, with the nose toward screen right.
	return PoseInput.facing_yaw(to_viewer)+REFERENCE_VIEW_YAW

func rig_to_actor() -> Transform3D:
	return global_transform.affine_inverse()*skeleton.global_transform

func rig_axis(axis: Vector3) -> Vector3:
	return (skeleton.global_basis.inverse()*global_basis*axis).normalized()

func rest_forward() -> Vector3:
	return rig_axis(Vector3.FORWARD)

func tilt(bone: String, axis: Vector3, amount: float) -> void:
	super.tilt(bone,rig_axis(axis),amount)

func standing_pose(win: bool, time: float) -> void:
	skeleton.reset_bone_poses()
	position.y = base_y
	reference_stance()
	var breath := sin(time*1.85)
	var shift := sin(time*1.03)
	tilt("chest",Vector3.FORWARD,.075+(.018*shift if win else .035*sin(time)))
	tilt("chest",Vector3.RIGHT,.018*breath if win else -.18)
	tilt("head",Vector3.RIGHT,-.014*breath if win else -.38-.04*sin(time*1.7))
	tilt("head",Vector3.UP,-.18+(.034*shift if win else 0.))

func right_palm_world() -> Vector3:
	return skeleton.to_global(skeleton.get_bone_global_pose(bone_index("hand.R"))*RIGHT_PALM_LOCAL)

func reference_stance() -> void:
	# Shift the weight over the right leg and turn the other foot out, keeping
	# both soles at their original height.
	var hip := bone_index("hips")
	var hip_pose := skeleton.get_bone_global_pose(hip)
	hip_pose.origin += rig_to_actor().basis.inverse()*HIP_SHIFT
	var hip_parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(hip))
	skeleton.set_bone_pose(hip,hip_parent.affine_inverse()*hip_pose)
	tilt("hips",Vector3.UP,.045)
	tilt("hips",Vector3.BACK,.14)
	for side in [".R",".L"]:
		var foot_at := foot_rest[side].origin
		foot_at += RIGHT_FOOT_OFFSET if side==".R" else LEFT_FOOT_OFFSET
		var target := rig_to_actor().affine_inverse()*foot_at
		var thigh := joint("thigh"+side)
		var knee := joint("shin"+side)
		var ankle := joint("foot"+side)
		var a := thigh.distance_to(knee)
		var b := knee.distance_to(ankle)
		var offset := target-thigh
		var axis := offset.normalized()
		var distance := clampf(offset.length(),absf(a-b)+.0001,a+b-.0001)
		var hint := rig_axis(Vector3(.08 if side==".R" else -1.20,0,-1.))
		var bend := hint.slide(axis).normalized()
		var along := (a*a+distance*distance-b*b)/(2.*distance)
		var knee_at := thigh+axis*along+bend*sqrt(maxf(0.,a*a-along*along))
		point_joint("thigh"+side,"shin"+side,knee_at)
		point_joint("shin"+side,"foot"+side,thigh+axis*distance)
		# A yaw turn leaves each sole level; counter the leg IK's ankle rotation.
		var foot := bone_index("foot"+side)
		var pose := skeleton.get_bone_global_pose(foot)
		var yaw := -.41 if side==".R" else 1.03
		pose.basis = rig_to_actor().basis.inverse()*Basis(Vector3.UP,yaw)*foot_rest[side].basis
		var parent := skeleton.get_bone_global_pose(skeleton.get_bone_parent(foot))
		skeleton.set_bone_pose(foot,parent.affine_inverse()*pose)
	skeleton.force_update_all_bone_transforms()

func perform(win: bool, time: float) -> void:
	standing_pose(win,time)
	relax_arms(time)
	hold_rifle()

func menu_pose(time: float) -> void:
	standing_pose(true,time)
	var look_around := time>=5.15 and time<10.1
	if look_around:
		tilt("head",Vector3.UP,.20*sin((time-5.15)*1.75))
	if time>=2.9 and time<5.15:
		tilt("chest",Vector3.RIGHT,.07*sin((time-2.9)*PI/2.25))
		tilt("head",Vector3.RIGHT,-.12*sin((time-2.9)*PI/2.25))
	relax_arms(time)
	hold_rifle()

func relax_arms(time: float) -> void:
	var breath := sin(time*1.85)
	var shift := sin(time*1.03)
	for side in [".R",".L"]:
		var sign_x := 1. if side==".R" else -1.
		var spread := .50 if side==".R" else .28
		var upper := Vector3(sign_x*(spread+.009*shift),-1.,-.08+.010*breath)
		point_joint("arm"+side,"elbow"+side,joint("arm"+side)+rig_axis(upper))
		var lower := Vector3(sign_x*(.20 if side==".R" else .08),-1.,-.12+.012*shift)
		point_joint("elbow"+side,"hand"+side,joint("elbow"+side)+rig_axis(lower))
	skeleton.force_update_all_bone_transforms()

func hold_rifle() -> void:
	var hand_pose := rig_to_actor()*skeleton.get_bone_global_pose(bone_index("hand.R"))
	rifle.transform = hand_pose*right_hand_rest.affine_inverse()*rifle_rest
