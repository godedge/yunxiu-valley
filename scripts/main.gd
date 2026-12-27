extends Node3D
## 云岫谷主场景控制器。
##
## 职责保持单一：
## 1. 调用 TerrainGenerator 生成地形网格并挂到 Terrain 节点；
## 2. 为材质准备运行时生成的无缝噪声贴图 / 湖面用地形高度场纹理，并绑定可选的地形细节贴图；
## 3. 根据 sun_direction 同步太阳与天空着色器；
## 4. 根据地形高度摆放初始机位。
## 画面风格参数在 world/*.tres 与 shaders/*.gdshader 中，不在本脚本里堆叠。

const WATER_LEVEL := TerrainGenerator.LAKE_LEVEL

@export_group("Terrain")
@export_range(65, 513, 32) var terrain_resolution := TerrainGenerator.DEFAULT_RESOLUTION

@export_group("Camera Start")
@export var camera_start_xz := Vector2(55.0, 600.0)
@export var camera_altitude := 150.0
@export var camera_ground_clearance := 78.0
@export var camera_look_target := Vector3(0.0, 35.0, -25.0)

@export_group("Sun")
## 从场景指向太阳的方向（无需手动归一化）。
@export var sun_direction := Vector3(-0.64, 0.58, 0.50)

@onready var _world_environment: WorldEnvironment = $WorldEnvironment
@onready var _sun: DirectionalLight3D = $Sun
@onready var _terrain_instance: MeshInstance3D = $Terrain
@onready var _lake_instance: MeshInstance3D = $Lake
@onready var _forest_instance: MultiMeshInstance3D = $Forest
@onready var _fly_camera: FlyCamera = $FlyCamera

var _terrain: TerrainGenerator
var _started_ms := 0
var _terrain_build_ms := 0
var _forest_build_ms := 0
var _forest_count := 0
var _min_height := 0.0
var _max_height := 0.0
var _texture_report: Dictionary = {}


func _ready() -> void:
	_started_ms = Time.get_ticks_msec()
	_terrain = TerrainGenerator.new()
	_build_terrain()
	_build_forest()
	_apply_lighting()
	_place_camera()


## 生成并挂载地形网格，同时为地形/水面材质注入程序化噪声贴图。
## 地形材质额外尝试绑定 assets/textures/terrain/ 下的可选细节贴图；
## 一张都没有时不做任何替换，shader 保持纯程序化材质。
func _build_terrain() -> void:
	var stats := _terrain.build_mesh(terrain_resolution)
	_terrain_build_ms = stats["build_ms"]
	_min_height = stats["min_height"]
	_max_height = stats["max_height"]
	_terrain_instance.mesh = stats["mesh"]

	var terrain_material := _terrain_instance.material_override as ShaderMaterial
	if terrain_material != null:
		# 无缝灰度噪声：大色斑、中斑驳、小颗粒都由它分尺度采样得到。
		terrain_material.set_shader_parameter("noise_tex",
				_make_noise_texture(911, 0.011, false, 512))
		# 可选细节贴图（当前仓库 4 张 Albedo → 4/12；缺失时程序化回退）。
		_texture_report = TerrainTextureBinder.apply(terrain_material)
		for message in _texture_report["warnings"]:
			push_warning("[terrain-tex] " + String(message))
	else:
		push_warning("Terrain.material_override 不是 ShaderMaterial，地形将使用默认材质。")

	var water_material := _lake_instance.material_override as ShaderMaterial
	if water_material != null:
		# 法线噪声用于细碎波纹，灰度噪声用于岸边浪花的不规则断裂。
		water_material.set_shader_parameter("normal_tex",
				_make_noise_texture(912, 0.020, true, 512, 5.5))
		water_material.set_shader_parameter("breakup_tex",
				_make_noise_texture(913, 0.016, false, 256))
		# 湖面水深改用「地形高度场」计算（湖面高度 − 该点地形高度），取代屏幕深度纹理：
		# 开启 MSAA 时屏幕深度在浅水带会解析出成片的错误值，导致湖岸出现断续条纹。
		water_material.set_shader_parameter("terrain_height_tex",
				_make_height_texture(stats["heights"], int(stats["resolution"])))
		water_material.set_shader_parameter("terrain_origin",
				Vector2(-TerrainGenerator.MAP_HALF_SIZE, -TerrainGenerator.MAP_HALF_SIZE))
		water_material.set_shader_parameter("terrain_size", TerrainGenerator.MAP_HALF_SIZE * 2.0)
		water_material.set_shader_parameter("terrain_resolution", float(stats["resolution"]))
		water_material.set_shader_parameter("lake_level", WATER_LEVEL)
	else:
		push_warning("Lake.material_override 不是 ShaderMaterial，湖面可能显示异常。")


