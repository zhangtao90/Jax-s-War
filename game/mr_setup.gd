extends Node

const Terrain := preload("res://game/mr_terrain.gd")
const Layout := preload("res://game/mr_layout.gd")
const Arena := preload("res://game/mr_arena.gd")
const MeshFile := preload("res://game/mr_mesh_file.gd")
const GAME := preload("res://game/outpost.tscn")

var screen: CanvasLayer
var status: Label
var meter: ProgressBar
var options: VBoxContainer
var game: Node3D
var last_layout: Layout
var sample_scenery := false
var busy := false

func _ready() -> void:
	if OS.has_feature("swan"):
		return
	_make_screen()
	var args := OS.get_cmdline_user_args()
	for arg in args:
		if arg in ["--terrain-a","--terrain-b","--terrain-c"]:
			_begin.call_deferred("",["--terrain-a","--terrain-b","--terrain-c"].find(arg))
			break
		if arg.begins_with("--terrain="):
			_begin.call_deferred(arg.trim_prefix("--terrain="),0)
			break

func _make_screen() -> void:
	screen = CanvasLayer.new()
	screen.layer = 5
	add_child(screen)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.add_child(center)
	var backdrop := ColorRect.new()
	backdrop.color = Color("#201c17")
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.add_child(backdrop)
	screen.move_child(backdrop,0)
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 560
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color("#312920")
	frame.border_color = Color("#705d46")
	frame.border_width_top = 2
	frame.content_margin_left = 32
	frame.content_margin_right = 32
	frame.content_margin_top = 28
	frame.content_margin_bottom = 28
	panel.add_theme_stylebox_override("panel",frame)
	center.add_child(panel)
	var column := VBoxContainer.new()
	var theme := Theme.new()
	theme.default_font = preload("res://assets/fonts/swan_chinese.ttf")
	theme.default_font_size = 16
	column.theme = theme
	column.add_theme_constant_override("separation",14)
	panel.add_child(column)
	var eyebrow := Label.new()
	eyebrow.text = "D—07  /  PC 地形试玩"
	eyebrow.modulate = Color("#e4ae76")
	column.add_child(eyebrow)
	var title := Label.new()
	title.text = "实景扫描地图 · 地形任务"
	title.add_theme_font_size_override("font_size",31)
	column.add_child(title)
	status = Label.new()
	status.custom_minimum_size = Vector2(480,62)
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.text = "选择地形 Mesh。街区、楼梯和撤离路线生成完毕后，进入任务。"
	column.add_child(status)
	meter = ProgressBar.new()
	meter.max_value = 1.
	meter.show_percentage = false
	meter.custom_minimum_size.y = 7
	meter.hide()
	column.add_child(meter)
	options = VBoxContainer.new()
	options.add_theme_constant_override("separation",8)
	column.add_child(options)
	_button("试玩模拟地形 A · 沙脊",_begin.bind("",0))
	_button("试玩模拟地形 B · 偏心山丘",_begin.bind("",1))
	_button("试玩模拟地形 C · 陡壁与折返楼梯",_begin.bind("",2))
	_button("从文件导入地形  /  OBJ、GLB、glTF",_choose_file)
	_button("返回盆地关卡",func(): get_tree().change_scene_to_packed(GAME))

func _button(text: String, action: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size.y = 43
	button.pressed.connect(action)
	options.add_child(button)

func _choose_file() -> void:
	var dialog := FileDialog.new()
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.filters = PackedStringArray(["*.obj,*.glb,*.gltf ; 地形网格"])
	dialog.file_selected.connect(func(path: String):
		dialog.queue_free()
		_begin(path,0))
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered(Vector2i(850,560))

func _begin(path: String, sample: int, seed_value := -1) -> void:
	if busy:
		return
	_start_loading()
	last_layout = null
	_progress(.06,"读取地形网格")
	await get_tree().process_frame
	var loader := MeshFile.new()
	var mesh: Mesh = Terrain.sample(sample) if path.is_empty() else loader.read(path)
	if mesh == null:
		_fail(loader.error)
		return
	var terrain := Terrain.new()
	_progress(.13,"采样地形与坡度")
	await get_tree().process_frame
	if not terrain.ingest(mesh):
		_fail(terrain.error)
		return
	var next := Layout.new()
	_progress(.29,"计算街区位置与登高路线")
	await get_tree().process_frame
	if not next.solve(terrain,randi() if seed_value < 0 else seed_value):
		_fail(next.error)
		return
	last_layout = next
	sample_scenery = path.is_empty()
	await _enter_mission()

func _start_loading() -> void:
	busy = true
	screen.show()
	options.hide()
	meter.show()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if is_instance_valid(game):
		remove_child(game)
		game.queue_free()
		game = null

func _enter_mission() -> void:
	var arena := Arena.new()
	arena.layout = last_layout
	arena.sample_scenery = sample_scenery
	game = GAME.instantiate()
	game.set_arena(arena)
	game.desktop_progress = _progress
	add_child(game)
	if not await game.desktop_ready:
		remove_child(game)
		game.queue_free()
		game = null
		_fail(arena.prepare_error)
		return
	_progress(1.,"任务就绪")
	await get_tree().process_frame
	screen.hide()
	busy = false
	print("MR READY | 地面街区 %d | 空中街区 %d | 楼梯组 %d | 折返 %d | 种子 %d | 起点 %s | 终点 %s" % [
		last_layout.blocks.size(),last_layout.sites.filter(func(s): return s.deck).size(),
		last_layout.links.filter(func(l): return not l.flights.is_empty()).size(),
		last_layout.links.filter(func(l): return not l.turns.is_empty()).size(),
		last_layout.placement_seed,last_layout.start,last_layout.goal])

func _progress(amount: float, label: String) -> void:
	meter.value = amount
	status.text = label

func _fail(message: String) -> void:
	_select(message)
	print("MR TERRAIN REJECTED | ",message)

func _select(message: String) -> void:
	status.text = message
	meter.hide()
	options.show()
	busy = false

func _unhandled_input(event: InputEvent) -> void:
	if busy or not is_instance_valid(game):
		return
	if game.restart_event(event):
		if not game.can_restart(): return
		_start_loading()
		_progress(.44,"重新加载同一地形任务")
		await get_tree().process_frame
		await _enter_mission()
		return
	if not (event is InputEventKey and event.pressed and not event.echo): return
	if event.physical_keycode == KEY_F6:
		_start_loading()
		last_layout = null
		_select("选择另一份地形网格，重新生成任务。")
	elif event.physical_keycode == KEY_ESCAPE and game.mission!=game.Mission.ACTIVE:
		_start_loading()
		get_tree().change_scene_to_file("res://game/swan.tscn")
