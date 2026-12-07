extends SceneTree
## Run with tools/play_pc.sh --headless --fixed-fps 60 --script tools/check_swan_flow.gd.

const Shell := preload("res://game/swan_shell.gd")
const Gate := preload("res://game/swan_frame_gate.gd")
const Screen := preload("res://game/swan_screen.gd")
const SceneScale := preload("res://game/scene_scale.gd")
const Biomes := preload("res://game/biome_arena.gd")
const MRSource := preload("res://game/mr_mesh_source.gd")
const MRArena := preload("res://game/mr_arena.gd")
var failures := 0

class TestMeshBridge extends RefCounted:
	var epoch := 0
	var revision := 0
	var started := 0
	var enabled := false
	var ticks := 0
	var sampled_floor := false
	var floor_ready := false
	var snapshot: Array = []

	func begin_current_scan() -> void:
		epoch += 1
		started += 1
		snapshot.clear()
		revision = 0

	func set_enabled(value: bool) -> void:
		enabled = value

	func tick(track_floor: bool) -> void:
		ticks += 1
		sampled_floor = sampled_floor or track_floor

	func get_status() -> Dictionary:
		return {"epoch": epoch,"revision": revision,"skipped": 1,"failed": false,
			"floor_ready": floor_ready,"floor_y": .4,"input_complete": false}

	func get_snapshot() -> Array:
		return snapshot

class TestHeadsetPreview extends "res://game/swan_shell.gd":
	var notice_saved := false

	func headset_mr_preview_only() -> bool:
		return true

	func spatial_notice_accepted() -> bool:
		return notice_saved

	func save_spatial_notice() -> void:
		notice_saved = true

	func prepare_mr_preview() -> bool:
		get_viewport().transparent_bg = true
		return true

	func xr_tracking() -> bool:
		return true

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, what: String) -> void:
	print("PASS " if ok else "FAIL ",what)
	failures += int(not ok)

func wait_for_phase(shell: Node, target: int) -> bool:
	var deadline := Time.get_ticks_msec()+30000
	while shell.phase != target and not shell.loading_failed and Time.get_ticks_msec() < deadline:
		await process_frame
	return shell.phase == target

func enter_biome(shell: Node, selected: int) -> bool:
	shell.menu_ui.move_pointer(Screen.PRESET_CARD.get_center())
	shell.confirm_card()
	check(shell.phase == Shell.Phase.MENU and shell.menu_ui.page == Screen.Page.PRESET_SCENES,
		"Preset maps open the chapter directory")
	shell.menu_ui.move_pointer(Screen.BIOME_CARDS[selected].get_center())
	shell.confirm_card()
	check(shell.phase == Shell.Phase.LOADING and not shell.controls.active,
		"Biome selection immediately masks and blocks gameplay")
	check(not shell.menu_music.playing,"Mission loading stops menu music immediately")
	return await wait_for_phase(shell,Shell.Phase.MISSION)

