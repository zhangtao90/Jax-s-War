extends RefCounted
## Pure placement solver. All positions are in the incoming mesh's coordinates.

const Terrain := preload("res://game/mr_terrain.gd")
const Blocks := preload("res://game/mr_blocks.gd")
const ScanWalk := preload("res://game/mr_scan_walk.gd")
const TILE := 17.6
const HALF := Blocks.HALF
const STAIR_HALF_WIDTH := Blocks.PORT_HALF
const LANDING_HALF := 1.40
const MAX_SUPPORT := 9.6
const MAX_STAIR_GRADE := .66 # 33.4 degrees
const MAX_GROUND_GRADE := .38
const MAX_RISER := .17
const MIN_TREAD := .25
const FLAT_RISE := .25

class Site:
	var center: Vector3
	var deck: bool
	var top: float
	var opens: Array[Vector2] = []
	var template := 0
	var quarter := 0

class Flight:
	var a: Vector3
	var b: Vector3
	var steps := 0

class Link:
	var a: Vector3
	var b: Vector3
	var flights: Array[Flight] = []
	var turns := PackedVector3Array()
	var reserved: Array[Rect2] = []

var terrain: Terrain
var sites: Array[Site] = []
var links: Array[Link] = []
var blocks: Array[Vector3] = []
var course := PackedVector3Array()
var start: Vector3
var goal: Vector3
var error := ""
var flat_map := false
var placement_seed := 0
var district_groups: Array[PackedVector3Array] = []
var valley_gate: Dictionary = {}
var aerial_note := ""
var aerial_evidence := {}

func solve_mesh(mesh: Mesh, seed_value: int) -> bool:
	var snapshot := Terrain.new()
	if not snapshot.ingest(mesh):
		_reset(seed_value)
		error = snapshot.error
		return false
	return solve(snapshot,seed_value)

func _reset(seed_value: int) -> void:
	sites.clear()
	links.clear()
	blocks.clear()
	course.clear()
	terrain = null
	start = Vector3.ZERO
	goal = Vector3.ZERO
	flat_map = false
	error = ""
	placement_seed = seed_value
	district_groups.clear()
	valley_gate.clear()
	aerial_note = ""
	aerial_evidence.clear()

func solve(snapshot: Terrain, seed_value := 0) -> bool:
	_reset(seed_value)
	terrain = snapshot
	if not Blocks.valid_catalogue():
		error = "空中街区模板占用了预留的走廊。"
		return false
	flat_map = terrain.floor_anchored or terrain.bounds.size.y <= .32
	if terrain.physical_scale > 0.:
		return _solve_scan()
	var peak := terrain.faces[0]
	for v in terrain.faces:
		if v.y > peak.y or (is_equal_approx(v.y,peak.y) and v.distance_squared_to(terrain.bounds.get_center()) < peak.distance_squared_to(terrain.bounds.get_center())):
			peak = v
	var p := Terrain.xz(peak)
	if flat_map:
		p = terrain.footprint().end-Terrain.xz(terrain.bounds.size)*.12
	var anchors: Array[Vector2] = [p]
	if terrain.floor_anchored:
		# Furniture or an incomplete edge can occupy the usual far corner.
		var rect := terrain.footprint()
		anchors.append_array([rect.get_center(),rect.position+rect.size*Vector2(.18,.82),
			rect.position+rect.size*Vector2(.82,.18),rect.position+rect.size*.18])
	for anchor in anchors:
		for shift: Vector2 in [Vector2.ZERO,Vector2(TILE*.23,TILE*.23),Vector2(-TILE*.23,-TILE*.23),Vector2(TILE*.23,-TILE*.23),Vector2(-TILE*.23,TILE*.23)]:
			if _search(anchor,shift):
				_place_flat_blocks()
				_assign_templates()
				return true
	if terrain.floor_anchored and not terrain.placement_mask.is_empty():
		# Irregular scans may have no usable patch at any bounding-box anchor.
		# Search actual interior footprints, keeping the same templates and links.
		var rect := terrain.footprint().grow(-HALF-.42)
		for z in range(0,ceili(rect.size.y/(HALF*1.5))):
			for x in range(0,ceili(rect.size.x/(HALF*1.5))):
				var anchor := rect.position+Vector2(x,z)*HALF*1.5
				if not terrain.can_place(Rect2(anchor-Vector2.ONE*(HALF+.15),Vector2.ONE*(HALF+.15)*2.)):
					continue
				if _search(anchor,Vector2.ZERO):
					_place_flat_blocks()
					_assign_templates()
					return true
	error = "这块地形没有找到从低处边缘通往高处街区的连续路线。请换一块有足够落脚面和楼梯净空的地形。"
	return false

