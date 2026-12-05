shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform vec4 soil : source_color = vec4(.29,.34,.16,1.);
uniform vec4 accent : source_color = vec4(.13,.20,.07,1.);
uniform vec4 rock : source_color = vec4(.25,.26,.22,1.);
varying vec3 local_position;
varying vec3 local_normal;
float hash(vec2 p) { return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453); }
float noise(vec2 p) {
	vec2 i=floor(p),f=fract(p); f=f*f*(3.-2.*f);
	return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),
		mix(hash(i+vec2(0.,1.)),hash(i+vec2(1.,1.)),f.x),f.y);
}
void vertex() { local_position=VERTEX; local_normal=NORMAL; }
void fragment() {
	vec3 p=local_position;
	float patches=noise(p.xz*.13);
	float grain=noise(p.xz*1.8+p.y*.35);
	float slope=1.-smoothstep(.48,.88,normalize(local_normal).y);
	vec3 color=mix(soil.rgb,accent.rgb,smoothstep(.34,.72,patches)*.65);
	color=mix(color,rock.rgb,slope*.8);
	ALBEDO=color*(.9+grain*.17);
	ROUGHNESS=.96;
}
