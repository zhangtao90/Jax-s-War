extends RefCounted
## Authored normalized silhouettes. The same builders serve fixed VR yards
## and measured MR corner plots. Draw batching uses one vertex-color material.
const HOUSES := [
	["风蚀门楼","双塔粮仓","采光作坊","遮阳市摊","高脚水塔","台阶驿馆","木架岗楼","拱顶库房","双坡修理铺"],
	["河岸长屋","双联谷仓","通风晒棚","织网集市","雨水高塔","梯台苗圃","树冠观察站","弧顶舟棚","双脊竹屋"],
	["岩壁门屋","双塔气象站","天窗车间","避雪站台","融雪水塔","阶梯石堡","山脊钟楼","拱顶雪库","双坡木屋"]]
const COVERS := ["编筐石垒","梯形路障","交叠木垛","断齿矮墙","条栅隔板","双端墩","阶梯垒袋","百叶屏障","斜撑挡板"]
const PROPS := ["束带货箱","储水罐","排烟炉","托盘货架","捆扎卷材","双轮推车","样品台","长凳","缆盘","工具柜","检修梯架","管束架","集水槽","信号桅杆","吊灯架"]
const TREES := [["枯叉树","椰枣树","伞冠金合欢"],["羽状棕榈","阔叶芭蕉","伞冠阔叶树"],["云杉","落叶松","覆雪冷杉"]]
const DISTRICTS := [["旧驿站","集市街","工坊院"],["河岸草棚","晒场街","苗圃院"],["旧石屋","缆站街","山脊工坊"]]
static var meshes:Dictionary={}
static var paint:StandardMaterial3D

