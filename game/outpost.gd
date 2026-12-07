extends Node3D

const EnemyStream := preload("res://game/enemy_stream.gd")
const Biomes := preload("res://game/biome_arena.gd")
const VIEW_CENTER := Vector3(0, .33, .42)
const RANGE := 34.0
const WALK_SPEED := 2.35
const CROUCH_SPEED := 1.05
const SPRINT_SPEED := 4.55
const FOLLOW_HALF := Vector2(2.8, 2.2)
const FOLLOW_RATE := 1.9
const DISTANT_STEP := .15
const HELL_START_GRENADES := 8
const INSPECT_CLIPS: Array[StringName] = [&"idle", &"walk", &"run", &"crouch_idle", &"crouch_walk", &"scan"]

enum Mission { ACTIVE, LOST, COMPLETE }

@export var vr_mode := false
@export var shell_managed := false
@export_enum("沙漠","雨林","雪山") var biome := 0
var arena: OutpostArena = OutpostArena.new()
var desktop: DesktopControls
var fx := PulseFX.new()
var audio := OutpostAudio.new()
var weapon := Carbine.new()
var weapons: Array[Carbine] = [weapon,Carbine.new(Carbine.Kind.PISTOL),Carbine.new(Carbine.Kind.GRENADE)]
var weapon_index := 0
var trigger_was_down := false
var grenade_charging := false
var grenade_charge := 0.0
var grenades: Node3D
var hero: OutpostActor
var guards: Array[GuardBrain] = []
var mission := Mission.ACTIVE
var elapsed := 0.0
var aim_hit: Dictionary = {}
var aim_blocked := false
var stride_label := "WALK"
var last_hearing_radius := 0.0
var signal_flash := 0.0
var banner := ""
var motion_preview := -1
var preview_actor: OutpostActor
var saved_clip: StringName
var saved_phase := 0.0
var saved_clip_speed := 1.0
var scene_follow := Vector3.ZERO
var inspect_subjects: Array[OutpostActor] = []
var guard_ticks: Array[float] = []
var enemy_stream: EnemyStream
var simulation_ms := {}
var measure_guard_cost := false
var guard_profile: GuardProfile
var profile_contact := false
var study_motion:=false
var hell_mode:=false
var hell_director: RefCounted
var crowd: RefCounted
signal desktop_ready(success: bool)
var desktop_progress := Callable()
var prepare_error := ""
var presentation: Node
var stats := {"shots":0,"hits":0,"kills":0,"heavy_kills":0,"grenades":0,"damage":0}

func _ready() -> void:
	set_process(false)
	set_physics_process(false)
	if shell_managed:
		return
	for argument in OS.get_cmdline_user_args():
		if argument in ["--desert","--jungle","--snow"]:
			set_biome(["--desert","--jungle","--snow"].find(argument))
	var ready := await prepare_mission(null,desktop_progress)
	if ready:
		launch_mission()
	desktop_ready.emit(ready)

func prepare_mission(controls: SwanControls, progress := Callable()) -> bool:
	var grenade_weapon := weapons[Carbine.Kind.GRENADE]
	grenade_weapon.unlimited = not hell_mode
	grenade_weapon.rounds = HELL_START_GRENADES if hell_mode else 1
	if hell_mode:hell_director=preload("res://game/hell_director.gd").new(self)
	vr_mode = controls != null
	arena.build_deferred = true
	add_child(arena)
	await arena.prepare(progress)
	if arena.deferred_prepare() and not arena.get("prepared"):
		prepare_error = arena.get("prepare_error")
		fx.free()
		audio.free()
		return false
	# Work only on render materials, after geometry and navigation are built.
	preload("res://game/scan_surface.gd").apply(arena)
	if progress.is_valid():
		progress.call(.87,"准备角色与守卫")
		await get_tree().process_frame
	add_child(fx)
	add_child(audio)
	grenades = preload("res://game/grenades.gd").new()
	grenades.game = self
	add_child(grenades)
	hero = spawn_actor(false, arena.mission_start())
	crowd = preload("res://game/guard_crowd.gd").new(arena)
	scene_follow = hero.position-VIEW_CENTER
	var patrols := arena.patrol_routes()
	var extra: Array[PackedVector3Array] = []
	if hell_mode:
		extra = preload("res://game/extraction_guards.gd").routes(arena,patrols)
		if extra.size()!=2:
			prepare_error="撤离点 8 米内没有两处安全的重装敌人站位。"
			return false
	enemy_stream = EnemyStream.new(self,patrols,extra)
	if vr_mode:
		desktop = controls
		desktop.arena = arena
		controls.controller_guide.dark_guide=biome==2
		controls.update_hud(self)
	else:
		_setup_desktop()
	var initial: Array[int] = []
	for id: int in enemy_stream.ranked_ids():
		if progress.is_valid():
			await get_tree().process_frame
		initial.append(id)
		enemy_stream.activate(initial)
	return true