func _solve_scan() -> bool:
	return preload("res://game/mr_scan_districts.gd").new().build(self)

func _fit_scan_template(site: Site, route_clear: Array[Rect2], seed_offset: int) -> bool:
	for i in Blocks.ITEMS.size()*4:
		site.template = posmod(placement_seed+seed_offset+i,Blocks.ITEMS.size())
		@warning_ignore("integer_division")
		site.quarter = posmod(seed_offset+i/Blocks.ITEMS.size(),4)
		var usable := true
		for item: Array in Blocks.ITEMS[site.template]:
			var center: Vector2 = Terrain.xz(site.center)+(item[1] as Vector2).rotated(-site.quarter*PI*.5)
			var size: Vector2 = item[2]
			if site.quarter%2:
				size = Vector2(size.y,size.x)
			if _intersects_any(Rect2(center-size*.5,size).grow(.24),route_clear):
				usable = false
				break
		if usable:
			return true
	return false

static func _intersects_any(rect: Rect2, reserved: Array[Rect2], except := Rect2()) -> bool:
	for other in reserved:
		if other != except and rect.intersects(other):
			return true
	return false

func _search(peak: Vector2, shift: Vector2) -> bool:
	var rect := terrain.footprint().grow(-HALF-.42)
	var anchor := (peak+shift).clamp(rect.position,rect.end)
	var lo := Vector2i(((rect.position-anchor)/TILE).ceil())
	var hi := Vector2i(((rect.end-anchor)/TILE).floor())
	var nodes: Dictionary[Vector2i,Site] = {}
	var summit := Vector2i.ZERO
	var best := INF
	for z in range(lo.y,hi.y+1):
		for x in range(lo.x,hi.x+1):
			var cell := Vector2i(x,z)
			var p := anchor+Vector2(cell)*TILE
			var footprint := Rect2(p-Vector2.ONE*(HALF+.15),Vector2.ONE*(HALF+.15)*2.)
			if not terrain.can_place(footprint):
				continue
			var range_y := terrain.height_range(Rect2(p-Vector2.ONE*HALF,Vector2.ONE*HALF*2.),.50)
			if not range_y.is_finite() or range_y.y-range_y.x > MAX_SUPPORT:
				continue
			var s := Site.new()
			s.center = Terrain.point(p,terrain.height(p))
			s.deck = range_y.y-range_y.x > (.55 if terrain.floor_anchored else FLAT_RISE)
			s.top = range_y.y+.09 if s.deck else s.center.y
			s.center.y = s.top
			nodes[cell] = s
			var height_gap := terrain.bounds.end.y-s.top
			var score := p.distance_to(peak) + (0. if terrain.floor_anchored else height_gap*1.7)
			if score < best and p.distance_to(peak) < TILE*.86 \
					and (terrain.floor_anchored or height_gap < maxf(1.25,terrain.bounds.size.y*.18)):
				best = score
				summit = cell
	if best == INF:
		return false
	# Flood out from the summit, keeping just the shortest parent chain.
	var queue: Array[Vector2i] = [summit]
	var parents := {}
	var incoming := {}
	var edge := Vector3.INF
	var first := summit
	var edge_score := INF
	var cursor := 0
	while cursor < queue.size():
		var cell := queue[cursor]
		cursor += 1
		var site := nodes[cell]
		if cell != summit and not site.deck:
			var candidate := _edge_start(Terrain.xz(site.center),rect)
			if candidate.is_finite() and not flat_map and (
					candidate.y-terrain.bounds.position.y > maxf(.35,terrain.bounds.size.y*.30)
					or nodes[summit].top-candidate.y < terrain.bounds.size.y*.45):
				candidate = Vector3.INF
			if candidate.is_finite():
				# Preserve the low entrance / elevated goal of imported hills,
				# but prefer opposite ends instead of the shortest stair chain.
				var gap := Terrain.xz(candidate).distance_to(Terrain.xz(nodes[summit].center))
				var score := -gap+(candidate.y-terrain.bounds.position.y)*.1
				if score < edge_score and _open_connection(_reserve_walk(candidate,site.center),cell,parents,incoming):
					edge_score = score
					first = cell
					edge = candidate
		for offset: Vector2i in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]:
			var next := cell+offset
			if not nodes.has(next) or next == summit or parents.has(next):
				continue
			var link := _connect(nodes[next],site,cell,parents,incoming)
			if link == null:
				continue
			parents[next] = {"cell":cell,"depth":int(parents.get(cell,{}).get("depth",0))+1}
			incoming[next] = link
			queue.append(next)
	if not edge.is_finite():
		# Compact flat inputs fit one summit block with a direct edge approach.
		if flat_map and not nodes[summit].deck:
			edge = _edge_start(Terrain.xz(nodes[summit].center),rect)
		if not edge.is_finite():
			return false
	var extent := maxf(terrain.bounds.size.x,terrain.bounds.size.z)
	if Terrain.xz(edge).distance_to(Terrain.xz(nodes[summit].center)) < maxf(14.,extent*.60):
		return false
	start = edge
	goal = nodes[summit].center
	course.append(start)
	var cell := first
	while true:
		var site := nodes[cell]
		sites.append(site)
		_append_point(site.center)
		if cell == summit:
			break
		var link: Link = incoming[cell]
		links.append(link)
		if not link.flights.is_empty():
			_append_point(link.a)
			for turn in link.turns:
				_append_point(turn)
			_append_point(link.b)
		var next: Vector2i = parents[cell].cell
		var heading := Vector2(next-cell)
		site.opens.append(heading)
		nodes[next].opens.append(-heading)
		cell = next
	return true

