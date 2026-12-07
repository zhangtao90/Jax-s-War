extends RefCounted
## Three to five occupied cross-sections, verified on the finished navigation.
## Flood distances, rather than Euclidean circles, keep walls between regions.
const DIRECTIONS := [Vector2i.RIGHT,Vector2i.DOWN,Vector2i.LEFT,Vector2i.UP]
const REACH := 7.0
var routes: Array[PackedVector3Array] = []
var regions: Array[Dictionary] = []
var error := ""
var field: OutpostArena
var grid: AStarGrid2D

func build(arena: OutpostArena) -> bool:
	field = arena
	grid = field.grid
	var a := Vector2(field.mission_start().x,field.mission_start().z)
	var b := Vector2(field.mission_goal().x,field.mission_goal().z)
	var axis := (b-a).normalized()
	var length := a.distance_to(b)
	if length < 14.:
		error = "起点与终点间距不足 14 游戏米，请扩大扫描范围。"
		return false
	var bands := clampi(int(length/18.),3,5)
	var candidates: Array[Array] = []
	for i in bands:
		candidates.append([])
	var start := field.nearest_cell(field.mission_start())
	var goal := field.nearest_cell(field.mission_goal())
	var reachable := _flood(start)
	for cell: Vector2i in reachable:
		var along := (grid.get_point_position(cell)-a).dot(axis)/length
		for i in bands:
			var middle := float(i+1)/(bands+1)
			if absf(along-middle)*length <= grid.cell_size.x*1.5:
				candidates[i].append(cell)
	for i in bands:
		var covered := {}
		var first_route := routes.size()
		# Stable ordering makes scan replay and generation deterministic.
		candidates[i].sort_custom(func(x: Vector2i,y: Vector2i):
			return x.x<y.x if x.y==y.y else x.y<y.y)
		for cell: Vector2i in candidates[i]:
			if covered.has(cell):
				continue
			var region := _flood(cell,REACH)
			covered.merge(region)
			var origin := _point(cell)
			var furthest := cell
			var best := 0.
			for next: Vector2i in region:
				var gap: float = region[next]
				# Short, navigable local patrol; never spawn duplicate stacked actors.
				if gap <= 2.0 and gap > best:
					best = gap
					furthest = next
			if furthest == cell:
				error = "敌人布置区域没有可巡逻的通道。"
				return false
			routes.append(PackedVector3Array([origin,_point(furthest)]))
		if routes.size() == first_route:
			error = "路线中段缺少可布置敌人的区域。"
			return false
		# Block only the defended cells temporarily. If extraction is still
		# reachable, this deployment does not constrain the playable route.
		for cell: Vector2i in covered:
			grid.set_point_solid(cell)
		var bypass := not grid.get_id_path(start,goal).is_empty()
		for cell: Vector2i in covered:
			grid.set_point_solid(cell,false)
		regions.append({"index":i,"routes":routes.size()-first_route,
			"cells":covered.size(),"bypass":bypass,"progress":float(i+1)/(bands+1)})
		if bypass:
			error = "存在绕开敌人布置区的撤离路线，请重新生成地图。"
			return false
	return true

func _point(cell: Vector2i) -> Vector3:
	var p := grid.get_point_position(cell)
	return field.ground_point(Vector3(p.x,0,p.y))

func _flood(first: Vector2i, limit := INF) -> Dictionary:
	var reached := {first:0.}
	var queue: Array[Vector2i] = [first]
	var index := 0
	while index < queue.size():
		var at := queue[index]
		index += 1
		var distance: float = reached[at]+grid.cell_size.x
		if distance > limit:
			continue
		for offset: Vector2i in DIRECTIONS:
			var next := at+offset
			if reached.has(next) or not grid.is_in_boundsv(next) or grid.is_point_solid(next):
				continue
			reached[next] = distance
			queue.append(next)
	return reached