func run() -> void:
	var gate := Gate.new()
	var revealed := false
	for index in range(1,37):
		revealed = revealed or gate.sample(index*11000,true,90.)
	check(not revealed and gate.sample(37*11000,true,90.),"Loading requires a full measured frame window")
	check(not gate.sample(490000,true,90.) and gate.intervals.is_empty(),"A long frame clears the stabilization window")
	check(not gate.sample(501000,false,90.) and gate.previous == 0,"Tracking loss resets the loading gate")
	var slow_gate := Gate.new()
	var slow_revealed := false
	for index in range(1,38):
		slow_revealed = slow_revealed or slow_gate.sample(index*16000,true,90.)
	check(not slow_revealed and slow_gate.sample(38*16000,true,90.,true)
		and slow_gate.stable_below_target,
		"A stable slow mission can leave loading after warm-up without claiming target FPS")
	check(not slow_gate.sample(39*16000,false,90.,true),
		"Slow-render fallback still requires valid tracking")
	var unstable_gate := Gate.new()
	var unstable_revealed := false
	var at_us := 0
	for index in 45:
		at_us += 42000 if index%10 == 0 else 16000
		unstable_revealed = unstable_revealed or unstable_gate.sample(at_us,true,90.,true)
	check(not unstable_revealed,"Slow-render fallback rejects repeated long-frame spikes")
	var panel := Transform3D(Basis(Vector3.UP,.55),Vector3(4,10,-13)).scaled_local(Vector3.ONE/.075)
	var aim := panel*Shell.panel_point(Screen.PRESET_CARD.get_center())
	var hand := panel*Vector3(-.1,-.3,.9)
	check(Screen.card_at(Shell.panel_ray(panel,hand,(aim-hand).normalized())) == 0,
		"Tracked ray selects the preset-map card")
	var biome_aim := panel*Shell.panel_point(Screen.BIOME_CARDS[2].get_center())
	check(Screen.biome_at(Shell.panel_ray(panel,hand,(biome_aim-hand).normalized())) == 2,
		"Tracked ray selects the snow reference card")
	check(Shell.panel_ray(panel,hand,panel.basis.z).x < 0.,"A ray pointing away cannot select the menu")
	var floor_aim := panel*Shell.panel_point(Screen.FLOOR_CALIBRATION_BUTTON.get_center())
	check(Screen.FLOOR_CALIBRATION_BUTTON.has_point(Shell.panel_ray(panel,hand,(floor_aim-hand).normalized())),
		"Tracked ray reaches the floor calibration button")
	var scene := load("res://game/swan.tscn") as PackedScene
	var shell := scene.instantiate()
	shell.simulate_xr = true
	root.add_child(shell)
	if not await wait_for_phase(shell,Shell.Phase.MENU):
		check(false,"Default boot reaches menu through frame-gated loading")
		quit(1)
		return
	check(shell.menu_view.own_world_3d and shell.scene_content.scout != null
		and shell.menu_ui.card_images.size() == 5
		and shell.menu_ui.card_images.all(func(image: Texture2D): return image != null),
		"Default menu renders its actor and all five reference images")
	var menu_stream := shell.menu_music.stream as AudioStreamWAV
	check(shell.menu_music.playing and shell.menu_music.bus==&"Music" and
		absf(menu_stream.get_length()-140.)<.01 and menu_stream.stereo and
		menu_stream.loop_mode==AudioStreamWAV.LOOP_FORWARD,
		"Menu plays the complete 120 second score and its 20 second silent tail as one loop")
	check(Shell.phase_has_menu_music(Shell.Phase.MENU) and
		Shell.phase_has_menu_music(Shell.Phase.MR_SELECT) and
		not Shell.phase_has_menu_music(Shell.Phase.LOADING) and
		not Shell.phase_has_menu_music(Shell.Phase.MISSION) and
		not Shell.phase_has_menu_music(Shell.Phase.MR_PREVIEW) and
		not Shell.phase_has_menu_music(Shell.Phase.MR_BUILD) and
		not Shell.phase_has_menu_music(Shell.Phase.MR_READY) and
		not Shell.phase_has_menu_music(Shell.Phase.FLOOR_CALIBRATION),
		"Only option-bearing menu and MR chooser phases permit menu music")
	var rig: SwanControls = shell.controls
	var origin_id := rig.origin.get_instance_id()
	await check_floor_reentry(shell)
	shell.menu_ui.move_pointer(Screen.SCAN_CARD.get_center())
	shell.confirm_card()
	check(shell.phase == Shell.Phase.MENU and shell.menu_ui.page == Screen.Page.SCAN_SCENES,
		"Tracked rig can select the scanned-map directory")
	rig.menu_pressed.emit()
	shell.menu_ui.move_pointer(Screen.PRESET_CARD.get_center())
	shell.confirm_card()
	check(shell.phase == Shell.Phase.MENU and shell.menu_ui.page == Screen.Page.PRESET_SCENES,
		"Preset maps open their three-chapter directory without starting a mission")
	rig.menu_pressed.emit()
	check(shell.menu_ui.page == Screen.Page.MODES and shell.phase == Shell.Phase.MENU,
		"Left Menu returns from the preset directory to map selection")
	if not await enter_biome(shell,0):
		check(false,"Desert selection finishes loading the real mission")
		quit(1)
		return
	var game: Node = shell.scene_content
	check(game.biome == 0 and game.enemy_stream.slots.size() == 27
		and game.guards.size() > 0 and game.guards.size() <= 9
		and game.arena.basin.water != null and game.arena.map_bounds().size == Vector2(50,50),
		"Full 50 m desert mission is ready before presentation")
	check_virtual_environment(game.arena,"Preset desert")
	check(not rig.passthrough_requested and not root.transparent_bg,
		"Preset introduction disables VST before its first revealed frame")
	var vr_start: Vector3 = game.hero.position
	var vr_ids: Array = game.enemy_stream.active_ids.duplicate()
	await check_sheltered_start(game,"XR preset desert")
	check(not rig.passthrough_requested and not root.transparent_bg,
		"Completing the introduction keeps preset gameplay opaque")
	check_swan_weapon_cycle(game,rig)
	var old_id := game.get_instance_id()
	game.set_mission(game.Mission.COMPLETE)
	finish_result(game)
	rig.sample_trigger(.96,200)
	check(shell.phase == Shell.Phase.MISSION,"A trigger held at mission end cannot count toward restart")
	rig.sample_trigger(0.,250)
	rig.sample_trigger(.86,300)
	rig.sample_trigger(.86,380)
	rig.sample_trigger(.45,390)
	rig.sample_trigger(.86,400)
	check(shell.phase == Shell.Phase.MISSION,"One click, holds and pressure jitter do not restart")
	rig.sample_trigger(0.,820)
	rig.sample_trigger(.87,850)
	check(shell.phase == Shell.Phase.MISSION,"Clicks outside the double-tap window do not restart")
	rig.sample_trigger(0.,880)
	rig.sample_trigger(.87,1000)
	check(shell.phase == Shell.Phase.LOADING and not game.is_physics_processing(),"Double trigger at mission end enters the same loading gate")
	if not await wait_for_phase(shell,Shell.Phase.MISSION):
		check(false,"Restart finishes loading the replacement mission")
		quit(1)
		return
	check(shell.scene_content.get_instance_id() != old_id and shell.scene_content.weapon.rounds == 30,
		"Restart creates a fresh mission with full ammo")
	rig.menu_pressed.emit()
	check(shell.phase == Shell.Phase.LOADING,"Left Menu returns through loading")
	check(await wait_for_phase(shell,Shell.Phase.MENU) and rig.origin.get_instance_id() == origin_id,
		"Menu, mission and restart share the original XR rig")
	check(rig.passthrough_requested,"Returning to menu restores the requested passthrough mode")
	for selected in [1,2]:
		if not await enter_biome(shell,selected):
			check(false,"%s selection finishes loading" % ["Rainforest","Snow"][selected-1])
			quit(1)
			return
		game = shell.scene_content
		var expected_kind := Biomes.Kind.JUNGLE if selected == 1 else Biomes.Kind.SNOW
		check(game.biome == selected and game.arena.get_script() == Biomes
			and game.arena.kind == expected_kind
			and game.arena.map_bounds().size == Vector2(50,50)
			and game.enemy_stream.slots.size() == 27,
			"%s card launches the matching 50 m arena" % ["Rainforest","Snow"][selected-1])
		check_virtual_environment(game.arena,"Preset "+game.biome_name())
		check(not rig.passthrough_requested and not root.transparent_bg,
			"Every preset biome starts with VST disabled")
		if selected==1:
			var cinematic: Node = game.presentation
			cinematic.set_process(false)
			rig.sample_trigger(0.,100)
			rig.sample_trigger(.94,130)
			rig.sample_trigger(.94,180)
			check(cinematic.phase==cinematic.Phase.INTRO,"Holding the right trigger does not skip the intro")
			rig.sample_trigger(0.,203)
			rig.sample_trigger(.94,253)
			check(cinematic.phase==cinematic.Phase.INTRO_SKIP and shell.scene_content==game,
				"Double right trigger skips the intro without restarting")
			cinematic.advance(cinematic.SKIP_FADE)
			cinematic.advance(.5)
			check(not cinematic.busy() and not rig.input_locked and not rig.trigger_armed and
				is_equal_approx(rig.physical_scale,cinematic.saved_scale) and game.elapsed==0.,
				"Skip restores the XR scale and requires a fresh release before firing")
		await check_sheltered_start(game,"XR preset "+game.biome_name())
		check(not rig.passthrough_requested,"Introduction skip or completion never re-enables VST in gameplay")
		rig.menu_pressed.emit()
		check(await wait_for_phase(shell,Shell.Phase.MENU)
			and rig.origin.get_instance_id() == origin_id,
			"%s returns to the same XR menu rig" % ["Rainforest","Snow"][selected-1])
	await check_xr_mesh(shell,rig)
	shell.queue_free()
	await process_frame
	await check_pc_mesh(scene,vr_start,vr_ids)
	await check_headset_preview()
	quit(failures)