func _setup_desktop() -> void:
	desktop = DesktopControls.new()
	var camera := Camera3D.new()
	camera.fov = 49
	camera.near = .055
	camera.far = 260.0 if arena.adaptive() else 215.0
	add_child(camera)
	camera.make_current()
	desktop.camera = camera
	desktop.arena = arena
	if arena.deferred_prepare():
		var heading := (arena.mission_goal()-hero.position).slide(Vector3.UP).normalized()
		scene_follow += heading*2.2
		desktop.home_view.x = atan2(-heading.x,-heading.z)
		desktop.set_mode(0)
	add_child(desktop)
	desktop.step_view(0, VIEW_CENTER+scene_follow)
	var overlay := CanvasLayer.new()
	add_child(overlay)
	var hud := OutpostHUD.new()
	hud.game = self
	overlay.add_child(hud)

func biome_name() -> String:
	return ["沙漠","丛林","雪山"][biome]

func set_biome(next: int) -> void:
	biome = clampi(next,0,2)
	var next_arena: OutpostArena
	if biome == 0:
		next_arena = OutpostArena.new()
	else:
		var themed := Biomes.new()
		themed.kind = Biomes.Kind.JUNGLE if biome == 1 else Biomes.Kind.SNOW
		next_arena = themed
	set_arena(next_arena)

func set_arena(next_arena: OutpostArena) -> void:
	if arena != null:
		assert(not arena.is_inside_tree(),"Biome must be selected before arena construction")
		arena.free()
	arena = next_arena

func launch_mission() -> void:
	if measure_guard_cost and OS.is_debug_build():
		guard_profile = GuardProfile.new()
		guard_profile.open(biome)
		if study_motion:
			GuardProfile.motion_probe=preload("res://game/motion_study.gd").new()
			GuardProfile.motion_probe.configure(self)
	if vr_mode:
		var statistics := preload("res://game/swan_performance.gd").new()
		statistics.game = self
		add_child(statistics)
	elif shell_managed:
		desktop.activate()
	set_process(true)
	set_physics_process(true)
	presentation = preload("res://game/mission_presentation.gd").new()
	presentation.game = self
	add_child(presentation)
	var has_intro := not arena.deferred_prepare()
	audio.begin_scene_music(biome,has_intro)
	if has_intro:
		presentation.begin_intro()
	print("JAX'S WAR READY | %s %s %s | %d loaded / %d patrol slots" % [
		"Swan" if vr_mode else "PC","SCAN" if arena.deferred_prepare() else "PRESET",biome_name(),
		guards.size(),enemy_stream.slots.size()])

func _exit_tree() -> void:
	if study_motion and GuardProfile.motion_probe!=null:
		GuardProfile.motion_probe.close(); GuardProfile.motion_probe=null
	if guard_profile != null:
		guard_profile.flush()
	if enemy_stream != null:
		enemy_stream.dispose()

func spawn_actor(guard: bool, position_at: Vector3, heavy := false) -> OutpostActor:
	var body := OutpostActor.new()
	body.is_guard = guard
	body.is_heavy = guard and heavy
	body.name = "Scout" if not guard else "HeavyGuard" if body.is_heavy else "Guard"
	body.health = 8 if body.is_heavy else 2 if guard else 6
	body.position = position_at
	add_child(body, true)
	if guard and hell_director != null:
		body.eliminated.connect(hell_director.mark_death.bind(body.get_instance_id()))
	return body

