class_name SwanControls
extends DesktopControls
## Physics uses game metres. XR tracking converts physical metres at the scene scale.

signal menu_pressed
signal trigger_pressed
signal restart_pressed
signal stage_advance_requested
signal floor_confirmed

const SceneScale := preload("res://game/scene_scale.gd")
const INITIAL_EYE_ABOVE_FLOOR_METRES := 1.65
const FLOOR_QUERY_TIMEOUT_MS := 3000
const NEAR_CLIP_METRES := .005
const FAR_CLIP_METRES := 50.0
const HUD := preload("res://game/swan_hud.gd")
const MISS_RAY_METRES := 2.0
const GUIDE_RADIUS_METRES := .0012
const GUIDE_HIT_RADIUS_METRES := .0042
const STICK_DEADZONE := .16
const BUTTON_THRESHOLD := .55
const TRIGGER_RELEASE := .38
const DOUBLE_TAP_MS := 440
const FLOOR_GRID_METRES := 4.0
const FLOOR_GRID_STEP_METRES := .25
const FLOOR_HAND_OFFSET_METRES := .10
const DEBUG_CONFIRM_FLOOR := "user://confirm-floor"
var origin: XROrigin3D
var left: XRController3D
var right: XRController3D
var xr: OpenXRInterface
var placed := false
var stopped := false
var hud: HUD
var status_text := "等待头戴追踪"
var hud_metrics:Dictionary={}
var pointer_enabled := false
var controller_guide: PulseFX
var mission_enabled := false
var transition := true
var trigger_down := false
var trigger_armed := false
var previous_tap_ms := -1
var desktop_preview := false
var initial_placement := Transform3D.IDENTITY
var stage_advance_enabled := false:
	set(value):
		if stage_advance_enabled != value:
			stage_advance_enabled = value
			reset_trigger()
var physical_scale := SceneScale.DEFAULT
var shot_tail_us := -1
var feedback_requests := Vector3i.ZERO # right onset / right decay / left hit
var floor_bridge: Object
var floor_query_started_ms := -1
var requested_play_area_mode := XRInterface.XR_PLAY_AREA_STAGE
var observed_play_area_mode := XRInterface.XR_PLAY_AREA_UNKNOWN
var floor_confirming := false
var floor_trigger_armed := false
var floor_adjust_metres := 0.0
var floor_source := "unavailable"
var floor_grid: MeshInstance3D
var floor_snap_active := false
var floor_prompt_centimetres := 999999
var floor_passthrough_active := false
var floor_vendor_passthrough := false
var floor_previous_blend_mode := XRInterface.XR_ENV_BLEND_MODE_OPAQUE
var passthrough_requested := true

func _haptics_ready(hand: XRController3D) -> bool:
	return not desktop_preview and active and not transition and xr != null and \
		xr.get_session_state()==OpenXRInterface.SESSION_STATE_FOCUSED and hand.get_has_tracking_data()

func shot_feedback() -> void:
	if _haptics_ready(right):
		right.trigger_haptic_pulse("haptic",175.,.83,.026,0.)
		feedback_requests.x += 1
		shot_tail_us = Time.get_ticks_usec()+22000

func hit_feedback() -> void:
	if _haptics_ready(left):
		left.trigger_haptic_pulse("haptic",85.,.42,.075,0.)
		feedback_requests.z += 1

