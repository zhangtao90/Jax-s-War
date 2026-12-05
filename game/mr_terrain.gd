extends RefCounted
## Immutable terrain snapshot after capture/import. No scene or device dependencies.

const BIN := 2.0
const OBSTACLE_CELL := .8
const MAX_BLOCK_ELEVATION_M := 1.4
const SceneScale := preload("res://game/scene_scale.gd")
var bounds := AABB()
var faces := PackedVector3Array()
var bins := {}
var floor_anchored := false
var blocked_cells: Dictionary[Vector2i,bool] = {}
var error := ""
var placement_origin := Vector2.ZERO
var placement_size := Vector2i.ZERO
var placement_cell := 1.0
var placement_mask := PackedByteArray()
var measured_mask := PackedByteArray()
var placement_invalid := PackedInt32Array()
var measured_invalid := PackedInt32Array()
var physical_scale := 0.0
var floor_y := 0.0
var grid_origin := Vector2.ZERO
var grid_size := Vector2i.ZERO
var grid_cell := 1.0
var grid_mask := PackedByteArray()
var grid_vertex_ids := {}
var grid_vertices := PackedVector3Array()

func ingest_map(data: Dictionary, scale_m: float) -> bool:
	physical_scale = scale_m
	var units := SceneScale.units_per_metre(physical_scale)
	var envelope: Dictionary = data.envelope
	grid_origin = envelope.origin*units
	grid_size = envelope.size
	grid_cell = float(data.cell_size)*units
	grid_mask = envelope.mask
	grid_vertex_ids = envelope.vertex_ids
	grid_vertices = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE*units),Vector3.ZERO)*envelope.vertices
	placement_origin = data.origin*units
	placement_size = data.size
	placement_cell = grid_cell
	placement_mask = envelope.inner_mask
	measured_mask = data.get("measured",data.occupied)
	floor_y = float(data.floor_y)*units
	placement_invalid = _mask_integral(placement_mask,data.heights)
	measured_invalid = _mask_integral(measured_mask)
	floor_anchored = true
	var input_faces := PackedVector3Array()
	for index: int in envelope.indices:
		input_faces.append(grid_vertices[index])
	return ingest_faces(input_faces)

func can_place(rect: Rect2) -> bool:
	return _inside(rect,placement_mask,placement_invalid)

func can_walk(rect: Rect2) -> bool:
	return _inside(rect,measured_mask,measured_invalid)

func _mask_integral(mask: PackedByteArray, heights := PackedFloat32Array()) -> PackedInt32Array:
	var stride := placement_size.x+1
	var sums := PackedInt32Array()
	sums.resize(stride*(placement_size.y+1))
	for z in placement_size.y:
		var row := 0
		for x in placement_size.x:
			var id := z*placement_size.x+x
			row += int(not mask[id] or (not heights.is_empty() and heights[id] > MAX_BLOCK_ELEVATION_M+.00001))
			var at := (z+1)*stride+x+1
			sums[at] = row+sums[at-stride]
	return sums

func _inside(rect: Rect2, mask: PackedByteArray, invalid: PackedInt32Array) -> bool:
	if mask.is_empty():
		return true
	var lo := Vector2i(((rect.position-placement_origin)/placement_cell).floor())
	var hi := Vector2i(((rect.end-placement_origin-Vector2.ONE*.00001)/placement_cell).floor())
	if lo.x < 0 or lo.y < 0 or hi.x >= placement_size.x or hi.y >= placement_size.y:
		return false
	if not invalid.is_empty():
		var stride := placement_size.x+1
		var a := lo.y*stride
		var b := (hi.y+1)*stride
		return invalid[b+hi.x+1]-invalid[b+lo.x]-invalid[a+hi.x+1]+invalid[a+lo.x] == 0
	for z in range(lo.y,hi.y+1):
		for x in range(lo.x,hi.x+1):
			if not mask[z*placement_size.x+x]:
				return false
	return true

func ingest(mesh: Mesh) -> bool:
	if mesh == null:
		error = "没有找到地形网格。"
		return false
	return ingest_faces(mesh.get_faces())

