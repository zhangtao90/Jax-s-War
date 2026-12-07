extends RefCounted
const Terrain := preload("res://game/mr_terrain.gd")
const Layout := preload("res://game/mr_layout.gd")
const Scale := preload("res://game/scene_scale.gd")
var layout: Layout
var error := ""

func run(data: Dictionary) -> void:
	var terrain := Terrain.new()
	if not terrain.ingest_map(data,Scale.DEFAULT):
		error = terrain.error
		return
	var candidate := Layout.new()
	if not candidate.solve(terrain,2941):
		error = candidate.error
		return
	layout = candidate
