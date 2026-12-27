extends SceneTree
## 法线切线基可复现验证（开发期使用，不参与游戏运行）：
##   godot --path . --script tools/test_normals.gd
## 通过 tools/test_normals.gdshader（#include 与地形材质共用的 shaders/terrain_normal.gdshaderinc）
## 在真实 GPU 渲染管线上验证：
##   1) 地面层 perturb_xz / ground_tangent_normal：平地、倾斜面、退化面、正反面，强度 0/1/2
##   2) Triplanar 单轴重建 triplanar_normal_x/y/z：±X / ±Y / ±Z 六个面 × 中性 / +U / +V / +U-V 切线法线
##   3) 采样包装 perturb_xz / perturb_triplanar（从贴图解码切线法线，六个面）
##   4) Triplanar 取样 UV（triplanar_rgb 采样 16×16 梯度贴图，六个面逐一核对取样到的 texel）
##   5) 视图空间转换：(VIEW_MATRIX * vec4(n_world, 0)).xyz 与相机基逆矩阵的期望结果一致（相机带旋转/位置）
## 所有期望值均由文档化的切线基 (T, B, N) 表在 GDScript 中独立计算，不调用着色器代码。
## 退出码 0 = 全部通过。

const EPS_COMPONENT := 0.03      # 归一化方向分量容差（含 8bit sRGB 读回量化误差）
const EPS_ANGLE_DEG := 1.6
const UV_GRAD_SIZE := 16
const CONST_TN := Vector3(0.6, 0.0, 0.8)   # 常量测试法线（仅 +U 倾斜），单位向量

# 文档表：每个面 [T, B, N]、取样 UV 规则由 _expected_uv() 独立给出。
const BASES := {
	"X+": [Vector3(0, 0, -1), Vector3(0, 1, 0), Vector3(1, 0, 0)],
	"X-": [Vector3(0, 0, -1), Vector3(0, -1, 0), Vector3(-1, 0, 0)],
	"Y+": [Vector3(1, 0, 0), Vector3(0, 0, -1), Vector3(0, 1, 0)],
	"Y-": [Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, -1, 0)],
	"Z+": [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)],
	"Z-": [Vector3(1, 0, 0), Vector3(0, -1, 0), Vector3(0, 0, -1)],
}
const FACE_NORMALS := {
	"X+": Vector3(1, 0, 0), "X-": Vector3(-1, 0, 0),
	"Y+": Vector3(0, 1, 0), "Y-": Vector3(0, -1, 0),
	"Z+": Vector3(0, 0, 1), "Z-": Vector3(0, 0, -1),
}

