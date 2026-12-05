extends Control
## Canvas shared by the tracked menu panel and the XR loading layer.

const UI_FONT := preload("res://assets/fonts/swan_chinese.ttf")
const SIZE := Vector2i(1280,800)
const PRESET_CARD := Rect2(932,104,274,274)
const SCAN_CARD := Rect2(932,396,274,274)
const BIOME_CARDS := [
	Rect2(928,108,296,184),
	Rect2(928,309,296,184),
	Rect2(928,510,296,184),
]
const MR_BIOME_CARDS := [Rect2(112,286,296,184),Rect2(492,286,296,184),Rect2(872,286,296,184)]
const MR_SCALE_BUTTON := Rect2(446,517,388,66)
const LEGAL_LINK := Rect2(932,678,274,34)
const NOTICE_BACK := Rect2(704,681,218,66)
const NOTICE_CONTINUE := Rect2(944,681,270,66)
const LEGAL_BACK := Rect2(1000,708,214,48)
const SCALE_APPLY := Rect2(385,491,235,67)
const SCALE_CANCEL := Rect2(113,491,235,67)
const SCALE_RESET := Rect2(113,391,235,63)
const SCALE_KEYS := ["7","8","9","4","5","6","1","2","3",".","0","退格"]
const SceneScale := preload("res://game/scene_scale.gd")
const INK := Color("#121813")
const TEXT := Color("#fff4db")
const MUTED := Color("#c2c4b3")
const GOLD := Color("#e6ae6e")
const BADGES := [preload("res://assets/menu/difficulty-easy.webp"),preload("res://assets/menu/difficulty-hell.webp")]
var hell_mode:=false

func difficulty_rect(i: int) -> Rect2:
	return Rect2(115+i*845,91,204,124) if mr_scene_choice else Rect2(36+i*202,526,182,166)

func pick_difficulty() -> bool:
	if loading or mr_scale_edit or (not mr_scene_choice and page not in [Page.PRESET_SCENES,Page.SCAN_SCENES]):
		return false
	for i in 2:
		if difficulty_rect(i).has_point(pointer):
			hell_mode=i==1
			queue_redraw()
			return true
	return false

func draw_difficulty() -> void:
	if not mr_scene_choice:
		draw_string(UI_FONT,Vector2(37,511),"任务难度",HORIZONTAL_ALIGNMENT_LEFT,-1,22,TEXT)
	for i in 2:
		var rect:=difficulty_rect(i)
		var selected:=hell_mode==(i==1)
		draw_rect(rect,Color("#111917"))
		var w:=rect.size.y
		draw_texture_rect(BADGES[i],Rect2(rect.get_center()-Vector2(w,w)*.5,Vector2(w,w)),false)
		draw_rect(Rect2(rect.position+Vector2(0,rect.size.y-34),Vector2(rect.size.x,34)),Color(.045,.055,.05,.91))
		draw_string(UI_FONT,rect.position+Vector2(10,rect.size.y-8),"简单" if i==0 else "地狱",HORIZONTAL_ALIGNMENT_LEFT,-1,23,TEXT)
		if selected:draw_string(UI_FONT,rect.end-Vector2(61,10),"已选",HORIZONTAL_ALIGNMENT_LEFT,-1,17,GOLD)
		draw_rect(rect,GOLD if selected else TEXT if rect.has_point(pointer) else MUTED,false,4. if selected else 2.)
enum Page { MODES, PRESET_SCENES, SCAN_SCENES, SCAN_NOTICE, LEGAL }

var card_images: Array[Texture2D] = []
var page := Page.MODES
var desktop_input := false
var mr_preview_only := false
var mr_scene_choice := false
var mr_scale_text := str(SceneScale.DEFAULT)
var mr_scale_edit := false
var mr_scale_draft := ""
var mr_scale_replace := false
var loading := true
var progress := 0.0
var status := "正在启动"
var detail := "正在准备菜单"
var pointer := Vector2(-1,-1)
var turn := 0.0

