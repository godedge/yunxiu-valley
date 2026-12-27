class_name TerrainGenerator
extends RefCounted
## 程序化山谷地形生成器。
##
## 只负责地形数学与网格构建，不涉及材质、光照和相机：
## - sample_height(x, z)：采样任意世界坐标处的地表高度（湖面为 y = 0）。
## - build_mesh()：生成整张地形的 ArrayMesh 与调试统计。
##
## 坐标约定：+Y 向上，-Z 为北（起始视角面向群山），湖位于山谷中央。

const MAP_HALF_SIZE := 1400.0
const DEFAULT_RESOLUTION := 385   # 每边顶点数：385² ≈ 14.8 万顶点 / 29.5 万三角形
const LAKE_LEVEL := 0.0
const BASIN_DEPTH := 31.0

# 噪声全部使用固定种子，保证每次启动看到的是同一片山谷。
var _rolling: FastNoiseLite
var _medium: FastNoiseLite
var _small: FastNoiseLite
var _lake_warp: FastNoiseLite
var _upland: FastNoiseLite
var _ridge_warp: FastNoiseLite
# 山体（大尺度隆起）、脊线场（单八度 simplex，|n| 折叠成连续脊线）、支脊/冲沟细节
var _massif: FastNoiseLite
var _ridge_main: FastNoiseLite
var _ridge_fine: FastNoiseLite


func _init() -> void:
	_rolling = _make_noise(4101, 0.0030, FastNoiseLite.TYPE_SIMPLEX_SMOOTH,
			FastNoiseLite.FRACTAL_FBM, 3, 0.48, 2.0)
	_medium = _make_noise(4103, 0.0085, FastNoiseLite.TYPE_SIMPLEX_SMOOTH,
			FastNoiseLite.FRACTAL_FBM, 2, 0.46, 2.0)
	_small = _make_noise(4102, 0.020, FastNoiseLite.TYPE_SIMPLEX,
			FastNoiseLite.FRACTAL_FBM, 2, 0.50, 2.0)
	_lake_warp = _make_noise(5203, 0.0031, FastNoiseLite.TYPE_SIMPLEX_SMOOTH,
			FastNoiseLite.FRACTAL_NONE, 1, 0.5, 2.0)
	# 大尺度隆起：决定哪一段山脉是主峰群、哪一段是低矮垭口。
	_upland = _make_noise(5501, 0.00155, FastNoiseLite.TYPE_SIMPLEX_SMOOTH,
			FastNoiseLite.FRACTAL_FBM, 3, 0.50, 2.0)
	_ridge_warp = _make_noise(6301, 0.00115, FastNoiseLite.TYPE_SIMPLEX_SMOOTH,
			FastNoiseLite.FRACTAL_FBM, 2, 0.5, 2.0)
	# 山体：3 个八度的平滑 fBm（约 1 km 尺度），决定一座座山体的体量。
	_massif = _make_noise(7703, 0.00095, FastNoiseLite.TYPE_SIMPLEX_SMOOTH,
			FastNoiseLite.FRACTAL_FBM, 3, 0.45, 2.0)
	# 脊线场：单八度平滑 simplex（不叠加 ridged 分形，避免每个八度都在山尖叠一根针），
	# 在高度函数里做 1 - |n| 折叠得到连续、分叉的脊线网络。
	_ridge_main = _make_noise(7701, 0.00112, FastNoiseLite.TYPE_SIMPLEX_SMOOTH,
			FastNoiseLite.FRACTAL_NONE, 1, 0.5, 2.0)
	# 支脊/冲沟细节：幅度很小、频率适中的平滑噪声，只在脊线附近加权，不制造尖刺。
	_ridge_fine = _make_noise(7702, 0.0034, FastNoiseLite.TYPE_SIMPLEX_SMOOTH,
			FastNoiseLite.FRACTAL_FBM, 2, 0.45, 2.0)