func _process(delta: float) -> void:
	if presentation_active(): return
	if vr_mode:
		signal_flash = maxf(0,signal_flash-delta)
		return
	if Input.is_action_just_pressed("inspect"):
		restore_inspection_pose()
		if desktop.inspect == 0:
			inspect_subjects.clear()
			inspect_subjects.append(hero)
			for guard in nearby_guards(3):
				inspect_subjects.append(guard.body)
		var next := (desktop.inspect+1) % (inspect_subjects.size()+1)
		var subject := inspect_actor(next)
		desktop.set_mode(next, subject.facing() if subject != null else Vector3.FORWARD)
	var focused := inspect_actor(desktop.inspect)
	if focused != null and Input.is_action_just_pressed("preview_motion"):
		cycle_inspection_pose(focused)
	update_follow(delta)
	desktop.step_view(delta, focused.global_position+Vector3.UP*.96 if focused != null else VIEW_CENTER+scene_follow)
	signal_flash = maxf(0, signal_flash - delta)

func update_follow(delta: float) -> void:
	var pivot := VIEW_CENTER+scene_follow
	var scout := hero.global_position
	var gap := scout-pivot
	var correction := Vector3(gap.x-clampf(gap.x,-FOLLOW_HALF.x,FOLLOW_HALF.x),
		scout.y+.33-pivot.y, gap.z-clampf(gap.z,-FOLLOW_HALF.y,FOLLOW_HALF.y))
	scene_follow += correction*(1.0-exp(-delta*FOLLOW_RATE))

func nearby_guards(limit := 3) -> Array[GuardBrain]:
	var sorted := guards.duplicate()
	sorted.sort_custom(func(a: GuardBrain, b: GuardBrain):
		return a.body.position.distance_squared_to(hero.position) < b.body.position.distance_squared_to(hero.position))
	sorted.resize(mini(limit, sorted.size()))
	return sorted

func guard_in_view(body: OutpostActor) -> bool:
	var center := body.position+Vector3.UP*.85
	if vr_mode:
		# XR projection belongs to the render thread; this is only a ranking hint.
		var relative := desktop.camera.to_local(center)
		return relative.z < 0. and relative.length_squared() < 130.*130. and \
			absf(relative.x) <= -relative.z*1.2 and absf(relative.y) <= -relative.z*1.2
	if center.distance_squared_to(desktop.camera.global_position) > 28.0*28.0 or desktop.camera.is_position_behind(center):
		return false
	return get_viewport().get_visible_rect().grow(100).has_point(desktop.camera.unproject_position(center))

func cycle_inspection_pose(subject: OutpostActor) -> void:
	if not subject.alive():
		return
	var next := motion_preview+1
	if subject.is_heavy and next < INSPECT_CLIPS.size() and INSPECT_CLIPS[next] == &"run":
		next += 1
	if next == INSPECT_CLIPS.size():
		restore_inspection_pose()
		return
	if motion_preview == -1:
		preview_actor = subject
		saved_clip = subject.anim.assigned_animation
		saved_phase = subject.anim.current_animation_position
		saved_clip_speed = subject.anim.speed_scale
	motion_preview = next
	subject.play(INSPECT_CLIPS[motion_preview], true)
	subject.anim.speed_scale = 1.0

func restore_inspection_pose() -> void:
	if preview_actor != null and not saved_clip.is_empty():
		var animator := preview_actor.anim
		animator.stop()
		animator.play(saved_clip,0)
		animator.speed_scale = saved_clip_speed
		animator.seek(saved_phase,true)
	preview_actor = null
	motion_preview = -1

func inspect_actor(mode: int) -> OutpostActor:
	if mode == 1:
		return hero
	if mode > 1 and mode <= inspect_subjects.size():
		return inspect_subjects[mode-1]
	return null

