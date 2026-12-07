class_name TacticalHUD
extends Control
## Shared PC/XR canvas. Sparse combat gauges; explicit stage cues at eye centre.
const FONT := preload("res://assets/fonts/swan_chinese.ttf")
const PORTRAIT := preload("res://assets/menu/scout-hud.png")
const INK := Color("#0b1c24")
const WHITE := Color("#effcf7")
const CYAN := Color("#87dfd6")
const MUTED := Color("#9cb8be")
const AMBER := Color("#f2ba67")
const RED := Color("#fa685c")
const SIZE := Vector2(1440,900)
const STATUS_SCALE := .75 # 1.5 times the preceding half-size HUD.
const STATUS_OUTER_REFERENCE_SCALE := .5
const STATUS_OUTER_DIRECTIONS := [Vector2(-1,-1),Vector2(-1,1),Vector2(1,1)]
const STATUS_FILL := Color(.17,.25,.28,.22)
const STATUS_RECTS := [Rect2(38,36,264,143),Rect2(38,691,295,172),Rect2(985,703,417,160)]
const SCAN_TITLE := "环顾四周 · 扫描空间"
const SCAN_ACTION := "环境扫描完成后，双击右扳机建立场景地图"
var game:Node3D
var xr_mode:=false
var combat:=false
var help_open:=false
var prompt_title:=""
var prompt_action:=""
var metrics:Dictionary={}
var refresh:=0.
var last_rounds:=-1
var viewport_surface:SubViewport
var status_on_surfaces := false

func _ready()->void:
	mouse_filter=Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not xr_mode:
		RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(),true)

func invalidate()->void:
	queue_redraw()
	if viewport_surface!=null:viewport_surface.render_target_update_mode=SubViewport.UPDATE_ONCE

func _process(delta:float)->void:
	if viewport_surface!=null and not (viewport_surface.get_parent() as Node3D).is_visible_in_tree():return
	refresh-=delta
	if is_instance_valid(game) and game.hero!=null:
		if last_rounds!=game.weapon.rounds:
			last_rounds=game.weapon.rounds
			refresh=0.
		if not xr_mode:
			combat=game.mission==0
			help_open=game.desktop.prompt
			prompt_title="撤离成功" if game.mission==2 else "任务失败" if game.mission==1 else ""
			prompt_action="按 F5 重新出发" if game.mission!=0 else ""
			if not game.desktop.active and game.mission==0:
				prompt_title="准备就绪"
				prompt_action="点击鼠标左键 · 开始"
			var vp:=get_viewport().get_viewport_rid()
			metrics={"fps":Engine.get_frames_per_second(),"cpu":Performance.get_monitor(Performance.TIME_PROCESS)*1000.,
				"gpu":RenderingServer.viewport_get_measured_render_time_gpu(vp),"hz":90.}
	if refresh<=0. or not xr_mode:
		refresh=.1
		invalidate()

func label(at:Vector2,words:String,px:int=20,tint:Color=WHITE)->void:
	draw_string(FONT,at,words,HORIZONTAL_ALIGNMENT_LEFT,-1,px,tint)

