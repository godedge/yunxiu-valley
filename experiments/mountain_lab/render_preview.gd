extends SceneTree
## Issue #3 第一阶段：山脉骨架离线预览工具（独立运行，不改动正式场景/材质/水体/天空/相机）。
##
## 运行（非 headless，需要 GPU）：
##   Godot_v4.8-stable_win64_console.exe --path . --script experiments/mountain_lab/render_preview.gd
##
## 输出目录：res://experiments/mountain_lab/preview/
##   heightmap.png            灰度高度图（黑 = 最低湖底，白 = 最高峰，线性映射）
##   hillshade.png            高程分带 + 西北光照晕渲（无标注底图）
##   contours.png             等高线图（等高距 25 m，100 m 加粗，带图例与高程色带）
##   overview_annotated.png   俯视标注图（主脊/支脉/二级支脉/侧翼低山/汇水追踪谷线/峰/鞍/湖岸/比例尺/指北针）
##   3d_01..06_*.jpg          6 个角度的 3D 预览（临时 SubViewport 场景，顶点色预览材质，非正式材质）
##
## 骨架高度全部来自 experiments/mountain_lab/mountain_skeleton.gd（固定种子，完全可复现）。
## 谷线不是手画的示意线：由 heightmap 的 D8+5×5 前瞻汇流方向场逐格追踪得到。

const SkeletonScript := preload("res://experiments/mountain_lab/mountain_skeleton.gd")
const SkeletonTerrain := preload("res://experiments/mountain_lab/skeleton_terrain.gd")
const TerrainMetrics := preload("res://experiments/mountain_lab/terrain_metrics.gd")

const OUT_DIR := "res://experiments/mountain_lab/preview"
const HALF := 1400.0
const MAP_RES := 768                # 2D 图采样分辨率（格距 3.65 m）
const ANNOT_SIZE := 1200            # 标注图/等高线图输出像素
const MESH_RES := 385               # 3D 预览与正式地形同分辨率（7.29 m）
const CONTOUR_STEP := 25.0
const SUN_TO := Vector3(-0.64, 0.58, 0.50)   # 指向太阳方向（与 main.gd sun_direction 一致）
const FONT_NAMES := [
	"Microsoft YaHei UI", "Microsoft YaHei", "PingFang SC",
	"Noto Sans CJK SC", "WenQuanYi Micro Hei", "SimHei", "sans-serif",
]

# 脊线标注文字与位置（俯视世界坐标 x, z）
const RIDGE_TEXT := {
	"M1": "M1 主脊（北）", "M2": "M2 西翼山", "M3": "M3 东翼山",
	"SP1": "SP1", "SP2": "SP2", "SP3": "SP3", "SP4": "SP4", "SP5": "SP5",
	"NB1": "NB1", "NB2": "NB2", "NB3": "NB3",
	"SP3B": "SP3B", "SP4B": "SP4B", "W_IN": "W_IN", "E_IN": "E_IN",
}
const RIDGE_LABEL_POS := {
	"M1": Vector2(-470.0, -800.0), "M2": Vector2(-1150.0, 600.0), "M3": Vector2(1190.0, 430.0),
	"SP1": Vector2(-1000.0, 240.0), "SP2": Vector2(-715.0, 110.0), "SP3": Vector2(-275.0, -545.0),
	"SP4": Vector2(445.0, -430.0), "SP5": Vector2(915.0, 0.0),
	"NB1": Vector2(-495.0, -920.0), "NB2": Vector2(135.0, -1040.0), "NB3": Vector2(690.0, -930.0),
	"SP3B": Vector2(155.0, -540.0), "SP4B": Vector2(495.0, -455.0),
	"W_IN": Vector2(-845.0, 520.0), "E_IN": Vector2(890.0, 520.0),
}

var _font_regular: SystemFont
var _font_bold: SystemFont
var _terrain = null
var _skel = null
var _grid := {}
var _heights := PackedFloat32Array()
var _n := 0
var _step := 0.0
var _min_h := 0.0
var _max_h := 0.0
var _flow := {}
var _ramp_h: Array = []
var _ramp_c: Array = []
var _relief_img: Image
var _valley_report: Array = []


func _initialize() -> void:
	_ramp_h = [0.0, 50.0, 130.0, 250.0, 350.0, 450.0, 520.0, 580.0]
	_ramp_c = [
		Color(0.62, 0.74, 0.46), Color(0.50, 0.67, 0.42), Color(0.44, 0.57, 0.35),
		Color(0.58, 0.60, 0.40), Color(0.68, 0.63, 0.54), Color(0.76, 0.73, 0.70),
		Color(0.88, 0.89, 0.90), Color(0.97, 0.98, 0.99),
	]
	_font_regular = _make_font(400)
	_font_bold = _make_font(700)
	call_deferred("_run")


