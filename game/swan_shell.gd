extends Node3D
## Shared menu and mission transitions; Swan keeps one XR session and rig.

const Screen := preload("res://game/swan_screen.gd")
const FrameGate := preload("res://game/swan_frame_gate.gd")
const MRSource := preload("res://game/mr_mesh_source.gd")
const MRLayout := preload("res://game/mr_layout.gd")
const MRArena := preload("res://game/mr_arena.gd")
const MeshPreview := preload("res://game/swan_mesh_preview.gd")
const MapStage := preload("res://game/mr_map_stage.gd")
const SceneBuilder := preload("res://game/mr_scene_builder.gd")
const SceneScale := preload("res://game/scene_scale.gd")
const LocalData := preload("res://game/local_data_policy.gd")
const MRWayfinding := preload("res://game/mr_wayfinding.gd")
const SPATIAL_PERMISSION := "com.picovr.permission.SPATIAL_DATA"
const DEBUG_SCAN_START := "user://start-mr-preview"
const MENU_PATH := "res://game/swan_menu_stage.tscn"
const MISSION_PATH := "res://game/swan_mission.tscn"
const MENU_MUSIC_PATH := "res://assets/audio/music/menu.wav"
const CARD_PATHS := [
	"res://assets/menu/vr.webp","res://assets/menu/mr.webp",
	"res://assets/menu/desert_reference.webp",
	"res://assets/menu/jungle_reference.webp",
	"res://assets/menu/snow_reference.webp",
]
const PANEL_METRES := Vector2(1.72,1.075)
const PANEL_DISTANCE_METRES := 1.55
const PANEL_MOVE_DEADZONE_M := .10
const PANEL_MOVE_SETTLE_M := .018
const PANEL_TURN_DEADZONE := deg_to_rad(8.)
const PANEL_TURN_SETTLE := deg_to_rad(.9)
const PANEL_FOLLOW_TIME := .32

enum Phase { LOADING, MENU, MISSION, MR_PREVIEW, MR_SELECT, MR_BUILD, MR_READY, FLOOR_CALIBRATION }
enum Mode { PRESET, SCAN }
var phase := Phase.LOADING
var loading_now := false
var controls: SwanControls
var scene_content: Node
var loading_view: SubViewport
var menu_view: SubViewport
var loading_ui: Screen
var menu_ui: Screen
var native_loading: OpenXRCompositionLayerQuad
var loading_panel: MeshInstance3D
var menu_panel: MeshInstance3D
var preview := false
var simulate_xr := false
var preview_window: TextureRect
var placed_panel := false
var menu_panel_anchor := Transform3D.IDENTITY
var menu_panel_moving := false
var menu_panel_turning := false
var loading_failed := false
var scene_cache: Dictionary[String,PackedScene] = {}
var return_requested := false
var selected_biome := 0
var hell_mode:=false
var measure_guard_cost := false
var profile_contact := false
var study_motion:=false
var selected_mode := Mode.PRESET
var menu_page := Screen.Page.MODES
var exported_mr_mesh := MRSource.EXPORTED_MESH
var live_mesh: Object
var entering_mr_preview := false
var mesh_preview: MeshPreview
var map_stage: MapStage
var live_epoch := -1
var live_revision := -1
var spatial_permission_result := -1
var mr_generation := 0
var preview_environment: Environment
var mr_notice := ""
var mr_notice_until := 0
var menu_music := AudioStreamPlayer.new()

func _ready() -> void:
	LocalData.purge_legacy_release_data()
	prepare_menu_music()
	preview = not OS.has_feature("android")
	if not preview or simulate_xr:
		controls = SwanControls.new()
		controls.desktop_preview = preview
		add_child(controls)
		controls.hud.present(false)
		controls.menu_pressed.connect(open_menu)
		controls.trigger_pressed.connect(confirm_card)
		controls.restart_pressed.connect(restart_mission)
		controls.stage_advance_requested.connect(advance_mr_stage)
		controls.floor_confirmed.connect(resume_from_floor_calibration)
	if not preview:
		if Engine.has_singleton("SwanMesh"):
			live_mesh = Engine.get_singleton("SwanMesh")
		get_tree().on_request_permissions_result.connect(spatial_permission_received)
		if controls.xr != null:
			controls.xr.pose_recentered.connect(invalidate_live_mr)
			controls.xr.session_stopping.connect(invalidate_live_mr)
	build_loading_ui()
	if not preview and OS.is_debug_build() and FileAccess.file_exists(DEBUG_SCAN_START) \
			and DirAccess.remove_absolute(DEBUG_SCAN_START) == OK:
		select_mode.call_deferred(Mode.SCAN)
		return
	# One-shot debug launch for reproducible measurements without controller
	# menu input. Placement, tracking, simulation and frame gates stay live.
	var benchmark := "user://start-vr-benchmark"
	if not preview and OS.is_debug_build() and FileAccess.file_exists(benchmark):
		var theme := FileAccess.get_file_as_string(benchmark).strip_edges()
		measure_guard_cost = theme.begins_with("profile-")
		theme = theme.trim_prefix("profile-")
		study_motion=theme.begins_with("probe-")
		theme=theme.trim_prefix("probe-")
		hell_mode=theme.begins_with("hell-")
		theme=theme.trim_prefix("hell-")
		profile_contact = measure_guard_cost and theme.begins_with("contact-")
		if profile_contact: theme = theme.trim_prefix("contact-")
		var index := ["desert","jungle","snow"].find(theme)
		if DirAccess.remove_absolute(benchmark) == OK and index >= 0:
			selected_mode = Mode.PRESET
			selected_biome = index
			load_phase.call_deferred(Phase.MISSION)
			return
	if preview and not simulate_xr:
		for arg in OS.get_cmdline_user_args():
			if arg == "--mr":
				selected_mode = Mode.SCAN
				menu_page = Screen.Page.SCAN_SCENES
				break
			var index := ["--desert","--jungle","--snow"].find(arg)
			if index >= 0:
				selected_biome = index
				load_phase.call_deferred(Phase.MISSION)
				return
	if preview:
		load_phase.call_deferred(Phase.MENU)
	elif controls.placed:
		load_phase.call_deferred(Phase.MENU)
	else:
		controls.floor_confirmed.connect(func(): load_phase.call_deferred(Phase.MENU),CONNECT_ONE_SHOT)

