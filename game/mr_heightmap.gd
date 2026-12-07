extends RefCounted
## Worker-only processing. SDK coordinates, cell pitch and sigma are real metres.

const CELL := .10
const SIGMA := .10
const MIN_AREA := 4.0
const MIN_SPAN := 2.0
const MAX_CELLS := 250000
const MAX_HEIGHT_M := 1.8
const Section := preload("res://game/mr_obstacle_slice.gd")
const FLOOR_BIN := .05
const FLOOR_MIN_AREA := .8
const FLAT_NORMAL := .94
const TERRAIN_UP_NORMAL := .50
const MIN_SURFACE_COVERAGE := CELL*CELL*.12
const SURFACE_LAYER_M := .14
const Envelope := preload("res://game/mr_map_envelope.gd")

var result := {}
var error := ""
var _mutex := Mutex.new()
var _progress := .0
var _step := "保存固化原始mesh"
var _cancelled := false
var triangles: Array[PackedVector3Array] = []
var origin := Vector2.ZERO
var size := Vector2i.ZERO
var occupied := PackedByteArray()
var filled := PackedByteArray()
var heights := PackedFloat32Array()
var obstacle_cells := PackedByteArray()
var cap_only := PackedByteArray()
var floor_y := 0.0
var ceiling_y := INF
var floor_evidence := {}
var projection_evidence := {}

func status() -> Dictionary:
	_mutex.lock()
	var state := {"progress": _progress,"step": _step}
	_mutex.unlock()
	return state

func cancel() -> void:
	_mutex.lock()
	_cancelled = true
	_mutex.unlock()

func cancelled() -> bool:
	_mutex.lock()
	var value := _cancelled
	_mutex.unlock()
	return value

func report(amount: float, label: String) -> void:
	_mutex.lock()
	_progress = amount
	_step = label
	_mutex.unlock()

func run(snapshot: Array, context: Dictionary, directory := "") -> void:
	var started := Time.get_ticks_msec()
	result.clear()
	error = ""
	triangles.clear()
	occupied.clear()
	filled.clear()
	heights.clear()
	obstacle_cells.clear()
	cap_only.clear()
	floor_evidence.clear()
	projection_evidence.clear()
	floor_y = 0.
	ceiling_y = INF
	if not directory.is_empty():
		if DirAccess.make_dir_recursive_absolute(directory) != OK:
			error = "无法保存固化原始mesh，请检查应用存储空间"
			return
		var file := FileAccess.open(directory.path_join("固化原始mesh.bin"),FileAccess.WRITE)
		if file == null:
			error = "固化原始mesh保存失败"
			return
		file.store_var({"name": "固化原始mesh","units": "metres","context": context,"chunks": snapshot})
		file.close()
	if not _read_triangles(snapshot) or cancelled():
		return
	report(.12,"识别地面基准")
	if not _find_floor(context) or cancelled():
		return
	report(.23,"生成 10 cm 占据高程图")
	if not _rasterize(float(context.get("head_y",1.65))) or cancelled():
		return
	report(.57,"检查最大连通区域")
	var component := _largest_component()
	if not error.is_empty() or cancelled():
		return
	report(.67,"平滑高程 · σ 10 cm")
	var smoothed := _smooth()
	if cancelled():
		return
	report(.85,"插值补全封闭空洞")
	var measured := occupied.duplicate()
	for id in cap_only.size():
		if cap_only[id]:measured[id]=0
	_fill_holes(smoothed)
	if cancelled():
		return
	component["measured_cells"] = measured.count(1)
	component["measured_area_m2"] = measured.count(1)*CELL*CELL
	component["inferred_cap_cells"] = cap_only.count(1)
	component["interpolated_cells"] = filled.count(1)
	component.cells = occupied.count(1)
	component.area_m2 = component.cells*CELL*CELL
	report(.86,"生成连续地形网格")
	var geometry := _mesh_arrays(smoothed)
	if cancelled():
		return
	result = {"cell_size": CELL,"sigma": SIGMA,"origin": origin,"size": size,
		"occupied": occupied,"measured": measured,"filled": filled,"obstacle_cells":obstacle_cells,"cap_only":cap_only,"heights": heights,"smoothed_heights": smoothed,
		"floor_y": floor_y,"ceiling_y": ceiling_y,"floor_evidence": floor_evidence,
		"projection_evidence": projection_evidence,
		"component": component,"geometry": geometry,"context": context}
	report(.94,"拓展外围地形并预留摆放边距")
	result["envelope"] = Envelope.build(result)
	if cancelled():
		result.clear()
		return
	result["elapsed_ms"] = Time.get_ticks_msec()-started
	if not directory.is_empty():
		var file := FileAccess.open(directory.path_join("场景高程地图.bin"),FileAccess.WRITE)
		if file == null:
			error = "地图保存失败，请检查应用存储空间"
			result.clear()
			return
		file.store_var(result)
		file.close()
	report(1.0,"场景地图已建立")