func _ready() -> void:
	super._ready()
	origin = XROrigin3D.new()
	origin.name = "FixedXROrigin"
	add_child(origin)
	var head := XRCamera3D.new()
	head.name = "HeadPoseCamera"
	origin.add_child(head)
	camera = head
	camera.make_current()
	left = controller("left_hand", "grip")
	right = controller("right_hand", "aim")
	left.button_pressed.connect(left_button)
	right.button_pressed.connect(right_button)
	right.button_released.connect(right_button_released)
	controller_guide = PulseFX.new()
	controller_guide.name = "RightControllerGuide"
	add_child(controller_guide)
	hud = HUD.new()
	hud.name="TacticalHUD"
	head.add_child(hud)
	set_physical_scale(SceneScale.DEFAULT)
	if desktop_preview:
		head.rotation.x = -.34
		return
	xr = XRServer.find_interface("OpenXR") as OpenXRInterface
	if xr == null:
		push_error("SWAN_OPENXR_FAILED: runtime interface unavailable")
		status_text = "OpenXR 启动失败，请查看日志"
		return
	var floor_mode := requested_play_area_mode
	var floor_mode_supported := xr.supports_play_area_mode(floor_mode)
	var floor_mode_requested := floor_mode_supported and xr.set_play_area_mode(floor_mode)
	print("SWAN_PLAY_AREA_REQUEST ",JSON.stringify({
		"requested":"floor_stage",
		"supported":floor_mode_supported,
		"accepted":floor_mode_requested,
	}))
	if not xr.is_initialized() and not xr.initialize():
		push_error("SWAN_OPENXR_FAILED: runtime could not initialize")
		status_text = "OpenXR 启动失败，请查看日志"
		return
	var mode_before_retry := xr.get_play_area_mode()
	var stage_retry := mode_before_retry == floor_mode or xr.set_play_area_mode(floor_mode)
	print("SWAN_PLAY_AREA_POST_INIT ",JSON.stringify({
		"before":mode_before_retry,
		"accepted":stage_retry,
	}))
	hud.xr = xr
	if Engine.has_singleton("SwanMesh"):
		floor_bridge = Engine.get_singleton("SwanMesh")
	floor_query_started_ms = Time.get_ticks_msec()
	get_viewport().use_xr = true
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	xr.session_begun.connect(request_refresh)
	xr.session_focussed.connect(request_refresh)
	xr.session_stopping.connect(stop_floor_passthrough)
	xr.play_area_changed.connect(func(mode: int):
		print("SWAN_PLAY_AREA_CHANGED mode=",mode))
	xr.pose_recentered.connect(func(): print("SWAN_XR_RECENTER runtime reference changed"))
	request_refresh()
	print("SWAN_OPENXR_READY scale=",physical_scale," physics_world_scale=",origin.world_scale,
		" near_m=",camera.near*physical_scale," far_m=",camera.far*physical_scale,
		" play_area_mode=",xr.get_play_area_mode())

func set_physical_scale(value: float) -> void:
	physical_scale = value
	var units := units_per_metre()
	origin.world_scale = units
	camera.near = NEAR_CLIP_METRES*units
	camera.far = FAR_CLIP_METRES*units
	hud.set_units(units)
	controller_guide.guide_radius = GUIDE_RADIUS_METRES*units
	controller_guide.guide_hit_radius = GUIDE_HIT_RADIUS_METRES*units

func units_per_metre() -> float:
	return SceneScale.units_per_metre(physical_scale)

func controller(tracker_name: String, pose_name: String) -> XRController3D:
	var hand := XRController3D.new()
	hand.tracker = tracker_name
	hand.pose = pose_name
	origin.add_child(hand)
	return hand

func request_refresh() -> void:
	# Use the runtime's sustained VR budget, allowing its thermal governor
	# to manage clocks. BOOST is intended only for brief work.
	xr.set_cpu_level(OpenXRInterface.PERF_SETTINGS_LEVEL_SUSTAINED_HIGH)
	xr.set_gpu_level(OpenXRInterface.PERF_SETTINGS_LEVEL_SUSTAINED_HIGH)
	var rates := xr.get_available_display_refresh_rates()
	var selected := 0.
	var preferred := float(ProjectSettings.get_setting("xr/swan/preferred_refresh_hz",90.))
	for wanted in [preferred,72.,90.]:
		for available in rates:
			if absf(float(available)-wanted) < .5:
				selected = wanted
				break
		if selected > 0.:
			break
	if selected > 0.:
		xr.display_refresh_rate = selected
	print("SWAN_REFRESH ",JSON.stringify({"available":rates,"requested":selected,"actual":xr.display_refresh_rate}))

