extends Node
## One frozen snapshot per build request; SDK acquisition continues independently.

const HeightMap := preload("res://game/mr_heightmap.gd")
const Indicator := preload("res://game/mr_map_indicator.gd")
enum State { EXPLORING, BUILDING, FAILED, READY, STOPPED }
const FAILURE_SECONDS := 2.0

var state := State.EXPLORING
var frozen_raw_mesh: Array = []
var frozen_context := {}
var output := {}
var archive_dir := ""
var worker: HeightMap
var task_id := -1
var failure_left := 0.0
var controls: SwanControls
var preview_units_per_metre := 1.
var overlay: Node3D
var panel: MeshInstance3D
var viewport: SubViewport
var indicator: Indicator
var last_error := ""

func configure(rig: SwanControls) -> void:
	controls = rig
	preview_units_per_metre = rig.units_per_metre()
	viewport = SubViewport.new()
	viewport.size = Indicator.SIZE
	viewport.disable_3d = true
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	indicator = Indicator.new()
	viewport.add_child(indicator)
	panel = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(.78,.165)*preview_units_per_metre
	panel.mesh = quad
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_texture = viewport.get_texture()
	material.no_depth_test = true
	material.render_priority = 120
	panel.material_override = material
	panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	panel.position = Vector3(0,-.27,-.86)*preview_units_per_metre
	controls.camera.add_child(panel)
	panel.hide()

func request_build(snapshot: Array, context: Dictionary, save := false) -> bool:
	if state in [State.BUILDING,State.FAILED,State.STOPPED]:
		return false
	# Copy the packed arrays now, before any SDK tick can publish newer geometry.
	frozen_raw_mesh = []
	for chunk: Dictionary in snapshot:
		var copy := chunk.duplicate(true)
		copy["vertices"] = (chunk.get("vertices",PackedVector3Array()) as PackedVector3Array).duplicate()
		copy["indices"] = (chunk.get("indices",PackedInt32Array()) as PackedInt32Array).duplicate()
		frozen_raw_mesh.append(copy)
	frozen_context = context.duplicate(true)
	frozen_context["name"] = "固化原始mesh"
	frozen_context["frozen_ms"] = Time.get_ticks_msec()
	archive_dir = ""
	if save:
		archive_dir = "user://mr_maps/%d_%d_e%d_r%d" % [int(Time.get_unix_time_from_system()),
			Time.get_ticks_msec(),int(context.get("epoch",0)),int(context.get("revision",0))]
	state = State.BUILDING
	last_error = ""
	# A cancelled placement worker can still be unwinding on the previous map.
	# Replace this reference instead of clearing the published snapshot in place.
	output = {}
	_clear_overlay()
	_set_indicator(true)
	indicator.failed = false
	indicator.title = "正在建立场景地图......"
	indicator.amount = 0.
	indicator.detail = "保存固化原始mesh" if save else "复制当前空间网格"
	worker = HeightMap.new()
	task_id = WorkerThreadPool.add_task(worker.run.bind(frozen_raw_mesh,frozen_context,archive_dir))
	print("SWAN_MR_MAP_FROZEN epoch=",context.get("epoch",-1)," revision=",context.get("revision",-1),
		" chunks=",frozen_raw_mesh.size()," archive=",archive_dir)
	return true

func resume_scan() -> void:
	assert(state == State.READY)
	state = State.EXPLORING
	frozen_raw_mesh = []
	frozen_context = {}
	output = {}
	archive_dir = ""
	_clear_overlay()

func _process(delta: float) -> void:
	if task_id >= 0:
		if not WorkerThreadPool.is_task_completed(task_id):
			if state == State.BUILDING:
				var progress := worker.status()
				indicator.amount = progress.progress
				indicator.detail = progress.step
			return
		WorkerThreadPool.wait_for_task_completion(task_id)
		task_id = -1
		if state == State.STOPPED:
			queue_free()
			return
		if worker.error.is_empty() and not worker.result.is_empty():
			output = worker.result
			_draw_output()
			state = State.READY
			_set_indicator(false)
			print("SWAN_MR_MAP_READY ",JSON.stringify({"floor_y": output.floor_y,
				"cells": output.component.cells,"area_m2": output.component.area_m2,
				"span": str(output.component.span_m),"triangles": output.geometry.indices.size()/3,
				"projection": output.projection_evidence,
				"elapsed_ms": output.elapsed_ms,"archive": archive_dir}))
		else:
			state = State.FAILED
			last_error = worker.error if not worker.error.is_empty() else "地图生成被中断，请双击右扳机重试"
			failure_left = FAILURE_SECONDS
			indicator.failed = true
			indicator.detail = last_error
			print("SWAN_MR_MAP_REJECTED ",last_error)
		if not archive_dir.is_empty():
			var decision := FileAccess.open(archive_dir.path_join("判据.json"),FileAccess.WRITE)
			if decision != null:
				decision.store_string(JSON.stringify({"passed": state == State.READY,"error": last_error,
					"floor": worker.floor_evidence,"cell_size_m": HeightMap.CELL,"sigma_m": HeightMap.SIGMA,
					"projection": worker.projection_evidence,
					"component": output.get("component",{}),"elapsed_ms": output.get("elapsed_ms",0)}, "\t"))
				decision.close()
		worker = null
	if state == State.FAILED:
		failure_left -= delta
		if failure_left <= 0.:
			state = State.EXPLORING
			_set_indicator(false)

func _draw_output() -> void:
	overlay = Node3D.new()
	overlay.name = "MRSceneMap"
	overlay.scale = Vector3.ONE*preview_units_per_metre
	controls.origin.add_child(overlay)
	var geometry: Dictionary = output.geometry
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = output.envelope.vertices
	arrays[Mesh.ARRAY_INDEX] = output.envelope.indices
	var terrain := ArrayMesh.new()
	terrain.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var surface := MeshInstance3D.new()
	surface.name = "平滑地形mesh"
	surface.mesh = terrain
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(.16,.57,.97,.32)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	surface.material_override = material
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	overlay.add_child(surface)
	arrays[Mesh.ARRAY_VERTEX] = geometry.grid_vertices
	arrays[Mesh.ARRAY_INDEX] = null
	arrays[Mesh.ARRAY_COLOR] = geometry.grid_colors
	var grid := ArrayMesh.new()
	grid.add_surface_from_arrays(Mesh.PRIMITIVE_LINES,arrays)
	var cells := MeshInstance3D.new()
	cells.name = "占据高程图10cm"
	cells.mesh = grid
	material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(1,1,1,.86)
	material.render_priority = 2
	cells.material_override = material
	cells.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	overlay.add_child(cells)

func _set_indicator(show: bool) -> void:
	panel.visible = show
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if show else SubViewport.UPDATE_DISABLED
	controls.hud.present(not show and state != State.STOPPED)

func _clear_overlay() -> void:
	if is_instance_valid(overlay):
		overlay.hide()
		overlay.queue_free()
		overlay = null

func stop() -> void:
	state = State.STOPPED
	if worker != null:
		worker.cancel()
	_clear_overlay()
	_set_indicator(false)
	if task_id < 0:
		queue_free()

func _exit_tree() -> void:
	if worker != null:
		worker.cancel()
	if task_id >= 0:
		WorkerThreadPool.wait_for_task_completion(task_id)
		task_id = -1
	_clear_overlay()
	if is_instance_valid(panel):
		panel.queue_free()
