extends Node
## Owns cinematic time, input gates and all temporary rendering state.
const Intro := preload("res://game/mission_intro.gd")
const Stage := preload("res://game/result_stage.gd")
const Dashboard := preload("res://game/result_dashboard.gd")
const WorldDashboard := preload("res://game/result_dashboard_3d.gd")
enum Phase { PLAY, INTRO, INTRO_SKIP, INTRO_RETURN, RESULT_OUT, RESULT_IN, RESULT }
const INTRO_SECONDS := Intro.DURATION
const SKIP_FADE := .24
const INTRO_STREAMS := [
	preload("res://assets/audio/sfx/intro_rotor.wav"),
	preload("res://assets/audio/sfx/intro_parachute_wind.wav"),
	preload("res://assets/audio/sfx/intro_snowmobile.wav"),
]
const INTRO_LEVELS_DB := [-15.,-13.,-12.]
var game: Node3D
var phase := Phase.PLAY
var clock := 0.
var black := 0.
var result_ready := false
var camera: Camera3D
var saved_camera := Transform3D.IDENTITY
var saved_fov := 49.
var saved_far := 215.
var saved_near := .055
var saved_environment: Environment
var saved_origin := Transform3D.IDENTITY
var saved_scale := .05
var head_reference := Transform3D.IDENTITY
var result_head_reference := Transform3D.IDENTITY
var xr_saved := false
var intro: Intro
var skip_from := 0.
var return_seconds := 1.
var stage: Stage
var layer: CanvasLayer
var shade: ColorRect
var dashboard: Node
var shade_quad: MeshInstance3D
var sting: AudioStreamPlayer
var intro_sound: AudioStreamPlayer
var skip_volume_db := 0.

func _ready() -> void:
	camera = game.desktop.camera
	if game.vr_mode:
		dashboard = WorldDashboard.new()
		add_child(dashboard)
		dashboard.hide()
		shade_quad = overlay_quad(Vector2(2,2),.12,127)
		shade_quad.hide()
	else:
		layer = CanvasLayer.new()
		layer.layer = 35
		add_child(layer)
		dashboard = Dashboard.new()
		layer.add_child(dashboard)
		dashboard.hide()
		shade = ColorRect.new()
		shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		shade.color = Color(0,0,0,0)
		layer.add_child(shade)
		shade.hide()
	sting = AudioStreamPlayer.new()
	sting.bus = &"Effects"
	sting.volume_db = -7.
	add_child(sting)
	intro_sound = AudioStreamPlayer.new()
	intro_sound.bus = &"Effects"
	add_child(intro_sound)
	set_process(false)

func overlay_quad(size_: Vector2, distance: float, priority: int) -> MeshInstance3D:
	var mesh := QuadMesh.new()
	mesh.size = size_
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position.z = -distance
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = true
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.disable_fog = true
	mat.render_priority = priority
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	camera.add_child(node)
	return node

func busy() -> bool:
	return phase != Phase.PLAY

func lock_input() -> void:
	game.desktop.input_locked = true
	game.desktop.deactivate()
	game.desktop.prompt = false
	game.grenade_charging = false
	game.grenade_charge = 0.
	game.trigger_was_down = false
	game.grenades.show_preview(false)
	game.fx.guide(false,Vector3.ZERO,Vector3.ZERO,false)
	if game.vr_mode:
		var controls := game.desktop as SwanControls
		controls.hud.canvas.help_open = false
		controls.hud.present(false)
		controls.controller_guide.hide()

func save_view(cinematic_scale := true) -> void:
	saved_camera = camera.global_transform
	saved_fov = camera.fov
	saved_far = camera.far
	saved_near = camera.near
	saved_environment = camera.environment
	if game.vr_mode and not xr_saved:
		var controls := game.desktop as SwanControls
		saved_origin = controls.origin.global_transform
		saved_scale = controls.physical_scale
		if cinematic_scale:
			controls.set_physical_scale(1.)
			head_reference = controls.current_head_local_transform()
		xr_saved = true
	camera.near = .03
	camera.far = 600.