func _make_font(weight: int) -> SystemFont:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(FONT_NAMES)
	font.font_weight = weight
	font.allow_system_fallback = true
	return font


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_terrain = SkeletonTerrain.new()
	_skel = _terrain.skeleton()

	_grid = _terrain.sample_grid(MAP_RES)
	_heights = _grid["heights"]
	_n = _grid["resolution"]
	_step = _grid["cell_size"]
	_min_h = _grid["min_height"]
	_max_h = _grid["max_height"]
	print("[preview] heightfield %dx%d step=%.4f m range %.2f..%.2f m sample=%d ms"
			% [_n, _n, _step, _min_h, _max_h, _grid["sample_ms"]])

	var t_flow := Time.get_ticks_msec()
	# 谷线追踪使用与正式网格一致的 385×385 高度场（7.29 m 格距），与 run_lab.gd 的汇流验收同口径；
	# 768 栅格仅用于 2D 图底图（3.65 m 格距下 5×5 前瞻覆盖距离减半，细节层会重新露出小洼地，见 README 局限说明）。
	var flow_grid: Dictionary = _terrain.sample_grid(MESH_RES)
	var flow_h: PackedFloat32Array = flow_grid["heights"]
	_flow = TerrainMetrics.d8_flow(flow_h, MESH_RES, float(flow_grid["cell_size"]), 0.0, 2)
	print("[preview] d8_flow(385x385, lookahead=2) %d ms" % (Time.get_ticks_msec() - t_flow))

	_make_raster_maps()
	await _make_contour_canvas()
	await _make_overview_canvas()
	await _render_3d()

	var manifest := {
		"generator": "experiments/mountain_lab/render_preview.gd",
		"seed": "固定（mountain_skeleton.gd 常量 + FastNoiseLite 固定种子）",
		"map_res": _n, "map_cell_m": _step, "min_height_m": _min_h, "max_height_m": _max_h,
		"skeleton_samples": _grid["skeleton_samples"],
		"mesh_res": MESH_RES, "mesh_cell_m": (HALF * 2.0) / float(MESH_RES - 1),
		"flow_res": MESH_RES, "flow_cell_m": float(flow_grid["cell_size"]),
		"valleys": _valley_report,
		"images": ["heightmap.png", "hillshade.png", "contours.png", "overview_annotated.png",
				"3d_01_game_start_view.jpg", "3d_02_south_high_oblique.jpg", "3d_03_southwest_ridge.jpg",
				"3d_04_east_flank.jpg", "3d_05_north_backside.jpg", "3d_06_topdown_oblique.jpg"],
		"total_ms": Time.get_ticks_msec() - t0,
	}
	var f := FileAccess.open(ProjectSettings.globalize_path(OUT_DIR + "/preview_manifest.json"), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(manifest, "  "))
		f.close()
	print("[preview] done in %d ms -> %s" % [Time.get_ticks_msec() - t0, ProjectSettings.globalize_path(OUT_DIR)])
	quit(0)


# ---------------------------------------------------------------------------
# 颜色工具
# ---------------------------------------------------------------------------

func _hypsometric(h: float) -> Color:
	if h <= float(_ramp_h[0]):
		return _ramp_c[0]
	var last: int = _ramp_h.size() - 1
	if h >= float(_ramp_h[last]):
		return _ramp_c[last]
	for k in range(1, _ramp_h.size()):
		if h <= float(_ramp_h[k]):
			var t := (h - float(_ramp_h[k - 1])) / (float(_ramp_h[k]) - float(_ramp_h[k - 1]))
			return (_ramp_c[k - 1] as Color).lerp(_ramp_c[k] as Color, t)
	return _ramp_c[last]


func _water_color(h: float) -> Color:
	var t := clampf(1.0 + h / 28.0, 0.0, 1.0)
	return Color(0.09, 0.21, 0.36).lerp(Color(0.28, 0.52, 0.68), pow(t, 1.6))


func _relief_color(h: float, nx: float, ny: float, nz: float, pastel: float) -> Color:
	if h < 0.0:
		return _water_color(h)
	var c := _hypsometric(h)
	var ndl := clampf(nx * SUN_TO.x + ny * SUN_TO.y + nz * SUN_TO.z, 0.0, 1.0)
	var b := 0.46 + 0.74 * ndl
	c = Color(minf(c.r * b, 1.0), minf(c.g * b, 1.0), minf(c.b * b, 1.0))
	if pastel > 0.0:
		c = c.lerp(Color(0.93, 0.94, 0.92), pastel)
	return c


func _w2p(x: float, z: float, size_px: float) -> Vector2:
	return Vector2((x + HALF) / (2.0 * HALF) * size_px, (z + HALF) / (2.0 * HALF) * size_px)


# ---------------------------------------------------------------------------
# 栅格图：高度图 / 晕渲图 / 等高线底图
# ---------------------------------------------------------------------------

func _make_raster_maps() -> void:
	var t0 := Time.get_ticks_msec()
	var n := _n
	var step := _step
	var gray_img := Image.create_empty(n, n, false, Image.FORMAT_RGB8)
	var relief_img := Image.create_empty(n, n, false, Image.FORMAT_RGB8)
	_relief_img = Image.create_empty(n, n, false, Image.FORMAT_RGB8)
	var span := maxf(_max_h - _min_h, 1.0)

	# 高度图 + 晕渲图
	for j in n:
		var row := j * n
		var jm := maxi(j - 1, 0)
		var jp := mini(j + 1, n - 1)
		var inv_z := step * (2.0 if (j > 0 and j < n - 1) else 1.0)
		for i in n:
			var idx := row + i
			var h := _heights[idx]
			var g := (h - _min_h) / span
			gray_img.set_pixel(i, j, Color(g, g, g))

			var im := maxi(i - 1, 0)
			var ip := mini(i + 1, n - 1)
			var inv_x := step * (2.0 if (i > 0 and i < n - 1) else 1.0)
			var dx := (_heights[row + ip] - _heights[row + im]) / inv_x
			var dz := (_heights[jp * n + i] - _heights[jm * n + i]) / inv_z
			var inv_len := 1.0 / sqrt(dx * dx + 1.0 + dz * dz)
			var nx := -dx * inv_len
			var ny := inv_len
			var nz := -dz * inv_len
			relief_img.set_pixel(i, j, _relief_color(h, nx, ny, nz, 0.0))
			_relief_img.set_pixel(i, j, _relief_color(h, nx, ny, nz, 0.22))

	_save_image(gray_img, "heightmap.png")
	_save_image(relief_img, "hillshade.png")
	print("[preview] raster maps (heightmap/hillshade) %d ms" % (Time.get_ticks_msec() - t0))