func _input(_event: InputEvent) -> void:
	pass

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		stop_floor_passthrough()

func _process(_delta: float) -> void:
	if xr != null:
		var play_area_mode := xr.get_play_area_mode()
		if play_area_mode != observed_play_area_mode:
			observed_play_area_mode = play_area_mode
			print("SWAN_PLAY_AREA_ACTIVE mode=",play_area_mode)
	var tracking := desktop_preview or head_tracked()
	if tracking and not placed and not floor_confirming:
		var floor_y_metres := NAN
		floor_source = "desktop" if desktop_preview else "eye_height_fallback"
		if not desktop_preview and floor_bridge != null:
			floor_bridge.tick_floor()
			var floor_state: Dictionary = floor_bridge.get_status()
			if bool(floor_state.get("floor_ready",false)):
				floor_y_metres = float(floor_state.floor_y)
				floor_source = str(floor_state.floor_source)
			elif bool(floor_state.get("floor_supported",false)) and \
					Time.get_ticks_msec()-floor_query_started_ms < FLOOR_QUERY_TIMEOUT_MS:
				status_text = "正在读取系统地面高度"
				return
		# Capture only the initial table placement, never the hero's position.
		initial_placement = initial_origin(current_head_local_transform(),physical_scale,floor_y_metres)
		origin.transform = initial_placement
		if desktop_preview:
			placed = true
		else:
			begin_floor_confirmation()
	var focused := desktop_preview or (xr != null and xr.get_session_state() == OpenXRInterface.SESSION_STATE_FOCUSED)
	if focused and placed and passthrough_requested and not desktop_preview and not floor_passthrough_active:
		start_floor_passthrough()
	if floor_confirming:
		pointer_enabled = false
		active = false
		status_text = "确认地面高度" if focused else "系统界面占用焦点"
		if focused and not floor_passthrough_active:
			start_floor_passthrough()
		if focused and OS.is_debug_build() and FileAccess.file_exists(DEBUG_CONFIRM_FLOOR) \
				and DirAccess.remove_absolute(DEBUG_CONFIRM_FLOOR) == OK:
			confirm_floor()
			return
		if focused and right.get_has_tracking_data():
			if floor_snap_active:
				snap_floor_to_hand()
			sample_floor_trigger(right.get_float("trigger"))
		else:
			floor_trigger_armed = false
		return
	pointer_enabled = not transition and placed and tracking and focused
	active = pointer_enabled and mission_enabled and not stopped and not input_locked and not hud.canvas.help_open
	if shot_tail_us >= 0:
		var now := Time.get_ticks_usec()
		if not _haptics_ready(right) or now-shot_tail_us>20000:
			shot_tail_us = -1
		elif now >= shot_tail_us:
			right.trigger_haptic_pulse("haptic",90.,.24,.020,0.)
			feedback_requests.y += 1
			shot_tail_us = -1
	status_text = "任务进行中" if active else "系统界面占用焦点" if not focused else "等待头戴追踪"
	if not pointer_enabled or not right.get_has_tracking_data() or hud.canvas.help_open:
		reset_trigger()
	else:
		sample_trigger(right.get_float("trigger"),Time.get_ticks_msec())
	if controller_guide.line.visible and (not pointer_enabled or not right.get_has_tracking_data()):
		controller_guide.guide(false, Vector3.ZERO, Vector3.ZERO, false)

static func initial_origin(local_head: Transform3D, scale_m := SceneScale.DEFAULT,
		floor_y_metres := NAN) -> Transform3D:
	var yaw := PoseInput.facing_yaw(-local_head.basis.z)
	var basis := Basis(Vector3.UP,-yaw)
	var eye := Vector3(-24,INITIAL_EYE_ABOVE_FLOOR_METRES*SceneScale.units_per_metre(scale_m),52)
	var placement := Transform3D(basis,eye-basis*local_head.origin)
	if is_finite(floor_y_metres):
		placement.origin.y = -floor_y_metres*SceneScale.units_per_metre(scale_m)
	return placement

