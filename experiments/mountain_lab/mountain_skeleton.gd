extends RefCounted
## 独立实验（Issue #3 第一阶段原型）：显式山脊骨架 + 连续高度场。
##
## 本文件不修改正式 TerrainGenerator，仅供 experiments/mountain_lab/ 下的
## 离线诊断、度量与预览脚本调用；正式替换要等审查通过后另开阶段。
##
## 坐标与正式地形一致：+X 东、+Z 南（北 = -Z），单位米，湖面 y = 0，地图 ±1400 m。
## 固定种子、无随机数，结果完全可复现。
##
## 骨架思想：
##   1) 少量控制点折线（Catmull-Rom 平滑）描述主脊（M1）、侧翼山脉（M2/M3）、
##      前山支脉（SP）与后山支脉（NB）；每个控制点带 [x, z, 脊顶高度, 山脚半宽]。
##   2) 每条脊线内部取采样点贡献的最大值（沿脊方向连续），脊线之间用对数求和指数
##      （log-sum-exp）软最大值合并：单条脊线时结果严格等于自身，两条脊线相接处
##      平滑过渡（无接缝、无叠加鼓包）。
##   3) 单条脊线贡献 h(d) = H * (1 - (d/W)^A)^B（d < W），u = d/W：
##      脊顶圆润（u→0 斜率为 0）、山腰最陡、山脚切向归零（u→1 斜率为 0），
##      不是圆锥也不是尖刺；H 与 W 由控制点给出，所以不同山段高度、宽度、坡度不同。
##   4) 峰顶/鞍部高度直接写在主脊控制点上 → 主脊上自然出现主峰、次峰与鞍部；
##      支脉从主脊分叉点出发、沿程降低、端部收窄，与主脊共用同一高度场，
##      分叉处高度连续。
##   5) 山脚轮廓由各脊线 W 决定，不是统一半径的圆环 → 山体随山脉走向进退；
##      相邻脊线之间没有脊线贡献，只剩谷底基准面 → 谷地自然出现在山脊之间。
##   6) 谷底基准面：离岸 45 m 内与正式地形完全相同；湖盆内侧按 6.5% 坡降朝湖倾斜，
##      主分水岭外侧按 4% 朝图边下降；缓丘/微起伏噪声压低到坡降以下 → 谷底与平地都不
##      形成封闭洼地，汇水沿谷地连续流向湖盆（外侧流向图边）。
##   7) 细节层（平滑起伏 + 微弱岩肋）按山体高度加权，幅度远小于主脊落差，
##      不改变骨架轮廓。

const MAP_HALF := 1400.0
const CELL := 80.0                 # 加速网格桶边长（米）
const SUBDIV := 18                 # 每段 Catmull-Rom 的采样数（约 13–20 m 一点）
const PROFILE_A := 1.45            # 横剖面 u^A：决定脊顶圆润程度（越大脊顶越平、岩台越宽）
const PROFILE_B := 1.70            # 横剖面 (...)^B：>1 使山脚切向归零
const SMAX_K := 12.0               # 脊线之间的软最大值过渡尺度（米）：两条脊重叠处最多抬高 K*ln2
const PROFILE_LUT_SIZE := 256      # 横剖面查表分辨率（线性插值；与 pow 直接计算差 < 1e-4 高度比例）
const SHORE_END := 45.0            # 离岸 45 m 内谷底与正式地形逐项相同（湖岸线/近岸不变）
const BANK_END := 53.0             # 45→53 m 间基准面抬升 BANK_HEIGHT（岸坎），压过噪声落差、防止近岸倒坡
const BANK_HEIGHT := 1.6           # 岸坎高度（米）
const GRADE_SLOPE := 0.065         # 湖盆内侧谷地/冲积扇总体坡降（朝湖 6.5%）
const CALM_END := 110.0            # 离岸 45→110 m 起伏幅度由 1 倍平滑降到草甸幅度
const CALM_PLAIN := 0.08           # 平地（湖盆内侧）保留的缓丘幅度系数（rolling 13 m → ≈1.0 m）
const CALM_VALLEY := 0.03          # 山体投影/谷底内保留的缓丘幅度系数
const MICRO_END := 60.0            # 离岸 45→60 m 微起伏幅度由 1 倍降到 MICRO_FAR
const MICRO_FAR := 0.10            # 微起伏（50 m 波长）在谷底/平地的保留系数
const OUTER_SLOPE := 0.040         # 主分水岭外侧基准面沿半径向外下降的坡度上限
const OUTER_NOISE := 0.04          # 主分水岭外侧缓丘幅度系数（远小于外侧坡降）
const OUTER_MIN_SLOPE := 0.012     # 外侧坡降下限
const OUTER_FLOOR := 3.0           # 外侧基准面在图边处的最低高度（米，高于湖面，避免图边被水淹）
const VALLEY_DETAIL_START := 0.45  # 次强脊线/最强脊线之比超过该值（谷底/脊线交汇）→ 开始压低细节层
const VALLEY_DETAIL_END := 0.75
const DIV_BINS := 360              # 主分水岭极坐标表：1° 一档

