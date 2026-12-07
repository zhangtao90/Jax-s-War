extends Node3D
## Shared low-poly geometry helpers for the opening scenes.

static func material(color: Color, metallic := .15) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = metallic
	mat.roughness = .48
	return mat

func part(parent: Node3D, mesh: Mesh, at: Vector3, mat: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = at
	node.material_override = mat
	parent.add_child(node)
	return node

func box(parent: Node3D, at: Vector3, size_: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size_
	return part(parent,mesh,at,mat)

func strut(parent: Node3D, a: Vector3, b: Vector3, radius: float, mat: Material) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = a.distance_to(b)
	mesh.radial_segments = 6
	mesh.rings = 1
	var node := part(parent,mesh,(a+b)*.5,mat)
	node.quaternion = Quaternion(Vector3.UP,(b-a).normalized())
	return node