func _append_point(at: Vector3) -> void:
	if course.is_empty() or course[-1].distance_squared_to(at) > .00001:
		course.append(at)

func _assign_templates() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = placement_seed
	var previous := -1
	for site in sites:
		site.template = rng.randi_range(0,Blocks.ITEMS.size()-1)
		if site.template == previous:
			site.template = (site.template+rng.randi_range(1,Blocks.ITEMS.size()-1))%Blocks.ITEMS.size()
		site.quarter = rng.randi_range(0,3)
		if site.deck:
			previous = site.template

func _edge_start(p: Vector2, inner: Rect2) -> Vector3:
	var rect := terrain.footprint()
	var best := Vector3.INF
	for dir: Vector2 in [Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN]:
		var extent := (inner.end-p).dot(dir) if dir.x+dir.y > 0. else (inner.position-p).dot(dir)
		if (extent > TILE and terrain.placement_mask.is_empty()) or extent < -.001:
			continue
		var last := p
		var reach := extent+HALF+.9
		if not terrain.placement_mask.is_empty():
			reach = minf(reach,TILE+HALF)
		for j in range(1,ceili(reach/.4)+1):
			var q := p+dir*j*.4
			if not rect.grow(-1.3).has_point(q) or not terrain.can_place(Rect2(q-Vector2.ONE*1.6,Vector2.ONE*3.2)) \
					or not _walkable(last,q,STAIR_HALF_WIDTH):
				break
			last = q
		# Reach the measured boundary, including an irregular or clipped mesh edge.
		var outside := last+dir*1.7
		var crossed_edge := not rect.has_point(outside) or not is_finite(terrain.height(outside)) \
			or not terrain.can_place(Rect2(outside-Vector2.ONE*1.6,Vector2.ONE*3.2))
		if crossed_edge and last.distance_to(p) >= 1.6:
			var at := Terrain.point(last,terrain.height(last))
			if at.y < best.y:
				best = at
	return best

func _reserve_walk(a: Vector3, b: Vector3) -> Array[Rect2]:
	var p := Terrain.xz(a)
	var q := Terrain.xz(b)
	var side := (q-p).normalized().orthogonal().abs()*STAIR_HALF_WIDTH
	return [Rect2(p.min(q)-side,(q-p).abs()+side*2.)]

