shader_type spatial;
render_mode blend_mix,depth_draw_opaque,diffuse_lambert,specular_disabled;
varying vec3 at;
varying vec3 wn;
void vertex() {
	at=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	wn=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
void fragment() {
	ALPHA=COLOR.a;
	if (ALPHA<=.001) { discard; }
	float rim=smoothstep(25.,42.,max(abs(at.x),abs(at.z)));
	float fold=sin(at.x*.17+at.z*.092+2.*sin(at.z*.07));
	float slope=1.-clamp(wn.y,0.,1.);
	float outcrop=smoothstep(.035,.24,slope+fold*.085+.042*sin(at.y*1.8+at.x*.20));
	vec3 rock=mix(vec3(.115,.149,.16),vec3(.22,.25,.26),.5+.5*fold);
	ALBEDO=mix(COLOR.rgb,rock,rim*outcrop*.91);
	ROUGHNESS=1.;
}