func _physics_process(delta: float) -> void:
	if presentation_active(): return
	var started := Time.get_ticks_usec() if vr_mode or guard_profile!=null else 0
	var swan := desktop as SwanControls
	if swan!=null:
		swan.update_hud(self)
		swan.controller_guide.aiming=desktop.active and hero.alive()
		swan.controller_guide.aim_camera=desktop.camera
		swan.controller_guide.recoil_open=weapon.bloom
	var aiming := desktop.active and hero.alive()
	if not desktop.active or mission != Mission.ACTIVE or desktop.inspect:
		grenade_charging = false
		grenade_charge = 0.
		trigger_was_down = desktop.trigger()
		grenades.show_preview(false)
		if swan != null:
			swan.update_controller_guide(get_world_3d())
		simulation_ms.clear()
		aim_hit.clear()
		aim_blocked = false
		var pose_step := 0.0 if desktop.inspect or (elapsed > 0 and mission == Mission.ACTIVE) else delta
		var hero_step := delta if preview_actor == hero else pose_step
		if hero_step > 0.0:
			hero.tick_pose(hero_step)
		if preview_actor == hero:
			fx.guide(false, Vector3.ZERO, Vector3.ZERO, false)
			hero.carry_barrel(.36 if motion_preview == 2 else .18)
		elif weapon.loading() and hero.alive():
			hero.pose_reload(weapon.progress())
			fx.guide(false, Vector3.ZERO, Vector3.ZERO, false)
		elif desktop.inspect == 1 and aiming:
			aim_hit = cursor_surface(desktop.pointer())
			if not aim_hit.is_empty():
				var point: Vector3 = aim_hit["position"]
				hero.face_motion(point - hero.global_position, delta, 9.5)
				hero.point_barrel(point, Vector2.ZERO)
			update_guide(true)
		else:
			fx.guide(false, Vector3.ZERO, Vector3.ZERO, false)
			hero.carry_barrel(.16)
		for guard in guards:
			if guard.body != preview_actor and guard.body.position.distance_squared_to(desktop.camera.position) > 32.0*32.0:
				continue
			var guard_step := delta if preview_actor == guard.body else pose_step
			if guard_step > 0.0:
				guard.body.tick_pose(guard_step)
			guard.body.carry_barrel(.33)
		return
	if profile_contact and guard_profile != null:
		profile_contact = false
		guard_profile.contact_fixture(self)
	enemy_stream.refresh(delta)
	elapsed += delta
	if desktop.take_switch():
		switch_weapon()
	for item in weapons:
		var cue := item.advance(delta)
		if item == weapon and cue > 0:
			audio.reload_at(hero.global_position, cue)
	hero.reloading = weapon.loading()
	if desktop.take_reload():
		reload_weapon()

	var wants_fire := desktop.trigger()
	var pressed := wants_fire and not trigger_was_down
	var released := not wants_fire and trigger_was_down
	trigger_was_down = wants_fire
	# Both platforms use their scene ray without an aiming modifier.
	var controller_hit := swan.update_controller_guide(get_world_3d()) if swan != null else {}
	aim_hit = {}
	if aiming and not weapon.loading():
		aim_hit = controller_hit if swan != null else cursor_surface(desktop.pointer())
	var has_target := not aim_hit.is_empty()
	var target: Vector3 = aim_hit.get("position", Vector3.ZERO)
	var move := desktop.move_intent()
	var wants_sprint := desktop.sprint() and move.length_squared() > .02
	if wants_sprint:
		desktop.crouched = false
	hero.set_stance(desktop.crouched, delta)
	var crouch := desktop.crouched or hero.crouch_amount > .23
	var sprint := wants_sprint and hero.crouch_amount == 0.0
	var speed := CROUCH_SPEED if crouch else SPRINT_SPEED if sprint else WALK_SPEED
	stride_label = "QUIET" if crouch else "SPRINT" if sprint else "WALK"
	hero.move_ground(move, speed, delta, 10.0 if sprint else 8.0 if crouch else 11.0, 13.0)
	if has_target:
		hero.face_motion(target - hero.global_position, delta, 7.0 if crouch else 10.5)
	else:
		hero.face_motion(move, delta, 5.2 if sprint else 6.5 if crouch else 8.5)
	hero.choose_locomotion(crouch, sprint, aiming, delta)
	hero.tick_pose(delta, true)
	footsteps(sprint, crouch)
	var alignment := -1.0
	var muzzle_clipped := false
	if weapon.loading():
		hero.pose_reload(weapon.progress())
	elif has_target:
		alignment = hero.point_barrel(target, weapon.recoil)
		muzzle_clipped = not muzzle_cover().is_empty()
	else:
		var low := .41 if sprint else .18
		hero.carry_barrel(low, weapon.recoil)
	var aim_ready := has_target and not muzzle_clipped and alignment > .972
	if weapon.kind == Carbine.Kind.GRENADE:
		if pressed and not weapon.unlimited and weapon.rounds == 0:
			banner = "手雷用尽 · 击杀敌人补充"
		if pressed and weapon.ready_to_fire() and has_target:
			grenade_charging = true
			grenade_charge = 0.
		if grenade_charging and wants_fire:
			grenade_charge = minf(grenades.CHARGE_TIME,grenade_charge+delta)
		if released and grenade_charging:
			if has_target and not muzzle_clipped and weapon.ready_to_fire() and grenades.throw_from(hero,hero.muzzle,target,grenade_charge):
				weapon.commit(true,0.,0.)
				stats.grenades += 1
				banner = "手雷已投出 · 4 秒引信"
			grenade_charging = false
			grenade_charge = 0.
		grenades.show_preview(has_target and (weapon.unlimited or weapon.rounds > 0),
			hero.muzzle,target,grenade_charge,delta)
		fx.guide(false,Vector3.ZERO,Vector3.ZERO,false)
	else:
		grenades.show_preview(false)
	var fire_now := wants_fire if weapon.kind == Carbine.Kind.RIFLE else pressed if weapon.kind == Carbine.Kind.PISTOL else false
	if fire_now and aim_ready and weapon.ready_to_fire():
		var kick := weapon.commit(aiming, hero.crouch_amount, hero.move_speed)
		if swan != null:
			swan.shot_feedback()
		hero.point_barrel(target, kick)
		var end := aimed_shot_end(target)
		var contact := muzzle_cover()
		muzzle_clipped = not contact.is_empty()
		if muzzle_clipped:
			stats.shots += 1
			# No tracer or damage past cover swept by the muzzle during the kick.
			fx.discharge(hero.shoulder_pivot, contact["position"], false, true)
			audio.gunshot(hero.shoulder_pivot, false,weapon.kind==Carbine.Kind.PISTOL)
			audio.impact(contact["position"], false)
			alert_from_shot(hero, hero.shoulder_pivot)
		else:
			fire(hero, MeshTargets.trace(get_world_3d(), hero.muzzle, end), end)
		if weapon.rounds == 0:
			reload_weapon()
	if weapon.kind != Carbine.Kind.GRENADE:
		update_guide(aiming, muzzle_clipped)
	grenades.step(delta)
	if not hero.alive():
		set_mission(Mission.LOST)
		return
	if hell_director != null:
		hell_director.step(delta)
	var hero_done := Time.get_ticks_usec() if vr_mode or guard_profile!=null else 0
	if guard_profile != null: guard_profile.begin()
	var squad := enemy_stream.sensing_squad()
	crowd.step(delta,guards)
	for i in guards.size():
		var guard := guards[i]
		if GuardProfile.active and guard.tracking(): GuardProfile.values[GuardProfile.ENGAGED] += 1
		if not guard.body.alive():
			if guard.state != GuardBrain.State.DOWN:
				guard.step(0.0, hero)
			continue
		var interaction_range := GuardBrain.CONTACT_RANGE+2.0 if guard.alerted else GuardBrain.PATROL_RANGE+2.0
		var near_hero := guard.body.position.distance_squared_to(hero.position) < interaction_range*interaction_range
		# At tabletop scale the HMD can see every loaded patrol. Only interaction
		# proximity needs full-rate AI and pose solving in VR.
		var near_view := not shell_managed and not vr_mode and guard_in_view(guard.body)
		guard_ticks[i] += delta
		# Distant patrols still move and retain their state, at a lower update
		# rate. Combat and nearby actors always use the normal physics step.
		if not near_hero and not near_view and guard_ticks[i] < DISTANT_STEP:
			if GuardProfile.active: GuardProfile.values[GuardProfile.LIGHT] += 1
			guard.advance_motion(delta)
			continue
		var step := guard_ticks[i]
		if GuardProfile.active: GuardProfile.values[GuardProfile.FULL] += 1
		guard_ticks[i] = 0.0
		var fired := guard.step(step, hero, squad, delta)
		audio.guard_activity(guard, elapsed)
		if fired:
			var end := guard.body.muzzle + guard.body.barrel_axis*RANGE
			fire(guard.body, guard_shot(guard.body, end), end)
		if not hero.alive():
			if guard_profile != null: guard_profile.finish(started,hero_done)
			set_mission(Mission.LOST)
			return
	if arena.at_extraction(hero.position):
		set_mission(Mission.COMPLETE)
	if guard_profile != null: guard_profile.finish(started,hero_done)
	if study_motion and GuardProfile.motion_probe!=null:
		GuardProfile.motion_probe.step()
	if vr_mode:
		var finished := Time.get_ticks_usec()
		simulation_ms = {"hero":(hero_done-started)/1000.,"guards":(finished-hero_done)/1000.,"total":(finished-started)/1000.}