func _read_triangles(snapshot: Array) -> bool:
	for chunk: Dictionary in snapshot:
		if cancelled():
			return false
		var vertices: PackedVector3Array = chunk.get("vertices",PackedVector3Array())
		var indices: PackedInt32Array = chunk.get("indices",PackedInt32Array())
		if indices.size()%3 != 0:
			error = "固化网格的三角索引不完整"
			return false
		for i in range(0,indices.size(),3):
			var face := PackedVector3Array()
			for j in 3:
				var index := indices[i+j]
				if index < 0 or index >= vertices.size() or not vertices[index].is_finite():
					error = "固化网格包含无效坐标或索引"
					return false
				face.append(vertices[index])
			if (face[1]-face[0]).cross(face[2]-face[0]).length_squared() > 1.e-12:
				triangles.append(face)
	if triangles.is_empty():
		error = "还没有可用网格，请继续探索后双击右扳机重试"
		return false
	return true

func _find_floor(context: Dictionary) -> bool:
	# Area-weighted horizontal planes: density and a lone low vertex cannot set the floor.
	var bins := {}
	for face in triangles:
		var cross := (face[2]-face[0]).cross(face[1]-face[0])
		if absf(cross.normalized().y) < FLAT_NORMAL:
			continue
		var center := (face[0]+face[1]+face[2])/3.
		var bin := roundi(center.y/FLOOR_BIN)
		if not bins.has(bin):
			bins[bin] = []
		bins[bin].append({"y": center.y,"area": absf(cross.y)*.5,"face": face})
	var candidates := []
	for bin: int in bins:
		var area := 0.0
		var weighted_y := 0.0
		var lo := Vector2(INF,INF)
		var hi := -lo
		var entries: Array = []
		for neighbor in range(bin-1,bin+2):
			entries.append_array(bins.get(neighbor,[]))
		for entry: Dictionary in entries:
			area += entry.area
			weighted_y += entry.y*entry.area
			for point: Vector3 in entry.face:
				lo = lo.min(Vector2(point.x,point.z))
				hi = hi.max(Vector2(point.x,point.z))
		if area < FLOOR_MIN_AREA or minf((hi-lo).x,(hi-lo).y) < .8:
			continue
		var height := weighted_y/area
		var variance := 0.0
		for entry: Dictionary in entries:
			variance += (entry.y-height)**2*entry.area
		var residual := sqrt(variance/area)
		if residual <= .035:
			candidates.append({"height": height,"area": area,"residual": residual,"span": hi-lo})
	candidates.sort_custom(func(a: Dictionary,b: Dictionary): return a.height < b.height)
	var has_reference := bool(context.get("floor_ready",false))
	var reference := float(context.get("floor_y",0.0))
	var eye_y := float(context.get("head_y",1.65))
	for candidate: Dictionary in candidates:
		var gap := eye_y-float(candidate.height)
		if gap < .45 or gap > 2.4:
			continue
		var corroborated := has_reference and absf(float(candidate.height)-reference) <= .25
		var mesh_supported := not has_reference and gap >= 1.0
		if not corroborated and not mesh_supported and candidate.area >= 4.0 \
				and minf(candidate.span.x,candidate.span.y) >= 2.0:
			# A stale STAGE floor must not override the measured room. A broad low
			# plane plus a distinct furniture-height level below the head provides
			# mesh-only evidence; one isolated tabletop does not.
			for higher: Dictionary in candidates:
				if higher.height >= candidate.height+.45 and higher.height <= eye_y+.2 and higher.area >= 1.0:
					mesh_supported = true
					break
		if not corroborated and not mesh_supported:
			continue
		floor_y = candidate.height
		floor_evidence = candidate.duplicate()
		floor_evidence["sdk_corroborated"] = corroborated
		floor_evidence["sdk_offset_m"] = candidate.height-reference if has_reference else 0.
		floor_evidence["source"] = "mesh_with_sdk_support" if corroborated else "mesh_area_and_levels"
		break
	if floor_evidence.is_empty():
		error = "未找到可靠地面，请向下扫描更多地面后双击右扳机重试"
		return false
	return true

