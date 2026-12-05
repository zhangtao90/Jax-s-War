@tool
extends EditorPlugin

class SwanExport extends EditorExportPlugin:
	func _get_name() -> String:
		return "SwanPicoManifest"

	func _supports_platform(platform: EditorExportPlatform) -> bool:
		return platform is EditorExportPlatformAndroid

	func _get_android_manifest_application_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
		if not "swan" in get_export_preset().get_custom_features().split(","):
			return ""
		# Same VR metadata as the official Godot OpenXR vendors Pico manifest.
		return """
        <meta-data android:name="pvr.app.type" android:value="vr" />
        <meta-data android:name="pvr.sdk.version" android:value="OpenXR" />
        <meta-data android:name="pvr.display.orientation" android:value="180" />
        <meta-data android:name="pxr.sdk.version_code" android:value="5800" />
        <meta-data android:name="enable_vst" android:value="1" />
        <meta-data android:name="enable_mr_safeguard" android:value="1" />
"""

var exporter := SwanExport.new()

func _enter_tree() -> void:
	if OS.get_environment("SWAN_BUILD") == "1":
		var settings := get_editor_interface().get_editor_settings()
		settings.set_setting("export/android/java_sdk_path",OS.get_environment("JAVA_HOME"))
		settings.set_setting("export/android/android_sdk_path",OS.get_environment("ANDROID_HOME"))
		settings.set_setting("export/android/shutdown_adb_on_exit",false)
	add_export_plugin(exporter)

func _exit_tree() -> void:
	remove_export_plugin(exporter)
