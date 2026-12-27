extends SceneTree
## Issue #3 第一阶段：山脉骨架原型的度量与验收自检（无渲染、无鼠标捕获、只读）。
##
## 运行：
##   godot --headless --path . --script experiments/mountain_lab/run_lab.gd
## 输出：
##   experiments/mountain_lab/out/lab_metrics.json
##   终端：高度范围 / 构建耗时 / 内存 / 坡度 / D8 汇流 / 骨架连续性 / 谷地剖面 /
##         与正式地形的湖区一致性 / 森林接口兼容 / 与当前地形的对照。
##
## 所有数字都是本次实际运行测得；脚本不修改任何正式文件。

const Metrics := preload("res://experiments/mountain_lab/terrain_metrics.gd")
const SkeletonTerrain := preload("res://experiments/mountain_lab/skeleton_terrain.gd")
const OUT_DIR := "res://experiments/mountain_lab/out/"
const RES := 385
const THRESHOLDS := [1000.0, 5000.0, 20000.0, 100000.0]

# 主脊上的峰-鞍对应关系（用于校验“鞍低于两侧峰”）
const SADDLE_PEAKS := {
	"S1": ["P1", "P3"], "S2": ["P2", "P1"], "S3": ["P3", "P4"], "S4": ["P5", "P2"],
}


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var report := {}

	# ---------------- 1) 构建与耗时 / 内存 ----------------
	print("== Issue #3 第一阶段：山脉骨架原型度量（skeleton） ==")
	var mem0 := OS.get_static_memory_usage()
	var t0 := Time.get_ticks_msec()
	var terrain: TerrainGenerator = SkeletonTerrain.new()
	var t_new := Time.get_ticks_msec() - t0
	var t1 := Time.get_ticks_msec()
	var skel: RefCounted = terrain.skeleton()
	var t_skel_init := Time.get_ticks_msec() - t1
	var mem1 := OS.get_static_memory_usage()
	print("构造: wrapper %d ms + skeleton init %d ms（%d 条脊线，%d 个脊线采样点）；静态内存 +%.1f KB" % [
		t_new, t_skel_init, skel.ridge_count(), skel._sx.size(), float(mem1 - mem0) / 1024.0])

	# build_mesh（走正式 TerrainGenerator.build_mesh 同一代码路径，只是 sample_height 被换成骨架）
	var t2 := Time.get_ticks_msec()
	var stats: Dictionary = terrain.build_mesh(RES)
	var build_ms := Time.get_ticks_msec() - t2
	var mem2 := OS.get_static_memory_usage()
	var n: int = int(stats["resolution"])
	var step: float = float(stats["cell_size"])
	var heights: PackedFloat32Array = stats["heights"]
	print("build_mesh(385): %d ms, cell=%.4f m, 高度范围 %.2f .. %.2f m；静态内存 +%.1f MB" % [
		build_ms, step, float(stats["min_height"]), float(stats["max_height"]), float(mem2 - mem1) / 1048576.0])

	# sample_grid（不建网，仅高度场）
	var t3 := Time.get_ticks_msec()
	var grid: Dictionary = terrain.sample_grid(RES)
	var grid_ms := Time.get_ticks_msec() - t3
	var grid_heights: PackedFloat32Array = grid["heights"]
	var diff_grid := 0.0
	for i in heights.size():
		diff_grid = maxf(diff_grid, absf(heights[i] - grid_heights[i]))
	print("sample_grid(385): %d ms，与 build_mesh 高度场最大差 = %.9f m" % [grid_ms, diff_grid])

	# 确定性：第二次采样的字节级哈希
	var grid2: Dictionary = terrain.sample_grid(RES)
	var h1 := _sha256(heights)
	var h2 := _sha256(grid2["heights"])
	print("确定性: run1 sha256=%s  run2=%s  一致=%s" % [h1.substr(0, 16), h2.substr(0, 16), str(h1 == h2)])

	# 内存估算（结构性数据）
	var bucket_entries := 0
	for c in skel._cells.size():
		bucket_entries += (skel._cells[c] as PackedInt32Array).size()
	var tri_count := (n - 1) * (n - 1) * 2
	var mem_est := {
		"heights_packed_f32_bytes": n * n * 4,
		"mesh_vertices_packed_vec3_bytes": n * n * 12,
		"mesh_normals_packed_vec3_bytes": n * n * 12,
		"mesh_indices_int32_bytes": (n - 1) * (n - 1) * 6 * 4,
		"mesh_triangles": tri_count,
		"skeleton_samples": skel._sx.size(),
		"skeleton_sample_arrays_bytes": skel._sx.size() * (4 * 4 + 4),
		"bucket_count": skel._cells.size(),
		"bucket_entries": bucket_entries,
		"bucket_entries_bytes": bucket_entries * 4,
		"measured_static_mem_wrapper_plus_skeleton_kb": float(mem1 - mem0) / 1024.0,
		"measured_static_mem_build_mesh_mb": float(mem2 - mem1) / 1048576.0,
	}
	print("内存估算: heights %.1f KB | 网格顶点+法线+索引 %.2f MB（%d 三角形）| 骨架采样 %d 点 / 桶条目 %d 个（%.1f KB）" % [
		float(mem_est["heights_packed_f32_bytes"]) / 1024.0,
		float(mem_est["mesh_vertices_packed_vec3_bytes"] + mem_est["mesh_normals_packed_vec3_bytes"] + mem_est["mesh_indices_int32_bytes"]) / 1048576.0,
		tri_count, skel._sx.size(), bucket_entries, float(mem_est["bucket_entries_bytes"]) / 1024.0])

	# ---------------- 2) 坡度 ----------------
	var slope: Dictionary = Metrics.slope_stats(heights, n, step, 0.0)
	print("\n-- 坡度（tan 坡度，陆地 h>=0）--")
	print("  mean=%.3f p50=%.3f p90=%.3f p95=%.3f p99=%.3f p99.9=%.3f max=%.3f" % [
		slope["mean"], slope["p50"], slope["p90"], slope["p95"], slope["p99"], slope["p999"], slope["max"]])
	print("  >=0.6: %.1f%%  >=0.8: %.1f%%  >=1.0: %.1f%%  >=1.2: %.1f%%  >=1.5: %.1f%%  >=2.0: %.1f%%" % [
		slope["gt_0.6"] * 100.0, slope["gt_0.8"] * 100.0, slope["gt_1.0"] * 100.0,
		slope["gt_1.2"] * 100.0, slope["gt_1.5"] * 100.0, slope["gt_2.0"] * 100.0])

	# ---------------- 3) D8 汇流 ----------------
	var flow: Dictionary = Metrics.d8_flow(heights, n, step, 0.0)
	var flow_sum: Dictionary = Metrics.flow_summary(flow, 0.0, THRESHOLDS)
	print("\n-- D8 汇流 --")
	print("  陆地格点 %d：汇入湖面 %.1f%% | 流向图边 %.1f%% | 困在洼地 %.1f%%（洼地格点 %d，占陆地 %.1f%%）" % [
		flow_sum["land_cells"], flow_sum["drain_to_lake_frac"] * 100.0, flow_sum["drain_to_border_frac"] * 100.0,
		flow_sum["drain_to_pit_frac"] * 100.0, flow_sum["pit_cells"], flow_sum["pit_cell_frac_of_land"] * 100.0])
	for th in THRESHOLDS:
		var item: Dictionary = flow_sum["acc_%d" % int(th)]
		print("  汇水面积>=%7d m²：流段格点 %5d | ->湖 %.1f%%  ->图边 %.1f%%  ->洼地 %.1f%% | 主要洼地 %d 个" % [
			int(th), item["stream_cells"], item["to_lake_frac"] * 100.0, item["to_border_frac"] * 100.0,
			item["to_pit_frac"] * 100.0, item["major_pits"]])

	# ---------------- 4) 方位剖面（环形 vs 骨架） ----------------
	var profile: Dictionary = Metrics.azimuth_profile(
			Callable(skel, "mountain_at"), Callable(terrain, "sample_height"), 2.0)
	print("\n-- 方位剖面（2° 扇区，半径 300..1400 m；mountain_at + sample_height）--")
	print(Metrics.format_azimuth_table("skeleton", profile))
	var sector_max: PackedFloat32Array = profile["sector_max"]
	var foot_r: PackedFloat32Array = profile["foot_r"]
	# 南向开口：找出“无山脚”（foot<0）扇区的角度范围
	var open_angles: Array = []
	for si in foot_r.size():
		if foot_r[si] < 0.0:
			open_angles.append(si * 2)
	print("  无山脚扇区角度（θ=atan2(z,x)，90°=正南）: %s" % str(open_angles))

	# ---------------- 5) 骨架结构自检 ----------------
	print("\n-- 骨架脊线（沿脊线用 mountain_at 采样；mountain_at 不含 ±16 m 细节层）--")
	print("  主脊 M1–M3 在峰/鞍间本来就有起伏（rises 仅作信息）；支脉/鞍部支脉/次级山应单调下降（看 smooth5_rise）。")
	print("  name   kind       pts   len(m)  m_start  m_end  m_min  m_max  rises  max_rise  smooth5_max_rise  max_step")
	var ridge_rows: Array = _ridge_checks(terrain, skel)
	for r in ridge_rows:
		print("  %-5s  %-9s %4d  %6.0f  %7.1f %6.1f %6.1f %6.1f  %4d  %7.2f   %7.2f          %5.2f" % [
			r["name"], r["kind"], r["samples"], r["length"], r["m_start"], r["m_end"], r["m_min"], r["m_max"],
			r["rises"], r["max_rise"], r["smooth5_max_rise"], r["max_step"]])

	print("\n-- 峰与鞍（实际 sample_height；peak_margin = 峰高 - 80m 环上最高点）--")
	var peak_rows: Array = []
	var peak_h := {}
	for p in skel.PEAKS:
		var px: float = p[1]
		var pz: float = p[2]
		var ph: float = terrain.sample_height(px, pz)
		var margin := _ring_margin(terrain, px, pz, 80.0)
		peak_h[p[0]] = ph
		peak_rows.append({"name": p[0], "x": px, "z": pz, "h": ph, "mountain_h": skel.mountain_at(px, pz), "margin_80m": margin})
		print("  %-2s (%7.1f, %7.1f)  h=%6.1f m  mountain=%6.1f m  margin=%6.1f m" % [p[0], px, pz, ph, skel.mountain_at(px, pz), margin])
	var saddle_rows: Array = []
	for s in skel.SADDLES:
		var sx: float = s[1]
		var sz: float = s[2]
		var sh: float = terrain.sample_height(sx, sz)
		var pair: Array = SADDLE_PEAKS[s[0]]
		var ok: bool = sh < float(peak_h[pair[0]]) and sh < float(peak_h[pair[1]])
		saddle_rows.append({"name": s[0], "x": sx, "z": sz, "h": sh, "between": pair, "below_both_peaks": ok,
				"drop_to_higher_peak": maxf(float(peak_h[pair[0]]), float(peak_h[pair[1]])) - sh})
		print("  %-2s (%7.1f, %7.1f)  h=%6.1f m  between %s-%s  below_both_peaks=%s  drop=%.1f m" % [
			s[0], sx, sz, sh, pair[0], pair[1], str(ok), float(saddle_rows[-1]["drop_to_higher_peak"])])

	print("\n-- 谷地剖面（从 VALLEYS 谷头种子按最陡下降方向追踪谷线，每 20 m 一步，最长 3.2 km）--")
	var valley_rows: Array = []
	for v in skel.VALLEYS:
		var tr: Dictionary = Metrics.trace_flow_path(flow, float(v["head"][0]), float(v["head"][1]))
		valley_rows.append(_valley_row(String(v["name"]), String(v["expect"]), tr, terrain, flow, n, step))
	for r in valley_rows:
		print("  %-3s len=%4.0f m cells=%3d  h %6.1f -> %6.1f m  stop=%-6s end=(%6.0f,%6.0f) ok=%-5s uphill=%2d max_up=%5.2f slope=%.3f acc_max=%9.0f acc_end=%8.0f" % [
			r["name"], r["length"], r["cells"], r["h_start"], r["h_end"], r["stop"], r["end_x"], r["end_z"],
			str(r["ok"]), r["uphill_steps"], r["max_uphill"], r["mean_slope"], r["acc_max"], r["acc_end"]])

	# ---------------- 6) 与正式地形的兼容性 ----------------
	var gen := TerrainGenerator.new()
	var compat := _compat_checks(terrain, gen)
	print("\n-- 兼容性 --")
	print("  湖区/近岸缓冲区（正式地形 d<=45 m，共 %d 个 385² 格点）：与正式地形最大高度差 = %.9f m（不同点数 %d）" % [
		compat["lake_zone_points"], compat["lake_max_abs_diff"], compat["lake_diff_points"]])
	print("  湖岸线（正式地形 h=0，72 方位二分求交点）：骨架高度范围 %.4f .. %.4f m（应为 0）" % [
		compat["shore_h_min"], compat["shore_h_max"]])
	print("  脊线采样点湖岸净空最小值 (d - 1.15W - 45 m) = %.1f m（>=0 表示山脚不会进入近岸缓冲区）" % compat["ridge_lake_clearance_min"])
	print("  相机初始点 (55,600)：骨架 %.2f m（正式 %.2f m）；湖心 %.2f m（正式 %.2f m）" % [
		compat["camera_h"], compat["official_camera_h"], compat["lake_center_h"], compat["official_lake_center_h"]])
	var fb := ForestBuilder.new().build(terrain)
	print("  ForestBuilder.build(skeleton)：count=%d attempts=%d ms=%d（目标 5200，MAX_ATTEMPTS=90000）" % [
		fb["count"], fb["attempts"], fb["build_ms"]])
	compat["forest_count"] = fb["count"]
	compat["forest_attempts"] = fb["attempts"]
	compat["forest_build_ms"] = fb["build_ms"]

	# ---------------- 7) 与当前正式地形同口径对照 ----------------
	print("\n-- 当前正式地形（main）同口径对照 --")
	var t4 := Time.get_ticks_msec()
	var cur_heights: PackedFloat32Array = Metrics.heights_from_sampler(gen, RES)
	var cur_sample_ms := Time.get_ticks_msec() - t4
	var cur_slope: Dictionary = Metrics.slope_stats(cur_heights, n, step, 0.0)
	var cur_flow: Dictionary = Metrics.d8_flow(cur_heights, n, step, 0.0)
	var cur_flow_sum: Dictionary = Metrics.flow_summary(cur_flow, 0.0, THRESHOLDS)
	var cur_profile: Dictionary = Metrics.azimuth_profile(
			Callable(gen, "_mountain_height"), Callable(gen, "sample_height"), 2.0)
	var cur_fb := ForestBuilder.new().build(gen)
	print("  heights 采样 %d ms；build_mesh 约 872 ms（见 diagnose_current.gd）" % cur_sample_ms)
	print("  坡度 mean=%.3f p90=%.3f p99=%.3f max=%.3f | >=1.0 %.1f%% | >=2.0 %.1f%%" % [
		cur_slope["mean"], cur_slope["p90"], cur_slope["p99"], cur_slope["max"], cur_slope["gt_1.0"] * 100.0, cur_slope["gt_2.0"] * 100.0])
	print("  汇流：->湖 %.1f%% / ->图边 %.1f%% / ->洼地 %.1f%% | 洼地格点 %d" % [
		cur_flow_sum["drain_to_lake_frac"] * 100.0, cur_flow_sum["drain_to_border_frac"] * 100.0,
		cur_flow_sum["drain_to_pit_frac"] * 100.0, cur_flow_sum["pit_cells"]])
	print(Metrics.format_azimuth_table("current", cur_profile))
	print("  ForestBuilder：count=%d attempts=%d ms=%d" % [cur_fb["count"], cur_fb["attempts"], cur_fb["build_ms"]])

	# ---------------- 8) 写 JSON ----------------
	report = {
		"grid": {"resolution": n, "cell_size": step, "triangles": tri_count},
		"timing_ms": {"wrapper_new": t_new, "skeleton_init": t_skel_init, "build_mesh": build_ms,
				"sample_grid": grid_ms, "official_sample_385": cur_sample_ms, "forest_build": fb["build_ms"]},
		"heights": {"min": stats["min_height"], "max": stats["max_height"],
				"sample_grid_vs_build_mesh_max_diff": diff_grid, "sha256_run1": h1, "sha256_run2": h2, "deterministic": h1 == h2},
		"memory_estimate": mem_est,
		"slope": slope,
		"flow": flow_sum,
		"azimuth_summary": profile["summary"],
		"azimuth_open_sectors": open_angles,
		"azimuth_annulus": profile["annulus"],
		"ridges": ridge_rows,
		"peaks": peak_rows,
		"saddles": saddle_rows,
		"valleys": valley_rows,
		"compat": compat,
		"baseline_current": {
			"slope": cur_slope, "flow": cur_flow_sum, "azimuth_summary": cur_profile["summary"],
			"azimuth_annulus": cur_profile["annulus"],
			"forest": {"count": cur_fb["count"], "attempts": cur_fb["attempts"], "build_ms": cur_fb["build_ms"]},
		},
	}
	var file := FileAccess.open(OUT_DIR + "lab_metrics.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "  "))
	file.close()
	print("\n写出 %slab_metrics.json" % OUT_DIR)
	quit(0)


func _sha256(heights: PackedFloat32Array) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(heights.to_byte_array())
	return ctx.finish().hex_encode()


## 峰顶“突出度”粗检：峰高减去半径 radius 圆环（24 方向）上的最高点。正值表示局部制高点。
func _ring_margin(terrain: TerrainGenerator, x: float, z: float, radius: float) -> float:
	var hc: float = terrain.sample_height(x, z)
	var worst := -INF
	for a in 24:
		var th := TAU * float(a) / 24.0
		worst = maxf(worst, terrain.sample_height(x + cos(th) * radius, z + sin(th) * radius))
	return hc - worst


func _ridge_checks(terrain: TerrainGenerator, skel: RefCounted) -> Array:
	var rows: Array = []
	for idx in skel.ridge_count():
		var pts: PackedVector2Array = skel.ridge_polyline(idx)
		var mvals := PackedFloat32Array()
		var length := 0.0
		for k in pts.size():
			mvals.append(skel.mountain_at(pts[k].x, pts[k].y))
			if k > 0:
				length += pts[k].distance_to(pts[k - 1])
		var m_min := INF
		var m_max := -INF
		for v in mvals:
			m_min = minf(m_min, v)
			m_max = maxf(m_max, v)
		# 原始相邻差（沿脊线采样步长 13–20 m）
		var rises := 0
		var max_rise := -INF
		var max_step := 0.0
		for k in range(1, mvals.size()):
			var dh := mvals[k] - mvals[k - 1]
			if dh > 0.75:
				rises += 1
			max_rise = maxf(max_rise, dh)
			max_step = maxf(max_step, absf(dh))
		# 5 点滑动平均（≈ 70–90 m 窗口）后再看最大回升：滤掉 ±6% 脊线起伏噪声，反映骨架本身的走向
		var smooth_rise := -INF
		var prev_avg := -INF
		for k in mvals.size():
			var lo := maxi(k - 2, 0)
			var hi := mini(k + 2, mvals.size() - 1)
			var sum := 0.0
			for q in range(lo, hi + 1):
				sum += mvals[q]
			var avg := sum / float(hi - lo + 1)
			if prev_avg > -INF:
				smooth_rise = maxf(smooth_rise, avg - prev_avg)
			prev_avg = avg
		rows.append({
			"name": skel.ridge_name(idx), "kind": skel.ridge_kind(idx), "samples": pts.size(),
			"length": length, "m_start": mvals[0], "m_end": mvals[mvals.size() - 1],
			"m_min": m_min, "m_max": m_max,
			"h_start_sample": terrain.sample_height(pts[0].x, pts[0].y),
			"h_end_sample": terrain.sample_height(pts[pts.size() - 1].x, pts[pts.size() - 1].y),
			"rises": rises, "max_rise": max_rise, "smooth5_max_rise": smooth_rise, "max_step": max_step,
		})
	return rows


func _valley_row(name: String, expect: String, tr: Dictionary, terrain: TerrainGenerator,
		flow: Dictionary, n: int, step: float) -> Dictionary:
	var pts: PackedVector2Array = tr["pts"]
	var acc: PackedFloat32Array = flow["acc"]
	var term: PackedInt32Array = flow["term"]
	var hs := PackedFloat32Array()
	for p in pts:
		hs.append(terrain.sample_height(p.x, p.y))
	var length := 0.0
	for k in range(1, pts.size()):
		length += pts[k].distance_to(pts[k - 1])
	var uphill_steps := 0
	var max_uphill := -INF
	for k in range(1, hs.size()):
		var dh := hs[k] - hs[k - 1]
		if dh > 0.05:
			uphill_steps += 1
		max_uphill = maxf(max_uphill, dh)
	var acc_max := 0.0
	var acc_end := 0.0
	var lake := 0
	var border := 0
	var pit := 0
	var trough_ok := 0
	var trough_total := 0
	for k in pts.size():
		var p := pts[k]
		# 汇水面积 / 终点：取 3×3 邻域内汇水面积最大的格点（避免正好压在分水岭格点上）
		var gi := clampi(int(round((p.x + 1400.0) / step)), 0, n - 1)
		var gj := clampi(int(round((p.y + 1400.0) / step)), 0, n - 1)
		var best_acc := -1.0
		var best_term := 0
		for dj in [-1, 0, 1]:
			for di in [-1, 0, 1]:
				var kk := clampi(gj + int(dj), 0, n - 1) * n + clampi(gi + int(di), 0, n - 1)
				if acc[kk] > best_acc:
					best_acc = acc[kk]
					best_term = term[kk]
		acc_max = maxf(acc_max, best_acc)
		if k == pts.size() - 1:
			acc_end = best_acc
		match best_term:
			1: lake += 1
			2: border += 1
			3: pit += 1
		# 谷底性：横向 ±70 m 处的高度都不低于谷轴
		if k > 0 and k < pts.size() - 1:
			trough_total += 1
			var dir := pts[k + 1] - pts[k - 1]
			if dir.length() > 0.001:
				dir = dir.normalized()
				var perp := Vector2(-dir.y, dir.x)
				var hl: float = terrain.sample_height(p.x + perp.x * 70.0, p.y + perp.y * 70.0)
				var hr: float = terrain.sample_height(p.x - perp.x * 70.0, p.y - perp.y * 70.0)
				if hs[k] <= minf(hl, hr):
					trough_ok += 1
	var stop := String(tr["stop"])
	var ok := (expect == "lake" and stop == "lake") or (expect == "border" and stop == "border")
	var count := pts.size()
	return {
		"name": name, "expect": expect, "stop": stop, "ok": ok,
		"samples": count, "cells": tr["cells"], "length": length, "h_start": hs[0], "h_end": hs[count - 1],
		"uphill_steps": uphill_steps, "max_uphill": max_uphill,
		"mean_slope": (hs[0] - hs[count - 1]) / maxf(length, 1.0),
		"end_x": tr["end_x"], "end_z": tr["end_z"],
		"acc_max": acc_max, "acc_end": acc_end,
		"term_lake_frac": float(lake) / float(count), "term_border_frac": float(border) / float(count),
		"term_pit_frac": float(pit) / float(count),
		"trough_frac": float(trough_ok) / float(maxi(trough_total, 1)),
		"polyline": pts,
	}


func _compat_checks(terrain: TerrainGenerator, gen: TerrainGenerator) -> Dictionary:
	# 1) 湖区/近岸缓冲区：正式地形 _lake_signed_distance <= 45 m 的全部 385×385 格点，
	#    骨架高度必须与正式地形逐点相同（湖面、湖底、湖岸线、近岸沙滩完全不变）。
	var max_diff := 0.0
	var diff_points := 0
	var zone_points := 0
	var zone_sampled := 0
	var n := RES
	var step := 2800.0 / float(n - 1)
	for j in n:
		var z := -1400.0 + float(j) * step
		for i in n:
			var x := -1400.0 + float(i) * step
			if gen._lake_signed_distance(x, z) <= 45.0:
				zone_points += 1
				zone_sampled += 1
				var a: float = terrain.sample_height(x, z)
				var b: float = gen.sample_height(x, z)
				var d := absf(a - b)
				if d > 1e-5:
					diff_points += 1
				max_diff = maxf(max_diff, d)
	# 湖岸线：沿 72 个方位二分找正式地形 h=0 的湖岸点
	var shore_min := INF
	var shore_max := -INF
	for ai in 72:
		var th := deg_to_rad(float(ai) * 5.0)
		var lo := 20.0
		var hi := 500.0
		for it in 24:
			var mid := (lo + hi) * 0.5
			if gen.sample_height(cos(th) * mid, sin(th) * mid) < 0.0:
				lo = mid
			else:
				hi = mid
		var h: float = terrain.sample_height(cos(th) * lo, sin(th) * lo)
		shore_min = minf(shore_min, h)
		shore_max = maxf(shore_max, h)
	# 湖岸净空：所有脊线采样点到湖岸的距离 - 1.15*W - 45 m 的最小值
	var min_clear := INF
	for s in terrain.skeleton()._sx.size():
		var sk: RefCounted = terrain.skeleton()
		var margin: float = terrain._lake_signed_distance(sk._sx[s], sk._sz[s]) - 1.15 * sk._sw[s] - 45.0
		min_clear = minf(min_clear, margin)
	return {
		"lake_zone_points": zone_points,
		"lake_zone_sampled": zone_sampled,
		"lake_max_abs_diff": max_diff,
		"lake_diff_points": diff_points,
		"shore_h_min": shore_min,
		"shore_h_max": shore_max,
		"ridge_lake_clearance_min": min_clear,
		"camera_h": terrain.sample_height(55.0, 600.0),
		"official_camera_h": gen.sample_height(55.0, 600.0),
		"lake_center_h": terrain.sample_height(0.0, 0.0),
		"official_lake_center_h": gen.sample_height(0.0, 0.0),
	}
