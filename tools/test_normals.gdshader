shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled;
// 法线验证用测试着色器（开发期使用，不参与游戏运行）：
//   - 直接调用 shaders/terrain_normal.gdshaderinc 中与地形材质共用的函数
//   - 最后按 terrain.gdshader 相同写法做 (VIEW_MATRIX * vec4(n_world, 0.0)).xyz 视图空间转换
//   - 输出 ALBEDO = n_view * 0.5 + 0.5（线性）供脚本读回比对
#include "res://shaders/terrain_normal.gdshaderinc"

uniform int mode = 0;
// mode: 0 = ground_tangent_normal；1/2/3 = triplanar_normal_x/y/z；
//       4 = perturb_xz（采样 const_tex）；5 = perturb_triplanar（const_tex，权重一热轴）；
//       6 = triplanar_rgb（采样 grad_tex，直接输出颜色）
uniform vec3 base_normal = vec3(0.0, 1.0, 0.0);
uniform vec3 tangent_normal = vec3(0.0, 0.0, 1.0);
uniform float strength = 1.0;
uniform float sharpness = 6.0;
uniform float uv_scale = 1.0;
uniform sampler2D const_tex : filter_nearest, repeat_enable;
uniform sampler2D grad_tex : filter_nearest, repeat_enable;

void fragment() {
	vec3 tn = normalize(tangent_normal);
	vec3 bn = normalize(base_normal);
	if (mode == 6) {
		ALBEDO = triplanar_rgb(grad_tex, vec3(1.23, -0.61, 0.37), bn, uv_scale, sharpness);
	} else {
		vec3 n_world;
		if (mode == 0) {
			n_world = ground_tangent_normal(tn, bn, strength);
		} else if (mode == 1) {
			n_world = triplanar_normal_x(tn, bn.x >= 0.0 ? 1.0 : -1.0, strength);
		} else if (mode == 2) {
			n_world = triplanar_normal_y(tn, bn.y >= 0.0 ? 1.0 : -1.0, strength);
		} else if (mode == 3) {
			n_world = triplanar_normal_z(tn, bn.z >= 0.0 ? 1.0 : -1.0, strength);
		} else if (mode == 4) {
			n_world = perturb_xz(const_tex, vec2(0.5), bn, uv_scale, strength);
		} else if (mode == 5) {
			n_world = perturb_triplanar(const_tex, vec3(0.0), bn, uv_scale, sharpness, strength);
		} else {
			n_world = bn;
		}
		vec3 n_view = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);
		ALBEDO = n_view * 0.5 + 0.5;
	}
}
