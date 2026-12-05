extends Node3D
## Render one wireframe per SDK entity, using its original vertices and edges.

const UPLOADS_PER_FRAME := 4
const UPLOAD_BUDGET_USEC := 2500

var entity_count: int:
	get:
		return _entities.size()
var triangle_count := 0
var _material := StandardMaterial3D.new()
var _entities := {}
var _pending: Array[Dictionary] = []
var _epoch := -1
var _revision := -1

func _ready() -> void:
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.albedo_color = Color("#63efc1")
	set_process(false)

func replace_snapshot(chunks: Array, epoch: int, revision: int) -> void:
	if epoch == _epoch and revision <= _revision:
		return
	if epoch != _epoch:
		for id in _entities.keys():
			_remove(id)
	_epoch = epoch
	_revision = revision
	_pending.clear()
	var present := {}
	for chunk: Dictionary in chunks:
		var id: String = chunk.id
		present[id] = true
		if not _entities.has(id) or _entities[id].version != chunk.version:
			_pending.append(chunk)
	for id in _entities.keys():
		if not present.has(id):
			_remove(id)
	set_process(not _pending.is_empty())
	if _pending.is_empty():
		_report()

func _process(_delta: float) -> void:
	if not visible:
		return
	var started := Time.get_ticks_usec()
	for i in UPLOADS_PER_FRAME:
		_upload(_pending.pop_back())
		if _pending.is_empty() or Time.get_ticks_usec()-started >= UPLOAD_BUDGET_USEC:
			break
	if _pending.is_empty():
		set_process(false)
		_report()

func _remove(id: String) -> void:
	var entry: Dictionary = _entities[id]
	entry.node.hide()
	entry.node.queue_free()
	triangle_count -= int(entry.triangles)
	_entities.erase(id)

func _upload(chunk: Dictionary) -> void:
	var indices: PackedInt32Array = chunk.indices
	var edges := PackedInt32Array()
	edges.resize(indices.size()*2)
	for i in range(0,indices.size(),3):
		var j := 2*i
		edges[j] = indices[i]
		edges[j+1] = indices[i+1]
		edges[j+2] = indices[i+1]
		edges[j+3] = indices[i+2]
		edges[j+4] = indices[i+2]
		edges[j+5] = indices[i]
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = chunk.vertices
	arrays[Mesh.ARRAY_INDEX] = edges
	var wire := ArrayMesh.new()
	wire.add_surface_from_arrays(Mesh.PRIMITIVE_LINES,arrays)
	var id: String = chunk.id
	var instance: MeshInstance3D
	if _entities.has(id):
		instance = _entities[id].node
		triangle_count -= int(_entities[id].triangles)
	else:
		instance = MeshInstance3D.new()
		instance.material_override = _material
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(instance)
	instance.mesh = wire
	@warning_ignore("integer_division")
	var triangles := indices.size()/3
	triangle_count += triangles
	_entities[id] = {"node": instance, "version": chunk.version, "triangles": triangles}

func _report() -> void:
	print("SWAN_MR_PREVIEW_MESH epoch=",_epoch," revision=",_revision,
		" chunks=",entity_count," triangles=",triangle_count)