func prepare_menu_music() -> void:
	menu_music.name = "MenuMusic"
	menu_music.bus = &"Music"
	var imported := load(MENU_MUSIC_PATH) as AudioStreamWAV
	var loop := imported.duplicate() as AudioStreamWAV
	loop.loop_mode = AudioStreamWAV.LOOP_FORWARD
	loop.loop_begin = 0
	loop.loop_end = roundi(loop.get_length()*loop.mix_rate)
	menu_music.stream = loop
	add_child(menu_music)

static func phase_has_menu_music(value: Phase) -> bool:
	return value in [Phase.MENU,Phase.MR_SELECT]

func change_phase(value: Phase) -> void:
	phase = value
	var should_play := phase_has_menu_music(phase)
	if should_play and not menu_music.playing:
		menu_music.play()
	elif not should_play and menu_music.playing:
		menu_music.stop()

func build_loading_ui() -> void:
	loading_view = make_viewport(false)
	loading_ui = Screen.new()
	loading_ui.desktop_input = preview
	loading_view.add_child(loading_ui)
	if preview:
		var layer := CanvasLayer.new()
		layer.layer = 40
		add_child(layer)
		preview_window = TextureRect.new()
		preview_window.mouse_filter = Control.MOUSE_FILTER_IGNORE
		preview_window.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		preview_window.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		preview_window.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		layer.add_child(preview_window)
		preview_window.texture = loading_view.get_texture()
		return
	loading_panel = make_panel(loading_view)
	menu_panel = make_panel(null)
	native_loading = OpenXRCompositionLayerQuad.new()
	native_loading.name = "LoadingCompositorLayer"
	native_loading.quad_size = PANEL_METRES
	native_loading.hide()
	controls.origin.add_child(native_loading)
	native_loading.layer_viewport = loading_view

func make_viewport(scene_3d: bool) -> SubViewport:
	var viewport := SubViewport.new()
	viewport.size = Screen.SIZE
	viewport.disable_3d = not scene_3d
	viewport.own_world_3d = scene_3d
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	return viewport

func panel_material(priority: int) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.disable_fog = true
	material.no_depth_test = true
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.render_priority = priority
	return material

func make_panel(viewport: SubViewport) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = PANEL_METRES
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := panel_material(-90)
	if viewport != null:
		material.albedo_texture = viewport.get_texture()
	instance.material_override = material
	instance.hide()
	add_child(instance)
	return instance

static func panel_facing(head: Basis, mr_choice: bool) -> Basis:
	var forward := -head.z
	# MR players may be looking steeply down at the miniature scene.
	var limits := Vector2(-82.,82.) if mr_choice else Vector2(-42.,32.)
	var pitch := clampf(asin(clampf(forward.y,-1.,1.)),deg_to_rad(limits.x),deg_to_rad(limits.y))
	var yaw := PoseInput.facing_yaw(forward)
	if Vector2(forward.x,forward.z).length_squared() < .00001:
		yaw = atan2(-head.x.z,head.x.x)
	var direction := Basis(Vector3.UP,yaw)*Vector3(0,sin(pitch),-cos(pitch))
	return Basis.looking_at(direction,Vector3.UP)

func _panel_transform(anchor: Transform3D) -> Transform3D:
	var units := controls.units_per_metre()
	var pose := anchor.translated_local(Vector3.FORWARD*(PANEL_DISTANCE_METRES*units))
	return pose.scaled_local(Vector3.ONE*units)

func place_panels() -> void:
	var head := controls.current_head_transform()
	var mr_choice := phase == Phase.MR_SELECT
	var anchor := Transform3D(panel_facing(head.basis,mr_choice),head.origin)
	menu_panel_anchor = anchor
	menu_panel_moving = false
	menu_panel_turning = false
	var world_pose := _panel_transform(anchor)
	loading_panel.global_transform = world_pose
	menu_panel.global_transform = world_pose
	if native_loading != null:
		# Godot's compositor positions use metres in tracking space, rather
		# than XROrigin3D.world_scale's game units.
		var local := controls.origin.global_transform.affine_inverse()*world_pose
		native_loading.transform = Transform3D(local.basis.orthonormalized(),local.origin*controls.physical_scale)
	placed_panel = true

func _follow_menu_panel(delta: float) -> void:
	var head := controls.current_head_transform()
	var mr_choice := phase == Phase.MR_SELECT
	var target := panel_facing(head.basis,mr_choice).get_rotation_quaternion()
	var current := menu_panel_anchor.basis.get_rotation_quaternion()
	var shift_m := head.origin.distance_to(menu_panel_anchor.origin)*controls.physical_scale
	var angle := current.angle_to(target)
	# Once a threshold is crossed, follow almost to the centre before resting.
	var move_start := PANEL_MOVE_DEADZONE_M if mr_choice else PANEL_MOVE_SETTLE_M
	var turn_start := PANEL_TURN_DEADZONE if mr_choice else PANEL_TURN_SETTLE
	menu_panel_moving = shift_m > (PANEL_MOVE_SETTLE_M if menu_panel_moving else move_start)
	menu_panel_turning = angle > (PANEL_TURN_SETTLE if menu_panel_turning else turn_start)
	if not menu_panel_moving and not menu_panel_turning:
		return
	var weight := 1.-exp(-minf(delta,.05)/PANEL_FOLLOW_TIME)
	if menu_panel_moving:
		menu_panel_anchor.origin = menu_panel_anchor.origin.lerp(head.origin,weight)
	if menu_panel_turning:
		menu_panel_anchor.basis = Basis(current.slerp(target,weight))
	# Rotate around the filtered head, so large turns don't send the panel through the viewer.
	menu_panel.global_transform = _panel_transform(menu_panel_anchor)