static func floor_adjusted_origin(base: Transform3D, adjustment_metres: float,
		scale_m := SceneScale.DEFAULT) -> Transform3D:
	var adjusted := base
	# Moving the XR origin down makes the world-space Y=0 grid appear higher.
	adjusted.origin.y -= adjustment_metres*SceneScale.units_per_metre(scale_m)
	return adjusted

func begin_floor_confirmation() -> void:
	if floor_confirming:
		return
	# Reopening starts at the last confirmed floor, including manual changes.
	origin.transform = initial_placement
	pointer_enabled = false
	active = false
	reset_trigger()
	controller_guide.guide(false,Vector3.ZERO,Vector3.ZERO,false)
	floor_confirming = true
	floor_trigger_armed = false
	floor_snap_active = false
	floor_adjust_metres = 0.0
	floor_prompt_centimetres = 999999
	start_floor_passthrough()
	floor_grid = build_floor_grid()
	add_child(floor_grid)
	var head := current_head_transform().origin
	floor_grid.position = Vector3(head.x,0.,head.z)
	update_floor_prompt()
	hud.present(true)
	print("SWAN_FLOOR_CONFIRM_BEGIN source=",floor_source," origin=",initial_placement)

func build_floor_grid() -> MeshInstance3D:
	var grid := MeshInstance3D.new()
	grid.name = "FloorConfirmationGrid"
	var mesh := ImmediateMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.vertex_color_use_as_albedo = true
	material.disable_fog = true
	material.render_priority = 120
	var units := units_per_metre()
	var half := FLOOR_GRID_METRES*.5
	var lines := roundi(FLOOR_GRID_METRES/FLOOR_GRID_STEP_METRES)
	mesh.surface_begin(Mesh.PRIMITIVE_LINES,material)
	for index in lines+1:
		var offset := -half+index*FLOOR_GRID_STEP_METRES
		var major := index%4 == 0
		mesh.surface_set_color(Color(.33,.93,.86,.8 if major else .34))
		mesh.surface_add_vertex(Vector3(-half*units,.006*units,offset*units))
		mesh.surface_add_vertex(Vector3(half*units,.006*units,offset*units))
		mesh.surface_add_vertex(Vector3(offset*units,.006*units,-half*units))
		mesh.surface_add_vertex(Vector3(offset*units,.006*units,half*units))
	mesh.surface_end()
	grid.mesh = mesh
	grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return grid

func update_floor_prompt() -> void:
	var centimetres := roundi(floor_adjust_metres*100.)
	if centimetres == floor_prompt_centimetres:
		return
	floor_prompt_centimetres = centimetres
	var offset := ("+%d" % centimetres) if centimetres >= 0 else str(centimetres)
	hud.set_prompt("确认地面高度  %s cm" % offset,
		"按住 B 跟随右手柄 · 松开固定 · 扳机确认")

func snap_floor_to_hand() -> void:
	if not floor_confirming or not right.get_has_tracking_data():
		return
	var delta_metres := right.global_position.y/units_per_metre()-FLOOR_HAND_OFFSET_METRES
	if absf(delta_metres) < .0005:
		return
	floor_adjust_metres = clampf(floor_adjust_metres+delta_metres,-2.,2.)
	origin.transform = floor_adjusted_origin(initial_placement,floor_adjust_metres,physical_scale)
	update_floor_prompt()