# ---------------------------------------------------------------------------
# 骨架控制点数据（俯视坐标 x, z；高度与半宽单位米）
#   "kind": main = 主脊/侧翼山脉；spur = 支脉（前山/后山）；secondary = 侧翼低山
# 每条脊线的控制点按顺序给出，[x, z, 脊顶高度 H, 山脚半宽 W]。
# 同一个坐标出现在两条脊线里表示支脉从主脊上分叉（高度取较高者并经软最大值融合）。
# ---------------------------------------------------------------------------
const RIDGES := [
	{
		"name": "M1", "kind": "main", "pts": [
			[-1330.0, 300.0, 30.0, 170.0],
			[-1120.0, 20.0, 190.0, 250.0],
			[-940.0, -220.0, 400.0, 310.0],      # P5 西肩峰
			[-760.0, -350.0, 320.0, 295.0],      # S4 西鞍部
			[-560.0, -470.0, 490.0, 335.0],      # P2 次峰
			[-380.0, -565.0, 380.0, 320.0],      # S2 鞍部
			[-140.0, -650.0, 585.0, 355.0],      # P1 主峰（半宽受北侧湖湾净空约束）
			[90.0, -700.0, 430.0, 345.0],        # S1 主鞍部
			[330.0, -645.0, 510.0, 355.0],       # P3 次峰
			[580.0, -540.0, 390.0, 325.0],       # S3 鞍部
			[800.0, -380.0, 440.0, 315.0],       # P4 次峰
			[975.0, -170.0, 240.0, 260.0],
			[1180.0, 80.0, 40.0, 180.0],
		],
	},
	{
		"name": "M2", "kind": "main", "pts": [
			[-1330.0, -40.0, 30.0, 170.0],
			[-1180.0, 200.0, 170.0, 225.0],
			[-1030.0, 420.0, 300.0, 250.0],      # P6 西南峰
			[-850.0, 600.0, 180.0, 225.0],
			[-720.0, 800.0, 50.0, 180.0],
		],
	},
	{
		"name": "M3", "kind": "main", "pts": [
			[1330.0, -240.0, 35.0, 175.0],
			[1150.0, 10.0, 175.0, 225.0],
			[1055.0, 250.0, 310.0, 255.0],       # P7 东南峰
			[915.0, 470.0, 185.0, 225.0],
			[800.0, 660.0, 50.0, 180.0],
		],
	},
	{
		"name": "SP1", "kind": "spur", "pts": [
			[-940.0, -220.0, 395.0, 285.0],
			[-950.0, -20.0, 280.0, 230.0],
			[-905.0, 190.0, 155.0, 185.0],
			[-850.0, 360.0, 55.0, 145.0],
		],
	},
	{
		"name": "SP2", "kind": "spur", "pts": [
			[-560.0, -470.0, 470.0, 285.0],
			[-600.0, -230.0, 310.0, 240.0],
			[-560.0, 0.0, 175.0, 175.0],
			[-500.0, 190.0, 65.0, 145.0],
		],
	},
	{
		"name": "SP3", "kind": "spur", "pts": [
			[-140.0, -650.0, 555.0, 305.0],
			[-170.0, -535.0, 390.0, 245.0],
			[-165.0, -495.0, 265.0, 190.0],
			[-155.0, -455.0, 150.0, 150.0],
		],
	},
	{
		"name": "SP4", "kind": "spur", "pts": [
			[330.0, -645.0, 495.0, 300.0],
			[360.0, -500.0, 340.0, 240.0],
			[350.0, -370.0, 215.0, 185.0],
			[335.0, -265.0, 110.0, 150.0],
		],
	},
	{
		"name": "SP5", "kind": "spur", "pts": [
			[800.0, -380.0, 425.0, 285.0],
			[800.0, -210.0, 290.0, 230.0],
			[760.0, -20.0, 165.0, 185.0],
			[700.0, 150.0, 75.0, 145.0],
		],
	},
	{
		"name": "NB1", "kind": "spur", "pts": [
			[-560.0, -470.0, 455.0, 265.0],
			[-530.0, -700.0, 280.0, 220.0],
			[-440.0, -880.0, 115.0, 175.0],
			[-360.0, -1020.0, 40.0, 145.0],
		],
	},
	{
		"name": "NB2", "kind": "spur", "pts": [
			[90.0, -700.0, 405.0, 275.0],
			[60.0, -920.0, 260.0, 220.0],
			[30.0, -1090.0, 115.0, 170.0],
			[10.0, -1210.0, 40.0, 145.0],
		],
	},
	{
		"name": "NB3", "kind": "spur", "pts": [
			[580.0, -540.0, 370.0, 255.0],
			[610.0, -760.0, 240.0, 215.0],
			[560.0, -950.0, 110.0, 165.0],
			[500.0, -1080.0, 40.0, 145.0],
		],
	},
	{
		# 鞍部长出的二级支脉：从主鞍 S1 向南，把 V3 上游分成东西两条支谷
		"name": "SP3B", "kind": "subspur", "pts": [
			[90.0, -700.0, 430.0, 250.0],
			[80.0, -600.0, 300.0, 220.0],
			[72.0, -510.0, 190.0, 180.0],
			[66.0, -460.0, 110.0, 135.0],
		],
	},
	{
		# 鞍部长出的二级支脉：从主鞍 S3 向南，把 V4 上游分成东西两条支谷
		"name": "SP4B", "kind": "subspur", "pts": [
			[580.0, -540.0, 390.0, 250.0],
			[578.0, -460.0, 285.0, 215.0],
			[572.0, -390.0, 190.0, 180.0],
			[565.0, -330.0, 110.0, 140.0],
		],
	},
	{
		# 侧翼山脉 M2 的次级支脉：西南外坡上的低山脊
		"name": "W_IN", "kind": "secondary", "pts": [
			[-850.0, 600.0, 170.0, 205.0],
			[-740.0, 555.0, 115.0, 170.0],
			[-640.0, 470.0, 60.0, 130.0],
		],
	},
	{
		# 侧翼山脉 M3 的次级支脉：东南外坡上的低山脊
		"name": "E_IN", "kind": "secondary", "pts": [
			[915.0, 470.0, 180.0, 200.0],
			[840.0, 430.0, 115.0, 160.0],
			[760.0, 440.0, 60.0, 125.0],
		],
	},
]

