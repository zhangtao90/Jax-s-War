extends RefCounted
## Walk the measured surface independently of street block footprints.
## Narrow connections between rooms remain usable even if they fit no block.

const Terrain := preload("res://game/mr_terrain.gd")
const DIRECTIONS := [Vector2i.RIGHT,Vector2i.DOWN,Vector2i.LEFT,Vector2i.UP]
const WIDTH := .64
const MAX_GRADE := .38

var terrain: Terrain
var pitch := 1.
var origin := Vector2.ZERO
var size := Vector2i.ZERO
var elevations := PackedFloat32Array()
var edges := PackedByteArray()
var parent := PackedInt32Array()
var visited := PackedByteArray()

func route(snapshot: Terrain) -> PackedVector3Array:
	terrain = snapshot
	pitch = maxf(.85,terrain.grid_cell*.75)
	origin = terrain.placement_origin+Vector2.ONE*pitch*.5
	size = Vector2i((Vector2(terrain.placement_size)*terrain.placement_cell/pitch).floor())
	var count := size.x*size.y
	elevations.resize(count)
	elevations.fill(-INF)
	edges.resize(count)
	parent.resize(count)
	parent.fill(-1)
	visited.resize(count)
	for id in count:
		var p := _point(id)
		if terrain.can_walk(Rect2(p-Vector2.ONE*(WIDTH+.18),Vector2.ONE*(WIDTH+.18)*2.)):
			elevations[id] = terrain.height(p)
	for id in count:
		if not is_finite(elevations[id]):
			continue
		for dir in 2:
			var next := _neighbor(id,dir)
			if next < 0 or not is_finite(elevations[next]) or absf(elevations[next]-elevations[id]) > pitch*MAX_GRADE+.008:
				continue
			var a := _point(id)
			var b := _point(next)
			var side := (b-a).normalized().orthogonal().abs()*WIDTH
			if terrain.can_walk(Rect2(a.min(b)-side,(a-b).abs()+side*2.)) and walkable(terrain,a,b,WIDTH):
				edges[id] |= 1 << dir
				edges[next] |= 1 << (dir+2)
	var best := PackedVector3Array()
	var best_size := 0
	for id in count:
		if visited[id] or not edges[id]:
			continue
		var component := _sweep(id,true)
		if component.size() <= best_size:
			continue
		# A graph diameter can end on opposite sides of a thin U-shaped wall.
		# Choose spatial extremes in the same connected component instead.
		var candidates := PackedInt32Array()
		for direction in 16:
			var axis := Vector2.from_angle(TAU*direction/16.)
			var furthest := -INF
			var chosen := -1
			for cell in component:
				var p := _point(cell)
				var projection := p.dot(axis)
				if projection > furthest and terrain.can_walk(Rect2(p-Vector2.ONE*2.5,Vector2.ONE*5.)):
					furthest = projection
					chosen = cell
			if chosen >= 0 and not candidates.has(chosen):
				candidates.append(chosen)
		var first := -1
		var last := -1
		var separation := 0.
		for a in candidates:
			for b in candidates:
				var gap := _point(a).distance_squared_to(_point(b))
				if gap > separation:
					separation = gap
					first = a
					last = b
		if first < 0 or separation < 14.*14.:
			continue
		_sweep(first,false)
		var nodes := PackedInt32Array([last])
		while nodes[-1] != first:
			nodes.append(parent[nodes[-1]])
		nodes.reverse()
		best_size = component.size()
		best = _simplify(nodes)
	return best

func _point(id: int) -> Vector2:
	@warning_ignore("integer_division")
	return origin+Vector2(id%size.x,id/size.x)*pitch

func _neighbor(id: int, direction: int) -> int:
	@warning_ignore("integer_division")
	var cell := Vector2i(id%size.x,id/size.x)+Vector2i(DIRECTIONS[direction])
	return cell.y*size.x+cell.x if Rect2i(Vector2i.ZERO,size).has_point(cell) else -1

func _sweep(first: int, mark_component: bool) -> PackedInt32Array:
	var queue := PackedInt32Array([first])
	parent[first] = first
	visited[first] = 1
	var cursor := 0
	while cursor < queue.size():
		var at := queue[cursor]
		cursor += 1
		for dir in 4:
			if not (edges[at] & (1 << dir)):
				continue
			var next := _neighbor(at,dir)
			if parent[next] >= 0:
				continue
			parent[next] = at
			visited[next] = 1
			queue.append(next)
	if mark_component:
		for at in queue:
			parent[at] = -1
	return queue

func _simplify(nodes: PackedInt32Array) -> PackedVector3Array:
	var out := PackedVector3Array([Terrain.point(_point(nodes[0]),elevations[nodes[0]])])
	var index := 0
	while index < nodes.size()-1:
		var next := mini(nodes.size()-1,index+maxi(1,ceili(9./pitch)))
		var base := _point(nodes[index])
		while next > index+1 and not walkable(terrain,base,_point(nodes[next]),WIDTH):
			next -= 1
		out.append(Terrain.point(_point(nodes[next]),elevations[nodes[next]]))
		index = next
	return out

static func walkable(ground: Terrain, a: Vector2, b: Vector2, width: float) -> bool:
	var length := a.distance_to(b)
	if length < .001:
		return true
	var across := (b-a).normalized().orthogonal()
	var count := maxi(1,ceili(length/minf(.38,ground.grid_cell*.35)))
	# A centreline can be gentle along a ledge while the character's
	# capsule hits the terrain to one side. Check lateral slope as well.
	var shoulder := width*.5
	for i in count+1:
		var at := a.lerp(b,float(i)/count)
		var middle := ground.height(at)
		if not is_finite(middle):
			return false
		for side: float in [-shoulder,shoulder]:
			var edge := ground.height(at+across*side)
			if not is_finite(edge) or absf(edge-middle) > shoulder*.60+.005:
				return false
	for offset: float in [-width,0.,width]:
		var last := ground.height(a+across*offset)
		if not is_finite(last):
			return false
		for i in range(1,count+1):
			var h := ground.height(a.lerp(b,float(i)/count)+across*offset)
			if not is_finite(h) or absf(h-last) > MAX_GRADE*length/count+.008:
				return false
			last = h
	return true
