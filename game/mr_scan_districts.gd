extends RefCounted
## Seeded, terrain-dependent districts. A gate is committed only together with
## a complete overpass and two reachable ground approaches.
const Terrain := preload("res://game/mr_terrain.gd")
const Walk := preload("res://game/mr_scan_walk.gd")
const MAX_DECK_METRES := .7
const HALF := 4.
var layout
var ground: Terrain
var walker: Walk
var rng := RandomNumberGenerator.new()
var occupied: Array[Rect2] = []
var route_clear: Array[Rect2] = []

func build(target) -> bool:
	layout = target
	ground = layout.terrain
	rng.seed = layout.placement_seed
	walker = Walk.new()
	layout.course = walker.route(ground)
	if layout.course.size() < 2:
		layout.error = "未找到连通的出发与撤离路线，请扩大扫描范围或减小场景比例。"
		return false
	layout.start = layout.course[0]
	layout.goal = layout.course[-1]
	_build_overpass()
	for i in range(1,layout.course.size()):
		route_clear.append(layout._reserve_walk(layout.course[i-1],layout.course[i])[0].grow(.3))
	route_clear.append(Rect2(Terrain.xz(layout.start)-Vector2.ONE*2.5,Vector2.ONE*5.))
	route_clear.append(Rect2(Terrain.xz(layout.goal)-Vector2.ONE*1.8,Vector2.ONE*3.6))
	for site in layout.sites:
		occupied.append(_patch(Terrain.xz(site.center)))
	for link in layout.links:
		occupied.append_array(link.reserved)
	if not layout.valley_gate.is_empty():
		occupied.append(layout.valley_gate.rect.grow(.6))
	_cluster_ground()
	_grow_hillside()
	if layout.sites.is_empty():
		layout.error = "当前比例放不下完整街区，请减小比例或扩大扫描范围。"
		return false
	return true

func _patch(p: Vector2) -> Rect2:
	return Rect2(p-Vector2.ONE*4.18,Vector2.ONE*8.36)

func _build_overpass() -> void:
	var area := Rect2(ground.placement_origin,Vector2(ground.placement_size)*ground.placement_cell).grow(-4.3)
	var candidates: Array[Dictionary] = []
	var stride := maxf(4.,sqrt(area.get_area()/360.))
	var size := Vector2i((area.size/stride).floor())
	var endpoint_gap := Terrain.xz(layout.goal-layout.start)
	for z in size.y:
		for x in size.x:
			var p := area.position+(Vector2(x,z)+Vector2.ONE*.5)*stride
			var h := ground.clearance_range(_patch(p),Vector3.ZERO,Vector2.ZERO)
			if not h.is_finite() or h.y-ground.floor_y > MAX_DECK_METRES/ground.physical_scale-.35:
				continue
			for axis: Vector2 in [Vector2.RIGHT,Vector2.DOWN]:
				# A full cross-section separates the fixed endpoints.
				var first := (Terrain.xz(layout.start)-p).dot(axis)
				var last := (Terrain.xz(layout.goal)-p).dot(axis)
				if first*last >= 0. or minf(absf(first),absf(last)) < 16.:
					continue
				# Prefer a hillside, then a central crossing. The seed breaks ties.
				var score := minf(h.y-ground.floor_y,6.)*5.-absf(first+last)*.08+rng.randf()*.5
				candidates.append({"p":p,"axis":axis*signf(endpoint_gap.dot(axis)),"score":score})
	candidates.sort_custom(func(a: Dictionary,b: Dictionary): return a.score > b.score)
	layout.aerial_evidence.candidates = candidates.size()
	for candidate in candidates:
		for tiers in [3,2]:
			for pitch: float in [12.,14.,16.]:
				if _try_overpass(candidate.p,candidate.axis,tiers,pitch):
					return
	layout.aerial_note = "实测地形没有可容纳两层完整街区和双侧楼梯的连续区域；保留地面路线，不生成堵路铁墙。"

