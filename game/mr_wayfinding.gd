extends Node3D
## World markers and a head-relative compass arrow for the scanned MR mission.

const MARKER_SIZE_M := .20
const MARKER_HEIGHT_M := 1.80
const BOB_M := .07
const ARRIVAL_RADIUS_M := .50
const ARROW_OFFSET_M := Vector3(0.,-.12,-.88)
const ARROW_DRAW_SCALE := .62

var controls: SwanControls
var start := Vector3.ZERO
var goal := Vector3.ZERO
var start_marker: MeshInstance3D
var goal_marker: MeshInstance3D
var arrow: MeshInstance3D
var elapsed := 0.
var guiding := false

func configure(rig: SwanControls, from: Vector3, to: Vector3) -> void:
	controls = rig
	start = from
	goal = to
	start_marker = _instance("MRStartBeacon",_pyramid(Color("#ff2028")),60)
	goal_marker = _instance("MRGoalBeacon",_pyramid(Color("#26ff4a")),60)
	arrow = _instance("MRStartArrow",_arrow_mesh(),70)
	arrow.hide()
	_update_beacons()

func begin_guide() -> void:
	guiding = true

func _process(delta: float) -> void:
	elapsed += delta
	_update_beacons()
	if not guiding or controls.stopped or not controls.pointer_enabled:
		arrow.hide()
		return
	var head := controls.current_head_transform()
	var heading := (start-head.origin).slide(Vector3.UP)
	var distance_m := heading.length()*controls.physical_scale
	if distance_m < ARRIVAL_RADIUS_M:
		guiding = false
		arrow.hide()
		print("SWAN_MR_START_REACHED distance_m=",distance_m)
		return
	var units := controls.units_per_metre()
	var at := head*(ARROW_OFFSET_M*units)
	var basis := Basis.looking_at(heading,Vector3.UP).scaled(Vector3.ONE*(ARROW_DRAW_SCALE*units))
	arrow.global_transform = Transform3D(basis,at)
	arrow.show()

func _update_beacons() -> void:
	var bob := sin(elapsed*TAU/1.35)*BOB_M
	var height := (MARKER_HEIGHT_M+bob)*controls.units_per_metre()
	start_marker.position = start+Vector3.UP*height
	goal_marker.position = goal+Vector3.UP*height
	start_marker.rotation.y = elapsed*TAU/3.0
	goal_marker.rotation.y = -elapsed*TAU/3.0

func _instance(label: String, mesh: ArrayMesh, priority: int) -> MeshInstance3D:
	var marker := MeshInstance3D.new()
	marker.name = label
	marker.mesh = mesh
	marker.scale = Vector3.ONE*controls.units_per_metre()
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.no_depth_test = true
	mat.render_priority = priority
	marker.material_override = mat
	add_child(marker)
	return marker

static func _pyramid(color: Color) -> ArrayMesh:
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := MARKER_SIZE_M*.5
	var r := h/sqrt(2.)
	var cap := [Vector3(-r,h,-r),Vector3(r,h,-r),Vector3(r,h,r),Vector3(-r,h,r)]
	var apex := Vector3(0.,-h,0.)
	for i in 4:
		var a: Vector3 = cap[i]
		var b: Vector3 = cap[(i+1)%4]
		var tint := color.lerp(Color.WHITE,.055) if i == 0 else color.darkened([0.,.13,.31,.20][i])
		_triangle(mesh,a,b,apex,a+b-Vector3.UP*h*2.,tint)
	_triangle(mesh,cap[0],cap[1],cap[2],Vector3.UP,color.lightened(.055))
	_triangle(mesh,cap[0],cap[2],cap[3],Vector3.UP,color.lightened(.055))
	return mesh.commit()

static func _arrow_mesh() -> ArrayMesh:
	# Shape in the horizontal plane, with -Z pointing toward the start.
	var outline := PackedVector2Array([Vector2(0.,-.145),Vector2(.105,-.017),Vector2(.039,-.017),
		Vector2(.039,.111),Vector2(-.039,.111),Vector2(-.039,-.017),Vector2(-.105,-.017)])
	var indices := Geometry2D.triangulate_polygon(outline)
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := PackedVector3Array()
	var bottom := PackedVector3Array()
	for p in outline:
		top.append(Vector3(p.x,.021,p.y))
		bottom.append(Vector3(p.x,-.021,p.y))
	for k in range(0,indices.size(),3):
		var a := indices[k]
		var b := indices[k+1]
		var c := indices[k+2]
		_triangle(mesh,top[a],top[b],top[c],Vector3.UP,Color("#ffd04a"))
		_triangle(mesh,bottom[a],bottom[b],bottom[c],Vector3.DOWN,Color("#ffc047"))
	for i in outline.size():
		var j := (i+1)%outline.size()
		var edge := top[j]-top[i]
		var outward := Vector3.UP.cross(edge)
		_triangle(mesh,top[i],bottom[i],top[j],outward,Color("#d58e2d"))
		_triangle(mesh,top[j],bottom[i],bottom[j],outward,Color("#d58e2d"))
	return mesh.commit()

static func _triangle(mesh: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, outward: Vector3, color: Color) -> void:
	mesh.set_color(color)
	mesh.add_vertex(a)
	# Godot uses clockwise front faces.
	if (b-a).cross(c-a).dot(outward) > 0.:
		mesh.add_vertex(c)
		mesh.add_vertex(b)
	else:
		mesh.add_vertex(b)
		mesh.add_vertex(c)
