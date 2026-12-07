shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
#include "res://game/snow_scree.gdshaderinc"

void fragment() {
	ALBEDO=snow_scree(COLOR.rgb);
	ROUGHNESS=1.;
}