func ingest_faces(input_faces: PackedVector3Array) -> bool:
	bins.clear()
	faces = input_faces
	if faces.is_empty() or (grid_mask.is_empty() and faces.size() > 900000):
		error = "需要 1–300,000 个三角面的地形 Mesh。"
		return false
	bounds = AABB(faces[0], Vector3.ZERO)
	for v in faces:
		if not v.is_finite():
			error = "网格含无效坐标。"
			return false
		bounds = bounds.expand(v)
	if not grid_mask.is_empty():
		# The capture already bounds the number of real 10 cm cells. The
		# game-metre span may change without changing the amount of scan data.
		return true
	if bounds.size.x < 12 or bounds.size.z < 12 or maxf(bounds.size.x,bounds.size.z) > 160 or bounds.size.y > 80:
		error = "地形宽深须各为 12–160 游戏米，高差不超过 80，请检查单位和 Y 轴。"
		return false
	var references := 0
	var top_faces := 0
	for i in range(0, faces.size(), 3):
		var a := xz(faces[i])
		var b := xz(faces[i+1])
		var c := xz(faces[i+2])
		# Keep vertical faces for swept clearance; only height queries skip them.
		top_faces += int(absf((b-a).cross(c-a)) >= .000001)
		var lo := bin_at(a.min(b).min(c))
		var hi := bin_at(a.max(b).max(c))
		references += (hi.x-lo.x+1)*(hi.y-lo.y+1)
		if references > 3000000:
			error = "网格重叠或跨度过大，请清理重复面后再导入。"
			return false
		for z in range(lo.y,hi.y+1):
			for x in range(lo.x,hi.x+1):
				var key := Vector2i(x,z)
				if not bins.has(key):
					bins[key] = []
				bins[key].append(i)
	if top_faces == 0:
		error = "没有可从上方采样的地面。"
		return false
	return true

static func xz(v: Vector3) -> Vector2:
	return Vector2(v.x,v.z)

static func point(p: Vector2, y: float) -> Vector3:
	return Vector3(p.x,y,p.y)

func footprint() -> Rect2:
	return Rect2(xz(bounds.position),xz(bounds.size))

func bin_at(p: Vector2) -> Vector2i:
	return Vector2i(((p-xz(bounds.position))/BIN).floor())

func height(p: Vector2) -> float:
	if not grid_mask.is_empty():
		var local := (p-grid_origin)/grid_cell
		var cell := Vector2i(local.floor())
		if cell.x < 0 or cell.y < 0 or cell.x >= grid_size.x or cell.y >= grid_size.y \
				or not grid_mask[cell.y*grid_size.x+cell.x]:
			return -INF
		var f := local-Vector2(cell)
		var a := grid_vertices[int(grid_vertex_ids[cell])].y
		var b := grid_vertices[int(grid_vertex_ids[cell+Vector2i.RIGHT])].y
		var c := grid_vertices[int(grid_vertex_ids[cell+Vector2i.ONE])].y
		var d := grid_vertices[int(grid_vertex_ids[cell+Vector2i.DOWN])].y
		return a+(b-a)*f.x+(d-a)*f.y if f.x+f.y <= 1. else c+(b-c)*(1.-f.y)+(d-c)*(1.-f.x)
	if blocked_cells.has(Vector2i((p/OBSTACLE_CELL).floor())):
		return -INF
	var best := -INF
	for i: int in bins.get(bin_at(p),[]):
		var a := faces[i]
		var u := xz(faces[i+1]-a)
		var v := xz(faces[i+2]-a)
		var d := p-xz(a)
		var det := u.cross(v)
		if absf(det) < .000001:
			continue
		var b := d.cross(v)/det
		var c := u.cross(d)/det
		if b >= -.00001 and c >= -.00001 and b+c <= 1.00001:
			best = maxf(best,a.y+b*(faces[i+1].y-a.y)+c*(faces[i+2].y-a.y))
	return best

func height_range(rect: Rect2, spacing: float) -> Vector2:
	var nx := maxi(1,ceili(rect.size.x/spacing))
	var nz := maxi(1,ceili(rect.size.y/spacing))
	for z in nz+1:
		for x in nx+1:
			var h := height(rect.position+rect.size*Vector2(float(x)/nx,float(z)/nz))
			if not is_finite(h):
				return Vector2.INF
	return clearance_range(rect,Vector3.ZERO,Vector2.ZERO)