# 主要谷地：只给“谷头种子点”（俯视坐标，位于主脊南/北坡、相邻两条脊线之间的低地起始处），
# 谷线本身由高度场汇流方向场追踪（terrain_metrics.trace_flow_path，沿 D8+5×5 前瞻的流向逐格前进）——
# 标注出来的谷线就是真实的汇水路径，不是手画的示意线。
# "expect": 期望出口 —— "lake" 应一路降到湖面（h<0），"border" 应流出图边。
# V3a/V3b 汇入 V3；V4a/V4b 汇入 V4（支谷层级）。
const VALLEYS := [
	{"name": "V1", "head": [-770.0, -300.0], "expect": "lake"},
	{"name": "V2", "head": [-390.0, -510.0], "expect": "lake"},
	{"name": "V3a", "head": [-35.0, -600.0], "expect": "lake"},
	{"name": "V3b", "head": [205.0, -605.0], "expect": "lake"},
	{"name": "V3", "head": [70.0, -440.0], "expect": "lake"},
	{"name": "V4a", "head": [460.0, -520.0], "expect": "lake"},
	{"name": "V4b", "head": [700.0, -410.0], "expect": "lake"},
	{"name": "V4", "head": [560.0, -360.0], "expect": "lake"},
	{"name": "V5", "head": [900.0, -200.0], "expect": "lake"},
	{"name": "NV1", "head": [-230.0, -780.0], "expect": "border"},
	{"name": "NV2", "head": [330.0, -780.0], "expect": "border"},
]

