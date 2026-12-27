extends SceneTree
## 一次性资源生成脚本：把材质 / 天空 / 环境配置写成 world/*.tres。
## 仅在调整美术参数时手动运行：
##   godot --headless --path . --script tools/build_world.gd
## 游戏运行时不依赖本脚本。

const WORLD_DIR := "res://world/"


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(WORLD_DIR))
	_build_terrain_material()
	_build_water_material()
	var sky_material := _build_sky_material()
	var sky := _build_sky(sky_material)
	var environment := _build_environment(sky)
	_save(environment, WORLD_DIR + "environment.tres")
	print("[build_world] done")
	quit()


func _save(resource: Resource, path: String) -> Resource:
	var err := ResourceSaver.save(resource, path, ResourceSaver.FLAG_CHANGE_PATH)
	if err != OK:
		push_error("Failed to save %s (error %d)" % [path, err])
		return resource
	return load(path)


func _build_terrain_material() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/terrain.gdshader")
	# 调色板使用 sRGB 数值（shader 中声明为 source_color）。
	mat.set_shader_parameter("grass_lush", Color(0.20, 0.31, 0.14))
	mat.set_shader_parameter("grass_meadow", Color(0.36, 0.43, 0.22))
	mat.set_shader_parameter("grass_dry", Color(0.50, 0.48, 0.30))
	mat.set_shader_parameter("sand_color", Color(0.58, 0.55, 0.47))
	mat.set_shader_parameter("lakebed_color", Color(0.24, 0.30, 0.25))
	mat.set_shader_parameter("rock_light", Color(0.46, 0.44, 0.40))
	mat.set_shader_parameter("rock_dark", Color(0.25, 0.24, 0.24))
	mat.set_shader_parameter("rock_warm", Color(0.46, 0.39, 0.31))
	mat.set_shader_parameter("snow_color", Color(0.92, 0.94, 0.97))
	mat.set_shader_parameter("snow_line", 308.0)
	mat.set_shader_parameter("treeline", 252.0)
	mat.set_shader_parameter("grass_roughness", 0.94)
	mat.set_shader_parameter("rock_roughness", 0.88)
	mat.set_shader_parameter("snow_roughness", 0.62)
	# Terrain Material 2.0：可选细节贴图的平铺尺度与混合强度。
	# 贴图开关（<layer>_<kind>_on）默认全部 false（纯程序化回退），
	# 运行时由 scripts/terrain_texture_binder.gd 检测到贴图后再置 true。
	for layer in TerrainTextureBinder.LAYERS:
		for kind in TerrainTextureBinder.KINDS:
			mat.set_shader_parameter("%s_%s_on" % [layer, kind], false)
		# Height 通道暂停（PR 审查意见）：开关保留并固定为 false，shader 不读取。
		for kind in TerrainTextureBinder.SUSPENDED_KINDS:
			mat.set_shader_parameter("%s_%s_on" % [layer, kind], false)
	mat.set_shader_parameter("grass_tile_size", 6.0)
	mat.set_shader_parameter("rock_tile_size", 14.0)
	mat.set_shader_parameter("sand_tile_size", 5.0)
	mat.set_shader_parameter("snow_tile_size", 16.0)
	mat.set_shader_parameter("rock_triplanar_sharpness", 6.0)
	mat.set_shader_parameter("detail_second_scale", 0.31)
	mat.set_shader_parameter("detail_second_mix", 0.35)
	mat.set_shader_parameter("albedo_texture_strength", 1.0)
	mat.set_shader_parameter("detail_tint_strength", 0.5)
	# Albedo 贴图色调增益：默认 1.0 保持元宝贴图的鲜亮色彩（用户明确偏好鲜艳，不做压暗/去饱和）。
	mat.set_shader_parameter("grass_albedo_tint", Color(1.0, 1.0, 1.0))
	mat.set_shader_parameter("rock_albedo_tint", Color(1.0, 1.0, 1.0))
	mat.set_shader_parameter("sand_albedo_tint", Color(1.0, 1.0, 1.0))
	mat.set_shader_parameter("snow_albedo_tint", Color(1.0, 1.0, 1.0))
	mat.set_shader_parameter("normal_texture_strength", 1.0)
	mat.set_shader_parameter("roughness_texture_strength", 0.85)
	# Height 边界扰动已暂停（PR 审查意见）：参数仅保留占位，shader 当前不读取。
	mat.set_shader_parameter("height_edge_strength", 0.5)
	_save(mat, WORLD_DIR + "terrain_material.tres")