func _make_contour_image() -> Image:
	var n := _n
	var step := _step
	var img := Image.create_empty(n, n, false, Image.FORMAT_RGB8)
	# 等高线级别与边界标记（0 无，1 首曲线 25 m，2 计曲线 100 m）
	var levels := PackedInt32Array()
	levels.resize(n * n)
	for idx in n * n:
		levels[idx] = int(floor(_heights[idx] / CONTOUR_STEP))
	var edge := PackedByteArray()
	edge.resize(n * n)
	edge.fill(0)
	for j in n:
		var row := j * n
		for i in n:
			var idx := row + i
			var lv := levels[idx]
			if i < n - 1 and levels[idx + 1] != lv:
				var hi := maxi(lv, levels[idx + 1])
				var m := 2 if (hi % 4 == 0) else 1
				if m > edge[idx + 1]:
					edge[idx + 1] = m
			if j < n - 1 and levels[idx + n] != lv:
				var hi2 := maxi(lv, levels[idx + n])
				var m2 := 2 if (hi2 % 4 == 0) else 1
				if m2 > edge[idx + n]:
					edge[idx + n] = m2
	# 计曲线加粗：向右扩 1 像素
	for j in n:
		var row := j * n
		for i in n - 1:
			var idx := row + i
			if edge[idx] == 2 and edge[idx + 1] == 0:
				edge[idx + 1] = 3
	# 着色
	for j in n:
		var row := j * n
		var jm := maxi(j - 1, 0)
		var jp := mini(j + 1, n - 1)
		var inv_z := step * (2.0 if (j > 0 and j < n - 1) else 1.0)
		for i in n:
			var idx := row + i
			var h := _heights[idx]
			var im := maxi(i - 1, 0)
			var ip := mini(i + 1, n - 1)
			var inv_x := step * (2.0 if (i > 0 and i < n - 1) else 1.0)
			var dx := (_heights[row + ip] - _heights[row + im]) / inv_x
			var dz := (_heights[jp * n + i] - _heights[jm * n + i]) / inv_z
			var inv_len := 1.0 / sqrt(dx * dx + 1.0 + dz * dz)
			var shade := clampf(-dx * inv_len * SUN_TO.x + inv_len * SUN_TO.y - dz * inv_len * SUN_TO.z, 0.0, 1.0)
			var c := _hypsometric(h)
			c = c.lerp(Color(1.0, 1.0, 1.0), 0.34)
			if h >= 0.0:
				var b := 0.74 + 0.34 * shade
				c = Color(minf(c.r * b, 1.0), minf(c.g * b, 1.0), minf(c.b * b, 1.0))
				var e := edge[idx]
				if e == 2 or e == 3:
					c = Color(0.13, 0.11, 0.09)
				elif e == 1:
					c = c.lerp(Color(0.24, 0.21, 0.17), 0.72)
			else:
				c = _water_color(h).lerp(Color(0.55, 0.72, 0.84), 0.35)
			img.set_pixel(i, j, c)
	return img


# ---------------------------------------------------------------------------
# 等高线图（带标题 / 高程色带 / 比例尺）
# ---------------------------------------------------------------------------

func _make_contour_canvas() -> void:
	var t0 := Time.get_ticks_msec()
	var ci := _make_contour_image()
	var cv := MapCanvas.new()
	cv.size_px = ANNOT_SIZE
	cv.font_regular = _font_regular
	cv.font_bold = _font_bold
	cv.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	cv.base_tex = ImageTexture.create_from_image(ci)
	_add_overview_frame(cv, ci)

	# 标题
	cv.rects.append({"rect": Rect2(26, 22, 760, 92), "color": Color(0.06, 0.08, 0.10, 0.80), "radius": 12})
	cv.labels.append({"pos": Vector2(44, 32), "text": "等高线图 · 等高距 25 m（加粗 100 m）",
			"size": 30, "color": Color(1, 1, 1), "bold": true, "outline": false})
	cv.labels.append({"pos": Vector2(44, 74),
			"text": "云岫谷山脉骨架原型 · 俯视采样 %d×%d（格距 %.2f m）· 高程 %.1f .. %.1f m · 固定种子可复现"
			% [_n, _n, _step, _min_h, _max_h],
			"size": 16, "color": Color(0.86, 0.90, 0.94), "bold": false, "outline": false})

	# 高程色带（右下）
	var bar := Rect2(ANNOT_SIZE - 300, ANNOT_SIZE - 108, 274, 82)
	cv.rects.append({"rect": bar, "color": Color(0.06, 0.08, 0.10, 0.80), "radius": 10})
	cv.labels.append({"pos": Vector2(bar.position.x + 14, bar.position.y + 8), "text": "高程（m）",
			"size": 14, "color": Color(0.9, 0.93, 0.96), "bold": true, "outline": false})
	var gx0 := bar.position.x + 44.0
	var gx1 := bar.position.x + bar.size.x - 16.0
	var gy := bar.position.y + 38.0
	var grad := Image.create_empty(128, 1, false, Image.FORMAT_RGB8)
	for k in 128:
		var hv := float(k) / 127.0 * 600.0
		grad.set_pixel(k, 0, _hypsometric(hv))
	var grad_tex := ImageTexture.create_from_image(grad)
	cv.tex_rects.append({"rect": Rect2(gx0, gy, gx1 - gx0, 14), "tex": grad_tex})
	cv.labels.append({"pos": Vector2(gx0, gy + 18), "text": "0", "size": 12, "color": Color(0.9, 0.93, 0.96), "align": 1, "outline": false})
	cv.labels.append({"pos": Vector2((gx0 + gx1) * 0.5, gy + 18), "text": "300", "size": 12, "color": Color(0.9, 0.93, 0.96), "align": 1, "outline": false})
	cv.labels.append({"pos": Vector2(gx1, gy + 18), "text": "600", "size": 12, "color": Color(0.9, 0.93, 0.96), "align": 1, "outline": false})

	await _render_canvas(cv, "contours.png")
	print("[preview] contours.png %d ms" % (Time.get_ticks_msec() - t0))


# ---------------------------------------------------------------------------
# 俯视标注图
# ---------------------------------------------------------------------------

