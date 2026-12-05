extends Control

const FONT := preload("res://assets/fonts/swan_chinese.ttf")
const SIZE := Vector2i(900,190)
var amount := .0
var detail := ""
var failed := false
var turn := .0
var title := "正在建立场景地图......"

func _ready() -> void:
	size = SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _process(delta: float) -> void:
	turn += delta
	queue_redraw()

func _draw() -> void:
	draw_style_box(_background(),Rect2(Vector2.ZERO,SIZE))
	var color := Color("#f4ad75") if failed else Color("#78deea")
	var center := Vector2(89,95)
	draw_arc(center,47,0.,TAU,64,Color("#41504c"),7.,true)
	if failed:
		draw_string(FONT,Vector2(65,111),"!",HORIZONTAL_ALIGNMENT_CENTER,48,44,color)
	else:
		draw_arc(center,47,-PI*.5,-PI*.5+TAU*maxf(.03,amount),64,color,7.,true)
		draw_arc(center,56,turn*2.,turn*2.+.7,24,color,2.,true)
	draw_string(FONT,Vector2(170,79),"地图建立失败" if failed else title,
		HORIZONTAL_ALIGNMENT_LEFT,690,32,Color.WHITE)
	draw_multiline_string(FONT,Vector2(170,122),detail,HORIZONTAL_ALIGNMENT_LEFT,695,23,2,Color("#d1ded6"))

func _background() -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(.025,.045,.04,.80)
	box.set_corner_radius_all(18)
	return box