func start_floor_passthrough() -> bool:
	if not passthrough_requested or floor_passthrough_active or xr == null or not xr.is_initialized():
		return floor_passthrough_active
	var alpha := XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND
	floor_previous_blend_mode = xr.environment_blend_mode
	if alpha in xr.get_supported_environment_blend_modes():
		xr.environment_blend_mode = alpha
		floor_passthrough_active = xr.environment_blend_mode == alpha
	if not floor_passthrough_active:
		floor_vendor_passthrough = xr.start_passthrough()
		floor_passthrough_active = floor_vendor_passthrough
	get_viewport().transparent_bg = floor_passthrough_active
	print("SWAN_GLOBAL_PASSTHROUGH active=",floor_passthrough_active,
		" blend=",xr.environment_blend_mode)
	return floor_passthrough_active

func ensure_passthrough() -> bool:
	passthrough_requested = true
	return start_floor_passthrough()

func set_passthrough_enabled(enabled: bool) -> void:
	passthrough_requested = enabled
	if enabled:
		start_floor_passthrough()
	else:
		stop_floor_passthrough()
		if xr != null and xr.is_initialized():
			xr.environment_blend_mode = XRInterface.XR_ENV_BLEND_MODE_OPAQUE
	print("SWAN_PASSTHROUGH_MODE requested=",enabled," active=",floor_passthrough_active,
		" blend=",xr.environment_blend_mode if xr != null else -1)

func stop_floor_passthrough() -> void:
	if not floor_passthrough_active and not floor_vendor_passthrough:
		get_viewport().transparent_bg = false
		return
	if xr != null and xr.is_initialized():
		if floor_vendor_passthrough:
			xr.stop_passthrough()
		if floor_previous_blend_mode in xr.get_supported_environment_blend_modes():
			xr.environment_blend_mode = floor_previous_blend_mode
	floor_vendor_passthrough = false
	floor_passthrough_active = false
	get_viewport().transparent_bg = false
	print("SWAN_GLOBAL_PASSTHROUGH_STOPPED")

func sample_floor_trigger(value: float) -> void:
	if floor_snap_active:
		floor_trigger_armed = false
		return
	if value <= TRIGGER_RELEASE:
		floor_trigger_armed = true
	elif floor_trigger_armed and value >= BUTTON_THRESHOLD:
		floor_trigger_armed = false
		confirm_floor()

func confirm_floor() -> void:
	if not floor_confirming:
		return
	floor_confirming = false
	floor_snap_active = false
	placed = true
	initial_placement = origin.transform
	if is_instance_valid(floor_grid):
		floor_grid.queue_free()
	floor_grid = null
	hud.present(false)
	reset_trigger()
	print("SWAN_FLOOR_CONFIRMED source=",floor_source," adjustment_m=",floor_adjust_metres,
		" origin=",initial_placement," head=",current_head_transform())
	floor_confirmed.emit()

func frame_mission(arena: OutpostArena) -> void:
	origin.transform = initial_placement
	if not arena.deferred_prepare():
		return
	# An imported mesh may have an arbitrary offset; only move the XR view.
	var area := arena.map_bounds()
	origin.position += Vector3(area.get_center().x+24.,arena.mission_start().y,area.end.y-25.)

func _head_pose() -> XRPose:
	var tracker := XRServer.get_tracker("head") as XRPositionalTracker
	return tracker.get_pose("default") if tracker != null else null

func head_tracked() -> bool:
	var pose_data := _head_pose()
	return pose_data != null and pose_data.has_tracking_data

func current_head_local_transform() -> Transform3D:
	var pose_data := _head_pose()
	if pose_data != null and pose_data.has_tracking_data:
		# XRCamera3D still has the previous world scale until the next pose signal.
		return pose_data.get_adjusted_transform()
	return camera.transform

func current_head_transform() -> Transform3D:
	return origin.global_transform*current_head_local_transform()

func left_button(action: String) -> void:
	print("SWAN_INPUT left ",action)
	if action == "menu_button" and placed and head_tracked() and xr != null and xr.get_session_state() == OpenXRInterface.SESSION_STATE_FOCUSED:
		menu_pressed.emit()
	elif action == "by_button" and active:
		crouched = not crouched
	elif action == "ax_button" and pointer_enabled and not input_locked:
		hud.toggle_help()
		reset_trigger()