func _unhandled_input(event: InputEvent) -> void:
	if vr_mode or desktop == null:
		return
	if shell_managed:
		return
	elif restart_event(event) and can_restart():
		desktop.deactivate()
		if not arena.deferred_prepare():
			get_tree().reload_current_scene()
	elif event is InputEventKey and event.physical_keycode == KEY_F6 and event.pressed and not event.echo and not arena.deferred_prepare():
		desktop.deactivate()
		get_tree().change_scene_to_file("res://game/mr_setup.tscn")
	elif mission!=Mission.ACTIVE and not arena.deferred_prepare() and event is InputEventKey \
			and event.physical_keycode==KEY_ESCAPE and event.pressed and not event.echo:
		get_tree().change_scene_to_file("res://game/swan.tscn")

func footsteps(sprinting: bool, quiet: bool) -> void:
	if not hero.ground_stride.made_contact:
		return
	var footfall := hero.ground_stride.contact_position
	last_hearing_radius = .64 if quiet else 5.3 if sprinting else 2.4
	audio.footstep(footfall, .24 if quiet else 1.0 if sprinting else .58)
	if hell_director!=null and sprinting and hero.move_speed>WALK_SPEED:
		last_hearing_radius = hell_director.RUN_RADIUS
		hell_director.sound(hero.global_position,false)
		return
	for guard in guards:
		guard.notice(footfall, last_hearing_radius)

