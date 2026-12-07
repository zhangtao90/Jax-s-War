extends Node3D
## A physical report panel and text, all fixed in the result stage's space.

const Report := preload("res://game/result_dashboard.gd")
const PANEL_POSITION := Vector3(0,1.60,1.)
const PANEL_SIZE := Vector2(3.10,2.90)
const TEXT_PIXEL_SIZE := .005
const WHITE := Color("#e7e8de")
const MUTED := Color("#9daeb0")
var won := false
var result_ready := false
var stats := {}
var mission_name := ""
var headline: Label3D
var subtitle: Label3D
var mission_label: Label3D
var prompt: Label3D
var values: Array[Label3D] = []
var accent_parts: Array[MeshInstance3D] = []

func _ready() -> void:
	name = "WorldResultDashboard"
	position = PANEL_POSITION
	_box("ReportPanel",Vector3(PANEL_SIZE.x,PANEL_SIZE.y,.08),Vector3.ZERO,Color("#0b1820"))
	for side in [-1.,1.]:
		_box("VerticalFrame",Vector3(.018,PANEL_SIZE.y,.012),
			Vector3(side*PANEL_SIZE.x*.5,0,.047),Color("#627472"))
		_box("HorizontalFrame",Vector3(PANEL_SIZE.x,.018,.012),
			Vector3(0,side*PANEL_SIZE.y*.5,.047),Color("#627472"))
		accent_parts.append(_box("HeadlineRule",Vector3(.65,.018,.015),
			Vector3(side*1.45,2.35,.04),Color.WHITE))
	headline = _label("Headline","",Vector3(0,2.35,.07),112,HORIZONTAL_ALIGNMENT_CENTER,.007)
	headline.outline_size = 7
	subtitle = _label("Subtitle","",Vector3(0,1.75,.06),38)
	mission_label = _label("Mission","",Vector3(0,1.56,.06),25)
	_label("ReportHeading","战斗统计",Vector3(-1.31,1.08,.06),36,HORIZONTAL_ALIGNMENT_LEFT)
	_label("ReportTag","FIELD REPORT",Vector3(1.31,1.08,.06),22,HORIZONTAL_ALIGNMENT_RIGHT)
	_box("ReportDivider",Vector3(2.62,.008,.01),Vector3(0,.83,.049),Color("#536467"))
	var rows := Report.report_rows(stats)
	for i in rows.size():
		var y := .48-i*.32
		_label("RowName%d" % i,rows[i][0],Vector3(-1.31,y,.06),29,HORIZONTAL_ALIGNMENT_LEFT)
		values.append(_label("RowValue%d" % i,"",Vector3(1.31,y,.06),31,HORIZONTAL_ALIGNMENT_RIGHT))
	prompt = _label("RestartPrompt","双击右扳机 · 再次出发\n左菜单键 · 返回菜单",
		Vector3(0,-1.18,.06),25)
	refresh()

func refresh() -> void:
	if not is_node_ready():
		return
	var accent := Color("#efcc7c") if won else Color("#ec8877")
	headline.text = "胜利" if won else "失败"
	headline.modulate = accent
	subtitle.text = "成功撤离" if won else "侦察员失去联络"
	subtitle.modulate = accent
	mission_label.text = mission_name
	var rows := Report.report_rows(stats)
	for i in values.size():
		values[i].text = rows[i][1]
	for part in accent_parts:
		(part.material_override as StandardMaterial3D).albedo_color = accent
	prompt.visible = result_ready

func _label(label_name: String, words: String, at: Vector3, pixels: int,
		align := HORIZONTAL_ALIGNMENT_CENTER, pixel_size_ := TEXT_PIXEL_SIZE) -> Label3D:
	var label := Label3D.new()
	label.name = label_name
	label.text = words
	label.font = Report.FONT
	label.font_size = pixels
	label.pixel_size = pixel_size_
	label.horizontal_alignment = align
	label.modulate = WHITE
	label.outline_modulate = Color("#101b21")
	label.outline_size = 2
	label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	label.fixed_size = false
	label.no_depth_test = false
	label.alpha_cut = Label3D.ALPHA_CUT_DISCARD
	label.position = at
	add_child(label)
	return label

func _box(part_name: String, size_: Vector3, at: Vector3, color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = part_name
	var mesh := BoxMesh.new()
	mesh.size = size_
	node.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.position = at
	add_child(node)
	return node
