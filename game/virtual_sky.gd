extends RefCounted
## Shared skies for the preset arenas and their cinematic introductions.

static func build(biome: int) -> Sky:
	var sky := Sky.new()
	if biome == 0:
		var panorama := PanoramaSkyMaterial.new()
		panorama.panorama = preload("res://assets/environment/dust_basin_sky.jpg")
		sky.sky_material = panorama
	else:
		var material := ProceduralSkyMaterial.new()
		material.sky_top_color = Color("#527d9e") if biome == 1 else Color("#5d859e")
		material.sky_horizon_color = Color("#c9d7c5") if biome == 1 else Color("#dce9ef")
		material.ground_horizon_color = material.sky_horizon_color
		material.ground_bottom_color = Color("#6d8473") if biome == 1 else Color("#aebfca")
		material.sun_angle_max = 13.
		material.use_debanding = true
		sky.sky_material = material
	return sky
