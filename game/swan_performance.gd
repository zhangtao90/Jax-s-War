extends Node
## Frame intervals are wall time; CPU/GPU are renderer measurements, not FPS.

const LocalData := preload("res://game/local_data_policy.gd")
var game: Node3D
var frames: Array[Dictionary] = []
var last_us := 0
var report_us := 0
var log_file: FileAccess
var sequence := 0
var check_hands := false
var grass_trial:=false
var grass_stage:=0
var grass_seconds:=0.
var grass_node:Node3D
var diagnostics_enabled := false

func _ready() -> void:
	var check_file := "user://check-feedback-once"
	check_hands = OS.is_debug_build() and FileAccess.file_exists(check_file) and DirAccess.remove_absolute(check_file)==OK
	var grass_file:="user://grass-ab"
	if OS.is_debug_build() and game.biome==1 and FileAccess.file_exists(grass_file) and DirAccess.remove_absolute(grass_file)==OK:
		grass_node=game.arena.get_node_or_null("LowRainforestGrass")
		grass_trial=grass_node!=null
	diagnostics_enabled = LocalData.performance_diagnostics_enabled()
	if diagnostics_enabled:
		var directory := "user://performance"
		DirAccess.make_dir_recursive_absolute(directory)
		var path := directory+"/swan-"+str(Time.get_unix_time_from_system())+".jsonl"
		log_file = FileAccess.open(path,FileAccess.WRITE)
		print("SWAN_PERF_FILE ",ProjectSettings.globalize_path(path))
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(),true)

func percentile(values: Array, fraction: float) -> float:
	if values.is_empty():
		return 0.
	values.sort()
	return values[clampi(int((values.size()-1)*fraction),0,values.size()-1)]