func select_card(shell: Node, rect: Rect2) -> void:
	shell.menu_ui.move_pointer(rect.get_center())
	shell.confirm_card()

func double_mr_trigger(controls: SwanControls, time_ms: int) -> void:
	controls.sample_trigger(0.,time_ms)
	controls.sample_trigger(.9,time_ms+30)
	controls.sample_trigger(0.,time_ms+110)
	controls.sample_trigger(.9,time_ms+170)

func check_headset_preview() -> void:
	var shell := TestHeadsetPreview.new()
	var bridge := TestMeshBridge.new()
	shell.live_mesh = bridge
	shell.simulate_xr = true
	root.add_child(shell)
	if not await wait_for_phase(shell,Shell.Phase.MENU):
		check(false,"Headset MR test reaches the real launcher menu")
		shell.queue_free()
		return
	check(shell.menu_ui.mr_preview_only,"Headset scanned-map card advertises passthrough and the raw mesh")
	await check_main_menu_follow(shell)
	select_card(shell,Screen.SCAN_CARD)
	check(shell.phase == Shell.Phase.MENU and shell.menu_ui.page == Screen.Page.SCAN_NOTICE
		and not bridge.enabled and bridge.started == 0,
		"First scanned-map use explains spatial data before permission or mesh access")
	check(shell.menu_music.playing,"Spatial-data notice retains menu music")
	shell.menu_ui.move_pointer(Screen.NOTICE_BACK.get_center())
	shell.confirm_card()
	check(shell.phase == Shell.Phase.MENU and shell.menu_ui.page == Screen.Page.MODES,
		"Spatial-data notice can return without requesting access")
	select_card(shell,Screen.LEGAL_LINK)
	check(shell.menu_ui.page == Screen.Page.LEGAL,
		"Privacy and third-party credits remain visible from the main menu")
	shell.menu_ui.move_pointer(Screen.LEGAL_BACK.get_center())
	shell.confirm_card()
	check(shell.menu_ui.page == Screen.Page.MODES,
		"Privacy and credits page has a tracked-pointer return action")
	select_card(shell,Screen.SCAN_CARD)
	shell.menu_ui.move_pointer(Screen.NOTICE_CONTINUE.get_center())
	shell.confirm_card()
	check(shell.notice_saved,"Continuing records the versioned notice acknowledgement")
	if not await wait_for_phase(shell,Shell.Phase.MR_PREVIEW):
		check(false,"Headset MR enters mesh preview after the spatial-data notice")
		shell.queue_free()
		return
	check(root.transparent_bg and not shell.controls.active and bridge.enabled and bridge.started == 1
		and shell.scene_content == null and not shell.scene_cache.has(Shell.MISSION_PATH),
		"Headset MR goes straight to preview without loading a mission")
	check(not shell.menu_music.playing,"Room scanning and map confirmation keep menu music stopped")
	var preview := shell.mesh_preview
	var points := PackedVector3Array([Vector3(1.25,0.5,-2),Vector3(1,1.5,-2),Vector3(2,1.5,-2)])
	var indices := PackedInt32Array([2,0,1])
	bridge.snapshot = [{"id": "wall","version": 1,"vertices": points,"indices": indices}]
	bridge.revision += 1
	for i in 3:
		await process_frame
	var wall: MeshInstance3D = preview.get_child(1) as MeshInstance3D if preview.get_child_count() >= 2 else null
	var wire: Array = wall.mesh.surface_get_arrays(0) if wall != null else []
	check(not wire.is_empty() and wire[Mesh.ARRAY_VERTEX] == points and
		wire[Mesh.ARRAY_INDEX] == PackedInt32Array([2,0,0,1,1,2]) and
		((wall.global_transform*points[0])*shell.controls.physical_scale).is_equal_approx(points[0]) and
		bridge.sampled_floor,
		"Partial SDK data draws original edges even while floor corroboration is unavailable")
	var old_mesh: Mesh = wall.mesh if wall != null else null
	var before := bridge.ticks
	shell.controls.trigger_pressed.emit()
	bridge.revision += 1
	for i in 3:
		await process_frame
	check(wall != null and wall.mesh == old_mesh and bridge.ticks > before
		and shell.phase == Shell.Phase.MR_PREVIEW and shell.scene_content == null,
		"Trigger cannot leave preview; unchanged chunks are reused and reading continues")
	var shifted := PackedVector3Array([Vector3(1.75,0.5,-2),points[1],points[2]])
	bridge.snapshot = [{"id": "wall","version": 2,"vertices": shifted,"indices": indices}]
	bridge.revision += 1
	for i in 3:
		await process_frame
	check(wall != null and wall.mesh != old_mesh and wall.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] == shifted,
		"A changed SDK chunk replaces its render mesh")
	bridge.snapshot = []
	bridge.revision += 1
	for i in 3:
		await process_frame
	check(preview.entity_count == 0 and not is_instance_valid(wall),"Removed SDK entities disappear")
	bridge.floor_ready = true
	shell.controls.camera.position.y = 2.05*shell.controls.units_per_metre()
	bridge.snapshot = [{"id": "ground","version": 1,
		"vertices": PackedVector3Array([Vector3(0,.4,0),Vector3(3,.4,0),Vector3(3,.4,3),Vector3(0,.4,3)]),
		"indices": PackedInt32Array([0,1,2,0,2,3])}]
	bridge.revision += 1
	var rig: SwanControls = shell.controls
	var stage := shell.map_stage
	rig.right_button("ax_button")
	rig.sample_trigger(0.,400)
	rig.sample_trigger(.9,430)
	rig.sample_trigger(.92,510)
	check(stage.state == shell.MapStage.State.EXPLORING and stage.task_id < 0,
		"A and a single held trigger cannot freeze the scanned room")
	rig.sample_trigger(0.,530)
	rig.sample_trigger(.9,560)
	var frozen_revision: int = stage.frozen_context.revision
	var job_id: int = stage.task_id
	check(stage.state == shell.MapStage.State.BUILDING and stage.panel.visible and not shell.controls.hud.visible,
		"Double right trigger freezes the mesh and starts the background map job")
	double_mr_trigger(rig,600)
	check(stage.task_id == job_id,"Double trigger during map generation cannot start another job")
	bridge.snapshot[0].vertices[0] = Vector3(-.5,.4,0)
	bridge.snapshot[0].version = 2
	bridge.revision += 1
	check(stage.frozen_raw_mesh[0].vertices[0] == Vector3(0,.4,0)
		and stage.frozen_context.revision == frozen_revision,
		"Frozen raw mesh is an independent copy taken on the second trigger press")
	before = bridge.ticks
	var deadline := Time.get_ticks_msec()+15000
	while stage.state == shell.MapStage.State.BUILDING and Time.get_ticks_msec() < deadline:
		await process_frame
	check(stage.state == shell.MapStage.State.READY and bridge.ticks > before and bridge.enabled
		and stage.overlay.get_child_count() == 2 and preview.entity_count == 1
		and shell.scene_content == null,
		"Map and smooth terrain overlay the continuing raw mesh without launching placement")
	check(stage.archive_dir.is_empty(),
		"Normal map generation keeps the spatial snapshot in memory without archiving room data")
	await check_mr_manual_stages(shell,bridge)
	stage = shell.map_stage
	shell.update_mr_preview()
	double_mr_trigger(rig,7000)
	select_card(shell,Screen.MR_RESCAN_BUTTON)
	check(shell.phase == Shell.Phase.MR_PREVIEW and stage.state == shell.MapStage.State.EXPLORING
		and stage.output.is_empty() and bridge.enabled,
		"Rescan returns to the live mesh and waits for a fresh double trigger")
	bridge.snapshot = [{"id": "small","version": 1,
		"vertices": PackedVector3Array([Vector3(0,.4,0),Vector3(1,.4,0),Vector3(1,.4,1),Vector3(0,.4,1)]),
		"indices": PackedInt32Array([0,1,2,0,2,3])}]
	bridge.revision += 1
	double_mr_trigger(rig,7300)
	deadline = Time.get_ticks_msec()+15000
	while stage.state == shell.MapStage.State.BUILDING and Time.get_ticks_msec() < deadline:
		await process_frame
	check(stage.state == shell.MapStage.State.FAILED and stage.panel.visible and bridge.enabled,
		"Insufficient coverage displays failure while SDK reading continues")
	stage.set_process(false)
	stage._process(1.8)
	check(stage.state == shell.MapStage.State.FAILED,"Failure notice remains for approximately two seconds")
	stage._process(.25)
	check(stage.state == shell.MapStage.State.EXPLORING and not stage.panel.visible,
		"Failure automatically returns to exploration without leaving MR")
	stage.set_process(true)
	shell.update_mr_preview()
	double_mr_trigger(rig,7600)
	shell.controls.menu_pressed.emit()
	if not await wait_for_phase(shell,Shell.Phase.MENU):
		check(false,"Left Menu returns from MR preview")
		shell.queue_free()
		return
	check(root.transparent_bg and not bridge.enabled and not is_instance_valid(preview)
		and shell.controls.origin.transform == shell.controls.initial_placement,
		"Left Menu stops mesh reads and removes the overlay while global VST stays active")
	check(not is_instance_valid(stage) and not rig.stage_advance_enabled,
		"Exiting during generation cancels the job and cannot publish an old-session result")
	select_card(shell,Screen.SCAN_CARD)
	if await wait_for_phase(shell,Shell.Phase.MR_PREVIEW):
		check(bridge.started == 2 and shell.mesh_preview.entity_count == 0,
			"Reentry starts a fresh SDK scan with no prior mesh")
		shell.invalidate_live_mr()
		check(await wait_for_phase(shell,Shell.Phase.MENU) and not bridge.enabled,
			"Reference-space invalidation leaves preview and stops reading")
	else:
		check(false,"Headset MR can be reopened")
	shell.queue_free()
	await process_frame