func right_button(action: String) -> void:
	print("SWAN_INPUT right ",action)
	if floor_confirming and action == "by_button":
		floor_snap_active = true
		floor_trigger_armed = false
	elif active and not input_locked:
		match action:
			"ax_button": switch_requested = true
			"by_button": reload_requested = true

func right_button_released(action: String) -> void:
	if floor_confirming and action == "by_button":
		floor_snap_active = false
		update_floor_prompt()
		print("SWAN_FLOOR_PLACED_FROM_HAND adjustment_m=",floor_adjust_metres)

func reset_trigger() -> void:
	trigger_down = false
	trigger_armed = false
	previous_tap_ms = -1

func sample_trigger(value: float, time_ms: int) -> void:
	if value <= TRIGGER_RELEASE:
		trigger_down = false
		trigger_armed = true
	elif trigger_armed and not trigger_down and value >= BUTTON_THRESHOLD:
		trigger_down = true
		if stage_advance_enabled or (stopped and mission_enabled):
			if previous_tap_ms >= 0 and time_ms-previous_tap_ms <= DOUBLE_TAP_MS:
				previous_tap_ms = -1
				if stage_advance_enabled:
					stage_advance_requested.emit()
				else:
					restart_pressed.emit()
			else:
				previous_tap_ms = time_ms
		else:
			trigger_pressed.emit()

func set_gameplay(enabled: bool, loading: bool) -> void:
	shot_tail_us = -1
	stage_advance_enabled = false
	mission_enabled = enabled
	transition = loading
	active = false
	stopped = false
	pointer_enabled = false
	hud.canvas.help_open=false
	hud.present(enabled and not loading)
	crouched = false
	reload_requested = false
	switch_requested = false
	reset_trigger()

func trigger() -> bool:
	return active and right.get_has_tracking_data() and trigger_armed and right.get_float("trigger") >= BUTTON_THRESHOLD

func sprint() -> bool:
	return active and left.get_has_tracking_data() and left.get_float("grip") >= BUTTON_THRESHOLD

func move_intent() -> Vector3:
	if not active or not left.get_has_tracking_data():
		return Vector3.ZERO
	var stick := left.get_vector2("primary")
	var amount := stick.length()
	if amount <= STICK_DEADZONE:
		return Vector3.ZERO
	stick = stick.normalized()*clampf((amount-STICK_DEADZONE)/(1.-STICK_DEADZONE),0.,1.)
	return controller_ground_direction(stick,left.global_basis)

static func controller_ground_direction(stick: Vector2, pose_basis: Basis) -> Vector3:
	# OpenXR stick forward is +Y: rotate the full local vector, then flatten.
	var world := pose_basis.orthonormalized()*Vector3(stick.x,0,-stick.y)
	world.y = 0.
	return world.limit_length()

func update_controller_guide(world: World3D) -> Dictionary:
	if not pointer_enabled or not right.get_has_tracking_data():
		controller_guide.guide(false, Vector3.ZERO, Vector3.ZERO, false)
		return {}
	var from := right.global_position
	var direction := PoseInput.aim_direction(right.global_basis)
	var hit := MeshTargets.trace(world,from,from+direction*camera.far)
	var finish: Vector3 = hit.get("position",from+direction*(MISS_RAY_METRES*units_per_metre()))
	controller_guide.guide(true,from,finish,not hit.is_empty())
	return hit

func step_view(_delta: float, _subject: Vector3) -> void:
	pass

func deactivate() -> void:
	shot_tail_us = -1
	active = false
	stopped = true
	reload_requested = false
	switch_requested = false
	reset_trigger()

func update_hud(game: Node3D) -> void:
	if hud == null:
		return
	hud.update_game(game,hud_metrics)