var _failures := 0
var _passed := 0
var _vp: SubViewport
var _mat: ShaderMaterial
var _cam: Camera3D
var _view_basis_inv: Basis


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_setup()
	await process_frame
	await process_frame
	_view_basis_inv = _cam.global_transform.basis.inverse()

	# ---------- 0) 自检：切线基表本身必须正交且右手系 T × B = N ----------
	for face in BASES.keys():
		var basis_row: Array = BASES[face]
		var t: Vector3 = basis_row[0]
		var b: Vector3 = basis_row[1]
		var n: Vector3 = basis_row[2]
		var right_handed := t.cross(b).dot(n) > 0.999
		var orthonormal := absf(t.dot(b)) < 1e-4 and absf(t.dot(n)) < 1e-4 and absf(b.dot(n)) < 1e-4 \
				and absf(t.length() - 1.0) < 1e-4 and absf(b.length() - 1.0) < 1e-4 and absf(n.length() - 1.0) < 1e-4
		_report("基表 %s 正交且 T×B=N" % face, right_handed and orthonormal,
				"T=%s B=%s N=%s T×B=%s" % [str(t), str(b), str(n), str(t.cross(b))])

	# ---------- 1) 地面层（切线法线直接输入） ----------
	var up := Vector3(0, 1, 0)
	var tilt := Vector3(0.35, 0.90, 0.25).normalized()
	await _check_normal("地面", 0, up, Vector3(0, 0, 1), 1.0, _expect_ground(up, Vector3(0, 0, 1), 1.0))
	await _check_normal("地面", 0, up, Vector3(0.6, 0, 0.8), 1.0, _expect_ground(up, Vector3(0.6, 0, 0.8), 1.0))
	await _check_normal("地面", 0, up, Vector3(0, 0.6, 0.8), 1.0, _expect_ground(up, Vector3(0, 0.6, 0.8), 1.0))
	var both := Vector3(0.4, -0.5, 0.7681146)
	await _check_normal("地面", 0, up, both, 1.0, _expect_ground(up, both, 1.0))
	await _check_normal("地面", 0, tilt, Vector3(0, 0, 1), 1.0, _expect_ground(tilt, Vector3(0, 0, 1), 1.0))
	await _check_normal("地面", 0, tilt, Vector3(0.6, 0, 0.8), 1.0, _expect_ground(tilt, Vector3(0.6, 0, 0.8), 1.0))
	await _check_normal("地面", 0, tilt, Vector3(0, 0.6, 0.8), 1.0, _expect_ground(tilt, Vector3(0, 0.6, 0.8), 1.0))
	await _check_normal("地面", 0, Vector3(1, 0, 0), Vector3(0, 0, 1), 1.0, _expect_ground(Vector3(1, 0, 0), Vector3(0, 0, 1), 1.0))
	await _check_normal("地面", 0, Vector3(1, 0, 0), Vector3(0.6, 0, 0.8), 1.0, _expect_ground(Vector3(1, 0, 0), Vector3(0.6, 0, 0.8), 1.0))
	await _check_normal("地面", 0, Vector3(0, -1, 0), Vector3(0.6, 0, 0.8), 1.0, _expect_ground(Vector3(0, -1, 0), Vector3(0.6, 0, 0.8), 1.0))
	await _check_normal("地面强度0", 0, up, Vector3(0.6, 0, 0.8), 0.0, _expect_ground(up, Vector3(0.6, 0, 0.8), 0.0))
	await _check_normal("地面强度2", 0, up, Vector3(0.6, 0, 0.8), 2.0, _expect_ground(up, Vector3(0.6, 0, 0.8), 2.0))

	# ---------- 2) Triplanar 单轴重建：六个面 × 4 种切线法线 ----------
	var tns := {
		"中性": Vector3(0, 0, 1),
		"+U": Vector3(0.6, 0, 0.8),
		"+V": Vector3(0, 0.6, 0.8),
		"+U-V": both,
	}
	for face in ["X+", "X-", "Y+", "Y-", "Z+", "Z-"]:
		var axis_name: String = face.substr(0, 1)
		var mode := 1
		if axis_name == "Y":
			mode = 2
		elif axis_name == "Z":
			mode = 3
		var bn: Vector3 = FACE_NORMALS[face]
		for label in tns.keys():
			var tn: Vector3 = tns[label]
			var expected := _expect_triplanar(face, tn, 1.0)
			await _check_normal("Triplanar %s" % face, mode, bn, tn, 1.0, expected, label)

	# ---------- 3) 采样包装：贴图解码 → 扰动（const_tex 所有像素 = CONST_TN 编码） ----------
	var up_expected := _expect_ground(up, CONST_TN, 1.0)
	await _check_normal("perturb_xz 贴图路径", 4, up, CONST_TN, 1.0, up_expected, "const_tex")
	for face in ["X+", "X-", "Y+", "Y-", "Z+", "Z-"]:
		var bn: Vector3 = FACE_NORMALS[face]
		var expected := _expect_triplanar(face, CONST_TN, 1.0)
		await _check_normal("perturb_triplanar %s" % face, 5, bn, CONST_TN, 1.0, expected, "const_tex")

	# ---------- 4) Triplanar 取样 UV：grad_tex 16×16，颜色编码 (col+0.5, row+0.5) ----------
	var world_p := Vector3(1.23, -0.61, 0.37)
	for face in ["X+", "X-", "Y+", "Y-", "Z+", "Z-"]:
		var bn: Vector3 = FACE_NORMALS[face]
		var sampled := await _render_color(6, bn)
		var uv := _expected_triplanar_uv(face, world_p)
		var col := clampi(int(floor(fposmod(uv.x, 1.0) * UV_GRAD_SIZE)), 0, UV_GRAD_SIZE - 1)
		var row := clampi(int(floor(fposmod(uv.y, 1.0) * UV_GRAD_SIZE)), 0, UV_GRAD_SIZE - 1)
		var expected_color := Color((col + 0.5) / UV_GRAD_SIZE, (row + 0.5) / UV_GRAD_SIZE, 0.0)
		var ok := absf(sampled.r - expected_color.r) < 0.035 and absf(sampled.g - expected_color.g) < 0.035 \
				and absf(sampled.b) < 0.02
		_report("取样 UV %s" % face, ok,
				"p=(1.23,-0.61,0.37) uv=(%.2f, %.2f) → 期望 texel(%d,%d)=%s 实际=%s" % [
					uv.x, uv.y, col, row, _fmt_color(expected_color), _fmt_color(sampled)])

	# ---------- 收尾 ----------
	print("[normal-test] summary: %d passed, %d failed → %s" % [
		_passed, _failures, "ALL PASS" if _failures == 0 else "FAILED"])
	quit(0 if _failures == 0 else 1)


