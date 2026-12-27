extends SceneTree
## TerrainTextureBinder 路径验证（开发期使用，不参与游戏运行）：
##   godot --headless --path . --script tools/test_binder.gd
## 覆盖：真实仓库目录绑定（4/12）、无文件回退、缺 .import、.import 无效/损坏、
##       Height 通道暂停提示、资源类型错误/空资源/尺寸无效校验、.import 参数检查（importer/mipmaps）。
## 只读取项目资源并在 res://.captures/binder_cases/ 写临时文件，结束后清理，不改动 assets。
## 退出码 0 = 全部通过。

const CASE_DIR := "res://.captures/binder_cases/"

var _failures := 0
var _passed := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	# ---------- 1) 真实目录：4 张 Albedo 启用，其余通道（含 Height）全部关闭 ----------
	var material := ShaderMaterial.new()
	material.shader = load("res://shaders/terrain.gdshader") as Shader
	var report := TerrainTextureBinder.apply(material)
	_check("expected_count == 12 (Height 暂停)", TerrainTextureBinder.expected_count() == 12,
			"expected_count=%d" % TerrainTextureBinder.expected_count())
	_check("真实目录加载 4 张 Albedo / 0 warning", int(report["loaded"]) == 4 and report["warnings"].is_empty(),
			"loaded=%d warnings=%s" % [report["loaded"], str(report["warnings"])])
	var expected_found := ["grass_albedo.png", "rock_albedo.png", "sand_albedo.png", "snow_albedo.png"]
	_check("found 列表正确", Array(report["found"]) == expected_found, str(report["found"]))
	var flags_ok := true
	for layer in TerrainTextureBinder.LAYERS:
		if not bool(material.get_shader_parameter("%s_albedo_on" % layer)):
			flags_ok = false
		for kind in ["normal", "roughness", "height"]:
			if bool(material.get_shader_parameter("%s_%s_on" % [layer, kind])):
				flags_ok = false
	_check("on 开关：albedo=true，normal/roughness/height=false", flags_ok, "")
	var summary := TerrainTextureBinder.summarize(report)
	_check("摘要文本", summary.begins_with("4/12 detail maps") and summary.contains("grass_albedo.png"),
			summary)

	# ---------- 2) validate_texture 各类错误 ----------
	var warn_null := TerrainTextureBinder.validate_texture(null, "a.png")
	_check("空资源 → warning", warn_null.contains("加载失败"), warn_null)
	var warn_type := TerrainTextureBinder.validate_texture(ShaderMaterial.new(), "a.png")
	_check("非 Texture2D → warning", warn_type.contains("不是可用的 Texture2D") and warn_type.contains("ShaderMaterial"), warn_type)
	var warn_size := TerrainTextureBinder.validate_texture(ImageTexture.new(), "a.png")
	_check("尺寸无效 → warning", warn_size.contains("纹理尺寸无效"), warn_size)
	var img := Image.create(2, 2, false, Image.FORMAT_RGB8)
	img.fill(Color.WHITE)
	var ok_tex := TerrainTextureBinder.validate_texture(ImageTexture.create_from_image(img), "a.png")
	_check("有效 Texture2D → 无 warning", ok_tex == "", ok_tex)
	_check("summarize 0 基础回退", TerrainTextureBinder.summarize({"loaded": 0, "found": []}).contains("procedural fallback"),
			TerrainTextureBinder.summarize({"loaded": 0, "found": []}))

	# ---------- 3) import_issue：真实 .import 通过；mipmap 关闭 / importer 错误 / 缺文件 ----------
	var real_import := "res://assets/textures/terrain/snow_albedo.png.import"
	_check(".import 真实文件通过", TerrainTextureBinder.import_issue(real_import) == "",
			TerrainTextureBinder.import_issue(real_import))
	_prepare_cases()
	_write_text(CASE_DIR + "mip_off.png.import",
			"[remap]\nimporter=\"texture\"\ntype=\"CompressedTexture2D\"\n[params]\nmipmaps/generate=false\n")
	_check("mipmaps 关闭 → warning", TerrainTextureBinder.import_issue(CASE_DIR + "mip_off.png.import").contains("mipmaps/generate"),
			TerrainTextureBinder.import_issue(CASE_DIR + "mip_off.png.import"))
	_write_text(CASE_DIR + "wrong_importer.png.import", "[remap]\nimporter=\"oggvorbisstr\"\n[params]\nmipmaps/generate=true\n")
	_check("importer 非 texture → warning", TerrainTextureBinder.import_issue(CASE_DIR + "wrong_importer.png.import").contains("不是 texture"),
			TerrainTextureBinder.import_issue(CASE_DIR + "wrong_importer.png.import"))
	_check("缺少 .import → warning", TerrainTextureBinder.import_issue(CASE_DIR + "missing.png.import").contains("无法读取"),
			TerrainTextureBinder.import_issue(CASE_DIR + "missing.png.import"))

	# ---------- 4) apply 在临时目录的边界情况 ----------
	var m_empty := ShaderMaterial.new()
	m_empty.shader = material.shader
	var r_empty := TerrainTextureBinder.apply(m_empty, CASE_DIR + "empty/")
	_check("无文件目录 → 0/12 且无 warning", int(r_empty["loaded"]) == 0 and r_empty["warnings"].is_empty(),
			"loaded=%d warnings=%s" % [r_empty["loaded"], str(r_empty["warnings"])])

	var unimported_dir := CASE_DIR + "unimported/"
	_prepare_dir(unimported_dir)
	_write_text(unimported_dir + "grass_albedo.png", "not a real png")
	var r_unimported := TerrainTextureBinder.apply(m_empty, unimported_dir)
	var w_unimported := " | ".join(PackedStringArray(r_unimported["warnings"]))
	_check("存在但缺 .import → warning 且不绑定", int(r_unimported["loaded"]) == 0 and w_unimported.contains("缺少 .import") and not bool(m_empty.get_shader_parameter("grass_albedo_on")), w_unimported)

	var broken_dir := CASE_DIR + "broken_import/"
	_prepare_dir(broken_dir)
	_write_text(broken_dir + "grass_albedo.png", "not a real png")
	_write_text(broken_dir + "grass_albedo.png.import",
			"[remap]\nimporter=\"texture\"\ntype=\"CompressedTexture2D\"\npath=\"res://.godot/imported/not_exist.ctex\"\n[params]\nmipmaps/generate=true\n")
	var r_broken := TerrainTextureBinder.apply(m_empty, broken_dir)
	var w_broken := " | ".join(PackedStringArray(r_broken["warnings"]))
	_check("导入文件缺失/损坏 → warning 且不绑定", int(r_broken["loaded"]) == 0 and (w_broken.contains("导入资源缺失") or w_broken.contains("导入资源不可用") or w_broken.contains("加载失败")) and not bool(m_empty.get_shader_parameter("grass_albedo_on")), "loaded=%d warnings=%s" % [r_broken["loaded"], w_broken])

	var suspended_dir := CASE_DIR + "suspended/"
	_prepare_dir(suspended_dir)
	_write_text(suspended_dir + "grass_height.png", "ignored")
	var r_suspended := TerrainTextureBinder.apply(m_empty, suspended_dir)
	var w_suspended := " | ".join(PackedStringArray(r_suspended["warnings"]))
	_check("Height 文件 → 已暂停 warning 且不绑定", int(r_suspended["loaded"]) == 0 and w_suspended.contains("Height 通道已暂停") and not bool(m_empty.get_shader_parameter("grass_height_on")), w_suspended)

	print("[binder-test] summary: %d passed, %d failed → %s" % [
		_passed, _failures, "ALL PASS" if _failures == 0 else "FAILED"])
	quit(0 if _failures == 0 else 1)


func _prepare_cases() -> void:
	_prepare_dir(CASE_DIR)
	_prepare_dir(CASE_DIR + "empty/")


func _prepare_dir(res_dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(res_dir))


func _write_text(res_path: String, text: String) -> void:
	var file := FileAccess.open(res_path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _check(test_name: String, passed: bool, detail: String) -> void:
	if passed:
		_passed += 1
		print("[PASS] %s | %s" % [test_name, detail])
	else:
		_failures += 1
		print("[FAIL] %s | %s" % [test_name, detail])
