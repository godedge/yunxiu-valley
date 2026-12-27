// ============================================================================
// 云岫谷 · 地形法线切线基（供 terrain.gdshader 与 tools/test_normals.gdshader 共用）
// ----------------------------------------------------------------------------
// 约定（Godot / OpenGL 风格法线贴图，hint_normal）：
//   - 贴图 RGB 解码为切线空间向量 tn = tex.xyz * 2 - 1；
//     tn.x = 红 = 沿 +U（图像向右），tn.y = 绿 = 图像向上（V 减小方向），
//     tn.z = 蓝 = 沿该投影面的基准法线。
//   - 每个投影的切线基 (T, B, N) 必须严格正交且右手系：T × B = N。
//   - 最终法线 = normalize(T*tn.x + B*tn.y + N*tn.z)；tn.xy 按强度缩放。
//
// 1) 地面层（草地 / 沙 / 雪，世界 XZ 平铺）：
//    uv = (world.x, world.z) * scale → +U = +X，+V = +Z（图像向下 = +Z）。
//    T = +X 在切平面上的正交投影；B = N × T。
//    平地 N=+Y 时：T=+X、B=-Z（= -V = 图像向上），符合 OpenGL Y+（绿=上）。
//    表面法线 = T×(tn.xy 缩放后) + B×... + N*tn.z，再归一化。
//
// 2) 岩壁 Triplanar（三个轴向投影；按基准法线分量符号 s=±1 选择正/负面）：
//    面    uv             T      B      N     世界向量 (tx,ty,tz → xyz)
//    +X  (-z, -y)        -Z     +Y     +X    ( tz,  ty, -tx)
//    -X  (-z, +y)        -Z     -Y     -X    (-tz, -ty, -tx)
//    +Y  (+x, +z)        +X     -Z     +Y    ( tx,  tz, -ty)
//    -Y  (+x, -z)        +X     +Z     -Y    ( tx, -tz, +ty)
//    +Z  (+x, -y)        +X     +Y     +Z    ( tx,  ty,  tz)
//    -Z  (+x, +y)        +X     -Y     -Z    ( tx, -ty, -tz)
//    每行均满足 T × B = N（右手术基）；负向面通过镜像 V（+s ↔ -s）保持
//    OpenGL Y+ 约定（绿=图像上）与右手系。UV 取样与法线重建使用同一个 s。
// ============================================================================

// Triplanar 三向投影权重：按法线各轴分量取幂并归一化，锐度越高各投影面切换越干脆。
vec3 triplanar_weights(vec3 n, float sharpness) {
	vec3 w = pow(abs(n), vec3(sharpness));
	return w / max(w.x + w.y + w.z, 1e-5);
}

// ---------- Triplanar 取样 UV（与法线重建共用同一约定） ----------
vec2 triplanar_uv_x(vec3 p, float s) {
	return vec2(-p.z, -s * p.y);
}

vec2 triplanar_uv_y(vec3 p, float s) {
	return vec2(p.x, s * p.z);
}

vec2 triplanar_uv_z(vec3 p, float s) {
	return vec2(p.x, -s * p.y);
}

// 由基准法线分量符号得到 ±1（s=+1 正面，s=-1 负面）。
vec3 triplanar_signs(vec3 n) {
	return vec3(n.x >= 0.0 ? 1.0 : -1.0,
			n.y >= 0.0 ? 1.0 : -1.0,
			n.z >= 0.0 ? 1.0 : -1.0);
}

// ---------- 单轴投影：切线法线 → 世界法线（tn 为解码后的切线空间向量） ----------
vec3 triplanar_normal_x(vec3 tn, float s, float strength) {
	vec3 t = vec3(tn.xy * strength, tn.z);
	return vec3(s * t.z, s * t.y, -t.x);
}

vec3 triplanar_normal_y(vec3 tn, float s, float strength) {
	vec3 t = vec3(tn.xy * strength, tn.z);
	return vec3(t.x, s * t.z, -s * t.y);
}

vec3 triplanar_normal_z(vec3 tn, float s, float strength) {
	vec3 t = vec3(tn.xy * strength, tn.z);
	return vec3(t.x, s * t.y, s * t.z);
}

// 岩壁 Albedo / 标量贴图的 Triplanar 采样（三个投影各采一次，按权重混合）。
vec3 triplanar_rgb(sampler2D tex, vec3 p, vec3 n, float uv_scale, float sharpness) {
	vec3 w = triplanar_weights(n, sharpness);
	vec3 s = triplanar_signs(n);
	return texture(tex, triplanar_uv_x(p, s.x) * uv_scale).rgb * w.x
			+ texture(tex, triplanar_uv_y(p, s.y) * uv_scale).rgb * w.y
			+ texture(tex, triplanar_uv_z(p, s.z) * uv_scale).rgb * w.z;
}

float triplanar_scalar(sampler2D tex, vec3 p, vec3 n, float uv_scale, float sharpness) {
	vec3 w = triplanar_weights(n, sharpness);
	vec3 s = triplanar_signs(n);
	return texture(tex, triplanar_uv_x(p, s.x) * uv_scale).r * w.x
			+ texture(tex, triplanar_uv_y(p, s.y) * uv_scale).r * w.y
			+ texture(tex, triplanar_uv_z(p, s.z) * uv_scale).r * w.z;
}

// 地面层切线法线 → 世界法线：
//   T = +X 在切平面上的正交投影（退化时退到 +Z），B = N × T（右手系 T×B=N）。
//   平地 N=+Y：T=+X、B=-Z，绿通道(+Y) 指向图像向上（-V=-Z），与 OpenGL Y+ 一致。
vec3 ground_tangent_normal(vec3 tn, vec3 base_n, float strength) {
	vec3 n = normalize(base_n);
	vec3 t = vec3(1.0, 0.0, 0.0) - n * n.x;
	if (dot(t, t) < 1e-6) {
		t = vec3(0.0, 0.0, 1.0) - n * n.z;
	}
	t = normalize(t);
	vec3 b = cross(n, t);
	vec3 scaled = vec3(tn.xy * strength, tn.z);
	return normalize(t * scaled.x + b * scaled.y + n * scaled.z);
}

// 地面层 Albedo 法线扰动（采样贴图 → 切线基 → 世界法线）。
vec3 perturb_xz(sampler2D tex, vec2 p, vec3 base_n, float uv_scale, float strength) {
	vec3 tn = texture(tex, p * uv_scale).xyz * 2.0 - 1.0;
	return ground_tangent_normal(tn, base_n, strength);
}

// 岩壁 Triplanar 法线：三个投影各自解码 → 单轴重建为世界法线 → 按投影权重合成。
vec3 perturb_triplanar(sampler2D tex, vec3 p, vec3 n, float uv_scale, float sharpness, float strength) {
	vec3 w = triplanar_weights(n, sharpness);
	vec3 s = triplanar_signs(n);
	vec3 tx = texture(tex, triplanar_uv_x(p, s.x) * uv_scale).xyz * 2.0 - 1.0;
	vec3 ty = texture(tex, triplanar_uv_y(p, s.y) * uv_scale).xyz * 2.0 - 1.0;
	vec3 tz = texture(tex, triplanar_uv_z(p, s.z) * uv_scale).xyz * 2.0 - 1.0;
	vec3 nx = triplanar_normal_x(tx, s.x, strength);
	vec3 ny = triplanar_normal_y(ty, s.y, strength);
	vec3 nz = triplanar_normal_z(tz, s.z, strength);
	return normalize(nx * w.x + ny * w.y + nz * w.z);
}
