extends RefCounted
## Join only identical PBR materials. Keep all attributes, skin weights and
## imported LOD indices; cache the result for every instance of the same rig.

static var cache := {}

static func apply(branch: Node3D) -> void:
	for node: MeshInstance3D in branch.find_children("*", "MeshInstance3D", true, false):
		var source := node.mesh as ArrayMesh
		if source == null or node.skin == null:
			continue
		if not cache.has(source):
			cache[source] = merge(source)
		node.mesh = cache[source]

static func material_key(material: Material) -> Array:
	var key := []
	for property in material.get_property_list():
		if property.usage & PROPERTY_USAGE_STORAGE and property.name not in [
			"resource_name", "resource_path", "resource_local_to_scene"]:
			key.append([property.name, material.get(property.name)])
	return key

static func read_lods(source: ArrayMesh, surface: int) -> Dictionary:
	var result := {}
	var data := RenderingServer.mesh_get_surface(source.get_rid(), surface)
	for lod: Dictionary in data.get("lods", []):
		var bytes: PackedByteArray = lod.index_data
		var indices := PackedInt32Array()
		var stride := 2 if source.surface_get_array_len(surface) <= 65536 else 4
		for offset in range(0, bytes.size(), stride):
			indices.append(bytes.decode_u16(offset) if stride == 2 else bytes.decode_u32(offset))
		result[float(lod.edge_length)] = indices
	return result

static func merge(source: ArrayMesh) -> ArrayMesh:
	var groups := {}
	for surface in source.get_surface_count():
		var key := material_key(source.surface_get_material(surface))
		if not groups.has(key):
			groups[key] = []
		groups[key].append(surface)
	var result := ArrayMesh.new()
	for key in groups:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		var sections := []
		var thresholds := []
		for surface: int in groups[key]:
			var incoming := source.surface_get_arrays(surface)
			var offset: int = 0 if arrays[Mesh.ARRAY_VERTEX] == null else arrays[Mesh.ARRAY_VERTEX].size()
			var lods := read_lods(source, surface)
			sections.append({"offset": offset, "full": incoming[Mesh.ARRAY_INDEX], "lods": lods})
			for threshold: float in lods:
				if not thresholds.has(threshold):
					thresholds.append(threshold)
			for slot in Mesh.ARRAY_MAX:
				if incoming[slot] == null:
					continue
				if slot == Mesh.ARRAY_INDEX:
					var indices: PackedInt32Array = incoming[slot].duplicate()
					for i in indices.size():
						indices[i] += offset
					incoming[slot] = indices
				if arrays[slot] == null:
					arrays[slot] = incoming[slot]
				else:
					arrays[slot].append_array(incoming[slot])
		thresholds.sort()
		var merged_lods := {}
		for threshold: float in thresholds:
			var indices := PackedInt32Array()
			for section: Dictionary in sections:
				var chosen: PackedInt32Array = section.full
				var closest := -INF
				for edge: float in section.lods:
					if edge <= threshold and edge > closest:
						chosen = section.lods[edge]
						closest = edge
				for index: int in chosen:
					indices.append(index+section.offset)
			merged_lods[threshold] = indices
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], merged_lods)
		result.surface_set_material(result.get_surface_count()-1, source.surface_get_material(groups[key][0]))
	return result
