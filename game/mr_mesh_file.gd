extends RefCounted
## PC file adapter. The placement solver only receives a Mesh, so a later
## live scan need not run this loader or copy anything to disk.

var error := ""

func read(path: String) -> Mesh:
	if not FileAccess.file_exists(path):
		error = "找不到文件：" + path
		return null
	match path.get_extension().to_lower():
		"obj":
			return _obj(path)
		"glb", "gltf":
			var document := GLTFDocument.new()
			var state := GLTFState.new()
			var result := document.append_from_file(path,state)
			if result != OK:
				error = "GLB / glTF 读取失败：" + error_string(result)
				return null
			var node := document.generate_scene(state)
			if node == null:
				error = "文件没有可用的三维节点。"
				return null
			var out := SurfaceTool.new()
			out.begin(Mesh.PRIMITIVE_TRIANGLES)
			if _append(node,Transform3D.IDENTITY,out) == 0:
				node.free()
				error = "文件没有三角面。"
				return null
			node.free()
			return out.commit()
	error = "请选择 OBJ、GLB 或 glTF 地形文件。"
	return null

func _append(root: Node, parent: Transform3D, out: SurfaceTool) -> int:
	var xf := parent
	if root is Node3D:
		xf = parent*root.transform
	var count := 0
	if root is MeshInstance3D and root.mesh != null:
		var faces: PackedVector3Array = root.mesh.get_faces()
		for v in faces:
			out.add_vertex(xf*v)
		count += faces.size()
	for child in root.get_children():
		count += _append(child,xf,out)
	return count

func _obj(path: String) -> Mesh:
	var src := FileAccess.open(path,FileAccess.READ)
	if src == null or src.get_length() > 64*1024*1024:
		error = "OBJ 不可读，或大于 64 MB。"
		return null
	var points := PackedVector3Array()
	var triangles := 0
	var out := SurfaceTool.new()
	out.begin(Mesh.PRIMITIVE_TRIANGLES)
	while not src.eof_reached():
		var row := src.get_line().get_slice("#",0).replace("\t"," ").split(" ",false)
		if row.is_empty():
			continue
		if row[0] == "v":
			if row.size() < 4 or not row[1].is_valid_float() or not row[2].is_valid_float() or not row[3].is_valid_float():
				error = "OBJ 顶点格式无效。"
				return null
			points.append(Vector3(float(row[1]),float(row[2]),float(row[3])))
		elif row[0] == "f" and row.size() >= 4:
			var ids := PackedInt32Array()
			for i in range(1,row.size()):
				var token := row[i].get_slice("/",0)
				var index := int(token)
				var idx := index-1 if index > 0 else points.size()+index
				if not token.is_valid_int() or index == 0 or idx < 0 or idx >= points.size():
					error = "OBJ 面索引无效。"
					return null
				ids.append(idx)
			for i in range(1,ids.size()-1):
				out.add_vertex(points[ids[0]])
				out.add_vertex(points[ids[i+1]])
				out.add_vertex(points[ids[i]])
				triangles += 1
			if triangles > 300000:
				error = "OBJ 超过 300,000 个三角面。"
				return null
	if triangles == 0:
		error = "OBJ 没有三角面。"
		return null
	return out.commit()
