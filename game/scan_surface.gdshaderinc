uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D texture_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D texture_arm : hint_roughness_g, filter_linear_mipmap, repeat_enable;
uniform sampler2D texture_normal : hint_roughness_normal, filter_linear_mipmap, repeat_enable;
uniform float roughness = 0.93;
uniform float normal_scale = 1.0;
uniform float specular = 0.5;
uniform float ao_light_affect = 0.0;
uniform bool vertex_tint = false;
uniform vec3 uv1_scale = vec3(1.0);
uniform vec3 uv1_offset = vec3(0.0);

#ifdef SCAN_WORLD_TRIPLANAR
uniform float uv1_blend_sharpness = 1.0;
varying vec3 uv1_power_normal;
varying vec3 uv1_triplanar_pos;
#endif

void vertex() {
#ifdef SCAN_WORLD_TRIPLANAR
	// Match the world triplanar basis in Godot's StandardMaterial3D.
	vec3 normal = MODEL_NORMAL_MATRIX * NORMAL;
	TANGENT = vec3(0.0, 0.0, -1.0) * abs(normal.x);
	TANGENT += vec3(1.0, 0.0, 0.0) * abs(normal.y);
	TANGENT += vec3(1.0, 0.0, 0.0) * abs(normal.z);
	TANGENT = inverse(MODEL_NORMAL_MATRIX) * normalize(TANGENT);
	BINORMAL = vec3(0.0, 1.0, 0.0) * abs(normal.x);
	BINORMAL += vec3(0.0, 0.0, -1.0) * abs(normal.y);
	BINORMAL += vec3(0.0, 1.0, 0.0) * abs(normal.z);
	BINORMAL = inverse(MODEL_NORMAL_MATRIX) * normalize(BINORMAL);
	uv1_power_normal = pow(abs(normal), vec3(uv1_blend_sharpness));
	uv1_power_normal /= dot(uv1_power_normal, vec3(1.0));
	uv1_triplanar_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz * uv1_scale + uv1_offset;
	uv1_triplanar_pos *= vec3(1.0, -1.0, 1.0);
#else
	UV = UV * uv1_scale.xy + uv1_offset.xy;
#endif
}

#ifdef SCAN_WORLD_TRIPLANAR
vec4 triplanar_texture(sampler2D tex, vec3 weights, vec3 position) {
	vec4 value = vec4(0.0);
	value += texture(tex, position.xy) * weights.z;
	value += texture(tex, position.xz) * weights.y;
	value += texture(tex, position.zy * vec2(-1.0, 1.0)) * weights.x;
	return value;
}
#endif

void fragment() {
#ifdef SCAN_WORLD_TRIPLANAR
	vec4 albedo_tex = triplanar_texture(texture_albedo, uv1_power_normal, uv1_triplanar_pos);
	vec4 arm_tex = triplanar_texture(texture_arm, uv1_power_normal, uv1_triplanar_pos);
	NORMAL_MAP = triplanar_texture(texture_normal, uv1_power_normal, uv1_triplanar_pos).rgb;
#else
	vec4 albedo_tex = texture(texture_albedo, UV);
	vec4 arm_tex = texture(texture_arm, UV);
	NORMAL_MAP = texture(texture_normal, UV).rgb;
#endif
	if (vertex_tint) {
		albedo_tex *= COLOR;
	}
	ALBEDO = albedo.rgb * albedo_tex.rgb;
	// The authored material is dielectric. Only red (AO) and green
	// (roughness) from its existing packed texture participate in shading.
	METALLIC = 0.0;
	SPECULAR = specular;
	ROUGHNESS = arm_tex.g * roughness;
	NORMAL_MAP_DEPTH = normal_scale;
	AO = arm_tex.r;
	AO_LIGHT_AFFECT = ao_light_affect;
}
