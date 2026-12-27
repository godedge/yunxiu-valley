shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// ============================================================================
// 云岫谷 · 地形材质 Terrain Material 2.0
// ----------------------------------------------------------------------------
// 两层结构：
//   A. 程序化底色（永远启用，也是贴图缺失时的回退）：按海拔、坡度与多尺度
//      无缝噪声混合 草地 → 沙滩/湖床 → 岩壁 → 积雪。noise_tex 是运行时生成的
//      无缝灰度噪声。
//   B. 可选细节贴图（TerrainTextureBinder 检测 res://assets/textures/terrain/
//      后通过 <layer>_<kind>_on 开关启用；缺失时开关为 false，不采样、不报错）：
//      - 地面层 grass / sand / snow：世界 XZ 坐标平铺（网格没有 UV，避免拉伸）
//      - 岩壁层 rock：Triplanar 三向投影（陡壁不拉伸），法线切线基见 terrain_normal.gdshaderinc
//      - 贴图提供明度与细节，程序化色归一化后继续提供大尺度色相/渐变
//      - 只在对应图层实际参与混合（权重 > LAYER_EPS）时才采样该层贴图
//      - Normal / Roughness 缺省时用合理默认值（扁法线、标量粗糙度）；
//        Height 通道按 PR 审查意见暂停（接口保留，当前不读取、不得视为已验证功能）
// 贴图命名：<layer>_albedo.png / _normal.png / _roughness.png（Height 暂停）
// 详见 assets/textures/README.md。
// ============================================================================

uniform sampler2D noise_tex : filter_linear_mipmap_anisotropic, repeat_enable;

// ---------------- 程序化调色板（sRGB） ----------------

uniform vec3 grass_lush : source_color = vec3(0.20, 0.31, 0.14);
uniform vec3 grass_meadow : source_color = vec3(0.36, 0.43, 0.22);
uniform vec3 grass_dry : source_color = vec3(0.50, 0.48, 0.30);
uniform vec3 sand_color : source_color = vec3(0.58, 0.55, 0.47);
uniform vec3 lakebed_color : source_color = vec3(0.24, 0.30, 0.25);
uniform vec3 rock_light : source_color = vec3(0.46, 0.44, 0.40);
uniform vec3 rock_dark : source_color = vec3(0.25, 0.24, 0.24);
uniform vec3 rock_warm : source_color = vec3(0.46, 0.39, 0.31);
uniform vec3 snow_color : source_color = vec3(0.92, 0.94, 0.97);

uniform float snow_line = 308.0;
uniform float treeline = 252.0;
uniform float grass_roughness = 0.94;
uniform float rock_roughness = 0.88;
uniform float snow_roughness = 0.62;

// ============================================================================
// Terrain Material 2.0：可选细节贴图接口
// 每层每类贴图 = 1 个采样器 + 1 个 bool 开关。开关默认 false → 只走程序化分支。
// 缺失资源时采样器保持未绑定；因为开关为 false，分支内不会执行 texture()。
// ============================================================================
// ---- Albedo（sRGB 底色） ----
uniform bool grass_albedo_on = false;
uniform sampler2D grass_albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool rock_albedo_on = false;
uniform sampler2D rock_albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool sand_albedo_on = false;
uniform sampler2D sand_albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool snow_albedo_on = false;
uniform sampler2D snow_albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
// ---- Normal（切线空间，Godot Y+） ----
uniform bool grass_normal_on = false;
uniform sampler2D grass_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool rock_normal_on = false;
uniform sampler2D rock_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool sand_normal_on = false;
uniform sampler2D sand_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool snow_normal_on = false;
uniform sampler2D snow_normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// ---- Roughness（灰度，读 R 通道） ----
uniform bool grass_roughness_on = false;
uniform sampler2D grass_roughness_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool rock_roughness_on = false;
uniform sampler2D rock_roughness_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool sand_roughness_on = false;
uniform sampler2D sand_roughness_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool snow_roughness_on = false;
uniform sampler2D snow_roughness_tex : filter_linear_mipmap_anisotropic, repeat_enable;
// ---- Height（已暂停：仅保留接口声明，当前 shader 不读取；不得视为已验证功能） ----
uniform bool grass_height_on = false;
uniform sampler2D grass_height_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool rock_height_on = false;
uniform sampler2D rock_height_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool sand_height_on = false;
uniform sampler2D sand_height_tex : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool snow_height_on = false;
uniform sampler2D snow_height_tex : filter_linear_mipmap_anisotropic, repeat_enable;

