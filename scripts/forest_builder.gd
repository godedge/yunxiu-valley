class_name ForestBuilder
extends RefCounted
## 程序化针叶林：生成一棵低面数松树网格，并按地形高度、坡度与聚簇噪声在山谷中散布。
##
## 全部树木共用一份网格与材质，通过 MultiMesh 一次性提交绘制调用；
## 每棵树仅有几十个三角形，几千棵对中端显卡几乎没有压力。

const TREE_COUNT_TARGET := 5200
const MAX_ATTEMPTS := 90000
const SPAWN_HALF_EXTENT := 1080.0
const SPAWN_ELLIPSE_RADIUS := 840.0  # 只在山谷与低山带成林，不把树种满整张地图
const MIN_TREE_HEIGHT := 4.4       # 高于沙滩与水面
const MAX_TREE_HEIGHT := 225.0     # 约等于林线
const MAX_SLOPE := 0.78            # 坡度阈值（高度差 / 水平距离）
const SLOPE_PROBE_DISTANCE := 3.5

# 聚簇噪声决定成片森林与开阔草甸的分布；边缘噪声让林缘参差不齐。
var _clump_noise: FastNoiseLite
var _edge_noise: FastNoiseLite


func _init() -> void:
	_clump_noise = FastNoiseLite.new()
	_clump_noise.seed = 8307
	_clump_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_clump_noise.frequency = 0.0046
	_clump_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_clump_noise.fractal_octaves = 3
	_clump_noise.fractal_gain = 0.50
	_clump_noise.fractal_lacunarity = 2.0

	_edge_noise = FastNoiseLite.new()
	_edge_noise.seed = 8302
	_edge_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_edge_noise.frequency = 0.019
	_edge_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_edge_noise.fractal_octaves = 2


## 依据地形生成森林。返回：multimesh、material、count、attempts、build_ms、aabb。
func build(terrain: TerrainGenerator, target_count: int = TREE_COUNT_TARGET) -> Dictionary:
	var started_ms := Time.get_ticks_msec()
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261227

	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	var attempts := 0

	while transforms.size() < target_count and attempts < MAX_ATTEMPTS:
		attempts += 1
		var x := rng.randf_range(-SPAWN_HALF_EXTENT, SPAWN_HALF_EXTENT)
		var z := rng.randf_range(-SPAWN_HALF_EXTENT, SPAWN_HALF_EXTENT)

		# 成林范围限制在谷底与低山带（与地形生成器的椭圆度量一致）。
		var ex := x * 0.80
		var ez := z + 10.0
		if ex * ex + ez * ez > SPAWN_ELLIPSE_RADIUS * SPAWN_ELLIPSE_RADIUS:
			continue

		# 先用便宜的噪声判断是否在“林带”里：林带内部高概率成林，之外只留零星孤树。
		var clump := _clump_noise.get_noise_2d(x, z) * 0.5 + 0.5
		var edge := _edge_noise.get_noise_2d(x, z) * 0.5 + 0.5
		var forest_density := clump * 0.78 + edge * 0.22
		if forest_density < 0.565:
			if rng.randf() > 0.018:
				continue
		elif rng.randf() > TerrainGenerator._smoothstep(0.565, 0.66, forest_density):
			continue

		# 地形条件：不能长在水里/沙滩、雪线以上或过陡的崖壁上。
		var h := terrain.sample_height(x, z)
		if h < MIN_TREE_HEIGHT or h > MAX_TREE_HEIGHT:
			continue
		var hx := terrain.sample_height(x + SLOPE_PROBE_DISTANCE, z)
		var hz := terrain.sample_height(x, z + SLOPE_PROBE_DISTANCE)
		var slope := Vector2(hx - h, hz - h).length() / SLOPE_PROBE_DISTANCE
		if slope > MAX_SLOPE:
			continue
		# 高海拔处逐渐稀疏，形成自然的林线过渡。
		var altitude_fade := 1.0 - TerrainGenerator._smoothstep(165.0, MAX_TREE_HEIGHT, h)
		if rng.randf() > 0.20 + 0.80 * altitude_fade:
			continue
		# 水边极低处保留沙滩视野，离岸稍远就允许成林。
		var shore_fade := TerrainGenerator._smoothstep(4.2, 7.0, h)
		if rng.randf() > shore_fade:
			continue

		# 每棵树的姿态与体量略有差异，避免整片森林像复制粘贴。
		var width := rng.randf_range(0.82, 1.36)
		var height_scale := rng.randf_range(0.95, 1.62)
		var rotation := Basis(Vector3.UP, rng.randf() * TAU)
		var basis := rotation.scaled(Vector3(width, height_scale, width))
		transforms.append(Transform3D(basis, Vector3(x, h - 0.4, z)))
		colors.append(_pick_tint(rng))

	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _build_tree_mesh()
	multimesh.instance_count = transforms.size()
	for i in transforms.size():
		multimesh.set_instance_transform(i, transforms[i])
		multimesh.set_instance_color(i, colors[i])

	return {
		"multimesh": multimesh,
		"material": _build_tree_material(),
		"count": transforms.size(),
		"attempts": attempts,
		"build_ms": Time.get_ticks_msec() - started_ms,
		"aabb": AABB(Vector3(-1150.0, -60.0, -1150.0), Vector3(2300.0, 720.0, 2300.0)),
	}


