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
//      - 岩壁层 rock：Triplanar 三向投影（陡壁不拉伸）
//      - 贴图提供明度与细节，程序化色归一化后继续提供大尺度色相/渐变
//      - Normal / Roughness / Height 缺省时用合理默认值（扁法线、标量粗糙度）
// 贴图命名：<layer>_albedo.png / _normal.png / _roughness.png / _height.png
// 详见 assets/textures/README.md。
// ============================================================================

uniform sampler2D noise_tex : filter_linear_mipmap_anisotropic, repeat_enable;

// ---------------- 程序化调色板（sRGB） ----------------

uniform vec3 grass_lush : source_color = vec3(0.20, 0.31, 0.14);
uniform vec3 grass_meadow : source_color = vec3(0.36, 0.43, 0.22);
uniform vec3 grass_dry : source_color = vec3(0.50, 0.48, 0.30);
uniform vec3 sand_color : source_color = vec3(0.66, 0.62, 0.50);
uniform vec3 lakebed_color : source_color = vec3(0.25, 0.31, 0.25);
uniform vec3 rock_light : source_color = vec3(0.52, 0.49, 0.44);
uniform vec3 rock_dark : source_color = vec3(0.29, 0.28, 0.27);
uniform vec3 rock_warm : source_color = vec3(0.50, 0.44, 0.36);
uniform vec3 snow_color : source_color = vec3(0.91, 0.93, 0.96);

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
// ---- Height（灰度，0.5 为中性；用于打散各层掩码的边界） ----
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

	// ---------- 草地：低处浓绿，越往高处越偏黄、偏干 ----------
	float altitude = clamp((h - 4.0) / 270.0, 0.0, 1.0);
	float tone = clamp((macro_a - 0.5) * 1.35 + (mid - 0.5) * 0.50, -1.0, 1.0);
	vec3 grass = mix(grass_lush, grass_meadow, smoothstep(0.02, 0.55, altitude + tone * 0.22));
	grass = mix(grass, grass_dry, smoothstep(0.46, 0.95, altitude + tone * 0.26));
	grass *= mix(0.84, 1.12, fine);
	// 大块色斑：让草地有湿润浓绿与偏黄草甸的斑驳变化。
	grass = mix(grass, grass * vec3(0.86, 0.93, 0.82), smoothstep(0.55, 0.85, macro_b) * 0.55);

	// ---------- 湖岸沙滩与水下湖床 ----------
	float beach_level = 2.5 + (macro_a - 0.5) * 1.6;
	float beach = 1.0 - smoothstep(beach_level, beach_level + 1.6, h);
	vec3 sand = sand_color * mix(0.88, 1.06, fine);
	sand = mix(lakebed_color, sand, smoothstep(-2.0, 0.8, h));
	vec3 base = mix(grass, sand, beach);

	// ---------- 岩壁：陡坡或高海拔处露出岩石 ----------
	float rock_by_slope = smoothstep(0.30, 0.56, slope + (mid - 0.5) * 0.18);
	float rock_by_height = smoothstep(treeline - 35.0, treeline + 65.0, h + (macro_b - 0.5) * 55.0);
	float rock_mask = clamp(max(rock_by_slope, rock_by_height), 0.0, 1.0);
	rock_mask *= smoothstep(-1.0, 4.0, h + 2.0); // 水下湖床不铺岩石

	// 岩石：斑驳颗粒 + 很弱的水平层理，避免出现规则的“条纹扫描线”。
	float strata = texture(noise_tex, vec2(p.x * 0.0035, h * 0.012 + p.y * 0.0035)).r;
	float rock_t = mottle * 0.55 + strata * 0.25 + fine * 0.20 + (macro_b - 0.5) * 0.22;
	vec3 rock = mix(rock_dark, rock_light, smoothstep(0.25, 0.75, rock_t));
	rock = mix(rock, rock_warm, smoothstep(0.55, 0.90, macro_b) * 0.35);
	// 中低海拔的岩面混入一点植被/苔色，让山体过渡更柔和。
	rock = mix(rock, grass * 0.92, (1.0 - smoothstep(0.20, 0.88, altitude)) * 0.20);
	rock *= mix(0.93, 1.06, fine);
	base = mix(base, rock, rock_mask);

	// ---------- 积雪：高海拔且不过分陡峭处 ----------
	float snow_alt = h + (macro_b - 0.5) * 46.0 + (mid - 0.5) * 18.0;
	float snow_by_height = smoothstep(snow_line - 30.0, snow_line + 45.0, snow_alt);
	float snow_flatness = 1.0 - smoothstep(0.48, 0.78, slope + (fine - 0.5) * 0.10);
	float snow_mask = clamp(snow_by_height * snow_flatness, 0.0, 1.0);
	vec3 snow = snow_color * mix(0.93, 1.0, fine);
	base = mix(base, snow, snow_mask);

	ALBEDO = base;
	ROUGHNESS = mix(mix(grass_roughness, rock_roughness, rock_mask), snow_roughness, snow_mask);
	SPECULAR = mix(0.22, 0.40, snow_mask);
}