func _try_overpass(center: Vector2, axis: Vector2, tiers: int, pitch: float) -> bool:
	var sites: Array = []
	var ranges: Array[Vector2] = []
	for i in range(-tiers,tiers+1):
		var p := center+axis*i*pitch
		var endpoint := absi(i) == tiers
		var patch := Rect2(p-Vector2.ONE*1.4,Vector2.ONE*2.8) if endpoint else _patch(p)
		if not ground.can_place(patch):
			return _reject("footprint")
		var h := ground.clearance_range(patch,Vector3.ZERO,Vector2.ZERO)
		if not h.is_finite() or (endpoint and h.y-h.x > 1.):
			return _reject("ground_landing")
		if endpoint:
			h = Vector2.ONE*ground.height(p)
		ranges.append(h)
	var step := 1.6
	for i in range(1,ranges.size()-1):
		var base := lerpf(ranges[0].x,ranges[-1].x,float(i)/(ranges.size()-1))
		step = maxf(step,(ranges[i].y+.36-base)/(tiers-absi(i-tiers)))
	if step > (pitch-8.)*.66-.15:
		return _reject("grade")
	var cap := ground.floor_y+MAX_DECK_METRES/ground.physical_scale
	var empty_reservations: Array[Rect2] = []
	for i in ranges.size():
		var site = layout.Site.new()
		site.deck = i > 0 and i < ranges.size()-1
		site.top = lerpf(ranges[0].x,ranges[-1].x,float(i)/(ranges.size()-1))+step*(tiers-absi(i-tiers))
		if site.top > cap or site.top-ranges[i].x > 9.4:
			return _reject("height")
		site.center = Terrain.point(center+axis*(i-tiers)*pitch,site.top)
		if i > 0: site.opens.append(-axis)
		if i < ranges.size()-1: site.opens.append(axis)
		layout._fit_scan_template(site,empty_reservations,rng.randi_range(0,10000))
		sites.append(site)
	var links: Array = []
	var avoid: Array[Rect2] = []
	for site in sites:
		if site.deck: avoid.append(_patch(Terrain.xz(site.center)).grow(.5))
	for i in range(1,sites.size()):
		var a: Vector3 = sites[i-1].center+Terrain.point(axis*HALF*int(i>1),0.)
		var b: Vector3 = sites[i].center-Terrain.point(axis*HALF*int(i<sites.size()-1),0.)
		var link = layout._compile_link(a,b,PackedVector2Array())
		if link == null:
			return _reject("stairs")
		links.append(link)
		for rect: Rect2 in link.reserved: avoid.append(rect.grow(.5))
	var entry: Vector3 = sites[0].center-Terrain.point(axis*2.,0.)
	entry.y = ground.height(Terrain.xz(entry))
	var exit_point: Vector3 = sites[-1].center+Terrain.point(axis*2.,0.)
	exit_point.y = ground.height(Terrain.xz(exit_point))
	if not Walk.walkable(ground,Terrain.xz(entry),Terrain.xz(sites[0].center),Walk.WIDTH) \
			or not Walk.walkable(ground,Terrain.xz(exit_point),Terrain.xz(sites[-1].center),Walk.WIDTH):
		return _reject("landing_approach")
	var enter := _approach(layout.start,entry,axis,center,-1.,avoid)
	if enter.is_empty():
		return _reject("entry")
	var exit := _approach(exit_point,layout.goal,axis,center,1.,avoid)
	if exit.is_empty():
		return _reject("exit")
	var all_sites := PackedVector3Array()
	var path := enter
	path.append(sites[0].center)
	for i in sites.size():
		if i > 0:
			var link = links[i-1]
			path.append(link.a)
			path.append_array(link.turns)
			path.append(link.b)
			path.append(sites[i].center)
		if sites[i].deck:
			layout.sites.append(sites[i])
		all_sites.append(sites[i].center)
	for link in links:
		layout.links.append(link)
	path.append_array(exit)
	layout.course = path
	layout.district_groups.append(all_sites)
	var bounds := ground.footprint().grow(1.)
	var across := axis.orthogonal().abs()
	var span := bounds.size.dot(across)
	var wall_center := Vector2(center.x,bounds.get_center().y) if axis.x != 0. else Vector2(bounds.get_center().x,center.y)
	var wall_size := across*span+axis.abs()*.55
	layout.valley_gate = {"rect":Rect2(wall_center-wall_size*.5,wall_size),"axis":axis,
		"crossing":center,"deck_y":sites[tiers].top,"tiers":tiers,"ground_bypass":null}
	layout.aerial_note = "谷地铁墙切断地面通路，经 %d 层街区与双向楼梯越过。" % tiers
	return true

