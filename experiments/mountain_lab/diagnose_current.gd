extends SceneTree
## Issue #3 诊断 1/2：度量“当前正式地形”（main 的 scripts/terrain_generator.gd）的结构问题。
## 只读、不改任何正式文件、不渲染、不抓鼠标。
##
## 运行：
##   godot --headless --path . --script experiments/mountain_lab/diagnose_current.gd
## 输出：
##   experiments/mountain_lab/out/current_diagnostics.json
##   终端打印：方位剖面、分方位象限、环带覆盖率、坡度、D8 汇流统计。

const Metrics := preload("res://experiments/mountain_lab/terrain_metrics.gd")
const OUT_DIR := "res://experiments/mountain_lab/out/"
const RES := 385


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var t0 := Time.get_ticks_msec()
	var gen := TerrainGenerator.new()
	var stats := gen.build_mesh(RES)
	var build_ms := Time.get_ticks_msec() - t0
	var n: int = int(stats["resolution"])
	var step: float = float(stats["cell_size"])
	var heights: PackedFloat32Array = stats["heights"]
	print("== 当前正式地形 TerrainGenerator (main) ==")
	print("grid %dx%d  cell=%.4f m  build_mesh=%d ms (含整网)  min=%.2f  max=%.2f m" % [
		n, n, step, build_ms, float(stats["min_height"]), float(stats["max_height"])])

	# 校验：独立采样函数与 build_mesh 的高度场一致
	var t1 := Time.get_ticks_msec()
	var sampled: PackedFloat32Array = Metrics.heights_from_sampler(gen, RES)
	var sample_ms := Time.get_ticks_msec() - t1
	var max_diff := 0.0
	for i in heights.size():
		max_diff = maxf(max_diff, absf(heights[i] - sampled[i]))
	print("独立采样 385²: %d ms, 与 build_mesh 高度场最大差 = %.9f m" % [sample_ms, max_diff])

	# ---------- 1) 方位剖面（以湖心为原点）----------
	var t2 := Time.get_ticks_msec()
	var profile: Dictionary = Metrics.azimuth_profile(
			Callable(gen, "_mountain_height"), Callable(gen, "sample_height"), 2.0)
	print("\n-- 方位剖面（%d 个 %.0f° 扇区，半径 300..1400 m，步长 10 m；耗时 %d ms）--" % [
		int(round(360.0 / float(profile["sector_deg"]))), float(profile["sector_deg"]), Time.get_ticks_msec() - t2])
	var summary: Dictionary = profile["summary"]
	print(Metrics.format_azimuth_table("current", profile))

	# 山脚起始半径：山体高度首次 >= 5 m 的半径
	var foot_r: PackedFloat32Array = profile["foot_r"]
	var foot_min := INF
	var foot_max := -INF
	for v in foot_r:
		if v > 0.0:
			foot_min = minf(foot_min, v)
			foot_max = maxf(foot_max, v)
	print("山脚起始半径范围: %.0f .. %.0f m（std=%.1f m）" % [foot_min, foot_max, summary["foot_radius_std"]])

	# 八方位（N/NE/E/SE/S/SW/W/NW）扇区最高点均值；θ=atan2(z,x)：0°=东，90°=南，270°=北
	var sector_max: PackedFloat32Array = profile["sector_max"]
	var sectors := sector_max.size()
	var octants: Array = []
	var octant_names := ["E", "SE", "S", "SW", "W", "NW", "N", "NE"]
	for o in 8:
		var start := int(round(float(o) * 45.0 / 360.0 * float(sectors) + float(sectors) * 0.5)) % sectors
		# 以每个象限中心（E=0°, SE=45°, S=90°, SW=135°, W=180°, NW=225°, N=270°, NE=315°）±22.5° 取均值
		var center_deg := float(o) * 45.0
		var half := 22.5
		var sum := 0.0
		var cnt := 0
		var lo := INF
		var hi := -INF
		var si := 0
		while si < sectors:
			var deg := float(si) * float(profile["sector_deg"])
			var diff := absf(deg - center_deg)
			diff = minf(diff, 360.0 - diff)
			if diff <= half:
				sum += sector_max[si]
				cnt += 1
				lo = minf(lo, sector_max[si])
				hi = maxf(hi, sector_max[si])
			si += 1
		octants.append({"octant": octant_names[o], "center_deg": center_deg, "count": cnt,
				"mean_max_height": sum / float(maxi(cnt, 1)), "min": lo, "max": hi})
		start = 0
	print("\n-- 分方位扇区最高点（每个象限 ±22.5°，2° 扇区沿径向 300..1400 m 的最大总高度）--")
	print("  oct  sectors   mean_max   min     max")
	for item in octants:
		print("  %-3s  %5d   %7.1f  %6.1f  %6.1f" % [item["octant"], item["count"],
				item["mean_max_height"], item["min"], item["max"]])

	# 环带：各半径上 72 扇区总高度的最小/中位/最大（看是否是“等半径的墙”）
	print("\n-- 径向环带剖面（每 100 m 一圈；72 个 5° 扇区在该半径上的总高度）--")
	print("  radius   min     p25    median    p75     max    | 山体>=100m扇区比  山体>=200m扇区比")
	var radii_rows: Array = []
	var ring_r := 400.0
	while ring_r <= 1400.0:
		var vals := PackedFloat32Array()
		var m_vals := PackedFloat32Array()
		for si in 72:
			var theta := deg_to_rad(float(si) * 5.0)
			vals.append(gen.sample_height(cos(theta) * ring_r, sin(theta) * ring_r))
			m_vals.append(gen._mountain_height(cos(theta) * ring_r, sin(theta) * ring_r))
		vals.sort()
		m_vals.sort()
		var c100 := 0
		var c200 := 0
		for v in m_vals:
			if v >= 100.0:
				c100 += 1
			if v >= 200.0:
				c200 += 1
		var row := {
			"radius": ring_r,
			"min": vals[0], "p25": Metrics.percentile(vals, 0.25), "median": Metrics.percentile(vals, 0.5),
			"p75": Metrics.percentile(vals, 0.75), "max": vals[vals.size() - 1],
			"mountain_ge100_frac": float(c100) / 72.0, "mountain_ge200_frac": float(c200) / 72.0,
		}
		radii_rows.append(row)
		print("  %5.0f   %6.1f  %6.1f  %6.1f  %6.1f  %6.1f  |  %5.0f%%            %5.0f%%" % [
			ring_r, row["min"], row["p25"], row["median"], row["p75"], row["max"],
			row["mountain_ge100_frac"] * 100.0, row["mountain_ge200_frac"] * 100.0])
		ring_r += 100.0

	# ---------- 2) 坡度 ----------
	var slope: Dictionary = Metrics.slope_stats(heights, n, step, 0.0)
	print("\n-- 坡度（tan 坡度，陆地 h>=0，中央差分）--")
	print("  count=%d mean=%.3f p50=%.3f p90=%.3f p95=%.3f p99=%.3f p99.9=%.3f max=%.3f" % [
		slope["count"], slope["mean"], slope["p50"], slope["p90"], slope["p95"], slope["p99"], slope["p999"], slope["max"]])
	print("  >=0.6: %.1f%%  >=0.8: %.1f%%  >=1.0: %.1f%%  >=1.2: %.1f%%  >=1.5: %.1f%%  >=2.0: %.1f%%" % [
		slope["gt_0.6"] * 100.0, slope["gt_0.8"] * 100.0, slope["gt_1.0"] * 100.0,
		slope["gt_1.2"] * 100.0, slope["gt_1.5"] * 100.0, slope["gt_2.0"] * 100.0])

	# ---------- 3) D8 汇流 ----------
	var t3 := Time.get_ticks_msec()
	var thresholds := [1000.0, 5000.0, 20000.0, 100000.0]
	var flow: Dictionary = Metrics.d8_flow(heights, n, step, 0.0)
	var flow_sum: Dictionary = Metrics.flow_summary(flow, 0.0, thresholds)
	print("\n-- D8 汇流（%d ms；格点面积 %.2f m²）--" % [Time.get_ticks_msec() - t3, float(flow["cell_area"])])
	print("  陆地格点 %d：汇入湖面 %.1f%% | 流向图边 %.1f%% | 困在洼地 %.1f%%（洼地格点 %d，占陆地 %.1f%%）" % [
		flow_sum["land_cells"], flow_sum["drain_to_lake_frac"] * 100.0, flow_sum["drain_to_border_frac"] * 100.0,
		flow_sum["drain_to_pit_frac"] * 100.0, flow_sum["pit_cells"], flow_sum["pit_cell_frac_of_land"] * 100.0])
	for th in thresholds:
		var k := "acc_%d" % int(th)
		var item: Dictionary = flow_sum[k]
		print("  汇水面积>=%7d m²：流段格点 %5d | ->湖 %.1f%%  ->图边 %.1f%%  ->洼地 %.1f%% | 主要洼地(汇水>=阈值) %d 个" % [
			int(th), item["stream_cells"], item["to_lake_frac"] * 100.0, item["to_border_frac"] * 100.0,
			item["to_pit_frac"] * 100.0, item["major_pits"]])

	# ---------- 4) 代表性地点高度（对照骨架里的 P1 / S1 / V1 / V3）----------
	var probe := [
		["P1", -140.0, -650.0], ["S1", 90.0, -700.0], ["P2", -560.0, -470.0],
		["V1_mid", -690.0, 90.0], ["V3_mid", 100.0, -270.0], ["camera_start", 55.0, 600.0],
	]
	print("\n-- 关键点高度（对照用）--")
	var probes: Array = []
	for p in probe:
		var h: float = gen.sample_height(p[1], p[2])
		var mh: float = gen._mountain_height(p[1], p[2])
		probes.append({"name": p[0], "x": p[1], "z": p[2], "h": h, "mountain_h": mh})
		print("  %-13s (%7.1f, %7.1f)  h=%7.2f m  mountain=%7.2f m" % [p[0], p[1], p[2], h, mh])

	# ---------- 5) 森林兼容性现状（与骨架实验同口径）----------
	var fb := ForestBuilder.new().build(gen)
	print("\n森林（现有 ForestBuilder，随机种子 20261227）: count=%d attempts=%d build=%d ms" % [
		fb["count"], fb["attempts"], fb["build_ms"]])

	var report := {
		"source": "scripts/terrain_generator.gd @ main (a4017c4)",
		"resolution": n, "cell_size": step, "build_mesh_ms": build_ms,
		"sample_ms": sample_ms, "sample_vs_build_max_diff": max_diff,
		"min_height": stats["min_height"], "max_height": stats["max_height"],
		"azimuth_summary": summary,
		"azimuth_octants": octants,
		"radial_rings": radii_rows,
		"foot_radius_range": [foot_min, foot_max],
		"slope": slope,
		"flow": flow_sum,
		"flow_thresholds": thresholds,
		"probes": probes,
		"forest": {"count": fb["count"], "attempts": fb["attempts"], "build_ms": fb["build_ms"]},
	}
	var file := FileAccess.open(OUT_DIR + "current_diagnostics.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "  "))
	file.close()
	print("\n写出 %scurrent_diagnostics.json" % OUT_DIR)
	quit(0)
