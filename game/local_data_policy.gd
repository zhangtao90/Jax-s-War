class_name LocalDataPolicy
extends RefCounted
## Release builds keep spatial scans and detailed telemetry in memory only.

const SPATIAL_DIAGNOSTICS := "user://enable-spatial-diagnostics"
const PERFORMANCE_DIAGNOSTICS := "user://enable-performance-diagnostics"
const SPATIAL_NOTICE_V1 := "user://spatial-data-notice-v1"

static func spatial_diagnostics_enabled() -> bool:
	return OS.is_debug_build() and FileAccess.file_exists(SPATIAL_DIAGNOSTICS)

static func performance_diagnostics_enabled() -> bool:
	return OS.is_debug_build() and FileAccess.file_exists(PERFORMANCE_DIAGNOSTICS)

static func spatial_notice_accepted() -> bool:
	return FileAccess.file_exists(SPATIAL_NOTICE_V1)

static func accept_spatial_notice() -> bool:
	var marker := FileAccess.open(SPATIAL_NOTICE_V1,FileAccess.WRITE)
	if marker == null:
		return false
	marker.store_string("1")
	marker.close()
	return true

static func purge_legacy_release_data() -> void:
	if OS.is_debug_build():
		return
	for path in ["user://mr_maps","user://performance"]:
		_remove_tree(path)

static func _remove_tree(path: String) -> void:
	var directory := DirAccess.open(path)
	if directory == null:
		return
	directory.list_dir_begin()
	var entry := directory.get_next()
	while not entry.is_empty():
		var child := path.path_join(entry)
		if directory.current_is_dir():
			_remove_tree(child)
		else:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(child))
		entry = directory.get_next()
	directory.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