const PEAKS := [
	["P1", -140.0, -650.0], ["P2", -560.0, -470.0], ["P3", 330.0, -645.0],
	["P4", 800.0, -380.0], ["P5", -940.0, -220.0], ["P6", -1030.0, 420.0],
	["P7", 1055.0, 250.0],
]

const SADDLES := [
	["S1", 90.0, -700.0], ["S2", -380.0, -565.0], ["S3", 580.0, -540.0],
	["S4", -760.0, -350.0],
]

var _src: TerrainGenerator
var _detail_a: FastNoiseLite
var _detail_b: FastNoiseLite
var _crest: FastNoiseLite

var _sx := PackedFloat32Array()
var _sz := PackedFloat32Array()
var _sh := PackedFloat32Array()
var _sw := PackedFloat32Array()
var _sridge := PackedInt32Array()
var _ridge_ranges: Array = []      # [[start, count], ...] 与 RIDGES 对齐
var _n_ridges := 0
var _grid_n := 0
var _cells: Array = []             # 桶内脊线采样点索引
var _best := PackedFloat32Array()  # 每条脊线在本次采样点的最大贡献（复用，避免分配）
var _profile_lut := PackedFloat32Array()
var _div_r := PackedFloat32Array()   # 每条方位角上主分水岭（M1/M2/M3）的半径（1e9 = 该方向是南侧谷口，没有分水岭）
var _div_d := PackedFloat32Array()   # 该分水岭点离湖岸的距离 d（米）
var _div_slope := PackedFloat32Array()  # 该方位外侧基准面的下降坡度（保证到图边时高度 >= OUTER_FLOOR）
var _last_stats := {}


func _init(valley_source: TerrainGenerator) -> void:
	_src = valley_source
	_detail_a = _make_noise(9101, 0.0125, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, FastNoiseLite.FRACTAL_FBM, 2, 0.45, 2.0)
	_detail_b = _make_noise(9102, 0.0210, FastNoiseLite.TYPE_SIMPLEX, FastNoiseLite.FRACTAL_NONE, 1, 0.5, 2.0)
	_crest = _make_noise(9103, 0.0035, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, FastNoiseLite.FRACTAL_NONE, 1, 0.5, 2.0)
	_n_ridges = RIDGES.size()
	_best.resize(_n_ridges)
	# 横剖面查找表：profile(u) = (1 - u^A)^B, u = d/W ∈ [0, 1]
	_profile_lut.resize(PROFILE_LUT_SIZE + 1)
	for i in PROFILE_LUT_SIZE + 1:
		var u := float(i) / float(PROFILE_LUT_SIZE)
		_profile_lut[i] = pow(1.0 - pow(u, PROFILE_A), PROFILE_B)
	_build_samples()
	_build_buckets()
	_build_divide_table()