func centre(at:Vector2,words:String,px:int,tint:Color=WHITE)->void:
	label(at-Vector2(FONT.get_string_size(words,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x*.5,0),words,px,tint)

func panel(rect:Rect2)->void:
	var a:=rect.position
	var b:=rect.end
	var points:=PackedVector2Array([a,a+Vector2(rect.size.x-16,0),Vector2(b.x,a.y+16),b,
		Vector2(a.x+16,b.y),Vector2(a.x,b.y-16)])
	draw_colored_polygon(points,Color(.025,.07,.09,.86))
	draw_polyline(PackedVector2Array([points[0],points[1],points[2],points[3],points[4],points[5],points[0]]),
		Color(.46,.78,.8,.38),1.2,true)
	draw_line(a+Vector2(0,14),a+Vector2(0,38),CYAN,3.,true)

func _draw()->void:
	if is_instance_valid(game) and game.presentation_active(): return
	var scale_factor:=size/SIZE
	draw_set_transform(Vector2.ZERO,0.,scale_factor)
	if combat and is_instance_valid(game) and not help_open:
		_status_transform(0,scale_factor)
		draw_performance()
		_status_transform(1,scale_factor)
		draw_health(game.hero.health)
		_status_transform(2,scale_factor)
		draw_ammo(game.weapon)
	draw_set_transform(Vector2.ZERO,0.,scale_factor)
	if not prompt_action.is_empty() and not help_open:
		var scanning := prompt_title == SCAN_TITLE
		panel(Rect2(270,327,900,194) if scanning else Rect2(365,327,710,194))
		if scanning:
			var at := Vector2(720,389)-Vector2(FONT.get_string_size(prompt_title,HORIZONTAL_ALIGNMENT_LEFT,-1,48).x*.5,0)
			draw_string_outline(FONT,at,prompt_title,HORIZONTAL_ALIGNMENT_LEFT,-1,48,1,WHITE)
			label(at,prompt_title,48)
		else:
			centre(Vector2(720,377),prompt_title,24,MUTED)
		centre(Vector2(720,447 if scanning else 441),prompt_action,30 if scanning else 42)
		draw_line(Vector2(637,478),Vector2(803,478),CYAN,3,true)
	if help_open:draw_help()
	if not xr_mode and is_instance_valid(game) and not help_open and game.desktop.pointer_inside():
		draw_set_transform(Vector2.ZERO)
		draw_pointer()

func _status_transform(index:int,scale_factor:Vector2)->void:
	if status_on_surfaces:
		draw_set_transform(Vector2.ZERO,0.,scale_factor)
		return
	var rect:Rect2=STATUS_RECTS[index]
	var anchor:=rect.position
	if index==1:anchor=Vector2(rect.position.x,rect.end.y)
	elif index==2:anchor=rect.end
	draw_set_transform(anchor*(1.-STATUS_SCALE)*scale_factor,0.,scale_factor*STATUS_SCALE)

func status_backplate(index:int)->void:
	draw_rect(STATUS_RECTS[index],STATUS_FILL)

func draw_performance()->void:
	var fps:=float(metrics.get("fps",0.))
	var hz:=maxf(1.,float(metrics.get("hz",90.)))
	status_backplate(0)
	label(Vector2(55,66),"FPS",19,MUTED)
	label(Vector2(118,70),"%02d"%roundi(fps),29,CYAN if fps>=hz*.9 else AMBER)
	label(Vector2(196,68),"/ %d"%roundi(hz),17,MUTED)
	for i in 2:
		var ms:=float(metrics.get("cpu" if i==0 else "gpu",0.))
		var y:=102.+i*39.
		label(Vector2(55,y),"CPU" if i==0 else "GPU",16,MUTED)
		label(Vector2(190,y),"%.1f ms"%ms,17)
		draw_rect(Rect2(108,y-9,70,5),Color(.2,.34,.37,.7))
		draw_rect(Rect2(108,y-9,70*clampf(ms*hz/1000.,0,1),5),CYAN if ms<1000./hz else AMBER)

func draw_health(hp:int)->void:
	status_backplate(1)
	draw_texture_rect(PORTRAIT,Rect2(48,693,111,111),false)
	label(Vector2(169,739),"侦察员",20)
	label(Vector2(169,768),"生命体征",16,MUTED)
	var tint:=CYAN if hp>=4 else AMBER if hp>=2 else RED
	for i in 6:
		var p:=Vector2(58+i*43,808)
		var points:=PackedVector2Array([p+Vector2(5,0),p+Vector2(35,0),p+Vector2(30,28),p+Vector2(0,28)])
		draw_colored_polygon(points,tint if i<hp else Color(.2,.29,.3,.7))

func segment_digit(at:Vector2,digit:int,scale_:float,tint:Color)->void:
	# Chamfered stencil numerals; vector geometry stays crisp in XR.
	var maps:=[63,6,91,79,102,109,125,7,127,111]
	var bars:=[Rect2(8,0,30,5),Rect2(36,5,5,33),Rect2(36,45,5,33),
		Rect2(8,78,30,5),Rect2(3,45,5,33),Rect2(3,5,5,33),Rect2(8,39,30,5)]
	for i in 7:
		if not (maps[digit] & (1<<i)):continue
		var r:Rect2=bars[i]
		var pts:=PackedVector2Array()
		for p:Vector2 in [r.position+Vector2(2,0),Vector2(r.end.x,r.position.y),
			r.end-Vector2(2,0),Vector2(r.position.x,r.end.y)]:
			p.x+=(83.-p.y)*.13
			pts.append(at+p*scale_)
		draw_colored_polygon(pts,tint)

func draw_ammo(weapon:Carbine)->void:
	status_backplate(2)
	draw_weapon_icon(Vector2(1008,765),weapon.kind)
	label(Vector2(1015,837),"A 切换" if xr_mode else "Q 切换",16,MUTED)
	label(Vector2(1134,733),weapon.title()+("  /  投掷" if weapon.kind==Carbine.Kind.GRENADE else "  /  弹匣"),17,MUTED)
	if weapon.kind==Carbine.Kind.GRENADE:
		var empty := not weapon.unlimited and weapon.rounds == 0
		label(Vector2(1134,795),"∞" if weapon.unlimited else "× %d"%weapon.rounds,40,RED if empty else AMBER)
		label(Vector2(1250,794),"20 m",25,MUTED)
		label(Vector2(1290,733),"4 秒引信",15,MUTED)
		label(Vector2(1134,827),"暂无手雷 · 击杀补充" if empty else
			"松开投掷" if game.grenade_charging else "按住提高弧线",18,RED if empty else CYAN)
		draw_rect(Rect2(1135,845,242,4),Color(.22,.3,.32))
		draw_rect(Rect2(1135,845,242*game.grenade_charge/1.2,4),AMBER)
		return
	var tint:=AMBER if weapon.loading() else RED if weapon.rounds<6 else WHITE
	segment_digit(Vector2(1131,750),floori(weapon.rounds/10.),.95,tint)
	segment_digit(Vector2(1181,750),weapon.rounds%10,.95,tint)
	label(Vector2(1254,816),"/ %d"%weapon.capacity,30,MUTED)
	if weapon.loading():
		draw_rect(Rect2(1135,845,242*weapon.progress(),3),AMBER)
		label(Vector2(1273,759),"换弹中",17,AMBER)
	else:
		var stride:=242./weapon.capacity
		for i in weapon.capacity:
			draw_rect(Rect2(1135+i*stride,845,stride-3,4),CYAN if i<weapon.rounds else Color(.22,.3,.32))

func draw_weapon_icon(at:Vector2,kind:int)->void:
	if kind==Carbine.Kind.GRENADE:
		draw_circle(at+Vector2(44,21),23,CYAN,true,-1,true)
		draw_rect(Rect2(at+Vector2(34,-11),Vector2(20,14)),CYAN)
		draw_polyline(PackedVector2Array([at+Vector2(40,-9),at+Vector2(69,-3),at+Vector2(74,28)]),WHITE,5,true)
	elif kind==Carbine.Kind.PISTOL:
		draw_colored_polygon(PackedVector2Array([at+Vector2(7,4),at+Vector2(66,4),at+Vector2(66,20),
			at+Vector2(36,20),at+Vector2(28,46),at+Vector2(10,46),at+Vector2(17,20),at+Vector2(7,20)]),CYAN)
		draw_rect(Rect2(at+Vector2(65,6),Vector2(28,11)),WHITE)
	else:
		draw_colored_polygon(PackedVector2Array([at+Vector2(0,7),at+Vector2(22,14),at+Vector2(27,6),
			at+Vector2(70,6),at+Vector2(70,21),at+Vector2(49,21),at+Vector2(54,41),at+Vector2(42,44),
			at+Vector2(35,21),at+Vector2(29,37),at+Vector2(21,32),at+Vector2(24,20),at+Vector2(0,25)]),CYAN)
		draw_rect(Rect2(at+Vector2(70,10),Vector2(27,6)),WHITE)

func controller_shape(at:Vector2,left_hand:bool)->void:
	var s:=-1. if left_hand else 1.
	var hull:=PackedVector2Array()
	for p:Vector2 in [Vector2(-70,-38),Vector2(-53,-75),Vector2(19,-93),Vector2(65,-66),
		Vector2(80,-19),Vector2(47,37),Vector2(31,139),Vector2(-10,168),Vector2(-40,135),Vector2(-46,38)]:
		hull.append(at+Vector2(p.x*s,p.y))
	draw_colored_polygon(hull,Color("#1d343f"))
	var outline:=hull.duplicate()
	outline.append(hull[0])
	draw_polyline(outline,Color("#70969f"),2,true)
	draw_circle(at+Vector2(-28*s,-36),22,INK)
	draw_circle(at+Vector2(-28*s,-36),15,Color("#527984"))
	for i in 2:
		var p:=at+Vector2((24+i*25)*s,-28-i*32)
		draw_circle(p,14,INK)
		centre(p+Vector2(0,6),["X","Y"][i] if left_hand else ["A","B"][i],17,CYAN)
	draw_line(at+Vector2(-26*s,63),at+Vector2(-21*s,104),CYAN,7,true)

func leader(from:Vector2,to:Vector2,words:String,right_align:=false)->void:
	var width:=FONT.get_string_size(words,HORIZONTAL_ALIGNMENT_LEFT,-1,19).x
	var end:=to+Vector2(-width-12 if right_align else width+16,-12)
	draw_polyline(PackedVector2Array([from,Vector2((from.x+end.x)*.5,end.y),end]),Color("#638d95"),1.5,true)
	draw_circle(from,3,CYAN)
	label(to+Vector2(-width if right_align else 8,-8),words,19)

func draw_help()->void:
	panel(Rect2(142,121,1156,644))
	label(Vector2(181,168),"行动指南",32)
	label(Vector2(1010,166),"X  /  收起指南" if xr_mode else "F1  /  收起指南",20,CYAN)
	draw_line(Vector2(181,191),Vector2(1257,191),Color("#345c65"),1,true)
	if xr_mode:
		controller_shape(Vector2(478,387),true)
		controller_shape(Vector2(952,387),false)
		centre(Vector2(478,264),"左手柄",23,CYAN)
		centre(Vector2(952,264),"右手柄",23,CYAN)
		leader(Vector2(506,351),Vector2(205,363),"摇杆 · 移动")
		leader(Vector2(429,327),Vector2(205,315),"Y · 蹲伏 / 起身")
		leader(Vector2(454,359),Vector2(205,424),"X · 按键指南")
		leader(Vector2(499,468),Vector2(205,494),"握键 · 冲刺")
		leader(Vector2(1001,327),Vector2(1235,369),"B · 换弹",true)
		leader(Vector2(976,359),Vector2(1235,426),"A · 切换武器",true)
		leader(Vector2(935,468),Vector2(1235,494),"射线 · 默认瞄准",true)
		leader(Vector2(974,297),Vector2(1235,311),"扳机 · 射击 / 确认",true)
		label(Vector2(202,603),"左菜单键  ·  返回菜单 / 上一阶段",22)
		label(Vector2(202,647),"右扳机双击  ·  跳过开场 / 扫描下一步 / 结算后重开",22,CYAN)
		label(Vector2(202,701),"左扳机、摇杆按下、右摇杆：未分配    系统键：PICO 系统功能",17,MUTED)
	else:
		var lines:=["WASD  移动        Shift  冲刺        C  蹲伏 / 起身",
			"默认瞄准 · 左键射击        Q 切换武器        R 换弹",
			"手雷：按住左键提高弧线 · 松开投掷 · 4 秒后爆炸",
			"双击左键  跳过开场 / 结算后重开        Esc  菜单",
			"方向键 / 滚轮  调整视角        Home  重置视角",
			"IJKL / UO  平移与升降镜头        F2 / F3  角色 / 动作",
			"F1  收起指南        F5  重开        F6  实景地图选择"]
		for i in lines.size():label(Vector2(208,263+i*62),lines[i],23,CYAN if i==0 else WHITE)

func draw_pointer()->void:
	var p:Vector2=game.desktop.pointer()
	var aimed:bool=game.desktop.active and game.mission==0
	var dark:bool=game.biome==2
	var tint:=INK if dark else CYAN
	if not aimed:
		draw_circle(p,4,WHITE if dark else INK,true,-1,true)
		draw_circle(p,2.2,tint,true,-1,true)
		return
	var gap:float=6.+game.weapon.bloom*15.+game.weapon.recoil.length()*30.
	for direction:Vector2 in [Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN]:
		draw_line(p+direction*gap,p+direction*(gap+9),WHITE if dark else INK,5,true)
		draw_line(p+direction*gap,p+direction*(gap+9),AMBER if game.aim_blocked else tint,2.2,true)