func _make_overview_canvas() -> void:
	var t0 := Time.get_ticks_msec()
	var size_px := float(ANNOT_SIZE)
	var cv := MapCanvas.new()
	cv.size_px = ANNOT_SIZE
	cv.font_regular = _font_regular
	cv.font_bold = _font_bold
	cv.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	cv.base_tex = ImageTexture.create_from_image(_relief_img)

	# ---- 湖岸线（h = 0 等值线加亮）----
	for chain in _extract_zero_contour():
		cv.lines.append({"pts": chain, "color": Color(0.72, 0.90, 1.0, 0.95), "width": 2.4, "casing": false})

	# ---- 汇水追踪谷线 ----
	var lake_main := ["V1", "V2", "V3", "V4", "V5"]
	var lake_trib := ["V3a", "V3b", "V4a", "V4b"]
	for v in SkeletonScript.VALLEYS:
		var vname: String = String(v["name"])
		var head: Array = v["head"]
		var tr: Dictionary = TerrainMetrics.trace_flow_path(_flow, float(head[0]), float(head[1]))
		var pts_world: PackedVector2Array = TerrainMetrics.smooth_polyline(tr["pts"], 2)
		var pts_px := PackedVector2Array()
		for p in pts_world:
			pts_px.append(_w2p(p.x, p.y, size_px))
		var col := Color(0.36, 0.92, 1.0)
		var width := 5.0
		if vname in lake_trib:
			col = Color(0.62, 0.95, 1.0)
			width = 3.0
		elif String(v["expect"]) == "border":
			col = Color(0.35, 1.0, 0.72)
			width = 4.4
		cv.lines.append({"pts": pts_px, "color": col, "width": width, "casing": true})
		# 谷头种子点
		var hp := _w2p(float(head[0]), float(head[1]), size_px)
		cv.polys.append({"pts": _disc(hp, 4.5), "color": col})
		# 流向箭头：主谷 0.55 与 0.93 处，支谷 0.9 处
		var arrows_at := [0.93]
		if width >= 4.0:
			arrows_at = [0.52, 0.93]
		for frac in arrows_at:
			var ai := clampi(int(float(frac) * float(pts_px.size() - 1)), 6, pts_px.size() - 3)
			var dirp := (pts_px[ai + 2] - pts_px[ai - 2]).normalized()
			cv.arrows.append({"tip": pts_px[ai] + dirp * 5.0, "dir": dirp, "size": 15.0 if width >= 4.0 else 11.0, "color": col})
		# 谷名标注
		var li := int(pts_px.size() * (0.45 if width >= 4.0 else 0.55))
		var lp := pts_px[li]
		var ldir := (pts_px[mini(li + 2, pts_px.size() - 1)] - pts_px[maxi(li - 2, 0)]).normalized()
		var nrm := Vector2(-ldir.y, ldir.x)
		if nrm.y > 0.0:
			nrm = -nrm
		var tpos := lp + nrm * 20.0 + Vector2(-16.0, -12.0)
		cv.labels.append({"pos": tpos, "text": vname, "size": 17, "color": col, "bold": true, "outline": true, "outline_size": 5})
		_valley_report.append({
			"name": vname, "expect": v["expect"], "stop": tr["stop"], "cells": tr["cells"],
			"h_start": tr["h_start"], "h_end": tr["h_end"], "end_x": tr["end_x"], "end_z": tr["end_z"],
		})

	# ---- 脊线（山脊骨架）----
	var kind_style := {
		"main": {"color": Color(0.95, 0.27, 0.22), "width": 6.0},
		"spur": {"color": Color(1.0, 0.58, 0.16), "width": 4.0},
		"subspur": {"color": Color(1.0, 0.78, 0.30), "width": 2.8},
		"secondary": {"color": Color(0.80, 0.56, 0.98), "width": 3.4},
	}
	for ri in _skel.ridge_count():
		var rname: String = _skel.ridge_name(ri)
		var kind: String = _skel.ridge_kind(ri)
		var style: Dictionary = kind_style[kind]
		var rw: PackedVector2Array = _skel.ridge_polyline(ri)
		var rp := PackedVector2Array()
		for p in rw:
			rp.append(_w2p(p.x, p.y, size_px))
		cv.lines.append({"pts": rp, "color": style["color"], "width": style["width"], "casing": true})
		# 沿脊线每 1/6 处打一个小三角标出主脊顶点（峰/鞍已在下面单独标注）
		if kind == "main":
			for k in range(0, rp.size(), maxi(rp.size() / 14, 1)):
				cv.polys.append({"pts": _tri_up(rp[k], 3.6), "color": style["color"]})
		# 名称
		var pos_w: Vector2 = RIDGE_LABEL_POS.get(rname, Vector2(rw[int(rw.size() / 2)].x, rw[int(rw.size() / 2)].y))
		var pos_p := _w2p(pos_w.x, pos_w.y, size_px)
		var label_text: String = RIDGE_TEXT.get(rname, rname)
		var lsize := 20 if kind == "main" else 15
		cv.labels.append({"pos": pos_p + Vector2(-40.0, -12.0), "text": label_text, "size": lsize,
				"color": Color(1.0, 1.0, 1.0), "bold": true, "outline": true,
				"outline_size": 5 if kind == "main" else 4})

	# ---- 峰 ----
	for pk in SkeletonScript.PEAKS:
		var pname: String = String(pk[0])
		var px := float(pk[1])
		var pz := float(pk[2])
		var ph: float = _terrain.sample_height(px, pz)
		var ppos := _w2p(px, pz, size_px)
		cv.polys.append({"pts": _tri_up(ppos + Vector2(0, 3.0), 14.0), "color": Color(0.10, 0.06, 0.06, 0.85)})
		cv.polys.append({"pts": _tri_up(ppos + Vector2(0, 1.0), 11.0), "color": Color(1.0, 0.93, 0.86)})
		cv.polys.append({"pts": _tri_up(ppos + Vector2(0, 4.0), 4.2), "color": Color(0.95, 0.27, 0.22)})
		var ptxt := "%s %d m" % [pname, int(round(ph))]
		if pname == "P1":
			ptxt = "P1 主峰 %d m" % int(round(ph))
		cv.labels.append({"pos": ppos + Vector2(14.0, -22.0), "text": ptxt, "size": 18,
				"color": Color(1.0, 0.96, 0.90), "bold": true, "outline": true, "outline_size": 5})

	# ---- 鞍 ----
	for sd in SkeletonScript.SADDLES:
		var sname: String = String(sd[0])
		var sx := float(sd[1])
		var sz := float(sd[2])
		var sh: float = _terrain.sample_height(sx, sz)
		var spos := _w2p(sx, sz, size_px)
		cv.polys.append({"pts": _diamond(spos, 11.0), "color": Color(0.12, 0.09, 0.04, 0.9)})
		cv.polys.append({"pts": _diamond(spos, 8.2), "color": Color(1.0, 0.82, 0.28)})
		cv.labels.append({"pos": spos + Vector2(14.0, -6.0), "text": "%s 鞍 %d m" % [sname, int(round(sh))],
				"size": 16, "color": Color(1.0, 0.92, 0.62), "bold": true, "outline": true, "outline_size": 5})

	# ---- 湖名 ----
	cv.labels.append({"pos": _w2p(-12.0, -30.0, size_px) + Vector2(-30.0, -14.0), "text": "镜 湖",
			"size": 30, "color": Color(0.86, 0.95, 1.0), "bold": true, "outline": true, "outline_size": 6})

	_add_overview_frame(cv, _relief_img)
	_add_legend(cv)
	_add_title(cv)
	await _render_canvas(cv, "overview_annotated.png")
	print("[preview] overview_annotated.png %d ms" % (Time.get_ticks_msec() - t0))
	for vr in _valley_report:
		print("  valley %-4s stop=%-6s cells=%3d  %.1f -> %.1f m  end=(%.0f, %.0f)"
				% [vr["name"], vr["stop"], vr["cells"], vr["h_start"], vr["h_end"], vr["end_x"], vr["end_z"]])


