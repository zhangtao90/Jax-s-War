shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled, depth_draw_never;

uniform float angle_rad = 0.0;
uniform float blade_count = 5.0;
uniform float half_chord = 0.023;
uniform float shutter_sectors = 0.4;
uniform vec4 blade_tint : source_color = vec4(0.15, 0.18, 0.19, 1.0);

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float theta = atan(p.y, p.x + 0.00001);
	float sectors = blade_count / TAU;
	// One evenly spaced blade pattern at the current cinematic time.
	float offset = fract((theta + angle_rad) * sectors + 0.5) - 0.5;
	float pixel_width = length(fwidth(p));
	float aa = clamp(pixel_width * sectors / max(r, 0.11), 0.002, 0.15);
	float chord = half_chord * (1.0 - 0.40 * smoothstep(0.74, 1.0, r));
	float core_width = chord * sectors / max(r, 0.13);
	float blade = 1.0 - smoothstep(max(core_width - aa * 0.5, 0.0), core_width + aa, abs(offset));
	// Fixed time exposure: the soft arc trails the denser blade, with no dependency on FPS.
	float trail = smoothstep(-aa, core_width + aa, offset)
		* (1.0 - smoothstep(shutter_sectors * 0.28, shutter_sectors + aa, offset));
	float inside = 1.0 - smoothstep(0.97 - pixel_width, 1.0 + pixel_width, r);
	float rim = smoothstep(0.91 - pixel_width, 0.995, r);
	float flutter = 0.5 + 0.5 * cos(theta * 3.0 - angle_rad * 0.75);
	float disk = 0.07 + 0.045 * r + rim * (0.15 + 0.035 * flutter);
	float spokes = smoothstep(0.043, 0.12, r) * (0.49 * blade + 0.23 * trail);

	ALBEDO = blade_tint.rgb;
	ALPHA = inside * clamp(disk + spokes, 0.0, 0.72);
}