func _open_connection(occupied: Array[Rect2], head: Vector2i, parents: Dictionary, incoming: Dictionary) -> bool:
	var cursor := head
	while incoming.has(cursor):
		var older: Link = incoming[cursor]
		for a in occupied:
			for b in older.reserved:
				if a.grow(-.025).intersects(b.grow(-.025)):
					return false
		cursor = parents[cursor].cell
	return true

func _connect(a: Site, b: Site, head: Vector2i, parents: Dictionary, incoming: Dictionary) -> Link:
	var result := Link.new()
	var p := Terrain.xz(a.center)
	var q := Terrain.xz(b.center)
	var dir := (q-p).normalized()
	if not a.deck and not b.deck and _walkable(p,q,STAIR_HALF_WIDTH):
		result.a = a.center
		result.b = b.center
		result.reserved = _reserve_walk(a.center+Terrain.point(dir,0.)*HALF,b.center-Terrain.point(dir,0.)*HALF)
		if _open_connection(result.reserved,head,parents,incoming):
			return result
		return null
	p += dir*HALF
	q -= dir*HALF
	var left_y := a.top if a.deck else terrain.height(p)
	var right_y := b.top if b.deck else terrain.height(q)
	if not is_finite(left_y) or not is_finite(right_y):
		return null
	if (not a.deck and not _walkable(Terrain.xz(a.center),p,STAIR_HALF_WIDTH)) or \
			(not b.deck and not _walkable(Terrain.xz(b.center),q,STAIR_HALF_WIDTH)):
		return null
	var enter := Terrain.point(p,left_y)
	var exit := Terrain.point(q,right_y)
	var straight := _compile_link(enter,exit,PackedVector2Array())
	if straight != null and _open_connection(straight.reserved,head,parents,incoming):
		return straight
	# Try both hands and several widths/landing positions. The sites keep
	# the same fixed ports; the extra length lives entirely between them.
	for widen: float in [.34,.41,.47]:
		for sign_value: float in [1.,-1.]:
			for lead: float in [2.60,2.0,3.0]:
				for tail: float in [2.60,2.0,3.0]:
					var u := p+dir*lead
					var v := q-dir*tail
					var lateral := dir.orthogonal()*TILE*widen*sign_value
					var folded := _compile_link(enter,exit,PackedVector2Array([u,u+lateral,v+lateral,v]))
					if folded != null and _open_connection(folded.reserved,head,parents,incoming):
						return folded
	return null

func _compile_link(a: Vector3, b: Vector3, elbows: PackedVector2Array) -> Link:
	if a.y > b.y:
		elbows.reverse()
		var result := _compile_link(b,a,elbows)
		if result != null:
			result.a = a
			result.b = b
			result.turns.reverse()
			result.flights.reverse()
		return result
	var knots := PackedVector2Array([Terrain.xz(a)])
	knots.append_array(elbows)
	knots.append(Terrain.xz(b))
	var capacities := PackedFloat32Array()
	var total := 0.
	for i in range(1,knots.size()):
		var span := knots[i-1].distance_to(knots[i]) \
			- LANDING_HALF*(int(i > 1)+int(i < knots.size()-1))
		if span < .40:
			return null
		var capacity := minf(span*MAX_STAIR_GRADE,floorf((span+.0001)/MIN_TREAD)*MAX_RISER)
		total += capacity
		capacities.append(capacity)
	if b.y-a.y > total+.0001:
		return null
	var result := Link.new()
	result.a = a
	result.b = b
	# Prefer balanced rises. Where the cliff starts early, try climbing sooner.
	if _grade_flights(result,knots,capacities,total,false) or _grade_flights(result,knots,capacities,total,true):
		return result
	return null

