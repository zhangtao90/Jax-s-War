shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;
varying float tone;
varying float tip;
void vertex(){
	vec2 p=MODEL_MATRIX[3].xz;
	float gust=smoothstep(-.4,.8,sin(dot(p,vec2(.32,.19))-TIME*.72)+.4*sin(p.y*.39+TIME*.43));
	tip=UV.y;
	vec3 wind=(inverse(MODEL_MATRIX)*vec4(.075,0.,.039,0.)).xyz;
	VERTEX+=wind*gust*sin(TIME*2.1+p.x*.49+p.y*.26+INSTANCE_CUSTOM.r)*tip;
	tone=INSTANCE_CUSTOM.r*.22+.12*sin(p.x*.15+p.y*.19)+UV.x*.07;
}
void fragment(){
	ALBEDO=mix(vec3(.012,.035,.014),vec3(.038,.105,.032),clamp(.2+tone+tip*.40,0.,1.));
	NORMAL=normalize((VIEW_MATRIX*vec4(0.,1.,0.,0.)).xyz);
	ROUGHNESS=1.;
}