func _add_title(cv: MapCanvas) -> void:
	cv.rects.append({"rect": Rect2(26, 22, 820, 96), "color": Color(0.06, 0.08, 0.10, 0.82), "radius": 12})
	cv.labels.append({"pos": Vector2(44, 30), "text": "云岫谷 · 山脉骨架原型（俯视标注图）",
			"size": 32, "color": Color(1, 1, 1), "bold": true, "outline": false})
	cv.labels.append({"pos": Vector2(44, 74),
			"text": "Issue #3 第一阶段 · feature/natural-mountain-generation · 上方为北（-Z）· 正式格网 %d×%d / %.2f m · 谷线由汇水方向场追踪"
			% [MESH_RES, MESH_RES, (HALF * 2.0) / float(MESH_RES - 1)],
			"size": 15, "color": Color(0.86, 0.90, 0.94), "bold": false, "outline": false})


func _add_overview_frame(cv: MapCanvas, src_img: Image) -> void:
	# 指北针（右上）
	var nx := float(ANNOT_SIZE) - 54.0
	cv.rects.append({"rect": Rect2(float(ANNOT_SIZE) - 86.0, 22.0, 64.0, 96.0), "color": Color(0.06, 0.08, 0.10, 0.80), "radius": 10})
	cv.labels.append({"pos": Vector2(nx, 28.0), "text": "N", "size": 20, "color": Color(1, 1, 1), "bold": true, "align": 1, "outline": false})
	cv.polys.append({"pts": PackedVector2Array([Vector2(nx, 58.0), Vector2(nx - 15.0, 100.0), Vector2(nx, 90.0), Vector2(nx + 15.0, 100.0)]),
			"color": Color(1, 1, 1)})
	cv.polys.append({"pts": PackedVector2Array([Vector2(nx, 58.0), Vector2(nx, 90.0), Vector2(nx - 15.0, 100.0)]),
			"color": Color(0.82, 0.86, 0.90)})

	# 比例尺（右下）
	var bar_x := float(ANNOT_SIZE) - 292.0
	var bar_y := float(ANNOT_SIZE) - 116.0
	cv.rects.append({"rect": Rect2(bar_x, bar_y, 266.0, 64.0), "color": Color(0.06, 0.08, 0.10, 0.80), "radius": 10})
	var seg := 400.0 / (2.0 * HALF) * float(ANNOT_SIZE) * 0.5   # 200 m 对应像素
	var bx := bar_x + 22.0
	var by := bar_y + 34.0
	cv.rects.append({"rect": Rect2(bx, by, seg, 9.0), "color": Color(1, 1, 1)})
	cv.rects.append({"rect": Rect2(bx + seg, by, seg, 9.0), "color": Color(0.25, 0.28, 0.32), "border": Color(1, 1, 1), "border_width": 1})
	cv.labels.append({"pos": Vector2(bx, bar_y + 10.0), "text": "0", "size": 12, "color": Color(0.92, 0.95, 0.98), "align": 1, "outline": false})
	cv.labels.append({"pos": Vector2(bx + seg, bar_y + 10.0), "text": "200", "size": 12, "color": Color(0.92, 0.95, 0.98), "align": 1, "outline": false})
	cv.labels.append({"pos": Vector2(bx + seg * 2.0, bar_y + 10.0), "text": "400 m", "size": 12, "color": Color(0.92, 0.95, 0.98), "align": 2, "outline": false})

	# 坐标刻度（底边 x、左边 z）
	for tv: float in [-700.0, 0.0, 700.0, 1400.0]:
		var px: float = (tv + HALF) / (2.0 * HALF) * float(ANNOT_SIZE)
		var align := 1
		var tx := px
		if px < 30.0:
			align = 0
			tx = px + 6.0
		elif px > float(ANNOT_SIZE) - 40.0:
			align = 2
			tx = px - 6.0
		cv.labels.append({"pos": Vector2(tx, float(ANNOT_SIZE) - 20.0), "text": "x=%d" % int(tv),
				"size": 12, "color": Color(1, 1, 1, 0.82), "bold": false, "align": align, "outline": true, "outline_size": 3})
	for tv: float in [-700.0, 0.0, 700.0]:
		var py: float = (tv + HALF) / (2.0 * HALF) * float(ANNOT_SIZE)
		cv.labels.append({"pos": Vector2(10.0, clampf(py, 6.0, float(ANNOT_SIZE) - 24.0)), "text": "z=%d" % int(tv),
				"size": 12, "color": Color(1, 1, 1, 0.82), "bold": false, "align": 0, "outline": true, "outline_size": 3})