func clearance_range(rect: Rect2, plane_origin: Vector3, grade: Vector2) -> Vector2:
	if not grid_mask.is_empty():
		var lo := Vector2i(((rect.position-grid_origin)/grid_cell).floor())
		var hi := Vector2i(((rect.end-grid_origin)/grid_cell).floor())
		var range_y := Vector2(INF,-INF)
		for z in range(maxi(0,lo.y),mini(grid_size.y-1,hi.y)+1):
			for x in range(maxi(0,lo.x),mini(grid_size.x-1,hi.x)+1):
				if not grid_mask[z*grid_size.x+x]:
					continue
				var at := Vector2i(x,z)
				var a := grid_vertices[int(grid_vertex_ids[at])]
				var b := grid_vertices[int(grid_vertex_ids[at+Vector2i.RIGHT])]
				var c := grid_vertices[int(grid_vertex_ids[at+Vector2i.ONE])]
				var d := grid_vertices[int(grid_vertex_ids[at+Vector2i.DOWN])]
				range_y = _triangle_clearance(range_y,PackedVector3Array([a,b,d]),rect,plane_origin,grade)
				range_y = _triangle_clearance(range_y,PackedVector3Array([b,c,d]),rect,plane_origin,grade)
		return range_y
	# Extremes of (terrain Y - landing/ramp Y) on a clipped triangle
	# occur at vertices. Include narrow peaks missed by the sampling grid.
	var first := bin_at(rect.position)
	var last := bin_at(rect.end)
	var seen := {}
	var low := INF
	var high := -INF
	for z in range(first.y,last.y+1):
		for x in range(first.x,last.x+1):
			for i: int in bins.get(Vector2i(x,z),[]):
				if seen.has(i):
					continue
				seen[i] = true
				var ext := _triangle_clearance(Vector2(low,high),PackedVector3Array([faces[i],faces[i+1],faces[i+2]]),rect,plane_origin,grade)
				low = ext.x
				high = ext.y
	return Vector2(low,high)

static func _triangle_clearance(ext: Vector2, p: PackedVector3Array, rect: Rect2, origin: Vector3, grade: Vector2) -> Vector2:
	p = _clip(p,0,rect.position.x,true)
	p = _clip(p,0,rect.end.x,false)
	p = _clip(p,2,rect.position.y,true)
	p = _clip(p,2,rect.end.y,false)
	for v in p:
		var offset := v.y-origin.y-(xz(v)-xz(origin)).dot(grade)
		ext.x = minf(ext.x,offset)
		ext.y = maxf(ext.y,offset)
	return ext

static func _clip(polygon: PackedVector3Array, axis: int, edge: float, keep_greater: bool) -> PackedVector3Array:
	if polygon.is_empty():
		return polygon
	var out := PackedVector3Array()
	var a := polygon[-1]
	var a_in := a[axis] >= edge if keep_greater else a[axis] <= edge
	for b in polygon:
		var b_in := b[axis] >= edge if keep_greater else b[axis] <= edge
		if a_in != b_in:
			out.append(a.lerp(b,(edge-a[axis])/(b[axis]-a[axis])))
		if b_in:
			out.append(b)
		a = b
		a_in = b_in
	return out

func mesh_for_display() -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in faces:
		surface.add_vertex(p)
	surface.index()
	surface.generate_normals()
	return surface.commit()

static func sample(variant: int) -> ArrayMesh:
	if variant == 2:
		return _steep_sample()
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	var summits := [Vector2(4,-6),Vector2(-12,10)]
	var peak: Vector2 = summits[variant%2]
	for z in 77:
		for x in 89:
			var p := Vector2(x-44,z-38)
			var d := (p-peak).length()
			var hill := (11.2 if variant%2 == 0 else 9.8)*smoothstep(35.,4.,d)
			var folds := .35*sin(p.x*.27+p.y*.16)*sin(p.y*.30)*smoothstep(36.,9.,d)*smoothstep(3.,9.,d)
			var offset := Vector3.ZERO if variant%2 == 0 else Vector3(17,2,-9)
			surface.add_vertex(point(p,hill+folds)+offset)
	for z in 76:
		for x in 88:
			var i := 89*z+x
			for index: int in [i,i+1,i+89,i+1,i+90,i+89]:
				surface.add_index(index)
	surface.generate_normals()
	return surface.commit()

static func _steep_sample() -> ArrayMesh:
	# A furniture-like upper slab, scaled into the game metre convention.
	# Its sides rise 7.15 m across just .08 m, with flat ground on all sides.
	var xs: Array[float] = [.94,1.02,14.01,14.09]
	var zs: Array[float] = [-7.02,-6.94,6.94,7.02]
	for i in range(-25,20):
		if i != 1:
			xs.append(float(i))
	for i in range(-16,17):
		if absi(i) != 7:
			zs.append(float(i))
	xs.sort()
	zs.sort()
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for z in zs:
		for x in xs:
			var on_top := x >= 1.02 and x <= 14.01 and absf(z) <= 6.94
			surface.add_vertex(Vector3(x,7.15 if on_top else 0.,z))
	for z in zs.size()-1:
		for x in xs.size()-1:
			var i := z*xs.size()+x
			for index: int in [i,i+1,i+xs.size(),i+1,i+xs.size()+1,i+xs.size()]:
				surface.add_index(index)
	surface.generate_normals()
	return surface.commit()
