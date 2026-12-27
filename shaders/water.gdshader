shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;

// 程序化湖面：
// - 用「地形高度场纹理」直接计算水面到湖底的垂直深度（水深 = 湖面高度 − 该点地形高度），
//   决定颜色深浅、透明度和岸边浪花。
// - 不再读取屏幕深度纹理（hint_depth_texture）：在开启 MSAA 时，4.8 下屏幕深度纹理在
//   地形/水面交界的浅水带会解析出成片错误的深度值，导致湖岸出现一条条断续条纹；
//   高度场方案与抗锯齿、视角完全无关，也省掉一次屏幕读取。
// - 两层滚动的法线噪声制造细碎波纹；远处衰减，避免闪烁。
// - 菲涅尔混合天空色，太阳高光由引擎光照自然产生。

// 地形高度场（由 scripts/main.gd 按当前 TerrainGenerator 的 heights 生成，单位：米）
uniform sampler2D terrain_height_tex : filter_linear_mipmap, repeat_disable;
// 高度场覆盖的世界矩形：origin = 左上角 (min_x, min_z)，size = 边长；resolution = 每边顶点数
uniform vec2 terrain_origin = vec2(-1400.0, -1400.0);
uniform float terrain_size = 2800.0;
uniform float terrain_resolution = 385.0;
uniform float lake_level = 0.0;
uniform sampler2D normal_tex : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D breakup_tex : repeat_enable, filter_linear_mipmap;

uniform vec3 shallow_color : source_color = vec3(0.20, 0.52, 0.50);
uniform vec3 deep_color : source_color = vec3(0.016, 0.10, 0.19);
uniform vec3 horizon_tint : source_color = vec3(0.60, 0.76, 0.90);
uniform vec3 foam_color : source_color = vec3(0.90, 0.95, 0.96);

uniform float deep_depth = 16.0;
uniform float shore_depth = 3.0;
uniform float wave_strength = 0.48;
uniform float wave_scale_a = 0.0125;
uniform float wave_scale_b = 0.0330;
uniform float normal_a = 0.42;
uniform float normal_b = 0.20;
uniform float foam_width = 1.10;
uniform float foam_amount = 0.55;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// 采样世界坐标处的地形高度（米）。高度场按顶点网格排布：先把世界 XZ 映射到 0..1，
// 再对齐到纹素中心（uv = (i + 0.5) / n），这样在顶点处精确等于该顶点高度。
float terrain_height_at(vec2 world_xz) {
	vec2 grid = (world_xz - terrain_origin) / terrain_size;          // 0..1（顶点位置）
	vec2 uv = (grid * (terrain_resolution - 1.0) + 0.5) / terrain_resolution;
	return texture(terrain_height_tex, clamp(uv, vec2(0.0), vec2(1.0))).r;
}

void fragment() {
	// ---------- 1) 地形高度场 → 水深 ----------
	float terrain_h = terrain_height_at(world_pos.xz);
	float water_depth = max(lake_level - terrain_h, 0.0);

	// ---------- 2) 动态波纹法线 ----------
	vec2 p = world_pos.xz;
	vec3 na = texture(normal_tex, p * wave_scale_a + vec2(TIME * 0.014, TIME * 0.008)).rgb;
	vec3 nb = texture(normal_tex, p * wave_scale_b + vec2(-TIME * 0.022, TIME * 0.015)).rgb;
	vec2 slope = (na.xy * 2.0 - 1.0) * normal_a + (nb.xy * 2.0 - 1.0) * normal_b;
	float cam_dist = distance(world_pos, CAMERA_POSITION_WORLD);
	float wave_fade = mix(wave_strength, wave_strength * 0.30, smoothstep(80.0, 1100.0, cam_dist));
	vec3 n_world = normalize(vec3(-slope.x * wave_fade, 1.0, -slope.y * wave_fade));
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	// ---------- 3) 按水深混色 + 菲涅尔天空反射 ----------
	float breakup = texture(breakup_tex, p * 0.085 + vec2(TIME * 0.012, TIME * 0.004)).r;
	float depth_norm = clamp((water_depth - 0.25) / deep_depth, 0.0, 1.0);
	vec3 water_col = mix(shallow_color, deep_color, smoothstep(0.0, 1.0, depth_norm));
	water_col *= mix(0.92, 1.06, breakup); // 极轻微的明暗流动，让湖面不呆板
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = pow(1.0 - ndv, 4.0);
	water_col = mix(water_col, horizon_tint, fresnel * 0.55);

	float depth_alpha = smoothstep(0.0, 1.0, clamp(water_depth / shore_depth, 0.0, 1.0));
	float deep_alpha = mix(0.40, 0.93, smoothstep(0.0, 0.55, depth_norm));
	float alpha = clamp(deep_alpha * depth_alpha, 0.0, 1.0);

	// ---------- 4) 岸边浪花 ----------
	float foam_band = 1.0 - smoothstep(0.0, foam_width, water_depth);
	float foam = smoothstep(0.52, 0.80, breakup * 0.75 + foam_band * 0.45) * foam_band * foam_amount;
	water_col = mix(water_col, foam_color, foam);
	alpha = max(alpha, foam * 0.85);

	ALBEDO = water_col;
	ALPHA = alpha;
	ROUGHNESS = mix(0.06, 0.22, foam);
	SPECULAR = 0.68;
	METALLIC = 0.0;
}
