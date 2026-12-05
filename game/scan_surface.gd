extends RefCounted
## The arena authoring material binds one ARM texture twice. Reuse its two
## channels from one sample, preserving all original textures and UV math.

const UV_SHADER := preload("res://game/scan_surface_uv.gdshader")
const WORLD_SHADER := preload("res://game/scan_surface_world.gdshader")
const SOURCE_TAG := &"arena_scan_material"

static func fuse_arm(source: StandardMaterial3D) -> ShaderMaterial:
	if source == null or not source.has_meta(SOURCE_TAG) or not source.ao_enabled \
			or not source.normal_enabled or source.roughness_texture == null \
			or source.albedo_texture == null or source.normal_texture == null \
			or source.roughness_texture != source.ao_texture \
			or source.roughness_texture_channel != BaseMaterial3D.TEXTURE_CHANNEL_GREEN \
			or source.ao_texture_channel != BaseMaterial3D.TEXTURE_CHANNEL_RED \
			or source.metallic != 0.0 or source.ao_on_uv2 or source.vertex_color_is_srgb \
			or source.uv1_triplanar != source.uv1_world_triplanar \
			or source.texture_filter != BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS \
			or source.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
			or source.cull_mode != BaseMaterial3D.CULL_BACK \
			or source.shading_mode != BaseMaterial3D.SHADING_MODE_PER_PIXEL \
			or source.diffuse_mode != BaseMaterial3D.DIFFUSE_BURLEY \
			or source.specular_mode != BaseMaterial3D.SPECULAR_SCHLICK_GGX \
			or not source.texture_repeat:
		return null
	for feature in BaseMaterial3D.FEATURE_MAX:
		if feature not in [BaseMaterial3D.FEATURE_NORMAL_MAPPING, BaseMaterial3D.FEATURE_AMBIENT_OCCLUSION] \
				and source.get_feature(feature):
			return null
	var result := ShaderMaterial.new()
	result.shader = WORLD_SHADER if source.uv1_triplanar else UV_SHADER
	result.set_shader_parameter(&"albedo", source.albedo_color)
	result.set_shader_parameter(&"texture_albedo", source.albedo_texture)
	result.set_shader_parameter(&"texture_normal", source.normal_texture)
	result.set_shader_parameter(&"texture_arm", source.roughness_texture)
	result.set_shader_parameter(&"normal_scale", source.normal_scale)
	result.set_shader_parameter(&"roughness", source.roughness)
	result.set_shader_parameter(&"specular", source.metallic_specular)
	result.set_shader_parameter(&"ao_light_affect", source.ao_light_affect)
	result.set_shader_parameter(&"vertex_tint", source.vertex_color_use_as_albedo)
	result.set_shader_parameter(&"uv1_scale", source.uv1_scale)
	result.set_shader_parameter(&"uv1_offset", source.uv1_offset)
	if source.uv1_triplanar:
		result.set_shader_parameter(&"uv1_blend_sharpness", source.uv1_triplanar_sharpness)
	return result

static func apply(arena: Node3D) -> void:
	var converted := {}
	for node: GeometryInstance3D in arena.find_children("*", "GeometryInstance3D", true, false):
		var source := node.material_override as StandardMaterial3D
		if source == null or not source.has_meta(SOURCE_TAG):
			continue
		if not converted.has(source):
			converted[source] = fuse_arm(source)
		if converted[source] != null:
			node.material_override = converted[source]
