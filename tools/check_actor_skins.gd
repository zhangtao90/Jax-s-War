extends SceneTree
## A GLB may retain animation tracks and skin weights while losing the
## mesh's Skeleton3D path in the import cache. Catch that before APK export.

const ACTORS := ["res://assets/actors/scout.glb", "res://assets/actors/patrol_visual.glb", "res://assets/actors/patrol_heavy_visual.glb"]
const REQUIRED_CLIPS := [&"walk", &"run", &"crouch_walk"]
const SCOUT_WEAPON_FACES := {&"aim": 452, &"magazine": 48}

func _initialize() -> void:
	verify.call_deferred()

func verify() -> void:
	var valid := true
	for path: String in ACTORS:
		var asset := load(path) as PackedScene
		if asset == null:
			printerr("SKIN FAIL ", path, " could not load imported model")
			valid = false
			continue
		var actor := asset.instantiate()
		var animator := actor.find_child("AnimationPlayer", true, false) as AnimationPlayer
		var meshes_checked := 0
		var paths_valid := true
		var weapon_faces := {&"aim": 0, &"magazine": 0}
		for child in actor.find_children("*", "MeshInstance3D", true, false):
			var mesh := child as MeshInstance3D
			if mesh.skin == null:
				continue
			meshes_checked += 1
			var skeleton := mesh.get_node_or_null(mesh.skeleton) as Skeleton3D if not mesh.skeleton.is_empty() else null
			if skeleton == null or not actor.is_ancestor_of(skeleton) or skeleton.get_bone_count() == 0 or mesh.skin.get_bind_count() == 0:
				printerr("SKIN FAIL ", path, " / ", mesh.name, " has no valid Skeleton3D binding. Reimport ", path, ".")
				paths_valid = false
			elif path == ACTORS[0]:
				paths_valid = count_weapon_faces(mesh, skeleton, weapon_faces) and paths_valid
		var clips_valid := animator != null
		for clip in REQUIRED_CLIPS:
			clips_valid = clips_valid and animator.has_animation(clip)
		if meshes_checked == 0 or not clips_valid:
			printerr("SKIN FAIL ", path, " has no skinned mesh or is missing locomotion clips")
		elif path == ACTORS[0] and weapon_faces != SCOUT_WEAPON_FACES:
			printerr("SKIN FAIL ", path, " weapon bindings=", weapon_faces, ", expected ", SCOUT_WEAPON_FACES)
			paths_valid = false
		elif paths_valid:
			print("SKIN PASS ", path, " bound_meshes=", meshes_checked,
				" clips=", animator.get_animation_list(),
				" weapon_faces=" + str(weapon_faces) if path == ACTORS[0] else "")
		valid = valid and meshes_checked > 0 and clips_valid and paths_valid
		actor.free()
	quit(0 if valid else 1)

func count_weapon_faces(mesh: MeshInstance3D, skeleton: Skeleton3D, counts: Dictionary) -> bool:
	var bind_to_joint := {}
	for bind in mesh.skin.get_bind_count():
		var joint := mesh.skin.get_bind_name(bind)
		var indexed := mesh.skin.get_bind_bone(bind)
		if joint.is_empty() and indexed >= 0 and indexed < skeleton.get_bone_count():
			joint = skeleton.get_bone_name(indexed)
		if counts.has(joint):
			bind_to_joint[bind] = joint
	for surface in mesh.mesh.get_surface_count():
		var arrays := mesh.mesh.surface_get_arrays(surface)
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var stride := 8 if mesh.mesh.surface_get_format(surface) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS else 4
		for offset in range(0, indices.size(), 3):
			var part: StringName = &""
			var rigid_corners := 0
			for corner in range(3):
				var start := indices[offset + corner] * stride
				for influence in range(stride):
					if weights[start + influence] <= .00001:
						continue
					var joint: StringName = bind_to_joint.get(bones[start + influence], &"")
					if joint.is_empty():
						continue
					if weights[start + influence] < .99999 or (not part.is_empty() and joint != part):
						printerr("SKIN FAIL Scout weapon has blended or mixed bone weights")
						return false
					part = joint
					rigid_corners += 1
			if rigid_corners == 3:
				counts[part] += 1
			elif rigid_corners != 0:
				printerr("SKIN FAIL Scout weapon shares a face with the character")
				return false
	return true