func set_loading_visible(show: bool) -> void:
	loading_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS if show else SubViewport.UPDATE_DISABLED
	if preview:
		preview_window.visible = show or phase in [Phase.MENU,Phase.MR_SELECT]
		preview_window.texture = (loading_view if show else menu_view).get_texture() if preview_window.visible else null
		return
	var native := native_loading.is_natively_supported()
	native_loading.visible = show and native
	loading_panel.visible = show and not native
	menu_panel.visible = not show and phase in [Phase.MENU,Phase.MR_SELECT]
	if show:
		print("SWAN_LOADING_LAYER ", "OPENXR_QUAD" if native else "VIEWPORT")

func show_progress(amount: float, title: String) -> void:
	loading_ui.update_loading(amount,title,"画面将在准备就绪后显示" if preview else "请保持佩戴，画面将在准备就绪后显示")

func load_phase(target: Phase) -> void:
	if loading_now:
		return
	if headset_mr_preview_only() and selected_mode == Mode.SCAN and target == Phase.MISSION:
		target = Phase.MR_PREVIEW
	var previous := phase
	loading_now = true
	loading_failed = false
	return_requested = false
	entering_mr_preview = target == Phase.MR_PREVIEW
	change_phase(Phase.LOADING)
	if controls != null:
		controls.set_gameplay(false,true)
		controls.set_passthrough_enabled(true)
	if previous in [Phase.MISSION,Phase.MR_READY] and is_instance_valid(scene_content):
		if scene_content.presentation_active(): scene_content.presentation.cancel()
		scene_content.desktop.deactivate()
		scene_content.set_physics_process(false)
		scene_content.set_process(false)
	if not preview and controls.placed:
		place_panels()
	set_loading_visible(true)
	if live_epoch >= 0:
		stop_live_mr()
	show_progress(.04,"正在进入菜单" if target == Phase.MENU else
		"正在打开网格预览" if entering_mr_preview else
		"正在准备实景扫描任务" if selected_mode == Mode.SCAN else "正在准备预设关卡")
	await two_presented_frames()
	if is_instance_valid(scene_content):
		scene_content.queue_free()
		scene_content = null
		if controls != null:
			controls.arena = null
	if is_instance_valid(menu_view):
		if menu_panel != null:
			(menu_panel.material_override as StandardMaterial3D).albedo_texture = null
		menu_view.queue_free()
		menu_view = null
		menu_ui = null
	await get_tree().process_frame
	if entering_mr_preview:
		if not return_requested and await prepare_mr_preview():
			begin_mr_preview()
		elif return_requested:
			loading_now = false
			load_phase.call_deferred(Phase.MENU)
		entering_mr_preview = false
		return
	var path := MENU_PATH if target == Phase.MENU else MISSION_PATH
	var packed := await load_stage(path)
	if packed == null:
		fail_loading("无法读取场景资源。")
		return
	if target == Phase.MENU:
		await prepare_menu(packed)
	else:
		var mr_arena: OutpostArena
		if selected_mode == Mode.SCAN:
			mr_arena = await build_mr_arena()
			if mr_arena == null:
				if return_requested:
					loading_now = false
					load_phase.call_deferred(Phase.MENU)
				return
		scene_content = packed.instantiate()
		scene_content.measure_guard_cost = measure_guard_cost
		scene_content.study_motion=study_motion
		study_motion=false
		scene_content.hell_mode=hell_mode
		scene_content.profile_contact = profile_contact
		measure_guard_cost = false
		profile_contact = false
		if mr_arena != null:
			scene_content.biome = selected_biome
			scene_content.set_arena(mr_arena)
		else:
			scene_content.set_biome(selected_biome)
		add_child(scene_content)
		var mission_ready: bool = await scene_content.prepare_mission(controls,show_progress)
		if return_requested:
			loading_now = false
			load_phase.call_deferred(Phase.MENU)
			return
		if not mission_ready:
			var error: String = scene_content.prepare_error
			scene_content.queue_free()
			scene_content = null
			fail_loading(error)
			return
		if not preview:
			controls.frame_mission(scene_content.arena)
			place_panels()
	show_progress(.98,"正在稳定画面")
	if not await settle_frames(target):
		loading_now = false
		load_phase.call_deferred(Phase.MENU)
		return
	change_phase(target)
	loading_now = false
	if controls != null:
		controls.set_passthrough_enabled(target != Phase.MISSION or selected_mode == Mode.SCAN)
		controls.set_gameplay(phase == Phase.MISSION,false)
	set_loading_visible(false)
	if phase == Phase.MISSION:
		scene_content.launch_mission()
	else:
		print("JAX'S WAR MENU READY | ", "PC" if preview else "Swan")

func build_mr_arena() -> OutpostArena:
	if headset_mr_preview_only():
		return null
	var source := MRSource.new()
	show_progress(.24,"读取地形网格")
	await get_tree().process_frame
	var mesh := source.load_for_mission(controls == null,exported_mr_mesh)
	if mesh == null:
		fail_loading(source.error)
		return null
	var layout := MRLayout.new()
	show_progress(.33,"根据网格计算街区与登高路线")
	await get_tree().process_frame
	if not layout.solve_mesh(mesh,MRSource.FIXTURE_SEED):
		fail_loading(layout.error)
		return null
	var field := MRArena.new()
	field.layout = layout
	field.sample_scenery = preview
	field.theme_biome = selected_biome
	return field

func headset_mr_preview_only() -> bool:
	return not preview