func view_at(pose: Transform3D) -> void:
	if game.vr_mode:
		var controls := game.desktop as SwanControls
		controls.origin.global_transform = pose*head_reference.affine_inverse()
	else:
		camera.global_transform = pose

func restore_view() -> void:
	camera.environment = saved_environment
	camera.fov = saved_fov
	camera.far = saved_far
	camera.near = saved_near
	if game.vr_mode and xr_saved:
		var controls := game.desktop as SwanControls
		controls.set_physical_scale(saved_scale)
		controls.origin.global_transform = saved_origin
		xr_saved = false
	elif not game.vr_mode:
		camera.global_transform = saved_camera

func begin_intro() -> void:
	if busy(): return
	game.audio.stop_music()
	save_view()
	lock_input()
	phase = Phase.INTRO
	clock = 0.
	intro = Intro.new()
	intro.biome = game.biome
	intro.field = game.arena
	game.add_child(intro)
	camera.environment = intro.environment()
	camera.fov = intro.fov()
	game.hero.hide()
	intro_sound.stream = INTRO_STREAMS[intro.biome]
	intro_sound.pitch_scale = 1.
	intro_sound.volume_db = -80.
	intro_sound.play()
	sample_intro(0.)
	set_black(1.)
	set_process(true)

func sample_intro(time: float) -> void:
	view_at(intro.sample(time))
	if not intro_sound.playing: return
	var gain := clampf(minf(time,INTRO_SECONDS-time),0.,1.)
	if intro.biome==Intro.SNOW:
		if intro.snow_motion<=0.:
			intro_sound.stop()
			return
		intro_sound.pitch_scale = lerpf(.70,1.05,intro.snow_motion)
		gain *= pow(intro.snow_motion,.65)
	intro_sound.volume_db = INTRO_LEVELS_DB[intro.biome]+linear_to_db(maxf(.001,gain))

func skip_intro() -> bool:
	if phase!=Phase.INTRO: return false
	phase = Phase.INTRO_SKIP
	skip_from = black
	skip_volume_db = intro_sound.volume_db
	clock = 0.
	return true

func _input(event: InputEvent) -> void:
	if not game.vr_mode and phase==Phase.INTRO and event is InputEventMouseButton and \
			event.button_index==MOUSE_BUTTON_LEFT and event.pressed and event.double_click:
		if skip_intro(): get_viewport().set_input_as_handled()

func return_from_intro(skipped: bool) -> void:
	set_black(1.)
	end_intro()
	phase = Phase.INTRO_RETURN
	return_seconds = .50 if skipped else 1.
	clock = 0.

func end_intro() -> void:
	if is_instance_valid(intro):
		intro.restore_horizon()
		intro.hide()
		intro.queue_free()
		intro = null
	intro_sound.stop()
	game.hero.show()
	restore_view()

func finish(won: bool, stats: Dictionary) -> void:
	if phase in [Phase.RESULT_OUT,Phase.RESULT_IN,Phase.RESULT]: return
	if phase in [Phase.INTRO,Phase.INTRO_SKIP]: end_intro()
	game.audio.stop_music()
	if game.vr_mode:
		var controls := game.desktop as SwanControls
		var head := controls.current_head_local_transform()
		# Snapshot while tracking and the camera still use the gameplay scale.
		result_head_reference = Transform3D(head.basis.orthonormalized(),head.origin*controls.physical_scale)
	save_view(false)
	lock_input()
	phase = Phase.RESULT_OUT
	clock = 0.
	result_ready = false
	dashboard.won = won
	dashboard.stats = stats.duplicate()
	dashboard.mission_name = game.biome_name()+(" · 地狱" if game.hell_mode else " · 简单")
	set_black(0.)
	set_process(true)