func _make_noise(noise_seed: int, frequency: float, noise_type: int, fractal_type: int,
		octaves: int, gain: float, lacunarity: float) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = noise_seed
	noise.frequency = frequency
	noise.noise_type = noise_type as FastNoiseLite.NoiseType
	noise.fractal_type = fractal_type as FastNoiseLite.FractalType
	noise.fractal_octaves = octaves
	noise.fractal_gain = gain
	noise.fractal_lacunarity = lacunarity
	return noise


## 采样世界坐标 (x, z) 处的地表高度。湖面高度为 0，湖底为负值。
func sample_height(x: float, z: float) -> float:
	return _valley_height(x, z) + _mountain_height(x, z)


## 谷底、湖盆与湖岸。返回值可正可负。
func _valley_height(x: float, z: float) -> float:
	var d := _lake_signed_distance(x, z)

	# 离湖越远，谷底缓慢抬高；丘状起伏从近岸稍远处才逐渐增强，
	# 既保证近岸是平缓草甸，又让谷底有自然的缓丘与洼地（不会低于水面）。
	var rolling := _rolling.get_noise_2d(x, z) * 13.0
	var medium := _medium.get_noise_2d(x, z) * 4.0
	var micro := _small.get_noise_2d(x, z) * 1.2
	var distance_from_shore := maxf(d, 0.0)
	var land := 2.2 + _smoothstep(0.0, 130.0, distance_from_shore) * 8.5 \
			+ _smoothstep(130.0, 330.0, distance_from_shore) * 5.5
	var hill_mask := _smoothstep(25.0, 230.0, d)
	land += (rolling + medium) * hill_mask
	land += micro * _smoothstep(0.0, 55.0, d)

	# 湖盆：d < 0 为湖内，向湖心平滑下切形成锅底。
	var basin := -BASIN_DEPTH * _smoothstep(20.0, -55.0, d)
	return land + basin


## 湖岸轮廓的有符号距离（米）：负值在湖内，正值在湖外。
## 用四个圆做平滑并集（平滑最小值），再叠加低频域扭曲，得到有湖湾与半岛的自然轮廓。
func _lake_signed_distance(x: float, z: float) -> float:
	var wx := _lake_warp.get_noise_2d(x, z) * 38.0
	var wz := _lake_warp.get_noise_2d(x + 173.0, z + 91.0) * 38.0
	var lx := x + wx
	var lz := z + wz

	var d := Vector2(lx + 12.0, lz - 30.0).length() - 196.0      # 主湖盆
	d = _smooth_min(d, Vector2(lx + 186.0, lz - 126.0).length() - 104.0, 44.0)  # 西侧湖湾
	d = _smooth_min(d, Vector2(lx - 162.0, lz - 148.0).length() - 118.0, 44.0)  # 东侧湖湾
	d = _smooth_min(d, Vector2(lx - 15.0, lz + 138.0).length() - 88.0, 38.0)    # 北侧湖湾
	return d