func _grade_flights(link: Link, knots: PackedVector2Array, capacities: PackedFloat32Array, total: float, climb_early: bool) -> bool:
	link.flights.clear()
	link.turns.clear()
	link.reserved.clear()
	var rise := link.b.y-link.a.y
	var used := 0.
	var current_y := link.a.y
	for i in range(1,knots.size()):
		var p := knots[i-1]
		var q := knots[i]
		var dir := (q-p).normalized()
		used += capacities[i-1]
		var height := link.a.y+minf(rise,used if climb_early else rise*used/total)
		if i == knots.size()-1:
			height = link.b.y
		else:
			var pad := Rect2(q-Vector2.ONE*LANDING_HALF,Vector2.ONE*LANDING_HALF*2.)
			if not terrain.can_place(pad.grow(.15)):
				return false
			var elevations := terrain.height_range(pad,.64)
			if not elevations.is_finite() or elevations.y > height+.012 or height-elevations.x > MAX_SUPPORT:
				return false
			link.turns.append(Terrain.point(q,height))
			link.reserved.append(pad)
		var a := Terrain.point(p+dir*LANDING_HALF*int(i > 1),current_y)
		var b := Terrain.point(q-dir*LANDING_HALF*int(i < knots.size()-1),height)
		var flight := _flight(a,b)
		if flight == null:
			return false
		link.flights.append(flight)
		link.reserved.append_array(_reserve_walk(a,b))
		current_y = height
	return true

func _flight(a: Vector3, b: Vector3) -> Flight:
	var p := Terrain.xz(a)
	var q := Terrain.xz(b)
	var span := p.distance_to(q)
	var rise := absf(a.y-b.y)
	var n := maxi(1,ceili((rise-.00001)/MAX_RISER))
	if span/n < MIN_TREAD-.00001 or rise > span*MAX_STAIR_GRADE+.00001:
		return null
	var across := (q-p).normalized().orthogonal()
	for i in range(ceili(span/.35)+1):
		var t := minf(1.,i*.35/span)
		for width: float in [-STAIR_HALF_WIDTH,0.,STAIR_HALF_WIDTH]:
			var h := terrain.height(p.lerp(q,t)+across*width)
			if not is_finite(h) or h > lerpf(a.y,b.y,t)+.045:
				return null
	var corridor := _reserve_walk(a,b)[0]
	if not terrain.can_place(corridor.grow(.15)):
		return null
	var clearance := terrain.clearance_range(corridor,a,(q-p)*(b.y-a.y)/(span*span))
	if clearance.y > .045 or clearance.x < -MAX_SUPPORT:
		return null
	var result := Flight.new()
	result.a = a
	result.b = b
	result.steps = n
	return result

func _walkable(a: Vector2, b: Vector2, width: float) -> bool:
	var length := a.distance_to(b)
	if length < .001:
		return true
	var across := (b-a).normalized().orthogonal()
	var count := maxi(1,ceili(length/.38))
	for offset: float in [-width,0.,width]:
		var last := terrain.height(a+across*offset)
		if not is_finite(last):
			return false
		for i in range(1,count+1):
			var h := terrain.height(a.lerp(b,float(i)/count)+across*offset)
			if not is_finite(h) or absf(h-last) > MAX_GROUND_GRADE*length/count+.008:
				return false
			last = h
	return true

func _place_flat_blocks() -> void:
	var area := terrain.footprint()
	var half := Vector2(7.5,6.4)
	var keep_clear: Array[Rect2] = []
	for site in sites:
		if site.deck or site == sites[-1]:
			keep_clear.append(Rect2(Terrain.xz(site.center)-Vector2.ONE*HALF,Vector2.ONE*HALF*2.).grow(.45))
	for i in range(1,course.size()):
		keep_clear.append(_reserve_walk(course[i-1],course[i])[0].grow(.48))
	for link in links:
		for pad in link.reserved:
			keep_clear.append(pad.grow(.48))
	for z in range(8,int(area.size.y)-7,14):
		for x in range(8,int(area.size.x)-7,16):
			var p := area.position+Vector2(x,z)
			var patch := Rect2(p-half,half*2.)
			if not terrain.can_place(patch.grow(.20)):
				continue
			if keep_clear.any(func(rect: Rect2): return patch.intersects(rect)):
				continue
			var h := terrain.height_range(patch,.60)
			if h.is_finite() and h.y-h.x <= FLAT_RISE:
				# Set on the low side of the footprint so adobe walls never float.
				blocks.append(Terrain.point(p,h.x))