// ---- 可调参数 ----
uniform float albedo_texture_strength : hint_range(0.0, 1.0) = 1.0;
uniform float detail_tint_strength : hint_range(0.0, 1.0) = 0.5;
// 每层 Albedo 贴图的色调增益（sRGB 乘色）：让写实贴图贴合场景配色与明度，默认 1 不改色。
uniform vec3 grass_albedo_tint : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 rock_albedo_tint : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 sand_albedo_tint : source_color = vec3(1.0, 1.0, 1.0);
uniform vec3 snow_albedo_tint : source_color = vec3(1.0, 1.0, 1.0);
uniform float normal_texture_strength : hint_range(0.0, 2.0) = 1.0;
uniform float roughness_texture_strength : hint_range(0.0, 1.0) = 0.85;
uniform float height_edge_strength : hint_range(0.0, 1.0) = 0.5;
uniform float grass_tile_size = 6.0;
uniform float rock_tile_size = 14.0;
uniform float sand_tile_size = 5.0;
uniform float snow_tile_size = 16.0;
uniform float rock_triplanar_sharpness : hint_range(1.0, 16.0) = 6.0;
uniform float detail_second_scale : hint_range(0.05, 1.0) = 0.31;
uniform float detail_second_mix : hint_range(0.0, 1.0) = 0.35;

varying vec3 world_pos;
varying vec3 world_normal;

// 法线切线基、Triplanar 权重/UV/法线重构（与 tools/test_normals.gdshader 共用同一份实现）。
#include "res://shaders/terrain_normal.gdshaderinc"

// ============================================================================
// Terrain Material 2.0 贴图辅助函数（仅在对应 *_on 开关为 true 时被调用）
// ============================================================================

// 把程序化色归一化为“平均亮度≈1 的相对色相”，再按 detail_tint_strength 与白色混合：
//   0 → 贴图完全保留自己的颜色；1 → 程序化色的色相/相对亮度完全叠加到贴图上。
// 默认 0.5：贴图提供细节与主体颜色，程序化的海拔色相/干湿渐变温和地影响贴图，
// 避免把本身已饱和的写实贴图叠成荧光色。
vec3 tint_from(vec3 c) {
	vec3 hue = c / max(dot(c, vec3(0.2126, 0.7152, 0.0722)), 0.05);
	return mix(vec3(1.0), hue, detail_tint_strength);
}