func show_result() -> void:
	stage = Stage.new()
	stage.won = dashboard.won
	game.add_child(stage)
	stage.sample(0.)
	if game.vr_mode:
		dashboard.reparent(stage,false)
		var report_panel := dashboard as Node3D
		report_panel.basis = Basis.IDENTITY
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("#09141d")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#a7bdc5")
	env.ambient_light_energy = .65
	camera.environment = env
	camera.fov = 34.
	if game.vr_mode:
		var controls := game.desktop as SwanControls
		controls.set_physical_scale(1.)
		controls.origin.global_transform = stage.xr_origin_from_head(result_head_reference)
	else:
		view_at(stage.camera_pose())
	dashboard.show()
	dashboard.refresh()
	sting.stream = preload("res://assets/audio/sfx/result_victory.wav") if dashboard.won else \
		preload("res://assets/audio/sfx/result_defeat.wav")
	sting.play()

func set_black(value: float) -> void:
	black = clampf(value,0.,1.)
	if game.vr_mode:
		(shade_quad.material_override as StandardMaterial3D).albedo_color = Color(0,0,0,black)
		shade_quad.visible = black>0.
	else:
		shade.color = Color(0,0,0,black)
		shade.visible = black>0.

func _process(delta: float) -> void:
	advance(delta)

func advance(delta: float) -> void:
	clock += delta
	match phase:
		Phase.INTRO:
			sample_intro(minf(clock,INTRO_SECONDS))
			set_black(maxf(1.-clock,clock-(INTRO_SECONDS-1.)))
			if clock>=INTRO_SECONDS:
				return_from_intro(false)
		Phase.INTRO_SKIP:
			set_black(lerpf(skip_from,1.,clock/SKIP_FADE))
			if intro_sound.playing:
				intro_sound.volume_db = skip_volume_db+linear_to_db(maxf(.001,1.-clock/SKIP_FADE))
			if clock>=SKIP_FADE: return_from_intro(true)
		Phase.INTRO_RETURN:
			set_black(1.-clock/return_seconds)
			if clock>=return_seconds:
				phase = Phase.PLAY
				game.audio.play_music()
				game.desktop.input_locked = false
				game.desktop.fire_consumed = true
				if game.vr_mode:
					var controls := game.desktop as SwanControls
					controls.stopped = false
					controls.reset_trigger()
					controls.hud.present(true)
					controls.controller_guide.show()
				else: game.desktop.activate()
				set_process(false)
		Phase.RESULT_OUT:
			set_black(clock)
			if clock>=1.:
				show_result()
				phase = Phase.RESULT_IN
				clock = 0.
		Phase.RESULT_IN:
			stage.sample(clock)
			set_black(1.-clock)
			if clock>=1.:
				phase = Phase.RESULT
				clock = 0.
				result_ready = true
				dashboard.result_ready = true
				dashboard.refresh()
				if game.vr_mode:
					(game.desktop as SwanControls).reset_trigger()
		Phase.RESULT:
			stage.sample(clock+1.)

func _exit_tree() -> void:
	# XR controls outlive the mission; never leave the menu at cinematic scale.
	if is_instance_valid(camera):
		if busy(): restore_view()
		if is_instance_valid(shade_quad): shade_quad.queue_free()
	if is_instance_valid(game.desktop):
		game.desktop.input_locked = false
		if game.vr_mode: game.desktop.controller_guide.show()

func cancel() -> void:
	if not busy(): return
	if phase in [Phase.INTRO,Phase.INTRO_SKIP]: end_intro()
	else: restore_view()
	if game.mission!=game.Mission.ACTIVE:
		game.audio.stop_music()
	phase = Phase.PLAY
	set_process(false)
	set_black(0.)
	dashboard.hide()
	if is_instance_valid(stage): stage.hide()
	sting.stop()
	intro_sound.stop()
	game.desktop.input_locked = false
