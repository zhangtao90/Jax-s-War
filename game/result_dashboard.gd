extends Control
## Desktop overlay; the same report values also feed the spatial XR panel.
const FONT := preload("res://assets/fonts/swan_chinese.ttf")
var won := false
var result_ready := false
var stats := {}
var mission_name := ""

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func refresh() -> void:
	queue_redraw()

static func report_rows(report: Dictionary) -> Array:
	var seconds := int(report.get("seconds",0.))
	var shots := int(report.get("shots",0))
	var hits := int(report.get("hits",0))
	return [
		["行动用时","%02d:%02d"%[seconds/60,seconds%60]],
		["击败敌人","%d  /  重装 %d"%[report.get("kills",0),report.get("heavy_kills",0)]],
		["射击命中率","—" if shots==0 else "%d%%"%roundi(100.*hits/shots)],
		["发射 / 投掷","%d 发  /  %d 枚"%[shots,report.get("grenades",0)]],
		["承受伤害","%d"%report.get("damage",0)],
	]

func text(at: Vector2, value: String, px: int, color: Color, centered := false) -> void:
	if centered: at.x -= FONT.get_string_size(value,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x*.5
	draw_string(FONT,at,value,HORIZONTAL_ALIGNMENT_LEFT,-1,px,color)

func _draw() -> void:
	draw_set_transform(Vector2.ZERO,0,size/Vector2(1440,900))
	var accent := Color("#efcc7c") if won else Color("#ec8877")
	var white := Color("#e7e8de")
	var muted := Color("#9daeb0")
	var title := "胜利" if won else "失败"
	draw_rect(Rect2(0,0,1440,9),accent)
	text(Vector2(52,54),"CAT SHIT ONE  /  行动报告",19,muted)
	text(Vector2(1120,54),mission_name,19,muted)
	# Layered, slightly slanted headline with a dark extrusion and long rules.
	var title_at := Vector2(720,225)-Vector2(FONT.get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,112).x*.5,0)
	for offset in [Vector2(7,9),Vector2(4,5)]:
		draw_string_outline(FONT,title_at+offset,title,HORIZONTAL_ALIGNMENT_LEFT,-1,112,5,Color("#101b21"))
	draw_string_outline(FONT,title_at,title,HORIZONTAL_ALIGNMENT_LEFT,-1,112,2,accent)
	draw_string(FONT,title_at,title,HORIZONTAL_ALIGNMENT_LEFT,-1,112,accent)
	for direction in [-1.,1.]:
		draw_line(Vector2(720+direction*154,186),Vector2(720+direction*265,186),accent,2,true)
		draw_line(Vector2(720+direction*168,194),Vector2(720+direction*220,194),accent*.6,1,true)
	text(Vector2(720,269),"成功撤离" if won else "侦察员失去联络",24,accent,true)
	var rect := Rect2(515,322,410,366)
	draw_style_box(panel(),rect)
	text(Vector2(548,363),"战斗统计",22,white)
	text(Vector2(839,360),"FIELD REPORT",13,muted,true)
	draw_line(Vector2(548,384),Vector2(892,384),Color("#536467"),1,true)
	var rows := report_rows(stats)
	for i in rows.size():
		var y := 427.+i*51.
		text(Vector2(548,y),rows[i][0],18,muted)
		var value: String = rows[i][1]
		text(Vector2(891-FONT.get_string_size(value,HORIZONTAL_ALIGNMENT_LEFT,-1,23).x,y),value,23,white)
	if result_ready:
		text(Vector2(720,853),"双击鼠标左键 / 右扳机  ·  再次出发     Esc / 左手柄菜单键  ·  退出",20,white,true)

func panel() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(.025,.05,.066,.92)
	style.border_color = Color("#627472")
	style.set_border_width_all(1)
	style.corner_radius_top_left = 3
	style.corner_radius_bottom_right = 16
	return style