func prepare_mr_preview() -> bool:
	if live_mesh == null or controls.xr == null or not controls.xr.is_initialized():
		fail_loading("头显未加载空间网格组件或 OpenXR。")
		return false
	if SPATIAL_PERMISSION not in OS.get_granted_permissions():
		spatial_permission_result = -1
		loading_ui.update_loading(.18,"等待空间数据授权","请在头显系统弹窗中允许空间数据访问")
		OS.request_permission(SPATIAL_PERMISSION)
		var deadline := Time.get_ticks_msec()+45000
		while spatial_permission_result < 0 and SPATIAL_PERMISSION not in OS.get_granted_permissions() \
				and not return_requested and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		if return_requested:
			return false
		if spatial_permission_result != 1 and SPATIAL_PERMISSION not in OS.get_granted_permissions():
			fail_loading("空间数据未授权。请允许本应用访问空间数据后重试。")
			return false
	var deadline := Time.get_ticks_msec()+15000
	while not xr_tracking() and not return_requested and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if return_requested:
		return false
	if not xr_tracking():
		fail_loading("头显未恢复追踪或游戏焦点。")
		return false
	if not live_mesh.get_status().get("supported",false):
		fail_loading("当前 OpenXR 运行时不支持 PICO 空间网格。")
		return false
	if not enable_passthrough():
		fail_loading("头显未能开启透视，请返回菜单后重试。")
		return false
	return true

func begin_mr_preview() -> void:
	XRServer.clear_reference_frame()
	mr_notice_until = 0
	controls.set_physical_scale(SceneScale.DEFAULT)
	controls.origin.transform = Transform3D.IDENTITY
	mesh_preview = MeshPreview.new()
	mesh_preview.name = "PicoSdkMeshPreview"
	# The bridge returns tracking-space metres; the camera uses world_scale.
	mesh_preview.scale = Vector3.ONE*controls.units_per_metre()
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR
	# OpenXR blends premultiplied color. Empty pixels must have zero RGB as well as alpha.
	world.environment.background_color = Color(0,0,0,0)
	preview_environment = world.environment
	mesh_preview.add_child(world)
	controls.origin.add_child(mesh_preview)
	map_stage = MapStage.new()
	add_child(map_stage)
	map_stage.configure(controls)
	live_mesh.begin_current_scan()
	live_mesh.set_enabled(true)
	live_epoch = int(live_mesh.get_status().epoch)
	live_revision = -1
	change_phase(Phase.MR_PREVIEW)
	loading_now = false
	controls.set_gameplay(false,false)
	set_loading_visible(false)
	controls.controller_guide.guide(false,Vector3.ZERO,Vector3.ZERO,false)
	controls.hud.present(true)
	print("SWAN_MR_PREVIEW_ENTER epoch=",live_epoch," scale=",mesh_preview.scale.x)
	update_mr_preview()

func update_mr_preview() -> void:
	if return_requested:
		load_phase(Phase.MENU)
		return
	if not xr_tracking():
		mesh_preview.hide()
		if map_stage != null and is_instance_valid(map_stage.overlay):
			map_stage.overlay.hide()
		controls.hud.set_prompt("追踪暂停","请恢复头显追踪")
		return
	live_mesh.tick(true)
	var state: Dictionary = live_mesh.get_status()
	if int(state.epoch) != live_epoch:
		load_phase(Phase.MENU)
		return
	if state.failed:
		print("SWAN_MR_PREVIEW_FAILED ",state.message)
		fail_loading("无法读取 PICO 空间网格，请返回菜单后重试。")
		return
	var show_map := phase == Phase.MR_PREVIEW
	mesh_preview.visible = show_map
	if int(state.revision) != live_revision:
		live_revision = int(state.revision)
		mesh_preview.replace_snapshot(live_mesh.get_snapshot(),live_epoch,live_revision)
	if is_instance_valid(map_stage.overlay):
		map_stage.overlay.visible = show_map
	if OS.is_debug_build() and FileAccess.file_exists("user://build-mr-map") \
			and DirAccess.remove_absolute("user://build-mr-map") == OK:
		build_scene_map()
	if OS.is_debug_build() and FileAccess.file_exists("user://advance-mr-stage") \
			and DirAccess.remove_absolute("user://advance-mr-stage") == OK:
		advance_mr_stage()
	if OS.is_debug_build() and phase == Phase.MR_SELECT:
		for biome in 3:
			var path := "user://select-mr-%d" % biome
			if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) == OK:
				prepare_mr_scene(biome)
				break
	if phase == Phase.MR_BUILD:
		return
	if phase == Phase.MISSION:
		return
	controls.stage_advance_enabled = phase == Phase.MR_READY or \
		(phase == Phase.MR_PREVIEW and map_stage.state in [MapStage.State.EXPLORING,MapStage.State.READY])
	if phase == Phase.MR_READY:
		controls.hud.set_prompt("场景已就绪","双击右扳机 · 开始游戏")
		return
	if phase == Phase.MR_SELECT:
		return
	var title := TacticalHUD.SCAN_TITLE
	var hint := TacticalHUD.SCAN_ACTION
	if map_stage.state == MapStage.State.READY:
		title = "场景地图已就绪"
		hint = "双击右扳机 · 选择场景"
	if Time.get_ticks_msec() < mr_notice_until:
		title = mr_notice.get_slice("\n",0)
		hint = "双击右扳机 · 重新选择场景"
	controls.hud.set_prompt(title,hint)

func build_scene_map() -> void:
	if live_epoch < 0 or phase != Phase.MR_PREVIEW or not xr_tracking() \
			or map_stage == null or map_stage.state != MapStage.State.EXPLORING:
		return
	var context: Dictionary = live_mesh.get_status().duplicate(true)
	if int(context.epoch) != live_epoch or return_requested:
		return
	context["head_y"] = controls.current_head_local_transform().origin.y*controls.physical_scale
	map_stage.request_build(live_mesh.get_snapshot(),context,LocalData.spatial_diagnostics_enabled())
	controls.stage_advance_enabled = false