## 把地形高度场烘焙成单通道半浮点纹理（单位：米），供湖面着色器计算水深。
## 385² 约 0.3 MB；带 mipmap，远看岸线时水深过渡不会闪烁。
func _make_height_texture(heights: PackedFloat32Array, resolution: int) -> ImageTexture:
	var image := Image.create_from_data(resolution, resolution, false,
			Image.FORMAT_RF, heights.to_byte_array())
	image.convert(Image.FORMAT_RH)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


## 按给定参数生成 0..1 的无缝 FBM 噪声贴图；可选转换为法线贴图。
func _make_noise_texture(noise_seed: int, frequency: float, as_normal: bool,
		size: int, bump_strength := 6.0) -> NoiseTexture2D:
	var noise := FastNoiseLite.new()
	noise.seed = noise_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = frequency
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.5
	noise.fractal_lacunarity = 2.0

	var texture := NoiseTexture2D.new()
	texture.width = size
	texture.height = size
	texture.seamless = true
	texture.generate_mipmaps = true
	texture.normalize = true
	texture.noise = noise
	texture.as_normal_map = as_normal
	texture.bump_strength = bump_strength
	return texture


## 生成针叶林并一次性挂到 MultiMeshInstance3D。
func _build_forest() -> void:
	var result := ForestBuilder.new().build(_terrain)
	_forest_count = result["count"]
	_forest_build_ms = result["build_ms"]
	_forest_instance.multimesh = result["multimesh"]
	_forest_instance.material_override = result["material"]
	_forest_instance.custom_aabb = result["aabb"]


## 太阳朝向与天空 shader 共用同一个 sun_direction，避免光照和可见太阳位置错位。
func _apply_lighting() -> void:
	var direction := sun_direction.normalized()
	_sun.look_at_from_position(direction * 400.0, Vector3.ZERO, Vector3.UP)

	var environment := _world_environment.environment
	if environment != null and environment.sky != null:
		var sky_material := environment.sky.sky_material as ShaderMaterial
		if sky_material != null:
			sky_material.set_shader_parameter("sun_direction", direction)


## 初始机位：南侧山坡上空，俯瞰湖面与北部主峰；保证不会卡在地形里。
func _place_camera() -> void:
	var ground := maxf(_terrain.sample_height(camera_start_xz.x, camera_start_xz.y), WATER_LEVEL)
	var start_y := maxf(camera_altitude, ground + camera_ground_clearance)
	_fly_camera.floor_resolver = Callable(self, "_floor_height")
	_fly_camera.set_pose(Vector3(camera_start_xz.x, start_y, camera_start_xz.y), camera_look_target)

	var elapsed_ms := Time.get_ticks_msec() - _started_ms
	print("[CloudValley] terrain: %dx%d vertices | elevation %.1f .. %.1f m | build %d ms"
			% [terrain_resolution, terrain_resolution, _min_height, _max_height, _terrain_build_ms])
	print("[CloudValley] forest: %d pines | build %d ms" % [_forest_count, _forest_build_ms])
	var texture_summary := "skipped (terrain material is not a ShaderMaterial)"
	if not _texture_report.is_empty():
		texture_summary = TerrainTextureBinder.summarize(_texture_report)
	print("[CloudValley] terrain detail textures: %s" % texture_summary)
	print("[CloudValley] startup: %d ms | camera at %s | looking at %s"
			% [elapsed_ms, _fly_camera.global_position, camera_look_target])


## 供 FlyCamera 回调：返回 (x, z) 处不可穿透的最低高度（地形或湖面）。
func _floor_height(x: float, z: float) -> float:
	return maxf(_terrain.sample_height(x, z), WATER_LEVEL)