func _build_water_material() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/water.gdshader")
	mat.set_shader_parameter("shallow_color", Color(0.20, 0.54, 0.52))
	mat.set_shader_parameter("deep_color", Color(0.022, 0.115, 0.20))
	mat.set_shader_parameter("horizon_tint", Color(0.60, 0.76, 0.90))
	mat.set_shader_parameter("foam_color", Color(0.90, 0.95, 0.96))
	mat.set_shader_parameter("deep_depth", 22.0)
	mat.set_shader_parameter("shore_depth", 3.0)
	mat.set_shader_parameter("wave_strength", 0.48)
	mat.set_shader_parameter("wave_scale_a", 0.0125)
	mat.set_shader_parameter("wave_scale_b", 0.0330)
	mat.set_shader_parameter("normal_a", 0.42)
	mat.set_shader_parameter("normal_b", 0.20)
	mat.set_shader_parameter("foam_width", 1.10)
	mat.set_shader_parameter("foam_amount", 0.55)
	_save(mat, WORLD_DIR + "water_material.tres")


func _build_sky_material() -> Resource:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/sky.gdshader")
	mat.set_shader_parameter("zenith_color", Color(0.09, 0.27, 0.62))
	mat.set_shader_parameter("mid_color", Color(0.28, 0.54, 0.86))
	mat.set_shader_parameter("horizon_color", Color(0.72, 0.84, 0.93))
	mat.set_shader_parameter("ground_color", Color(0.42, 0.49, 0.54))
	mat.set_shader_parameter("sun_color", Color(1.00, 0.91, 0.76))
	var sun_dir := Vector3(-0.64, 0.58, 0.50).normalized()
	mat.set_shader_parameter("sun_direction", sun_dir)
	mat.set_shader_parameter("sun_disc_inner", 0.99972)
	mat.set_shader_parameter("sun_disc_outer", 0.99956)
	mat.set_shader_parameter("sun_glow", 0.55)
	mat.set_shader_parameter("cloud_light", Color(0.98, 0.98, 0.99))
	mat.set_shader_parameter("cloud_shadow", Color(0.58, 0.66, 0.78))
	mat.set_shader_parameter("cloud_coverage", 0.58)
	mat.set_shader_parameter("cloud_softness", 0.20)
	mat.set_shader_parameter("cloud_scale", 0.82)
	mat.set_shader_parameter("cloud_altitude", 0.16)
	mat.set_shader_parameter("cloud_opacity", 0.88)
	return _save(mat, WORLD_DIR + "sky_material.tres")


func _build_sky(sky_material: Resource) -> Resource:
	var sky := Sky.new()
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	# 自定义 sky shader 若用 AUTOMATIC 会每帧重算辐射贴图；这里是静态天空，只烘焙一次。
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	return _save(sky, WORLD_DIR + "sky.tres")


func _build_environment(sky: Resource) -> Resource:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 0.75
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY

	# 色调映射：ACES 高光柔和、色彩对比自然。
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.05
	env.tonemap_white = 1.0

	# 环境光遮蔽：只给地形褶皱增加一点接触阴影，参数保持克制。
	env.ssao_enabled = true
	env.ssao_radius = 3.0
	env.ssao_intensity = 1.8
	env.ssao_power = 1.4
	env.ssao_detail = 0.5
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.25
	env.ssao_ao_channel_affect = 0.0

	# 辉光：让太阳圆盘与水面高光有轻微光晕。
	env.glow_enabled = true
	env.glow_normalized = false
	env.glow_intensity = 0.45
	env.glow_strength = 0.95
	env.glow_bloom = 0.02
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	env.glow_hdr_threshold = 1.05
	env.glow_hdr_scale = 1.6

	# 空气透视：淡蓝色指数雾，让远山逐层变淡、拉开空间纵深。
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Color(0.58, 0.70, 0.84)
	env.fog_light_energy = 0.90
	env.fog_sun_scatter = 0.20
	env.fog_density = 0.00026
	env.fog_aerial_perspective = 0.45
	env.fog_sky_affect = 0.0

	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.05
	return _save(env, WORLD_DIR + "environment.tres")