func _setup() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(4, 4)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(_vp)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	_vp.add_child(world_env)

	# 非单位相机：带平移、俯仰与偏航，确保验证的是真实的 VIEW_MATRIX 而不是恒等矩阵。
	_cam = Camera3D.new()
	_cam.current = true
	_vp.add_child(_cam)
	_cam.position = Vector3(0.6, 0.4, 3.0)
	_cam.look_at(Vector3.ZERO, Vector3.UP)
	_cam.rotate_object_local(Vector3(0, 0, 1), deg_to_rad(11.0))

	# 16×16 梯度贴图：像素 (col,row) = ((col+0.5)/16, (row+0.5)/16, 0)
	var grad_img := Image.create(UV_GRAD_SIZE, UV_GRAD_SIZE, false, Image.FORMAT_RGB8)
	for row in UV_GRAD_SIZE:
		for col in UV_GRAD_SIZE:
			grad_img.set_pixel(col, row, Color((col + 0.5) / UV_GRAD_SIZE, (row + 0.5) / UV_GRAD_SIZE, 0.0))
	var grad_tex := ImageTexture.create_from_image(grad_img)

	# 4×4 常量贴图：所有像素 = CONST_TN 编码（切线空间法线 * 0.5 + 0.5）
	var const_img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	const_img.fill(Color(CONST_TN.x * 0.5 + 0.5, CONST_TN.y * 0.5 + 0.5, CONST_TN.z * 0.5 + 0.5))
	var const_tex := ImageTexture.create_from_image(const_img)

	var shader := load("res://tools/test_normals.gdshader") as Shader
	_mat = ShaderMaterial.new()
	_mat.shader = shader
	_mat.set_shader_parameter("const_tex", const_tex)
	_mat.set_shader_parameter("grad_tex", grad_tex)

	var mesh := QuadMesh.new()
	mesh.size = Vector2(60, 60)
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = _mat
	_vp.add_child(instance)


func _render_color(mode: int, base_n: Vector3, tn := Vector3(0, 0, 1), strength := 1.0) -> Color:
	_mat.set_shader_parameter("mode", mode)
	_mat.set_shader_parameter("base_normal", base_n)
	_mat.set_shader_parameter("tangent_normal", tn)
	_mat.set_shader_parameter("strength", strength)
	_mat.set_shader_parameter("sharpness", 6.0)
	_mat.set_shader_parameter("uv_scale", 1.0)
	await process_frame
	await process_frame
	await process_frame
	var img := _vp.get_texture().get_image()
	return img.get_pixel(2, 2).srgb_to_linear()


func _check_normal(label: String, mode: int, base_n: Vector3, tn: Vector3, strength: float,
		expected_world: Vector3, note := "") -> void:
	var decoded := await _render_color(mode, base_n, tn, strength)
	var actual_view := (Vector3(decoded.r, decoded.g, decoded.b) * 2.0 - Vector3.ONE).normalized()
	var expected_view := (_view_basis_inv * expected_world.normalized()).normalized()
	var component_err := maxf(maxf(absf(actual_view.x - expected_view.x), absf(actual_view.y - expected_view.y)),
			absf(actual_view.z - expected_view.z))
	var angle_deg := rad_to_deg(acos(clampf(actual_view.dot(expected_view), -1.0, 1.0)))
	var ok := component_err < EPS_COMPONENT and angle_deg < EPS_ANGLE_DEG
	var suffix := "" if note == "" else " [%s]" % note
	_report("%s%s" % [label, suffix], ok,
			"期望(视图)=%s 实际(视图)=%s 角度误差=%.2f° 分量误差=%.4f 期望(世界)=%s 输入N=%s tn=%s" % [
				_fmt_vec(expected_view), _fmt_vec(actual_view), angle_deg, component_err,
				_fmt_vec(expected_world.normalized()), _fmt_vec(base_n.normalized()), _fmt_vec(tn)])


func _report(test_name: String, passed: bool, detail: String) -> void:
	if passed:
		_passed += 1
		print("[PASS] %s | %s" % [test_name, detail])
	else:
		_failures += 1
		print("[FAIL] %s | %s" % [test_name, detail])


# ---------- 独立计算的期望值（仅依据 terrain_normal.gdshaderinc 顶部文档表） ----------

func _expect_ground(base_n: Vector3, tn: Vector3, strength: float) -> Vector3:
	var n := base_n.normalized()
	var t := Vector3(1, 0, 0) - n * n.x
	if t.length_squared() < 1e-6:
		t = Vector3(0, 0, 1) - n * n.z
	t = t.normalized()
	var b := n.cross(t)
	var scaled := Vector3(tn.x * strength, tn.y * strength, tn.z)
	return (t * scaled.x + b * scaled.y + n * scaled.z).normalized()


func _expect_triplanar(face: String, tn: Vector3, strength: float) -> Vector3:
	var row: Array = BASES[face]
	var t: Vector3 = row[0]
	var b: Vector3 = row[1]
	var n: Vector3 = row[2]
	var scaled := Vector3(tn.x * strength, tn.y * strength, tn.z)
	return (t * scaled.x + b * scaled.y + n * scaled.z).normalized()


func _expected_triplanar_uv(face: String, p: Vector3) -> Vector2:
	var axis := face.substr(0, 1)
	var s := 1.0 if face.ends_with("+") else -1.0
	match axis:
		"X":
			return Vector2(-p.z, -s * p.y)
		"Y":
			return Vector2(p.x, s * p.z)
		_:
			return Vector2(p.x, -s * p.y)


func _fmt_vec(v: Vector3) -> String:
	return "(%.3f, %.3f, %.3f)" % [v.x, v.y, v.z]


func _fmt_color(c: Color) -> String:
	return "(%.3f, %.3f, %.3f)" % [c.r, c.g, c.b]