// 地面层（草 / 沙 / 雪）双尺度世界 XZ 平铺：
//   细尺度：p 每 tile_size 米重复一次；
//   大尺度：p.yx（旋转 90°）再缩小到 detail_second_scale 倍（tile 更大约 3 倍），
//   两者按 detail_second_mix（随宏噪声 micro 浮动）混合，打散规则重复感。
// 地形网格没有 UV，直接吃世界坐标，坡度平缓处不会拉伸。
vec3 ground_detail(sampler2D tex, vec2 p, float uv_scale, float macro_noise) {
	vec3 fine_tap = texture(tex, p * uv_scale).rgb;
	vec3 coarse_tap = texture(tex, p.yx * (uv_scale * detail_second_scale) + vec2(0.37, 0.61)).rgb;
	float coarse_weight = clamp(detail_second_mix + (macro_noise - 0.5) * 0.25, 0.0, 1.0);
	return mix(fine_tap, coarse_tap, coarse_weight);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 p = world_pos.xz;
	float h = world_pos.y;
	float slope = 1.0 - clamp(world_normal.y, 0.0, 1.0);

	// 四个尺度的无缝噪声：大尺度色斑、中尺度斑驳、小尺度颗粒。
	float macro_a = texture(noise_tex, p * 0.00115).r;
	float macro_b = texture(noise_tex, p * 0.00290 + vec2(0.37, 0.61)).r;
	float mid = texture(noise_tex, p * 0.00910 + vec2(0.13, 0.47)).r;
	float fine = texture(noise_tex, p * 0.04700 + vec2(0.71, 0.29)).r;
	float mottle = texture(noise_tex, p * 0.01900 + vec2(0.19, 0.73)).r;

	// 贴图平铺：世界米 → UV 比例（每 tile_size 米重复一张）。仅在被采样时才有意义，
	// 4 次倒数开销可忽略；参数在 world/terrain_material.tres 中可调。
	float uv_grass = 1.0 / max(grass_tile_size, 0.05);
	float uv_rock = 1.0 / max(rock_tile_size, 0.05);
	float uv_sand = 1.0 / max(sand_tile_size, 0.05);
	float uv_snow = 1.0 / max(snow_tile_size, 0.05);
	vec3 base_n = normalize(world_normal);

	// ========================================================================
	// 0) 先计算全部掩码与图层权重（与下面 mix 顺序一致：grass → sand → rock → snow）
	//    Height 通道已按 PR 审查意见暂停：掩码不再读取任何 *_height_tex、不做高度抖动。
	// ========================================================================
	float altitude = clamp((h - 4.0) / 270.0, 0.0, 1.0);

	// 湖岸沙滩
	float beach_level = 2.5 + (macro_a - 0.5) * 1.6;
	float beach = 1.0 - smoothstep(beach_level, beach_level + 1.6, h);

	// 岩壁：陡坡或高海拔处露出岩石（水下湖床不铺岩石）
	float rock_by_slope = smoothstep(0.26, 0.52, slope + (mid - 0.5) * 0.18);
	float rock_by_height = smoothstep(treeline - 35.0, treeline + 65.0, h + (macro_b - 0.5) * 55.0);
	float rock_mask = clamp(max(rock_by_slope, rock_by_height), 0.0, 1.0);
	rock_mask *= smoothstep(-1.0, 4.0, h + 2.0);

	// 积雪：高海拔且不过分陡峭处。
	// 坡度限制放宽到陡壁才裸露（旧阈值只让雪留在最平的山尖，看起来像贴上去的白帽），
	// 并用中/小尺度噪声打散雪线，让雪呈斑块与雪沟、岩脊从雪中露出，而不是一条硬边。
	float snow_alt = h + (macro_b - 0.5) * 46.0 + (mid - 0.5) * 18.0 + (macro_a - 0.5) * 28.0;
	float snow_by_height = smoothstep(snow_line - 30.0, snow_line + 45.0, snow_alt);
	float snow_slope = slope + (mid - 0.5) * 0.34 + (mottle - 0.5) * 0.26 + (fine - 0.5) * 0.08;
	float snow_flatness = 1.0 - smoothstep(0.50, 0.86, snow_slope);
	float snow_break = smoothstep(0.22, 0.64, mottle * 0.55 + mid * 0.45);
	float snow_mask = clamp(snow_by_height * snow_flatness * mix(0.64, 1.0, snow_break), 0.0, 1.0);

	// 图层权重（供 Albedo / Normal / Roughness 的按需采样使用；四者之和 = 1）
	const float LAYER_EPS = 0.004;
	float w_snow = snow_mask;
	float w_rock = rock_mask * (1.0 - snow_mask);
	float w_rest = clamp(1.0 - w_snow - w_rock, 0.0, 1.0);
	float w_sand = w_rest * beach;
	float w_grass = w_rest - w_sand;
	// 岩面混入的苔色来自草地颜色（权重很低，但高海拔处为 0，无需因此采样草地贴图）。
	float moss_mix = (1.0 - smoothstep(0.20, 0.88, altitude)) * 0.20;

	// 只在图层确实参与混合时采样贴图（开关为 uniform bool，权重阈值为粗粒度，区域稳定）。
	bool tex_on = albedo_texture_strength > 0.001;
	bool need_grass_tex = grass_albedo_on && tex_on && (w_grass > LAYER_EPS || (w_rock > LAYER_EPS && moss_mix > 0.0));
	bool need_sand_tex = sand_albedo_on && tex_on && w_sand > LAYER_EPS && h > -5.0;
	bool need_rock_tex = rock_albedo_on && tex_on && w_rock > LAYER_EPS;
	bool need_snow_tex = snow_albedo_on && tex_on && w_snow > LAYER_EPS;

	// ---------- 草地：低处浓绿，越往高处越偏黄、偏干 ----------
	float tone = clamp((macro_a - 0.5) * 1.35 + (mid - 0.5) * 0.50, -1.0, 1.0);
	vec3 grass = mix(grass_lush, grass_meadow, smoothstep(0.02, 0.55, altitude + tone * 0.22));
	grass = mix(grass, grass_dry, smoothstep(0.46, 0.95, altitude + tone * 0.26));
	grass *= mix(0.84, 1.12, fine);
	// 大块色斑：让草地有湿润浓绿与偏黄草甸的斑驳变化。
	grass = mix(grass, grass * vec3(0.86, 0.93, 0.82), smoothstep(0.55, 0.85, macro_b) * 0.55);
	if (need_grass_tex) {
		// 草地 Albedo：世界 XZ 双尺度平铺；贴图给细节，tint_from(grass) 给海拔/色斑渐变。
		vec3 tex_grass = ground_detail(grass_albedo_tex, p, uv_grass, macro_b);
		grass = mix(grass, tex_grass * grass_albedo_tint * tint_from(grass), albedo_texture_strength);
	}

	// ---------- 湖岸沙滩与水下湖床 ----------
	vec3 sand = sand_color * mix(0.88, 1.06, fine);
	if (need_sand_tex) {
		// 沙面贴图：露出水面的沙滩 + 浅水湖底（湖水现在按真实垂直水深变透明，浅水能看清沙底）；
		// 更深处渐变为 lakebed_color，不再采样沙贴图。
		vec3 tex_sand = ground_detail(sand_albedo_tex, p, uv_sand, macro_b);
		float dry = smoothstep(-5.0, 0.8, h) * albedo_texture_strength;
		sand = mix(sand, tex_sand * sand_albedo_tint * tint_from(sand_color), dry);
	}
	// 浅水湖底保留湿沙色，向深水逐渐过渡到湖床色（过渡带从 -2 m 放宽到 -6 m：
	// 否则水线以下 1 m 内就变成暗色湖床，透过清澈浅水看会像岸边多了一圈黑边）。
	sand = mix(lakebed_color, sand, smoothstep(-6.0, 0.6, h));
	vec3 base = mix(grass, sand, beach);

	// ---------- 岩壁 ----------
	// 岩石：斑驳颗粒 + 很弱的水平层理，避免出现规则的“条纹扫描线”。
	float strata = texture(noise_tex, vec2(p.x * 0.0035, h * 0.012 + p.y * 0.0035)).r;
	float rock_t = mottle * 0.55 + strata * 0.25 + fine * 0.20 + (macro_b - 0.5) * 0.22;
	vec3 rock = mix(rock_dark, rock_light, smoothstep(0.25, 0.75, rock_t));
	rock = mix(rock, rock_warm, smoothstep(0.55, 0.90, macro_b) * 0.35);
	if (need_rock_tex) {
		// 岩石 Albedo：Triplanar 三向投影，陡壁不拉伸；层理/暖色变化由原逻辑提供。
		vec3 tex_rock = triplanar_rgb(rock_albedo_tex, world_pos, base_n, uv_rock, rock_triplanar_sharpness);
		rock = mix(rock, tex_rock * rock_albedo_tint * tint_from(rock), albedo_texture_strength);
	}
	// 中低海拔的岩面混入一点植被/苔色，让山体过渡更柔和。
	rock = mix(rock, grass * 0.92, moss_mix);
	rock *= mix(0.93, 1.06, fine);
	base = mix(base, rock, rock_mask);

	// ---------- 积雪 ----------
	vec3 snow = snow_color * mix(0.86, 1.04, fine);
	if (need_snow_tex) {
		// 积雪 Albedo：世界 XZ 双尺度平铺（雪面坡度由 snow_flatness 限制，不陡）。
		vec3 tex_snow = ground_detail(snow_albedo_tex, p, uv_snow, macro_b);
		// 雪贴图平均亮度约 0.85（sRGB），直接相乘在直射光下会过曝成一片死白、丢掉风纹细节；
		// 按漂移噪声在冷蓝白与暖白之间做轻微明暗/色温变化（不改变贴图色相），让雪面有体积感。
		float drift = clamp(mottle * 0.5 + macro_b * 0.5, 0.0, 1.0);
		vec3 snow_tinted = tex_snow * snow_albedo_tint * tint_from(snow);
		snow_tinted *= mix(vec3(0.78, 0.82, 0.90), vec3(0.94, 0.95, 0.97), smoothstep(0.30, 0.72, drift));
		snow = mix(snow, snow_tinted, albedo_texture_strength);
	}
	base = mix(base, snow, snow_mask);

	// ---------- 法线（可选 Normal 贴图）：按与底色相同的图层权重合成 ----------
	// 全部 *_normal_on 为 false 时零采样，final_n 即原始地形法线。
	vec3 final_n = base_n;
	if (grass_normal_on || rock_normal_on || sand_normal_on || snow_normal_on) {
		vec3 acc = base_n; // 未采样层保持 base_n；权重之和为 1，等价于加权和
		if (grass_normal_on && w_grass > LAYER_EPS) {
			acc += (perturb_xz(grass_normal_tex, p, base_n, uv_grass, normal_texture_strength) - base_n) * w_grass;
		}
		if (sand_normal_on && w_sand > LAYER_EPS) {
			acc += (perturb_xz(sand_normal_tex, p, base_n, uv_sand, normal_texture_strength) - base_n) * w_sand;
		}
		if (rock_normal_on && w_rock > LAYER_EPS) {
			acc += (perturb_triplanar(rock_normal_tex, world_pos, base_n, uv_rock,
					rock_triplanar_sharpness, normal_texture_strength) - base_n) * w_rock;
		}
		if (snow_normal_on && w_snow > LAYER_EPS) {
			acc += (perturb_xz(snow_normal_tex, p, base_n, uv_snow, normal_texture_strength) - base_n) * w_snow;
		}
		final_n = normalize(acc);
	}
	// 扰动结果是世界空间法线，转回 Godot spatial shader 片段阶段要求的视图空间。
	NORMAL = normalize((VIEW_MATRIX * vec4(final_n, 0.0)).xyz);

	// ---------- 粗糙度（可选 Roughness 贴图）：标量默认值 → 贴图灰度按强度混合 ----------
	float rough_grass = grass_roughness;
	if (grass_roughness_on && w_grass > LAYER_EPS) {
		rough_grass = mix(rough_grass, texture(grass_roughness_tex, p * uv_grass).r, roughness_texture_strength);
	}
	float rough_sand = grass_roughness;
	if (sand_roughness_on && w_sand > LAYER_EPS) {
		rough_sand = mix(rough_sand, texture(sand_roughness_tex, p * uv_sand).r, roughness_texture_strength);
	}
	float rough_rock = rock_roughness;
	if (rock_roughness_on && w_rock > LAYER_EPS) {
		rough_rock = mix(rough_rock, triplanar_scalar(rock_roughness_tex, world_pos, base_n, uv_rock,
				rock_triplanar_sharpness), roughness_texture_strength);
	}
	float rough_snow = snow_roughness;
	if (snow_roughness_on && w_snow > LAYER_EPS) {
		rough_snow = mix(rough_snow, texture(snow_roughness_tex, p * uv_snow).r, roughness_texture_strength);
	}
	// 无贴图时：rough_grass == rough_sand == grass_roughness，结果与原公式逐项一致。
	float rough_base = mix(rough_grass, rough_sand, beach);
	rough_base = mix(rough_base, rough_rock, rock_mask);
	rough_base = mix(rough_base, rough_snow, snow_mask);

	ALBEDO = base;
	ROUGHNESS = rough_base;
	SPECULAR = mix(0.22, 0.32, snow_mask);
}
