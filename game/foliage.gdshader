shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled, alpha_to_coverage;
uniform sampler2D leaves : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D clusters : filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 cluster_tint : source_color = vec4(.22,.41,.24,1.);
varying vec3 crown_normal;
void vertex() { crown_normal = normalize(MODEL_NORMAL_MATRIX*NORMAL); }
void fragment() {
	vec4 detail=texture(leaves,UV);
	// UV footprint in source texels; works per bough / per eye in a MultiMesh.
	vec2 size=vec2(textureSize(leaves,0));
	float footprint=max(length(dFdx(UV)*size),length(dFdy(UV)*size));
	float coarse=smoothstep(1.5,9.,footprint);
	float coverage=mix(detail.a,texture(clusters,UV).r,coarse);
	ALBEDO=mix(detail.rgb,cluster_tint.rgb,coarse*.86);
	NORMAL=normalize((VIEW_MATRIX*vec4(crown_normal,0.)).xyz);
	SPECULAR=0.;
	ROUGHNESS=1.;
	ALPHA=coverage;
	ALPHA_SCISSOR_THRESHOLD=.30;
	ALPHA_ANTIALIASING_EDGE=.22;
	ALPHA_TEXTURE_COORDINATE=UV*size;
}