func _add_legend(cv: MapCanvas) -> void:
	var items := [
		{"kind": "line", "color": Color(0.95, 0.27, 0.22), "width": 6.0, "text": "主脊（M1 北主脊 / M2 西翼山 / M3 东翼山）"},
		{"kind": "line", "color": Color(1.0, 0.58, 0.16), "width": 4.0, "text": "前山 / 后山支脉（SP1–SP5、NB1–NB3）"},
		{"kind": "line", "color": Color(1.0, 0.78, 0.30), "width": 2.8, "text": "二级支脉（SP3B、SP4B）"},
		{"kind": "line", "color": Color(0.80, 0.56, 0.98), "width": 3.4, "text": "侧翼低山（W_IN、E_IN）"},
		{"kind": "line", "color": Color(0.36, 0.92, 1.0), "width": 4.6, "text": "入湖谷线（汇水路径：V1–V5，含 V3a/b、V4a/b 支谷）"},
		{"kind": "line", "color": Color(0.35, 1.0, 0.72), "width": 4.0, "text": "出图谷线（北坡外流：NV1、NV2）"},
		{"kind": "tri", "color": Color(1.0, 0.93, 0.86), "text": "山峰（P1–P7，标注为实测高度）"},
		{"kind": "dia", "color": Color(1.0, 0.82, 0.28), "text": "鞍部（S1–S4）"},
	]
	var row_h := 29.0
	var box_w := 430.0
	var box_h := 20.0 + row_h * float(items.size()) + 8.0
	var x0 := 26.0
	var y0 := float(ANNOT_SIZE) - 26.0 - box_h
	cv.rects.append({"rect": Rect2(x0, y0, box_w, box_h), "color": Color(0.06, 0.08, 0.10, 0.86), "radius": 12})
	for k in items.size():
		var it: Dictionary = items[k]
		var iy := y0 + 18.0 + row_h * float(k)
		var kind: String = it["kind"]
		if kind == "line":
			var lw: float = it["width"]
			cv.rects.append({"rect": Rect2(x0 + 14.0, iy + 10.0 - lw * 0.5, 40.0, lw), "color": it["color"]})
		elif kind == "tri":
			cv.polys.append({"pts": _tri_up(Vector2(x0 + 34.0, iy + 18.0), 9.0), "color": Color(0.10, 0.06, 0.06, 0.85)})
			cv.polys.append({"pts": _tri_up(Vector2(x0 + 34.0, iy + 16.5), 7.0), "color": it["color"]})
		else:
			cv.polys.append({"pts": _diamond(Vector2(x0 + 34.0, iy + 10.0), 8.5), "color": Color(0.12, 0.09, 0.04, 0.9)})
			cv.polys.append({"pts": _diamond(Vector2(x0 + 34.0, iy + 10.0), 6.2), "color": it["color"]})
		cv.labels.append({"pos": Vector2(x0 + 66.0, iy - 1.0), "text": it["text"], "size": 15,
				"color": Color(0.93, 0.95, 0.97), "bold": false, "outline": false})


# ---------------------------------------------------------------------------
# 几何小工具（像素坐标）
# ---------------------------------------------------------------------------

func _tri_up(center: Vector2, half_w: float) -> PackedVector2Array:
	return PackedVector2Array([
		center + Vector2(0.0, -half_w * 1.25),
		center + Vector2(half_w, half_w),
		center + Vector2(-half_w, half_w),
	])


func _diamond(center: Vector2, r: float) -> PackedVector2Array:
	return PackedVector2Array([
		center + Vector2(0.0, -r), center + Vector2(r, 0.0),
		center + Vector2(0.0, r), center + Vector2(-r, 0.0),
	])