## 环绕山谷的群山。r 为归一化椭圆半径（东西略宽）。
## 结构：宽缓山脚（foot）× 方位调制（北高南低）× 大尺度隆起（uplift）× 山体（massif）× 脊线场。
##
## 算法说明（为什么不是 ridged multifractal 直接当高度）：
##   旧实现用 5 个八度的 ridged 分形 × pow(ridge, 1.35)，每个八度的 |n| 折叠在峰顶叠加一层尖角，
##   再乘指数放大峰顶对比，结果是一排针状尖刺（山尖又细又高、互不相连）。
##   现在的做法参考主流程地形生成（分层噪声 + 地形剖面控制）：
##   1) massif：3 个八度的平滑 fBm（约 1 km 尺度）给出浑圆的大山体；
##   2) 脊线场：单八度平滑 simplex 做 1 - |n| 折叠，n ≈ 0 的等值线成为连续、分叉的脊线网络，
##      经低频域扭曲后形成有主脊、支脊、鞍部的山系；
##   3) 脊线剖面用 pow(ridge, 0.72) 把峰顶“摊宽”（幂次 < 1：顶部变缓、鞍部变陡），
##      再经 smoothstep 饱和，得到圆顶/金字塔式的山峰而不是针尖；
##   4) 支脊/冲沟（二级 |n| 折叠）与表面起伏只在脊线附近加权、幅度受限，不产生新的尖刺。
##   高度与水平尺度保持约 0.5–0.8 的纵横比（300–450 m 高的山体底座宽 500–900 m）。
func _mountain_height(x: float, z: float) -> float:
	var rx := x * 0.80
	var rz := z + 10.0
	var r := sqrt(rx * rx + rz * rz)
	if r <= 430.0:
		return 0.0

	var dirx := rx / r
	var dirz := rz / r
	var theta := atan2(dirz, dirx)

	# 方位调制：北侧主峰更高，南侧（起始观察位）压低，留出俯瞰山谷的缺口。
	var angular := 1.0 + 0.10 * sin(theta * 2.0 - 0.6) \
			+ 0.08 * sin(theta * 3.0 + 1.1) + 0.05 * sin(theta * 5.0 - 2.0)
	var north_boost := 1.0 + 0.30 * _smoothstep(-0.35, 0.75, -dirz)
	var south_calm := 1.0 - 0.50 * _smoothstep(0.10, 0.90, dirz)
	var sector := angular * north_boost * south_calm

	# 温和的域扭曲：让山脊与山体弯曲错位，但不过分扭曲成密集的竖向沟槽。
	var warp_x := _ridge_warp.get_noise_2d(x, z) \
			+ 0.25 * _ridge_warp.get_noise_2d(x * 2.2 + 37.0, z * 2.2 - 19.0)
	var warp_z := _ridge_warp.get_noise_2d(x + 211.0, z - 67.0) \
			+ 0.25 * _ridge_warp.get_noise_2d(x * 2.2 - 53.0, z * 2.2 + 29.0)
	var qx := x + warp_x * 74.0
	var qz := z + warp_z * 74.0

	var uplift := clampf(_upland.get_noise_2d(x * 0.9 + 140.0, z * 0.9 - 70.0) * 0.5 + 0.5, 0.0, 1.0)
	var uplift_tall := _smoothstep(0.28, 0.78, uplift)

	# 1) 山体：大尺度、圆润的“一座座山”。
	var massif_n := clampf(_massif.get_noise_2d(qx, qz) * 0.5 + 0.5, 0.0, 1.0)
	var massif := _smoothstep(0.10, 0.86, massif_n)

	# 2) 脊线场：单八度场折叠，n≈0 的走向成脊；pow<1 把脊顶摊宽成圆顶/金字塔形。
	var ridge_fold := 1.0 - absf(_ridge_main.get_noise_2d(qx, qz))
	var ridge := _smoothstep(0.30, 1.0, pow(clampf(ridge_fold, 0.0, 1.0), 0.72))

	# 3) 支脊 / 冲沟：二级折叠（约 300 m 波长），在主峰与脊线附近出现岩肋与沟槽，
	#    幅度与波长之比控制在 ~0.1–0.2（斜率约 10°–25°），只增加“山味”，不制造尖刺。
	var spur_fold := 1.0 - absf(_ridge_fine.get_noise_2d(qx * 0.92 + 31.0, qz * 0.92 - 17.0))
	var spur := pow(clampf(spur_fold, 0.0, 1.0), 0.85)
	var steep_bias := 0.30 + 0.70 * ridge

	# 4) 细肋（约 150 m 波长）：很小的幅度，给雪面/岩面一点骨架起伏。
	var rib_fold := 1.0 - absf(_ridge_fine.get_noise_2d(qx * 1.85 - 71.0, qz * 1.85 + 43.0))
	var rib := rib_fold * rib_fold

	# 5) 圆润的表面起伏（非 ridged）。
	var swell := _massif.get_noise_2d(x * 1.9 - 53.0, z * 1.9 + 29.0)

	# 宽山脚：约从 r=430 开始抬升，到 r≈1080 达到主体高度（比旧版更缓，山脚更像山）。
	var foot := _smoothstep(430.0, 1080.0, r)
	var massif_h := 46.0 + 168.0 * massif * (0.52 + 0.48 * uplift_tall)
	var ridge_h := (34.0 + 140.0 * uplift_tall) * ridge
	# 支脊幅度随海拔/脊线加权：低处平缓，主峰与山脊两侧才有 20–60 m 的岩肋沟槽。
	var spur_h := (18.0 + 46.0 * uplift_tall) * spur * steep_bias
	var rib_h := (3.0 + 13.0 * uplift_tall) * rib * steep_bias
	var swell_h := 10.0 * swell * ridge
	var peaks := maxf(massif_h + ridge_h + spur_h + rib_h + swell_h, 4.0)
	var massif_total := foot * sector * peaks
	# 地图外缘略微抬起，避免远处出现洼口露出世界边界。
	massif_total += _smoothstep(980.0, 1400.0, r) * 36.0 * sector
	return maxf(massif_total, 0.0)


