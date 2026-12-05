extends RefCounted
## Visual-only scenery outside the physical 50 m tile. The first ring uses
## the exact samples of the 64-cell visible floor so the shared edge seals.

const FADE_START := 25.0
const FADE_END := 53.0

static func opacity(at: Vector2) -> float:
	return 1.0-smoothstep(FADE_START,FADE_END,maxf(absf(at.x),absf(at.y)))

static func faded(color: Color, at: Vector2) -> Color:
	color.a = opacity(at)
	return color

static func faded_material(source: StandardMaterial3D) -> StandardMaterial3D:
	var material := source.duplicate() as StandardMaterial3D
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.vertex_color_use_as_albedo = true
	return material

static func water(snow: bool) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/biome_water.gdshader")
	mat.set_shader_parameter("glacial",snow)
	return mat

static func horizon_water(snow: bool) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://game/biome_horizon_water.gdshader")
	mat.set_shader_parameter("glacial",snow)
	return mat

static func perimeter(i: int, side_steps: int, radius: float) -> Vector2:
	var t := (2.*(i%side_steps)/side_steps-1.)*radius
	match floori(float(i)/side_steps)%4:
		0: return Vector2(-radius,t)
		1: return Vector2(t,radius)
		2: return Vector2(radius,-t)
		_: return Vector2(-t,-radius)

static func build(arena: Node3D, snow: bool) -> void:
	var decor := Node3D.new()
	decor.name = "DistantScenery"
	arena.add_child(decor)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var radii := [25.,28.,33.,42.,53.,76.,115.,190.]
	var last := 0
	var base := 0
	var prev_n := 0
	var coarse := FastNoiseLite.new()
	coarse.seed = 54971 if snow else 8171
	coarse.frequency = .048 if snow else .064
	for row in radii.size():
		var radius: float = radii[row]
		var n := 64 if row==0 else 32
		if not snow and row>=4: n=16
		for i in n*4:
			var p := perimeter(i,n,radius)
			var edge := p*25./radius
			var y: float = arena.height_at(edge.x,edge.y)
			var noise := coarse.get_noise_2dv(p)
			var ridge := .5+.5*sin(p.x*.071+p.y*.042+noise*3.4)
			var out := radius-25.
			var far := smoothstep(14.,53.,out)
			var tint: Color = arena._floor_color(edge.x,y,edge.y)
			if snow:
				# The low end of the existing slope opens into a glacial tarn;
				# higher, irregular ridges surround it in the distance.
				var valley := clampf((edge.x-edge.y+30.)/52.,0.,1.)
				var bank := -4.6+valley*15.+noise*2.5
				var peaks := 3.+(ridge*.75+absf(noise)*1.6)*24.
				y = lerpf(y,lerpf(bank,peaks,far),smoothstep(0.,8.,out))
				var scree := clampf((noise+.36)*1.3+ridge*.25,0.,1.)
				tint = tint.lerp(Color("#617078").lerp(Color("#e8f0f1"),scree),smoothstep(0.,7.,out))
			else:
				# Floodplain beyond both river mouths, backed by green foothills.
				var channel := 1.-smoothstep(2.,13.,absf(edge.x-arena.river_center(edge.y)))
				var bank := -.10+noise*2.6-channel*1.6
				y = lerpf(y,lerpf(bank,4.+ridge*13.+noise*12.,far),smoothstep(0.,6.,out))
				var mud := 1.-smoothstep(-.5,.65,y)
				var green := Color("#315942").lerp(Color("#68804b"),clampf(.43+noise,0.,1.))
				tint = tint.lerp(green.lerp(Color("#77694d"),mud*.9),smoothstep(0.,5.,out))
			st.set_color(faded(tint,p))
			st.set_uv(p*.24)
			st.add_vertex(Vector3(p.x,y,p.y))
		if row>0:
			for i in n*4:
				var j := (i+1)%(n*4)
				var a := last+(2*i if prev_n==2*n else i)
				var b := last+(2*j if prev_n==2*n else j)
				if prev_n==2*n:
					for k: int in [a,a+1,base+i,a+1,b,base+j,a+1,base+j,base+i]:
						st.add_index(k)
				else:
					for k: int in [a,b,base+i,b,base+j,base+i]:
						st.add_index(k)
		last = base
		base += n*4
		prev_n = n
	st.generate_normals()
	st.generate_tangents()
	# Reuse the actual inner tile's albedo, texture scale and vertex-color
	# convention. A white material makes the wetland rim a bright square.
	var mat := faded_material(arena.floor_material as StandardMaterial3D)
	var ground := MeshInstance3D.new()
	ground.name = "MountainCirque" if snow else "Floodplain"
	ground.mesh = st.commit()
	ground.material_override = mat
	if snow:
		var scree := ShaderMaterial.new()
		scree.shader = preload("res://game/distant_snow.gdshader")
		ground.material_override = scree
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	decor.add_child(ground)
	st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var level := -2.6 if snow else -.46
	for r: float in [25.,76.]:
		for i in 4:
			var p := perimeter(i,1,r)
			st.set_normal(Vector3.UP)
			st.set_uv(p)
			st.add_vertex(Vector3(p.x,level,p.y))
	for i in 4:
		var j := (i+1)%4
		for k: int in [i,j,i+4,j,j+4,i+4]: st.add_index(k)
	var pool := MeshInstance3D.new()
	pool.name = "GlacialTarn" if snow else "WetlandWater"
	pool.mesh = st.commit()
	pool.material_override = horizon_water(snow)
	pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	decor.add_child(pool)