## 几组偏冷的松柏色调，与暖色阳光形成冷暖对比。
func _pick_tint(rng: RandomNumberGenerator) -> Color:
	var palette := [
		Color(0.96, 1.00, 0.90),
		Color(1.00, 1.04, 0.88),
		Color(1.06, 1.00, 0.80),
		Color(0.90, 0.97, 0.94),
		Color(1.00, 1.06, 0.84),
	]
	var tint: Color = palette[rng.randi() % palette.size()]
	var brightness := rng.randf_range(0.84, 1.04)
	return Color(tint.r * brightness, tint.g * brightness, tint.b * brightness, 1.0)


## 单棵松树：细树干 + 三层错落的圆锥树冠（每层 8 边，共约 36 个三角形）。
## 顶点色区分树干与树冠；实例颜色只做整体色调/明暗微调。
func _build_tree_mesh() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var sides := 8

	# ---------- 树干（六棱台） ----------
	var trunk_sides := 6
	var trunk_base_radius := 0.40
	var trunk_top_radius := 0.20
	var trunk_bottom := -0.25
	var trunk_top := 3.4
	var bark_bottom := Color(0.27, 0.20, 0.15)
	var bark_top := Color(0.36, 0.27, 0.19)
	for i in trunk_sides:
		var a0 := TAU * float(i) / float(trunk_sides)
		var a1 := TAU * float(i + 1) / float(trunk_sides)
		var b0 := Vector3(cos(a0) * trunk_base_radius, trunk_bottom, sin(a0) * trunk_base_radius)
		var b1 := Vector3(cos(a1) * trunk_base_radius, trunk_bottom, sin(a1) * trunk_base_radius)
		var t0 := Vector3(cos(a0) * trunk_top_radius, trunk_top, sin(a0) * trunk_top_radius)
		var t1 := Vector3(cos(a1) * trunk_top_radius, trunk_top, sin(a1) * trunk_top_radius)
		var n0 := Vector3(cos(a0), 0.12, sin(a0)).normalized()
		var n1 := Vector3(cos(a1), 0.12, sin(a1)).normalized()
		_append_triangle(vertices, normals, colors, indices,
				b0, n0, bark_bottom, t0, n0, bark_top, t1, n1, bark_top)
		_append_triangle(vertices, normals, colors, indices,
				b0, n0, bark_bottom, t1, n1, bark_top, b1, n1, bark_bottom)

	# ---------- 三层圆锥树冠（底层最大最深，越往上越小越亮） ----------
	var tiers := [
		[2.0, 3.10, 4.7, Vector2(0.00, 0.00), Color(0.080, 0.180, 0.085), Color(0.112, 0.232, 0.108)],
		[4.55, 2.45, 4.3, Vector2(0.10, -0.06), Color(0.090, 0.200, 0.090), Color(0.126, 0.255, 0.118)],
		[6.85, 1.72, 3.9, Vector2(-0.08, 0.07), Color(0.102, 0.220, 0.095), Color(0.142, 0.278, 0.126)],
	]
	for tier in tiers:
		var base_y: float = tier[0]
		var radius: float = tier[1]
		var height: float = tier[2]
		var offset: Vector2 = tier[3]
		var color_base: Color = tier[4]
		var color_tip: Color = tier[5]
		var apex := Vector3(offset.x, base_y + height, offset.y)
		for i in sides:
			var a0 := TAU * float(i) / float(sides)
			var a1 := TAU * float(i + 1) / float(sides)
			var p0 := Vector3(cos(a0) * radius + offset.x, base_y, sin(a0) * radius + offset.y)
			var p1 := Vector3(cos(a1) * radius + offset.x, base_y, sin(a1) * radius + offset.y)
			var n0 := Vector3(cos(a0) * height, radius, sin(a0) * height).normalized()
			var n1 := Vector3(cos(a1) * height, radius, sin(a1) * height).normalized()
			var apex_normal := (n0 + n1 + Vector3.UP).normalized()
			_append_triangle(vertices, normals, colors, indices,
					p0, n0, color_base, p1, n1, color_base, apex, apex_normal, color_tip)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _append_triangle(vertices: PackedVector3Array, normals: PackedVector3Array,
		colors: PackedColorArray, indices: PackedInt32Array,
		p0: Vector3, n0: Vector3, c0: Color,
		p1: Vector3, n1: Vector3, c1: Color,
		p2: Vector3, n2: Vector3, c2: Color) -> void:
	var base := vertices.size()
	vertices.append(p0)
	vertices.append(p1)
	vertices.append(p2)
	normals.append(n0)
	normals.append(n1)
	normals.append(n2)
	colors.append(c0)
	colors.append(c1)
	colors.append(c2)
	indices.append(base)
	indices.append(base + 1)
	indices.append(base + 2)


func _build_tree_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.resource_name = "PineNeedles"
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = 0.92
	material.metallic = 0.0
	material.metallic_specular = 0.18
	# 树冠由单面圆锥片组成，双面渲染可避免从下往上看时出现破洞。
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material
