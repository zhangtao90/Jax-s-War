extends Node3D
## One canvas; three independent status surfaces expand inward and face the eyes.
const Canvas := preload("res://game/tactical_hud.gd")
const PHYSICAL_SIZE := Vector2(1.40,.875)
const PHYSICAL_DISTANCE := 1.08
var canvas:Canvas
var surface:SubViewport
var panel:MeshInstance3D
var requested_visible:=false
var status_panels: Array[MeshInstance3D] = []
var xr: XRInterface
var rendered_eye_midpoint := Vector3.ZERO

func _ready()->void:
	surface=SubViewport.new()
	surface.size=Vector2i(1440,900)
	surface.disable_3d=true
	surface.transparent_bg=true
	surface.render_target_update_mode=SubViewport.UPDATE_DISABLED
	add_child(surface)
	canvas=Canvas.new()
	canvas.xr_mode=true
	canvas.status_on_surfaces=true
	canvas.viewport_surface=surface
	surface.add_child(canvas)
	panel=MeshInstance3D.new()
	var mesh:=QuadMesh.new()
	mesh.size=PHYSICAL_SIZE
	panel.mesh=mesh
	var mat:=StandardMaterial3D.new()
	mat.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test=true
	mat.disable_fog=true
	mat.render_priority=126
	mat.albedo_texture=surface.get_texture()
	panel.material_override=mat
	panel.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(panel)
	for index in Canvas.STATUS_RECTS.size():
		var rect: Rect2 = Canvas.STATUS_RECTS[index]
		var status := MeshInstance3D.new()
		status.name = ["Performance","Health","Ammo"][index]
		var quad := QuadMesh.new()
		quad.size = rect.size/Canvas.SIZE*PHYSICAL_SIZE*Canvas.STATUS_SCALE
		status.mesh = quad
		var material := ShaderMaterial.new()
		material.shader = preload("res://game/hud_region.gdshader")
		material.render_priority = 126
		material.set_shader_parameter("hud_texture",surface.get_texture())
		material.set_shader_parameter("region",Vector4(rect.position.x/Canvas.SIZE.x,rect.position.y/Canvas.SIZE.y,
			rect.size.x/Canvas.SIZE.x,rect.size.y/Canvas.SIZE.y))
		status.material_override = material
		status.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var offset := (rect.get_center()/Canvas.SIZE-Vector2.ONE*.5)*PHYSICAL_SIZE
		# Keep the previous outer layout corner; growth extends toward view centre.
		var growth := rect.size/Canvas.SIZE*PHYSICAL_SIZE*(Canvas.STATUS_SCALE-Canvas.STATUS_OUTER_REFERENCE_SCALE)
		offset -= Canvas.STATUS_OUTER_DIRECTIONS[index]*growth*.5
		status.position = Vector3(offset.x,-offset.y,0.)
		add_child(status)
		# QuadMesh's front is local +Z; aim it at the camera's eye midpoint.
		status.basis = Basis.looking_at(Vector3(0,0,PHYSICAL_DISTANCE)-status.position,Vector3.UP,true)
		status_panels.append(status)
	_sync_surfaces()
	RenderingServer.frame_pre_draw.connect(_face_rendered_eyes)
	canvas.invalidate()

func set_units(units:float)->void:
	position=Vector3(0,0,-PHYSICAL_DISTANCE)*units
	scale=Vector3.ONE*units

func present(enabled:bool)->void:
	requested_visible=enabled
	visible=enabled or canvas.help_open
	_sync_surfaces()
	if visible:canvas.invalidate()

func set_prompt(title:String,action:String)->void:
	canvas.combat=false
	if canvas.prompt_title!=title or canvas.prompt_action!=action:
		canvas.prompt_title=title
		canvas.prompt_action=action
		canvas.invalidate()
	_sync_surfaces()

func toggle_help()->void:
	canvas.help_open=not canvas.help_open
	visible=requested_visible or canvas.help_open
	_sync_surfaces()
	canvas.invalidate()

func update_game(game:Node3D,stats:Dictionary)->void:
	canvas.game=game
	canvas.metrics=stats
	canvas.combat=game.mission==game.Mission.ACTIVE
	canvas.prompt_title="撤离成功" if game.mission==game.Mission.COMPLETE else "任务失败" if game.mission==game.Mission.LOST else ""
	canvas.prompt_action="双击右扳机 · 重新出发" if game.mission!=game.Mission.ACTIVE else ""
	_sync_surfaces()

func _sync_surfaces()->void:
	var status_visible := canvas.combat and not canvas.help_open
	panel.visible = not status_visible
	for status in status_panels:
		status.visible = status_visible

func _face_rendered_eyes()->void:
	if not is_visible_in_tree() or not canvas.combat or canvas.help_open or xr==null \
			or not xr.is_initialized() or xr.get_view_count()!=2:
		return
	# Match the renderer's inputs: world origin plus the two runtime view poses.
	# Passing the head camera here would apply its tracking pose a second time.
	var world_origin := XRServer.get_world_origin()
	var left_view := xr.get_transform_for_view(0,world_origin)
	var right_view := xr.get_transform_for_view(1,world_origin)
	rendered_eye_midpoint = (left_view.origin+right_view.origin)*.5
	if not rendered_eye_midpoint.is_finite():
		return
	var eye_local := to_local(rendered_eye_midpoint)
	for status in status_panels:
		var direction := eye_local-status.position
		if direction.length_squared()>.000001:
			status.basis = Basis.looking_at(direction,Vector3.UP,true)