func _disc(center: Vector2, r: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for k in 12:
		var a := TAU * float(k) / 12.0
		pts.append(center + Vector2(cos(a), sin(a)) * r)
	return pts


## 从高度场提取 h = 0 等值线（湖岸）为若干条像素折线（marching squares 简化版）。
func _extract_zero_contour() -> Array:
	var n := _n
	var segs: Array = []
	for j in n - 1:
		for i in n - 1:
			var h00 := _heights[j * n + i]
			var h10 := _heights[j * n + i + 1]
			var h01 := _heights[(j + 1) * n + i]
			var h11 := _heights[(j + 1) * n + i + 1]
			if (h00 >= 0.0) == (h10 >= 0.0) and (h00 >= 0.0) == (h01 >= 0.0) and (h00 >= 0.0) == (h11 >= 0.0):
				continue
			var pts := PackedVector2Array()
			if (h00 >= 0.0) != (h10 >= 0.0):
				pts.append(Vector2(float(i) + h00 / (h00 - h10), float(j)))
			if (h01 >= 0.0) != (h11 >= 0.0):
				pts.append(Vector2(float(i) + h01 / (h01 - h11), float(j + 1)))
			if (h00 >= 0.0) != (h01 >= 0.0):
				pts.append(Vector2(float(i), float(j) + h00 / (h00 - h01)))
			if (h10 >= 0.0) != (h11 >= 0.0):
				pts.append(Vector2(float(i + 1), float(j) + h10 / (h10 - h11)))
			if pts.size() >= 2:
				segs.append([pts[0], pts[1]])
				if pts.size() >= 4:
					segs.append([pts[2], pts[3]])
	# 按共享端点串接（哈希到 1/8 像素）
	var buckets := {}
	var used := PackedByteArray()
	used.resize(segs.size())
	used.fill(0)
	for s in segs.size():
		var key := _edge_key(segs[s][0])
		if not buckets.has(key):
			buckets[key] = []
		buckets[key].append(s)
		var key2 := _edge_key(segs[s][1])
		if not buckets.has(key2):
			buckets[key2] = []
		buckets[key2].append(s)
	var out: Array = []
	var scale := float(ANNOT_SIZE) / float(n)
	for s in segs.size():
		if used[s] == 1:
			continue
		used[s] = 1
		var chain: Array = [segs[s][0], segs[s][1]]
		# 向后延伸
		for dir_i in 2:
			while true:
				var tip: Vector2 = chain[chain.size() - 1] if dir_i == 0 else chain[0]
				var found := -1
				var nxt := Vector2.ZERO
				for cand in buckets.get(_edge_key(tip), []):
					if used[cand] == 1:
						continue
					var a: Vector2 = segs[cand][0]
					var b: Vector2 = segs[cand][1]
					if _edge_key(a) == _edge_key(tip):
						found = cand
						nxt = b
					elif _edge_key(b) == _edge_key(tip):
						found = cand
						nxt = a
					if found >= 0:
						break
				if found < 0:
					break
				used[found] = 1
				if dir_i == 0:
					chain.append(nxt)
				else:
					chain.push_front(nxt)
		if chain.size() < 4:
			continue
		var chain_px := PackedVector2Array()
		for p in chain:
			chain_px.append(Vector2(p.x * scale, p.y * scale))
		if _edge_key(chain[0]) == _edge_key(chain[chain.size() - 1]):
			chain_px.append(chain_px[0])
		out.append(chain_px)
	return out


func _edge_key(p: Vector2) -> Vector2i:
	return Vector2i(int(round(p.x * 8.0)), int(round(p.y * 8.0)))


# ---------------------------------------------------------------------------
# 2D 画布渲染
# ---------------------------------------------------------------------------

func _save_image(img: Image, file_name: String) -> void:
	var err := img.save_png(ProjectSettings.globalize_path(OUT_DIR + "/" + file_name))
	print("[preview] saved %s (%dx%d) err=%d" % [file_name, img.get_width(), img.get_height(), err])


func _render_canvas(canvas: MapCanvas, file_name: String) -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(canvas.size_px, canvas.size_px)
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	vp.add_child(canvas)
	await process_frame
	await process_frame
	await process_frame
	var img := vp.get_texture().get_image()
	_save_image(img, file_name)
	vp.queue_free()
	await process_frame


# ---------------------------------------------------------------------------
# 3D 预览（临时场景：顶点色预览材质 + 临时天空/太阳/相机，不改正式资源）
# ---------------------------------------------------------------------------

func _terrain_color(h: float, slope: float) -> Color:
	if h < 0.0:
		var t := clampf(1.0 + h / 28.0, 0.0, 1.0)
		return Color(0.10, 0.24, 0.36).lerp(Color(0.24, 0.46, 0.58), t)
	var c := _hypsometric(h)
	var beach := 1.0 - smoothstep(0.6, 3.2, h)
	c = c.lerp(Color(0.76, 0.72, 0.58), beach * 0.85)
	var rock := smoothstep(0.55, 1.05, slope)
	var rock_col := Color(0.50, 0.47, 0.43).lerp(Color(0.70, 0.67, 0.63), clampf((h - 150.0) / 450.0, 0.0, 1.0))
	c = c.lerp(rock_col, rock * 0.85)
	var snow := smoothstep(455.0, 545.0, h) * (1.0 - 0.55 * smoothstep(0.9, 1.5, slope))
	c = c.lerp(Color(0.94, 0.95, 0.97), snow)
	return c


func _render_3d() -> void:
	var t0 := Time.get_ticks_msec()
	var stats: Dictionary = _terrain.build_mesh(MESH_RES)
	var mesh: ArrayMesh = stats["mesh"]
	var n: int = stats["resolution"]
	var step: float = stats["cell_size"]
	var hs: PackedFloat32Array = stats["heights"]
	print("[preview] 3D mesh %dx%d build=%d ms range %.2f..%.2f m"
			% [n, n, stats["build_ms"], stats["min_height"], stats["max_height"]])

	# 顶点色（仅预览用；正式材质/水体/天空/相机完全未动）
	var colors := PackedColorArray()
	colors.resize(n * n)
	for j in n:
		var row := j * n
		for i in n:
			var idx := row + i
			var h := hs[idx]
			var left: float = hs[idx - 1] if i > 0 else h
			var right: float = hs[idx + 1] if i < n - 1 else h
			var up: float = hs[idx - n] if j > 0 else h
			var down: float = hs[idx + n] if j < n - 1 else h
			var dx := (right - left) / (step * (2.0 if (i > 0 and i < n - 1) else 1.0))
			var dz := (down - up) / (step * (2.0 if (j > 0 and j < n - 1) else 1.0))
			colors[idx] = _terrain_color(h, sqrt(dx * dx + dz * dz))
	var arrays := mesh.surface_get_arrays(0)
	arrays[Mesh.ARRAY_COLOR] = colors
	var colored := ArrayMesh.new()
	colored.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var vp := SubViewport.new()
	vp.size = Vector2i(1600, 900)
	vp.own_world_3d = true
	vp.transparent_bg = false
	vp.msaa_3d = Viewport.MSAA_2X
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	vp.use_debanding = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.22, 0.40, 0.68)
	sky_mat.sky_horizon_color = Color(0.74, 0.83, 0.90)
	sky_mat.sky_curve = 0.12
	sky_mat.ground_bottom_color = Color(0.30, 0.34, 0.36)
	sky_mat.ground_horizon_color = Color(0.74, 0.83, 0.90)
	sky_mat.sun_angle_max = 8.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 1.20
	env.fog_enabled = true
	env.fog_light_color = Color(0.70, 0.79, 0.88)
	env.fog_light_energy = 0.6
	env.fog_density = 0.00016
	env.fog_aerial_perspective = 0.4
	env.fog_sky_affect = 0.0
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.light_energy = 1.9
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 5200.0
	sun.directional_shadow_fade_start = 0.85
	sun.shadow_bias = 0.06
	sun.shadow_normal_bias = 1.2
	vp.add_child(sun)
	sun.look_at_from_position(SUN_TO.normalized() * 500.0, Vector3.ZERO, Vector3.UP)

	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.95
	mat.metallic = 0.0
	mat.metallic_specular = 0.12
	var terrain_mi := MeshInstance3D.new()
	terrain_mi.mesh = colored
	terrain_mi.material_override = mat
	vp.add_child(terrain_mi)

	# 预览用平静湖面（临时平面，非正式水体）
	var lake_mesh := PlaneMesh.new()
	lake_mesh.size = Vector2(2800.0, 2800.0)
	var lake_mat := StandardMaterial3D.new()
	lake_mat.albedo_color = Color(0.16, 0.38, 0.55, 0.86)
	lake_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	lake_mat.roughness = 0.10
	lake_mat.metallic = 0.0
	lake_mat.metallic_specular = 0.5
	var lake_mi := MeshInstance3D.new()
	lake_mi.mesh = lake_mesh
	lake_mi.material_override = lake_mat
	lake_mi.position = Vector3(0.0, -0.08, 0.0)
	vp.add_child(lake_mi)

	var cam := Camera3D.new()
	cam.near = 1.0
	cam.far = 9000.0
	cam.current = true
	vp.add_child(cam)

	var views := [
		{"name": "3d_01_game_start_view", "pos": Vector3(55.0, 150.0, 600.0), "target": Vector3(0.0, 35.0, -25.0), "fov": 60.0},
		{"name": "3d_02_south_high_oblique", "pos": Vector3(140.0, 560.0, 1200.0), "target": Vector3(0.0, 80.0, -220.0), "fov": 58.0},
		{"name": "3d_03_southwest_ridge", "pos": Vector3(-1010.0, 360.0, 640.0), "target": Vector3(-260.0, 150.0, -380.0), "fov": 58.0},
		{"name": "3d_04_east_flank", "pos": Vector3(1100.0, 330.0, 560.0), "target": Vector3(120.0, 140.0, -380.0), "fov": 58.0},
		{"name": "3d_05_north_backside", "pos": Vector3(-260.0, 430.0, -1340.0), "target": Vector3(60.0, 130.0, -320.0), "fov": 58.0},
		{"name": "3d_06_topdown_oblique", "pos": Vector3(0.0, 2350.0, 780.0), "target": Vector3(0.0, 0.0, -70.0), "fov": 40.0},
	]
	await process_frame
	await process_frame
	for v in views:
		var vpos: Vector3 = v["pos"]
		var vtgt: Vector3 = v["target"]
		cam.fov = float(v["fov"])
		cam.look_at_from_position(vpos, vtgt, Vector3.UP)
		for k in 6:
			await process_frame
		await create_timer(0.15).timeout
		for k in 3:
			await process_frame
		var img := vp.get_texture().get_image()
		var p := ProjectSettings.globalize_path(OUT_DIR + "/" + String(v["name"]) + ".jpg")
		var err := img.save_jpg(p, 0.92)
		print("[preview] saved %s.jpg err=%d" % [String(v["name"]), err])
	vp.queue_free()
	await process_frame
	print("[preview] 3D previews %d ms" % (Time.get_ticks_msec() - t0))


