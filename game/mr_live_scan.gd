extends RefCounted
## Turns one complete PICO SDK snapshot into a room-scale placement input.
## Geometry stays in OpenXR play space; only the unit changes.

const Terrain := preload("res://game/mr_terrain.gd")
const Layout := preload("res://game/mr_layout.gd")
const SCALE := preload("res://game/scene_scale.gd").DEFAULT
const MIN_FLOOR := 3.0
const FLOOR_SAMPLE := .25
const FLOOR_TOLERANCE := .16
const MAX_INPUT_TRIANGLES := 600000

var layout: Layout
var obstacle_faces := PackedVector3Array()
var error := ""

static func ready(state: Dictionary) -> bool:
	return state.get("supported",false) and state.get("running",false) \
		and not state.get("failed",false) and state.get("floor_ready",false) \
		and state.get("input_complete",false) and not state.get("map_capacity_limited",false) \
		and int(state.get("observed_ms",0)) > 0 and int(state.get("chunks",0)) > 0

func plan(chunks: Array, floor_y: float, layout_seed: int) -> void:
	layout = null
	error = ""
	obstacle_faces.clear()
	if not is_finite(floor_y):
		error = "头显地面高度无效，请在系统中校准后重试。"
		return
	var terrain := Terrain.new()
	terrain.floor_anchored = true
	var floor_faces := PackedVector3Array()
	var input_triangles := 0
	for chunk: Dictionary in chunks:
		var points: PackedVector3Array = chunk.get("vertices",PackedVector3Array())
		var indices: PackedInt32Array = chunk.get("indices",PackedInt32Array())
		input_triangles += int(indices.size()/3.)
		if input_triangles > MAX_INPUT_TRIANGLES:
			error = "扫描网格过大，请回到一片较小的活动区域重新扫描。"
			return
		if points.is_empty() or indices.is_empty() or indices.size()%3 != 0:
			error = "扫描网格分块不完整，请继续环顾后重试。"
			return
		for i in range(0,indices.size(),3):
			var ia := indices[i]
			var ib := indices[i+1]
			var ic := indices[i+2]
			if mini(ia,mini(ib,ic)) < 0 or maxi(ia,maxi(ib,ic)) >= points.size():
				error = "扫描网格包含无效索引，请返回后重新扫描。"
				return
			var a := points[ia]
			var b := points[ib]
			var c := points[ic]
			if not a.is_finite() or not b.is_finite() or not c.is_finite():
				error = "扫描网格包含无效坐标，请返回后重新扫描。"
				return
			var low := minf(a.y,minf(b.y,c.y))-floor_y
			var high := maxf(a.y,maxf(b.y,c.y))-floor_y
			var normal := (c-a).cross(b-a)
			if normal.length_squared() <= 1.e-14:
				continue
			if low >= -FLOOR_TOLERANCE and high <= FLOOR_TOLERANCE and absf(normal.normalized().y) >= .68:
				floor_faces.append(a/SCALE)
				# Use the same upward-facing floor winding for physics and rendering.
				floor_faces.append((b if normal.y > 0. else c)/SCALE)
				floor_faces.append((c if normal.y > 0. else b)/SCALE)
			elif high >= .035 and low < 2.2:
				obstacle_faces.append(a/SCALE)
				obstacle_faces.append(b/SCALE)
				obstacle_faces.append(c/SCALE)
	if floor_faces.is_empty() or not terrain.ingest_faces(floor_faces):
		error = "还未取得范围合适的实测地面。请继续向下和四周扫描。"
		return
	if not _has_measured_floor(terrain):
		error = "实测地面还没有连续覆盖约 3 × 3 米。请继续扫描地面。"
		return
	_mark_obstacles(terrain,floor_y/SCALE)
	var candidate := Layout.new()
	if not candidate.solve(terrain,layout_seed):
		error = "没有找到可摆放街区并安全通行的地面路线。请扫描一片更开阔的地面。"
		return
	layout = candidate

static func _has_measured_floor(terrain: Terrain) -> bool:
	var rect := terrain.footprint()
	var side := MIN_FLOOR/SCALE
	if minf(rect.size.x,rect.size.y) < side-.001:
		return false
	# A summed-area grid checks covered squares without mistaking a diagonal,
	# bounding box or two separate strips for a measured play area.
	var pitch := FLOOR_SAMPLE/SCALE
	var window := roundi(side/pitch)
	var size := Vector2i(((rect.size+Vector2.ONE*.001)/pitch).floor())
	var stride := size.x+1
	var counts := PackedInt32Array()
	counts.resize(stride*(size.y+1))
	for z in range(1,size.y+1):
		for x in range(1,size.x+1):
			var p := rect.position+(Vector2(x,z)-Vector2.ONE*.5)*pitch
			var k := z*stride+x
			counts[k] = counts[k-1]+counts[k-stride]-counts[k-stride-1]+int(is_finite(terrain.height(p)))
			if x >= window and z >= window:
				var previous := k-window*stride
				if counts[k]-counts[k-window]-counts[previous]+counts[previous-window] == window*window:
					return true
	return false

func _mark_obstacles(terrain: Terrain, floor_y: float) -> void:
	var pitch := Terrain.OBSTACLE_CELL
	var rect := terrain.footprint()
	var min_cell := Vector2i((rect.position/pitch).floor())
	var max_cell := Vector2i((rect.end/pitch).floor())
	for i in range(0,obstacle_faces.size(),3):
		var face := PackedVector3Array([obstacle_faces[i],obstacle_faces[i+1],obstacle_faces[i+2]])
		face = Terrain._clip(face,1,floor_y+.035/SCALE,true)
		face = Terrain._clip(face,1,floor_y+.45/SCALE,false)
		if face.is_empty():
			continue
		var box := AABB(face[0],Vector3.ZERO)
		for p in face:
			box = box.expand(p)
		for z in range(maxi(min_cell.y,floori(box.position.z/pitch)),mini(max_cell.y,floori(box.end.z/pitch))+1):
			var row := Terrain._clip(face,2,z*pitch,true)
			row = Terrain._clip(row,2,(z+1)*pitch,false)
			if row.is_empty():
				continue
			var left := INF
			var right := -INF
			for p in row:
				left = minf(left,p.x)
				right = maxf(right,p.x)
			for x in range(maxi(min_cell.x,floori(left/pitch)),mini(max_cell.x,floori(right/pitch))+1):
				terrain.blocked_cells[Vector2i(x,z)] = true