func advance_mr_stage() -> void:
	if live_epoch < 0 or map_stage == null or not xr_tracking() or return_requested:
		return
	if phase == Phase.MR_PREVIEW:
		if map_stage.state == MapStage.State.EXPLORING:
			build_scene_map()
		elif map_stage.state == MapStage.State.READY:
			open_mr_scene_choice()
	elif phase == Phase.MR_READY and is_instance_valid(scene_content):
		change_phase(Phase.MISSION)
		controls.set_gameplay(true,false)
		(scene_content.get_node("MRWayfinding") as MRWayfinding).begin_guide()
		scene_content.launch_mission()
		print("SWAN_MR_GAME_STARTED biome=",selected_biome," generation=",mr_generation)

func open_mr_scene_choice() -> void:
	_close_mr_choice()
	menu_view = make_viewport(false)
	menu_ui = Screen.new()
	menu_ui.loading = false
	menu_ui.mr_scene_choice = true
	menu_ui.hell_mode=hell_mode
	menu_ui.desktop_input = preview
	for path: String in CARD_PATHS:
		menu_ui.card_images.append(load(path) as Texture2D)
	menu_view.add_child(menu_ui)
	change_phase(Phase.MR_SELECT)
	if menu_panel != null:
		(menu_panel.material_override as StandardMaterial3D).albedo_texture = menu_view.get_texture()
		(menu_panel.material_override as StandardMaterial3D).render_priority = 120
		place_panels()
	controls.set_gameplay(false,false)
	controls.hud.present(false)
	set_loading_visible(false)
	print("SWAN_MR_SCENE_CHOICE")

func _close_mr_choice() -> void:
	if menu_panel != null:
		menu_panel.hide()
		(menu_panel.material_override as StandardMaterial3D).albedo_texture = null
		(menu_panel.material_override as StandardMaterial3D).render_priority = -90
	if is_instance_valid(menu_view):
		menu_view.queue_free()
	menu_view = null
	menu_ui = null

func return_to_mr_map() -> void:
	mr_generation += 1
	_close_mr_choice()
	if is_instance_valid(scene_content):
		if scene_content.presentation_active(): scene_content.presentation.cancel()
		scene_content.set_process(false)
		scene_content.set_physics_process(false)
		scene_content.hide()
		scene_content.queue_free()
		scene_content = null
		controls.arena = null
	if mesh_preview != null:
		(mesh_preview.get_child(0) as WorldEnvironment).environment = preview_environment
		mesh_preview.show()
	controls.set_physical_scale(SceneScale.DEFAULT)
	change_phase(Phase.MR_PREVIEW)
	controls.set_gameplay(false,false)
	controls.hud.present(true)
	controls.controller_guide.guide(false,Vector3.ZERO,Vector3.ZERO,false)
	if map_stage != null:
		map_stage._set_indicator(false)
		if is_instance_valid(map_stage.overlay):
			map_stage.overlay.show()
		controls.stage_advance_enabled = map_stage.state in [MapStage.State.EXPLORING,MapStage.State.READY]
	set_loading_visible(false)

func _mr_scene_progress(amount: float, title: String, generation: int) -> void:
	if generation != mr_generation or map_stage == null:
		return
	map_stage.indicator.amount = amount
	map_stage.indicator.detail = title