class Builder:
	var st:=SurfaceTool.new()
	var wall:Color
	var dark:Color
	var beam:Color
	var roof:Color
	var light:Color
	var leaf:Color
	var metal:=Color("#566769").srgb_to_linear()
	var snow:bool
	func _init(theme:int) -> void:
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		snow=theme==2
		var pal:Array=[["#bc8152","#624b37","#79553a","#a66444","#e3c094","#72804a"],
			["#826244","#493d2a","#b99159","#708049","#c4a669","#345a36"],
			["#718089","#3a464e","#6e5145","#bfcbd1","#e7eff2","#314e48"]][theme]
		wall=Color(pal[0]).srgb_to_linear(); dark=Color(pal[1]).srgb_to_linear()
		beam=Color(pal[2]).srgb_to_linear(); roof=Color(pal[3]).srgb_to_linear()
		light=Color(pal[4]).srgb_to_linear(); leaf=Color(pal[5]).srgb_to_linear()
	func tri(a:Vector3,b:Vector3,c:Vector3,mid:Vector3,tint:Color) -> void:
		var n:=(c-a).cross(b-a)
		if n.length_squared()<1.e-14:return
		if n.dot((a+b+c)/3.-mid)<0.:
			var swap:=b;b=c;c=swap;n=-n
		n=n.normalized()
		for p:Vector3 in [a,b,c]:
			st.set_normal(n);st.set_color(tint);st.add_vertex(p)
	func solid(lower:Array,upper:Array,tint:Color) -> void:
		var n:=lower.size()
		var mid:=Vector3.ZERO
		for i in n:mid+=Vector3(lower[i])+Vector3(upper[i])
		mid/=2.*n
		for i in range(1,n-1):
			tri(lower[0],lower[i],lower[i+1],mid,tint)
			tri(upper[0],upper[i],upper[i+1],mid,tint)
		for i in n:
			var j:=(i+1)%n
			tri(lower[i],upper[i],upper[j],mid,tint)
			tri(lower[i],upper[j],lower[j],mid,tint)
	func box(p:Vector3,s:Vector3,tint:Color,tilt:=0.,yaw:=0.) -> void:
		var lo:=[];var hi:=[]
		var xf:=Basis(Vector3.UP,yaw)*Basis(Vector3.RIGHT,tilt)
		for v:Vector2 in [Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,1)]:
			lo.append(p+xf*(Vector3(v.x,-1,v.y)*s*.5))
			hi.append(p+xf*(Vector3(v.x,1,v.y)*s*.5))
		solid(lo,hi,tint)
	func rod(a:Vector3,b:Vector3,r:float,rt:float,tint:Color,n:=6,flat:=1.) -> void:
		var axis:=(b-a).normalized()
		var u:=axis.cross(Vector3.BACK if absf(axis.z)<.88 else Vector3.UP).normalized()
		var v:=axis.cross(u)*flat
		var lo:=[];var hi:=[]
		for i in n:
			var q:=u*cos(TAU*i/n)+v*sin(TAU*i/n)
			lo.append(a+q*r);hi.append(b+q*rt)
		solid(lo,hi,tint)
	func posts(h:float,w:float=.39) -> void:
		for x in [-w,w]:
			for z in [-.34,.34]:
				box(Vector3(x,h*.5,z),Vector3(.065,h,.07),beam)
	func gable(p:Vector3,w:float,d:float,rise:float,tint:Color) -> void:
		var lo:=[];var hi:=[]
		for v:Vector2 in [Vector2(-w*.5,0),Vector2(0,rise),Vector2(w*.5,0)]:
			lo.append(p+Vector3(v.x,v.y,-d*.5));hi.append(p+Vector3(v.x,v.y,d*.5))
		solid(lo,hi,tint)
	func detail(p:Vector3,s:Vector3) -> void:
		box(p,s,dark)
		box(p+Vector3(0,-s.y*.51,.012),Vector3(s.x*1.13,.028,.055),light)
	func house(id:int) -> void:
		match id:
			0:
				for x in [-.34,.34]:
					box(Vector3(x,.38,0),Vector3(.28,.76,.84),wall)
				box(Vector3(0,.80,0),Vector3(.98,.20,.90),roof)
				for x in [-.40,-.15,.15,.40]:box(Vector3(x,.95,0),Vector3(.13,.13,.83),wall)
			1:
				for x in [-.23,.23]:
					rod(Vector3(x,.02,0),Vector3(x,.77,0),.245,.22,wall,8,1.6)
					rod(Vector3(x,.77,0),Vector3(x,.97,0),.26,.045,roof,8,1.55)
				box(Vector3(0,.48,-.28),Vector3(.61,.26,.18),beam)
			2:
				box(Vector3(0,.32,0),Vector3(.89,.64,.85),wall)
				for x in [-.31,0.,.31]:
					gable(Vector3(x,.64,0),.34,.91,.27,roof)
					detail(Vector3(x,.45,.431),Vector3(.20,.19,.033))
			3:
				posts(.82);box(Vector3(0,.30,0),Vector3(.93,.14,.83),wall)
				box(Vector3(0,.73,-.18),Vector3(1.,.06,.61),roof,-.24)
				box(Vector3(0,.76,.21),Vector3(1.,.065,.55),light,.17)
				for x in [-.31,0.,.31]:box(Vector3(x,.45,0),Vector3(.20,.17,.52),beam)
			4:
				posts(.64,.28)
				box(Vector3(0,.58,0),Vector3(.92,.08,.88),beam)
				rod(Vector3(0,.62,0),Vector3(0,.95,0),.40,.42,metal,8)
				rod(Vector3(0,.95,0),Vector3(0,1.04,0),.44,.1,roof,8)
			5:
				for j in 3:
					box(Vector3(0,.14+j*.26,-j*.08),Vector3(.98-.17*j,.29,.91-.2*j),wall if j!=1 else beam)
				box(Vector3(0,.83,-.16),Vector3(.72,.07,.58),roof)
				detail(Vector3(-.13,.43,.29),Vector3(.24,.17,.04))
			6:
				posts(.94,.32)
				box(Vector3(0,.56,0),Vector3(.86,.09,.88),beam)
				for x in [-.39,.39]:box(Vector3(x,.72,0),Vector3(.06,.26,.84),wall)
				gable(Vector3(0,.92,0),1.,.99,.18,roof)
				for j in 5:box(Vector3(0,.08+j*.105,.38),Vector3(.27,.035,.07),beam)
			7:
				var lo:=[];var hi:=[]
				for i in 9:
					var a:=PI*i/8.
					var p:=Vector3(.48*cos(a),.80*sin(a),0)
					lo.append(p-Vector3.BACK*.46);hi.append(p+Vector3.BACK*.46)
				solid(lo,hi,roof)
				detail(Vector3(0,.24,.463),Vector3(.40,.48,.02))
			8:
				box(Vector3(0,.32,0),Vector3(.91,.64,.88),wall)
				gable(Vector3(0,.64,0),1.,.98,.31,roof)
				box(Vector3(.27,.88,-.16),Vector3(.12,.33,.16),dark)
				detail(Vector3(-.18,.33,.447),Vector3(.22,.33,.02))
		# Distinct themed facade: adobe lintels, bamboo lattice, snow caps.
		if id not in [3,4,6]:
			if snow:box(Vector3(0,.08,0),Vector3(.99,.14,.95),light)
			else:
				for x in [-.41,.41]:box(Vector3(x,.24,.40),Vector3(.048,.47,.065),beam)
		if id in [2,5,7,8]:
			for side:float in [-1.,1.]:
				for j in 3:
					box(Vector3((j-1)*.27,.35,side*.45),Vector3(.17,.16,.025),dark)
					box(Vector3((j-1)*.27,.25,side*.46),Vector3(.21,.035,.06),light)
		if id in [0,3,6]:
			for side:float in [-1.,1.]:
				rod(Vector3(side*.39,.55,-.29),Vector3(side*.22,.78,-.29),.027,.027,beam,4)
				rod(Vector3(side*.39,.55,.29),Vector3(side*.22,.78,.29),.027,.027,beam,4)
		if snow:
			# Alpine buildings: raised sill, stacked stone plinth, shutters
			# and overhanging drip edges stay inside the authored plot bounds.
			if id not in [0,3,4,6]:
				for side in [-1.,1.]:
					box(Vector3(0,.17,side*.43),Vector3(.92,.09,.08),dark)
					for x in [-.30,0.,.30]:
						box(Vector3(x,.10,side*.43),Vector3(.25,.15,.09),metal)
						box(Vector3(x,.46,side*.45),Vector3(.16,.18,.045),beam)
						box(Vector3(x,.56,side*.46),Vector3(.20,.04,.07),light)
			else:
				for side in [-1.,1.]:
					box(Vector3(0,.76,side*.38),Vector3(.94,.075,.11),light)
					for j in 3:box(Vector3((j-1)*.32,.67,side*.36),Vector3(.09,.16,.11),beam)
	func cover(id:int) -> void:
		match id:
			0:
				box(Vector3(0,.44,0),Vector3(.95,.88,.92),wall)
				for x in [-.36,-.12,.12,.36]:box(Vector3(x,.44,.47),Vector3(.04,.86,.04),metal)
			1:
				box(Vector3(0,.19,0),Vector3(1,.38,.99),wall)
				box(Vector3(0,.57,0),Vector3(.94,.70,.54),pale_tint())
			2:
				for j in 3:
					for z in [-.19,.19]:rod(Vector3(-.47,.17+j*.27,z),Vector3(.47,.17+j*.27,z),.157,.15,beam,5)
			3:
				box(Vector3(0,.29,0),Vector3(1,.58,.84),wall)
				for x in [-.39,0.,.38]:box(Vector3(x,.73,0),Vector3(.20,.30,.82),wall)
			4:
				for x in [-.42,-.21,0.,.21,.42]:box(Vector3(x,.46,0),Vector3(.15,.86,.43),beam)
				for y in [.25,.65]:box(Vector3(0,y,-.26),Vector3(.98,.12,.14),dark)
			5:
				for x in [-.37,.37]:box(Vector3(x,.47,0),Vector3(.23,.94,.81),wall)
				box(Vector3(0,.54,0),Vector3(.84,.26,.48),metal)
			6:
				for j in 3:
					for i in 3:box(Vector3((i-1)*.29,.14+j*.25,0),Vector3(.28,.24,.96-j*.21),roof)
			7:
				for x in [-.44,.44]:box(Vector3(x,.5,0),Vector3(.09,1.,.38),dark)
				for j in 4:box(Vector3(0,.15+j*.21,0),Vector3(.96,.12,.43),beam,.32)
			8:
				box(Vector3(0,.46,0),Vector3(.93,.83,.25),wall)
				for x in [-.37,.37]:rod(Vector3(x,.04,-.47),Vector3(x,.81,.04),.055,.05,beam,4)
	func pale_tint() -> Color:return light
	func prop(id:int) -> void:
		match id:
			0,9:
				box(Vector3(0,.44,0),Vector3(.90,.88,.81),wall)
				for j in 3:
					if id==9:box(Vector3(0,.20+j*.25,.42),Vector3(.79,.18,.045),metal)
					else:box(Vector3((j-1)*.31,.46,0),Vector3(.055,.91,.86),beam)
			1,2:
				rod(Vector3(0,.04,0),Vector3(0,.76,0),.40,.36,metal if id==1 else dark,8)
				if id==1:rod(Vector3(0,.76,0),Vector3(0,.88,0),.37,.16,metal,8)
				else:
					box(Vector3(0,.34,.35),Vector3(.36,.25,.09),beam)
					rod(Vector3(.17,.76,0),Vector3(.17,1.13,0),.09,.09,metal,5)
			3,6,7:
				for x in [-.37,.37]:
					for z in [-.31,.31]:box(Vector3(x,.25,z),Vector3(.095,.50,.09),beam)
				box(Vector3(0,.51,0),Vector3(.97,.09,.83),wall)
				if id==7:box(Vector3(0,.78,-.36),Vector3(.93,.41,.09),beam)
				elif id==3:
					for x in [-.34,.34]:box(Vector3(x,.76,0),Vector3(.10,.48,.75),dark)
					box(Vector3(0,.98,0),Vector3(.97,.075,.82),roof)
				else:
					for x in [-.25,0.,.25]:rod(Vector3(x,.56,0),Vector3(x,.82,0),.09,.07,metal,5)
			4,11:
				for j in (4 if id==11 else 3):
					var x:float=(j-1.5)*.20 if id==11 else (j-1)*.29
					rod(Vector3(x,.25,-.44),Vector3(x,.25,.44),.09 if id==11 else .14,.09 if id==11 else .14,metal if id==11 else roof,5)
				if id==4:rod(Vector3(0,.50,-.43),Vector3(0,.50,.43),.14,.14,roof,5)
				for z in [-.28,.28]:box(Vector3(0,.08,z),Vector3(.97,.12,.13),beam)
			5:
				box(Vector3(0,.48,0),Vector3(.72,.25,.71),wall)
				for x in [-.43,.43]:
					rod(Vector3(x-.045,.27,.12),Vector3(x+.045,.27,.12),.22,.22,dark,8)
					rod(Vector3(x*.8,.48,0),Vector3(x*.8,.67,-.49),.042,.04,beam,4)
			8:
				for z in [-.29,.29]:rod(Vector3(0,.39,z-.045),Vector3(0,.39,z+.045),.38,.38,beam,8)
				rod(Vector3(0,.39,-.27),Vector3(0,.39,.27),.23,.23,dark,7)
			10:
				for x in [-.33,.33]:rod(Vector3(x,0,-.38),Vector3(x,.98,.22),.06,.06,beam,4)
				for j in 5:box(Vector3(0,.12+j*.18,-.30+j*.11),Vector3(.69,.06,.09),light)
			12:
				box(Vector3(0,.22,0),Vector3(.96,.35,.78),wall)
				for z in [-.35,.35]:box(Vector3(0,.53,z),Vector3(.97,.33,.08),metal)
				for x in [-.44,.44]:box(Vector3(x,.53,0),Vector3(.08,.33,.70),metal)
			13,14:
				box(Vector3(0,.12,0),Vector3(.65,.24,.63),wall)
				rod(Vector3(0,.20,0),Vector3(0,1.05,0),.08,.045,beam,5)
				if id==13:
					for y in [.79,1.01]:box(Vector3(0,y,0),Vector3(.77,.04,.04),metal)
				else:
					box(Vector3(.17,.97,0),Vector3(.39,.055,.07),beam)
					box(Vector3(.32,.78,0),Vector3(.20,.29,.21),light)
	func tree(id:int) -> void:
		rod(Vector3.ZERO,Vector3(.055,.77,0),.066,.031,beam,5)
		for j in (7 if id==1 else 5):
			var a:=j*2.40
			var d:=Vector3(cos(a),0,sin(a))
			var base:=Vector3(.03,.42+j*.041,0)
			var tip:=base+d*(.32+.05*sin(j))+Vector3.UP*.25
			rod(base,tip,.038,.014,beam,4)
			if id==0:
				rod(tip,tip+d*.10+Vector3.UP*.16,.022,.004,beam,4)
			elif id==1:
				tri(tip,base+d*.17+d.cross(Vector3.UP)*.13,tip+d*.17-Vector3.UP*.22,base,leaf)
			else:
				rod(tip-Vector3.UP*.07,tip+Vector3.UP*.10,.23,.09,leaf,5)

static func mesh(theme:int,group:int,id:int)->ArrayMesh:
	var key:=Vector3i(theme,group,id)
	if not meshes.has(key):
		var b:=Builder.new(theme)
		match group:
			0:b.house(id)
			1:b.cover(id)
			2:b.prop(id)
			3:b.tree(id)
		b.st.index()
		meshes[key]=b.st.commit()
	return meshes[key]

static func material()->StandardMaterial3D:
	if paint==null:
		paint=StandardMaterial3D.new()
		paint.vertex_color_use_as_albedo=true
		paint.roughness=.93
		paint.cull_mode=BaseMaterial3D.CULL_DISABLED
	return paint
