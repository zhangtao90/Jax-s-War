shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, fog_disabled;
uniform sampler2D hud_texture : source_color, filter_linear, repeat_disable;
uniform vec4 region = vec4(0.,0.,1.,1.);
void fragment() {
	vec4 color = texture(hud_texture,region.xy + UV * region.zw);
	ALBEDO = color.rgb;
	ALPHA = color.a;
}
