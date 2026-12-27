class_name TerrainTextureBinder
extends RefCounted
## 地形可选细节贴图绑定器（Terrain Material 2.0）。
##
## 在 res://assets/textures/terrain/ 下按命名约定查找贴图：
##   层  layer : grass | rock | sand | snow
##   类  kind  : albedo | normal | roughness（当前启用，共 4 × 3 = 12 项）
##   文件名    : <layer>_<kind>.png（例如 grass_albedo.png）
##
## - 找到且通过检查：把纹理注入地形 ShaderMaterial 的 "<layer>_<kind>_tex"，
##   并把开关 "<layer>_<kind>_on" 设为 true；
## - 找不到：开关保持 false，shader 走纯程序化回退分支，不采样、不报错；
## - 文件存在但缺少 .import / 导入失败 / 资源不是 Texture2D / 尺寸无效 / mipmap 未开：
##   逐项给出 warning 并跳过该文件（不把“文件存在”当成“资源可用”）；
## - Height 通道按 PR 审查意见暂停：shader 仍保留 *_height_* uniform 声明，
##   但本绑定器不再检测/绑定 Height；若发现 height 文件会 warning 说明已忽略。
##   不得把 Height 描述为已验证功能。
## - 不生成任何图片、不修改导入设置；只做检测、注入与提示（详见 assets/textures/README.md）。

const TEXTURE_DIR := "res://assets/textures/terrain/"
const LAYERS: Array[String] = ["grass", "rock", "sand", "snow"]
const KINDS: Array[String] = ["albedo", "normal", "roughness"]
const SUSPENDED_KINDS: Array[String] = ["height"]


## 期望的启用通道贴图总数（4 层 × 3 类 = 12；Height 暂停不计入）。
static func expected_count() -> int:
	return LAYERS.size() * KINDS.size()


## 检测并绑定全部可选贴图，返回统计：
## {"found": Array[String], "warnings": Array[String], "loaded": int, "expected": int}
## texture_dir 可覆盖默认目录（测试用，需以 / 结尾）。
static func apply(material: ShaderMaterial, texture_dir := TEXTURE_DIR) -> Dictionary:
	var found: Array[String] = []
	var warnings: Array[String] = []
	if material == null:
		return {"found": found, "warnings": warnings, "loaded": 0, "expected": expected_count()}

	for layer in LAYERS:
		# 先复位全部启用与暂停通道，保证重复调用（或热重载）时不会残留上一次的状态。
		for kind in KINDS:
			material.set_shader_parameter("%s_%s_on" % [layer, kind], false)
			material.set_shader_parameter("%s_%s_tex" % [layer, kind], null)
		for kind in SUSPENDED_KINDS:
			material.set_shader_parameter("%s_%s_on" % [layer, kind], false)
			material.set_shader_parameter("%s_%s_tex" % [layer, kind], null)

		for kind in KINDS:
			var path := "%s%s_%s.png" % [texture_dir, layer, kind]
			var param_tex := "%s_%s_tex" % [layer, kind]
			var param_on := "%s_%s_on" % [layer, kind]

			if not FileAccess.file_exists(path):
				continue
			var import_path := path + ".import"
			if not FileAccess.file_exists(import_path):
				warnings.append("%s 已存在但缺少 .import（尚未导入），已跳过；请先运行: godot --headless --path . --import" % path.get_file())
				continue
			if not ResourceLoader.exists(path):
				warnings.append("%s 的导入资源不可用（.import 指向的导入文件缺失或已损坏），已跳过；请重新导入" % path.get_file())
				continue
			# 先确认 .import 指向的导入文件确实存在，避免对损坏的导入调用 load() 产生引擎报错。
			var missing_target := _missing_imported_file(import_path)
			if missing_target != "":
				warnings.append("%s 的导入资源缺失（%s），已跳过；请重新导入" % [path.get_file(), missing_target])
				continue
			var resource: Resource = ResourceLoader.load(path)
			var invalid := validate_texture(resource, path.get_file())
			if invalid != "":
				warnings.append(invalid)
				continue

			var texture := resource as Texture2D
			material.set_shader_parameter(param_tex, texture)
			material.set_shader_parameter(param_on, true)
			found.append(path.get_file())

			var issue := import_issue(import_path)
			if issue != "":
				warnings.append("%s: %s" % [path.get_file(), issue])

		for kind in SUSPENDED_KINDS:
			var suspended_path := "%s%s_%s.png" % [texture_dir, layer, kind]
			if FileAccess.file_exists(suspended_path):
				warnings.append("%s: Height 通道已暂停（PR 审查意见），已忽略且不绑定" % suspended_path.get_file())

	return {"found": found, "warnings": warnings, "loaded": found.size(), "expected": expected_count()}


## 给启动日志用的一行摘要。
static func summarize(report: Dictionary) -> String:
	var loaded: int = int(report.get("loaded", 0))
	var expected: int = int(report.get("expected", expected_count()))
	if loaded == 0:
		return "0/%d detail maps → procedural fallback" % expected
	var names := PackedStringArray(report.get("found", []))
	return "%d/%d detail maps (%s)" % [loaded, expected, ", ".join(names)]


## 校验加载到的资源（公开供测试直接调用）：返回空串表示有效，否则返回 warning 文案。
static func validate_texture(resource: Resource, file_name: String) -> String:
	if resource == null:
		return "%s 加载失败（资源为空），已跳过" % file_name
	if not (resource is Texture2D):
		return "%s 不是可用的 Texture2D（实际类型 %s），已跳过" % [file_name, resource.get_class()]
	var texture := resource as Texture2D
	if texture.get_width() <= 0 or texture.get_height() <= 0:
		return "%s 纹理尺寸无效（%dx%d），已跳过" % [file_name, texture.get_width(), texture.get_height()]
	return ""


## 检查 .import 的 [remap] path 指向的导入文件是否存在；缺失时返回该路径，否则返回空串。
static func _missing_imported_file(import_path: String) -> String:
	var config := ConfigFile.new()
	if config.load(import_path) != OK:
		return ""
	var target := String(config.get_value("remap", "path", ""))
	if target == "":
		return ""
	if not FileAccess.file_exists(target):
		return target
	return ""


## 读取 .import 参数：检查 importer 类型与 mipmap（远处不闪烁的关键）。
## 读取失败 / 字段缺失时返回明确的 warning，不静默放行。
static func import_issue(import_path: String) -> String:
	var config := ConfigFile.new()
	var load_err := config.load(import_path)
	if load_err != OK:
		return "无法读取 .import（错误码 %d），未能确认导入参数与 mipmap 设置" % load_err
	if not config.has_section_key("remap", "importer"):
		return ".import 缺少 [remap] importer 字段，导入信息可能损坏"
	var importer := String(config.get_value("remap", "importer", ""))
	if importer != "texture":
		return ".import 的 importer 不是 texture（实际为 %s），已跳过" % importer
	if not config.has_section_key("params", "mipmaps/generate"):
		return ".import 缺少 params/mipmaps/generate，未能确认 mipmap 设置"
	if not bool(config.get_value("params", "mipmaps/generate", false)):
		return "导入设置未启用 mipmaps/generate，远处会闪烁；请在导入面板勾选 Mipmaps 后重新导入（见 assets/textures/README.md）"
	return ""