static func _make_noise(seed_value: int, freq: float, noise_type: int, fractal_type: int,
		octaves: int, gain: float, lacunarity: float) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = freq
	noise.noise_type = noise_type as FastNoiseLite.NoiseType
	noise.fractal_type = fractal_type as FastNoiseLite.FractalType
	noise.fractal_octaves = octaves
	noise.fractal_gain = gain
	noise.fractal_lacunarity = lacunarity
	return noise


static func _smoothstep(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / (edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _catmull(p0: Vector4, p1: Vector4, p2: Vector4, p3: Vector4, t: float) -> Vector4:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 \
			+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)


func _build_samples() -> void:
	_sx.clear()
	_sz.clear()
	_sh.clear()
	_sw.clear()
	_sridge.clear()
	_ridge_ranges.clear()
	for r_idx in RIDGES.size():
		var raw: Array = RIDGES[r_idx]["pts"]
		var m := raw.size()
		var cp: Array = []
		for k in m:
			var p: Array = raw[k]
			cp.append(Vector4(float(p[0]), float(p[1]), float(p[2]), float(p[3])))
		var start := _sx.size()
		for i in m - 1:
			var p0: Vector4 = cp[maxi(i - 1, 0)]
			var p1: Vector4 = cp[i]
			var p2: Vector4 = cp[i + 1]
			var p3: Vector4 = cp[mini(i + 2, m - 1)]
			for s in SUBDIV:
				var t := float(s) / float(SUBDIV)
				_push_sample(_catmull(p0, p1, p2, p3, t), r_idx)
		_push_sample(cp[m - 1], r_idx)
		_ridge_ranges.append([start, _sx.size() - start])


func _push_sample(v: Vector4, r_idx: int) -> void:
	_sx.append(v.x)
	_sz.append(v.y)
	_sh.append(maxf(v.z, 0.0))
	_sw.append(maxf(v.w, 30.0))
	_sridge.append(r_idx)


## 主分水岭极坐标表：沿 M1/M2/M3 的采样点统计每条 1° 方位线上“最先遇到”的分水岭半径
## （同一条射线有多个交点时取最小半径 —— 它才是湖盆一侧的分界）。
## 没有分水岭交点的方位（南侧谷口 40°..132°）记为 1e9：整条射线都属于湖盆内侧。
## 用途：湖盆内侧基准面朝湖下降（4.5%）；分水岭外侧基准面沿半径向外下降（2.8%），
## 外坡（含 NV1/NV2 后山谷地）沿路流向图边而不是在分水岭背面形成封闭洼地。
func _build_divide_table() -> void:
	_div_r.resize(DIV_BINS)
	_div_d.resize(DIV_BINS)
	_div_r.fill(1.0e9)
	_div_d.fill(0.0)
	for s in _sx.size():
		if ridge_kind(_sridge[s]) != "main":
			continue
		var sx := _sx[s]
		var sz := _sz[s]
		var r := sqrt(sx * sx + sz * sz)
		var theta := atan2(sz, sx)
		var bin := int(floor((theta + PI) / TAU * float(DIV_BINS))) % DIV_BINS
		if r < _div_r[bin]:
			_div_r[bin] = r
			_div_d[bin] = _src._lake_signed_distance(sx, sz)
	# 填补单档/双档空隙（相邻采样在 1° 档上偶尔漏档）；南侧谷口的大段空隙保持 1e9
	for pass_idx in 3:
		for bin in DIV_BINS:
			if _div_r[bin] < 1.0e8:
				continue
			var prev := (bin - 1 + DIV_BINS) % DIV_BINS
			var next := (bin + 1) % DIV_BINS
			var prev2 := (bin - 2 + DIV_BINS) % DIV_BINS
			var next2 := (bin + 2) % DIV_BINS
			if _div_r[prev] < 1.0e8 and _div_r[next] < 1.0e8:
				_div_r[bin] = 0.5 * (_div_r[prev] + _div_r[next])
				_div_d[bin] = 0.5 * (_div_d[prev] + _div_d[next])
			elif _div_r[prev] < 1.0e8 and _div_r[prev2] < 1.0e8 and _div_r[next] > 1.0e8 and _div_r[next2] > 1.0e8:
				# 位于两段“无分水岭”之间的小缝：按前值补
				_div_r[bin] = _div_r[prev]
				_div_d[bin] = _div_d[prev]
			elif _div_r[next] < 1.0e8 and _div_r[next2] < 1.0e8 and _div_r[prev] > 1.0e8 and _div_r[prev2] > 1.0e8:
				_div_r[bin] = _div_r[next]
				_div_d[bin] = _div_d[next]
	# 每条方位的外侧坡降：从分水岭处基准面线性降到图边处的 OUTER_FLOOR
	_div_slope.resize(DIV_BINS)
	_div_slope.fill(0.0)
	for bin in DIV_BINS:
		if _div_r[bin] > 1.0e8:
			continue
		var theta_c := -PI + (float(bin) + 0.5) / float(DIV_BINS) * TAU
		var c := maxf(absf(cos(theta_c)), absf(sin(theta_c)))
		var r_border := MAP_HALF / maxf(c, 1.0e-6)
		var span := maxf(r_border - _div_r[bin], 1.0)
		var base_div := _base_inside(_div_d[bin])
		_div_slope[bin] = clampf((base_div - OUTER_FLOOR) / span, OUTER_MIN_SLOPE, OUTER_SLOPE)


func _build_buckets() -> void:
	_grid_n = int(ceil(MAP_HALF * 2.0 / CELL))
	_cells.clear()
	_cells.resize(_grid_n * _grid_n)
	for c in _cells.size():
		_cells[c] = PackedInt32Array()
	for s in _sx.size():
		# 桶覆盖略大于山脚半径，保证任何落在贡献圆内的查询点都能命中该采样点
		var margin := _sw[s] + CELL * 0.25
		var cx0 := clampi(int(floor((_sx[s] - margin + MAP_HALF) / CELL)), 0, _grid_n - 1)
		var cx1 := clampi(int(floor((_sx[s] + margin + MAP_HALF) / CELL)), 0, _grid_n - 1)
		var cz0 := clampi(int(floor((_sz[s] - margin + MAP_HALF) / CELL)), 0, _grid_n - 1)
		var cz1 := clampi(int(floor((_sz[s] + margin + MAP_HALF) / CELL)), 0, _grid_n - 1)
		for cz in range(cz0, cz1 + 1):
			for cx in range(cx0, cx1 + 1):
				var lst: PackedInt32Array = _cells[cz * _grid_n + cx]
				lst.append(s)
				_cells[cz * _grid_n + cx] = lst


## 返回 Vector3(山体高度, valley_weight, detail_keep)：
## - valley_weight：是否处于脊线投影内（u<=1 时为 1，u>=1.15 时为 0），用于压低谷底缓丘噪声；
## - detail_keep：细节层权重 0..1。次强脊线贡献接近最强脊线（两脊之间的谷底 / 脊线交汇处）
##   时降到 0，避免细节起伏在谷底形成封闭洼地、截断汇水；单一脊线侧翼上为 1。
func _eval_mountain(x: float, z: float) -> Vector3:
	var cx := int(floor((x + MAP_HALF) / CELL))
	var cz := int(floor((z + MAP_HALF) / CELL))
	if cx < 0 or cz < 0 or cx >= _grid_n or cz >= _grid_n:
		return Vector3.ZERO
	var lst: PackedInt32Array = _cells[cz * _grid_n + cx]
	var lsize := lst.size()
	if lsize == 0:
		return Vector3.ZERO
	for r in _n_ridges:
		_best[r] = 0.0
	var min_t2 := 100.0
	for k in lsize:
		var s := lst[k]
		var dx := x - _sx[s]
		var dz := z - _sz[s]
		var w := _sw[s]
		var t2 := (dx * dx + dz * dz) / (w * w)
		if t2 < min_t2:
			min_t2 = t2
		if t2 >= 1.0:
			continue
		# 横剖面：圆润脊顶（u→0 斜率 0）→ 山腰最陡 → 山脚切向归零（u→1 斜率 0）
		var fu := sqrt(t2) * float(PROFILE_LUT_SIZE)
		var iu := int(fu)
		var prof := _profile_lut[iu] + (_profile_lut[iu + 1] - _profile_lut[iu]) * (fu - float(iu))
		var hs := _sh[s] * prof
		var rid := _sridge[s]
		if hs > _best[rid]:
			_best[rid] = hs
	var top := 0.0
	var second := 0.0
	for r in _n_ridges:
		var b := _best[r]
		if b > top:
			second = top
			top = b
		elif b > second:
			second = b
	var hm := 0.0
	if top > 0.0:
		if second <= 0.0:
			# 只有一条脊线贡献：严格等于该值
			hm = top
		else:
			# 多条脊线重叠：log-sum-exp 软最大值（单条脊线 > top-60 m 时才计入，误差 < 0.1 m）
			var acc := 0.0
			for r in _n_ridges:
				var b2 := _best[r]
				if b2 > top - 60.0:
					acc += exp((b2 - top) / SMAX_K)
			hm = top + log(acc) * SMAX_K
		# 沿脊线的高低起伏（约 ±6%），不改变峰/鞍位置
		hm *= 1.0 + 0.06 * _crest.get_noise_2d(x, z)
	var valley_weight := clampf((1.15 - sqrt(min_t2)) / 0.15, 0.0, 1.0)
	var detail_keep := 1.0
	if top > 0.0:
		detail_keep = 1.0 - _smoothstep(VALLEY_DETAIL_START, VALLEY_DETAIL_END, second / top)
	return Vector3(hm, valley_weight, detail_keep)


## 只取山体贡献（不含谷底基准面与细节）。
func mountain_at(x: float, z: float) -> float:
	return _eval_mountain(x, z).x


## 湖盆内侧基准面（离岸距离 d >= 0 的函数）：
## - d <= 45 m：与正式 TerrainGenerator._valley_height 的陆地部分逐项相同（湖面/湖底/湖岸线不变）；
## - 45→53 m：抬升 1.6 m 的岸坎（Slope 0.3），压过近岸噪声坡度，近岸不会出现倒坡洼地；
## - d > 53 m：按 6.5% 线性坡降朝湖倾斜（谷地/冲积扇总体下坡指向湖盆）。
func _base_inside(d: float) -> float:
	var dist := maxf(d, 0.0)
	return 2.2 + _smoothstep(0.0, 130.0, minf(dist, SHORE_END)) * 8.5 \
			+ BANK_HEIGHT * _smoothstep(SHORE_END, BANK_END, dist) \
			+ GRADE_SLOPE * maxf(dist - BANK_END, 0.0)


## 谷底基准面（“参考地面”，山体高度叠加在它上面）：
## - 湖区与近岸：见 _base_inside()，与正式地形在 d <= 45 m 内完全相同；
## - 主分水岭外侧（山后外坡、后山谷地、四角）：从分水岭处的基准面高度起按 4.0% 沿半径向外下降，
##   流向图边而不是在分水岭背面形成封闭洼地；
## - 起伏噪声从离岸 45 m 起由正式幅度降到 CALM_PLAIN（平地）/ CALM_VALLEY（谷底）/ OUTER_NOISE（外侧），
##   幅度都低于所在区域的基准坡降 → 谷底与平地都不形成封闭洼地，汇水沿谷地连续流向湖盆或图边。
func _valley_base(x: float, z: float, valley_weight: float) -> float:
	var d: float = _src._lake_signed_distance(x, z)
	var dist := maxf(d, 0.0)
	var base := _base_inside(dist)
	# 分水岭外侧：沿半径向外下降
	var theta := atan2(z, x)
	var bin := int(floor((theta + PI) / TAU * float(DIV_BINS))) % DIV_BINS
	var r := sqrt(x * x + z * z)
	var outer := r > _div_r[bin]
	if outer:
		base = _base_inside(_div_d[bin]) - _div_slope[bin] * (r - _div_r[bin])
	var calm_far := _smoothstep(SHORE_END, CALM_END, dist)
	var far_scale := OUTER_NOISE if outer else CALM_PLAIN
	var scale_tall := lerpf(1.0, far_scale, calm_far)
	var scale_valley := lerpf(1.0, CALM_VALLEY, calm_far)
	var scale := lerpf(scale_tall, minf(scale_tall, scale_valley), valley_weight)
	var hill_mask := _smoothstep(25.0, 230.0, d)
	var rolling: float = _src._rolling.get_noise_2d(x, z) * 13.0
	var medium: float = _src._medium.get_noise_2d(x, z) * 4.0
	var micro: float = _src._small.get_noise_2d(x, z) * 1.2
	var land := base + (rolling + medium) * hill_mask * scale
	var micro_valley := _smoothstep(SHORE_END, SHORE_END + 20.0, dist)
	land += micro * _smoothstep(0.0, 55.0, d) * lerpf(1.0, MICRO_FAR, _smoothstep(SHORE_END, MICRO_END, dist)) \
			* (1.0 - 0.6 * valley_weight * micro_valley)
	var basin: float = -float(_src.BASIN_DEPTH) * _smoothstep(20.0, -55.0, d)
	return land + basin


func _detail(x: float, z: float, hm: float, detail_keep: float) -> float:
	if hm <= 0.01 or detail_keep <= 0.001:
		return 0.0
	var mask := clampf(hm / 140.0, 0.0, 1.0) * detail_keep
	var swell := _detail_a.get_noise_2d(x, z) * 9.0
	var rib := 1.0 - absf(_detail_b.get_noise_2d(x, z))
	return (swell + rib * rib * 7.0) * mask


## 与正式 TerrainGenerator.sample_height(x, z) 同签名的高度采样。
func sample_height(x: float, z: float) -> float:
	var ev := _eval_mountain(x, z)
	return _valley_base(x, z, ev.y) + ev.x + _detail(x, z, ev.x, ev.z)


## 以 resolution×resolution 网格采样；返回与 build_mesh 对齐的 heights 与统计。
func sample_grid(resolution: int) -> Dictionary:
	var started := Time.get_ticks_msec()
	var n := maxi(resolution, 2)
	var step := (MAP_HALF * 2.0) / float(n - 1)
	var heights := PackedFloat32Array()
	heights.resize(n * n)
	var min_h := INF
	var max_h := -INF
	for j in n:
		var z := -MAP_HALF + float(j) * step
		var row := j * n
		for i in n:
			var x := -MAP_HALF + float(i) * step
			var h := sample_height(x, z)
			heights[row + i] = h
			min_h = minf(min_h, h)
			max_h = maxf(max_h, h)
	_last_stats = {"ms": Time.get_ticks_msec() - started, "min_h": min_h, "max_h": max_h}
	return {
		"heights": heights,
		"resolution": n,
		"cell_size": step,
		"min_height": min_h,
		"max_height": max_h,
		"sample_ms": _last_stats["ms"],
		"skeleton_samples": _sx.size(),
	}


# ---- 给标注/预览用的骨架几何 ----
func ridge_count() -> int:
	return RIDGES.size()


func ridge_name(idx: int) -> String:
	return String(RIDGES[idx]["name"])


func ridge_kind(idx: int) -> String:
	return String(RIDGES[idx]["kind"])


func ridge_polyline(idx: int) -> PackedVector2Array:
	var r: Array = _ridge_ranges[idx]
	var out := PackedVector2Array()
	for k in range(int(r[0]), int(r[0]) + int(r[1])):
		out.append(Vector2(_sx[k], _sz[k]))
	return out


func ridge_crest_heights(idx: int) -> PackedFloat32Array:
	var r: Array = _ridge_ranges[idx]
	var out := PackedFloat32Array()
	for k in range(int(r[0]), int(r[0]) + int(r[1])):
		out.append(_sh[k])
	return out