func _reject(reason: String) -> bool:
	layout.aerial_evidence[reason] = int(layout.aerial_evidence.get(reason,0))+1
	return false

func _approach(a: Vector3,b: Vector3,axis: Vector2,cut: Vector2,side: float,avoid: Array[Rect2]) -> PackedVector3Array:
	# Reuse the measured walk graph; every edge stays on its side of the wall.
	var begin := _nearest_node(a,axis,cut,side,avoid)
	var end := _nearest_node(b,axis,cut,side,avoid)
	if begin < 0 or end < 0:
		return PackedVector3Array()
	var parents := PackedInt32Array()
	parents.resize(walker.edges.size())
	parents.fill(-1)
	var queue := PackedInt32Array([begin])
	parents[begin] = begin
	var cursor := 0
	while cursor < queue.size() and parents[end] < 0:
		var id := queue[cursor]
		cursor += 1
		for dir in 4:
			if not (walker.edges[id] & (1 << dir)):
				continue
			var next := walker._neighbor(id,dir)
			if parents[next] >= 0 or (walker._point(next)-cut).dot(axis)*side < 4.5 \
					or not _avoids(walker._point(id),walker._point(next),avoid):
				continue
			parents[next] = id
			queue.append(next)
	if parents[end] < 0:
		return PackedVector3Array()
	var nodes := PackedInt32Array([end])
	while nodes[-1] != begin:
		nodes.append(parents[nodes[-1]])
	nodes.reverse()
	var path := PackedVector3Array()
	var index := 0
	while index < nodes.size():
		var id := nodes[index]
		path.append(Terrain.point(walker._point(id),walker.elevations[id]))
		if index == nodes.size()-1: break
		var next := mini(nodes.size()-1,index+maxi(1,ceili(9./walker.pitch)))
		while next > index+1 and (not Walk.walkable(ground,walker._point(id),walker._point(nodes[next]),Walk.WIDTH) \
				or not _avoids(walker._point(id),walker._point(nodes[next]),avoid)):
			next -= 1
		index = next
	path.insert(0,a)
	path.append(b)
	return path

func _avoids(a: Vector2,b: Vector2,avoid: Array[Rect2]) -> bool:
	var count := maxi(1,ceili(a.distance_to(b)/.4))
	for i in count+1:
		var p := a.lerp(b,float(i)/count)
		for rect in avoid:
			if rect.has_point(p): return false
	return true

func _nearest_node(at: Vector3,axis: Vector2,cut: Vector2,side: float,avoid: Array[Rect2]) -> int:
	var cell := Vector2i(((Terrain.xz(at)-walker.origin)/walker.pitch).round())
	var best := -1
	var distance := INF
	for z in range(cell.y-2,cell.y+3):
		for x in range(cell.x-2,cell.x+3):
			if not Rect2i(Vector2i.ZERO,walker.size).has_point(Vector2i(x,z)):
				continue
			var id := z*walker.size.x+x
			var p := walker._point(id)
			var d := p.distance_squared_to(Terrain.xz(at))
			if not walker.edges[id] or d >= distance or (p-cut).dot(axis)*side < 4.5:
				continue
			if _avoids(p,Terrain.xz(at),avoid) and Walk.walkable(ground,p,Terrain.xz(at),Walk.WIDTH):
				best = id
				distance = d
	return best

