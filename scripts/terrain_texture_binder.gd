class_name TerrainTextureBinder
extends RefCounted
## 地形可选细节贴图绑定器（Terrain Material 2.0）。
##
## 按命名约定在 res://assets/textures/terrain/ 下查找 4 层 × 4 类贴图：
##   层  layer : grass | rock | sand | snow
##   类  kind  : albedo | normal | roughness | height
##   文件名    : <layer>_<kind>.png（例如 grass_albedo.png）
##
## - 找到且已导入：把纹理注入地形 ShaderMaterial 的 "<layer>_<kind>_tex"，
##   并把开关 "<layer>_<kind>_on" 设为 true；
## - 找不到：开关保持 false，shader 走纯程序化回退分支，不采样、不报错；
## - 不生成任何图片、不修改导入设置；只做检测、注入与提示（详见 assets/textures/README.md）。

const TEXTURE_DIR := "res://assets/textures/terrain/"
const LAYERS: Array[String] = ["grass", "rock", "sand", "snow"]
const KINDS: Array[String] = ["albedo", "normal", "roughness", "height"]


## 期望的贴图总数（4 层 × 4 类 = 16）。
static func expected_count() -> int:
	return LAYERS.size() * KINDS.size()


## 检测并绑定全部可选贴图，返回统计：
## {"found": Array[String], "warnings": Array[String], "loaded": int, "expected": int}
static func apply(material: ShaderMaterial) -> Dictionary:
	var found: Array[String] = []
	var warnings: Array[String] = []
	if material == null:
		return {"found": found, "warnings": warnings, "loaded": 0, "expected": expected_count()}

	for layer in LAYERS:
		for kind in KINDS:
			var param_tex := "%s_%s_tex" % [layer, kind]
			var param_on := "%s_%s_on" % [layer, kind]
			# 先复位，保证重复调用（或热重载）时不会残留上一次的状态。
			material.set_shader_parameter(param_on, false)
			material.set_shader_parameter(param_tex, null)

			var path := "%s%s_%s.png" % [TEXTURE_DIR, layer, kind]
			if not FileAccess.file_exists(path):
				continue
			if not ResourceLoader.exists(path):
				warnings.append("%s 已存在但尚未导入，请先运行: godot --headless --path . --import" % path.get_file())
				continue
			var resource: Resource = ResourceLoader.load(path)
			if resource == null or not (resource is Texture2D):
				warnings.append("%s 不是可用的 Texture2D，已跳过" % path.get_file())
				continue

			var texture := resource as Texture2D
			material.set_shader_parameter(param_tex, texture)
			material.set_shader_parameter(param_on, true)
			found.append(path.get_file())

			var issue := _import_issue(path + ".import")
			if issue != "":
				warnings.append("%s: %s" % [path.get_file(), issue])

	return {"found": found, "warnings": warnings, "loaded": found.size(), "expected": expected_count()}


## 给启动日志用的一行摘要。
static func summarize(report: Dictionary) -> String:
	var loaded: int = int(report.get("loaded", 0))
	var expected: int = int(report.get("expected", expected_count()))
	if loaded == 0:
		return "0/%d detail maps → procedural fallback" % expected
	var names := PackedStringArray(report.get("found", []))
	return "%d/%d detail maps (%s)" % [loaded, expected, ", ".join(names)]


## 读取 .import 参数：当前只针对 mipmap（远处不闪烁的关键）做提醒。
static func _import_issue(import_path: String) -> String:
	var config := ConfigFile.new()
	if config.load(import_path) != OK:
		return ""
	if not bool(config.get_value("params", "mipmaps/generate", false)):
		return "导入设置未启用 mipmaps/generate，远处会闪烁；请在导入面板勾选 Mipmaps 后重新导入（见 assets/textures/README.md）"
	return ""