func reload_weapon() -> void:
	if weapon.begin_reload():
		hero.start_reload()
		fx.guide(false, Vector3.ZERO, Vector3.ZERO, false)

func switch_weapon() -> void:
	weapon.cancel_reload()
	weapon_index = (weapon_index+1)%weapons.size()
	weapon = weapons[weapon_index]
	hero.reloading = false
	hero.loadout.select(weapon.kind)
	grenade_charging = false
	grenade_charge = 0.
	# Switching never creates a new semi-auto press or releases a cancelled grenade.
	trigger_was_down = desktop.trigger()
	banner = weapon.title()
	signal_flash = .6

func guards_left() -> int:
	return enemy_stream.alive_count()

func aimed_shot_end(target: Vector3) -> Vector3:
	if weapon.kind == Carbine.Kind.PISTOL:
		return hero.muzzle+hero.barrel_axis*weapon.max_range
	var distance := minf(72.0, maxf(target.distance_to(hero.muzzle)+8.0, RANGE))
	return hero.muzzle + hero.barrel_axis*distance

func muzzle_cover() -> Dictionary:
	if not hero.weapon_contact.is_empty():
		return hero.weapon_contact
	return MeshTargets.trace(get_world_3d(), hero.shoulder_pivot, hero.muzzle, MeshTargets.LEVEL)

func update_guide(show: bool, muzzle_clipped := false) -> void:
	aim_blocked = show and muzzle_clipped
	if not show or aim_hit.is_empty() or weapon.loading():
		fx.guide(false, Vector3.ZERO, Vector3.ZERO, false)
		return
	var point: Vector3 = aim_hit["position"]
	if weapon.kind == Carbine.Kind.PISTOL and hero.muzzle.distance_to(point)>weapon.max_range:
		aim_blocked = true
		fx.guide(true,hero.muzzle,hero.muzzle+(point-hero.muzzle).limit_length(weapon.max_range),true,true)
		return
	if (hero.pointing_offset+hero.aim_disturbance()).length_squared() > .000025:
		var end := aimed_shot_end(point)
		var deflected := MeshTargets.trace(get_world_3d(), hero.muzzle, end)
		aim_blocked = muzzle_clipped or (deflected.get("collider") != null and deflected.get("collider") != aim_hit["collider"])
		fx.guide(true, hero.muzzle, deflected.get("position",end), not deflected.is_empty(), aim_blocked)
		return
	var obstruction := MeshTargets.trace(get_world_3d(), hero.muzzle, point)
	if not obstruction.is_empty():
		var same_enemy: bool = obstruction["collider"] == aim_hit["collider"] and (obstruction["collider"] as Object).has_meta("target")
		var hit_pos: Vector3 = obstruction["position"]
		aim_blocked = aim_blocked or (not same_enemy and hit_pos.distance_to(hero.muzzle) + .045 < point.distance_to(hero.muzzle))
	fx.guide(true, hero.muzzle, point, true, aim_blocked)

func cursor_surface(pixel: Vector2) -> Dictionary:
	if not get_viewport().get_visible_rect().has_point(pixel):
		return {}
	var from := desktop.camera.project_ray_origin(pixel)
	var to := from + desktop.camera.project_ray_normal(pixel) * desktop.camera.far
	return MeshTargets.trace(get_world_3d(), from, to)