func prepare_mr_scene(biome: int) -> void:
	if phase != Phase.MR_SELECT or map_stage.state != MapStage.State.READY:
		return
	var physical_scale := SceneScale.DEFAULT
	selected_biome = biome
	mr_generation += 1
	var generation := mr_generation
	var map: Dictionary = map_stage.output
	_close_mr_choice()
	change_phase(Phase.MR_BUILD)
	controls.set_gameplay(false,true)
	controls.controller_guide.guide(false,Vector3.ZERO,Vector3.ZERO,false)
	map_stage.indicator.title = "正在生成场景......"
	map_stage.indicator.failed = false
	map_stage._set_indicator(true)
	_mr_scene_progress(.05,"收缩摆放范围并规划路线",generation)
	set_loading_visible(false)
	var builder := SceneBuilder.new()
	var task := WorkerThreadPool.add_task(builder.run.bind(map))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	if generation != mr_generation or not is_inside_tree():
		return
	if builder.layout == null:
		_mr_scene_failed(builder.error)
		return
	var packed := await load_stage(MISSION_PATH)
	if generation != mr_generation:
		return
	if packed == null:
		_mr_scene_failed("无法加载任务资源")
		return
	var game := packed.instantiate()
	var field := MRArena.new()
	field.layout = builder.layout
	field.live_tracking_space = true
	field.render_live_terrain = true
	field.theme_biome = selected_biome
	field.cancelled = func(): return generation != mr_generation or return_requested
	game.biome = selected_biome
	game.hell_mode=hell_mode
	game.set_arena(field)
	(mesh_preview.get_child(0) as WorldEnvironment).environment = null
	mesh_preview.hide()
	map_stage.overlay.hide()
	game.hide()
	add_child(game)
	var success: bool = await game.prepare_mission(controls,_mr_scene_progress.bind(generation))
	if generation != mr_generation or return_requested:
		game.hide()
		game.queue_free()
		if controls.arena == field:
			controls.arena = null
		return
	if not success:
		var message: String = game.prepare_error
		game.hide()
		game.queue_free()
		await get_tree().process_frame
		if generation == mr_generation and not return_requested:
			_mr_scene_failed(message)
		return
	scene_content = game
	controls.set_physical_scale(physical_scale)
	var wayfinding := MRWayfinding.new()
	wayfinding.name = "MRWayfinding"
	wayfinding.configure(controls,field.layout.start,field.layout.goal)
	game.add_child(wayfinding)
	game.show()
	change_phase(Phase.MR_READY)
	controls.set_gameplay(false,false)
	controls.stage_advance_enabled = true
	map_stage._set_indicator(false)
	var route_m := 0.
	var course := field.mission_course()
	for i in range(1,course.size()):
		route_m += course[i-1].distance_to(course[i])*physical_scale
	var start_point := field.mission_start()
	var goal_point := field.mission_goal()
	var record := {"biome": selected_biome,"blocks": field.layout.blocks.size()+field.layout.sites.size(),
		"sites": field.layout.sites.size(),"links": field.layout.links.size(),
		"start_m": str(start_point*physical_scale),"goal_m": str(goal_point*physical_scale),
		"scale": physical_scale,"floor_y_m": map.floor_y,"max_block_height_m": 1.4,"max_deck_height_m": .7,
		"straight_m": Vector2(start_point.x-goal_point.x,start_point.z-goal_point.z).length()*physical_scale,
		"route_m": route_m,"district_groups":field.layout.district_groups.size(),
		"valley_gate":field.layout.valley_gate,"aerial_note":field.layout.aerial_note,
		"aerial_candidates":field.layout.aerial_evidence,
		"generation": generation,"inset_m": map.envelope.inset_m}
	if not map_stage.archive_dir.is_empty():
		var file := FileAccess.open(map_stage.archive_dir.path_join("场景摆放.json"),FileAccess.WRITE)
		if file != null:
			var archive := record.duplicate()
			var plots: Array[Dictionary] = []
			for site in field.layout.sites:
				var p := site.center*physical_scale
				plots.append({"center_m":[p.x,p.y,p.z],"height_above_floor_m":p.y-map.floor_y,
					"deck":site.deck,"template":site.template,"rotation":site.quarter*90})
			archive["street_blocks"] = plots
			archive["district_centers_m"] = field.layout.district_groups.map(func(group: PackedVector3Array):
				return Array(group).map(func(p: Vector3): return [p.x*physical_scale,p.y*physical_scale,p.z*physical_scale]))
			archive["course_m"] = Array(course).map(func(p: Vector3): return [p.x*physical_scale,p.y*physical_scale,p.z*physical_scale])
			file.store_string(JSON.stringify(archive,"\t"))
			file.close()
	print("SWAN_MR_SCENE_READY ",JSON.stringify(record))

func _mr_scene_failed(message: String) -> void:
	print("SWAN_MR_SCENE_FAILED ",message)
	return_to_mr_map()
	mr_notice = message
	mr_notice_until = Time.get_ticks_msec()+6000

func spatial_permission_received(permission: String, granted: bool) -> void:
	if permission == SPATIAL_PERMISSION:
		spatial_permission_result = int(granted)

func xr_tracking() -> bool:
	return controls.placed and controls.head_tracked() and controls.xr != null and \
		controls.xr.get_session_state() == OpenXRInterface.SESSION_STATE_FOCUSED

func enable_passthrough() -> bool:
	var active := controls.ensure_passthrough()
	print("SWAN_LIVE_MR_PASSTHROUGH active=",active,
		" blend=",controls.xr.environment_blend_mode)
	return active

func stop_live_mr() -> void:
	if live_epoch < 0 and mesh_preview == null and map_stage == null:
		return
	mr_generation += 1
	controls.stage_advance_enabled = false
	if mesh_preview != null:
		mesh_preview.hide()
		mesh_preview.queue_free()
		mesh_preview = null
	if map_stage != null:
		map_stage.stop()
		map_stage = null
	live_epoch = -1
	live_revision = -1
	if live_mesh != null:
		live_mesh.set_enabled(false)
	controls.set_physical_scale(SceneScale.DEFAULT)
	controls.origin.transform = controls.initial_placement
	controls.hud.present(false)
	if not preview and controls.placed:
		place_panels()

func invalidate_live_mr() -> void:
	if live_epoch >= 0:
		print("SWAN_LIVE_MR_ALIGNMENT_LOST epoch=",live_epoch)
		if mesh_preview != null:
			mesh_preview.hide()
		if map_stage != null and is_instance_valid(map_stage.overlay):
			map_stage.overlay.hide()
		return_requested = true

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		invalidate_live_mr()

func _exit_tree() -> void:
	if live_epoch >= 0 and live_mesh != null:
		live_mesh.set_enabled(false)

func fail_loading(message: String) -> void:
	var mr_failure := entering_mr_preview or phase == Phase.MR_PREVIEW
	if mr_failure or not preview:
		stop_live_mr()
		controls.set_gameplay(false,true)
		change_phase(Phase.LOADING)
		set_loading_visible(true)
	loading_failed = true
	loading_now = false
	var hint := "按 Esc 返回" if preview else "按左手柄菜单键返回"
	loading_ui.update_loading(0.0,"网格预览不可用" if mr_failure else "任务加载失败",message+"\n"+hint)
	print("MISSION_LOAD_FAILED | ",message)

func load_stage(path: String) -> PackedScene:
	if scene_cache.has(path):
		return scene_cache[path]
	if ResourceLoader.load_threaded_request(path,"PackedScene") != OK:
		return null
	var progress: Array = []
	while true:
		var status := ResourceLoader.load_threaded_get_status(path,progress)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			var scene := ResourceLoader.load_threaded_get(path) as PackedScene
			if scene != null:
				scene_cache[path] = scene
			return scene
		if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return null
		show_progress(.08+.14*float(progress[0]),"正在读取场景资源")
		await get_tree().process_frame
	return null

