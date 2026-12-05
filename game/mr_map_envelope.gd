extends RefCounted
## Extend the outer shoreline; distinguish interpolated visuals from measured placement support.
const TRANSITION := .60
const APRON := .20
const INSET := .30

static func build(map: Dictionary) -> Dictionary:
	var pitch: float = map.cell_size
	var source_size: Vector2i = map.size
	var source_mask: PackedByteArray = map.occupied
	var evidence: PackedByteArray = map.get("measured",source_mask)
	var padding := ceili((TRANSITION+APRON)/pitch)+1
	var size := source_size+Vector2i.ONE*padding*2
	var origin: Vector2 = map.origin-Vector2.ONE*padding*pitch
	var measured := PackedByteArray()
	measured.resize(size.x*size.y)
	var inner := PackedByteArray()
	inner.resize(source_mask.size())
	var inset := ceili(INSET/pitch)
	for z in source_size.y:
		for x in source_size.x:
			var id := z*source_size.x+x
			if not source_mask[id]: continue
			measured[(z+padding)*size.x+x+padding] = 1
			var allowed := true
			for dz in range(-inset,inset+1):
				for dx in range(-inset,inset+1):
					var nx := x+dx
					var nz := z+dz
					if nx < 0 or nz < 0 or nx >= source_size.x or nz >= source_size.y \
							or not evidence[nz*source_size.x+nx]:
						allowed = false
						break
				if not allowed: break
			inner[id] = int(allowed)
	var exterior := PackedByteArray()
	exterior.resize(measured.size())
	var queue := PackedInt32Array([0])
	exterior[0] = 1
	var cursor := 0
	while cursor < queue.size():
		var id := queue[cursor]
		cursor += 1
		for n in _neighbors(id,size):
			if not measured[n] and not exterior[n]:
				exterior[n] = 1
				queue.append(n)
	var mask := measured.duplicate()
	var range_cells := roundi((TRANSITION+APRON)/pitch)
	for z in size.y:
		for x in size.x:
			var id := z*size.x+x
			if not measured[id]: continue
			var on_border := false
			for n in _neighbors(id,size):
				on_border = on_border or exterior[n] != 0
			if not on_border: continue
			for dz in range(-range_cells,range_cells+1):
				for dx in range(-range_cells,range_cells+1):
					if dx*dx+dz*dz > range_cells*range_cells: continue
					var nx := x+dx
					var nz := z+dz
					if nx >= 0 and nz >= 0 and nx < size.x and nz < size.y and exterior[nz*size.x+nx]:
						mask[nz*size.x+nx] = 1
	# Apron dilation can close a narrow external bay and create a new
	# enclosed void. Fill only those remaining pockets, not open channels.
	exterior.fill(0)
	queue = PackedInt32Array([0])
	exterior[0] = 1
	cursor = 0
	while cursor < queue.size():
		var id := queue[cursor]
		cursor += 1
		var x := id%size.x
		var z := floori(float(id)/size.x)
		for dz in range(-1,2):
			for dx in range(-1,2):
				var p := Vector2i(x+dx,z+dz)
				if p.x<0 or p.y<0 or p.x>=size.x or p.y>=size.y: continue
				var n := p.y*size.x+p.x
				if not mask[n] and not exterior[n]:
					exterior[n] = 1
					queue.append(n)
	for id in mask.size():
		if not exterior[id]: mask[id] = 1
	var heights := {}
	var boundary := {}
	for vertex: Vector3 in map.geometry.vertices:
		var cell := Vector2i(((Vector2(vertex.x,vertex.z)-origin)/pitch).round())
		heights[cell] = vertex.y
		for dz: int in [-1,0]:
			for dx: int in [-1,0]:
				var at := cell+Vector2i(dx,dz)
				if not measured[at.y*size.x+at.x]:
					boundary[cell] = vertex.y
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var vertex_ids := {}
	for z in size.y:
		for x in size.x:
			if not mask[z*size.x+x]: continue
			var ids := PackedInt32Array()
			for corner: Vector2i in [Vector2i(x,z),Vector2i(x+1,z),Vector2i(x+1,z+1),Vector2i(x,z+1)]:
				if not vertex_ids.has(corner):
					var y: float = heights.get(corner,map.floor_y)
					if not heights.has(corner):
						var nearest := INF
						var total := .0
						var weights := .0
						for dz in range(-range_cells-1,range_cells+2):
							for dx in range(-range_cells-1,range_cells+2):
								var at := corner+Vector2i(dx,dz)
								if not boundary.has(at): continue
								var distance := Vector2(dx,dz).length()*pitch
								nearest = minf(nearest,distance)
						if nearest < TRANSITION:
							for dz in range(-range_cells-1,range_cells+2):
								for dx in range(-range_cells-1,range_cells+2):
									var at := corner+Vector2i(dx,dz)
									if not boundary.has(at): continue
									var distance := Vector2(dx,dz).length()*pitch
									if distance > nearest+pitch: continue
									var weight := 1./maxf(.0001,distance*distance)
									total += weight*(float(boundary[at])-float(map.floor_y))
									weights += weight
							y = map.floor_y+(total/weights)*(1.-smoothstep(0.,TRANSITION,nearest))
					vertex_ids[corner] = vertices.size()
					vertices.append(Vector3(origin.x+corner.x*pitch,y,origin.y+corner.y*pitch))
				ids.append(vertex_ids[corner])
			indices.append_array(PackedInt32Array([ids[0],ids[1],ids[3],ids[1],ids[2],ids[3]]))
	return {"vertices": vertices,"indices": indices,"origin": origin,"size": size,"mask": mask,
		"vertex_ids": vertex_ids,"inner_mask": inner,"transition_m": TRANSITION,"apron_m": APRON,"inset_m": INSET}

static func _neighbors(id: int, size: Vector2i) -> PackedInt32Array:
	var out := PackedInt32Array()
	if id%size.x > 0: out.append(id-1)
	if id%size.x+1 < size.x: out.append(id+1)
	if id >= size.x: out.append(id-size.x)
	if id+size.x < size.x*size.y: out.append(id+size.x)
	return out