func guard_shot(shooter: OutpostActor, end: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(shooter.muzzle, end, MeshTargets.COVER | MeshTargets.SCOUT)
	query.hit_from_inside = true
	return get_world_3d().direct_space_state.intersect_ray(query)

func alert_from_shot(shooter: OutpostActor, origin: Vector3) -> void:
	if shooter == hero and weapon.kind == Carbine.Kind.PISTOL:
		return
	if hell_director!=null and shooter==hero:
		hell_director.sound(hero.global_position,true)
		return
	var kind := GuardBrain.Cue.ALLY_FIRE if shooter.is_guard else GuardBrain.Cue.GUNSHOT
	for guard in guards:
		if guard.body != shooter:
			guard.notice(origin, GuardBrain.GUNSHOT_HEARING, kind)

func fire(shooter: OutpostActor, result: Dictionary, miss: Vector3) -> void:
	alert_from_shot(shooter, shooter.muzzle)
	var target := result.get("collider") as OutpostActor
	var collider := result.get("collider") as Object
	if target == null and collider != null and collider.has_meta("target"):
		target = collider.get_meta("target") as OutpostActor
	if shooter == hero:
		stats.shots += 1
		if target != null and target.is_guard and target.alive(): stats.hits += 1
	var finish: Vector3 = result.get("position", miss)
	if shooter.is_guard:
		shooter.animate_fire()
	fx.discharge(shooter.muzzle, finish, shooter.is_guard, not result.is_empty())
	audio.gunshot(shooter.muzzle,shooter.is_guard,shooter==hero and weapon.kind==Carbine.Kind.PISTOL,
		shooter.is_heavy)
	if not result.is_empty():
		audio.impact(finish, target != null)
	if target == null:
		return
	damage_actor(target,shooter.muzzle,finish,collider,result.get("shape",-1),shooter)

func damage_actor(target: OutpostActor, origin: Vector3, finish: Vector3, collider: Object = null,
		shape := -1, source: OutpostActor = null) -> void:
	var incoming := (finish-origin).normalized()
	var hit_direction := incoming if not incoming.is_zero_approx() else Vector3.UP
	var was_alive := target.alive()
	var previous_health := target.health
	target.impact(hit_direction, finish,
		target.struck_joint(collider,shape) if collider != null else target.chest_joint)
	if target==hero and was_alive:
		stats.damage += maxi(0,previous_health-maxi(0,target.health))
	if source==hero and target.is_guard and was_alive and not target.alive():
		stats.kills += 1
		if target.is_heavy: stats.heavy_kills += 1
	if target.is_guard and target.alive():
		for guard in guards:
			if guard.body == target:
				guard.react_to_hit(hit_direction,origin.distance_to(finish))
				break
	if target.is_guard and was_alive:
		audio.say(target,OutpostAudio.Voice.HIT if target.alive() else OutpostAudio.Voice.DOWN)
	if target == hero:
		if was_alive and desktop is SwanControls:
			(desktop as SwanControls).hit_feedback()
		banner = "侦察员受伤"
	else:
		banner = "守卫受伤" if target.alive() else "守卫倒下"
	if hell_mode and source == hero and target.is_guard and was_alive and not target.alive():
		weapons[Carbine.Kind.GRENADE].rounds += 1
		banner = "守卫倒下 · 手雷 +1"
	signal_flash = .63

func set_mission(next: Mission) -> void:
	if mission!=Mission.ACTIVE or next==Mission.ACTIVE: return
	mission = next
	audio.stop_music()
	fx.guide(false, Vector3.ZERO, Vector3.ZERO, false)
	desktop.deactivate()
	if presentation == null:
		presentation = preload("res://game/mission_presentation.gd").new()
		presentation.game = self
		add_child(presentation)
	var report := stats.duplicate()
	report.seconds = elapsed
	presentation.finish(next==Mission.COMPLETE,report)

func presentation_active() -> bool:
	return is_instance_valid(presentation) and presentation.busy()

func can_restart() -> bool:
	return not presentation_active() or presentation.result_ready

func skip_intro() -> bool:
	return is_instance_valid(presentation) and presentation.skip_intro()

func restart_event(event: InputEvent) -> bool:
	return event.is_action_pressed("restart",false) or (mission!=Mission.ACTIVE and
		event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and event.pressed and event.double_click)