func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var controls := game.desktop as SwanControls
	if controls == null:
		return
	var focused := controls.head_tracked() and controls.xr != null and controls.xr.get_session_state() == OpenXRInterface.SESSION_STATE_FOCUSED
	if grass_trial and focused and controls.active:
		grass_seconds+=_delta
		if grass_seconds>=20.:
			grass_stage+=1
			grass_seconds=0.
			frames.clear()
			grass_node.visible=grass_stage in [0,3,4]
			print("SWAN_GRASS_AB stage=",grass_stage," visible=",grass_node.visible)
			if grass_stage>=4:grass_trial=false
	if check_hands and sequence>=7 and focused and controls.active and controls.left.get_has_tracking_data() and controls.right.get_has_tracking_data():
		check_hands = false
		controls.shot_feedback()
		controls.hit_feedback()
		print("SWAN_HAPTIC_CHECK requested one right effect and one left effect; tracking and focus valid")
	var rid := get_viewport().get_viewport_rid()
	if focused and last_us > 0:
		frames.append({"at":now,"ms":(now-last_us)/1000.,
			"cpu":RenderingServer.viewport_get_measured_render_time_cpu(rid),
			"gpu":RenderingServer.viewport_get_measured_render_time_gpu(rid),
			"simulation":game.simulation_ms})
	else:
		frames.clear()
	last_us = now if focused else 0
	while not frames.is_empty() and now-int(frames[0].at) > 5000000:
		frames.pop_front()
	if now-report_us < 1000000:
		return
	report_us = now
	var intervals: Array = []
	var cpu: Array = []
	var gpu: Array = []
	var simulation := {"hero":[],"guards":[],"total":[]}
	for frame in frames:
		intervals.append(frame.ms)
		cpu.append(frame.cpu)
		gpu.append(frame.gpu)
		for stage in simulation:
			if frame.simulation.has(stage):
				simulation[stage].append(frame.simulation[stage])
	var median := percentile(intervals,.5)
	var p95 := percentile(intervals,.95)
	var interval_sum := 0.
	for value: float in intervals:
		interval_sum += value
	sequence += 1
	var record := {"sequence":sequence,"monotonic_us":now,"focused":focused,
		"samples":frames.size(),"window_seconds":(now-int(frames[0].at))/1000000. if frames.size()>1 else 0.,
		"frame_median_ms":median,"frame_p95_ms":p95,"fps_median":1000./median if median>0 else 0.,
		"fps_average":1000.*intervals.size()/interval_sum if interval_sum>0 else 0.,
		"fps_p5":1000./p95 if p95>0 else 0.,"frame_max_ms":percentile(intervals,1.),
		"render_cpu_median_ms":percentile(cpu,.5),"render_gpu_median_ms":percentile(gpu,.5),
		"simulation_hero_median_ms":percentile(simulation.hero,.5),
		"simulation_guards_median_ms":percentile(simulation.guards,.5),
		"simulation_total_median_ms":percentile(simulation.total,.5),
		"simulation_total_p95_ms":percentile(simulation.total,.95),
		"render_cpu_p95_ms":percentile(cpu,.95),"render_gpu_p95_ms":percentile(gpu,.95),
		"process_ms":Performance.get_monitor(Performance.TIME_PROCESS)*1000.,
		"physics_ms":Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)*1000.,
		"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"triangles":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"visible_triangles":get_viewport().get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
		"shadow_triangles":get_viewport().get_render_info(Viewport.RENDER_INFO_TYPE_SHADOW, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),
		"vram_bytes":Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED),
		"renderer":RenderingServer.get_current_rendering_method(),"loaded_guards":game.guards.size(),
		"refresh_hz":controls.xr.display_refresh_rate if controls.xr != null else 0.}
	if diagnostics_enabled:
		record.merge({"session_state":controls.xr.get_session_state() if controls.xr != null else 0,
			"head_tracked":controls.head_tracked(),
			"head_position":str(controls.camera.global_position),"head_basis":str(controls.camera.global_basis),
			"left_tracked":controls.left.get_has_tracking_data(),"right_tracked":controls.right.get_has_tracking_data(),
			"left_stick":str(controls.left.get_vector2("primary")),"left_grip":controls.left.get_float("grip"),
			"right_grip":controls.right.get_float("grip"),"right_trigger":controls.right.get_float("trigger"),
			"controller_ray_visible":controls.controller_guide.line.visible,
			"controller_hit_visible":controls.controller_guide.endpoint.visible,
			"hero_position":str(game.hero.position),"rounds":game.weapon.rounds,"crouched":controls.crouched,
			"render_target":str(controls.xr.get_render_target_size()) if controls.xr != null else "",
			"haptic_requests":[controls.feedback_requests.x,controls.feedback_requests.y,controls.feedback_requests.z],
			"difficulty":"hell" if game.hell_mode else "easy",
			"grass_ab_stage":grass_stage if grass_trial else -1,
			"grass_ab_valid":grass_trial and grass_seconds>=6.,
			"grass_ab_seconds":grass_seconds,
			"grass_visible":grass_node.visible if grass_node!=null else true,
			"grass_triangles":grass_node.get_meta("triangles",0) if grass_node!=null else 0})
		if game.hell_director!=null:
			var d:RefCounted=game.hell_director
			record["hell_events"]=[d.heard,d.reports,d.deliveries,d.speculative_shots]
	if diagnostics_enabled and log_file != null:
		var encoded := JSON.stringify(record)
		log_file.store_line(encoded)
		log_file.flush()
	# Android's Godot logger truncates long lines. Keep a bounded console
	# summary; the device JSONL retains every measurement and input field.
	var summary := {}
	for key in ["sequence","focused","samples","window_seconds","fps_average","fps_median","fps_p5",
		"frame_median_ms","frame_p95_ms","render_cpu_median_ms","render_gpu_median_ms","physics_ms","refresh_hz"]:
		summary[key] = record[key]
	if diagnostics_enabled:
		print("SWAN_PERF ",JSON.stringify(summary))
	controls.hud_metrics={"fps":record.fps_average,"cpu":record.process_ms,"gpu":record.render_gpu_median_ms,
		"hz":record.refresh_hz if record.refresh_hz>0. else 90.}
	controls.update_hud(game)
