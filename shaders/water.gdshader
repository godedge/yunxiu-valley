shader_type spatial;
render_mode blend_mix, depth_draw_always, cull_back, diffuse_burley, specular_schlick_ggx;

// 程序化湖面：
// - 用深度纹理计算“水面到水底”的厚度，决定颜色深浅、透明度和岸边浪花。
// - 两层滚动的法线噪声制造细碎波纹；远处衰减，避免闪烁。
// - 菲涅尔混合天空色，太阳高光由引擎光照自然产生。

uniform sampler2D depth_texture : hint_depth_texture, filter_linear, repeat_disable;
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

void fragment() {
	// ---------- 1) 场景深度 → 水体厚度 ----------
	float raw_depth = texture(depth_texture, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, raw_depth);
	vec4 scene_view = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	scene_view.xyz /= max(scene_view.w, 0.0001);
	float scene_depth = -scene_view.z;
	float surface_depth = -VERTEX.z;
	float water_depth = max(scene_depth - surface_depth, 0.0);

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
