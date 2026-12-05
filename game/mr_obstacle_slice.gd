extends RefCounted
## Intersections are collected across SDK chunks in frozen world coordinates.
## Only complete, outward-facing loops bound solid cut tops. The inside of
## a scanned room faces the opposite way; open scans still retain side cells.
const SNAP := .002

static func cut_edge(face: PackedVector3Array, y: float, normal: Vector3, edges: Dictionary) -> void:
	var pts := PackedVector2Array()
	for i in 3:
		var a := face[i]
		var b := face[(i+1)%3]
		if (a.y<=y)==(b.y<=y): continue
		var p := a.lerp(b,(y-a.y)/(b.y-a.y))
		pts.append(Vector2(p.x,p.z))
	if pts.size()!=2: return
	var a := Vector2i((pts[0]/SNAP).round())
	var b := Vector2i((pts[1]/SNAP).round())
	if a==b: return
	var d := Vector2(b-a)
	if Vector2(d.y,-d.x).dot(Vector2(normal.x,normal.z))<0.:
		var tmp := a
		a=b
		b=tmp
	if not edges.has(a): edges[a]={}
	edges[a][b]=true

static func contours(edges: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary]=[]
	var incoming := {}
	for a: Vector2i in edges:
		for b: Vector2i in edges[a]:
			incoming[b]=incoming.get(b,0)+1
	var seen := {}
	for start: Vector2i in edges:
		if seen.has(start): continue
		var p := start
		var poly:=PackedVector2Array()
		while not seen.has(p) and edges.has(p) and edges[p].size()==1 and incoming.get(p,0)==1:
			seen[p]=true
			poly.append(Vector2(p)*SNAP)
			p=edges[p].keys()[0]
		if p!=start or poly.size()<3: continue
		var area:=0.
		for i in poly.size(): area+=poly[i].cross(poly[(i+1)%poly.size()])
		if absf(area)>1.e-8: result.append({"points":poly,"area":area*.5})
	return result