func prepare_menu(packed: PackedScene) -> void:
	show_progress(.41,"布置角色展示场景")
	await get_tree().process_frame
	menu_view = make_viewport(true)
	scene_content = packed.instantiate()
	menu_view.add_child(scene_content)
	scene_content.build_set()
	show_progress(.69,"准备角色动作")
	await get_tree().process_frame
	scene_content.build_scout()
	menu_ui = Screen.new()
	menu_ui.loading = false
	menu_ui.desktop_input = preview
	menu_ui.floor_calibration_available = controls != null
	menu_ui.mr_preview_only = headset_mr_preview_only()
	menu_ui.page = menu_page
	menu_ui.hell_mode=hell_mode
	for path: String in CARD_PATHS:
		menu_ui.card_images.append(load(path) as Texture2D)
	var layer := CanvasLayer.new()
	layer.layer = 1
	menu_view.add_child(layer)
	layer.add_child(menu_ui)
	if menu_panel != null:
		(menu_panel.material_override as StandardMaterial3D).albedo_texture = menu_view.get_texture()

func two_presented_frames() -> void:
	for i in 2:
		await get_tree().process_frame
		if DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw

func settle_frames(target: Phase) -> bool:
	# A monitor can be capped at 30/60 Hz; it has no headset tracking gate.
	if preview and not simulate_xr:
		await two_presented_frames()
		return true
	var gate := FrameGate.new()
	var started := Time.get_ticks_msec()
	var reported := started
	while true:
		await get_tree().process_frame
		var now := Time.get_ticks_msec()
		if return_requested:
			return false
		var tracking := preview or (controls.placed and controls.head_tracked() and controls.xr != null and
			controls.xr.get_session_state() == OpenXRInterface.SESSION_STATE_FOCUSED)
		var hz := controls.xr.display_refresh_rate if controls.xr != null else 72.0
		if gate.sample(Time.get_ticks_usec(),tracking,hz, target == Phase.MISSION and now-started > 8000) and now-started > 480:
			print("SWAN_FRAMES_STABLE samples=",gate.intervals.size()," refresh=",hz," wait_ms=",now-started,
				" stable_below_target=",gate.stable_below_target)
			return true
		if now-reported > 2000:
			var count := gate.intervals.size()
			print("SWAN_LOADING_WAIT tracking=",tracking," samples=",count,
				" average_ms=",0. if count == 0 else gate.intervals.reduce(func(a: float, b: float): return a+b,0.)/count)
			reported = now
		if not tracking:
			if loading_ui.status != "等待头显恢复":
				loading_ui.update_loading(.98,"等待头显恢复","请回到游戏，等待头戴追踪和系统焦点")
		elif now-started > 8000 and target == Phase.MISSION:
			if loading_ui.status != "画面尚未稳定":
				loading_ui.update_loading(.98,"画面尚未稳定","可以继续等待，或按左手柄菜单键返回")
		elif loading_ui.status != "正在稳定画面":
			show_progress(.98,"正在稳定画面")
	return false

func _process(delta: float) -> void:
	if live_epoch >= 0 and phase != Phase.LOADING:
		update_mr_preview()
		if phase != Phase.MR_SELECT:
			return
	if not preview and not placed_panel and controls != null and controls.placed:
		place_panels()
	if phase not in [Phase.MENU,Phase.MR_SELECT] or not is_instance_valid(menu_ui):
		return
	if phase in [Phase.MENU,Phase.MR_SELECT] and menu_panel != null and xr_tracking():
		_follow_menu_panel(delta)
	if preview:
		menu_ui.move_pointer(window_pointer())
	elif controls.pointer_enabled and controls.right.get_has_tracking_data():
		var start := controls.right.global_position
		var direction := PoseInput.aim_direction(controls.right.global_basis)
		var pointed := panel_ray(menu_panel.global_transform,start,direction)
		menu_ui.move_pointer(pointed)
		var hit := pointed.x >= 0.
		var end := menu_panel.to_global(panel_point(pointed)) if hit else \
			start+direction*(SwanControls.MISS_RAY_METRES*controls.units_per_metre())
		controls.controller_guide.guide(true,start,end,hit)
	else:
		menu_ui.move_pointer(Vector2(-1,-1))

static func panel_point(pixel: Vector2) -> Vector3:
	# The panel mesh and its local hit coordinates are both authored in metres.
	var xy := (pixel/Vector2(Screen.SIZE)-Vector2.ONE*.5)*PANEL_METRES
	return Vector3(xy.x,-xy.y,0.0)

static func panel_ray(panel: Transform3D, from: Vector3, direction: Vector3) -> Vector2:
	var local := panel.affine_inverse()
	var origin := local*from
	var line := (local.basis*direction).normalized()
	if line.z >= -.00001 or origin.z <= 0.0:
		return Vector2(-1,-1)
	var hit := origin-line*origin.z/line.z
	var uv := Vector2(hit.x,-hit.y)/PANEL_METRES+Vector2.ONE*.5
	return uv*Vector2(Screen.SIZE) if Rect2(0,0,1,1).has_point(uv) else Vector2(-1,-1)

func window_pointer() -> Vector2:
	var bounds := get_viewport().get_visible_rect()
	var factor := minf(bounds.size.x/Screen.SIZE.x,bounds.size.y/Screen.SIZE.y)
	return (get_viewport().get_mouse_position()-(bounds.size-Vector2(Screen.SIZE)*factor)*.5)/factor

