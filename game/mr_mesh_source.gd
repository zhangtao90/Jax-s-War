extends RefCounted
## Fixed desktop terrain and file input for the simulated XR regression.

const MeshFile := preload("res://game/mr_mesh_file.gd")
const PC_FIXTURE := "res://assets/environment/mr_test_terrain.res"
const EXPORTED_MESH := "user://mr_terrain"
const FIXTURE_SEED := 2941

var error := ""

func load_for_mission(use_fixture: bool, export_base := EXPORTED_MESH) -> Mesh:
	error = ""
	if use_fixture:
		var fixture := ResourceLoader.load(PC_FIXTURE) as Mesh
		if fixture == null:
			error = "未能读取 PC 内置测试地形。"
		return fixture
	for extension in [".glb",".obj"]:
		var path: String = export_base+extension
		if FileAccess.file_exists(path):
			var loader := MeshFile.new()
			var mesh: Mesh = loader.read(path)
			error = loader.error
			return mesh
	error = "未找到导出的地形。请将 mr_terrain.glb 或 mr_terrain.obj 放到应用数据目录。"
	return null