static func clip(poly: PackedVector3Array, axis: int, value: float, above: bool) -> PackedVector3Array:
	var out := PackedVector3Array()
	if poly.is_empty():
		return out
	var a := poly[-1]
	var inside_a := a[axis] >= value if above else a[axis] <= value
	for b in poly:
		var inside_b := b[axis] >= value if above else b[axis] <= value
		if inside_a != inside_b:
			out.append(a.lerp(b,(value-a[axis])/(b[axis]-a[axis])))
		if inside_b:
			out.append(b)
		a = b
		inside_a = inside_b
	return out

static func projected_area(poly: PackedVector3Array) -> float:
	var area := .0
	if poly.size() < 3: return area
	for i in range(1,poly.size()-1):
		area += absf((poly[i]-poly[0]).cross(poly[i+1]-poly[0]).y)*.5
	return area

func _rasterize(eye_y: float) -> bool:
	var clipped: Array[PackedVector3Array] = []
	var lo := Vector2(INF,INF)
	var hi := -lo
	var steep := 0
	var undersides := 0
	var overhead := 0
	var high_removed := 0
	var crossing := 0
	var sides: Array[PackedVector3Array]=[]
	var edges := {}
	for face in triangles:
		# The native bridge converts OpenXR winding to Godot clockwise.
		# A wall or underside cannot support a terrain column, even when
		# it is the highest geometry intersecting that column.
		var limit := floor_y+MAX_HEIGHT_M
		var poly := clip(face,1,limit,false)
		var up := (face[2]-face[0]).cross(face[1]-face[0]).normalized().y
		if poly.size() < 3:
			high_removed += 1
			if up <= -TERRAIN_UP_NORMAL:
				undersides += 1
				var h := (face[0].y+face[1].y+face[2].y)/3.
				if h >= maxf(floor_y+1.8,eye_y+.25):
					overhead += 1
					ceiling_y = minf(ceiling_y,h)
			continue
		if maxf(face[0].y,maxf(face[1].y,face[2].y)) > limit:
			crossing += 1
		if up < TERRAIN_UP_NORMAL:
			if up <= -TERRAIN_UP_NORMAL:
				undersides += 1
				var center_y := (face[0].y+face[1].y+face[2].y)/3.
				if center_y >= maxf(floor_y+1.8,eye_y+.25):
					overhead += 1
					ceiling_y = minf(ceiling_y,center_y)
			else:
				steep += 1
				poly=clip(poly,1,floor_y-.12,true)
				if poly.size()>=3:
					sides.append(poly)
					for p in poly:
						lo=lo.min(Vector2(p.x,p.z))
						hi=hi.max(Vector2(p.x,p.z))
					Section.cut_edge(face,limit,(face[2]-face[0]).cross(face[1]-face[0]).normalized(),edges)
			continue
		poly = clip(poly,1,floor_y-.12,true)
		if projected_area(poly) < 1.e-10:
			continue
		clipped.append(poly)
		for p in poly:
			lo = lo.min(Vector2(p.x,p.z))
			hi = hi.max(Vector2(p.x,p.z))
	if clipped.is_empty():
		error = "地面以上没有可用网格"
		return false
	origin = (lo/CELL).floor()*CELL
	size = Vector2i(((hi-origin)/CELL).ceil())
	if size.x <= 0 or size.y <= 0 or size.x*size.y > MAX_CELLS:
		error = "扫描范围过大或无效，请返回并在较小区域重新采集"
		return false
	occupied.resize(size.x*size.y)
	filled.resize(occupied.size())
	heights.resize(occupied.size())
	obstacle_cells.resize(occupied.size())
	cap_only.resize(occupied.size())
	var layers: Array = []
	layers.resize(occupied.size())
	for i in clipped.size():
		if i%64 == 0:
			if cancelled():
				return false
			report(.23+.26*float(i)/clipped.size(),"生成 10 cm 占据高程图")
		var poly := clipped[i]
		var min_z := INF
		var max_z := -INF
		for p in poly:
			min_z = minf(min_z,p.z)
			max_z = maxf(max_z,p.z)
		for z in range(maxi(0,floori((min_z-origin.y)/CELL)),mini(size.y-1,floori((max_z-origin.y)/CELL))+1):
			var row := clip(poly,2,origin.y+z*CELL,true)
			row = clip(row,2,origin.y+(z+1)*CELL,false)
			if row.is_empty():
				continue
			var min_x := INF
			var max_x := -INF
			for p in row:
				min_x = minf(min_x,p.x)
				max_x = maxf(max_x,p.x)
			for x in range(maxi(0,floori((min_x-origin.x)/CELL)),mini(size.x-1,floori((max_x-origin.x)/CELL))+1):
				var cell := clip(row,0,origin.x+x*CELL,true)
				cell = clip(cell,0,origin.x+(x+1)*CELL,false)
				var entry := _surface_sample(cell)
				if entry.y < 1.e-10:
					continue
				var index := z*size.x+x
				if layers[index] == null:
					layers[index] = PackedVector2Array([entry])
					continue
				var local: PackedVector2Array = layers[index]
				var mean := entry.x/entry.y
				var closest := -1
				var distance := SURFACE_LAYER_M
				for n in local.size():
					var diff := absf(local[n].x/local[n].y-mean)
					if diff < distance:
						closest = n
						distance = diff
				if closest < 0:
					local.append(entry)
				else:
					local[closest] += entry
				layers[index] = local
	var weak := 0
	for id in layers.size():
		if layers[id] == null:
			continue
		var highest := -INF
		for layer: Vector2 in layers[id]:
			if layer.y+.00000001 < MIN_SURFACE_COVERAGE:
				weak += 1
				continue
			highest = maxf(highest,layer.x/layer.y)
		if is_finite(highest):
			occupied[id] = 1
			heights[id] = maxf(0.,highest)
	# Vertical faces have zero XZ area. Clip them to each cell and measure
	# their 3D area instead. Do not add a broad band around a thin wall.
	var side_area:=PackedFloat32Array()
	var side_top:=PackedFloat32Array()
	side_area.resize(occupied.size())
	side_top.resize(occupied.size())
	for poly in sides:
		if cancelled():return false
		var zlo:=INF
		var zhi:=-INF
		for p in poly: zlo=minf(zlo,p.z); zhi=maxf(zhi,p.z)
		for z in range(clampi(floori((zlo-origin.y)/CELL),0,size.y-1),clampi(floori((zhi-origin.y)/CELL),0,size.y-1)+1):
			var row:=clip(clip(poly,2,origin.y+z*CELL,true),2,origin.y+(z+1)*CELL,false)
			if row.size()<3:continue
			var xlo:=INF
			var xhi:=-INF
			for p in row: xlo=minf(xlo,p.x); xhi=maxf(xhi,p.x)
			for x in range(clampi(floori((xlo-origin.x)/CELL),0,size.x-1),clampi(floori((xhi-origin.x)/CELL),0,size.x-1)+1):
				var cell:=clip(clip(row,0,origin.x+x*CELL,true),0,origin.x+(x+1)*CELL,false)
				var area:=0.
				for j in range(1,cell.size()-1):area+=(cell[j]-cell[0]).cross(cell[j+1]-cell[0]).length()*.5
				if area<=1.e-9:continue
				var id:=z*size.x+x
				side_area[id]+=area
				for p in cell:side_top[id]=maxf(side_top[id],p.y-floor_y)
	for id in occupied.size():
		if side_area[id]>=MIN_SURFACE_COVERAGE and side_top[id]>heights[id]+.005:
			occupied[id]=1
			obstacle_cells[id]=1
			heights[id]=minf(MAX_HEIGHT_M,side_top[id])
	var caps:=Section.contours(edges)
	var cap_cells:=0
	var solids:=0
	for ring in caps:
		if ring.area<=0.:continue
		solids+=1
		var cap:PackedVector2Array=ring.points
		var cutouts:Array[PackedVector2Array]=[]
		for other in caps:
			if other.area<0. and -other.area<ring.area and Geometry2D.is_point_in_polygon(other.points[0],cap):
				cutouts.append(other.points)
		var bounds:=Rect2(cap[0],Vector2.ZERO)
		for p in cap:bounds=bounds.expand(p)
		var first:=Vector2i(((bounds.position-origin)/CELL).floor()).max(Vector2i.ZERO)
		var last:=Vector2i(((bounds.end-origin)/CELL).floor()).min(size-Vector2i.ONE)
		for z in range(first.y,last.y+1):
			for x in range(first.x,last.x+1):
				var p:=origin+(Vector2(x,z)+Vector2(.5,.5))*CELL
				if not Geometry2D.is_point_in_polygon(p,cap):continue
				if cutouts.any(func(hole:PackedVector2Array):return Geometry2D.is_point_in_polygon(p,hole)):continue
				var id:=z*size.x+x
				if not occupied[id]:cap_only[id]=1
				occupied[id]=1
				obstacle_cells[id]=1
				heights[id]=MAX_HEIGHT_M
				cap_cells+=1
	projection_evidence = {"source_faces":triangles.size(),"support_faces":clipped.size(),"steep_faces":steep,
		"downward_faces":undersides,"overhead_faces":overhead,"weak_layers":weak,
		"ceiling_limit_y":floor_y+MAX_HEIGHT_M,"above_limit_faces":high_removed,"crossing_limit_faces":crossing,
		"cut_caps":solids,"cut_voids":caps.size()-solids,"cap_cells":cap_cells,"obstacle_cells":obstacle_cells.count(1)}
	return true