func confirm_card() -> void:
	if phase == Phase.MENU and menu_ui.page == Screen.Page.SCAN_NOTICE:
		if Screen.NOTICE_BACK.has_point(menu_ui.pointer):
			menu_page = Screen.Page.MODES
			menu_ui.page = menu_page
			menu_ui.move_pointer(Vector2(-1,-1))
			menu_ui.queue_redraw()
		elif Screen.NOTICE_CONTINUE.has_point(menu_ui.pointer):
			save_spatial_notice()
			menu_page = Screen.Page.MODES
			load_phase(Phase.MR_PREVIEW)
		return
	if phase == Phase.MENU and menu_ui.page == Screen.Page.LEGAL:
		if Screen.LEGAL_BACK.has_point(menu_ui.pointer):
			menu_page = Screen.Page.MODES
			menu_ui.page = menu_page
			menu_ui.move_pointer(Vector2(-1,-1))
			menu_ui.queue_redraw()
		return
	if phase in [Phase.MR_SELECT,Phase.MENU] and menu_ui.pick_difficulty():
		hell_mode=menu_ui.hell_mode
		return
	if phase == Phase.MR_SELECT:
		if Screen.MR_RESCAN_BUTTON.has_point(menu_ui.pointer):
			map_stage.resume_scan()
			mr_notice_until = 0
			return_to_mr_map()
			return
		for i in Screen.MR_BIOME_CARDS.size():
			if Screen.MR_BIOME_CARDS[i].has_point(menu_ui.pointer):
				prepare_mr_scene(i)
				return
		return
	if phase != Phase.MENU:
		return
	if menu_ui.page == Screen.Page.MODES:
		if menu_ui.floor_calibration_available and Screen.FLOOR_CALIBRATION_BUTTON.has_point(menu_ui.pointer):
			restart_floor_calibration()
			return
		if Screen.LEGAL_LINK.has_point(menu_ui.pointer):
			menu_page = Screen.Page.LEGAL
			menu_ui.page = menu_page
			menu_ui.move_pointer(Vector2(-1,-1))
			menu_ui.queue_redraw()
			return
		match Screen.card_at(menu_ui.pointer):
			0: select_mode(Mode.PRESET)
			1: select_mode(Mode.SCAN)
	elif menu_ui.page in [Screen.Page.PRESET_SCENES,Screen.Page.SCAN_SCENES]:
		var selected := Screen.biome_at(menu_ui.pointer)
		if selected >= 0:
			selected_biome = selected
			load_phase(Phase.MISSION)

func restart_floor_calibration() -> void:
	if phase != Phase.MENU or loading_now or controls == null or controls.floor_confirming:
		return
	change_phase(Phase.FLOOR_CALIBRATION)
	set_loading_visible(false)
	menu_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	menu_ui.move_pointer(Vector2(-1,-1))
	controls.set_gameplay(false,false)
	controls.set_passthrough_enabled(true)
	controls.begin_floor_confirmation()

func resume_from_floor_calibration() -> void:
	if phase != Phase.FLOOR_CALIBRATION:
		return
	controls.set_gameplay(false,false)
	menu_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	change_phase(Phase.MENU)
	if not preview:
		place_panels()
	set_loading_visible(false)

func spatial_notice_accepted() -> bool:
	return LocalData.spatial_notice_accepted()

func save_spatial_notice() -> void:
	if not LocalData.accept_spatial_notice():
		push_warning("Could not persist the spatial-data notice acknowledgement")

func select_mode(mode: Mode) -> void:
	selected_mode = mode
	if mode == Mode.SCAN and headset_mr_preview_only():
		if not spatial_notice_accepted():
			menu_page = Screen.Page.SCAN_NOTICE
			menu_ui.page = menu_page
			menu_ui.move_pointer(Vector2(-1,-1))
			menu_ui.queue_redraw()
			return
		menu_page = Screen.Page.MODES
		load_phase(Phase.MR_PREVIEW)
		return
	menu_page = Screen.Page.SCAN_SCENES if mode == Mode.SCAN else Screen.Page.PRESET_SCENES
	menu_ui.page = menu_page
	menu_ui.move_pointer(Vector2(-1,-1))
	menu_ui.queue_redraw()

func open_menu() -> void:
	if phase in [Phase.MR_SELECT,Phase.MR_BUILD,Phase.MR_READY] or (phase == Phase.MISSION and live_epoch >= 0):
		return_to_mr_map()
		return
	if phase == Phase.MENU and is_instance_valid(menu_ui) and menu_ui.page != Screen.Page.MODES:
		menu_page = Screen.Page.MODES
		menu_ui.page = Screen.Page.MODES
		menu_ui.move_pointer(Vector2(-1,-1))
		menu_ui.queue_redraw()
	elif phase == Phase.MISSION or phase == Phase.MR_PREVIEW or loading_failed:
		if not loading_failed:
			menu_page = Screen.Page.MODES
		load_phase(Phase.MENU)
	elif phase == Phase.LOADING and (entering_mr_preview or loading_ui.status == "画面尚未稳定"):
		return_requested = true

func restart_mission() -> void:
	if phase!=Phase.MISSION or not is_instance_valid(scene_content): return
	if scene_content.skip_intro(): return
	if scene_content.can_restart() and (controls==null or controls.stopped):
		if live_epoch >= 0:
			var biome := selected_biome
			return_to_mr_map()
			open_mr_scene_choice()
			var generation := mr_generation+1
			await prepare_mr_scene(biome)
			if mr_generation==generation and phase==Phase.MR_READY:
				advance_mr_stage()
		else:
			load_phase(Phase.MISSION)

func _unhandled_input(event: InputEvent) -> void:
	if not preview:
		return
	if phase==Phase.MISSION and event is InputEventMouseButton and scene_content.restart_event(event):
		if scene_content.can_restart(): restart_mission()
		return
	if phase in [Phase.MENU,Phase.MR_SELECT] and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		menu_ui.move_pointer(window_pointer())
		confirm_card()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE:
			open_menu()
		elif event.physical_keycode == KEY_F5 and phase == Phase.MISSION:
			if scene_content.can_restart(): load_phase(Phase.MISSION)
		elif event.physical_keycode == KEY_F6:
			if phase == Phase.MENU:
				select_mode(Mode.SCAN)
			elif phase == Phase.MISSION:
				selected_mode = Mode.SCAN
				menu_page = Screen.Page.SCAN_SCENES
				load_phase(Phase.MENU)
