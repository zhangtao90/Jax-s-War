shader_type spatial;
render_mode specular_schlick_ggx;

uniform vec4 deep_water : source_color = vec4(0.13, 0.27, 0.28, 1.0);
uniform vec4 shallow_water : source_color = vec4(0.28, 0.39, 0.32, 1.0);

void fragment() {
	vec2 p = UV;
	float radial = max(abs(p.x), abs(p.y));
	float distance_to_bank = min(radial - 36.0, 47.55 - radial);
	float shallows = 1.0 - smoothstep(0.0, 2.8, distance_to_bank);
	float a = p.x * 2.25 + p.y * 0.81 + TIME * 0.88;
	float b = p.x * 0.74 - p.y * 3.1 - TIME * 1.31;
	float c = (p.x + p.y) * 4.4 + TIME * 1.60;
	float surface_tint = 0.91 + sin(a) * 0.043 + sin(b) * 0.032 + sin(c) * 0.021;
	float ripple = pow(0.5 + 0.5 * sin(distance_to_bank * 11.0 + sin(a) * 0.75 - TIME * 1.4), 6.0);
	vec3 color = mix(deep_water.rgb, shallow_water.rgb, shallows) * surface_tint;
	ALBEDO = color + vec3(0.032, 0.030, 0.018) * ripple * shallows;
	NORMAL_MAP = normalize(vec3(cos(a) * 0.12 + cos(c) * 0.035, cos(b) * 0.10, 1.0)) * 0.5 + 0.5;
	ROUGHNESS = mix(0.24, 0.45, shallows);
	SPECULAR = 0.5;
}