func _ready() -> void:
	size = Vector2(SIZE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _process(delta: float) -> void:
	if loading:
		turn += delta
		queue_redraw()

static func card_at(pixel: Vector2) -> int:
	if PRESET_CARD.has_point(pixel):
		return 0
	if SCAN_CARD.has_point(pixel):
		return 1
	return -1

static func biome_at(pixel: Vector2) -> int:
	for i in BIOME_CARDS.size():
		if BIOME_CARDS[i].has_point(pixel):
			return i
	return -1

func move_pointer(pixel: Vector2) -> void:
	if pixel != pointer:
		pointer = pixel
		queue_redraw()

func update_loading(amount: float, title: String, explanation: String) -> void:
	progress = clampf(amount,0.0,1.0)
	status = title
	detail = explanation
	queue_redraw()

func _draw() -> void:
	if loading:
		draw_loading()
	elif mr_scene_choice:
		draw_mr_scene_choice()
	elif page == Page.SCAN_NOTICE:
		draw_scan_notice()
	elif page == Page.LEGAL:
		draw_legal()
	else:
		draw_menu()

func page_button(rect: Rect2, text: String, primary := false) -> void:
	var hovered := rect.has_point(pointer)
	var fill := Color("#26342e") if primary else Color("#171f1b")
	if hovered:
		fill = Color("#594b36") if primary else Color("#303b33")
	draw_rect(rect,fill)
	draw_rect(rect,GOLD if hovered or primary else MUTED,false,3. if hovered else 2.)
	draw_string(UI_FONT,rect.position+Vector2(0,rect.size.y*.5+8.),text,
		HORIZONTAL_ALIGNMENT_CENTER,rect.size.x,23,TEXT)

func draw_page_pointer() -> void:
	if Rect2(Vector2.ZERO,SIZE).has_point(pointer):
		draw_circle(pointer,8,INK,true,-1.,true)
		draw_circle(pointer,5,TEXT,true,-1.,true)

func draw_scan_notice() -> void:
	draw_rect(Rect2(Vector2.ZERO,SIZE),Color("#101713"))
	draw_rect(Rect2(0,0,1280,7),GOLD)
	draw_rect(Rect2(0,0,1280,104),Color("#171f1a"))
	draw_string(UI_FONT,Vector2(64,47),"JAX'S WAR    /    SPATIAL DATA",HORIZONTAL_ALIGNMENT_LEFT,-1,18,GOLD)
	draw_string(UI_FONT,Vector2(64,87),"首次使用实景扫描地图",HORIZONTAL_ALIGNMENT_LEFT,-1,35,TEXT)
	draw_string(UI_FONT,Vector2(64,154),"需要读取什么",HORIZONTAL_ALIGNMENT_LEFT,-1,22,MUTED)
	draw_string(UI_FONT,Vector2(64,198),"当前房间的空间网格与系统地面高度",HORIZONTAL_ALIGNMENT_LEFT,-1,31,TEXT)
	draw_rect(Rect2(64,226,1150,1),Color("#56645a"))
	var notes := [
		["用途","在设备本机生成地形、障碍、街区和撤离路线。"],
		["处理","仅在当前游戏内存中使用；不上传，不用于广告或用户画像。"],
		["保存","正式版本默认不保存原始网格、派生地图或详细位置日志。"],
		["选择","暂不授权不影响预设关卡地图；系统权限可在设备设置中撤回。"],
	]
	for i in notes.size():
		var y := 292+i*78
		draw_string(UI_FONT,Vector2(68,y),notes[i][0],HORIZONTAL_ALIGNMENT_LEFT,78,22,GOLD)
		draw_string(UI_FONT,Vector2(166,y),notes[i][1],HORIZONTAL_ALIGNMENT_LEFT,1040,23,
			TEXT if i < 3 else MUTED)
	draw_string(UI_FONT,Vector2(64,638),"继续后才会打开 PICO 系统授权窗口。",HORIZONTAL_ALIGNMENT_LEFT,-1,20,MUTED)
	page_button(NOTICE_BACK,"暂不使用")
	page_button(NOTICE_CONTINUE,"继续并申请权限",true)
	draw_page_pointer()

func draw_legal() -> void:
	draw_rect(Rect2(Vector2.ZERO,SIZE),Color("#101713"))
	draw_rect(Rect2(0,0,1280,7),GOLD)
	draw_rect(Rect2(0,0,1280,104),Color("#171f1a"))
	draw_string(UI_FONT,Vector2(64,47),"JAX'S WAR    /    PRIVACY & CREDITS",HORIZONTAL_ALIGNMENT_LEFT,-1,18,GOLD)
	draw_string(UI_FONT,Vector2(64,87),"隐私与鸣谢",HORIZONTAL_ALIGNMENT_LEFT,-1,35,TEXT)
	draw_line(Vector2(640,140),Vector2(640,676),Color("#56645a"),1.)
	draw_string(UI_FONT,Vector2(64,160),"隐私与本地数据",HORIZONTAL_ALIGNMENT_LEFT,-1,25,TEXT)
	draw_multiline_string(UI_FONT,Vector2(64,211),
		"空间网格仅用于当前任务的地形与路线生成。\n不上传网络，不用于广告或用户画像。\n正式版本默认不保存网格、位置或详细输入日志。\n应用不创建账号，也不读取麦克风、通讯录或媒体。",
		HORIZONTAL_ALIGNMENT_LEFT,520,21,31,MUTED)
	draw_string(UI_FONT,Vector2(64,390),"权限",HORIZONTAL_ALIGNMENT_LEFT,-1,20,GOLD)
	draw_multiline_string(UI_FONT,Vector2(64,430),
		"OpenXR：头显、手柄与 XR 会话\nPICO Spatial Data：实景扫描地图\n权限可在 PICO 系统设置中撤回。",
		HORIZONTAL_ALIGNMENT_LEFT,520,20,29,TEXT)
	draw_string(UI_FONT,Vector2(688,160),"音乐与声音",HORIZONTAL_ALIGNMENT_LEFT,-1,25,TEXT)
	draw_multiline_string(UI_FONT,Vector2(688,211),
		"原创配乐《The Wire at Dawn》\n使用 GeneralUser GS 音色离线渲染\nS. Christian Collins · 允许音乐创作与分发\n\n守卫语音：vortexxian / Unvanquished 团队\nTremulous 团队 / Chris McCarthy\nCC BY-SA 4.0 与 CC BY-SA 2.5\n已进行单声道、裁切、淡入淡出与电平适配。",
		HORIZONTAL_ALIGNMENT_LEFT,526,20,28,MUTED)
	draw_string(UI_FONT,Vector2(688,495),"引擎与接口",HORIZONTAL_ALIGNMENT_LEFT,-1,20,GOLD)
	draw_multiline_string(UI_FONT,Vector2(688,535),
		"Godot Engine 4.6 · MIT License\nKhronos OpenXR SDK · Apache License 2.0\n完整来源、版本和许可文本随安装包及项目发布材料提供。",
		HORIZONTAL_ALIGNMENT_LEFT,526,20,28,TEXT)
	page_button(LEGAL_BACK,"返回地图选择")
	draw_page_pointer()

func draw_mr_scene_choice() -> void:
	draw_rect(Rect2(Vector2.ZERO,SIZE),Color(.025,.04,.035,.91))
	if mr_scale_edit:
		draw_scale_editor()
		draw_mr_pointer()
		return
	draw_string(UI_FONT,Vector2(0,160),"实景扫描地图 · 选择主题",HORIZONTAL_ALIGNMENT_CENTER,1280,40,TEXT)
	draw_string(UI_FONT,Vector2(0,218),"使用当前平滑地图生成 · 摆放完成后双击右扳机开始",
		HORIZONTAL_ALIGNMENT_CENTER,1280,22,MUTED)
	for i in MR_BIOME_CARDS.size():
		draw_biome_card(MR_BIOME_CARDS[i],card_images[i+2],i,["沙漠","雨林","雪山"][i],
			["沙地 · 土房","植被 · 木制草棚","积雪 · 松树 · 石屋"][i])
	mr_button(MR_SCALE_BUTTON,"场景比例  %s   ·   修改" % mr_scale_text)
	draw_difficulty()
	draw_string(UI_FONT,Vector2(0,636),"右手射线指向 · 扳机选择    A · 重算地图",HORIZONTAL_ALIGNMENT_CENTER,1280,22,MUTED)
	draw_string(UI_FONT,Vector2(0,673),"左菜单键 · 返回地图",HORIZONTAL_ALIGNMENT_CENTER,1280,20,MUTED)
	draw_mr_pointer()

func draw_mr_pointer() -> void:
	if Rect2(Vector2.ZERO,SIZE).has_point(pointer):
		draw_circle(pointer,8,INK,true,-1.,true)
		draw_circle(pointer,5,TEXT,true,-1.,true)

func mr_button(rect: Rect2, text: String, enabled := true) -> void:
	var hovered := enabled and rect.has_point(pointer)
	var color := GOLD if hovered else MUTED if enabled else Color("#686f64")
	draw_rect(rect,Color("#414035") if hovered else Color("#202820"))
	draw_rect(rect,color,false,2.)
	draw_string(UI_FONT,rect.position+Vector2(0,rect.size.y*.5+8.),text,
		HORIZONTAL_ALIGNMENT_CENTER,rect.size.x,24,TEXT if enabled else color)

static func scale_key(index: int) -> Rect2:
	@warning_ignore("integer_division")
	return Rect2(700+index%3*152,225+(index/3)*86,134,70)

func draw_scale_editor() -> void:
	draw_string(UI_FONT,Vector2(113,165),"设定实景扫描比例",HORIZONTAL_ALIGNMENT_LEFT,-1,40,TEXT)
	draw_rect(Rect2(113,225,507,105),Color("#202820"))
	draw_string(UI_FONT,Vector2(140,294),mr_scale_draft if not mr_scale_draft.is_empty() else "—",
		HORIZONTAL_ALIGNMENT_LEFT,-1,42,TEXT)
	var valid_value := SceneScale.parse(mr_scale_draft) > 0.
	var range_text := "%s–%s" % [SceneScale.MIN,SceneScale.MAX]
	draw_string(UI_FONT,Vector2(113,368),"范围 %s · 默认 %s" % [range_text,SceneScale.DEFAULT] if valid_value
		else "请输入 %s 之间的数值" % range_text,
		HORIZONTAL_ALIGNMENT_LEFT,-1,23,MUTED if valid_value else GOLD)
	mr_button(SCALE_RESET,"恢复默认 %s" % SceneScale.DEFAULT)
	mr_button(SCALE_CANCEL,"取消")
	mr_button(SCALE_APPLY,"应用",valid_value)
	for i in SCALE_KEYS.size():
		mr_button(scale_key(i),SCALE_KEYS[i])
	draw_string(UI_FONT,Vector2(113,641),"比例越小，角色和街区在真实空间里越小。应用后再选场景。",
		HORIZONTAL_ALIGNMENT_LEFT,-1,23,MUTED)

func handle_scale_click() -> bool:
	if not mr_scale_edit:
		if not MR_SCALE_BUTTON.has_point(pointer):
			return false
		mr_scale_edit = true
		mr_scale_draft = mr_scale_text
		mr_scale_replace = true
	elif SCALE_CANCEL.has_point(pointer):
		mr_scale_edit = false
	elif SCALE_APPLY.has_point(pointer):
		var value := SceneScale.parse(mr_scale_draft)
		if value > 0.:
			mr_scale_text = mr_scale_draft
			mr_scale_edit = false
	elif SCALE_RESET.has_point(pointer):
		mr_scale_draft = str(SceneScale.DEFAULT)
		mr_scale_replace = true
	else:
		for i in SCALE_KEYS.size():
			if not scale_key(i).has_point(pointer):
				continue
			var key: String = SCALE_KEYS[i]
			if key == "退格":
				mr_scale_draft = mr_scale_draft.left(-1)
				mr_scale_replace = false
			else:
				if mr_scale_replace:
					mr_scale_draft = ""
					mr_scale_replace = false
				if key == "." and mr_scale_draft.is_empty():
					mr_scale_draft = "0"
				if mr_scale_draft.length() < 10 and (key != "." or not mr_scale_draft.contains(".")):
					mr_scale_draft += key
			break
	queue_redraw()
	return true

func draw_loading() -> void:
	var center := Vector2(640,351)
	draw_rect(Rect2(Vector2.ZERO,Vector2(SIZE)), Color("#101613"))
	draw_circle(center,112,Color("#161e18"),true,-1.0,true)
	draw_arc(center,91,0.,TAU,112,Color("#344239"),7,true)
	if progress > 0.0:
		draw_arc(center,91,-PI*.5,-PI*.5+TAU*progress,112,GOLD,7,true)
	var phase := turn*3.1-PI*.5
	draw_arc(center,108,phase,phase+.72,22,Color("#a3b9a0"),2.5,true)
	draw_string(UI_FONT,center+Vector2(-85,17),"%02d%%" % floori(progress*100),HORIZONTAL_ALIGNMENT_CENTER,170,46,TEXT)
	draw_string(UI_FONT,Vector2(0,220),"JAX'S WAR",HORIZONTAL_ALIGNMENT_CENTER,1280,25,MUTED)
	draw_string(UI_FONT,Vector2(0,528),status,HORIZONTAL_ALIGNMENT_CENTER,1280,40,TEXT)
	draw_multiline_string(UI_FONT,Vector2(80,579),detail,HORIZONTAL_ALIGNMENT_CENTER,1120,22,3,MUTED)

func draw_menu() -> void:
	draw_rect(Rect2(0,0,1280,6),GOLD)
	draw_rect(Rect2(0,0,1280,97),Color(0.06,.08,.06,.72))
	draw_rect(Rect2(896,97,384,703),Color(0.05,.08,.065,.86))
	draw_rect(Rect2(0,719,896,81),Color(0.06,.08,.06,.82))
	draw_rect(Rect2(0,710,896,1),Color("#b98f60"))
	draw_string(UI_FONT,Vector2(34,43),"JAX'S WAR    /    FIELD OPERATIONS",HORIZONTAL_ALIGNMENT_LEFT,-1,20,GOLD)
	draw_string(UI_FONT,Vector2(33,82),"JAX'S WAR",HORIZONTAL_ALIGNMENT_LEFT,-1,40,TEXT)
	draw_string(UI_FONT,Vector2(37,755),"侦察员  /  JAX",HORIZONTAL_ALIGNMENT_LEFT,-1,24,TEXT)
	draw_string(UI_FONT,Vector2(39,784),"多环境任务系统 · 待命",HORIZONTAL_ALIGNMENT_LEFT,-1,17,MUTED)
	if page == Page.MODES:
		draw_string(UI_FONT,Vector2(930,82),"选择地图来源",HORIZONTAL_ALIGNMENT_LEFT,-1,25,TEXT)
	else:
		var mode := "实景扫描地图" if page == Page.SCAN_SCENES else "预设关卡地图"
		draw_string(UI_FONT,Vector2(930,82),mode+"  /  选择主题",HORIZONTAL_ALIGNMENT_LEFT,-1,25,TEXT)
	if page == Page.MODES and card_images.size() >= 2:
		draw_card(PRESET_CARD,card_images[0],0,"预设关卡地图","固定三章 · VST 透视  →")
		draw_card(SCAN_CARD,card_images[1],1,"实景扫描地图",
			"扫描建图 · 实景透视  →" if mr_preview_only else "扫描地形 · 自适应生成  →")
		var legal_hover := LEGAL_LINK.has_point(pointer)
		draw_rect(LEGAL_LINK,Color("#2b342d") if legal_hover else Color("#151d18"))
		draw_rect(LEGAL_LINK,GOLD if legal_hover else Color("#77837a"),false,2.)
		draw_string(UI_FONT,LEGAL_LINK.position+Vector2(0,24),"隐私与鸣谢  →",
			HORIZONTAL_ALIGNMENT_CENTER,LEGAL_LINK.size.x,17,TEXT if legal_hover else MUTED)
	elif page != Page.MODES and card_images.size() >= 5:
		var descriptions := ["平地 · 低沙坡 · 土房","河流 · 木桥 · 热带草棚","陡坡 · 积雪 · 石屋"] if page == Page.PRESET_SCENES else \
			["沙地 · 土房 · 自适应街区","热带植被 · 木制草棚","积雪 · 松树 · 石屋"]
		for i in BIOME_CARDS.size():
			draw_biome_card(BIOME_CARDS[i],card_images[i+2],i,["沙漠","丛林","雪山"][i],descriptions[i])
		draw_difficulty()
	draw_string(UI_FONT,Vector2(934,717),"鼠标指向 · 左键确认" if desktop_input else "右手射线指向 · 扳机确认",HORIZONTAL_ALIGNMENT_LEFT,-1,18,MUTED)
	if page != Page.MODES:
		draw_string(UI_FONT,Vector2(934,753),"Esc · 返回地图选择" if desktop_input else "左菜单键 · 返回地图选择",HORIZONTAL_ALIGNMENT_LEFT,-1,18,MUTED)
	if Rect2(Vector2.ZERO,Vector2(SIZE)).has_point(pointer):
		draw_circle(pointer,8,INK,true,-1.,true)
		draw_circle(pointer,5,TEXT,true,-1.,true)

func draw_biome_card(rect: Rect2, image: Texture2D, index: int, title: String, caption: String) -> void:
	var hovered := rect.has_point(pointer)
	draw_texture_rect(image,rect,false,Color.WHITE)
	draw_rect(Rect2(rect.position+Vector2(0,116),Vector2(rect.size.x,68)),Color(.035,.055,.047,.88))
	draw_rect(rect,GOLD if hovered else Color("#9c8668"),false,5. if hovered else 2.)
	draw_string(UI_FONT,rect.position+Vector2(15,151),title,HORIZONTAL_ALIGNMENT_LEFT,-1,28,TEXT)
	draw_string(UI_FONT,rect.position+Vector2(15,176),caption,HORIZONTAL_ALIGNMENT_LEFT,-1,16,GOLD if hovered else MUTED)
	draw_string(UI_FONT,rect.position+Vector2(15,30),"%02d" % (index+1),HORIZONTAL_ALIGNMENT_LEFT,-1,19,TEXT)

func draw_card(rect: Rect2, image: Texture2D, index: int, title: String, caption: String) -> void:
	var hovered := rect.has_point(pointer)
	draw_texture_rect(image,rect,false)
	draw_rect(Rect2(rect.position+Vector2(0,178),Vector2(rect.size.x,96)),Color(.05,.08,.065,.83))
	draw_rect(rect,GOLD if hovered else Color("#b89a70"),false,5.0 if hovered else 2.0)
	draw_string(UI_FONT,rect.position+Vector2(17,226),title,HORIZONTAL_ALIGNMENT_LEFT,-1,35,TEXT)
	draw_string(UI_FONT,rect.position+Vector2(19,255),caption,HORIZONTAL_ALIGNMENT_LEFT,-1,19,GOLD)
	draw_string(UI_FONT,rect.position+Vector2(18,36),"0%d" % (index+1),HORIZONTAL_ALIGNMENT_LEFT,-1,22,TEXT)