func _cluster_ground() -> void:
	var area := Rect2(ground.placement_origin,Vector2(ground.placement_size)*ground.placement_cell).grow(-4.2)
	if not area.has_area(): return
	var centers: Array[Vector2] = []
	var budget := mini(260,maxi(4,int(area.get_area()/100.)))
	var tries := mini(2400,maxi(120,budget*14))
	for attempt in tries:
		if layout.sites.size() >= budget: break
		var center := area.position+Vector2(rng.randf(),rng.randf())*area.size
		if centers.any(func(p: Vector2): return p.distance_squared_to(center)<16.5*16.5):
			continue
		var pitch := rng.randf_range(8.6,9.2)
		var quarter := rng.randi_range(0,3)
		var plots: Array = []
		var group := PackedVector3Array()
		var columns := 3 if rng.randf()<.45 else 2
		for z in 2:
			for x in columns:
				var p := center+Vector2((x-(columns-1)*.5)*pitch,(z-.5)*pitch).rotated(quarter*PI*.5)
				var patch := _patch(p)
				if not ground.can_place(patch) or layout._intersects_any(patch,occupied):
					continue
				var h := ground.clearance_range(patch,Vector3.ZERO,Vector2.ZERO)
				if not h.is_finite() or h.y-h.x > .55: continue
				var site = layout.Site.new()
				site.top = h.x
				site.center = Terrain.point(p,h.x)
				if not layout._fit_scan_template(site,route_clear,rng.randi_range(0,10000)):
					continue
				plots.append(site)
				group.append(site.center)
		if plots.size() < (1 if area.get_area()<400. else 2): continue
		for site in plots:
			layout.sites.append(site)
			occupied.append(_patch(Terrain.xz(site.center)))
		layout.district_groups.append(group)
		centers.append(center)

func _grow_hillside() -> void:
	# Branches attach to the invariant cross-aisle of an existing district.
	# Each branch is committed as a complete two/three-tier chain.
	var roots: Array = layout.sites.duplicate()
	var added := 0
	var cap := ground.floor_y+MAX_DECK_METRES/ground.physical_scale
	var empty: Array[Rect2] = []
	for root_site in roots:
		if root_site.deck: continue
		if added >= 4: break
		var done := false
		for axis: Vector2 in [Vector2.RIGHT,Vector2.DOWN,Vector2.LEFT,Vector2.UP]:
			if done: break
			for pitch: float in [12.,16.,20.]:
				var chain: Array = []
				var stair_links: Array = []
				var taken: Array[Rect2] = []
				var previous = root_site
				var terrain_peak := ground.floor_y
				for tier in 3:
					var p := Terrain.xz(root_site.center)+axis*pitch*(tier+1)
					var patch := _patch(p)
					if not ground.can_place(patch) or layout._intersects_any(patch,occupied) \
							or layout._intersects_any(patch,route_clear): break
					var h := ground.clearance_range(patch,Vector3.ZERO,Vector2.ZERO)
					if not h.is_finite(): break
					var top := maxf(previous.top+1.6,h.y+.36)
					if top > cap or top-h.x > 9.4: break
					var site = layout.Site.new()
					site.deck = true
					site.top = top
					site.center = Terrain.point(p,top)
					site.opens.append(-axis)
					var a: Vector3 = previous.center+Terrain.point(axis*HALF,0.)
					if not previous.deck:
						a.y = ground.height(Terrain.xz(a))
						if not Walk.walkable(ground,Terrain.xz(previous.center),Terrain.xz(a),Walk.WIDTH): break
					var link = layout._compile_link(a,site.center-Terrain.point(axis*HALF,0.),PackedVector2Array())
					if link == null: break
					var clear := true
					for rect: Rect2 in link.reserved:
						if layout._intersects_any(rect,occupied,_patch(Terrain.xz(root_site.center))) \
								or layout._intersects_any(rect,route_clear):
							clear = false; break
					if not clear: break
					layout._fit_scan_template(site,empty,rng.randi_range(0,10000))
					if previous != root_site: previous.opens.append(axis)
					chain.append(site)
					stair_links.append(link)
					taken.append(patch)
					taken.append_array(link.reserved)
					terrain_peak = maxf(terrain_peak,h.y)
					previous = site
				if chain.size() < 2 or terrain_peak-ground.floor_y < 1.5: continue
				root_site.opens.append(axis)
				var group := PackedVector3Array([root_site.center])
				for site in chain:
					layout.sites.append(site)
					group.append(site.center)
				for link in stair_links: layout.links.append(link)
				occupied.append_array(taken)
				layout.district_groups.append(group)
				added += 1
				done = true
				break
	layout.aerial_evidence.hillside_branches = added