# ---------------------------------------------------------------------------
# 2D 绘制画布（SubViewport 离屏渲染）
# ---------------------------------------------------------------------------

class MapCanvas extends Node2D:
	var base_tex: Texture2D
	var size_px := 1200
	var font_regular: Font
	var font_bold: Font
	# 绘制顺序：base → lines_below → polys_below → lines → rects → polys → arrows → tex_rects → labels
	var lines_below: Array = []
	var polys_below: Array = []
	var lines: Array = []
	var rects: Array = []
	var polys: Array = []
	var arrows: Array = []
	var tex_rects: Array = []
	var labels: Array = []

	func _draw() -> void:
		if base_tex != null:
			draw_texture_rect(base_tex, Rect2(0, 0, size_px, size_px), false, Color.WHITE)
		for l in lines_below:
			_draw_line(l)
		for p in polys_below:
			draw_colored_polygon(p["pts"], p["color"])
		for l in lines:
			_draw_line(l)
		for r in rects:
			_draw_rect_item(r)
		for p in polys:
			draw_colored_polygon(p["pts"], p["color"])
		for a in arrows:
			_draw_arrow(a)
		for tr in tex_rects:
			draw_texture_rect(tr["tex"], tr["rect"], false, Color.WHITE)
		for lb in labels:
			_draw_label(lb)

	func _draw_line(l: Dictionary) -> void:
		var pts: PackedVector2Array = l["pts"]
		if pts.size() < 2:
			return
		var w: float = l["width"]
		var c: Color = l["color"]
		if l.get("casing", true):
			draw_polyline(pts, Color(0.03, 0.04, 0.05, 0.55 * c.a), w + 2.4, true)
		draw_polyline(pts, c, w, true)

	func _draw_rect_item(r: Dictionary) -> void:
		var rect: Rect2 = r["rect"]
		var radius: int = int(r.get("radius", 0))
		if radius > 0:
			var sb := StyleBoxFlat.new()
			sb.bg_color = r["color"]
			if r.has("border"):
				sb.border_color = r["border"]
				sb.set_border_width_all(int(r.get("border_width", 1)))
			sb.set_corner_radius_all(radius)
			draw_style_box(sb, rect)
		else:
			draw_rect(rect, r["color"], true)

	func _draw_arrow(a: Dictionary) -> void:
		var tip: Vector2 = a["tip"]
		var dir: Vector2 = (a["dir"] as Vector2).normalized()
		var s: float = a["size"]
		var c: Color = a["color"]
		var perp := Vector2(-dir.y, dir.x)
		var pts := PackedVector2Array([
			tip + dir * s * 0.35,
			tip - dir * s + perp * s * 0.62,
			tip - dir * s * 0.55,
			tip - dir * s - perp * s * 0.62,
		])
		draw_colored_polygon(pts, c)
		var outline := pts.duplicate()
		outline.append(pts[0])
		draw_polyline(outline, Color(0.03, 0.04, 0.05, 0.7), 1.4, true)

	func _draw_label(lb: Dictionary) -> void:
		var f: Font = font_bold if lb.get("bold", false) else font_regular
		var fs: int = int(lb.get("size", 16))
		var txt: String = lb["text"]
		var w := f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var pos: Vector2 = lb["pos"]
		var align: int = int(lb.get("align", 0))
		var origin := pos
		if align == 1:
			origin.x -= w * 0.5
		elif align == 2:
			origin.x -= w
		var baseline := Vector2(origin.x, origin.y + f.get_ascent(fs))
		if lb.get("outline", true):
			draw_string_outline(f, baseline, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
					int(lb.get("outline_size", 4)), Color(0.03, 0.04, 0.05, 0.92))
		draw_string(f, baseline, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, lb["color"])
