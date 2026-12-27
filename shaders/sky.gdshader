shader_type sky;

// 程序化天空：三段式蓝天渐变 + 太阳圆盘与光晕 + 静态程序化云层。
// 云层不随时间变化，因此天空辐射贴图只需烘焙一次，运行时几乎零开销。

uniform vec3 zenith_color : source_color = vec3(0.10, 0.29, 0.64);
uniform vec3 mid_color : source_color = vec3(0.30, 0.55, 0.86);
uniform vec3 horizon_color : source_color = vec3(0.73, 0.84, 0.93);
uniform vec3 ground_color : source_color = vec3(0.42, 0.49, 0.54);

uniform vec3 sun_color : source_color = vec3(1.00, 0.91, 0.76);
uniform vec3 sun_direction = vec3(-0.52, 0.62, 0.59);
uniform float sun_disc_inner = 0.99972;   // 约 1.35° 视角半径
uniform float sun_disc_outer = 0.99956;
uniform float sun_glow = 0.55;

uniform vec3 cloud_light : source_color = vec3(0.98, 0.98, 0.99);
uniform vec3 cloud_shadow : source_color = vec3(0.58, 0.66, 0.78);
uniform float cloud_coverage = 0.52;
uniform float cloud_softness = 0.20;
uniform float cloud_scale = 0.78;
uniform float cloud_altitude = 0.16;
uniform float cloud_opacity = 0.86;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.56);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float value = 0.0;
	float amp = 0.5;
	mat2 rot = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));
	for (int i = 0; i < 5; i++) {
		value += amp * value_noise(p);
		p = rot * p * 2.03 + vec2(17.3, 9.1);
		amp *= 0.5;
	}
	return value;
}

float cloud_density(vec2 uv) {
	return fbm(uv) * 0.66 + fbm(uv * 2.63 + vec2(11.3, 7.7)) * 0.34;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	vec3 sun_dir = normalize(sun_direction);

	// ---------- 1) 天空渐变（地平线亮、天顶深） ----------
	float up = max(dir.y, 0.0);
	vec3 col = mix(horizon_color, mid_color, smoothstep(0.0, 0.28, up));
	col = mix(col, zenith_color, smoothstep(0.20, 0.92, up));

	// 地平线以下的大地色（正常情况下会被地形遮挡）。
	float below = 1.0 - smoothstep(-0.10, 0.0, dir.y);
	col = mix(col, ground_color, below);

	// ---------- 2) 太阳色散光晕与圆盘 ----------
	float sun_amount = max(dot(dir, sun_dir), 0.0);
	float glow = pow(sun_amount, 8.0) * 0.14
			+ pow(sun_amount, 64.0) * 0.34
			+ pow(sun_amount, 512.0) * 0.80;
	col += sun_color * glow * sun_glow;
	col += sun_color * smoothstep(sun_disc_outer, sun_disc_inner, sun_amount) * 3.2;

	// ---------- 3) 云层：投影到高空平面，越近地平线越淡 ----------
	if (dir.y > -0.02) {
		vec2 cuv = dir.xz * cloud_scale / (max(dir.y, 0.0) + cloud_altitude);
		float density = cloud_density(cuv);
		float threshold = mix(0.82, 0.36, clamp(cloud_coverage, 0.0, 1.0));
		float cloud = smoothstep(threshold, threshold + cloud_softness, density);
		float horizon_fade = smoothstep(0.0, 0.11, dir.y);
		cloud *= horizon_fade;

		// 朝太阳方向偏移采样：靠近太阳一侧更亮，背光一侧偏蓝灰。
		vec2 sun_offset = normalize(sun_dir.xz + vec2(0.0001)) * 0.10;
		float density_lit = cloud_density(cuv + sun_offset);
		float lit = clamp((density - density_lit) * 3.2 + 0.58, 0.0, 1.0);
		vec3 cloud_col = mix(cloud_shadow, cloud_light, lit);
		cloud_col += sun_color * pow(sun_amount, 6.0) * 0.14;
		col = mix(col, cloud_col, clamp(cloud, 0.0, 1.0) * cloud_opacity);
	}

	COLOR = col;
}