func check_mr_manual_stages(shell: Node, bridge: TestMeshBridge) -> void:
	var rig: SwanControls = shell.controls
	for biome in 3:
		shell.update_mr_preview()
		rig.sample_trigger(0.,1000)
		rig.sample_trigger(.9,1030)
		rig.sample_trigger(.9,1080)
		check(shell.phase == Shell.Phase.MR_PREVIEW,"A single/held trigger does not advance a completed map")
		rig.sample_trigger(0.,1100)
		rig.sample_trigger(.9,1170)
		check(shell.phase == Shell.Phase.MR_SELECT and shell.menu_ui.mr_scene_choice
			and shell.menu_ui.card_images[biome+2].resource_path == Shell.CARD_PATHS[biome+2],
			"Double trigger opens the MR chooser using the matching VR reference image")
		check(shell.menu_music.playing,"MR theme options play menu music")
		var scale_m := SceneScale.DEFAULT
		select_card(shell,Screen.MR_BIOME_CARDS[biome])
		check(not shell.menu_music.playing,"MR scene generation stops menu music immediately")
		if not await wait_for_phase(shell,Shell.Phase.MR_READY):
			check(false,"MR biome %d finishes generation and placement" % biome)
			print("MR_STAGE_FAILURE ",shell.mr_notice)
			return
		var game: Node = shell.scene_content
		var guide := game.get_node("MRWayfinding") as Shell.MRWayfinding
		var marker_y := guide.start_marker.position.y
		var marker_turn := guide.goal_marker.rotation.y
		var old_elapsed: float = game.elapsed
		for i in 12: await physics_frame
		check(not game.is_physics_processing() and not rig.mission_enabled and game.elapsed == old_elapsed
			and game.arena.theme_biome == biome and game.arena.render_live_terrain,
			"MR biome %d is visibly prepared but gameplay stays stopped" % biome)
		check(not shell.menu_music.playing,"Prepared MR terrain confirmation remains silent")
		check(game.arena.get_node_or_null("Terrain/ExtendedSceneTerrain") != null
			and rig.origin.transform == Transform3D.IDENTITY and is_equal_approx(rig.origin.world_scale,1./scale_m)
			and is_equal_approx(game.arena.layout.terrain.physical_scale,scale_m),
			"MR theme %d keeps measured alignment at the fixed 0.05 scale" % biome)
		check(not guide.arrow.visible and guide.start_marker.visible and guide.goal_marker.visible
			and is_equal_approx(guide.goal_marker.mesh.get_aabb().size.y*guide.goal_marker.scale.y*scale_m,.20)
			and absf((guide.goal_marker.position.y-guide.goal.y)*scale_m-1.8) <= .071
			and not is_equal_approx(guide.start_marker.position.y,marker_y)
			and not is_equal_approx(guide.goal_marker.rotation.y,marker_turn),
			"MR endpoint pyramids animate before game start and retain their physical dimensions")
		var original_head := rig.camera.global_position
		var head_offset := 0. if biome == 1 else .51
		rig.camera.global_position = guide.start+Vector3(head_offset,2.6,0.)/scale_m
		rig.sample_trigger(0.,2000)
		rig.sample_trigger(.9,2030)
		check(shell.phase == Shell.Phase.MR_READY,"One trigger still cannot start the prepared scene")
		rig.sample_trigger(0.,2100)
		rig.sample_trigger(.9,2170)
		check(shell.phase == Shell.Phase.MISSION and game.is_physics_processing()
			and rig.mission_enabled and game.weapon.rounds == 30 and not rig.trigger_armed,
			"Second double trigger starts gameplay without leaking a first shot")
		check(not shell.menu_music.playing,"MR gameplay does not retain menu music")
		for i in 3: await process_frame
		if biome != 1:
			check(guide.arrow.visible and (-guide.arrow.global_basis.z).normalized().dot(Vector3.LEFT) > .999,
				"At 51 cm horizontal distance the 3D arrow points to the start")
			rig.camera.global_position = guide.start+Vector3(.49,2.6,0.)/scale_m
			for i in 3: await process_frame
		check(not guide.arrow.visible and not guide.guiding,
			"Within 50 cm horizontally, including at launch, the arrow clears regardless of head height")
		rig.camera.global_position = original_head
		for i in 3: await process_frame
		check(not guide.arrow.visible,"The same guide does not return after walking away")
		if biome != 1:
			await check_mr_restart_panel(shell,game,biome == 0)
		else:
			rig.menu_pressed.emit()
		check(shell.phase == Shell.Phase.MR_PREVIEW and shell.map_stage.state == shell.MapStage.State.READY,
			"Left Menu returns to the frozen map without starting another scan")
		rig.camera.position.y = 2.05*rig.units_per_metre()
		if biome == 1:
			double_mr_trigger(rig,2400)
			select_card(shell,Screen.MR_RESCAN_BUTTON)
			# The latest pose is at a normal height, but the camera node still has an old transform.
			rig.camera.position.y = 80.
			var tracker := XRPositionalTracker.new()
			tracker.name = &"head"
			tracker.type = XRServer.TRACKER_HEAD
			XRServer.add_tracker(tracker)
			tracker.set_pose(&"default",Transform3D(Basis.IDENTITY,Vector3(0,2.05,0)),
				Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
			double_mr_trigger(rig,2650)
			XRServer.remove_tracker(tracker)
			rig.camera.position.y = 2.05*rig.units_per_metre()
			check(shell.phase == Shell.Phase.MR_PREVIEW and shell.scene_content == null
				and shell.map_stage.state == shell.MapStage.State.BUILDING
				and is_equal_approx(shell.map_stage.frozen_context.head_y,2.05),
				"Rescan double trigger freezes the current head height in real metres")
			var deadline := Time.get_ticks_msec()+15000
			while shell.map_stage.state == shell.MapStage.State.BUILDING and Time.get_ticks_msec() < deadline:
				await process_frame
			check(shell.map_stage.state == shell.MapStage.State.READY and bridge.enabled,
				"Rescan rebuilds the map while live SDK updates continue")
	var previous_map: Dictionary = shell.map_stage.output
	shell.update_mr_preview()
	double_mr_trigger(rig,3000)
	select_card(shell,Screen.MR_BIOME_CARDS[0])
	check(shell.phase == Shell.Phase.MR_BUILD,"A valid selection starts placement")
	double_mr_trigger(rig,3250)
	check(shell.phase == Shell.Phase.MR_BUILD,"Double trigger during placement cannot start the mission")
	rig.menu_pressed.emit()
	double_mr_trigger(rig,3500)
	select_card(shell,Screen.MR_RESCAN_BUTTON)
	double_mr_trigger(rig,3750)
	check(shell.phase == Shell.Phase.MR_PREVIEW and previous_map.has("envelope")
		and shell.map_stage.output.is_empty(),
		"Returning and rescanning during placement does not mutate the old map snapshot")
	var deadline := Time.get_ticks_msec()+15000
	while shell.map_stage.state == shell.MapStage.State.BUILDING and Time.get_ticks_msec() < deadline:
		await process_frame
	check(shell.map_stage.state == Shell.MapStage.State.READY and shell.phase == Shell.Phase.MR_PREVIEW
		and shell.scene_content == null,"Interrupted placement cannot publish over the rebuilt map")

func check_mr_restart_panel(shell: Node, game: Node, won: bool) -> void:
	var rig: SwanControls = shell.controls
	var tracker := XRPositionalTracker.new()
	tracker.name = &"head"
	tracker.type = XRServer.TRACKER_HEAD
	var initial := rig.camera.transform
	var head_basis := Basis.from_euler(Vector3(deg_to_rad(-57. if won else -68.),.35,.08))
	var head_m := Transform3D(head_basis,Vector3(.45,1.64,-.7))
	XRServer.add_tracker(tracker)
	tracker.set_pose(&"default",head_m,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	# Deliberately leave a stale camera pose. Reopening must use the newly
	# tracked head pose, even before XRCamera3D receives its next frame update.
	rig.camera.global_transform = Transform3D(Basis.from_euler(Vector3(.2,-.7,0.)),Vector3(-19.,47.,23.))
	shell.menu_panel = shell.make_panel(null)
	shell.loading_panel = shell.make_panel(null)
	var frozen: Dictionary = shell.map_stage.output
	var previous_id: int = game.get_instance_id()
	var previous_biome: int = game.biome
	var previous_scale: float = rig.physical_scale
	game.set_mission(game.Mission.COMPLETE if won else game.Mission.LOST)
	finish_result(game)
	double_mr_trigger(rig,5000)
	var result := "success" if won else "failure"
	check(await wait_for_phase(shell,Shell.Phase.MISSION) and
		shell.scene_content.get_instance_id()!=previous_id and shell.scene_content.biome==previous_biome and
		is_equal_approx(rig.physical_scale,previous_scale) and is_same(shell.map_stage.output,frozen),
		"MR %s double-click restarts the same map, theme and scale directly" % result)
	rig.menu_pressed.emit()
	await process_frame
	await process_frame
	double_mr_trigger(rig,6000)
	check(shell.phase == Shell.Phase.MR_SELECT and shell.scene_content == null
		and is_same(shell.map_stage.output,frozen),"MR %s menu exits back to the same frozen map chooser" % result)
	var head_after := rig.origin.global_transform*tracker.get_pose(&"default").get_adjusted_transform()
	var panel := shell.menu_panel.global_transform as Transform3D
	var offset := panel.origin-head_after.origin
	var size_m := (shell.menu_panel.mesh as QuadMesh).size*panel.basis.x.length()*rig.physical_scale
	check(size_m.is_equal_approx(Vector2(1.72,1.075))
		and is_equal_approx(offset.length()*rig.physical_scale,1.55)
		and offset.normalized().dot(-head_after.basis.z) > .999,
		"MR %s chooser centers at the current scale and downwards gaze without waiting for a camera update" % result)
	var hand := head_after*Vector3(2.,-2.,0.)
	var snow := panel*Shell.panel_point(Screen.MR_BIOME_CARDS[2].get_center())
	check(Screen.MR_BIOME_CARDS[2].has_point(Shell.panel_ray(panel,hand,(snow-hand).normalized())),
		"MR %s chooser keeps controller targeting aligned" % result)
	if won:
		check_panel_follow(shell,tracker,head_m,panel)
	rig.menu_pressed.emit()
	shell.menu_panel.queue_free()
	shell.loading_panel.queue_free()
	shell.menu_panel = null
	shell.loading_panel = null
	XRServer.remove_tracker(tracker)
	rig.camera.transform = initial
	await process_frame

func check_main_menu_follow(shell: Node) -> void:
	const DT := 1./90.
	var rig: SwanControls = shell.controls
	var tracker := XRPositionalTracker.new()
	tracker.name = &"head"
	tracker.type = XRServer.TRACKER_HEAD
	var initial_camera := rig.camera.transform
	var head_pose := Transform3D(Basis.from_euler(Vector3(-.15,.25,0.)),
		Vector3(.2,1.64,-.4))
	XRServer.add_tracker(tracker)
	tracker.set_pose(&"default",head_pose,Vector3.ZERO,Vector3.ZERO,
		XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	shell.menu_panel = shell.make_panel(null)
	shell.loading_panel = shell.make_panel(null)
	shell.place_panels()
	var initial := shell.menu_panel.global_transform as Transform3D
	var shifted := Transform3D(Basis(Vector3.UP,deg_to_rad(4.))*head_pose.basis,
		head_pose.origin+Vector3(.04,0,0))
	tracker.set_pose(&"default",shifted,Vector3.ZERO,Vector3.ZERO,
		XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	shell._process(DT)
	var first_step: float = shell.menu_panel.global_position.distance_to(initial.origin)*rig.physical_scale
	check(first_step > .0005 and first_step < .01,
		"Main map menu follows a four-degree turn and four-centimetre step")
	for i in 160:
		shell._process(DT)
	var current := rig.origin.global_transform*tracker.get_pose(&"default").get_adjusted_transform()
	var landed := shell.menu_panel.global_transform as Transform3D
	var offset := landed.origin-current.origin
	check(absf(offset.length()*rig.physical_scale-Shell.PANEL_DISTANCE_METRES) < .02
		and offset.normalized().dot(-current.basis.z) > .9997,
		"Main map menu settles at the centre of the current view")
	var hand := current*Vector3(.25,-.2,.3)
	var card := landed*Shell.panel_point(Screen.PRESET_CARD.get_center())
	check(Screen.card_at(Shell.panel_ray(landed,hand,(card-hand).normalized())) == 0,
		"Controller targeting stays aligned after the main menu follows")
	shell.menu_panel.queue_free()
	shell.loading_panel.queue_free()
	shell.menu_panel = null
	shell.loading_panel = null
	XRServer.remove_tracker(tracker)
	rig.camera.transform = initial_camera
	await process_frame

func check_panel_follow(shell: Node, tracker: XRPositionalTracker, head_m: Transform3D, initial: Transform3D) -> void:
	const DT := 1./90.
	var rig: SwanControls = shell.controls
	for i in 24:
		var jitter := sin(float(i)*2.)
		var pose := Transform3D(Basis(Vector3.UP,deg_to_rad(jitter*4.))*head_m.basis,
			head_m.origin+Vector3(.04,.035,0.)*jitter)
		tracker.set_pose(&"default",pose,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		shell._process(DT)
	check(shell.menu_panel.global_transform.is_equal_approx(initial),
		"Small head motion inside both MR picker dead zones leaves the panel still")
	var turned := Transform3D(Basis.from_euler(Vector3(deg_to_rad(-32.),2.13,.08)),
		head_m.origin+Vector3(.48,-.22,.15))
	tracker.set_pose(&"default",turned,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	shell._process(DT)
	var first_step: float = shell.menu_panel.global_position.distance_to(initial.origin)*rig.physical_scale
	check(first_step > .01 and first_step < .15,
		"A large head turn starts a smooth arc instead of teleporting the panel")
	for i in 135: shell._process(DT)
	var current := rig.origin.global_transform*tracker.get_pose(&"default").get_adjusted_transform()
	var landed := shell.menu_panel.global_transform as Transform3D
	var offset := landed.origin-current.origin
	check(absf(offset.length()*rig.physical_scale-Shell.PANEL_DISTANCE_METRES) < .025
		and offset.normalized().dot(-current.basis.z) > .9996,
		"After turning and stepping, the MR picker settles back in front of the current gaze")
	var hand := current*Vector3(2.,-2.,0.)
	var key := landed*Shell.panel_point(Screen.MR_RESCAN_BUTTON.get_center())
	check(Screen.MR_RESCAN_BUTTON.has_point(Shell.panel_ray(landed,hand,(key-hand).normalized())),
		"Controller ray follows the moved MR picker, including its rescan button")

func check_swan_weapon_cycle(game: Node, rig: SwanControls) -> void:
	var tracker := XRControllerTracker.new()
	tracker.type = XRServer.TRACKER_CONTROLLER
	tracker.name = &"right_hand"
	tracker.hand = XRPositionalTracker.TRACKER_HAND_RIGHT
	XRServer.add_tracker(tracker)
	rig.active = true
	game.weapon.rounds = 29
	var passed := true
	for kind in [Carbine.Kind.PISTOL,Carbine.Kind.GRENADE,Carbine.Kind.RIFLE]:
		tracker.set_input(&"ax_button",true)
		game._physics_process(1./60.)
		passed = passed and game.weapon.kind == kind
		game._physics_process(1./60.)
		passed = passed and game.weapon.kind == kind
		tracker.set_input(&"ax_button",false)
	check(passed and game.weapon.rounds == 29 and game.stats.shots == 0,
		"Native right A cycles rifle, pistol and grenade once per click, preserving ammo")
	XRServer.remove_tracker(tracker)

func check_xr_mesh(shell: Node, rig: SwanControls) -> void:
	var input_path := OS.get_temp_dir().path_join("dsz-mesh-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	shell.exported_mr_mesh = input_path
	select_card(shell,Screen.SCAN_CARD)
	select_card(shell,Screen.BIOME_CARDS[1])
	check(not await wait_for_phase(shell,Shell.Phase.MISSION) and shell.loading_failed
		and shell.scene_content == null and "mr_terrain.glb" in shell.loading_ui.detail,
		"XR path rejects absent exported mesh instead of silently playing a preset map")
	rig.menu_pressed.emit()
	if not await wait_for_phase(shell,Shell.Phase.MENU):
		check(false,"XR returns to MR choice after the missing-mesh error")
		return
	check(shell.menu_ui.page == Screen.Page.SCAN_SCENES,
		"Load failure returns to the same scanned-map chooser")
	var file := FileAccess.open(input_path+".obj",FileAccess.WRITE)
	file.store_string("v 21 3 -10\nv 21 3 42\nv 81 3 42\nv 81 3 -10\nf 1 2 3 4\n")
	file.close()
	select_card(shell,Screen.BIOME_CARDS[1])
	var success := await wait_for_phase(shell,Shell.Phase.MISSION)
	DirAccess.remove_absolute(input_path+".obj")
	var arena: Node = shell.scene_content.arena if success else null
	check(success and shell.scene_content.arena.get_script() == MRArena
		and arena.theme_biome == 1
		and arena.map_bounds().position.is_equal_approx(Vector2(21,-10))
		and is_equal_approx(arena.mission_start().y,3.04)
		and absf(shell.scene_content.hero.position.y-3.04) < .06,
		"XR mission preparation uses selected theme and the exported mesh's offset and height")
	if success:
		await check_sheltered_start(shell.scene_content,"XR MR imported mesh")

func check_floor_reentry(shell: Node) -> void:
	var rig: SwanControls = shell.controls
	var original_origin := rig.origin.transform
	var original_initial := rig.initial_placement
	var original_camera := rig.camera.transform
	var scene_id: int = shell.scene_content.get_instance_id()
	var view_id: int = shell.menu_view.get_instance_id()
	var head := XRPositionalTracker.new()
	head.name = &"head"
	head.type = XRServer.TRACKER_HEAD
	XRServer.add_tracker(head)
	head.set_pose(&"default",Transform3D(Basis.IDENTITY,Vector3(.4,1.68,-.5)),
		Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	var right := XRControllerTracker.new()
	right.name = &"right_hand"
	right.type = XRServer.TRACKER_CONTROLLER
	right.hand = XRPositionalTracker.TRACKER_HAND_RIGHT
	XRServer.add_tracker(right)
	right.set_pose(&"aim",Transform3D(Basis.IDENTITY,Vector3(.5,.58,-.3)),
		Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	right.set_input("trigger",.9)
	await process_frame
	rig.initial_placement = SwanControls.initial_origin(rig.current_head_local_transform(),rig.physical_scale,.3)
	rig.origin.transform = rig.initial_placement
	check(shell.menu_ui.floor_calibration_available,"XR main menu offers floor recalibration")
	for cycle in 2:
		var base := rig.initial_placement
		shell.menu_ui.move_pointer(Screen.FLOOR_CALIBRATION_BUTTON.get_center())
		rig.sample_trigger(0.,100+cycle*1000)
		rig.sample_trigger(.9,120+cycle*1000)
		await process_frame
		check(shell.phase == Shell.Phase.FLOOR_CALIBRATION and rig.floor_confirming and rig.hud.visible
			and not shell.preview_window.visible and not shell.menu_music.playing
			and not rig.pointer_enabled and not rig.active,
			"Recalibration %d hides the menu and enters the existing floor grid and prompt" % cycle)
		check(rig.origin.transform.is_equal_approx(base) and is_zero_approx(rig.floor_adjust_metres),
			"Recalibration %d starts at the last confirmed floor" % cycle)
		check(not rig.floor_trigger_armed,"The menu trigger held down cannot also confirm the floor")
		var grid := rig.floor_grid
		rig.begin_floor_confirmation()
		shell.confirm_card()
		check(rig.floor_grid == grid and rig.find_children("FloorConfirmationGrid","MeshInstance3D",false,false).size() == 1,
			"Repeated entry cannot create duplicate floor grids")
		if cycle == 0:
			rig.right_button("by_button")
			rig.snap_floor_to_hand()
			check(absf(rig.floor_adjust_metres-.18)<.0001 and
				absf(rig.origin.position.y-(base.origin.y-.18/rig.physical_scale))<.0001,
				"Native tracked right hand raises the floor by 18 cm while B is held")
			rig.sample_floor_trigger(0.)
			rig.sample_floor_trigger(.9)
			check(rig.floor_confirming,"A trigger cannot confirm while B is still adjusting the floor")
			rig.right_button_released("by_button")
		var accepted := rig.origin.transform
		rig.sample_floor_trigger(0.)
		rig.sample_floor_trigger(.9)
		await process_frame
		check(shell.phase == Shell.Phase.MENU and not rig.floor_confirming and rig.floor_grid == null
			and not rig.hud.visible and shell.preview_window.visible and shell.menu_music.playing
			and shell.menu_ui.page == Screen.Page.MODES and not rig.trigger_armed,
			"Recalibration %d confirms back to the main menu and requires a fresh trigger release" % cycle)
		check(rig.initial_placement.is_equal_approx(accepted)
			and shell.scene_content.get_instance_id() == scene_id and shell.menu_view.get_instance_id() == view_id,
			"Recalibration %d saves the new floor and resumes the same menu without rebuilding it" % cycle)
	XRServer.remove_tracker(head)
	XRServer.remove_tracker(right)
	rig.initial_placement = original_initial
	rig.origin.transform = original_origin
	rig.camera.transform = original_camera
	await process_frame

func check_pc_mesh(scene: PackedScene, vr_start: Vector3, vr_ids: Array) -> void:
	var shell := scene.instantiate()
	root.add_child(shell)
	if not await wait_for_phase(shell,Shell.Phase.MENU):
		check(false,"Default desktop boot reaches the shared menu")
		return
	check(not shell.menu_ui.floor_calibration_available,
		"Desktop menu omits headset floor recalibration without an XR rig")
	if not await enter_pc_biome(shell,0,false):
		check(false,"Default desktop boot and VR launch through shared menu")
		return
	var game: Node = shell.scene_content
	finish_intro(game)
	check(shell.controls == null and game.desktop.active and game.hero.position.distance_to(vr_start) < .04
		and game.enemy_stream.active_ids == vr_ids,
		"PC uses active keyboard controls and spawns the same VR mission and patrols as XR")
	shell.open_menu()
	if not await wait_for_phase(shell,Shell.Phase.MENU):
		check(false,"PC returns to mode menu")
		return
	var fixture: Mesh = load(MRSource.PC_FIXTURE)
	var expected_course := PackedVector3Array()
	var expected_props := []
	for i in 3:
		if not await enter_pc_biome(shell,i,true):
			check(false,"PC MR theme %d loads the fixed mesh" % i)
			return
		game = shell.scene_content
		var arena = game.arena
		await check_sheltered_start(game,"PC MR "+game.biome_name())
		game.set_physics_process(false)
		game.enemy_stream.enabled = false
		game.enemy_stream.activate([])
		var ground: MeshInstance3D = arena.get_node("Terrain/InputTerrainMesh")
		var material: Material = ground.material_override
		var palette: Color = material.get_shader_parameter(&"soil") if material is ShaderMaterial else material.albedo_color
		check(arena.prepared and arena.theme_biome == i and game.biome == i
			and arena.layout.terrain.faces == fixture.get_faces()
			and ground.mesh.get_aabb().position.distance_to(fixture.get_aabb().position) < .001
			and ground.mesh.get_aabb().size.distance_to(fixture.get_aabb().size) < .001
			and arena.layout.links.any(func(link): return not link.flights.is_empty()),
			"PC MR theme %d places and validates structures on the same baked mesh" % i)
		check(palette not in expected_props and (i == 0 or arena.get_node(
			"MRTropicalCanopy" if i == 1 else "MRPineCanopy").multimesh.instance_count > 0),
			"PC MR theme %d has its own palette and appropriate foliage" % i)
		expected_props.append(palette)
		if i == 0:
			expected_course = arena.mission_course().duplicate()
		check(arena.mission_course() == expected_course,"Theme %d preserves the geometry-derived extraction route" % i)
		check(await walk_course(game,expected_course),"PC MR theme %d: the scout walks to extraction through real collision" % i)
		if i == 2:
			finish_result(game)
			var previous := game.get_instance_id()
			var restart := InputEventKey.new()
			restart.physical_keycode = KEY_F5
			restart.pressed = true
			shell._unhandled_input(restart)
			var restarted := await wait_for_phase(shell,Shell.Phase.MISSION)
			check(restarted and shell.scene_content.get_instance_id() != previous
				and shell.scene_content.arena.mission_course() == expected_course
				and shell.scene_content.biome == 2 and shell.scene_content.weapon.rounds == 30,
				"Desktop restart keeps the MR mesh, theme and route with a fresh mission")
		shell.open_menu()
		if not await wait_for_phase(shell,Shell.Phase.MENU):
			check(false,"PC MR theme %d returns to the mode menu" % i)
			return
	shell.queue_free()
	await process_frame

func enter_pc_biome(shell: Node, biome: int, scanned: bool) -> bool:
	select_card(shell,Screen.SCAN_CARD if scanned else Screen.PRESET_CARD)
	check(shell.menu_ui.page == (Screen.Page.SCAN_SCENES if scanned else Screen.Page.PRESET_SCENES),
		"PC opens the shared %s theme chooser" % ("scanned-map" if scanned else "preset-map"))
	select_card(shell,Screen.BIOME_CARDS[biome])
	return await wait_for_phase(shell,Shell.Phase.MISSION)

func check_virtual_environment(arena: Node, label: String) -> void:
	var sky_present := false
	for child in arena.get_children():
		if child is WorldEnvironment and child.environment != null:
			var environment: Environment = child.environment
			sky_present = environment.background_mode == Environment.BG_SKY and environment.sky != null and \
				environment.sky.sky_material != null
			break
	check(sky_present,label+" renders its complete virtual sky")

func check_sheltered_start(game: Node, label: String) -> void:
	finish_intro(game)
	await physics_frame
	var hero: OutpostActor = game.hero
	var screen := game.arena.get_node_or_null("SpawnCoverFront") as MeshInstance3D
	var blocked := false
	if screen != null:
		var head := hero.joint_world(hero.head_joint)
		var front := (screen.global_position-hero.global_position).slide(Vector3.UP)
		var from := head+front+front.normalized()*.3
		var ray := PhysicsRayQueryParameters3D.create(from,head,MeshTargets.STRUCTURE)
		var hit := hero.get_world_3d().direct_space_state.intersect_ray(ray)
		blocked = not hit.is_empty() and hit.collider.get_parent() == screen
	var safe := true
	for _frame in 360:
		await physics_frame
		if hero.health != 6 or game.guards.any(func(guard: GuardBrain): return guard.has_seen):
			safe = false
			break
	check(blocked and safe,label+" shelter blocks a real sight ray and idle player stays undetected for six seconds")

func finish_intro(game: Node) -> void:
	var show: Node = game.presentation
	if show==null or show.phase!=show.Phase.INTRO: return
	check(not game.desktop.active and game.desktop.input_locked and game.elapsed==0.,
		"Preset introduction keeps combat and clock paused")
	show.set_process(false)
	show.advance(show.INTRO_SECONDS)
	show.advance(1.)
	check(not show.busy() and not game.desktop.input_locked and game.desktop.camera.environment==show.saved_environment,
		"Introduction restores the mission camera and releases input")

func finish_result(game: Node) -> void:
	var show: Node = game.presentation
	if show==null or not show.busy(): return
	check(not game.can_restart(),"Mission end blocks restart while fading")
	show.set_process(false)
	show.advance(1.)
	show.advance(1.)
	check(show.result_ready and game.can_restart(),"Two fades reveal the result before restart")

func walk_course(game: Node, course: PackedVector3Array) -> bool:
	var hero: OutpostActor = game.hero
	for spot in course:
		var reached := false
		for _frame in 1600:
			var gap := (spot-hero.position).slide(Vector3.UP)
			if gap.length() < .18:
				reached = true
				break
			await physics_frame
			hero.move_ground(gap.normalized(),minf(3.4,gap.length()*8.),1./60.)
		if not reached:
			return false
	game._physics_process(1./60.)
	return game.mission == game.Mission.COMPLETE