func _surface_sample(poly: PackedVector3Array) -> Vector2:
	# Projected-area-weighted height of the clipped surface, rather than
	# its highest corner. Group fragments at similar elevations per cell.
	var weighted_y := 0.
	var area := 0.
	for i in range(1,poly.size()-1):
		var weight := absf((poly[i]-poly[0]).cross(poly[i+1]-poly[0]).y)*.5
		weighted_y += ((poly[0].y+poly[i].y+poly[i+1].y)/3.-floor_y)*weight
		area += weight
	return Vector2(weighted_y,area)

func neighbors(index: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var x := index%size.x
	@warning_ignore("integer_division")
	var z := index/size.x
	if x > 0: out.append(index-1)
	if x+1 < size.x: out.append(index+1)
	if z > 0: out.append(index-size.x)
	if z+1 < size.y: out.append(index+size.x)
	return out

func _fill_holes(smoothed: PackedFloat32Array) -> void:
	var visited := PackedByteArray()
	visited.resize(occupied.size())
	for i in occupied.size():
		if occupied[i] or visited[i]:
			continue
		var queue := PackedInt32Array([i])
		visited[i] = 1
		var touches_edge := false
		var cursor := 0
		while cursor < queue.size():
			var index := queue[cursor]
			cursor += 1
			var x := index%size.x
			@warning_ignore("integer_division")
			var z := index/size.x
			touches_edge = touches_edge or x == 0 or z == 0 or x+1 == size.x or z+1 == size.y
			# A diagonal opening to the exterior is not a fully enclosed hole.
			for dz in range(-1,2):
				for dx in range(-1,2):
					var nx := x+dx
					var nz := z+dz
					if nx<0 or nx>=size.x or nz<0 or nz>=size.y: continue
					var n := nz*size.x+nx
					if not occupied[n] and not visited[n]:
						visited[n] = 1
						queue.append(n)
			if cursor%2048==0 and cancelled(): return
		if touches_edge: continue
		for id in queue:
			occupied[id] = 1
			filled[id] = 1
	if filled.count(1)==0: return
	# Interpolate across each horizontal and vertical chord between two
	# measured rim heights. Shorter chords get higher weight. Linear ramps
	# are reproduced without a step down the middle, independent of hole size.
	var weights := PackedFloat32Array()
	weights.resize(filled.size())
	for axis in 2:
		var stride := 1 if axis==0 else size.x
		var length := size.x if axis==0 else size.y
		for line in (size.y if axis==0 else size.x):
			if cancelled(): return
			var base := line*size.x if axis==0 else line
			var j := 0
			while j<length:
				if not filled[base+j*stride]:
					j += 1
					continue
				var start := j
				while j<length and filled[base+j*stride]: j+=1
				var span := j-start+1
				var w := 1./span
				var a := smoothed[base+(start-1)*stride]
				var b := smoothed[base+j*stride]
				for k in range(start,j):
					var id := base+k*stride
					smoothed[id] += lerpf(a,b,float(k-start+1)/span)*w
					weights[id] += w
	for id in filled.size():
		if filled[id]:
			smoothed[id] /= weights[id]
			heights[id] = smoothed[id]

func _largest_component() -> Dictionary:
	var visited := PackedByteArray()
	visited.resize(occupied.size())
	var largest := PackedInt32Array()
	var components := 0
	for i in occupied.size():
		if not occupied[i] or visited[i]:
			continue
		components += 1
		var queue := PackedInt32Array([i])
		visited[i] = 1
		var cursor := 0
		while cursor < queue.size():
			var index := queue[cursor]
			cursor += 1
			for n in neighbors(index):
				if occupied[n] and not visited[n]:
					visited[n] = 1
					queue.append(n)
		if queue.size() > largest.size():
			largest = queue
		if cancelled():
			return {}
	var lo := size
	var hi := Vector2i.ZERO
	var retained := PackedByteArray()
	retained.resize(occupied.size())
	for index in largest:
		retained[index] = 1
		@warning_ignore("integer_division")
		var at := Vector2i(index%size.x,index/size.x)
		lo = lo.min(at)
		hi = hi.max(at)
	for index in occupied.size():
		if not retained[index]:
			obstacle_cells[index] = 0
			cap_only[index] = 0
			heights[index] = 0.
			filled[index] = 0
	occupied = retained
	var measured_count:=largest.size()-cap_only.count(1)
	var area := measured_count*CELL*CELL
	var span := Vector2(hi-lo+Vector2i.ONE)*CELL
	var info := {"cells": largest.size(),"area_m2": area,"span_m": span,"components_before": components}
	if measured_count <= roundi(MIN_AREA/(CELL*CELL)) or minf(span.x,span.y) < MIN_SPAN-.0001:
		error = "连通区域不足：%.2f m²，跨度 %.1f × %.1f m；请继续探索" % [area,span.x,span.y]
	return info

func _smooth() -> PackedFloat32Array:
	var smoothed := PackedFloat32Array()
	smoothed.resize(occupied.size())
	var radius := ceili(3.*SIGMA/CELL)
	for z in size.y:
		if cancelled():
			return smoothed
		report(.67+.18*float(z)/size.y,"平滑高程 · σ 10 cm")
		for x in size.x:
			var index := z*size.x+x
			if not occupied[index]:
				continue
			if obstacle_cells[index]:
				smoothed[index]=heights[index]
				continue
			var sum := .0
			var weights := .0
			for dz in range(-radius,radius+1):
				var nz := z+dz
				if nz < 0 or nz >= size.y: continue
				for dx in range(-radius,radius+1):
					var nx := x+dx
					if nx < 0 or nx >= size.x: continue
					var n := nz*size.x+nx
					if not occupied[n] or obstacle_cells[n]: continue
					var weight := exp(-.5*(dx*dx+dz*dz)*CELL*CELL/(SIGMA*SIGMA))
					sum += heights[n]*weight
					weights += weight
			smoothed[index] = sum/weights
	return smoothed

func _mesh_arrays(smoothed: PackedFloat32Array) -> Dictionary:
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var grid_vertices := PackedVector3Array()
	var grid_colors := PackedColorArray()
	var corners := {}
	for z in size.y:
		if cancelled(): return {}
		for x in size.x:
			var index := z*size.x+x
			if not occupied[index]: continue
			var ids := PackedInt32Array()
			for corner: Vector2i in [Vector2i(x,z),Vector2i(x+1,z),Vector2i(x+1,z+1),Vector2i(x,z+1)]:
				if not corners.has(corner):
					var sum := .0
					var count := 0
					var hard_top:=-INF
					for dz: int in [-1,0]:
						for dx: int in [-1,0]:
							var nx := corner.x+dx
							var nz := corner.y+dz
							if nx < 0 or nz < 0 or nx >= size.x or nz >= size.y: continue
							var neighbor := nz*size.x+nx
							if occupied[neighbor]:
								if obstacle_cells[neighbor]:hard_top=maxf(hard_top,smoothed[neighbor])
								sum += smoothed[neighbor]
								count += 1
					corners[corner] = vertices.size()
					vertices.append(Vector3(origin.x+corner.x*CELL,floor_y+(hard_top if is_finite(hard_top) else sum/count),origin.y+corner.y*CELL))
				ids.append(corners[corner])
			indices.append_array(PackedInt32Array([ids[0],ids[1],ids[3],ids[1],ids[2],ids[3]]))
			var color := Color("#ef92de") if filled[index] else Color("#ffcc65").lerp(Color("#fb6d43"),clampf(heights[index]/MAX_HEIGHT_M,0.,1.))
			for edge: int in [0,1,1,2,2,3,3,0]:
				var p := vertices[ids[edge]]
				p.y = floor_y+heights[index]+.015
				grid_vertices.append(p)
				grid_colors.append(color)
	return {"vertices": vertices,"indices": indices,"grid_vertices": grid_vertices,"grid_colors": grid_colors}
