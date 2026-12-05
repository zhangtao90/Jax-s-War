shader_type spatial;
render_mode blend_mix,depth_draw_opaque,cull_disabled;

uniform bool glacial = false;
varying vec2 metres;

void vertex() {
	metres=(MODEL_MATRIX*vec4(VERTEX,1.)).xz;
}

void fragment() {
	float opacity=1.-smoothstep(25.,53.,max(abs(metres.x),abs(metres.y)));
	if (opacity<=.001) { discard; }
	vec2 p=metres;
	float t=TIME*(glacial ? .52 : .94);
	vec2 k1=vec2(1.12,.73),k2=vec2(-.62,1.93);
	float a=dot(k1,p)+t,b=dot(k2,p)-t*1.22;
	vec2 fade=1.-smoothstep(vec2(.25),vec2(2.8),vec2(fwidth(a),fwidth(b)));
	vec2 ripple=vec2(cos(a),cos(b))*fade;
	float pool=.5+.5*sin(p.x*.16+sin(p.y*.22)+.45*sin(a)*fade.x);
	vec3 deep=glacial ? vec3(.023,.114,.164) : vec3(.012,.088,.063);
	vec3 shallow=glacial ? vec3(.12,.31,.35) : vec3(.054,.18,.114);
	ALBEDO=mix(deep,shallow,pool*.75);
	vec3 n=normalize(vec3(-.052*ripple.x,1.,-.062*ripple.y));
	NORMAL=normalize((VIEW_MATRIX*vec4(n,0.)).xyz);
	ROUGHNESS=glacial ? .31 : .39;
	SPECULAR=.36;
	ALPHA=opacity;
}
