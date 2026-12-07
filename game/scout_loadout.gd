extends RefCounted
## Original low-poly secondary weapons; only the scout's rifle faces are hidden.
static var body_meshes := {}
var actor: OutpostActor
var originals := {}
var attachment: Node3D
var pistol: Node3D
var grenade: Node3D
var rifle_muzzle: Vector3
var hand_grips: Array[Vector3] = []
var grip := Vector3.ZERO
var kind := Carbine.Kind.RIFLE
var pistol_magazine: MeshInstance3D
const MAGAZINE_REST := Vector3(0,-.105,.015)

func _init(owner_actor: OutpostActor) -> void:
	actor = owner_actor
	rifle_muzzle = actor.muzzle_from_aim
	for arm: WeaponArms.Arm in actor.weapon_arms.arms:
		hand_grips.append(arm.grip)
	grip = hand_grips[0]
	for node: MeshInstance3D in actor.skin_root.find_children("*", "MeshInstance3D", true, false):
		if node.skin == null:
			continue
		originals[node] = node.mesh
		if not body_meshes.has(node.mesh):
			body_meshes[node.mesh] = _without_rifle(node)
	attachment = Node3D.new()
	attachment.name = "SecondaryWeapons"
	actor.skeleton.add_child(attachment)
	pistol = Node3D.new()
	attachment.add_child(pistol)
	_box(pistol, Vector3(0,.055,-.09), Vector3(.072,.075,.23), Color("#28353b"))
	_box(pistol, Vector3(0,-.037,.015), Vector3(.067,.135,.075), Color("#252b28"))
	_box(pistol, Vector3(0,.102,-.165), Vector3(.019,.02,.028), Color("#bbc3bc"))
	_box(pistol, Vector3(0,-.012,-.07), Vector3(.065,.018,.06), Color("#101a20"))
	var magazine_mesh := BoxMesh.new()
	magazine_mesh.size = Vector3(.053,.065,.055)
	pistol_magazine = _part(pistol,magazine_mesh,MAGAZINE_REST,Color("#4a5557"))
	var suppressor := CylinderMesh.new()
	suppressor.top_radius = .028
	suppressor.bottom_radius = .028
	suppressor.height = .19
	suppressor.radial_segments = 8
	suppressor.rings = 1
	var tube := _part(pistol,suppressor,Vector3(0,.055,-.295),Color("#111d24"))
	tube.rotation.x = PI*.5
	grenade = grenade_model()
	attachment.add_child(grenade)
	pistol.position = grip
	grenade.position = grip
	select(Carbine.Kind.RIFLE)

func _without_rifle(node: MeshInstance3D) -> ArrayMesh:
	var source := node.mesh as ArrayMesh
	var hidden := {}
	for bind in node.skin.get_bind_count():
		var name := node.skin.get_bind_name(bind)
		if name.is_empty():
			name = actor.skeleton.get_bone_name(node.skin.get_bind_bone(bind))
		if name in [&"aim", &"magazine"]:
			hidden[bind] = true
	var result := ArrayMesh.new()
	for surface in source.get_surface_count():
		var arrays := source.surface_get_arrays(surface)
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var stride := 8 if source.surface_get_format(surface) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS else 4
		var kept := PackedInt32Array()
		for i in range(0,indices.size(),3):
			var weapon_face := true
			for corner in 3:
				var vertex := indices[i+corner]
				var weapon_vertex := false
				for slot in stride:
					if weights[vertex*stride+slot] > .999 and hidden.has(bones[vertex*stride+slot]):
						weapon_vertex = true
				weapon_face = weapon_face and weapon_vertex
			if not weapon_face:
				kept.append_array(indices.slice(i,i+3))
		if kept.is_empty():
			continue
		arrays[Mesh.ARRAY_INDEX] = kept
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		result.surface_set_material(result.get_surface_count()-1,source.surface_get_material(surface))
	return result

func select(selected: Carbine.Kind) -> void:
	kind = selected
	for node: MeshInstance3D in originals:
		node.mesh = originals[node] if kind == Carbine.Kind.RIFLE else body_meshes[originals[node]]
	pistol.visible = kind == Carbine.Kind.PISTOL
	grenade.visible = kind == Carbine.Kind.GRENADE
	actor.muzzle_from_aim = rifle_muzzle if kind == Carbine.Kind.RIFLE else \
		grip+Vector3(0,.055,-.39) if kind == Carbine.Kind.PISTOL else grip
	_support(Vector3.ZERO)
	pistol_magazine.position = MAGAZINE_REST

func _support(offset: Vector3) -> void:
	var left: WeaponArms.Arm = actor.weapon_arms.arms[1]
	left.grip = hand_grips[1] if kind == Carbine.Kind.RIFLE else grip+Vector3(.045,-.04,-.035)+offset
	left.grip_offset = left.grip-hand_grips[1]

func prepare_pose() -> void:
	if not actor.reloading:
		_support(Vector3.ZERO)
		pistol_magazine.position = MAGAZINE_REST

func reload_pose(progress: float) -> void:
	# A short downward magazine motion stays at the pistol grip instead of
	# following the rifle's distant magazine bone.
	var draw := sin(PI*clampf(progress,0.,1.))*.19
	_support(Vector3.DOWN*draw)
	pistol_magazine.position = MAGAZINE_REST+Vector3.DOWN*draw
	actor.carry_barrel(.30)

func sync(pose: Transform3D) -> void:
	attachment.transform = pose

static func grenade_model() -> Node3D:
	var result := Node3D.new()
	var body := SphereMesh.new()
	body.radius = .085
	body.height = .21
	body.radial_segments = 8
	body.rings = 3
	_part(result,body,Vector3.ZERO,Color("#526146"))
	_box(result,Vector3(0,.105,0),Vector3(.065,.045,.05),Color("#233137"))
	_box(result,Vector3(.058,.035,0),Vector3(.027,.15,.038),Color("#a6a799"))
	return result

static func _box(parent: Node3D, at: Vector3, size_: Vector3, color: Color) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size_
	_part(parent,mesh,at,color)

static func _part(parent: Node3D, mesh: Mesh, at: Vector3, color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = at
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = .75
	node.material_override = material
	parent.add_child(node)
	return node