## 生成地形网格。返回：mesh、heights、resolution、cell_size、min_height、max_height、build_ms。
func build_mesh(resolution: int = DEFAULT_RESOLUTION) -> Dictionary:
	var started_ms := Time.get_ticks_msec()
	var n := maxi(resolution, 2)
	var step := (MAP_HALF_SIZE * 2.0) / float(n - 1)

	# 1) 采样高度场
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	var min_height := INF
	var max_height := -INF
	for j in n:
		var z := -MAP_HALF_SIZE + float(j) * step
		var row := j * n
		for i in n:
			var x := -MAP_HALF_SIZE + float(i) * step
			var h := sample_height(x, z)
			heights[row + i] = h
			min_height = minf(min_height, h)
			max_height = maxf(max_height, h)

	# 2) 顶点与法线（中心差分，边缘退化为单侧差分）
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	vertices.resize(n * n)
	normals.resize(n * n)
	for j in n:
		var z := -MAP_HALF_SIZE + float(j) * step
		for i in n:
			var idx := j * n + i
			vertices[idx] = Vector3(-MAP_HALF_SIZE + float(i) * step, heights[idx], z)

			var left: float = heights[idx - 1] if i > 0 else heights[idx]
			var right: float = heights[idx + 1] if i < n - 1 else heights[idx]
			var up: float = heights[idx - n] if j > 0 else heights[idx]
			var down: float = heights[idx + n] if j < n - 1 else heights[idx]
			var dx := (right - left) / (step * (2.0 if (i > 0 and i < n - 1) else 1.0))
			var dz := (down - up) / (step * (2.0 if (j > 0 and j < n - 1) else 1.0))
			normals[idx] = Vector3(-dx, 1.0, -dz).normalized()

	# 3) 索引：Godot 以顺时针为正面。从上方俯视时 (a, b, c) 与 (b, d, c) 为顺时针，
	#    因此正面朝上（与 +Y 法线一致）。
	var indices := PackedInt32Array()
	indices.resize((n - 1) * (n - 1) * 6)
	var k := 0
	for j in n - 1:
		for i in n - 1:
			var a := j * n + i       # (i, j)
			var b := a + 1           # (i+1, j)
			var c := a + n           # (i, j+1)
			var d := c + 1           # (i+1, j+1)
			indices[k] = a
			indices[k + 1] = b
			indices[k + 2] = c
			indices[k + 3] = b
			indices[k + 4] = d
			indices[k + 5] = c
			k += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	return {
		"mesh": mesh,
		"heights": heights,
		"resolution": n,
		"cell_size": step,
		"min_height": min_height,
		"max_height": max_height,
		"build_ms": Time.get_ticks_msec() - started_ms,
	}


## 三次 Hermite 平滑插值，允许 edge0 > edge1（用于反向过渡）。
static func _smoothstep(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / (edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## 多项式平滑最小值：k 越大，连接处越圆润。
static func _smooth_min(a: float, b: float, k: float) -> float:
	var h := clampf(0.5 + 0.5 * (b - a) / k, 0.0, 1.0)
	return lerpf(b, a, h) - k * h * (1.0 - h)
